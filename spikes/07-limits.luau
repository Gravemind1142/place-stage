-- Spike 7: timeout format, Retry-After on 429, directives inside the wrapper, upload size
-- limit, binary input lifetime. Needs build/big/big{10,50,100,250}.rbxl: Rojo-built places of
-- incompressible ModuleScripts (base64 of random bytes in comments), about 5 MB each.
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst

local function show(label, v) lib.show("\n== " .. label, v) end
local T0 = os.clock()

-- 7. binary input lifetime: create now, use after > 15 minutes (at the end)
local payload = string.rep("lifetime ", 1000)
local _, bi = lib.api("POST", `/cloud/v2/universes/{P.universe}/luau-execution-session-task-binary-inputs`, { size = #payload })
local put = lib.request("PUT", bi.uploadUri, payload, { ["content-type"] = "application/octet-stream" })
show("7. binary input created", { path = bi.path, put = put.status })

local base = lib.latestVersion(P.place)
local function task1(label, script, extra)
	local t, logs = lib.runTask(P, base, script, extra)
	local s = lib.taskSummary(t, logs)
	s.path = nil
	show(label, s)
	return s
end

-- 5. timeout format
for _, tmo in { "abc", "10", "10s", "PT10S", "2.5s" } do
	local t0 = os.clock()
	local s = task1(`5. timeout = {tmo} (script waits 20 s)`, "task.wait(20) return 'finished'", { timeout = tmo })
	print("   wall seconds", math.floor(os.clock() - t0))
end

-- 6. Retry-After: create tasks back to back until a 429, then print its headers
do
	local path = `/cloud/v2/universes/{P.universe}/places/{P.place}/versions/{base}/luau-execution-session-tasks`
	for i = 1, 8 do
		local status, body, r = lib.api("POST", path, { script = "return 1" })
		if status == 429 then
			local h = {}
			for k, v in r.headers do
				local lk = string.lower(k)
				if string.find(lk, "retry") or string.find(lk, "ratelimit") then h[k] = v end
			end
			show(`6. 429 on create #{i}`, { headers = h, body = body })
			break
		end
		print("   create", i, status)
	end
	task.wait(65) -- let the window clear
end

-- 8. directives inside the wrapped script
local BENCH = [[
local b = buffer.create(1024 * 1024)
local s = 0
for r = 1, 20 do for i = 0, buffer.len(b) - 4, 4 do buffer.writeu32(b, i, i * r) s += buffer.readu32(b, i) end end
]]
local TIMED = "local t = os.clock() (function()\n%s\n%s\nend)() return os.clock() - t"
task1("8a. wrapped, no directive", string.format(TIMED, "", BENCH))
task1("8b. wrapped, --!native inside the wrapper", string.format(TIMED, "--!native", BENCH))
task1("8c. --!native at top, wrapped", "--!native\n" .. string.format(TIMED, "", BENCH))
task1("8d. wrapped, @native function inside", "local t = os.clock() (function()\n@native local function f()\n" .. BENCH .. "\nend f()\nend)() return os.clock() - t")

-- 9. upload size limit (target place; restored to the fixture by the caller afterwards)
for _, mb in { 10, 50, 100, 250 } do
	local bytes = lib.readFile(`build/big/big{mb}.rbxl`)
	local t0 = os.clock()
	local status, body = lib.upload(P, bytes, "Saved")
	local up = math.floor(os.clock() - t0)
	local info = { bytes = #bytes, status = status, body = body, uploadSeconds = up }
	if status == 200 then
		local t1 = os.clock()
		local back = lib.download(P.place, body.versionNumber)
		info.downloadSeconds = math.floor(os.clock() - t1)
		info.identical = back == bytes
		-- can a task load it?
		local t, logs = lib.runTask(P, body.versionNumber, "return #game:GetService('ServerStorage').Big:GetChildren()")
		local ts = lib.taskSummary(t, logs)
		info.task = { state = ts.state, results = ts.results, error = ts.error }
	end
	show(`9. upload {mb} MB`, info)
	if status ~= 200 then break end
end

-- 7 (end). wait until 16 minutes after the binary input was created, then use it
local wait = 16 * 60 - (os.clock() - T0)
if wait > 0 then
	print(`\nwaiting {math.floor(wait)} s for the binary input to pass 15 minutes`)
	task.wait(wait)
end
task1(`7. use binary input after {math.floor((os.clock() - T0) / 60)} min`,
	"local i = ({...})[1] return i and buffer.len(i.BinaryInput) or 'no input'", { binaryInput = bi.path })
