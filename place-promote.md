# place-promote: copy, patch and publish Roblox places from CI

Working name. Status: **v0.1.0 built** (`snapshot`, `upload`, `exec`, `rollback`, `promote`,
reports; `src/`), unit and integration tests passing (§8), CI and release workflows
written (`.github/workflows/`) but not yet run: the repo has no remote.

## 1. Problem

Promoting a place (say Dev to Stable, or Stable to Prod) with Open Cloud takes several APIs,
each needing polling, version bookkeeping and error handling:

- there's no server-side copy between places, so a promote is a download then an upload;
- changing a place in the engine means a Luau Execution task, with binary inputs, a save,
  and finding the version that save created;
- a file upload is either Saved or Published, but a save from inside a task always
  publishes (§4.3), so which steps make a version live needs care.

Every team doing this writes the same fragile shell script. place-promote is that script
as one tool, with a report that records every version it touched.

## 2. Responsibilities

place-promote does four things, and records them:

1. **Copy** a place version to another place, byte for byte, without overwriting
   anyone's work.
2. **Run** one patch script on a place version in a Luau Execution task, and save the
   result only if the script says it succeeded.
3. **Roll back** a place to an older version's content, published.
4. **Report** every version it read or created, and what ran on each.

`promote` chains the first three steps, as configured in a file.

**Not its job**
- **What a patch does.** The patch script belongs to the project: it decides which steps
  run, in what order, what counts as success, and how it's built into one file.
  place-promote runs it as a black box behind one contract (§4.3), and treats its inputs
  as opaque bytes and its `record` as opaque data.
- **Building anything.** Inputs and the script are files that already exist when
  place-promote runs.
- **Approvals, scheduling and running tests.** Those belong to the CI system and the
  project. A patch that needs to check something does it inside the script.

## 3. Implementation

Standalone. place-promote calls the Open Cloud APIs directly, with Luau Execution behind
an internal `luauExecution` module. It's written in Lute and installed with Foreman.

- **Lute version:** pinned in `foreman.toml` to a nightly (`1.0.1-nightly.20261120`),
  since 1.0.0 ships no TOML parser.
- **Dependencies:** `pkg.luau` declares Lute's batteries as a GitHub dependency at that
  same tag (`target = "batteries"`), locked in `pkg.lock.luau`. `promote` configs are
  parsed with `@batteries/toml` (verified on the spec's example; bad TOML raises a parse
  error with a position).
- **Running from source:** `lute pkg run <script>` resolves `@batteries` from the lock.
  For plain `lute run`, `lute check` and `lute compile`, `lute pkg install --vendor`
  copies it into `.lpm/` (gitignored) and `.luaurc` aliases `@batteries` there.
- **Distribution:** `lute compile` builds a standalone executable (8 MB), which a GitHub
  release can ship for Foreman. On Windows with **Smart App Control** on, the unsigned
  executable is blocked (Code Integrity events 3033/3077, SAC policy
  `{0283ac0f-…}`), and a folder exclusion doesn't help, because Smart App Control has no
  exclusions: it only accepts signed or reputable binaries. Rojo and Lute run because
  they're signed or known. With Smart App Control off, the executable runs and bundles
  the vendored batteries (verified: it parsed `promote.toml` with no `.lpm/` lookup at
  run time). **Decision:** releases are unsigned `lute compile` executables on GitHub
  releases, installed with Foreman. Smart App Control blocking them is the user's machine
  policy and out of scope; CI runners don't have it on.

## 4. Commands

All commands read the API key from `ROBLOX_API_KEY` (or `--api-key-env NAME`), print
human output by default and JSON with `--format json`. Places are written
`<universeId>/<placeId>`, with an optional `@<version>` (`latest` if omitted).

Exit codes: 0 ok, 1 the patch script returned `ok = false` or errored, or a guard refused,
2 bad usage (including a missing file), 124 timeout, 125 API failure.

### 4.1 `snapshot`

```sh
place-promote snapshot 111/222@latest --out build/source.rbxl
```

