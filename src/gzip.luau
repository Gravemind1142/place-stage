--!strict
-- Reads gzip (RFC 1952) data. The asset-delivery CDN serves place files gzip-encoded
-- (`Content-Encoding: gzip`, `encoding=gzip` in the location) and Lute's HTTP client doesn't
-- decode it, so downloads are decoded here and checked against the CRC-32 and size trailer.

local inflate = require("./vendor/unzip/inflate")
local crc32 = require("./vendor/unzip/crc")

local gzip = {}

function gzip.isGzip(data: string): boolean
	return string.byte(data, 1) == 0x1f and string.byte(data, 2) == 0x8b
end

function gzip.decompress(data: string): string
	local b = buffer.fromstring(data)
	local n = buffer.len(b)
	assert(n >= 18 and gzip.isGzip(data), "not gzip data")
	assert(buffer.readu8(b, 2) == 8, "gzip: unknown compression method")
	local flags = buffer.readu8(b, 3)
	local pos = 10
	if bit32.btest(flags, 4) then -- FEXTRA
		pos += 2 + buffer.readu16(b, pos)
	end
	local function skipString()
		while buffer.readu8(b, pos) ~= 0 do
			pos += 1
		end
		pos += 1
	end
	if bit32.btest(flags, 8) then -- FNAME
		skipString()
	end
	if bit32.btest(flags, 16) then -- FCOMMENT
		skipString()
	end
	if bit32.btest(flags, 2) then -- FHCRC
		pos += 2
	end
	local expectedCrc = buffer.readu32(b, n - 8)
	local expectedSize = buffer.readu32(b, n - 4)
	local body = buffer.create(n - 8 - pos)
	buffer.copy(body, 0, b, pos, n - 8 - pos)
	local out = inflate(body, expectedSize)
	assert(buffer.len(out) % 2 ^ 32 == expectedSize, "gzip: size doesn't match the trailer")
	assert(crc32(out) == expectedCrc, "gzip: CRC-32 doesn't match the trailer")
	return buffer.tostring(out)
end

return gzip
