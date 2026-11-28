--!strict
-- Open Cloud Luau Execution (spec §4.3; scope luau-execution-sessions:write).

local failure = require("./failure")
local openCloud = require("./openCloud")

type Client = openCloud.Client

export type Task = {
	path: string,
	state: string,
	error: { code: string?, message: string? }?,
	output: { results: { any }? }?,
	createTime: string?,
	updateTime: string?,
}

export type Clock = {
	now: () -> number,
	sleep: (seconds: number) -> (),
}

local luauExecution = {}

-- A task that can't load its place fails with INTERNAL_ERROR only after about 10 minutes,
-- whatever its own timeout (spec §6), so polling allows for that on top of the timeout.
luauExecution.LOAD_FAILURE_ALLOWANCE = 12 * 60

local function defaultClock(): Clock
	return {
		now = function(): number
			return os.time()
		end,
		sleep = function(seconds: number)
			require("@std/task").wait(seconds)
		end,
	}
end

-- Uploads one binary input and returns its resource path. Inputs expire 15 minutes after
-- creation, so create them right before the task.
function luauExecution.createInput(client: Client, universe: string, bytes: string): string
	local status, body, r = client:json("POST", `/cloud/v2/universes/{universe}/luau-execution-session-task-binary-inputs`, { size = #bytes }, "create")
	client:expect("create binary input", r, 200)
	if status ~= 200 or typeof(body) ~= "table" or typeof(body.uploadUri) ~= "string" or typeof(body.path) ~= "string" then
		failure.raise("api", "create binary input: no uploadUri or path in the response")
	end
	local put = client:request("PUT", body.uploadUri, bytes, { ["content-type"] = "application/octet-stream" }, "idempotent")
	if put.status < 200 or put.status >= 300 then
		failure.raise("api", `upload binary input: HTTP {put.status}`)
	end
	return body.path
end

export type CreateOptions = {
	universe: string,
	place: string,
	version: number?,
	source: string,
	binaryInput: string?,
	timeoutSeconds: number,
}

function luauExecution.create(client: Client, options: CreateOptions): Task
	local path = `/cloud/v2/universes/{options.universe}/places/{options.place}`
		.. (if options.version then `/versions/{options.version}` else "")
		.. "/luau-execution-session-tasks"
	local body: { [string]: any } = { script = options.source, timeout = `{options.timeoutSeconds}s` }
	if options.binaryInput then
		body.binaryInput = options.binaryInput
	end
	local _, decoded, r = client:json("POST", path, body, "create")
	client:expect("create Luau Execution task", r, 200)
	if typeof(decoded) ~= "table" or typeof(decoded.path) ~= "string" then
		failure.raise("api", "create Luau Execution task: no path in the response")
	end
	return decoded :: Task
end

local function finished(t: Task): boolean
	return t.state ~= "QUEUED" and t.state ~= "PROCESSING" and t.state ~= "STATE_UNSPECIFIED"
end

-- Polls until the task finishes or `capSeconds` pass. Returns the final task, or the last
-- one seen and false on giving up.
function luauExecution.wait(client: Client, t: Task, capSeconds: number, clock: Clock?): (Task, boolean)
	local c = clock or defaultClock()
	local started = c.now()
	local delay = 1
	while not finished(t) do
		if c.now() - started > capSeconds then
			return t, false
		end
		c.sleep(delay)
		delay = math.min(delay * 1.5, 5)
		local _, body, r = client:json("GET", "/cloud/v2/" .. t.path)
		if r.status == 200 and typeof(body) == "table" then
			t = body :: Task
		end
	end
	return t, true
end

-- The task's log lines, as "[TYPE] message".
function luauExecution.logs(client: Client, t: Task): { string }
	local out = {}
	local token: string? = nil
	repeat
		local url = "/cloud/v2/" .. t.path .. "/logs?view=STRUCTURED&maxPageSize=10000"
			.. (if token then "&pageToken=" .. token else "")
		local status, body = client:json("GET", url)
		if status ~= 200 or typeof(body) ~= "table" then
			break
		end
		for _, page in body.luauExecutionSessionTaskLogs or {} do
			for _, m in page.structuredMessages or {} do
				local kind = string.gsub(tostring(m.messageType or ""), "^MESSAGE_TYPE_", "")
				table.insert(out, `[{kind}] {m.message}`)
			end
		end
		token = if typeof(body.nextPageToken) == "string" and body.nextPageToken ~= "" then body.nextPageToken else nil
	until token == nil
	return out
end

-- The version a task ran on, from its path (".../versions/<n>/...").
function luauExecution.versionOf(t: Task): number?
	return tonumber(string.match(t.path, "/versions/(%d+)/"))
end

return luauExecution
