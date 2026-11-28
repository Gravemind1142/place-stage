--!nonstrict
local test = require("@std/test")
local fakeCloud = require("./fakeCloud")
local place = require("../src/place")
local rollback = require("../src/commands/rollback")

test.case("re-publishes an older version's bytes as latest + 1", function(check)
	local server = fakeCloud.server({ versions = { [4] = "old", [5] = "new" }, latest = 5 })
	local ctx = fakeCloud.context(server, {})
	local step = rollback(ctx, { ref = place.parse("1/2@4"), expectLatest = 5 })
	check.eq(step.ok, true)
	check.eq(step.name, "rollback")
	check.eq(step.from, 4)
	check.eq(step.replaced, 5)
	check.eq(step.version, 6)
	check.eq(step.inPlace, false)
	check.eq(server.versions[6], "old")
	check.eq(server.uploads[1].versionType, "Published")
end)

test.case("an older version identical to the latest publishes the latest in place", function(check)
	local server = fakeCloud.server({ versions = { [4] = "same", [5] = "same" }, latest = 5 })
	local ctx = fakeCloud.context(server, {})
	local step = rollback(ctx, { ref = place.parse("1/2@4"), expectLatest = 5 })
	check.eq(step.version, 5)
	check.eq(step.inPlace, true)
	check.eq(server.published[5], true)
end)

test.case("refuses before uploading: a stale guard, the latest or a newer version", function(check)
	local cases = {
		{ ref = "1/2@4", expect = 4, kind = "refused" }, -- latest is 5
		{ ref = "1/2@5", expect = 5, kind = "usage" }, -- nothing older to roll back to
	}
	for _, c in cases do
		local server = fakeCloud.server({ versions = { [4] = "old", [5] = "new" }, latest = 5 })
		local ctx = fakeCloud.context(server, {})
		local f = fakeCloud.failed(function()
			rollback(ctx, { ref = place.parse(c.ref), expectLatest = c.expect })
		end)
		check.eq(f and f.kind, c.kind)
		check.eq(#server.uploads, 0)
	end
end)

test.case("needs a version and --expect-latest", function(check)
	local ctx = fakeCloud.context(fakeCloud.server(), {})
	check.eq(fakeCloud.failed(function()
		rollback(ctx, { ref = place.parse("1/2"), expectLatest = 5 })
	end).kind, "usage")
	check.eq(fakeCloud.failed(function()
		rollback(ctx, { ref = place.parse("1/2@4") })
	end).kind, "usage")
end)
