-- Spike 4: publish by upload, the Assets API publish route, and a byte-identical re-upload
-- of a Studio-published place with unions/SurfaceAppearance/terrain/packages.
local lib = require("./lib")
local P = lib.dst

local INSPECT = [[
local counts, details = {}, {}
local function add(k) counts[k] = (counts[k] or 0) + 1 end
for _, d in game:GetDescendants() do
	if d:IsA("PartOperation") then
		add(d.ClassName)
		table.insert(details, `{d.ClassName} {d:GetFullName()} tris={d.TriangleCount} size={d.Size}`)
	elseif d:IsA("SurfaceAppearance") then
		add("SurfaceAppearance")
		local ok, cm = pcall(function() return d.ColorMap end)
		local ok2, cmc = pcall(function() return tostring(d.ColorMapContent.Uri) end)
		table.insert(details, `SurfaceAppearance {d:GetFullName()} ColorMap={ok and cm or "?"} ColorMapContent={ok2 and cmc or "?"}`)
	elseif d:IsA("MeshPart") then
		add("MeshPart")
		table.insert(details, `MeshPart {d:GetFullName()} MeshId={d.MeshId} tris={d.TriangleCount}`)
	elseif d:IsA("PackageLink") then
		add("PackageLink")
		table.insert(details, `PackageLink {d:GetFullName()} {d.PackageId} v{d.VersionNumber}`)
	elseif d:IsA("BaseWrap") then
		add(d.ClassName)
	end
end
local okT, cells = pcall(function() return workspace.Terrain:CountCells() end)
return { placeVersion = game.PlaceVersion, counts = counts, terrainCells = okT and cells or tostring(cells), details = details }
]]

local function inspect(label, p, version)
	local t, logs = lib.runTask(p, version, INSPECT)
	local s = lib.taskSummary(t, logs)
	lib.show("\n== " .. label, s)
	return s
end

-- p. publish the fixture by upload
local fixture = lib.readFile("build/fixture.rbxl")
local s1, b1 = lib.upload(P, fixture, "Published")
lib.show("\n== p. upload fixture as Published", { status = s1, body = b1, latest = lib.latestVersion(P.place) })

-- q. Assets API publish route (PATCH /assets/v1/assets/{id}); expected to need universe:publish
do
	local boundary = "----placepromote" .. tostring(math.random(1e9))
	local req = lib.json.serialize({ assetId = tonumber(P.place), assetType = "Place", published = true })
	local body = table.concat({
		`--{boundary}`, 'Content-Disposition: form-data; name="request"', "", req,
		`--{boundary}`, 'Content-Disposition: form-data; name="fileContent"; filename="fixture.rbxl"',
		"Content-Type: application/octet-stream", "", fixture, `--{boundary}--`, "",
	}, "\r\n")
	local s, b = lib.api("PATCH", `/assets/v1/assets/{P.place}`, body, { ["content-type"] = `multipart/form-data; boundary={boundary}` })
	lib.show("\n== q. Assets API PATCH published=true", { status = s, body = b })
end

-- r. art round trip
local artBytes, artInfo = lib.download(lib.art.place)
local artVersion = lib.latestVersion(lib.art.place)
print("\nart latest", artVersion, #artBytes, lib.sha256(artBytes))
local s2, b2 = lib.upload(P, artBytes, "Published")
lib.show("== r. upload art bytes to target as Published", { status = s2, body = b2 })
local back = lib.download(P.place, b2.versionNumber)
print("target copy identical to art bytes:", back == artBytes, lib.sha256(back))
lib.writeFile("build/spike04-art.rbxl", artBytes)

local a = inspect(`r. art source @{artVersion}`, lib.art, artVersion)
local c = inspect(`r. target copy @{b2.versionNumber}`, P, b2.versionNumber)
print("\ninspection identical:", lib.json.serialize({ a.results[1].counts, a.results[1].details, a.results[1].terrainCells })
	== lib.json.serialize({ c.results[1].counts, c.results[1].details, c.results[1].terrainCells }))
