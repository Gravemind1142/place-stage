-- Shared helpers for the API spikes. Run spikes from the repo root with .env loaded:
--   set -a; . <(tr -d '\r' < .env); set +a; lute run spikes/<name>.luau
local net = require("@std/net")
local json = require("@std/json")
local process = require("@std/process")
local task = require("@std/task")
local crypto = require("@lute/crypto")
local fs = require("@std/fs")

local lib = {}

lib.json = json
lib.env = process.env
local KEY = process.env.ROBLOX_API_KEY
assert(KEY and KEY ~= "", "ROBLOX_API_KEY not set")
local BASE = "https://apis.roblox.com"

lib.src = { universe = process.env.TEST_SOURCE_UNIVERSE_ID, place = process.env.TEST_SOURCE_PLACE_ID }
lib.art = { universe = process.env.TEST_SOURCE_UNIVERSE_ID, place = process.env.TEST_ART_PLACE_ID }
lib.dst = { universe = process.env.TEST_TARGET_UNIVERSE_ID, place = process.env.TEST_TARGET_PLACE_ID }

function lib.sha256(s: string): string
	local d = crypto.digest(crypto.hash.sha256, s)
	local out = table.create(buffer.len(d))
	for i = 0, buffer.len(d) - 1 do
		out[i + 1] = string.format("%02x", buffer.readu8(d, i))
	end
	return table.concat(out)
end

-- Raw request. Never logs the key.
function lib.request(method: string, url: string, body: string?, headers: { [string]: string }?)
	local h = headers or {}
	if string.sub(url, 1, #BASE) == BASE then
		h["x-api-key"] = KEY
	end
	return net.request(url, { method = method, headers = h, body = body })
end

function lib.api(method: string, path: string, body: any?, headers: { [string]: string }?)
	local h = headers or {}
	local payload = body
	if typeof(body) == "table" then
		payload = json.serialize(body)
		h["content-type"] = "application/json"
	end
	local r = lib.request(method, BASE .. path, payload, h)
	local ok, decoded = pcall(json.deserialize, r.body)
	return r.status, ok and decoded or r.body, r
end

function lib.show(label: string, v: any)
	print(label, typeof(v) == "table" and json.serialize(v) or tostring(v))
end

-- Download a place version ("latest" if nil). Returns bytes, info.
function lib.download(placeId: string, version: (number | string)?)
	local path = `/asset-delivery-api/v1/assetId/{placeId}`
	if version then
		path ..= `/version/{version}`
	end
	local status, info = lib.api("GET", path)
	assert(status == 200, `download {placeId}@{version}: {status} {json.serialize(info)}`)
	local f = lib.request("GET", info.location)
	assert(f.status == 200, `cdn {f.status}`)
	return f.body, info
end

-- Latest version number, from the asset-delivery response header.
function lib.latestVersion(placeId: string): number
	local status, info, r = lib.api("GET", `/asset-delivery-api/v1/assetId/{placeId}`)
	assert(status == 200, `latestVersion {status} {json.serialize(info)}`)
	return tonumber(r.headers["roblox-assetversionnumber"]) :: number
end

-- Upload bytes as a place version. Returns status, body.
function lib.upload(p, bytes: string, versionType: string)
	return lib.api(
		"POST",
		`/universes/v1/{p.universe}/places/{p.place}/versions?versionType={versionType}`,
		bytes,
		{ ["content-type"] = "application/octet-stream" }
	)
end

-- Create a Luau Execution task; poll until done. Returns final task, logs.
function lib.runTask(p, version: number?, script: string, extra: { [string]: any }?)
	local path = `/cloud/v2/universes/{p.universe}/places/{p.place}`
	if version then
		path ..= `/versions/{version}`
	end
	path ..= "/luau-execution-session-tasks"
	local body = { script = script }
	for k, v in extra or {} do
		body[k] = v
	end
	local status, t
	while true do
		status, t = lib.api("POST", path, body)
		if status == 429 then
			print("  429 on create; waiting 15s")
			task.wait(15)
		else
			break
		end
	end
	if status ~= 200 then
		return { createStatus = status, createBody = t }, nil
	end
	local started = os.time() -- wall clock; os.clock() is CPU time and barely moves while polling
	while t.state == "QUEUED" or t.state == "PROCESSING" do
		task.wait(2)
		local s, nt = lib.api("GET", "/cloud/v2/" .. t.path)
		if s == 200 then
			t = nt
		elseif s ~= 429 then
			print("  poll", s, json.serialize(nt))
		end
		if os.time() - started > 900 then
			print("  gave up polling after 900 s; last state", t.state)
			break
		end
	end
	local _, logs = lib.api("GET", "/cloud/v2/" .. t.path .. "/logs?view=STRUCTURED")
	return t, logs
end

function lib.taskSummary(t, logs)
	local out = { state = t.state, path = t.path, error = t.error, results = t.output and t.output.results,
		createStatus = t.createStatus, createBody = t.createBody }
	if logs and logs.luauExecutionSessionTaskLogs then
		local msgs = {}
		for _, l in logs.luauExecutionSessionTaskLogs do
			for _, m in l.structuredMessages or {} do
				table.insert(msgs, `[{m.messageType}] {m.message}`)
			end
		end
		out.logs = msgs
	end
	return out
end

function lib.writeFile(path: string, s: string)
	fs.writeStringToFile(path, s)
end

function lib.readFile(path: string): string
	return fs.readFileToString(path)
end

return lib
