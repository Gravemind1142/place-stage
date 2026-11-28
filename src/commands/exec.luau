--!strict
-- `exec <place>[@version] --script <file> [--input name=path]... [--arg name=value]...
--  [--save] [--timeout <seconds>]` (spec §4.3).
--
-- Without --save it's a dry run: it tests a patch without publishing, on any version.
-- With --save the place must name a version, and it must be the latest: a task's save
-- creates latest + 1 with the patched version's content, so patching anything older would
-- silently discard the newer versions.

local context = require("../context")
local delivery = require("../delivery")
local failure = require("../failure")
local luauExecution = require("../luauExecution")
local place = require("../place")
local prelude = require("../prelude")
local sha256 = require("../sha256")

export type Options = {
	ref: place.Ref,
	script: string,
	inputs: { [string]: string }, -- name -> path
	args: { [string]: string },
	save: boolean,
	timeoutSeconds: number,
	stepName: string?, -- internal, for promote ("patch")
}

-- How long to wait for the version header to show a save (it lags by seconds).
local SAVE_VISIBLE_WITHIN = 120

local function read(ctx: context.Context, path: string, what: string): string
	local contents = ctx.readFile(path)
	if contents == nil then
		failure.raise("usage", `can't read {what} '{path}'`)
	end
	return contents :: string
end

return function(ctx: context.Context, options: Options): { [string]: any }
	local ref = options.ref
	if options.save and ref.version == nil then
		failure.raise("usage", `--save needs an explicit version ({place.format(ref)}@<n>): the save publishes latest + 1 with that version's content, so it must be the version you mean`)
	end
	if options.timeoutSeconds < 1 or options.timeoutSeconds > 300 then
		failure.raise("usage", "--timeout must be between 1 and 300 seconds")
	end

	local script = read(ctx, options.script, "the patch script")
	local inputBytes: { [string]: string } = {}
	local inputDigests: { [string]: string } = {}
	for name, path in options.inputs do
		local bytes = read(ctx, path, `input '{name}'`)
		inputBytes[name] = bytes
		inputDigests[name] = sha256(bytes)
	end
	local source = prelude.source({ script = script, args = options.args, save = options.save })
	if #source > prelude.MAX_SOURCE_BYTES then
		failure.raise("usage", `the task source would be {#source} bytes (script plus prelude); the limit is {prelude.MAX_SOURCE_BYTES}`)
	end

	local step: { [string]: any } = {
		name = options.stepName or "exec",
		ok = false,
		place = place.format(ref),
		save = options.save,
		inputs = inputDigests,
		args = options.args,
		script = { path = options.script, sha256 = sha256(script) },
	}

	if options.save then
		local latest = delivery.latest(ctx.client, ref.place)
		step.latestBefore = latest
		if latest ~= ref.version then
			failure.raise("refused", `{place.format(ref)} isn't the latest version ({latest} is); saving it would discard the newer versions`, step)
		end
	end

	local packed = if next(inputBytes) ~= nil then prelude.pack(inputBytes) else nil
	local function createInput(): string?
		if packed == nil then
			return nil
		end
		ctx.log(`uploading {#packed} bytes of inputs`)
		return luauExecution.createInput(ctx.client, ref.universe, packed)
	end
	local function createTask(binaryInput: string?)
		return luauExecution.create(ctx.client, {
			universe = ref.universe,
			place = ref.place,
			version = ref.version,
			source = source,
			binaryInput = binaryInput,
			timeoutSeconds = options.timeoutSeconds,
		})
	end

	ctx.log(`running {options.script} on {place.format(ref)}` .. (if options.save then " (will save and publish)" else " (dry run)"))
	local binaryInput = createInput()
	local okCreate, created = pcall(createTask, binaryInput)
	if not okCreate then
		-- An input expires 15 minutes after it's created; rate-limit waits on the create can
		-- outlast it. A rejected create made nothing, so make a fresh input and try once more.
		local f = failure.from(created)
		if binaryInput == nil or not string.find(string.lower(f.message), "expired", 1, true) then
			error(created, 0)
		end
		ctx.log("the binary input expired while waiting; uploading it again")
		created = createTask(createInput())
	end
	step.taskId = created.path
	step.ranOn = luauExecution.versionOf(created)
	step.place = place.format(ref, step.ranOn)

	local t, done = luauExecution.wait(ctx.client, created, options.timeoutSeconds + luauExecution.LOAD_FAILURE_ALLOWANCE, ctx.clock)
	step.state = t.state
	step.logs = luauExecution.logs(ctx.client, t)
	if not done then
		failure.raise("timeout", `the task was still {t.state} after {options.timeoutSeconds + luauExecution.LOAD_FAILURE_ALLOWANCE} s`, step)
	end

	if t.state ~= "COMPLETE" then
		local code = t.error and t.error.code or t.state
		local message = t.error and t.error.message or ""
		step.error = { code = code, message = message }
		if code == "DEADLINE_EXCEEDED" then
			failure.raise("timeout", `the task exceeded its {options.timeoutSeconds} s timeout`, step)
		elseif code == "SCRIPT_ERROR" or code == "OUTPUT_SIZE_LIMIT_EXCEEDED" then
			failure.raise("patch", `the task failed ({code}): {message}`, step)
		end
		failure.raise("api", `the task failed ({code}): {message}`, step)
	end

	local result = t.output and t.output.results and t.output.results[1]
	if typeof(result) ~= "table" or result.protocol ~= prelude.PROTOCOL then
		failure.raise("api", "the task completed without place-promote's result; was the prelude replaced?", step)
	end
	step.script.ok = result.ok
	step.script.summary = result.summary
	step.script.record = result.record
	step.script.rolledBack = result.rolledBack
	step.saved = result.saved

	if not result.ok then
		failure.raise("patch", `the patch script failed: {result.summary or "no summary"}`, step)
	end

	if options.save then
		if not result.saved then
			failure.raise("api", `SavePlaceAsync failed: {result.saveError}; a version may or may not have been created`, step)
		end
		local before = step.latestBefore :: number
		local started = ctx.clock.now()
		local latest = before
		while latest <= before and ctx.clock.now() - started <= SAVE_VISIBLE_WITHIN do
			ctx.clock.sleep(2)
			latest = delivery.latest(ctx.client, ref.place)
		end
		if latest <= before then
			failure.raise("api", `the task saved, but no version above {before} appeared within {SAVE_VISIBLE_WITHIN} s`, step)
		end
		if latest ~= before + 1 then
			ctx.log(`warning: expected version {before + 1} after the save, found {latest}; another writer may have saved too`)
		end
		step.version = latest
	end

	step.ok = true
	return step
end
