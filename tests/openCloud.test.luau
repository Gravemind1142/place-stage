--!nonstrict
local test = require("@std/test")
local openCloud = require("../src/openCloud")
local failure = require("../src/failure")

type Call = { url: string, method: string, headers: { [string]: string } }

local function fake(responses: { openCloud.Response | string }): (openCloud.Client, { Call }, { number })
	local calls: { Call } = {}
	local sleeps: { number } = {}
	local i = 0
	local client = openCloud.new({
		apiKey = "secret-key",
		transport = function(url, options)
			i += 1
			table.insert(calls, { url = url, method = options.method, headers = options.headers })
			local r = responses[i]
			if typeof(r) == "string" then
				error(r)
			end
			return r :: openCloud.Response
		end,
		sleep = function(s)
			table.insert(sleeps, s)
		end,
	})
	return client, calls, sleeps
end

local function ok(body: string?): openCloud.Response
	return { status = 200, headers = {}, body = body or "{}" }
end

test.case("sends the key to apis.roblox.com only", function(check)
	local client, calls = fake({ ok(), ok() })
	client:request("GET", "/asset-delivery-api/v1/assetId/1")
	client:request("GET", "https://cdn.example.com/file")
	check.eq(calls[1].url, "https://apis.roblox.com/asset-delivery-api/v1/assetId/1")
	check.eq(calls[1].headers["x-api-key"], "secret-key")
	check.eq(calls[2].headers["x-api-key"], nil)
end)

test.case("waits for Retry-After on 429, for creates too", function(check)
	local client, calls, sleeps = fake({ { status = 429, headers = { ["Retry-After"] = "7" }, body = "" }, ok() })
	local r = client:request("POST", "/x", "body", nil, "create")
	check.eq(r.status, 200)
	check.eq(#calls, 2)
	check.eq(sleeps[1], 7)
end)

test.case("retries 5xx and connection errors only when idempotent", function(check)
	local client, calls = fake({ { status = 503, headers = {}, body = "" }, "connection reset", ok() })
	check.eq(client:request("GET", "/x").status, 200)
	check.eq(#calls, 3)

	local createClient, createCalls = fake({ { status = 503, headers = {}, body = "" } })
	check.eq(createClient:request("POST", "/x", "b", nil, "create").status, 503)
	check.eq(#createCalls, 1)

	local dropped = fake({ "connection reset" })
	local okCall, err = pcall(function()
		dropped:request("POST", "/x", "b", nil, "create")
	end)
	check.eq(okCall, false)
	check.eq(failure.from(err).kind, "api")
end)

test.case("expect raises an API failure with the body's message", function(check)
	local client = fake({})
	local okCall, err = pcall(function()
		client:expect("do thing", { status = 403, headers = {}, body = '{"errors":[{"message":"Scope not authorized.","code":0}]}' }, 200)
	end)
	check.eq(okCall, false)
	local f = failure.from(err)
	check.eq(f.kind, "api")
	check.eq(string.find(f.message, "Scope not authorized.", 1, true) ~= nil, true)
	check.eq(string.find(f.message, "secret-key", 1, true), nil)
end)
