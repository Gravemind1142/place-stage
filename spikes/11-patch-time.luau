-- Spike 11: time a template-like patch in one task, through a place-promote-style prelude.
-- Inputs, built under build/patchtime with generated Rojo projects (5,000 ModuleScripts; a
-- level of 100k anchored Parts using CFrame) and rbxm-publish: stable-v1.rbxl (target place),
-- build-v2/managed.rbxm + build.json (rbxm-publish build of the same containers, 5,000
-- scripts), and rbxm-delivery's bundled build/patch.luau.
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst
local DIR = "build/patchtime"
local PATCH = lib.env.PATCH_LUAU or "../rbxm-delivery/build/patch.luau"

-- pack inputs: u32 count, then per entry u32 nameLen, name, u32 dataLen, data
local function pack(entries: { { string } }): string
	local parts = { string.pack("<I4", #entries) }
	for _, e in entries do
		table.insert(parts, string.pack("<I4", #e[1]) .. e[1] .. string.pack("<I4", #e[2]) .. e[2])
	end
	return table.concat(parts)
end

local PRELUDE = [[--!native
local __started = os.clock()
local __input = ({...})[1]
local function __unpack(b: buffer): { [string]: buffer }
	local out, o = {}, 0
	local n = buffer.readu32(b, o) o += 4
	for _ = 1, n do
		local nl = buffer.readu32(b, o) o += 4
		local name = buffer.readstring(b, o, nl) o += nl
		local dl = buffer.readu32(b, o) o += 4
		local data = buffer.create(dl)
		buffer.copy(data, 0, b, o, dl) o += dl
		out[name] = data
	end
	return out
end
local main = (function()
%s
end)()
local __t = { start = os.clock() - __started }
local __c = os.clock()
local inputs = __unpack(__input.BinaryInput)
__t.unpack = os.clock() - __c
local logs = {}
local ok, out = pcall(main, { inputs = inputs, args = %s, log = function(s) table.insert(logs, s) print(s) end })
__t.script = os.clock() - __c - __t.unpack
local result = { ok = ok and out.ok, summary = ok and out.summary or tostring(out), record = ok and out.record or nil,
	rolledBack = ok and out.rolledBack or false, timings = __t, logs = logs, descendants = #game:GetDescendants() }
if result.ok and %s then
	__c = os.clock()
	game:GetService("AssetService"):SavePlaceAsync()
	__t.save = os.clock() - __c
end
__t.total = os.clock() - __started
return result
]]

-- template-like patch: rbxm-delivery's patch (Apply), then package refresh sample, strip, stamp
local function templatePatch(applyPatch: string): string
	applyPatch = string.gsub(applyPatch, "\nexport type ", "\ntype ") -- export only allowed at top level
	return [[
local applyPatch = (function()
]] .. applyPatch .. [[

end)()
return function(ctx)
	local t = {}
	local c = os.clock()
	local out = applyPatch(ctx)
	t.apply = os.clock() - c
	if not out.ok then out.timings = t return out end

	c = os.clock()
	local refreshed, pkg = 0, tonumber(ctx.args.packageId)
	if pkg then
		local InsertService = game:GetService("InsertService")
		for _ = 1, tonumber(ctx.args.packageLoads) or 0 do
			local m = InsertService:LoadAsset(pkg)
			m:Destroy()
			refreshed += 1
		end
	end
	t.packageLoads = refreshed
	t.packageRefresh = os.clock() - c

	c = os.clock()
	local scanned, stripped = 0, 0
	for _, d in game:GetDescendants() do
		scanned += 1
		if d:IsA("PackageLink") then d:Destroy() stripped += 1 end
	end
	for _, d in game:GetDescendants() do
		if d:IsA("PackageLink") then return { ok = false, summary = "PackageLink left at " .. d:GetFullName() } end
	end
	t.strip = os.clock() - c

	c = os.clock()
	local info = game:GetService("ReplicatedStorage"):FindFirstChild("Contract")
	info = info and info:FindFirstChild("BuildInfo")
	if not info then return { ok = false, summary = "BuildInfo missing" } end
	info:SetAttribute("DeployedCommit", out.record.commit)
	t.stamp = os.clock() - c

	out.record.timings = t
	out.record.scanned, out.record.stripped = scanned, stripped
	return out
end
]]
end

local applyPatch = lib.readFile(PATCH)
local script = templatePatch(applyPatch)
local args = `\{ allowedRef = "refs/heads/main", packageId = "100711154367262", packageLoads = "{lib.env.PACKAGE_LOADS or "20"}" \}`
local source = string.format(PRELUDE, script, args, "true")
print("patch.luau bytes", #applyPatch, "template patch bytes", #script, "task source bytes", #source, "limit", 1048576)

local input = pack({
	{ "managed.rbxm", lib.readFile((lib.env.BUILD or (DIR .. "/build-v2")) .. "/managed.rbxm") },
	{ "build.json", lib.readFile((lib.env.BUILD or (DIR .. "/build-v2")) .. "/build.json") },
})
print("packed input bytes", #input)

-- upload the Stable-like place as Saved, then patch that version with save
local up = { versionNumber = tonumber(lib.env.V) }
if not up.versionNumber then
	local placeBytes = lib.readFile(lib.env.PLACE or (DIR .. "/stable-v1.rbxl"))
	local s, b = lib.upload(P, placeBytes, "Saved")
	assert(s == 200, lib.json.serialize(b))
	up = b
	print("uploaded stable-v1", #placeBytes, "as version", up.versionNumber)
end

local _, bi = lib.api("POST", `/cloud/v2/universes/{P.universe}/luau-execution-session-task-binary-inputs`, { size = #input })
local put = lib.request("PUT", bi.uploadUri, input, { ["content-type"] = "application/octet-stream" })
assert(put.status == 200, "input upload " .. put.status)

local wall = os.clock()
local t, logs = lib.runTask(P, up.versionNumber, source, { binaryInput = bi.path, timeout = "300s" })
wall = os.clock() - wall
local ts = lib.taskSummary(t, logs)
ts.path = nil
ts.wallSeconds = math.floor(wall * 10) / 10
ts.createTime, ts.updateTime = t.createTime, t.updateTime
lib.show("\n== patch task", ts)

task.wait(10)
print("latest after", lib.latestVersion(P.place))
