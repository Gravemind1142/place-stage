-- Spike 11b: isolate why the patch task hit INTERNAL_ERROR. Each step on target version V.
local lib = require("./lib")
local P = lib.dst
local V = tonumber(lib.env.V) :: number
local STEP = lib.env.STEP

local function run(label, script, extra)
	local t0 = os.time()
	local t, logs = lib.runTask(P, V, script, extra)
	local s = lib.taskSummary(t, logs)
	s.path = nil
	s.wallSeconds = os.time() - t0
	lib.show("\n== " .. label, s)
end

if STEP == "load" then
	run("trivial task on the 100k-part place", [[
local n, parts = 0, 0
for _, d in game:GetDescendants() do n += 1 if d:IsA("BasePart") then parts += 1 end end
return { descendants = n, parts = parts, scripts = #game:GetService("ReplicatedStorage").Systems:GetChildren() }
]])
elseif STEP == "input" then
	local input = string.rep("x", 385595)
	local _, bi = lib.api("POST", `/cloud/v2/universes/{P.universe}/luau-execution-session-task-binary-inputs`, { size = #input })
	lib.request("PUT", bi.uploadUri, input, { ["content-type"] = "application/octet-stream" })
	run("trivial task with a 385 KB binary input", "return buffer.len(({...})[1].BinaryInput)", { binaryInput = bi.path })
elseif STEP == "source" then
	run("the patch task's source, no input (should fail fast in unpack)", lib.readFile("build/patchtime/source.luau"))
end
