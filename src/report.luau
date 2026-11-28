--!strict
-- The report (spec §5): every version read or created, and what ran on each.

local failure = require("./failure")
local version = require("./version")

export type Report = {
	tool: string,
	command: string,
	startedAt: string,
	finishedAt: string?,
	from: { [string]: any }?, -- promote only
	to: { [string]: any }?, -- promote only
	steps: { { [string]: any } },
	ok: boolean,
	error: { kind: string, message: string }?,
}

local report = {}

local function now(): string
	return os.date("!%Y-%m-%dT%H:%M:%SZ") :: string
end

function report.new(command: string): Report
	return { tool = `place-promote {version}`, command = command, startedAt = now(), steps = {}, ok = false }
end

-- A command's outcome: one step, or promote's { steps, from, to }.
function report.add(r: Report, outcome: { [string]: any })
	if outcome.steps then
		r.from, r.to = outcome.from, outcome.to
		for _, s in outcome.steps do
			table.insert(r.steps, s)
		end
		r.ok = true
	else
		table.insert(r.steps, outcome)
		r.ok = outcome.ok == true
	end
end

function report.fail(r: Report, f: failure.Failure)
	local step = f.step :: any
	if step and step.promote then
		local partial = step.promote
		r.from, r.to = partial.from, partial.to
		for _, s in partial.steps do
			table.insert(r.steps, s)
		end
	elseif step then
		table.insert(r.steps, step)
	end
	r.ok = false
	r.error = { kind = f.kind, message = f.message }
end

function report.finish(r: Report)
	r.finishedAt = now()
end

-- Human-readable lines for the text format.
function report.describe(r: Report): { string }
	local lines = {}
	if r.from then
		table.insert(lines, `from {r.from.place}` .. (if r.from.sha256 then ` (sha256 {r.from.sha256})` else ""))
	end
	for _, s in r.steps do
		if s.name == "snapshot" then
			table.insert(lines, `snapshot {s.place}: {s.size} bytes, sha256 {s.sha256} -> {s.out}`)
		elseif s.name == "upload" and s.ok then
			table.insert(lines, `uploaded {s.file or "the copy"} to {s.place} as {s.versionType}: version {s.version}`)
		elseif s.name == "exec" or s.name == "patch" then
			for _, line in s.logs or {} do
				table.insert(lines, "  " .. line)
			end
			local script = s.script or {}
			if script.ok ~= nil then
				local verdict = if script.ok then "ok" else "FAILED"
				table.insert(lines, `patch {verdict} on {s.place}: {script.summary or "(no summary)"}`)
				if script.ok == false then
					table.insert(lines, `  rolledBack: {tostring(script.rolledBack)}`)
				end
			end
			if s.ok and s.save then
				table.insert(lines, `saved and published version {s.version}`)
			elseif s.ok then
				table.insert(lines, "dry run: nothing saved")
			end
		elseif s.name == "rollback" and s.ok then
			if s.inPlace then
				table.insert(lines, `rolled back: @{s.from}'s content is identical to @{s.replaced}, which is now published in place`)
			else
				table.insert(lines, `rolled back: published @{s.from}'s content as version {s.version}, replacing @{s.replaced}`)
			end
		elseif s.name == "artifact" then
			table.insert(lines, `downloaded {s.place} to {s.path} (sha256 {s.sha256})`)
		end
	end
	if r.to and r.to.version then
		local state = if r.to.published then "published" else "saved, not published"
		table.insert(lines, `{r.to.place} is now at version {r.to.version} ({state})`)
	end
	return lines
end

return report
