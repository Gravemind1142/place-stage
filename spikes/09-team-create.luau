-- Spike 9: which versions a Team Create session produced, and which markers each contains.
-- Baseline: source latest was 6 after spike 03 (task save "o").
local lib = require("./lib")
local S = lib.src
local latest = lib.latestVersion(S.place)
print("source latest", latest)
local CHECK = [[return { v = game.PlaceVersion, m1 = workspace:FindFirstChild("TCMarker1") ~= nil, m2 = workspace:FindFirstChild("TCMarker2") ~= nil }]]
for v = 6, latest do
	local bytes = lib.download(S.place, v)
	local t, logs = lib.runTask(S, v, CHECK)
	local s = lib.taskSummary(t, logs)
	lib.show(`@{v} ({#bytes} bytes)`, s.results and s.results[1] or s.error or s)
end
