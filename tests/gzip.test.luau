--!nonstrict
local test = require("@std/test")
local gzip = require("../src/gzip")
local delivery = require("../src/delivery")
local openCloud = require("../src/openCloud")

-- gzip -n of "<roblox! fake place for the gzip test\n"
local SAMPLE = string.gsub("1f8b0800000000000003b329ca4fcac9af5054484bcc4e5528c8494c4e5548cb2f5228c9485548afca2c5028492d2ee10200a24906b426000000", "%x%x", function(h)
	return string.char(tonumber(h, 16))
end)
local PLAIN = "<roblox! fake place for the gzip test\n"

test.case("decodes gzip and checks the trailer", function(check)
	check.eq(gzip.isGzip(SAMPLE), true)
	check.eq(gzip.isGzip(PLAIN), false)
	check.eq(gzip.decompress(SAMPLE), PLAIN)
	-- a corrupted CRC is caught
	local bad = string.sub(SAMPLE, 1, #SAMPLE - 8) .. "\0\0\0\0" .. string.sub(SAMPLE, -4)
	check.eq((pcall(gzip.decompress, bad)), false)
end)

local function client(body: string, encoding: string?)
	return openCloud.new({
		apiKey = "k",
		sleep = function() end,
		transport = function(url)
			if string.find(url, "asset-delivery", 1, true) then
				return { status = 200, headers = { ["roblox-assetversionnumber"] = "3" }, body = '{"location":"https://cdn.example/x"}' }
			end
			return { status = 200, headers = if encoding then { ["Content-Encoding"] = encoding } else {}, body = body }
		end,
	})
end

test.case("downloads decode gzip-encoded CDN bodies, and leave raw ones alone", function(check)
	check.eq((delivery.download(client(SAMPLE, "gzip"), "1")), PLAIN)
	check.eq((delivery.download(client(SAMPLE, nil), "1")), PLAIN) -- by magic, without the header
	check.eq((delivery.download(client(PLAIN, nil), "1")), PLAIN)
end)
