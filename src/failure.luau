--!strict
-- Typed failures and their exit codes (spec §4).

export type Kind = "usage" | "refused" | "patch" | "timeout" | "api"

export type Failure = {
	kind: Kind,
	message: string,
	-- the partial step result, for the report, when there is one
	step: { [string]: any }?,
}

local failure = {}

local EXIT_CODES: { [Kind]: number } = {
	refused = 1, -- a guard refused (--expect-latest, size)
	patch = 1, -- the patch script returned ok = false or errored
	usage = 2, -- bad usage, including a missing file
	timeout = 124,
	api = 125,
}
failure.EXIT_CODES = EXIT_CODES

function failure.raise(kind: Kind, message: string, step: { [string]: any }?): never
	local f: Failure = { kind = kind, message = message, step = step }
	error(f, 0)
end

function failure.is(value: unknown): boolean
	return typeof(value) == "table" and typeof((value :: any).kind) == "string" and EXIT_CODES[(value :: any).kind] ~= nil
end

-- Normalises anything caught by pcall into a Failure. Unknown errors are internal bugs or
-- network errors; they count as API failures (125).
function failure.from(value: unknown): Failure
	if failure.is(value) then
		return value :: Failure
	end
	return { kind = "api", message = tostring(value) }
end

function failure.exitCode(f: Failure): number
	return EXIT_CODES[f.kind]
end

return failure