Downloads a place version with
`GET /asset-delivery-api/v1/assetId/{placeId}/version/{version}` (scope
`legacy-asset:manage`). Writes the file and a sidecar `source.rbxl.json` with the
universe, place, version number and SHA-256. `latest` is resolved to a number first, so
the sidecar always names a concrete version.

Verified 2026-11-27 (`spikes/RESULTS.md`): with an API key, the endpoint (with or without
`/version/{n}`) returns JSON with a short-lived CDN `location`, and the location serves
the binary `.rbxl`, gzip-encoded since 2026-11-28 (`encoding=gzip` in the location,
`Content-Encoding: gzip` regardless of `Accept-Encoding`; raw the day before). Lute's HTTP
client doesn't decode it, so place-promote does (`src/gzip.luau`, a vendored pure-Luau
inflate, checked against the gzip CRC-32). The response's `roblox-assetversionnumber` header names the version
served, which is how `latest` is resolved: download once without a version, read the
header, and record that number. The header can lag a save by a few seconds, so it's never
used alone to detect a new version (§4.3).

### 4.2 `upload`

```sh
place-promote upload build/source.rbxl --to 444/333 --type saved
```

`POST /universes/v1/{universeId}/places/{placeId}/versions?versionType=Saved|Published`
(scope `universe-places:write`). Prints the new version number (the response's
`versionNumber`). Verified: a download of that version is byte-identical to the upload.
An upload identical to the latest version creates no new version: the API returns the
latest version's number, for Saved and Published alike (verified 2026-11-28). A Published
one still publishes that version, in place (Creator Hub marks it). So an upload doesn't
always create latest + 1: the report marks such an upload `deduplicated`, and a re-upload
publish `inPlace`.
Files over 100 MiB are refused before uploading: the API's limit is about 100 MiB
(100.0 MB uploaded, 105.3 MB didn't), and it rejects larger files with an HTML `400`
page rather than JSON.

**Targets belong to place-promote.** A target lives in a universe with Team Create off
(Team Create is set per experience, so it can't share a universe with a place people
edit), and nobody edits it in Studio. So there's no live session whose unsaved work an
upload could clobber, and place-promote doesn't check for one.

Guard:
- `--expect-latest <n>` refuses if the target's latest version isn't `n`, so two promotes,
  or someone breaking the rule above and saving the target, can't be silently overwritten.

### 4.3 `exec`

```sh
place-promote exec 444/333@57 --script build/patch.luau \
    --input data=build/data.bin --arg mode=strict --save --timeout 240
```

Runs one Luau Execution task on that version, with one patch script.

- **With `--save`** it patches and publishes. The place must name a version, and that
  version must be the latest (below).
- **Without `--save`** it's a dry run: the same task (prelude, inputs, contract) with no
  save, so nothing is published. Its main use is **testing a patch without publishing**,
  e.g. a project's PR CI running a changed patch script against a real Stable version,
  since every task save publishes and there's no other way to try a patch on a real place.
  It can also check a version's contents, though rocale-cli covers plain inspection too.
  A dry run before the real save in a deploy adds nothing: the prelude already refuses to
  save a failed patch, and the script is the same.

**The task environment.** What the script can rely on:

- **One source, at most 1 MiB.** A task runs a single script and can't `require` files
  from a repo, so `--script` must be one self-contained file. place-promote only reads the
  file it's given. The API rejects sources over 1,048,576 bytes (verified; the docs say
  4 MB), and that limit covers the prelude plus the script, so `exec` checks the size
  before creating a task. `loadstring` isn't available, so code can't be shipped as
  data; a task can still `require` a ModuleScript deserialized from a binary input, but
  only by parenting it into the place.
- **One binary input** for everything else the script needs, at most 100 MiB, kept for
  15 minutes. The script receives it as `({...})[1].BinaryInput`, a `buffer`. Outbound
  HTTP is off unless the experience's "Allow HTTP requests" setting is on, and
  place-promote doesn't rely on it.
- **5 minutes** per task, on a headless server where physics and the place's own scripts
  don't run.
