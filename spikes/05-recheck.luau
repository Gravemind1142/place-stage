-- Spike 5: recheck save-then-error (race?), the latest-version header's freshness,
-- native codegen, and loadstring.
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst

local function run(label, version, script)
	local before = lib.latestVersion(P.place)
	local t, logs = lib.runTask(P, version, script)
	task.wait(10) -- let any late save land and the header settle
	local after = lib.latestVersion(P.place)
	local s = lib.taskSummary(t, logs)
	s.latestBefore, s.latestAfter10s = before, after
	s.path = nil
	lib.show("\n== " .. label, s)
	return s
end

local base = lib.latestVersion(P.place)

for i = 1, 3 do
	run(`e{i}. save then error immediately`, base, [[
game:GetService("AssetService"):SavePlaceAsync()
error("boom after save")
]])
end
run("e4. save, wait 5s, error", base, [[
game:GetService("AssetService"):SavePlaceAsync()
task.wait(5)
error("boom 5s after save")
]])

-- header freshness: read latest 10 times in a row
do
	local seen = {}
	for _ = 1, 10 do
		table.insert(seen, lib.latestVersion(P.place))
	end
	lib.show("\n== header latest x10", seen)
end

local BENCH = [[
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function vec()
	local s = 0
	local b = buffer.create(1024 * 1024)
	for r = 1, 20 do for i = 0, buffer.len(b) - 4, 4 do buffer.writeu32(b, i, i * r) s += buffer.readu32(b, i) end end
	return s
end
local t0 = os.clock() fib(30) local t1 = os.clock() vec() local t2 = os.clock()
return { fib = t1 - t0, buffer = t2 - t1 }
]]
run("l1. bench, no directive", base, BENCH)
run("l2. bench, --!native", base, "--!native\n" .. BENCH)
run("l4. loadstring", base, [[
local ok, e = pcall(function() return loadstring("return 1 + 1") end)
return ok, tostring(e)
]])
