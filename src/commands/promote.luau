--!strict
-- `promote <config.toml>` (spec §4.5): copy a version to another place, then either patch it
-- (the patch's save publishes) or, with [to] publish, upload the copy as Published; optionally
-- download the result. Any failed step stops the run; the report keeps every step that ran.

local config = require("../config")
local context = require("../context")
local delivery = require("../delivery")
local exec = require("./exec")
local failure = require("../failure")
local place = require("../place")
local places = require("../places")
local sha256 = require("../sha256")

export type Options = {
	configPath: string,
	-- --from-version: replaces [from] version for this run ("latest" or a number). Nothing
	-- else in the config can be overridden.
	fromVersion: (number | "latest")?,
	apiKeyEnv: string?, -- --api-key-env, which `${NAME}` can't substitute (nor ROBLOX_API_KEY)
}

export type Result = {
	steps: { { [string]: any } },
	from: { [string]: any },
	to: { [string]: any },
}

return function(ctx: context.Context, options: Options): Result
	local text = ctx.readFile(options.configPath)
	if text == nil then
		failure.raise("usage", `can't read the config '{options.configPath}'`)
	end
	local cfg, err = config.parse(text :: string, {
		lookup = ctx.getEnv,
		forbidden = { "ROBLOX_API_KEY", options.apiKeyEnv or "ROBLOX_API_KEY" },
	})
	if cfg == nil then
		failure.raise("usage", `{options.configPath}: {err}`)
	end
	local c = cfg :: config.Config
	local fromRef, toRef = c.from.ref, c.to.ref
	-- Where the source version came from, so the report alone says what ran.
	local versionSource = "config"
	if options.fromVersion ~= nil then
		fromRef.version = if options.fromVersion == "latest" then nil else options.fromVersion :: number
		versionSource = "command-line"
	end

	local result: Result = {
		steps = {} :: { { [string]: any } },
		from = { place = place.format(fromRef), versionSource = versionSource },
		to = { place = place.format(toRef) },
	}

	-- Runs a step; on failure, re-raises with every step so far, so the report keeps them.
	local function stage<T>(f: () -> T): T
		local ok, value = pcall(f)
		if ok then
			return value
		end
		local fail = failure.from(value)
		if fail.step then
			table.insert(result.steps, fail.step)
		end
		return failure.raise(fail.kind, fail.message, { promote = result })
	end

	-- 1. Resolve the source to a concrete version (by downloading it) and record the target's latest.
	ctx.log(`reading {place.format(fromRef)}`)
	local source = stage(function()
		local b, v = delivery.download(ctx.client, fromRef.place, fromRef.version)
		return { bytes = b, version = v }
	end)
	local bytes, fromVersion = source.bytes, source.version
	result.from = { place = place.format(fromRef, fromVersion), version = fromVersion, versionSource = versionSource, sha256 = sha256(bytes), size = #bytes }
	local latestBefore = stage(function()
		return delivery.latest(ctx.client, toRef.place)
	end)
	result.to.latestBefore = latestBefore

	-- 2. Upload the copy, unless the target moved since step 1: as Published with [to] publish
	-- (no patch), else Saved for the patch to work on.
	local versionType: places.VersionType = if c.publish then "Published" else "Saved"
	local copied = stage(function()
		local step: { [string]: any } = { name = "upload", ok = false, place = place.format(toRef), versionType = versionType, sha256 = result.from.sha256 }
		local now = delivery.latest(ctx.client, toRef.place)
		if now ~= latestBefore then
			failure.raise("refused", `{place.format(toRef)}'s latest version moved from {latestBefore} to {now} during the promote`, step)
		end
		ctx.log(`uploading the copy to {place.format(toRef)} as {versionType}`)
		step.version = places.upload(ctx.client, toRef.universe, toRef.place, bytes, versionType)
		step.place = place.format(toRef, step.version)
		if step.version <= latestBefore then
			-- the target's latest already has these bytes: no new version, though a Published
			-- upload still publishes it in place (spec §4.2)
			step.deduplicated = true
		end
		step.ok = true
		table.insert(result.steps, step)
		return step.version :: number
	end)
	local final = copied
	local copiedRef: place.Ref = { universe = toRef.universe, place = toRef.place, version = copied }

	-- 3. Patch it. The save publishes, and exec refuses unless `copied` is still the latest.
	if c.patch then
		local patch = c.patch
		local step = stage(function()
			return exec(ctx, {
				ref = copiedRef,
				script = patch.script,
				inputs = patch.inputs,
				args = patch.args,
				save = true,
				timeoutSeconds = patch.timeoutSeconds,
				stepName = "patch",
			})
		end)
		table.insert(result.steps, step)
		final = step.version
	end

	-- 4. Download the result.
	local artifacts = c.artifacts
	if artifacts and artifacts.snapshotResult then
		local path = artifacts.snapshotResult :: string
		stage(function()
			ctx.log(`downloading {place.format(toRef, final)} to {path}`)
			local out = delivery.download(ctx.client, toRef.place, final)
			ctx.writeFile(path, out)
			local step: { [string]: any } = { name = "artifact", ok = true, place = place.format(toRef, final), version = final, path = path, sha256 = sha256(out), size = #out }
			table.insert(result.steps, step)
			return nil
		end)
	end

	result.to.version = final
	result.to.published = c.patch ~= nil or c.publish
	return result
end