- **No plugin APIs.** In particular there's no `ChangeHistoryService` recording, so the
  script can't rely on Studio to roll back a partial change. The save rule below covers
  that.

**Script contract.** The script returns a function. E.g. a patch that strips PackageLinks:

```luau
return function(ctx: {
    inputs: { [string]: buffer },
    args: { [string]: string },
    log: (string) -> (),
}): {
    ok: boolean,
    summary: string?,
    record: { [string]: any }?, -- copied into the report
    rolledBack: boolean?,       -- on failure: whether the place is as it was
}
    local count = 0
    for _, link in game:GetDescendants() do
        if link:IsA("PackageLink") then
            link:Destroy()
            count += 1
        end
    end
    -- check the result before claiming success
    for _, link in game:GetDescendants() do
        if link:IsA("PackageLink") then
            return { ok = false, summary = `PackageLink left at {link:GetFullName()}` }
        end
    end
    return { ok = true, summary = `stripped {count} PackageLinks`, record = { stripped = count } }
end
```

- **Wrapping:** place-promote puts the script behind a prelude in one task source, as
  `local main = (function() <script> end)()`, and calls the function it returns with
  `inputs`, `args` and `log`. The script shares nothing else with the prelude. (A bare
  `(function() ... end)()` after a statement that ends in a call parses as calling that
  result, so the wrapper is always an assignment.) Luau only allows `export type` at the
  top level, so place-promote rewrites a script's top-level `export type` to `type` when
  wrapping it; exports mean nothing in a task.
- **Directives:** `--!` directives only apply at the top of a task's source, so the ones
  inside the script are ignored (verified). The prelude starts with `--!native`, which
  covers the wrapped script too (verified: a buffer loop ran 4.3× faster). A script can
  also mark functions `@native`, which works inside the wrapper.
- **Timeout:** `--timeout <seconds>` is sent as the task's `timeout` in Duration form
  (`"240s"`; verified, other forms are rejected). A task that exceeds it fails with
  `DEADLINE_EXCEEDED`, and `exec` exits 124.
- **Inputs:** each `--input name=path` becomes a named buffer. place-promote never reads
  them; it records their SHA-256 in the report. A task takes only one binary input
  (verified), so place-promote packs them into one with a simple length-prefixed format
  and the prelude unpacks it. Upload flow: `POST /cloud/v2/universes/{u}/luau-execution-session-task-binary-inputs`
  with `{size}`, `PUT` the bytes to the returned `uploadUri`, pass the returned `path` as
  the task's `binaryInput`. An input expires 15 minutes after it's created (verified), so
  place-promote creates it right before the task and re-creates it if rate-limit waits
  could outlast it.
- **Args:** each `--arg name=value` is passed as a string, as are the config's
  `patch.args` (§4.5).
- **Failure:** a script that returns `ok = false` or errors fails the run. One that errors
  counts as `rolledBack = false`, since place-promote can't know what it changed. Either
  way nothing is saved, so `rolledBack` only goes in the report, as a hint for whoever
  reads the failure.
- **Save:** with `--save`, the prelude calls `AssetService:SavePlaceAsync()` only after
  the script returned `ok = true`, and **as its last action**. The script never saves
  itself, so a failed or partial patch never becomes a version. Verified: a task that
  changes the place and errors or returns without saving leaves no version, but a save
  lands immediately and an error after it doesn't undo it, so nothing that can fail may
  run after the save.
- **A task's save publishes.** Verified in Creator Hub's version history: every version
  saved from a task (14 of them, with and without option tables, including ones whose
  task errored after saving) is marked published, while Saved uploads aren't. There is
  no known way to save from a task without publishing, and `SavePlaceAsync` ignores
  unknown options. So `exec --save` makes the patched version live at once, and the save
  rule above is the only thing between a failed patch and players. To try a patch without
  publishing, run `exec` without `--save`.
