-- Spike 11d: does an engine-saved copy of the 10k-part place load faster than the Rojo build?
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst
local before = lib.latestVersion(P.place)
local t0 = os.time()
local t = lib.runTask(P, 30, 'game:GetService("AssetService"):SavePlaceAsync() return "saved"')
print("re-save task", t.state, os.time() - t0, "s")
local v = before
for _ = 1, 30 do v = lib.latestVersion(P.place) if v > before then break end task.wait(2) end
print("engine-saved copy is @" .. v, "bytes", #lib.download(P.place, v))
t0 = os.time()
local t2, logs = lib.runTask(P, v, "local n = 0 for _ in game:GetDescendants() do n += 1 end return n")
local s = lib.taskSummary(t2, logs) s.path = nil s.wallSeconds = os.time() - t0
lib.show("== load engine-saved 10k copy", s)
