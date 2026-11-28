--!strict
-- Builds a task's source from a patch script, and packs inputs into its one binary input
-- (spec §4.3).
--
-- Rules the generated source keeps:
-- * `--!native` is the first line, so the whole source (the script included) is native.
-- * The script is wrapped first, as `local main = (function() <script> end)()`, so it can't
--   see any of the prelude's locals, and an assignment can't be misparsed as a call.
-- * The script's result is checked, and its `record` JSON-encoded, before anything is saved.
-- * `SavePlaceAsync` is the last thing that can fail: a save lands at once and publishes,
--   and nothing after it can undo it.

local prelude = {}

prelude.PROTOCOL = 1
prelude.MAX_SOURCE_BYTES = 1048576 -- verified: the API rejects larger sources
prelude.MAX_RECORD_BYTES = 1000000 -- well under the 4 MB return-value limit
prelude.MAGIC = "PPI1"

-- Packs named inputs into one buffer: "PPI1", u32 count, then per input (sorted by name)
-- u32 name length, name, u32 data length, data. All little-endian.
function prelude.pack(inputs: { [string]: string }): string
	local names: { string } = {}
	for name in inputs do
		table.insert(names, name)
	end
	table.sort(names)
	local parts: { string } = { prelude.MAGIC, string.pack("<I4", #names) }
	for _, name in names do
		local data = inputs[name] :: string
		table.insert(parts, string.pack("<I4", #name) .. name .. string.pack("<I4", #data) .. data)
	end
	return table.concat(parts)
end

-- Luau only allows `export type` at the top level; inside the wrapper it would be a syntax
-- error, and exports mean nothing in a task.
function prelude.unexport(script: string): string
	local out = string.gsub(script, "^export%s+type%s", "type ")
	out = string.gsub(out, "\nexport%s+type%s", "\ntype ")
	return out
end

local function literal(map: { [string]: string }): string
	local names: { string } = {}
	for name in map do
		table.insert(names, name)
	end
	table.sort(names)
	local parts: { string } = {}
	for _, name in names do
		table.insert(parts, `[{string.format("%q", name)}] = {string.format("%q", map[name] :: string)}`)
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

local TAIL = [==[
local __args = __ARGS__
local __save = __SAVE__
local __invocation = ({...})[1]

local function __unpack(b: buffer): { [string]: buffer }
	assert(buffer.len(b) >= 8 and buffer.readstring(b, 0, 4) == "PPI1", "the binary input isn't a place-promote input pack")
	local out, o = {}, 8
	for _ = 1, buffer.readu32(b, 4) do
		local nameLength = buffer.readu32(b, o)
		o += 4
		local name = buffer.readstring(b, o, nameLength)
		o += nameLength
		local dataLength = buffer.readu32(b, o)
		o += 4
		local data = buffer.create(dataLength)
		buffer.copy(data, 0, b, o, dataLength)
		o += dataLength
		out[name] = data
	end
	assert(o == buffer.len(b), "the input pack has trailing bytes")
	return out
end

local function __run()
	local inputs = {}
	if typeof(__invocation) == "table" and typeof(__invocation.BinaryInput) == "buffer" then
		local ok, unpacked = pcall(__unpack, __invocation.BinaryInput)
		if not ok then
			return { ok = false, summary = "place-promote couldn't read its inputs: " .. tostring(unpacked), rolledBack = true }
		end
		inputs = unpacked
	end
	if typeof(main) ~= "function" then
		return { ok = false, summary = "the patch script must return a function, not a " .. typeof(main), rolledBack = true }
	end
	local ok, out = pcall(main, {
		inputs = inputs,
		args = table.clone(__args),
		log = function(message)
			print(tostring(message))
		end,
	})
	if not ok then
		return { ok = false, summary = "the patch script errored: " .. tostring(out), rolledBack = false }
	end
	if typeof(out) ~= "table" or typeof(out.ok) ~= "boolean" then
		return { ok = false, summary = "the patch script must return a table with a boolean 'ok'", rolledBack = false }
	end
	local result = {
		ok = out.ok,
		summary = if typeof(out.summary) == "string" then string.sub(out.summary, 1, 4000) else nil,
		record = out.record,
		rolledBack = if out.ok then nil else out.rolledBack == true,
	}
	if out.record ~= nil then
		local encoded, text = pcall(function()
			return game:GetService("HttpService"):JSONEncode(out.record)
		end)
		if not encoded then
			return { ok = false, summary = "the patch script's record can't be encoded as JSON: " .. tostring(text), rolledBack = result.rolledBack or false }
		end
		if #text > __MAX_RECORD__ then
			return { ok = false, summary = "the patch script's record is " .. #text .. " bytes of JSON; the limit is __MAX_RECORD__", rolledBack = result.rolledBack or false }
		end
	end
	return result
end

local __result = __run()
__result.protocol = __PROTOCOL__
__result.saved = false
if __result.ok and __save then
	-- Last action: a save lands at once and publishes; nothing may fail after it.
	local saved, err = pcall(function()
		game:GetService("AssetService"):SavePlaceAsync()
	end)
	__result.saved = saved
	__result.saveError = if saved then nil else tostring(err)
end
return __result
]==]

export type Options = {
	script: string,
	args: { [string]: string },
	save: boolean,
}

function prelude.source(options: Options): string
	local tail = TAIL
	tail = string.gsub(tail, "__ARGS__", function()
		return literal(options.args)
	end)
	tail = string.gsub(tail, "__SAVE__", if options.save then "true" else "false")
	tail = string.gsub(tail, "__MAX_RECORD__", tostring(prelude.MAX_RECORD_BYTES))
	tail = string.gsub(tail, "__PROTOCOL__", tostring(prelude.PROTOCOL))
	return "--!native\n-- place-promote prelude: the patch script is wrapped below; see spec §4.3.\nlocal main = (function()\n"
		.. prelude.unexport(options.script)
		.. "\nend)()\n"
		.. tail
end

return prelude
