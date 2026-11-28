--!strict
-- `promote` config files (spec §4.5). Unknown sections and keys are errors, so a typo like
-- `[pach]` can't silently skip a step. Paths are relative to the working directory.

local toml = require("@batteries/toml")
local place = require("./place")

export type Config = {
	from: { ref: place.Ref }, -- ref.version nil means latest
	to: { ref: place.Ref },
	patch: { script: string, inputs: { [string]: string }, args: { [string]: string }, timeoutSeconds: number }?,
	publish: boolean, -- [to] publish: upload the copy as Published (only without [patch])
	artifacts: { snapshotResult: string? }?,
}

local SCHEMA: { [string]: { [string]: string } } = {
	from = { place = "string", version = "version" },
	to = { place = "string", publish = "boolean" },
	patch = { script = "string", inputs = "map", args = "map", timeout = "integer" },
	artifacts = { ["snapshot-result"] = "string" },
}

local config = {}

local function check(raw: any): string?
	if typeof(raw) ~= "table" then
		return "the config must be a TOML table"
	end
	for section, body in raw do
		local schema = SCHEMA[section]
		if schema == nil then
			return `unknown section [{section}] (expected from, to, patch, artifacts)`
		end
		if typeof(body) ~= "table" then
			return `[{section}] must be a table`
		end
		for key, value in body do
			local kind = schema[key]
			if kind == nil then
				return `unknown key '{key}' in [{section}]`
			end
			if kind == "boolean" and typeof(value) ~= "boolean" then
				return `[{section}] {key} must be true or false`
			elseif kind == "string" and typeof(value) ~= "string" then
				return `[{section}] {key} must be a string`
			elseif kind == "integer" and (typeof(value) ~= "number" or value ~= math.floor(value)) then
				return `[{section}] {key} must be a whole number`
			elseif kind == "version" and not (value == "latest" or (typeof(value) == "number" and value == math.floor(value) and value > 0)) then
				return `[{section}] {key} must be "latest" or a version number`
			elseif kind == "map" then
				if typeof(value) ~= "table" then
					return `[{section}] {key} must be a table of strings`
				end
				for k, v in value do
					if typeof(k) ~= "string" or typeof(v) ~= "string" then
						return `[{section}] {key} must map names to strings`
					end
				end
			end
		end
	end
	return nil
end

local function target(text: string, what: string): (place.Ref?, string?)
	local ref, err = place.parse(text)
	if ref == nil then
		return nil, `{what}: {err}`
	end
	if ref.version ~= nil then
		return nil, `{what}: '{text}' takes no @version` .. (if what == "[from] place" then "; use [from] version" else "")
	end
	return ref, nil
end

local function timeout(value: number?): (number?, string?)
	local t = value or 300
	if t < 1 or t > 300 then
		return nil, "timeout must be between 1 and 300 seconds"
	end
	return t, nil
end

-- Parses and validates a config file's text. Returns the config or an error message.
function config.parse(text: string): (Config?, string?)
	local okParse, raw = pcall(toml.deserialize, text)
	if not okParse then
		return nil, `invalid TOML: {raw}`
	end
	local err = check(raw)
	if err then
		return nil, err
	end
	local r = raw :: any
	if r.from == nil or r.from.place == nil then
		return nil, "[from] place is required"
	end
	if r.to == nil or r.to.place == nil then
		return nil, "[to] place is required"
	end
	local from, fromErr = target(r.from.place, "[from] place")
	if from == nil then
		return nil, fromErr
	end
	local to, toErr = target(r.to.place, "[to] place")
	if to == nil then
		return nil, toErr
	end
	if from.universe == to.universe and from.place == to.place then
		return nil, "[from] and [to] are the same place"
	end
	from.version = if typeof(r.from.version) == "number" then r.from.version else nil

	local out: Config = { from = { ref = from }, to = { ref = to }, publish = r.to.publish == true }
	if r.patch ~= nil then
		if r.patch.script == nil then
			return nil, "[patch] script is required"
		end
		local t, tErr = timeout(r.patch.timeout)
		if t == nil then
			return nil, `[patch] {tErr}`
		end
		out.patch = { script = r.patch.script, inputs = r.patch.inputs or {}, args = r.patch.args or {}, timeoutSeconds = t }
	end
	if r.to.publish ~= nil and r.patch ~= nil then
		return nil, "[to] publish does nothing with [patch]: the patch's save always publishes. Remove it"
	end
	if r.artifacts ~= nil then
		out.artifacts = { snapshotResult = r.artifacts["snapshot-result"] }
	end
	return out, nil
end

return config
