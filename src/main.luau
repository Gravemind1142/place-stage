--!strict
-- place-stage: copy, patch and publish Roblox places from CI. See docs/spec.md.

local fs = require("@std/fs")
local io = require("@std/io")
local json = require("@std/json")
local process = require("@std/process")

local args = require("./args")
local context = require("./context")
local failure = require("./failure")
local openCloud = require("./openCloud")
local place = require("./place")
local report = require("./report")
local version = require("./version")

local USAGE = [[
Usage:
  place-stage snapshot <universe>/<place>[@version] --out <file.rbxl>
  place-stage upload <file.rbxl> --to <universe>/<place> --type saved|published [--expect-latest <n>]
  place-stage exec <universe>/<place>[@version] --script <patch.luau>
                [--input name=path]... [--arg name=value]... [--timeout <seconds>]
                [--save]   (--save needs @<n>, and n must be the latest version)
  place-stage rollback <universe>/<place>@<older version> --expect-latest <latest>
  place-stage promote <promote.toml> [--from-version <n>|latest]
  place-stage --version

Every command also takes:
  --format text|json   human output (default) or the JSON report on stdout
  --report <file>      write the JSON report to a file
  --api-key-env <NAME> read the Open Cloud API key from NAME (default ROBLOX_API_KEY)

Exit codes: 0 ok, 1 the patch failed or a guard refused, 2 bad usage, 124 timeout,
125 API failure.
]]

local argv = { ... }
table.remove(argv, 1) -- script name

local function exit(code: number): never
	process.exit(code)
	error("unreachable")
end

if argv[1] == "--version" or argv[1] == "-V" then
	print(`place-stage {version}`)
	exit(0)
elseif argv[1] == nil or argv[1] == "--help" or argv[1] == "-h" or argv[1] == "help" then
	print(`place-stage {version}\n\n{USAGE}`)
	exit(if argv[1] == nil then 2 else 0)
end

local parsed, parseError = args.parse(argv)
if parsed == nil then
	io.ewrite(`error: {parseError}\n\n{USAGE}`)
	exit(2)
end
local p = parsed :: args.Parsed

local function flag(name: string): string?
	local values = p.flags[name]
	return if values then values[1] else nil
end

local format = flag("format") or "text"
if format ~= "text" and format ~= "json" then
	io.ewrite("error: --format must be 'text' or 'json'\n")
	exit(2)
end

local rep = report.new(p.command)

local ok, outcome = pcall(function(): { [string]: any }
	local function usage(message: string): never
		return failure.raise("usage", message)
	end
	local function number(name: string): number?
		local text = flag(name)
		if text == nil then
			return nil
		end
		local n = tonumber(text)
		if n == nil or n ~= math.floor(n) or n < 0 then
			usage(`--{name} must be a whole number, not '{text}'`)
		end
		return n
	end
	local function ref(text: string, allowVersion: boolean): place.Ref
		local r, err = place.parse(text)
		if r == nil then
			usage(err :: string)
		end
		if not allowVersion and (r :: place.Ref).version ~= nil then
			usage(`'{text}': a target takes no @version`)
		end
		return r :: place.Ref
	end

	local keyEnv = flag("api-key-env") or "ROBLOX_API_KEY"
	local apiKey = process.env[keyEnv]
	if apiKey == nil or apiKey == "" then
		usage(`no API key: set {keyEnv}`)
	end

	local ctx: context.Context = {
		client = openCloud.new({
			apiKey = apiKey :: string,
			log = function(message)
				io.ewrite(message .. "\n")
			end,
		}),
		clock = {
			now = function(): number
				return os.time()
			end,
			sleep = function(seconds)
				require("@std/task").wait(seconds)
			end,
		},
		log = function(message)
			if format == "text" then
				io.ewrite(message .. "\n")
			end
		end,
		readFile = function(path)
			local okRead, contents = pcall(fs.readFileToString, path)
			return if okRead then contents else nil
		end,
		writeFile = function(path, contents)
			fs.writeStringToFile(path, contents)
		end,
		getEnv = function(name)
			return process.env[name]
		end,
	}

	if p.command == "snapshot" then
		local out = flag("out") or usage("snapshot needs --out <file>")
		return require("./commands/snapshot")(ctx, { ref = ref(p.target, true), out = out })
	elseif p.command == "upload" then
		local to = flag("to") or usage("upload needs --to <universe>/<place>")
		local kind = string.lower(flag("type") or usage("upload needs --type saved|published"))
		if kind ~= "saved" and kind ~= "published" then
			usage("--type must be 'saved' or 'published'")
		end
		return require("./commands/upload")(ctx, {
			file = p.target,
			to = ref(to, false),
			versionType = if kind == "saved" then "Saved" else "Published",
			expectLatest = number("expect-latest"),
		})
	elseif p.command == "rollback" then
		return require("./commands/rollback")(ctx, {
			ref = ref(p.target, true),
			expectLatest = number("expect-latest"),
		})
	elseif p.command == "promote" then
		local fromVersion: (number | "latest")? = nil
		local text = flag("from-version")
		if text ~= nil then
			local v, versionError = args.version(text, "from-version")
			if v == nil then
				usage(versionError :: string)
			end
			fromVersion = v
		end
		return require("./commands/promote")(ctx, { configPath = p.target, fromVersion = fromVersion, apiKeyEnv = keyEnv }) :: any
	else
		local script = flag("script") or usage("exec needs --script <file>")
		local inputs, inputError = args.pairs(p.flags.input, "input")
		if inputs == nil then
			usage(inputError :: string)
		end
		local scriptArgs, argError = args.pairs(p.flags.arg, "arg")
		if scriptArgs == nil then
			usage(argError :: string)
		end
		return require("./commands/exec")(ctx, {
			ref = ref(p.target, true),
			script = script,
			inputs = inputs :: { [string]: string },
			args = scriptArgs :: { [string]: string },
			save = p.switches.save == true,
			timeoutSeconds = number("timeout") or 300,
		})
	end
end)

local code = 0
if ok then
	report.add(rep, outcome)
else
	local f = failure.from(outcome)
	report.fail(rep, f)
	code = failure.exitCode(f)
end
report.finish(rep)

local reportPath = flag("report")
if reportPath then
	local wrote, writeError = pcall(fs.writeStringToFile, reportPath, json.serialize(rep :: any) .. "\n")
	if not wrote then
		io.ewrite(`error: couldn't write the report to {reportPath}: {writeError}\n`)
		if code == 0 then
			code = 2
		end
	end
end

if format == "json" then
	print(json.serialize(rep :: any))
else
	for _, line in report.describe(rep) do
		print(line)
	end
	if rep.error then
		io.ewrite(`error: {rep.error.message}\n`)
	end
end
exit(code)
