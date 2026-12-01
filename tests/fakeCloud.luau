--!nonstrict
-- A fake Open Cloud for unit tests: place versions, downloads, uploads, binary inputs, and
-- Luau Execution tasks that run the real task source against a fake `game`.
local json = require("@std/json")
local luau = require("@std/luau")
local openCloud = require("../src/openCloud")

export type Server = {
	versions: { [number]: string }, -- the target place's versions; latest is the highest
	sourceVersions: { [number]: string }, -- any other place downloads from here
	targetPlace: string,
	latest: number,
	saves: number,
	tasks: number,
	uploads: { { versionType: string, bytes: string } },
	taskError: { code: string, message: string }?,
	expireInputs: number?, -- how many task creates reject the binary input as expired
	input: string?,
	lastTaskUrl: string?,
	writes: { [string]: string },
	-- called when a task runs, with the fake game's workspace contents
	onTask: ((source: string) -> ())?,
}

local fakeCloud = {}

function fakeCloud.server(overrides: { [string]: any }?): Server
	local s: any = {
		versions = { [5] = "v5" },
		sourceVersions = { [41] = "source41" },
		targetPlace = "2",
		latest = 5,
		saves = 0,
		tasks = 0,
		uploads = {},
		writes = {},
	}
	for k, v in overrides or {} do
		s[k] = v
	end
	return s
end

local function respond(status: number, body: any, headers: { [string]: string }?): openCloud.Response
	return { status = status, headers = headers or {}, body = if typeof(body) == "string" then body else json.serialize(body) }
end

function fakeCloud.context(server: Server, files: { [string]: string }, env: { [string]: string }?)
	local now = 0
	local task: any = nil
	local transport: openCloud.Transport = function(url, options)
		local deliveryPlace, deliveryVersion = string.match(url, "/asset%-delivery%-api/v1/assetId/(%d+)/?v?e?r?s?i?o?n?/?(%d*)$")
		if deliveryPlace then
			local isTarget = deliveryPlace == server.targetPlace
			local versions = if isTarget then server.versions else server.sourceVersions
			local v = tonumber(deliveryVersion)
			if v == nil then
				v = 0
				for n in versions do
					v = math.max(v, n)
				end
			end
			if versions[v] == nil then
				return respond(404, { errors = { { message = "no such version" } } })
			end
			return respond(200, { location = `https://cdn.example/{deliveryPlace}/{v}` }, { ["roblox-assetversionnumber"] = tostring(v) })
		end
		local cdnPlace, cdnVersion = string.match(url, "^https://cdn%.example/(%d+)/(%d+)$")
		if cdnPlace then
			local versions = if cdnPlace == server.targetPlace then server.versions else server.sourceVersions
			return respond(200, versions[tonumber(cdnVersion)])
		end
		local versionType = string.match(url, "/places/%d+/versions%?versionType=(%a+)$")
		if versionType and options.method == "POST" then
			table.insert(server.uploads, { versionType = versionType, bytes = options.body })
			-- like the real API: bytes identical to the latest version create no new version
			if server.versions[server.latest] ~= options.body then
				server.latest += 1
				server.versions[server.latest] = options.body
			end
			if versionType == "Published" then
				server.published = server.published or {}
				server.published[server.latest] = true
			end
			return respond(200, { versionNumber = server.latest })
		end
		if string.find(url, "task-binary-inputs", 1, true) then
			return respond(200, { path = "universes/1/luau-execution-session-task-binary-inputs/in1", uploadUri = "https://s3.example/up", size = 0 })
		end
		if url == "https://s3.example/up" then
			server.input = options.body
			return respond(200, "")
		end
		if options.method == "POST" and string.find(url, "luau-execution-session-tasks", 1, true) then
			local body = json.deserialize(options.body :: string) :: any
			if body.binaryInput and (server.expireInputs or 0) > 0 then
				server.expireInputs -= 1
				return respond(400, { message = "LuauExecutionSessionTaskBinaryInput with id in1 has expired", code = "INVALID_ARGUMENT" })
			end
			server.tasks += 1
			server.lastTaskUrl = url
			local version = tonumber(string.match(url, "/versions/(%d+)/")) or server.latest
			local path = `universes/1/places/{server.targetPlace}/versions/{version}/luau-execution-sessions/s/tasks/t{server.tasks}`
			if server.onTask then
				server.onTask(body.script)
			end
			if server.taskError then
				task = { path = path, state = "FAILED", error = server.taskError }
			else
				local env = setmetatable({
					game = {
						GetService = function(_, name)
							if name == "AssetService" then
								return {
									SavePlaceAsync = function()
										server.saves += 1
										server.latest += 1
										server.versions[server.latest] = `saved from {version}`
									end,
								}
							end
							return {
								JSONEncode = function(_, v)
									return json.serialize(v)
								end,
							}
						end,
					},
					print = function() end,
				}, { __index = _G })
				local chunk = luau.load(luau.compile(body.script), "task", env)
				local invocation = if body.binaryInput and server.input then { BinaryInput = buffer.fromstring(server.input) } else nil
				local result = chunk(invocation)
				task = { path = path, state = "COMPLETE", output = { results = { json.deserialize(json.serialize(result)) } } }
			end
			return respond(200, { path = path, state = "QUEUED" })
		end
		if string.find(url, "/logs?", 1, true) then
			return respond(200, { luauExecutionSessionTaskLogs = { { structuredMessages = { { message = "hi", messageType = "OUTPUT" } } } } })
		end
		if options.method == "GET" and string.find(url, "/cloud/v2/", 1, true) then
			return respond(200, task)
		end
		error("unexpected request " .. options.method .. " " .. url)
	end
	return {
		client = openCloud.new({ apiKey = "k", transport = transport, sleep = function() end }),
		clock = {
			now = function()
				return now
			end,
			sleep = function(s)
				now += s
			end,
		},
		log = function() end,
		readFile = function(path)
			return files[path]
		end,
		writeFile = function(path, contents)
			server.writes[path] = contents
		end,
		getEnv = function(name)
			return if env then env[name] else nil
		end,
	}
end

function fakeCloud.failed(f: () -> ()): any
	local failure = require("../src/failure")
	local ok, err = pcall(f)
	return if ok then nil else failure.from(err)
end

return fakeCloud
