--!strict
-- Place references: `<universeId>/<placeId>[@<version>|@latest]` (spec §4).

export type Ref = {
	universe: string,
	place: string,
	version: number?, -- nil means latest
}

local place = {}

function place.parse(text: string): (Ref?, string?)
	local universe, id, rest = string.match(text, "^(%d+)/(%d+)(.*)$")
	if universe == nil or id == nil then
		return nil, `'{text}' is not a place: expected <universeId>/<placeId>[@version]`
	end
	if rest == "" or rest == "@latest" then
		return { universe = universe, place = id, version = nil }, nil
	end
	local v = string.match(rest :: string, "^@(%d+)$")
	if v == nil then
		return nil, `'{text}': the version must be a number or 'latest'`
	end
	return { universe = universe, place = id, version = tonumber(v) }, nil
end

function place.format(ref: Ref, version: number?): string
	local v = version or ref.version
	return `{ref.universe}/{ref.place}` .. (if v then `@{v}` else "")
end

return place
