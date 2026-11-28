-- Spike 1: upload the Rojo fixture as Saved, download it back, compare bytes; look for the version number.
local lib = require("./lib")
local fixture = lib.readFile("build/fixture.rbxl")
print("fixture sha256", lib.sha256(fixture), #fixture)

local _, before, rb = lib.api("GET", `/asset-delivery-api/v1/assetId/{lib.src.place}`)
lib.show("delivery headers", rb.headers)

local status, body = lib.upload(lib.src, fixture, "Saved")
lib.show("upload Saved status", status) lib.show("upload body", body)
local v = body.versionNumber

local latest, info = lib.download(lib.src.place)
print("latest sha256", lib.sha256(latest), #latest, "identical to fixture:", latest == fixture)
local exact = lib.download(lib.src.place, v)
print(`@{v} sha256`, lib.sha256(exact), #exact, "same as latest:", exact == latest)
lib.writeFile("build/spike01-roundtrip.rbxl", latest)

-- candidate version lookups
for _, path in {
	`/place-version-history-api/v1/{lib.src.place}/history`,
	`/place-version-history-api/v1/places/{lib.src.place}/history`,
	`/cloud/v2/universes/{lib.src.universe}/places/{lib.src.place}`,
	`/cloud/v2/universes/{lib.src.universe}/places/{lib.src.place}/versions`,
	`/universes/v1/{lib.src.universe}/places/{lib.src.place}/versions`,
	`/assets/v1/assets/{lib.src.place}/versions?maxPageSize=3`,
	`/assets/v1/assets/{lib.src.place}`,
} do
	local s, b = lib.api("GET", path)
	local text = typeof(b) == "table" and lib.json.serialize(b) or tostring(b)
	print("GET", path, s, string.sub(text, 1, 400))
end
