-- Spike 11c: upload a place variant (or reuse version V) and run a trivial task on it.
local lib = require("./lib")
local P = lib.dst
local V = tonumber(lib.env.V)
if not V then
	local s, up = lib.upload(P, lib.readFile(lib.env.FILE), "Saved")
	assert(s == 200, lib.json.serialize(up))
	V = up.versionNumber
end
local t0 = os.time()
local t, logs = lib.runTask(P, V, [[
local n, parts, scripts = 0, 0, 0
for _, d in game:GetDescendants() do n += 1 if d:IsA("BasePart") then parts += 1 elseif d:IsA("LuaSourceContainer") then scripts += 1 end end
return { descendants = n, parts = parts, scripts = scripts }
]])
local s = lib.taskSummary(t, logs) s.path = nil
s.wallSeconds = os.time() - t0
lib.show(`== {lib.env.LABEL} @{V}`, s)
