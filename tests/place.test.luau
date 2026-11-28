local test = require("@std/test")
local place = require("../src/place")

test.case("parses places with and without versions", function(check)
	local r = place.parse("111/222")
	assert(r)
	check.eq(r.universe, "111")
	check.eq(r.place, "222")
	check.eq(r.version, nil)
	check.eq((place.parse("111/222@latest") :: any).version, nil)
	check.eq((place.parse("111/222@57") :: any).version, 57)
end)

test.case("rejects malformed places", function(check)
	for _, bad in { "222", "a/b", "111/222@", "111/222@x", "111/222/3", "111/222@-1" } do
		check.eq((place.parse(bad)), nil)
	end
end)

test.case("formats a place with a concrete version", function(check)
	local r = place.parse("1/2") :: any
	check.eq(place.format(r), "1/2")
	check.eq(place.format(r, 9), "1/2@9")
end)
