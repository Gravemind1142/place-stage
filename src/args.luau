--!strict
-- Command-line parsing (spec §4).

export type Command = "snapshot" | "upload" | "exec" | "rollback" | "promote"

export type Parsed = {
	command: Command,
	target: string, -- the one positional: a place, the file to upload, or promote's config file
	flags: { [string]: { string } },
	switches: { [string]: boolean },
}

type Arity = "one" | "many" | "switch"

local COMMON: { [string]: Arity } = {
	format = "one",
	report = "one",
	["api-key-env"] = "one",
}

local COMMANDS: { [string]: { [string]: Arity } } = {
	snapshot = { out = "one" },
	upload = { to = "one", type = "one", ["expect-latest"] = "one" },
	exec = {
		script = "one",
		input = "many",
		arg = "many",
		save = "switch",
		timeout = "one",
	},
	rollback = { ["expect-latest"] = "one" },
	promote = { ["from-version"] = "one" },
}

local NAMES = "snapshot, upload, exec, rollback, promote"

local args = {}

local function arity(command: string, name: string): Arity?
	return COMMANDS[command][name] or COMMON[name]
end

-- Parses argv (without the script name). Returns the parsed command or an error message.
function args.parse(argv: { string }): (Parsed?, string?)
	local command = argv[1]
	if command == nil then
		return nil, `missing command (expected one of: {NAMES})`
	end
	if COMMANDS[command] == nil then
		return nil, `unknown command '{command}' (expected one of: {NAMES})`
	end

	local target: string? = nil
	local flags: { [string]: { string } } = {}
	local switches: { [string]: boolean } = {}
	local i = 2
	while i <= #argv do
		local token = argv[i]
		local name = string.match(token, "^%-%-(.+)$")
		if name == nil then
			if target ~= nil then
				return nil, `unexpected argument '{token}'`
			end
			target = token
			i += 1
			continue
		end
		local kind = arity(command, name)
		if kind == nil then
			return nil, `unknown flag '--{name}' for '{command}'`
		end
		if kind == "switch" then
			switches[name] = true
			i += 1
			continue
		end
		local value = argv[i + 1]
		if value == nil or string.sub(value, 1, 2) == "--" then
			return nil, `flag '--{name}' needs a value`
		end
		local values = flags[name]
		if values == nil then
			values = {}
			flags[name] = values
		elseif kind == "one" then
			return nil, `flag '--{name}' given more than once`
		end
		table.insert(values, value)
		i += 2
	end

	if target == nil then
		local what = if command == "upload" then "a file to upload" elseif command == "promote" then "a config file" else "a place"
		return nil, `'{command}' needs {what}`
	end
	return { command = command :: Command, target = target, flags = flags, switches = switches }, nil
end

-- Splits `name=value` pairs from a repeated flag into a map. Errors on a malformed or
-- repeated name.
function args.pairs(values: { string }?, flag: string): ({ [string]: string }?, string?)
	local out: { [string]: string } = {}
	for _, item in values or {} do
		local name, value = string.match(item, "^([^=]+)=(.*)$")
		if name == nil or value == nil then
			return nil, `--{flag} '{item}' must be name=value`
		end
		if out[name] ~= nil then
			return nil, `--{flag} '{name}' given more than once`
		end
		out[name] = value
	end
	return out, nil
end

-- Parses a version flag's value: "latest" or a version number (1 or more).
function args.version(text: string, flag: string): ((number | "latest")?, string?)
	if text == "latest" then
		return "latest", nil
	end
	local n = if string.match(text, "^%d+$") then tonumber(text) else nil
	if n == nil or n < 1 then
		return nil, `--{flag} must be a version number or 'latest', not '{text}'`
	end
	return n, nil
end

return args