- **`--save` patches only the latest version.** Saving always creates latest + 1 with
  the content of the version the task ran on (verified: a task on @2 while latest was @4
  saved @5 with @2's content), so patching an older version would silently discard the
  newer ones. So `--save` needs an explicit `@version` (exit 2 without one, since "latest"
  could move while the task loads), and refuses with exit 1 before creating any task
  unless that version is the latest. The version you name is the version you get, or
  nothing happens; there's no separate `--expect-latest` for `exec`. Deliberately
  patching an older version (superseding newer ones) isn't supported until someone needs
  it. In a chain the version comes from the previous step: `upload` reports the version it
  created (`steps[0].version` with `--format json`), which `exec @<n> --save` then patches.
- **Dry runs need no version.** Without `@version`, the task runs on latest and its path
  names the concrete version, which the report records; no download scope is needed.
- **The result is checked before saving.** The prelude JSON-encodes the script's `record`
  and refuses (`ok = false`) one that can't be encoded or is over 1 MB, so the task can't
  fail on its return value after it has already published.
- **Version after save.** `SavePlaceAsync` returns nothing and `game.PlaceVersion` keeps
  the loaded version (verified). place-promote reads latest before the task and, after it
  completes, polls the version header until it's above that number. That's sound because
  targets are tool-owned and the latest-version check already rules out another writer.
- **Result:** the script's `ok`, `summary`, `record` and `rolledBack`, the task logs
  (`GET .../logs?view=STRUCTURED`), and with `--save` the new version number.

### 4.4 `rollback`

```sh
place-promote rollback 444/333@118 --expect-latest 120
```

Re-publishes an **older** version's content: downloads @118 and uploads it as Published,
byte for byte, as a new version (latest + 1). Creator Hub's "Restore" only saves a version,
and publishing it otherwise needs Studio, so this is how CI rolls a place back within
itself.

- **Older versions only.** The version must be older than the latest; otherwise it's bad
  usage (exit 2), since there's nothing to roll back to.
- **`--expect-latest` is required:** a rollback states what it replaces, and refuses
  (exit 1) if the place moved since. The report records `from` (the version restored) and
  `replaced` (the latest it replaced).
- **Identical content:** if the older version's bytes equal the latest's, the upload is
  de-duplicated and publishes the latest in place (§4.2); the report says `inPlace`.

Verified for the mechanism (a Published re-upload) with `universe-places:write`: the file
is byte-identical, and the engine sees a Studio-published place's unions, MeshParts,
SurfaceAppearances, PackageLinks and terrain unchanged in the copy (§9.4).

**Not here:** publishing new content. That's `promote` (the patch's save, or `[publish]`) or
`upload --type published`. A task-save strategy was dropped: it re-serializes the place, so
it isn't byte-identical, and it saves nothing worth having below 100 MiB. The Assets API's
`PATCH /assets/v1/assets/{placeId}` with `published: true` also takes a file and needs
`universe:publish`, so it adds nothing either.

### 4.5 `promote`

The composite, driven by a file so CI stays short:

```toml
# promote.toml
[from]
place = "111/222"
version = "latest"

[to]
place = "444/333"

[patch]
script = "build/patch.luau"
inputs = { data = "build/data.bin" }
args = { mode = "strict" }
timeout = 240

[artifacts]
snapshot-result = "build/result.rbxl"   # download the final version
```

```sh
place-promote promote promote.toml --report build/promote.json
```

Steps:
1. Resolve `from` to a concrete version (by downloading it) and record `to`'s latest.
2. Upload the copy to `to`, refusing if `to` moved since step 1: **as Saved** when there's
   a `[patch]` (for the patch to work on), **as Published** with `[publish]`, else as Saved.
3. With `[patch]`: `exec` the patch script with `--save` on the version step 2 created
   (which must still be the latest). The save publishes.
4. Download the result if `artifacts.snapshot-result` is set.

`[patch]` and `[publish]` are exclusive: the patch's save publishes, so `[publish]` with
`[patch]` is a config error. `[publish]` takes no keys. Without either, the copy is left
Saved and unpublished. Unknown sections and keys are errors, so a typo can't silently skip
a step. Paths are relative to the working directory.

