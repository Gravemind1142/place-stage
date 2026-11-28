--!strict
-- Place version uploads (spec §4.2; scope universe-places:write).

local failure = require("./failure")
local openCloud = require("./openCloud")

type Client = openCloud.Client

export type VersionType = "Saved" | "Published"

local places = {}

-- The API's limit is about 100 MiB (100.0 MB uploaded, 105.3 MB was refused with an HTML
-- page), so larger files are refused before uploading.
places.MAX_UPLOAD_BYTES = 100 * 1024 * 1024

function places.upload(client: Client, universe: string, placeId: string, bytes: string, versionType: VersionType): number
	if #bytes > places.MAX_UPLOAD_BYTES then
		failure.raise("usage", `the place file is {#bytes} bytes; Open Cloud uploads are limited to 100 MiB ({places.MAX_UPLOAD_BYTES} bytes)`)
	end
	local path = `/universes/v1/{universe}/places/{placeId}/versions?versionType={versionType}`
	local r = client:request("POST", path, bytes, { ["content-type"] = "application/octet-stream" }, "create")
	local body = client:expect(`upload to {universe}/{placeId} as {versionType}`, r, 200)
	local v = typeof(body) == "table" and tonumber(body.versionNumber)
	if not v then
		failure.raise("api", `upload to {universe}/{placeId}: no versionNumber in the response`)
	end
	return v :: number
end

return places
