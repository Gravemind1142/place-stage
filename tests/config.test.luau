--!nonstrict
local test = require("@std/test")
local config = require("../src/config")

local FULL = [[
[from]
place = "111/222"
version = "latest"

[to]
place = "444/333"

[patch]
script = "build/patch.luau"
inputs = { data = "build/data.bin" }
args = { mode = "strict" }
timeout = 120

[artifacts]
snapshot-result = "build/result.rbxl"
]]

test.case("parses a patching config", function(check)
	local c, err = config.parse(FULL)
	check.eq(err, nil)
	assert(c)
	check.eq(c.from.ref.place, "222")
	check.eq(c.from.ref.version, nil)
	check.eq(c.to.ref.universe, "444")
	check.eq(c.patch.inputs.data, "build/data.bin")
	check.eq(c.patch.args.mode, "strict")
	check.eq(c.patch.timeoutSeconds, 120)
	check.eq(c.publish, false)
	check.eq(c.artifacts.snapshotResult, "build/result.rbxl")
end)

test.case("a pinned version and a plain copy-and-publish", function(check)
	local c = config.parse('[from]\nplace = "1/2"\nversion = 4120\n[to]\nplace = "3/4"\npublish = true\n')
	assert(c)
	check.eq(c.from.ref.version, 4120)
	check.eq(c.patch, nil)
	check.eq(c.publish, true)
end)

test.case("rejects typos, bad types and unsafe shapes", function(check)
	local base = '[from]\nplace = "1/2"\n[to]\nplace = "3/4"\n'
	for _, bad in {
		base .. "[pach]\nscript = 'x'\n", -- unknown section
		base .. "[patch]\nscipt = 'x'\n", -- unknown key
		base .. "[patch]\ninputs = {}\n", -- missing script
		base .. "[publish]\n", -- the old [publish] section is now [to] publish
		base .. "publish = 'yes'\n", -- publish is a boolean
		base .. "publish = true\n[patch]\nscript = 'x'\n", -- the patch's save publishes
		base .. "publish = false\n[patch]\nscript = 'x'\n", -- and can't be turned off
		base .. "[patch]\nscript = 'x'\ntimeout = 900\n",
		'[from]\nplace = "1/2@5"\n[to]\nplace = "3/4"\n', -- version belongs in [from] version
		'[from]\nplace = "1/2"\n[to]\nplace = "3/4@1"\n',
		'[from]\nplace = "1/2"\n[to]\nplace = "1/2"\n', -- same place
		'[from]\nplace = "1/2"\nversion = "newest"\n[to]\nplace = "3/4"\n',
		'[to]\nplace = "3/4"\n',
		"not toml [",
	} do
		local c, err = config.parse(bad)
		check.eq(c, nil)
		check.neq(err, nil)
	end
end)