Any failed step stops the run, and nothing is published unless every earlier step passed.
The Saved versions a failed run leaves behind are harmless: they're not published, and
the next run uploads on top of them. A patch can't be staged unpublished (§4.3), so its
checks belong in the script, which runs before the save. A plain copy-and-publish is
`[from]`, `[to]` and `[publish]`, usually with `from.version` pinned to a version an earlier
report recorded. If the copy's bytes equal `to`'s latest, the upload creates no version
(`deduplicated` in the report), though with `[publish]` it still publishes it (§4.2).

## 5. Report

```json
{
  "tool": "place-promote 0.1.0",
  "startedAt": "...", "finishedAt": "...",
  "from": { "place": "111/222", "version": 4120, "sha256": "..." },
  "to":   { "place": "444/333", "latestBefore": 56 },
  "steps": [
    { "name": "upload",  "ok": true, "version": 57 },
    { "name": "patch",   "ok": true, "version": 58, "taskId": "...",
      "inputs": { "data": "9b1d...0a" },
      "script": { "path": "build/patch.luau", "sha256": "77e0...4c", "ok": true,
                  "summary": "stripped 41 PackageLinks", "record": { "stripped": 41 } } }
  ],
  "ok": true
}
```

Each command writes the same shape with one step (`--report <file>`, or `--format json` on
stdout), plus `command` and, on failure, `error: { kind, message }`, where `kind` is
`usage`, `refused`, `patch`, `timeout` or `api` (the exit code follows from it). A
`snapshot` also writes a sidecar `<out>.json` with universe, place, version, SHA-256 and
size.

Every created version traces back to the source version, the SHA-256 of the script that
patched it and of each input, and the script's `record`. place-promote copies `record`
as-is, so a project records whatever identifies what it shipped (a commit, a build hash)
without place-promote knowing its shape.

## 6. Reliability

- **Polling:** operations and tasks are polled with backoff, capped by `--timeout`. A task
  that can't load its place fails with `INTERNAL_ERROR` only after about 10 minutes,
  whatever its own timeout, so the poll cap allows for that and reports it as an API
  failure (exit 125), not a patch failure.
- **Rate limits:** Luau Execution allows 5 task creations per minute and 10 unfinished
  tasks per place (both verified to answer `429` when exceeded). On `429`, place-promote
  waits for `Retry-After` (verified present, in seconds, e.g. `5`) and retries; it never
  retries a task that has started running.
- **Idempotence:** `snapshot` and `exec` without `--save` can be retried freely. `upload`
  and `exec --save` create versions, so they're retried only on errors that prove nothing
  was created (connection refused, `5xx` before a response body).
- **Concurrency:** the tool doesn't lock. `--expect-latest` turns a race into a clean
  failure; CI should still run one promote per target at a time.

## 7. Keys

| Command | Scopes |
|---|---|
| `snapshot` | `legacy-asset:manage`. Verified: it can't upload or run tasks, but it **can't be restricted to experiences**, so it reads every place the key's owner can access |
| `upload`, `rollback` | `universe-places:write` on the target (verified for Saved and Published). `rollback` also needs `legacy-asset:manage`, to download the version and read the latest |
| `exec`, including `--save` | `luau-execution-sessions:write` on the place. Verified: it alone runs tasks and saves, and since a task save publishes (§4.3), **this scope can publish**. `exec --save` and `upload --expect-latest` also need `legacy-asset:manage`, to read the latest version from the download header |

`place-version-history-api` answers `403 Scope not authorized` to this key set; the docs
list `universe.place:read` for it (untested). place-promote doesn't need it (§4.3).

**No alternative to `legacy-asset:manage` for downloads** (docs checked 2026-11-28). The
only Open Cloud endpoints that return place content are the two `asset-delivery-api` ones,
both marked Experimental and both needing that scope. The Assets API (`asset:read`) and
the Places API return metadata only. The Place Instance API (`universe.place.instance:read`)
returns instance data capped at 500,000 bytes, not a file. A task can't write out a whole
place either: `SerializeInstancesAsync` makes models, not places, so services, terrain and
the rest of the DataModel wouldn't round-trip.

