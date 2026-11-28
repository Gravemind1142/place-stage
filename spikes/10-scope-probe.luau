-- Spike 10: probe what the current ROBLOX_API_KEY can do. Run once per scope configuration.
-- Usage: ROUND=<label> lute run spikes/10-scope-probe.luau
local lib = require("./lib")
local task = require("@std/task")
local S, D = lib.src, lib.dst
local out = { round = lib.env.ROUND or "?" }

local function try(name, f)
	local ok, a, b = pcall(f)
	out[name] = ok and (b ~= nil and `{a} {b}` or tostring(a)) or ("error: " .. string.sub(tostring(a), 1, 160))
end
local function status(method, path, body, headers)
	local s, b = lib.api(method, path, body, headers)
	local msg = typeof(b) == "table" and (b.message or (b.errors and b.errors[1] and b.errors[1].message)) or nil
	return s, msg or ""
end

try("download target", function() return status("GET", `/asset-delivery-api/v1/assetId/{D.place}`) end)
try("download source (other universe)", function() return status("GET", `/asset-delivery-api/v1/assetId/{S.place}`) end)
try("upload Saved to target", function()
	return status("POST", `/universes/v1/{D.universe}/places/{D.place}/versions?versionType=Saved`,
		lib.readFile("build/fixture.rbxl"), { ["content-type"] = "application/octet-stream" })
end)
try("create task on target", function()
	return status("POST", `/cloud/v2/universes/{D.universe}/places/{D.place}/luau-execution-session-tasks`, { script = "return 1" })
end)

-- If tasks work, check whether a save lands. Latest is read with the main key's download
-- scope when available; otherwise compare via the task's own report of PlaceVersion.
local s = status("POST", `/cloud/v2/universes/{D.universe}/places/{D.place}/luau-execution-session-tasks`, { script = "return game.PlaceVersion" })
if s == 200 then
	task.wait(5)
	local before = lib.runTask(D, nil, "return game.PlaceVersion")
	local t, logs = lib.runTask(D, nil, [[
local ok, e = pcall(function() game:GetService("AssetService"):SavePlaceAsync() end)
return ok, tostring(e)
]])
	task.wait(15)
	local after = lib.runTask(D, nil, "return game.PlaceVersion")
	local ts = lib.taskSummary(t, logs)
	out["task save"] = { state = ts.state, results = ts.results, error = ts.error,
		latestBefore = before.output and before.output.results[1], latestAfter = after.output and after.output.results[1] }
end
lib.show("== scope probe", out)
