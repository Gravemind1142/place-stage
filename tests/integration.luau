--!nonstrict
-- Integration test against the two test universes (CONTRIBUTING.md). Needs .env loaded and the
-- fixture built (`rojo build tests/fixture/fixture.project.json -o build/fixture.rbxl`):
--   set -a; . <(tr -d '\r' < .env); set +a; lute run tests/integration.luau
-- It publishes the target place several times. Set PLACE_PROMOTE to run a compiled binary
-- instead of the source.

local fs = require("@std/fs")
local json = require("@std/json")
local process = require("@std/process")
local sha256 = require("../src/sha256")

local env = process.env
local SRC = `{env.TEST_SOURCE_UNIVERSE_ID}/{env.TEST_SOURCE_PLACE_ID}`
local DST = `{env.TEST_TARGET_UNIVERSE_ID}/{env.TEST_TARGET_PLACE_ID}`
local DIR = "build/it"
fs.createDirectory(DIR, { makeParents = true } :: any)

local failures = 0
local function check(label: string, condition: boolean, detail: any?)
	print((if condition then "  ok   " else "  FAIL ") .. label .. (if not condition and detail then ` ({json.serialize(detail)})` else ""))
	if not condition then
		failures += 1
	end
end

type Run = { code: number, report: any, stderr: string }
local function cli(argv: { string }): Run
	local command = if env.PLACE_PROMOTE then { env.PLACE_PROMOTE } else { "lute", "run", "src/main.luau" }
	for _, a in argv do
		table.insert(command, a)
	end
	table.insert(command, "--format")
	table.insert(command, "json")
	local r = process.run(command)
	local ok, decoded = pcall(json.deserialize, r.stdout)
	return { code = r.exitcode, report = if ok then decoded else nil, stderr = r.stderr }
end

local function write(name: string, contents: string): string
	local path = `{DIR}/{name}`
	fs.writeStringToFile(path, contents)
	return path
end

local fixture = fs.readFileToString("build/fixture.rbxl")
local fixtureSha = sha256(fixture)

print("1. upload the fixture to the source, then snapshot it back")
local up = cli({ "upload", "build/fixture.rbxl", "--to", SRC, "--type", "saved" })
check("upload exits 0", up.code == 0, up.stderr)
local srcVersion = up.report.steps[1].version
local snap = cli({ "snapshot", `{SRC}@{srcVersion}`, "--out", `{DIR}/source.rbxl` })
check("snapshot exits 0", snap.code == 0, snap.stderr)
check("snapshot is byte for byte the fixture", snap.report.steps[1].sha256 == fixtureSha)
local sidecar = json.deserialize(fs.readFileToString(`{DIR}/source.rbxl.json`)) :: any
check("sidecar names the concrete version", sidecar.version == srcVersion, sidecar)

print("2. copy it to the target with --expect-latest")
local latest = cli({ "snapshot", DST, "--out", `{DIR}/target-before.rbxl` }).report.steps[1].version
local wrong = cli({ "upload", `{DIR}/source.rbxl`, "--to", DST, "--type", "saved", "--expect-latest", tostring(latest - 1) })
check("a stale --expect-latest is refused with exit 1", wrong.code == 1 and wrong.report.error.kind == "refused", wrong.report)
local copy = cli({ "upload", `{DIR}/source.rbxl`, "--to", DST, "--type", "saved", "--expect-latest", tostring(latest) })
check("upload exits 0", copy.code == 0, copy.stderr)
local copied = copy.report.steps[1].version
check("it created latest + 1, or de-duplicated into latest if identical", copied == latest + 1 or (copied == latest and copy.report.steps[1].deduplicated == true), copy.report)

print("3. patch it: add a part, check it, save (publishes)")
local addPart = write("add-part.luau", [[
--!nonstrict
export type Ctx = { inputs: { [string]: buffer }, args: { [string]: string }, log: (string) -> () }
return function(ctx: Ctx)
	local part = Instance.new("Part")
	part.Name = ctx.args.name
	part.Anchored = true
	part:SetAttribute("Payload", buffer.tostring(ctx.inputs.payload))
	part.Parent = workspace
	if not workspace:FindFirstChild(ctx.args.name) then
		return { ok = false, summary = "the part isn't there", rolledBack = false }
	end
	ctx.log("added " .. ctx.args.name)
	return { ok = ctx.args.fail ~= "yes", summary = "added " .. ctx.args.name, record = { part = ctx.args.name }, rolledBack = false }
end
]])
local payload = write("payload.bin", "hello from integration")
local noVersion = cli({ "exec", DST, "--script", addPart, "--arg", "name=ItPart", "--input", `payload={payload}`, "--save" })
check("--save without a version is exit 2", noVersion.code == 2, noVersion.report)
local older = cli({ "exec", `{DST}@{copied - 1}`, "--script", addPart, "--arg", "name=ItPart", "--input", `payload={payload}`, "--save" })
check("--save on an older version is refused with exit 1", older.code == 1 and older.report.error.kind == "refused", older.report)
local patched = cli({ "exec", `{DST}@{copied}`, "--script", addPart, "--arg", "name=ItPart", "--input", `payload={payload}`, "--save", "--timeout", "120", "--report", `{DIR}/patch-report.json` })
check("exec --save exits 0", patched.code == 0, { patched.report, patched.stderr })
local step = patched.report.steps[1]
check("it saved latest + 1", step.version == copied + 1, step)
check("the record came back", step.script.record and step.script.record.part == "ItPart", step.script)
check("the script's log is in the report", table.find(step.logs, "[OUTPUT] added ItPart") ~= nil, step.logs)
check("the report file was written", fs.exists(`{DIR}/patch-report.json`))

