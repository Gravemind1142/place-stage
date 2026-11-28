--!nonstrict
-- exec end to end against the fake Open Cloud, which runs the real task source.
local test = require("@std/test")
local fakeCloud = require("./fakeCloud")
local place = require("../src/place")
local exec = require("../src/commands/exec")

local OK_SCRIPT = "return function(ctx) return { ok = true, summary = 'patched', record = { n = buffer.len(ctx.inputs.data) } } end"

local function options(overrides)
	local o: any = { ref = place.parse("1/2@5"), script = "patch.luau", inputs = {}, args = {}, save = false, timeoutSeconds = 240 }
	for k, v in overrides or {} do
		o[k] = v
	end
	return o
end

test.case("a saved patch publishes latest + 1 and reports it", function(check)
	local server = fakeCloud.server()
	local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT, ["data.bin"] = "12345" })
	local step = exec(ctx, options({ inputs = { data = "data.bin" }, save = true }))
	check.eq(step.ok, true)
	check.eq(step.ranOn, 5)
	check.eq(step.version, 6)
	check.eq(step.script.record.n, 5)
	check.eq(server.saves, 1)
	check.eq(step.logs[1], "[OUTPUT] hi")
end)

test.case("--save without an explicit version is bad usage, and creates nothing", function(check)
	local server = fakeCloud.server()
	local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT })
	local f = fakeCloud.failed(function()
		exec(ctx, options({ ref = place.parse("1/2"), save = true }))
	end)
	check.eq(f and f.kind, "usage")
	check.eq(server.tasks, 0)
end)

test.case("--save refuses a version that isn't the latest, before any task", function(check)
	local server = fakeCloud.server({ versions = { [5] = "a", [7] = "b" }, latest = 7 })
	local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT })
	local f = fakeCloud.failed(function()
		exec(ctx, options({ save = true }))
	end)
	check.eq(f and f.kind, "refused")
	check.eq(server.tasks, 0)
	check.eq(f and f.step and f.step.latestBefore, 7)
end)

test.case("a failing patch exits as a patch failure and never saves", function(check)
	local server = fakeCloud.server()
	local ctx = fakeCloud.context(server, { ["patch.luau"] = "return function() return { ok = false, summary = 'bad', rolledBack = true } end" })
	local f = fakeCloud.failed(function()
		exec(ctx, options({ save = true }))
	end)
	check.eq(f and f.kind, "patch")
	check.eq(server.saves, 0)
	check.eq(f and f.step and f.step.script.rolledBack, true)
end)

test.case("a dry run without a version runs on latest and saves nothing", function(check)
	local server = fakeCloud.server({ versions = { [9] = "x" }, latest = 9 })
	local ctx = fakeCloud.context(server, { ["patch.luau"] = "return function() return { ok = true } end" })
	local step = exec(ctx, options({ ref = place.parse("1/2") }))
	check.eq(step.ok, true)
	check.eq(step.ranOn, 9)
	check.eq(step.version, nil)
	check.eq(server.saves, 0)
	check.eq(string.find(server.lastTaskUrl, "/versions/", 1, true), nil)
end)

test.case("task errors map to exit kinds", function(check)
	for code, kind in { DEADLINE_EXCEEDED = "timeout", SCRIPT_ERROR = "patch", INTERNAL_ERROR = "api" } do
		local server = fakeCloud.server({ taskError = { code = code, message = "x" } })
		local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT })
		local f = fakeCloud.failed(function()
			exec(ctx, options())
		end)
		check.eq(f and f.kind, kind)
	end
end)

test.case("an input that expired while waiting is uploaded again, once", function(check)
	local server = fakeCloud.server({ expireInputs = 1 })
	local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT, ["data.bin"] = "123" })
	local step = exec(ctx, options({ inputs = { data = "data.bin" } }))
	check.eq(step.ok, true)
	check.eq(step.script.record.n, 3)

	server = fakeCloud.server({ expireInputs = 2 })
	ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT, ["data.bin"] = "123" })
	local f = fakeCloud.failed(function()
		exec(ctx, options({ inputs = { data = "data.bin" } }))
	end)
	check.eq(f and f.kind, "api")
end)

test.case("missing files and oversized sources are usage errors", function(check)
	local server = fakeCloud.server()
	local ctx = fakeCloud.context(server, { ["patch.luau"] = OK_SCRIPT, ["big.luau"] = "return function() return { ok = true } end --" .. string.rep("x", 1048576) })
	for _, o in { { script = "nope.luau" }, { inputs = { data = "nope.bin" } }, { script = "big.luau" } } do
		check.eq((fakeCloud.failed(function()
			exec(ctx, options(o))
		end) or {}).kind, "usage")
	end
	check.eq(server.tasks, 0)
end)
