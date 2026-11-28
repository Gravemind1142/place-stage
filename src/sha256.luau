--!strict
local crypto = require("@lute/crypto")

-- Lowercase hex SHA-256 of a string or buffer.
return function(data: string | buffer): string
	local digest = crypto.digest(crypto.hash.sha256, data :: any)
	local out = table.create(buffer.len(digest))
	for i = 0, buffer.len(digest) - 1 do
		out[i + 1] = string.format("%02x", buffer.readu8(digest, i))
	end
	return table.concat(out)
end
