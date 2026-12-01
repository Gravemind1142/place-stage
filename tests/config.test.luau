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

local function env(vars, forbidden)
	return {
		lookup = function(name)
			return vars[name]
		end,
		forbidden = forbidden or { "ROBLOX_API_KEY" },
	}
end

test.case("substitutes environment variables in every string value", function(check)
	local vars = { DEV = "111/222", STABLE = "444/333", DIR = "build", MODE = "strict", OUT = "result" }
	local c, err = config.parse(
		'[from]\nplace = "${DEV}"\n[to]\nplace = "${STABLE}"\n'
			.. '[patch]\nscript = "${DIR}/patch.luau"\ninputs = { data = "${DIR}/data.bin" }\nargs = { mode = "${MODE}" }\n'
			.. '[artifacts]\nsnapshot-result = "${DIR}/${OUT}.rbxl"\n',
		env(vars)
	)
	check.eq(err, nil)
	assert(c)
	check.eq(c.from.ref.universe, "111")
	check.eq(c.from.ref.place, "222")
	check.eq(c.to.ref.place, "333")
	check.eq(c.patch.script, "build/patch.luau")
	check.eq(c.patch.inputs.data, "build/data.bin")
	check.eq(c.patch.args.mode, "strict")
	check.eq(c.artifacts.snapshotResult, "build/result.rbxl")
end)

test.case("substituted values are validated like any other", function(check)
	local c, err = config.parse('[from]\nplace = "${A}"\n[to]\nplace = "${B}"\n', env({ A = "1/2", B = "1/2" }))
	check.eq(c, nil)
	check.eq(err, "[from] and [to] are the same place")
	c, err = config.parse('[from]\nplace = "${A}"\n[to]\nplace = "3/4"\n', env({ A = "1/2@5" }))
	check.eq(c, nil)
	check.neq(err, nil)
end)

test.case("substitution: escapes, lone dollars, and values aren't rescanned", function(check)
	local e = env({ X = "${Y}", Y = "nope" })
	check.eq(config.substitute("a$${X}b", e), "a${X}b")
	check.eq(config.substitute("$$$${X}", e), "$$${X}")
	check.eq(config.substitute("cost $5 $", e), "cost $5 $")
	check.eq(config.substitute("${X}", e), "${Y}")
	check.eq(config.substitute("", e), "")
	-- keys aren't substituted
	local c, err = config.parse('[from]\nplace = "1/2"\n[to]\nplace = "3/4"\n[patch]\nscript = "p"\nargs = { "${X}" = "v" }\n', e)
	check.eq(err, nil)
	assert(c)
	check.eq(c.patch.args["${X}"], "v")
end)

test.case("substitution errors name the value and the variable", function(check)
	local base = '[to]\nplace = "3/4"\n'
	local cases = {
		{ '[from]\nplace = "${DEV_PLACE}"\n', {}, "[from] place: ${DEV_PLACE} is not set" },
		{ '[from]\nplace = "${DEV_PLACE}"\n', { DEV_PLACE = "" }, "[from] place: ${DEV_PLACE} is empty" },
		{
			'[from]\nplace = "1/2"\n[patch]\nscript = "p"\nargs = { key = "${ROBLOX_API_KEY}" }\n',
			{ ROBLOX_API_KEY = "k" },
			"[patch] args.key: ${ROBLOX_API_KEY} is the API key's variable, which can't be substituted",
		},
		{
			'[from]\nplace = "1/2"\n[patch]\nscript = "${roblox_api_key}"\n',
			{ roblox_api_key = "k" },
			"[patch] script: ${roblox_api_key} is the API key's variable, which can't be substituted",
		},
		{ '[from]\nplace = "${OPEN"\n', {}, "[from] place: unclosed '${' (write '$${' for a literal '${')" },
		{ '[from]\nplace = "${1X}"\n', {}, "[from] place: '${1X}' isn't a valid variable name (write '$${' for a literal '${')" },
		{ '[from]\nplace = "${}"\n', {}, "[from] place: '${}' isn't a valid variable name (write '$${' for a literal '${')" },
	}
	for _, case in cases do
		local c, err = config.parse(case[1] .. base, env(case[2]))
		check.eq(c, nil)
		check.eq(err, case[3])
	end
	-- the --api-key-env variable too
	local c, err = config.parse('[from]\nplace = "${MY_KEY}"\n' .. base, env({ MY_KEY = "k" }, { "ROBLOX_API_KEY", "MY_KEY" }))
	check.eq(c, nil)
	check.eq(err, "[from] place: ${MY_KEY} is the API key's variable, which can't be substituted")
end)

test.case("without an environment, any ${NAME} is unset", function(check)
	local c, err = config.parse('[from]\nplace = "${DEV}"\n[to]\nplace = "3/4"\n')
	check.eq(c, nil)
	check.eq(err, "[from] place: ${DEV} is not set")
end)
