--!nonstrict
local test = require("@std/test")
local fakeCloud = require("./fakeCloud")
local promote = require("../src/commands/promote")

local BASE = '[from]\nplace = "1/9"\n[to]\nplace = "3/2"\n'
local PATCH = 'return function(ctx) return { ok = true, summary = "patched", record = { mode = ctx.args.mode } } end'

local function run(configText: string, files: { [string]: string }?, server: any?)
	local s = server or fakeCloud.server()
	local f = files or {}
	f["promote.toml"] = configText
	local ctx = fakeCloud.context(s, f)
	return s, ctx
end

test.case("copy then patch: the patch's save publishes", function(check)
	local server, ctx = run(BASE .. '[patch]\nscript = "patch.luau"\nargs = { mode = "strict" }\n[artifacts]\nsnapshot-result = "out.rbxl"\n', { ["patch.luau"] = PATCH })
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(result.from.version, 41)
	check.eq(result.to.latestBefore, 5)
	local names = {}
	for _, s in result.steps do
		table.insert(names, s.name .. (if s.skipped then "(skipped)" else ""))
	end
	check.eq(table.concat(names, ","), "upload,patch,artifact")
	check.eq(server.uploads[1].versionType, "Saved")
	check.eq(server.uploads[1].bytes, "source41") -- byte for byte
	check.eq(result.steps[2].ranOn, 6)
	check.eq(result.steps[2].script.record.mode, "strict")
	check.eq(result.to.version, 7)
	check.eq(result.to.published, true)
	check.eq(server.writes["out.rbxl"], "saved from 6")
end)

test.case("copy and publish without a patch: one Published upload", function(check)
	local server, ctx = run(BASE .. "publish = true\n")
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(#server.uploads, 1)
	check.eq(server.uploads[1].versionType, "Published")
	check.eq(server.published[6], true)
	check.eq(result.to.version, 6)
	check.eq(result.to.published, true)
end)

test.case("promoting bytes the target already has creates no version", function(check)
	local server, ctx = run(BASE, nil, fakeCloud.server({ versions = { [5] = "source41" } }))
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(server.latest, 5)
	check.eq(result.steps[1].deduplicated, true)
	check.eq(result.to.version, 5)
end)

test.case("a plain copy leaves a Saved version, not published", function(check)
	local server, ctx = run(BASE)
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(#server.uploads, 1)
	check.eq(result.to.version, 6)
	check.eq(result.to.published, false)
end)

test.case("a pinned source version is copied", function(check)
	local server, ctx = run('[from]\nplace = "1/9"\nversion = 40\n[to]\nplace = "3/2"\n', nil, fakeCloud.server({ sourceVersions = { [40] = "s40", [41] = "s41" } }))
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(result.from.version, 40)
	check.eq(server.uploads[1].bytes, "s40")
end)

test.case("a failed patch stops the run, publishes nothing, and keeps the steps so far", function(check)
	local server, ctx = run(BASE .. '[patch]\nscript = "patch.luau"\n', { ["patch.luau"] = "return function() return { ok = false, summary = 'no' } end" })
	local f = fakeCloud.failed(function()
		promote(ctx, { configPath = "promote.toml" })
	end)
	check.eq(f and f.kind, "patch")
	check.eq(server.saves, 0)
	check.eq(#server.uploads, 1) -- only the Saved copy
	local partial = f.step.promote
	check.eq(#partial.steps, 2)
	check.eq(partial.steps[1].name, "upload")
	check.eq(partial.steps[2].name, "patch")
	check.eq(partial.steps[2].script.ok, false)
end)

test.case("a bad config is a usage error before any request", function(check)
	local server, ctx = run(BASE .. "[pach]\n")
	local f = fakeCloud.failed(function()
		promote(ctx, { configPath = "promote.toml" })
	end)
	check.eq(f and f.kind, "usage")
	check.eq(#server.uploads, 0)
	local missing = fakeCloud.failed(function()
		promote(ctx, { configPath = "nope.toml" })
	end)
	check.eq(missing and missing.kind, "usage")
end)

test.case("places from the environment, recorded in the report", function(check)
	local server = fakeCloud.server()
	local cfg = '[from]\nplace = "${DEV}"\n[to]\nplace = "${STABLE}"\npublish = true\n'
	local ctx = fakeCloud.context(server, { ["promote.toml"] = cfg }, { DEV = "1/9", STABLE = "3/2" })
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(result.from.place, "1/9@41")
	check.eq(result.to.place, "3/2")
	check.eq(server.uploads[1].versionType, "Published")
end)

test.case("an unset variable or the API key's is a usage error before any request", function(check)
	local cfg = '[from]\nplace = "${DEV}"\n[to]\nplace = "3/2"\n'
	local server = fakeCloud.server()
	local f = fakeCloud.failed(function()
		promote(fakeCloud.context(server, { ["promote.toml"] = cfg }), { configPath = "promote.toml" })
	end)
	check.eq(f and f.kind, "usage")
	check.eq(f and f.message, "promote.toml: [from] place: ${DEV} is not set")
	f = fakeCloud.failed(function()
		promote(fakeCloud.context(server, { ["promote.toml"] = cfg }, { DEV = "1/9" }), { configPath = "promote.toml", apiKeyEnv = "DEV" })
	end)
	check.eq(f and f.kind, "usage")
	check.eq(f and f.message, "promote.toml: [from] place: ${DEV} is the API key's variable, which can't be substituted")
	check.eq(#server.uploads, 0)
end)

test.case("--from-version overrides [from] version and the report says so", function(check)
	local server, ctx = run('[from]\nplace = "1/9"\nversion = 41\n[to]\nplace = "3/2"\npublish = true\n', nil, fakeCloud.server({ sourceVersions = { [40] = "s40", [41] = "s41" } }))
	local result = promote(ctx, { configPath = "promote.toml", fromVersion = 40 })
	check.eq(result.from.version, 40)
	check.eq(result.from.versionSource, "command-line")
	check.eq(result.from.place, "1/9@40")
	check.eq(server.uploads[1].bytes, "s40")
	check.eq(server.uploads[1].versionType, "Published") -- the rest of the config still applies
end)

test.case("--from-version latest overrides a pinned [from] version", function(check)
	local server, ctx = run('[from]\nplace = "1/9"\nversion = 40\n[to]\nplace = "3/2"\n', nil, fakeCloud.server({ sourceVersions = { [40] = "s40", [41] = "s41" } }))
	local result = promote(ctx, { configPath = "promote.toml", fromVersion = "latest" })
	check.eq(result.from.version, 41)
	check.eq(result.from.versionSource, "command-line")
	check.eq(server.uploads[1].bytes, "s41")
end)

test.case("without --from-version the report says the version came from the config", function(check)
	local _, ctx = run(BASE)
	local result = promote(ctx, { configPath = "promote.toml" })
	check.eq(result.from.versionSource, "config")
end)

test.case("a failed run still records where the source version came from", function(check)
	local _, ctx = run(BASE, nil, fakeCloud.server({ sourceVersions = { [41] = "s41" } }))
	local f = fakeCloud.failed(function()
		promote(ctx, { configPath = "promote.toml", fromVersion = 99 })
	end)
	check.neq(f, nil)
	check.eq(f.step.promote.from.versionSource, "command-line")
	check.eq(f.step.promote.from.place, "1/9@99")
end)
