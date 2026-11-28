-- Spike 4b: inspect art in the source and the byte-identical Published copy (property reads guarded).
local lib = require("./lib")
local INSPECT = [[
local function get(i, p) local ok, v = pcall(function() return i[p] end) return ok and tostring(v) or "n/a" end
local counts, details = {}, {}
local function add(k) counts[k] = (counts[k] or 0) + 1 end
for _, d in game:GetDescendants() do
	local c = d.ClassName
	if d:IsA("PartOperation") then
		add(c) table.insert(details, `{c} {d:GetFullName()} tris={get(d, "TriangleCount")} size={get(d, "Size")} renderFidelity={get(d, "RenderFidelity")}`)
	elseif c == "SurfaceAppearance" then
		add(c) table.insert(details, `SurfaceAppearance {d:GetFullName()} ColorMap={get(d, "ColorMap")} NormalMap={get(d, "NormalMap")}`)
	elseif c == "MeshPart" then
		add(c) table.insert(details, `MeshPart {d:GetFullName()} MeshId={get(d, "MeshId")} TextureID={get(d, "TextureID")} size={get(d, "Size")}`)
	elseif c == "PackageLink" then
		add(c) table.insert(details, `PackageLink {d:GetFullName()} {get(d, "PackageId")} v{get(d, "VersionNumber")}`)
	elseif d:IsA("BaseWrap") then add(c) end
end
local okT, cells = pcall(function() return workspace.Terrain:CountCells() end)
table.sort(details)
return { placeVersion = game.PlaceVersion, counts = counts, terrainCells = okT and cells or tostring(cells), details = details }
]]
local function inspect(label, p, v)
	local t, logs = lib.runTask(p, v, INSPECT)
	local s = lib.taskSummary(t, logs) s.path = nil
	lib.show("\n== " .. label, s)
	return s.results and s.results[1]
end
local artV = tonumber(lib.env.ART_V) local dstV = tonumber(lib.env.DST_V)
local a = inspect(`art source @{artV}`, lib.art, artV)
local c = inspect(`target copy @{dstV}`, lib.dst, dstV)
if a and c then
	print("\ncounts equal:", lib.json.serialize(a.counts) == lib.json.serialize(c.counts),
		"details equal:", table.concat(a.details, "\n") == table.concat(c.details, "\n"), "terrain equal:", a.terrainCells == c.terrainCells)
end
