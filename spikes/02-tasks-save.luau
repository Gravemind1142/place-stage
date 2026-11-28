-- Spike 2: task basics, saving, and no-save-on-failure, on the target place (Team Create off).
local lib = require("./lib")
local P = lib.dst

local fixture = lib.readFile("build/fixture.rbxl")
local _, up = lib.upload(P, fixture, "Saved")
local base = up.versionNumber
print("uploaded fixture to target as Saved, version", base, "header latest", lib.latestVersion(P.place))

local function run(label, version, script, extra)
	local before = lib.latestVersion(P.place)
	local t0 = os.clock()
	local t, logs = lib.runTask(P, version, script, extra)
	local after = lib.latestVersion(P.place)
	local s = lib.taskSummary(t, logs)
	s.latestBefore, s.latestAfter, s.seconds = before, after, math.floor((os.clock() - t0) * 10) / 10
	lib.show("\n== " .. label, s)
	return s
end

local MARK = [[
local p = Instance.new("Part")
p.Name = "SpikePart"
p.Anchored = true
p.Parent = workspace
]]
local CHECK = [[return { hasPart = workspace:FindFirstChild("SpikePart") ~= nil, placeVersion = game.PlaceVersion, fixture = workspace:FindFirstChild("Fixture") ~= nil }]]

-- a. basics: what the script gets as ..., return values, PlaceVersion
run("a. basics", base, [[
local args = table.pack(...)
local first = args[1]
local keys = {}
if typeof(first) == "table" then for k, v in first do table.insert(keys, `{k}:{typeof(v)}`) end end
print("hello from task")
warn("a warning")
return args.n, typeof(first), table.concat(keys, ","), game.PlaceVersion, game.PlaceId, game.GameId, workspace:FindFirstChild("Fixture") ~= nil, 42, "str", { nested = true }
]])

-- b. modify, return without saving -> expect no new version
run("b. modify, no save", base, MARK .. "return 'changed, not saved'")

-- c. modify then error -> expect FAILED, no new version
run("c. modify then error", base, MARK .. "error('boom after change')")

-- d. modify then SavePlaceAsync() -> expect new version
local d = run("d. modify + SavePlaceAsync()", base, MARK .. [[
local AssetService = game:GetService("AssetService")
local r = table.pack(AssetService:SavePlaceAsync())
local out = { n = r.n, placeVersionAfter = game.PlaceVersion }
for i = 1, r.n do out[i] = tostring(r[i]) .. ":" .. typeof(r[i]) end
return out
]])
if d.latestAfter ~= d.latestBefore then
	run("d'. check saved version " .. d.latestAfter, d.latestAfter, CHECK)
end

-- e. SavePlaceAsync then error -> does the save stick?
run("e. save then error", base, MARK .. [[
game:GetService("AssetService"):SavePlaceAsync()
error("boom after save")
]])

-- f. task on an older version, then save: what number, what content?
local latestNow = lib.latestVersion(P.place)
local older = base - 1
local f = run(`f. save from older version @{older} while latest is @{latestNow}`, older, MARK .. [[
game:GetService("AssetService"):SavePlaceAsync()
return game.PlaceVersion
]])
if f.latestAfter ~= f.latestBefore then
	run("f'. check saved version " .. f.latestAfter, f.latestAfter, CHECK)
end

-- g. task with no version (latest)
run("g. no version in path", nil, CHECK)
