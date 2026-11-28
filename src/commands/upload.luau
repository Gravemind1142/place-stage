--!strict
-- `upload <file> --to <place> --type saved|published [--expect-latest <n>]` (spec §4.2).

local context = require("../context")
local delivery = require("../delivery")
local failure = require("../failure")
local place = require("../place")
local places = require("../places")
local sha256 = require("../sha256")

export type Options = {
	file: string,
	to: place.Ref,
	versionType: places.VersionType,
	expectLatest: number?,
}

return function(ctx: context.Context, options: Options): { [string]: any }
	local bytes = ctx.readFile(options.file)
	if bytes == nil then
		failure.raise("usage", `can't read '{options.file}'`)
	end
	local to = options.to
	local step: { [string]: any } = {
		name = "upload",
		ok = false,
		place = place.format(to),
		file = options.file,
		sha256 = sha256(bytes :: string),
		size = #(bytes :: string),
		versionType = options.versionType,
	}
	if options.expectLatest then
		local latest = delivery.latest(ctx.client, to.place)
		step.latestBefore = latest
		if latest ~= options.expectLatest then
			failure.raise("refused", `{place.format(to)}'s latest version is {latest}, not {options.expectLatest} (--expect-latest); someone else changed it`, step)
		end
	end
	ctx.log(`uploading {options.file} ({#(bytes :: string)} bytes) to {place.format(to)} as {options.versionType}`)
	step.version = places.upload(ctx.client, to.universe, to.place, bytes :: string, options.versionType)
	step.place = place.format(to, step.version)
	if step.latestBefore and step.version <= step.latestBefore then
		-- identical to the latest version: no new version was created (spec §4.2)
		step.deduplicated = true
	end
	step.ok = true
	return step
end
