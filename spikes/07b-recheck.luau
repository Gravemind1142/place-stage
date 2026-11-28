-- Spike 7b: directives inside the wrapper (with the `;` the first run lacked), upload limit between 50 and 105 MB.
local lib = require("./lib")
local P = lib.dst
local base = lib.latestVersion(P.place)
local BENCH = [[
local b = buffer.create(1024 * 1024)
local s = 0
for r = 1, 20 do for i = 0, buffer.len(b) - 4, 4 do buffer.writeu32(b, i, i * r) s += buffer.readu32(b, i) end end
]]
local TIMED = "local t = os.clock();\n(function()\n%s\n%s\nend)()\nreturn os.clock() - t"
local function task1(label, script)
	local t, logs = lib.runTask(P, base, script)
	local s = lib.taskSummary(t, logs) s.path = nil
	lib.show("\n== " .. label, s)
end
task1("8a. wrapped, no directive", string.format(TIMED, "", BENCH))
task1("8b. wrapped, --!native inside the wrapper", string.format(TIMED, "--!native", BENCH))
task1("8c. --!native at top, wrapped", "--!native\n" .. string.format(TIMED, "", BENCH))
task1("8d. wrapped, @native function inside", "local t = os.clock();\n(function()\n@native local function f()\n" .. BENCH .. "\nend f()\nend)()\nreturn os.clock() - t")
for _, mb in { 75, 90 } do
	local bytes = lib.readFile(`build/big/big{mb}.rbxl`)
	local status, body = lib.upload(P, bytes, "Saved")
	lib.show(`\n== 9. upload {mb} MB ({#bytes} bytes)`, { status = status, body = typeof(body) == "table" and body or string.sub(body, 1, 80) })
end
