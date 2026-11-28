--!nonstrict
-- Runs the real generated task source in Lute, with a fake `game`, to check the save rule:
-- save only when the script returned ok = true, and as the last action.
local test = require("@std/test")
local luau = require("@std/luau")
local prelude = require("../src/prelude")

type Run = { result: any, saves: number, events: { string }, printed: { string } }

local function run(script: string, options: { args: { [string]: string }?, save: boolean?, inputs: { [string]: string }?, saveFails: boolean? }?): Run
	local o = options or {}
	local events: { string } = {}
	local printed: { string } = {}
	local saves = 0
	local fakeGame = {
		GetService = function(_, name: string)
			if name == "AssetService" then
				return {
					SavePlaceAsync = function()
						table.insert(events, "save")
						if o.saveFails then
							error("save failed")
						end
						saves += 1
					end,
				}
			elseif name == "HttpService" then
				return {
					JSONEncode = function(_, value)
						return require("@std/json").serialize(value)
					end,
				}
			end
			error("unexpected service " .. name)
		end,
	}
	local env = setmetatable({
		game = fakeGame,
		events = events,
		print = function(m)
			table.insert(printed, m)
		end,
	}, { __index = _G })
	local source = prelude.source({ script = script, args = o.args or {}, save = o.save == true })
	local chunk = luau.load(luau.compile(source), "task", env)
	local invocation = if o.inputs then { BinaryInput = buffer.fromstring(prelude.pack(o.inputs)) } else nil
	local result = chunk(invocation)
	return { result = result, saves = saves, events = events, printed = printed }
end

test.case("saves only when the script returns ok = true and --save is set", function(check)
	local r = run("return function() return { ok = true, summary = 'fine' } end", { save = true })
	check.eq(r.result.ok, true)
	check.eq(r.result.saved, true)
	check.eq(r.saves, 1)
	check.eq(r.result.summary, "fine")
	check.eq(r.result.protocol, prelude.PROTOCOL)

	r = run("return function() return { ok = true } end", { save = false })
	check.eq(r.result.ok, true)
	check.eq(r.saves, 0)
	check.eq(r.result.saved, false)
end)

test.case("never saves when the script fails, errors or misbehaves", function(check)
	local r = run("return function() return { ok = false, summary = 'nope', rolledBack = true } end", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.result.rolledBack, true)
	check.eq(r.saves, 0)

	r = run("return function() error('boom') end", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.result.rolledBack, false) -- an error means place-promote can't know what changed
	check.eq(string.find(r.result.summary, "boom", 1, true) ~= nil, true)
	check.eq(r.saves, 0)

	r = run("return 42", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.saves, 0)

	r = run("return function() return 'yes' end", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.saves, 0)

	r = run("return function() return { ok = 'true' } end", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.saves, 0)
end)

test.case("a record that can't be encoded fails before saving", function(check)
	local r = run("return function() return { ok = true, record = { f = function() end } } end", { save = true })
	check.eq(r.result.ok, false)
	check.eq(r.saves, 0)
end)

test.case("the save is the last thing the script's work does", function(check)
	local r = run("return function() table.insert(events, 'patch') return { ok = true } end", { save = true })
	check.eq(table.concat(r.events, ","), "patch,save")
end)

test.case("a failing save is reported, not hidden", function(check)
	local r = run("return function() return { ok = true } end", { save = true, saveFails = true })
	check.eq(r.result.ok, true)
	check.eq(r.result.saved, false)
	check.eq(string.find(r.result.saveError, "save failed", 1, true) ~= nil, true)
end)

test.case("inputs, args and log reach the script", function(check)
	local r = run([[
return function(ctx)
	ctx.log("hello")
	return { ok = true, record = {
		a = buffer.tostring(ctx.inputs.a),
		b = buffer.len(ctx.inputs.b),
		mode = ctx.args.mode,
		quote = ctx.args.quote,
	} }
end]], { inputs = { a = "alpha", b = string.rep("\0", 300) }, args = { mode = "strict", quote = "it's \"q\"\n" } })
	check.eq(r.result.ok, true)
	check.eq(r.result.record.a, "alpha")
	check.eq(r.result.record.b, 300)
	check.eq(r.result.record.mode, "strict")
	check.eq(r.result.record.quote, "it's \"q\"\n")
	check.eq(r.printed[1], "hello")
end)

test.case("no inputs gives an empty inputs table", function(check)
	local r = run("return function(ctx) return { ok = next(ctx.inputs) == nil } end")
	check.eq(r.result.ok, true)
end)

test.case("the script can't see the prelude's locals", function(check)
	local r = run("return function() return { ok = __args == nil and __save == nil and __run == nil } end")
	check.eq(r.result.ok, true)
end)

test.case("top-level export type is rewritten so the wrapped script compiles", function(check)
	local r = run("export type Out = { ok: boolean }\nexport type X = number\nreturn function(): Out return { ok = true } end")
	check.eq(r.result.ok, true)
end)

test.case("a statement ending in a call before the script doesn't swallow the wrapper", function(check)
	-- the script's last line is a call; the wrapper's assignment keeps it a separate statement
	local r = run("local t = {}\nlocal function f() return function() return { ok = true } end end\nreturn f()")
	check.eq(r.result.ok, true)
end)

test.case("pack matches what the prelude unpacks", function(check)
	local packed = prelude.pack({ z = "", a = "123" })
	check.eq(string.sub(packed, 1, 4), "PPI1")
	check.eq(#packed, 4 + 4 + (4 + 1 + 4 + 3) + (4 + 1 + 4 + 0))
end)

test.case("the source starts with --!native", function(check)
	local source = prelude.source({ script = "return function() return { ok = true } end", args = {}, save = false })
	check.eq(string.sub(source, 1, 10), "--!native\n")
end)