`--explain-scopes` prints which scopes a command needs, so keys can be made minimal.

## 8. Testing the tool

- Unit tests (`tests/*.test.luau`, `lute test tests`) cover argument and place parsing,
  the HTTP client (key only on apis.roblox.com, `Retry-After`, no retry of creates), and
  `exec` against a fake Open Cloud. The prelude tests compile the real task source with
  `@std/luau` and run it against a fake `game`, so the save rule itself is tested: making
  the prelude save after a failed patch fails three of them.
- `tests/integration.luau` runs the CLI (source, or a compiled binary via
  `PLACE_PROMOTE`) against the test universes; the steps below.
- Integration tests run against two dedicated test universes, mirroring production: a
  source universe with Team Create on (like Dev) and a target universe with it off, so
  every promote crosses universes. Their IDs and the API key come from a gitignored `.env`
  (template: `.env.example`). They use a small place file
  built with Rojo from `tests/fixture/fixture.project.json` (deterministic, so its SHA-256
  is stable for a given Rojo version; keep it free of unions, SurfaceAppearance and the
  other types Open Cloud publishing doesn't handle, and give parts a `CFrame`, never a
  `Position`: Rojo-built parts with `Position` load so slowly in a task that 100k of them
  fail with `INTERNAL_ERROR` after 10 minutes): snapshot, upload, a patch that adds a
  part, checks it's there and is saved (which publishes it), and a check that the new
  version has the part. A second run whose script adds the part and then returns
  `ok = false` must leave no new version, even though the place was changed. Whether a
  version is published can't be read through the APIs used here; it's checked in Creator
  Hub's version history.

## 9. Open questions

Spike results for each are in `spikes/RESULTS.md` (2026-11-27).

1. **Publishing from a task: resolved, inverted.** Every task save publishes, with or
   without options (§4.3). `exec --save` can't save
   without publishing. Still open: whether some undocumented option saves *without*
   publishing; unknown options are ignored, so only a lucky guess or Roblox can say.
2. **Version after save: resolved.** Not returned; found by polling the version header
   (§4.3).
3. **Binary inputs: resolved.** One per task, expiring after 15 minutes; flow in §4.3.
4. **Publish limits: resolved.** Both a byte-identical re-upload and a task save
   (which re-serializes: 107,751 → 286,552 bytes) of a Studio-published place with a
   union, SurfaceAppearances, a package and terrain look identical to the engine, and the
   task-saved copy looked identical to the original in a live server.
5. **Download freshness: resolved.** In a live Team Create session, `latest` is the last
   autosave, which caught changes 1–3 minutes after they were made; autosaves aren't
   published, and closing Studio with nothing new saved nothing. A promote taken from a
   place being edited copies the state of a few minutes ago, so projects should have
   people save explicitly before promoting rather than rely on autosave.
6. **No save after a failure: resolved, with a correction.** No version without a save;
   but a save is immediate and survives a later error, so the prelude saves last (§4.3).
7. **Script size: resolved.** 1 MiB for prelude plus script (§4.3).
8. **Config format: resolved.** Lute's batteries (nightly) include `toml` (§3).
9. **Distribution: decided.** Unsigned compiled executables on GitHub releases, for
   Foreman (§3).

## 10. Milestones

- **v0.1.0 (built; the first release):** `snapshot`; `upload` with `--expect-latest`;
  `exec` with inputs, args and `--save` (latest version only); `rollback`; `promote` with config files; reports; re-creating a binary input that
  expired while waiting out rate limits; gzip-encoded downloads; CI (type check and unit
  tests, plus the integration test when secrets are set) and a release workflow
  publishing compiled executables for Foreman.
- **Later:** `--explain-scopes`.
- **Later, not needed for the first release:** allow `exec <place>@latest --save` (or no
  version), resolved when the run starts and recorded in the report, for people rerunning
  a patch on a place's current version. It guards the same window as looking the number
  up first; what it gives up is a script stating which version it expects.
