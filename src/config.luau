--!strict
-- `promote` config files (spec §4.5). Unknown sections and keys are errors, so a typo like
-- `[pach]` can't silently skip a step. Paths are relative to the working directory.
-- `${NAME}` in a string value is replaced with that environment variable, before validation.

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

-- Where `${NAME}` substitution reads from. `forbidden` names variables that must never be
-- substituted (the API key's), compared ignoring case since Windows does.
export type Env = {
	lookup: (name: string) -> string?,
	forbidden: { string },
}

local NO_ENV: Env = {
	lookup = function(_: string): string?
		return nil
	end,
	forbidden = {},
}

local config = {}

-- Replaces each `${NAME}` in `text` with NAME's value; `$${` is a literal `${`. Values aren't
-- scanned again. Returns the new text, or an error naming the variable.
function config.substitute(text: string, env: Env): (string?, string?)
	local out = {}
	local i = 1
	while true do
		local dollar = string.find(text, "$", i, true)
		if dollar == nil then
			table.insert(out, string.sub(text, i))
			break
		end
		table.insert(out, string.sub(text, i, dollar - 1))
		if string.sub(text, dollar, dollar + 2) == "$${" then
			table.insert(out, "${")
			i = dollar + 3
		elseif string.sub(text, dollar, dollar + 1) == "${" then
			local close = string.find(text, "}", dollar + 2, true)
			if close == nil then
				return nil, "unclosed '${' (write '$${' for a literal '${')"
			end
			local name = string.sub(text, dollar + 2, close - 1)
			local ref = "${" .. name .. "}"
			if string.match(name, "^[%a_][%w_]*$") == nil then
				return nil, "'" .. ref .. "' isn't a valid variable name (write '$${' for a literal '${')"
			end
			for _, secret in env.forbidden do
				if string.upper(name) == string.upper(secret) then
					return nil, ref .. " is the API key's variable, which can't be substituted"
				end
			end
			local value = env.lookup(name)
			if value == nil then
				return nil, ref .. " is not set"
			elseif value == "" then
				return nil, ref .. " is empty"
			end
			table.insert(out, value)
			i = close + 1
		else
			table.insert(out, "$")
			i = dollar + 1
		end
	end
	return table.concat(out), nil
end

-- Substitutes every string value in the parsed TOML, in place: `[section] key` values and the
-- values in maps like `[patch] args`. Keys and section names are left alone, and any other
-- shape is left for `check` to reject.
local function substituteAll(raw: any, env: Env): string?
	if typeof(raw) ~= "table" then
		return nil
	end
	for section, body in raw do
		if typeof(body) == "table" then
			for key, value in body do
				local where = `[{section}] {key}`
				if typeof(value) == "string" then
					local new, err = config.substitute(value, env)
					if new == nil then
						return `{where}: {err}`
					end
					body[key] = new
				elseif typeof(value) == "table" then
					for k, v in value do
						if typeof(v) == "string" then
							local new, err = config.substitute(v, env)
							if new == nil then
								return `{where}.{k}: {err}`
							end
							value[k] = new
						end
					end
				end
			end
		end
	end
	return nil
end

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

-- Parses a config file's text, substitutes `${NAME}` from `env` (nothing is set if nil), and
-- validates the result. Returns the config or an error message.
function config.parse(text: string, env: Env?): (Config?, string?)
	local okParse, raw = pcall(toml.deserialize, text)
	if not okParse then
		return nil, `invalid TOML: {raw}`
	end
	local subErr = substituteAll(raw, env or NO_ENV)
	if subErr then
		return nil, subErr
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
