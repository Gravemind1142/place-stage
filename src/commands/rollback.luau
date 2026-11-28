--!strict
-- `rollback <place>@<version> --expect-latest <n>` (spec §4.4): re-publishes an older version's
-- content, byte for byte, as a new version (latest + 1). Creator Hub's Restore only saves,
-- and publishing a restored version otherwise needs Studio.
--
-- The version must be older than the latest, and --expect-latest is required: a rollback
-- states what it replaces, and refuses if the place moved since.

local context = require("../context")
local delivery = require("../delivery")
local failure = require("../failure")
local place = require("../place")
local places = require("../places")
local sha256 = require("../sha256")

export type Options = {
	ref: place.Ref,
	expectLatest: number?,
}

return function(ctx: context.Context, options: Options): { [string]: any }
	local ref = options.ref
	if ref.version == nil then
		failure.raise("usage", `rollback needs the version to restore ({place.format(ref)}@<n>)`)
	end
	if options.expectLatest == nil then
		failure.raise("usage", "rollback needs --expect-latest <n>: the version it replaces")
	end
	local version = ref.version :: number
	local expected = options.expectLatest :: number

	local step: { [string]: any } = {
		name = "rollback",
		ok = false,
		place = place.format(ref),
		from = version,
	}
	local latest = delivery.latest(ctx.client, ref.place)
	step.replaced = latest
	if latest ~= expected then
		failure.raise("refused", `{ref.universe}/{ref.place}'s latest version is {latest}, not {expected} (--expect-latest); someone else changed it`, step)
	end
	if version >= latest then
		failure.raise("usage", `{place.format(ref)} isn't older than the latest version ({latest}); there's nothing to roll back to`, step)
	end

	ctx.log(`rolling {ref.universe}/{ref.place} back from {latest} to {version}'s content`)
	local bytes = delivery.download(ctx.client, ref.place, version)
	step.sha256 = sha256(bytes)
	step.size = #bytes
	step.version = places.upload(ctx.client, ref.universe, ref.place, bytes, "Published")
	step.place = place.format(ref, step.version)
	-- identical to the latest version: the API publishes the latest in place (spec §4.2)
	step.inPlace = step.version == latest
	step.ok = true
	return step
end
