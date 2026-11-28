--!strict
-- `snapshot <place>[@version] --out <file>` (spec §4.1).

local json = require("@std/json")
local context = require("../context")
local delivery = require("../delivery")
local place = require("../place")
local sha256 = require("../sha256")

export type Options = { ref: place.Ref, out: string }

return function(ctx: context.Context, options: Options): { [string]: any }
	local ref = options.ref
	ctx.log(`downloading {place.format(ref)}`)
	local bytes, version = delivery.download(ctx.client, ref.place, ref.version)
	local digest = sha256(bytes)
	ctx.writeFile(options.out, bytes)
	local sidecar = {
		universe = ref.universe,
		place = ref.place,
		version = version,
		sha256 = digest,
		size = #bytes,
	}
	ctx.writeFile(options.out .. ".json", json.serialize(sidecar :: any) .. "\n")
	return {
		name = "snapshot",
		ok = true,
		place = place.format(ref, version),
		version = version,
		sha256 = digest,
		size = #bytes,
		out = options.out,
	}
end