print("4. dry run on the saved version: the part and its input are there")
local verify = write("verify.luau", [[
return function()
	local part = workspace:FindFirstChild("ItPart")
	return { ok = part ~= nil and part:GetAttribute("Payload") == "hello from integration", summary = "checked" }
end
]])
local dry = cli({ "exec", `{DST}@{step.version}`, "--script", verify })
check("the patched version has the part and payload", dry.code == 0, dry.report)

print("5. a patch that changes the place and returns ok = false saves nothing")
local before = step.version
local bad = cli({ "exec", `{DST}@{before}`, "--script", addPart, "--arg", "name=BadPart", "--arg", "fail=yes", "--input", `payload={payload}`, "--save" })
check("it exits 1 as a patch failure", bad.code == 1 and bad.report.error.kind == "patch", bad.report)
local after = cli({ "snapshot", DST, "--out", `{DIR}/target-after.rbxl` }).report.steps[1].version
check("no new version", after == before, { before = before, after = after })

print("6. rollback: restore the copy's content over the patched version")
local now = after
local stale = cli({ "rollback", `{DST}@{copied}`, "--expect-latest", tostring(now - 1) })
check("a stale --expect-latest is refused", stale.code == 1 and stale.report.error.kind == "refused", stale.report)
local notOlder = cli({ "rollback", `{DST}@{now}`, "--expect-latest", tostring(now) })
check("rolling back to the latest version is bad usage", notOlder.code == 2, notOlder.report)
local rollback = cli({ "rollback", `{DST}@{copied}`, "--expect-latest", tostring(now) })
check("rollback exits 0", rollback.code == 0, { rollback.report, rollback.stderr })
local rolled = rollback.report.steps[1].version
check("it created latest + 1, replacing the latest", rolled == now + 1 and rollback.report.steps[1].replaced == now, rollback.report)
local rolledSnap = cli({ "snapshot", `{DST}@{rolled}`, "--out", `{DIR}/rolled.rbxl` })
check("the rollback is byte for byte the copied version", rolledSnap.report.steps[1].sha256 == fixtureSha, rolledSnap.report)

print("7. promote: copy, patch (publishes), download the result")
local promoteToml = write("promote.toml", string.format(
	'[from]\nplace = "%s"\nversion = %d\n\n[to]\nplace = "%s"\n\n[patch]\nscript = "%s"\ninputs = { payload = "%s" }\nargs = { name = "PromotePart" }\ntimeout = 120\n\n[artifacts]\nsnapshot-result = "%s/promoted.rbxl"\n',
	SRC, srcVersion, DST, addPart, payload, DIR
))
local promoted = cli({ "promote", promoteToml })
check("promote exits 0", promoted.code == 0, { promoted.report, promoted.stderr })
local names = {}
for _, s in (promoted.report and promoted.report.steps) or {} do
	table.insert(names, s.name)
end
check("steps: upload, patch, artifact", table.concat(names, ",") == "upload,patch,artifact", names)
check("from records the pinned source version and its sha256", promoted.report.from.version == srcVersion and promoted.report.from.sha256 == fixtureSha, promoted.report.from)
-- the copy is the fixture, identical to the rollback (latest), so the upload de-duplicates
-- into it and the patch saves latest + 1
check("to records latest before and the published version", promoted.report.to.latestBefore == rolled and promoted.report.to.version == rolled + 1 and promoted.report.to.published == true, promoted.report.to)
check("the identical copy was de-duplicated", promoted.report.steps[1].deduplicated == true, promoted.report.steps[1])
check("the result was downloaded", fs.exists(`{DIR}/promoted.rbxl`))
local promotedCheck = write("verify-promoted.luau", 'return function()\n\treturn { ok = workspace:FindFirstChild("PromotePart") ~= nil and workspace:FindFirstChild("Fixture") ~= nil, summary = "checked" }\nend\n')
local promotedDry = cli({ "exec", `{DST}@{promoted.report.to.version}`, "--script", promotedCheck })
check("the promoted version has the fixture and the patch's part", promotedDry.code == 0, promotedDry.report)

print("8. promote without a patch: one Published upload")
local plainToml = write("plain.toml", string.format('[from]\nplace = "%s"\nversion = %d\n[to]\nplace = "%s"\n[publish]\n', SRC, srcVersion, DST))
local plain = cli({ "promote", plainToml })
check("promote exits 0", plain.code == 0, { plain.report, plain.stderr })
check("one step, a Published upload", plain.report.steps and #plain.report.steps == 1 and plain.report.steps[1].versionType == "Published", plain.report.steps)
local plainVersion = plain.report.to and plain.report.to.version
local plainSnap = cli({ "snapshot", `{DST}@{plainVersion}`, "--out", `{DIR}/plain.rbxl` })
check("the published copy is byte for byte the source", plainSnap.report.steps[1].sha256 == fixtureSha, plainSnap.report)

print(if failures == 0 then "\nall passed" else `\n{failures} failed`)
process.exit(if failures == 0 then 0 else 1)
