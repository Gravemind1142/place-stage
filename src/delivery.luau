--!strict
-- Place downloads through asset-delivery-api (spec §4.1; scope legacy-asset:manage).
-- The `roblox-assetversionnumber` response header names the version served.

local failure = require("./failure")
local gzip = require("./gzip")
local openCloud = require("./openCloud")

type Client = openCloud.Client

export type Located = { version: number, location: string }

local delivery = {}

-- Asks for a version (latest if nil) and returns its number and a short-lived CDN URL.
function delivery.locate(client: Client, placeId: string, version: number?): Located
	local path = `/asset-delivery-api/v1/assetId/{placeId}` .. (if version then `/version/{version}` else "")
	local what = `locate place {placeId}` .. (if version then `@{version}` else " (latest)")
	local _, body, response = client:json("GET", path)
	client:expect(what, response, 200)
	local served = tonumber(openCloud.header(response, "roblox-assetversionnumber"))
	if served == nil then
		failure.raise("api", `{what}: no roblox-assetversionnumber header in the response`)
	end
	if version and served ~= version then
		failure.raise("api", `{what}: asked for version {version} but the API served {served}`)
	end
	if typeof(body) ~= "table" or typeof(body.location) ~= "string" then
		failure.raise("api", `{what}: no location in the response`)
	end
	return { version = served :: number, location = body.location }
end

-- The latest version number. The header can lag a save by a few seconds (spec §4.1).
function delivery.latest(client: Client, placeId: string): number
	return delivery.locate(client, placeId, nil).version
end

-- Downloads a version (latest if nil). Returns the bytes and the concrete version number.
function delivery.download(client: Client, placeId: string, version: number?): (string, number)
	local located = delivery.locate(client, placeId, version)
	local r = client:request("GET", located.location)
	if r.status ~= 200 then
		failure.raise("api", `download place {placeId}@{located.version}: CDN answered HTTP {r.status}`)
	end
	-- The CDN serves places gzip-encoded (verified 2026-11-28; the day before, raw), and the
	-- HTTP client doesn't decode it. A place file starts with "<roblox", never gzip's magic.
	local body = r.body
	local encoding = string.lower(openCloud.header(r, "content-encoding") or "")
	if encoding == "gzip" or gzip.isGzip(body) then
		local ok, decoded = pcall(gzip.decompress, body)
		if not ok then
			failure.raise("api", `download place {placeId}@{located.version}: couldn't decode the gzip body: {decoded}`)
		end
		body = decoded
	end
	return body, located.version
end

return delivery
