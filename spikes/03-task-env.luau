-- Spike 3: save timing, save options, environment (HTTP, native), binary inputs, script size.
local lib = require("./lib")
local task = require("@std/task")
local P = lib.dst

local function run(label, version, script, extra, p)
	p = p or P
	local before = lib.latestVersion(p.place)
	local t0 = os.clock()
	local t, logs = lib.runTask(p, version, script, extra)
	local after = lib.latestVersion(p.place)
	local s = lib.taskSummary(t, logs)
	s.latestBefore, s.latestAfter, s.seconds = before, after, math.floor((os.clock() - t0) * 10) / 10
	lib.show("\n== " .. label, s)
	return s
end

local base = lib.latestVersion(P.place)

-- h. when does a save land? Save, then wait 25 s; poll latest from outside meanwhile.
do
	local path = `/cloud/v2/universes/{P.universe}/places/{P.place}/versions/{base}/luau-execution-session-tasks`
	local before = lib.latestVersion(P.place)
	local _, t = lib.api("POST", path, { script = [[
game:GetService("AssetService"):SavePlaceAsync()
print("saved at", os.clock())
task.wait(25)
return "done"
]] })
	local seen = {}
	while t.state == "QUEUED" or t.state == "PROCESSING" do
		task.wait(3)
		local _, nt = lib.api("GET", "/cloud/v2/" .. t.path)
		t = nt
		table.insert(seen, `{t.state}:{lib.latestVersion(P.place)}`)
	end
	lib.show("\n== h. save then wait 25s (state:latest while polling)", { before = before, seen = seen, final = t.state })
end

-- i. two saves in one task
run("i. two saves", base, [[
local A = game:GetService("AssetService")
A:SavePlaceAsync()
Instance.new("Folder", workspace).Name = "Second"
A:SavePlaceAsync()
return "two saves"
]])

-- j. SavePlaceAsync option keys: which are accepted?
for _, opts in { "{ Foo = 1 }", "{ Publish = true }", "{ publish = true }", "{ IsPublished = true }", "{ VersionType = 'Published' }" } do
	run("j. SavePlaceAsync(" .. opts .. ")", base, `local ok, e = pcall(function() game:GetService("AssetService"):SavePlaceAsync({opts}) end) return ok, tostring(e)`)
end

-- k. outbound HTTP
run("k. outbound HTTP", base, [[
local H = game:GetService("HttpService")
local okE, enabled = pcall(function() return H.HttpEnabled end)
local ok, e = pcall(function() return H:GetAsync("https://example.com") end)
local ok2, e2 = pcall(function() return H:RequestAsync({ Url = "https://example.com", Method = "GET" }) end)
return { httpEnabled = tostring(enabled), getOk = ok, get = string.sub(tostring(e), 1, 200), reqOk = ok2, req = string.sub(tostring(typeof(e2) == "table" and e2.StatusCode or e2), 1, 200) }
]])

-- l. does --!native at the top of task source take effect? Same hot loop, with and without.
local LOOP = [[
local function work()
	local x = 0
	for i = 1, 30_000_000 do x = (x + i * 3) % 1_000_003 end
	return x
end
local t = os.clock() work() return os.clock() - t
]]
run("l1. hot loop, no directive", base, LOOP)
run("l2. hot loop, --!native", base, "--!native\n" .. LOOP)
run("l3. hot loop, --!native after a comment line", base, "-- prelude\n--!native\n" .. LOOP)

-- m. binary input: create, upload, read in task
do
	local payload = string.rep("place-promote binary input ", 40000) .. "\0\1\2\255"
	local status, bi = lib.api("POST", `/cloud/v2/universes/{P.universe}/luau-execution-session-task-binary-inputs`, { size = #payload })
	lib.show("\n== m. create binary input", { status = status, path = bi.path, size = bi.size, hasUploadUri = bi.uploadUri ~= nil,
		uploadHost = bi.uploadUri and string.match(bi.uploadUri, "^https://([^/]+)") })
	if status == 200 then
		local r = lib.request("PUT", bi.uploadUri, payload, { ["content-type"] = "application/octet-stream" })
		print("upload PUT", r.status, string.sub(r.body, 1, 200))
		print("expected sha256", lib.sha256(payload), #payload)
		run("m. task reads BinaryInput", base, [[
local input = ({...})[1]
local keys = {}
for k, v in input do table.insert(keys, `{k}:{typeof(v)}`) end
local b = input.BinaryInput
return table.concat(keys, ","), buffer.len(b), buffer.readu8(b, buffer.len(b) - 1), buffer.readstring(b, 0, 27)
]], { binaryInput = bi.path })
	end
end

-- n. script size: just under and just over 4 MB (4,000,000 and 4 MiB variants)
for _, size in { 3_990_000, 4_100_000, 4_194_304 + 10 } do
	local pad = "--" .. string.rep("x", size - 40) .. "\nreturn 'size ok'"
	run(`n. script of {#pad} bytes`, base, pad)
end

-- o. save in the source universe (Team Create on, no one in a session)
do
	local S = lib.src
	run("o. save in Team Create universe", lib.latestVersion(S.place), [[
game:GetService("AssetService"):SavePlaceAsync()
return "saved"
]], nil, S)
end
