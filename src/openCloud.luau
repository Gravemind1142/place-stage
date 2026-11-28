--!strict
-- A small Open Cloud HTTP client (spec §6): adds the API key to apis.roblox.com requests
-- only, waits out 429s with Retry-After, and retries server errors only for requests that
-- can't have created anything.

local json = require("@std/json")
local failure = require("./failure")

local BASE = "https://apis.roblox.com"

export type Response = { status: number, headers: { [string]: string }, body: string }
export type Transport = (url: string, options: { method: string, headers: { [string]: string }, body: string? }) -> Response

-- "idempotent": safe to repeat on 5xx or a connection error (GETs, re-PUTting the same
-- bytes). "create": creates something, so only a 429 (which proves nothing was created)
-- is retried.
export type RetryMode = "idempotent" | "create"

export type Options = {
	apiKey: string,
	transport: Transport?,
	sleep: ((seconds: number) -> ())?,
	log: ((message: string) -> ())?,
	maxRateLimitWaits: number?,
}

export type Client = {
	request: (self: Client, method: string, url: string, body: string?, headers: { [string]: string }?, mode: RetryMode?) -> Response,
	json: (self: Client, method: string, url: string, body: any?, mode: RetryMode?) -> (number, any, Response),
	expect: (self: Client, what: string, response: Response, ...number) -> any,
}

local openCloud = {}
openCloud.BASE = BASE

local function defaultTransport(): Transport
	local net = require("@std/net")
	return function(url, options)
		local r = net.request(url, options :: any)
		return { status = r.status, headers = r.headers, body = r.body }
	end
end

local function header(response: Response, name: string): string?
	local lower = string.lower(name)
	for k, v in response.headers do
		if string.lower(k) == lower then
			return v
		end
	end
	return nil
end
openCloud.header = header

-- The most useful error text in an Open Cloud error body, without ever echoing headers.
function openCloud.errorMessage(response: Response): string
	local ok, decoded = pcall(json.deserialize, response.body)
	if ok and typeof(decoded) == "table" then
		local d = decoded :: any
		if typeof(d.message) == "string" and d.message ~= "" then
			return d.message
		end
		if typeof(d.errors) == "table" and d.errors[1] and typeof(d.errors[1].message) == "string" and d.errors[1].message ~= "" then
			return d.errors[1].message
		end
	end
	local text = string.gsub(string.sub(response.body, 1, 200), "%s+", " ")
	return if text == "" or text == " " then "(empty body)" else text
end

function openCloud.new(options: Options): Client
	assert(options.apiKey ~= "", "API key is empty")
	local transport = options.transport or defaultTransport()
	local sleep = options.sleep or function(seconds: number)
		require("@std/task").wait(seconds)
	end
	local log = options.log or function(_: string) end
	local maxWaits = options.maxRateLimitWaits or 20

	local client = {} :: Client

	function client.request(self, method, url, body, headers, mode)
		local h: { [string]: string } = {}
		for k, v in headers or {} do
			h[k] = v
		end
		if string.sub(url, 1, 1) == "/" then
			url = BASE .. url
		end
		if string.sub(url, 1, #BASE) == BASE then
			h["x-api-key"] = options.apiKey
		end
		local retryMode: RetryMode = mode or (if method == "GET" then "idempotent" else "create")

		local waits, serverRetries = 0, 0
		while true do
			local ok, response = pcall(transport, url, { method = method, headers = h, body = body })
			if not ok then
				if retryMode == "idempotent" and serverRetries < 3 then
					serverRetries += 1
					log(`{method} {url}: {response}; retrying`)
					sleep(2 ^ serverRetries)
					continue
				end
				failure.raise("api", `{method} {url} failed: {response}`)
			end
			local r = response :: Response
			if r.status == 429 and waits < maxWaits then
				waits += 1
				local after = tonumber(header(r, "retry-after")) or 5
				log(`rate limited on {method} {url}; waiting {after} s`)
				sleep(math.max(after, 1))
				continue
			end
			if r.status >= 500 and retryMode == "idempotent" and serverRetries < 3 then
				serverRetries += 1
				log(`{method} {url}: {r.status}; retrying`)
				sleep(2 ^ serverRetries)
				continue
			end
			return r
		end
	end

	function client.json(self, method, url, body, mode)
		local payload: string? = nil
		local headers: { [string]: string } = {}
		if body ~= nil then
			payload = json.serialize(body)
			headers["content-type"] = "application/json"
		end
		local r = self:request(method, url, payload, headers, mode)
		local ok, decoded = pcall(json.deserialize, r.body)
		return r.status, if ok then decoded else nil, r
	end

	-- Returns the decoded JSON body if the status is one of the expected ones, else raises
	-- an API failure naming what was attempted.
	function client.expect(self, what, response, ...)
		for _, status in { ... } do
			if response.status == status then
				local ok, decoded = pcall(json.deserialize, response.body)
				return if ok then decoded else nil
			end
		end
		return failure.raise("api", `{what}: HTTP {response.status}: {openCloud.errorMessage(response)}`)
	end

	return client
end

return openCloud
