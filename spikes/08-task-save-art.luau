-- Spike 8: publish the art copy by a task save (the Stable deploy's real path), then compare.
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst
local before = lib.latestVersion(P.place)
local t, logs = lib.runTask(P, 19, 'game:GetService("AssetService"):SavePlaceAsync() return "saved"')
local s = lib.taskSummary(t, logs) s.path = nil
lib.show("== task save of @19", s)
local after = before
for _ = 1, 15 do
	after = lib.latestVersion(P.place)
	if after > before then break end
	task.wait(2)
end
print("new version", after)
local bytes = lib.download(P.place, after)
local art = lib.download(lib.art.place, 4)
print("bytes", #bytes, "vs art", #art, "identical:", bytes == art)
