# place-stage: copy, patch and publish Roblox places from CI

How place-stage works today. The Open Cloud behaviour it relies on, and how we found it
out, is in [open-cloud.md](open-cloud.md); sections here link to the findings they depend
on.

## 1. Problem

Promoting a place (say Dev to Stable, or Stable to Prod) with Open Cloud takes several
APIs, each with polling, version bookkeeping and sharp edges:

- there's no server-side copy between places, so a promote is a download then an upload;
- changing a place in the engine means a Luau Execution task, with a binary input, a save,
  and finding the version that save created;
- a file upload is Saved or Published, but a save from inside a task **always publishes**,
  so which steps make a version live needs care.

Every team doing this writes the same fragile shell script. place-stage is that script
as one tool, with a report that records every version it touched.

## 2. Scope

**In scope**
- **Copy** a place version to another place, byte for byte, without overwriting anyone's
  work.
- **Patch** a version: run one patch script on it in a Luau Execution task, and save
  (publish) the result only if the script says it succeeded. Or run it without saving, to
  test a patch.
- **Roll back** a place to an older version's content.
- **Report** every version read or created, and what ran on each.

`promote` chains copy and patch (or copy and publish) from a config file.

**Out of scope**
- **What a patch does.** The patch script belongs to the project: it decides what runs, in
  what order, what counts as success, and how it's built into one file. place-stage runs
  it behind one contract (§4.3), and treats its inputs as opaque bytes and its `record` as
  opaque data.
- **Building anything.** Inputs and the script are files that already exist.
- **Approvals, scheduling and tests.** Those belong to CI and the project. A patch that
  needs to check something does it inside the script.

## 3. Concepts

- **Place reference:** `<universeId>/<placeId>`, optionally `@<version>`; no version means
  the latest.
- **Versions** are numbered per place. Uploads and saves create latest + 1, except an
  upload whose bytes equal the latest version's, which creates nothing and returns the
  latest number ([de-duplication](open-cloud.md#uploads)).
- **Saved and Published:** an upload chooses; a task's save is always Published
  ([saves](open-cloud.md#saving-from-a-task)). A Published upload de-duplicated into the
  latest version publishes that version in place.
- **Targets belong to place-stage.** A target place lives in a universe with Team Create
  off (Team Create is per experience, so it can't share a universe with a place people
  edit), and nobody edits it in Studio. So there's no live session whose unsaved work could
  be overwritten, and place-stage doesn't check for one. The version guards (§4) turn
  anyone breaking this rule into a refused run instead of lost work.

## 4. Commands

Every command reads the API key from `ROBLOX_API_KEY` (or `--api-key-env NAME`), prints
human output by default and the JSON report (§5) with `--format json`, and writes it to a
file with `--report <file>`. Progress goes to stderr.

| Exit code | Meaning |
|---|---|
| 0 | ok |
| 1 | the patch script returned `ok = false` or errored, or a guard refused |
| 2 | bad usage, including a missing file or an invalid config |
| 124 | a timeout |
| 125 | an Open Cloud failure |

### 4.1 `snapshot`

```sh
place-stage snapshot 111/222@latest --out build/source.rbxl
```

Downloads a version (`GET /asset-delivery-api/v1/assetId/{place}[/version/{n}]`, then the
short-lived CDN `location` it returns), decodes gzip if the CDN sent it
([gzip](open-cloud.md#downloads)), and writes the file plus a sidecar `<out>.json` with the
universe, place, concrete version, SHA-256 and size. `latest` resolves through the
`roblox-assetversionnumber` response header, so the sidecar always names a number.

### 4.2 `upload`

```sh
place-stage upload build/source.rbxl --to 444/333 --type saved --expect-latest 56
```

`POST /universes/v1/{universe}/places/{place}/versions?versionType=Saved|Published`.
Reports the version number the API returns.

- **`--expect-latest <n>`** (optional) refuses (exit 1) if the target's latest version
  isn't `n`. It's for scripted chains that read the latest in an earlier step; `promote`
  does the same internally.
- **Files over 100 MiB** are refused (exit 2) before uploading: the API's limit is about
  100 MiB, and it answers larger files with an HTML page instead of JSON
  ([limits](open-cloud.md#uploads)).
- **De-duplication:** if the bytes equal the latest version's, no version is created; with
  `--expect-latest` the report marks the step `deduplicated`.

### 4.3 `exec`

```sh
place-stage exec 444/333@57 --script build/patch.luau \
    --input build=build/managed.rbxm --arg mode=strict --save --timeout 240
```

Runs one patch script on a version in one Luau Execution task.

- **With `--save`** it patches and publishes. The place must name a version (exit 2
  without one, since "latest" could move while the task loads), and that version must be
  the latest, or it refuses (exit 1) before creating any task: a save always creates
  latest + 1 with the patched version's content, so patching an older one would discard
  the newer versions ([saves](open-cloud.md#saving-from-a-task)). The version you name is
  the version you get, or nothing happens. In a chain, it comes from the previous step:
  `upload` reports the version it created.
- **Without `--save`** it's a dry run: the same task, nothing saved, nothing published. Its
  main use is testing a patch without publishing, e.g. in a project's PR CI against a real
  version, since every task save publishes. It needs no version (the report records the
  one the task ran on) and only the Luau Execution scope.

**The task environment.** What a patch script can rely on, beyond a normal server script
([tasks](open-cloud.md#tasks)):
- **One source, at most 1 MiB** including place-stage's prelude; checked before creating
  the task. `loadstring` works only if the place has `ServerScriptService.LoadStringEnabled`
  on (off by default).
- **One binary input** carries every `--input`, at most 100 MiB, valid for 15 minutes.
- **5 minutes** at most (`--timeout`, default 300), on a headless server where physics and
  the place's own scripts don't run, with no plugin APIs (so no ChangeHistoryService to roll
  back a partial change; the save rule below covers that).
- **No outbound HTTP** unless the experience allows HTTP requests.

**The script contract.** The script returns a function, called with a context, that
returns a result:

```luau
return function(ctx: {
    inputs: { [string]: buffer }, -- each --input name=path
    args: { [string]: string },   -- each --arg name=value
    log: (string) -> (),          -- goes to the task's logs and the report
}): {
    ok: boolean,
    summary: string?,
    record: { [string]: any }?,   -- copied into the report as is
    rolledBack: boolean?,         -- on failure: whether the place is as it was
}
    local count = 0
    for _, link in game:GetDescendants() do
        if link:IsA("PackageLink") then
            link:Destroy()
            count += 1
        end
    end
    return { ok = true, summary = `stripped {count} PackageLinks`, record = { stripped = count } }
end
```

**The prelude.** place-stage builds the task's source from the script:
1. `--!native` first, which makes the whole source native, the script included (a
   directive inside the script is ignored).
2. The script, wrapped as `local main = (function() <script> end)()`, first, so it can't
   see the prelude's locals. (A bare `(function() … end)()` after a statement ending in a
   call would parse as calling its result.)
3. Unpacking the inputs: they're packed into the one binary input as `"PSI1"`, a u32 count,
   then per input (sorted by name) u32 name length, name, u32 data length, data, all
   little-endian.
4. Calling `main(ctx)` in `pcall`. A script that errors, or returns anything but a table
   with a boolean `ok`, fails with `rolledBack = false`, since place-stage can't know what
   it changed. A `record` that can't be JSON-encoded, or is over 1 MB, fails too, so the
   task can't fail on its return value after it has published.
5. **The save, last, and only after `ok = true` with `--save`.** A save lands at once and
   publishes, and an error after it doesn't undo it; a task that changes the place without
   saving leaves no version. So nothing that can fail runs after the save, and the script
   never saves itself.

**After the task.** The new version: `SavePlaceAsync` returns nothing, so place-stage
polls the version header until it's above the version read before the task (the header
lags a save by seconds). That's sound because targets are tool-owned and the latest-version
check rules out another writer. The step reports the script's `ok`, `summary`, `record`
and `rolledBack`, the task's logs, the SHA-256 of the script and of each input, and the
new version. Task failures map to exit codes: `DEADLINE_EXCEEDED` 124; `SCRIPT_ERROR`
(e.g. the script doesn't compile) and `OUTPUT_SIZE_LIMIT_EXCEEDED` 1; anything else 125.

### 4.4 `rollback`

```sh
place-stage rollback 444/333@118 --expect-latest 120
```

Re-publishes an **older** version's content, byte for byte: downloads it and uploads it as
Published, creating latest + 1. Creator Hub's Restore only saves a version, and publishing
it otherwise needs Studio, so this is how CI rolls a place back within itself.

- **Older versions only:** a version that isn't older than the latest is bad usage
  (exit 2).
- **`--expect-latest` is required:** a rollback states what it replaces, and refuses
  (exit 1) if the place moved. The report records `from` and `replaced`.
- If the older version's bytes equal the latest's, the upload de-duplicates and publishes
  the latest in place (`inPlace` in the report).

Publishing new content isn't `rollback`'s job: that's `promote` or
`upload --type published`.

### 4.5 `promote`

```sh
place-stage promote promote.toml --report build/promote.json
```

```toml
[from]
place = "111/222"
version = "latest"        # or a number, e.g. one an earlier report recorded

[to]
place = "444/333"
# publish = true          # or, instead of [patch]: copy and publish as is

[patch]                   # copy, then patch: the patch's save publishes
script = "build/patch.luau"
inputs = { build = "build/managed.rbxm" }
args = { mode = "strict" }
timeout = 240

[artifacts]
snapshot-result = "build/result.rbxl"   # download the final version
```

Steps:
1. Download `from` (resolving `latest`) and record `to`'s latest version.
2. Upload the copy, refusing if `to` moved since step 1: as **Saved** with `[patch]`, as
   **Published** with `[to] publish = true`, else Saved (a plain copy, left unpublished).
3. With `[patch]`: `exec --save` on the version step 2 created, which must still be the
   latest.
4. With `artifacts.snapshot-result`: download the final version.

**`--from-version <n>|latest`** (optional) replaces `[from] version` for this run. It's
for promoting a version that differs every run, like Stable → Prod, where the Stable
version to copy comes from the Stable deploy's report (`to.version`). The config (places,
`publish`, `[patch]`) stays committed and reviewed, so the file that was approved is the
file that runs, and only the version is passed:

```toml
# deploy/prod.toml: no [from] version, it's passed per run
[from]
place = "444/333"         # Stable

[to]
place = "555/666"         # Prod
publish = true
```

```sh
place-stage promote deploy/prod.toml --from-version 4120 --report build/prod-report.json
```

Nothing else in the config can be overridden on the command line. The report records the
version used (`from.version`) and where it came from (`from.versionSource`: `config` or
`command-line`), so the report alone says what ran.

Publishing is always opted into, never implied by a missing section: without `[patch]`, a
config that doesn't say `publish = true` leaves the copy unpublished, so a deleted or
forgotten `[patch]` can't publish an unpatched copy. With `[patch]`, `publish` is an
error either way, since the patch's save always publishes. Unknown sections and
keys are errors, so a typo can't silently skip a step. Paths are relative to the working
directory. Any failed step stops the run, and the report keeps every step that ran. The
Saved copy a failed patch leaves behind is harmless: unpublished, and the next run uploads
on top of it. A patch can't be staged unpublished, so its checks belong in the script.

**Environment variables.** `${NAME}` inside a string value is replaced with the
environment variable `NAME`, so a committed config can take its places (or any other
string) from CI variables or secrets:

```toml
[from]
place = "${DEV_PLACE}"        # e.g. "111/222"
version = "latest"

[to]
place = "${STABLE_PLACE}"
```

```yaml
- run: place-stage promote deploy/stable.toml
  env:
    DEV_PLACE: ${{ vars.DEV_PLACE }}
    STABLE_PLACE: ${{ secrets.STABLE_PLACE }}
```

- Substitution happens after the TOML is parsed and before it's validated, so substituted
  values are checked like any other. Every string value is substituted, including those in
  `inputs` and `args`; keys, section names and non-string values (`version = 4120`,
  `publish`, `timeout`) aren't.
- A variable that isn't set, or is empty, is a usage error (exit 2) naming it. There are
  no defaults, so a missing secret can't fall back to another place.
- `NAME` is letters, digits and `_`, not starting with a digit. `$${` writes a literal
  `${`; any other `$` is literal. Substituted values aren't scanned again.
- `ROBLOX_API_KEY` and the `--api-key-env` variable can't be substituted (a usage error),
  so the key can't end up in the config or the report.
- **The report records the substituted values**, as it records the config: it names the
  places even when they came from secrets. GitHub masks secrets in logs, not in uploaded
  files, so treat a report as revealing them.

## 5. Report

```json
{
  "tool": "place-stage 0.1.0",
  "command": "promote",
  "startedAt": "2026-11-28T10:00:00Z", "finishedAt": "2026-11-28T10:00:09Z",
  "from": { "place": "111/222@4120", "version": 4120, "versionSource": "config",
            "sha256": "…", "size": 404042 },
  "to":   { "place": "444/333", "latestBefore": 56, "version": 58, "published": true },
  "steps": [
    { "name": "upload", "ok": true, "version": 57, "versionType": "Saved", "sha256": "…" },
    { "name": "patch", "ok": true, "ranOn": 57, "version": 58, "save": true, "taskId": "…",
      "inputs": { "build": "9b1d…" }, "args": { "mode": "strict" },
      "script": { "path": "build/patch.luau", "sha256": "77e0…", "ok": true,
                  "summary": "stripped 41 PackageLinks", "record": { "stripped": 41 } },
      "logs": ["[OUTPUT] …"] }
  ],
  "ok": true
}
```

Other commands write the same shape with one step and no `from`/`to`. On failure, `ok` is
false and `error` is `{ kind, message }`, where `kind` (`usage`, `refused`, `patch`,
`timeout`, `api`) gives the exit code. Every created version traces back to the source
version, the SHA-256 of the script and each input, and the script's `record`, which a
project uses to record what it shipped (a commit, a build hash).

## 6. Reliability

- **Polling:** tasks are polled with backoff. A task that can't load its place fails with
  `INTERNAL_ERROR` only after about 10 minutes whatever its timeout, so polling allows 12
  minutes on top of the timeout, then gives up (exit 124).
- **Rate limits:** on `429`, wait `Retry-After` and retry. Task creation allows 5 a minute
  and 10 unfinished tasks per place.
- **Retries:** `GET`s and binary-input `PUT`s are retried on `5xx` and connection errors;
  requests that create something (uploads, tasks, binary inputs) only on `429`, which
  proves nothing was created. A binary input that expired while waiting is uploaded again,
  once.
- **Concurrency:** no locks. The version guards turn a race into a refused run; CI should
  still run one promote per target at a time.

## 7. Keys

| Command | Scopes |
|---|---|
| `snapshot` | `legacy-asset:manage` |
| `upload` | `universe-places:write` on the target; with `--expect-latest`, also `legacy-asset:manage` |
| `exec` (dry run) | `luau-execution-sessions:write` on the place |
| `exec --save` | `luau-execution-sessions:write` and `legacy-asset:manage` (to read the latest version) |
| `rollback` | `universe-places:write` and `legacy-asset:manage` |
| `promote` | the union of the steps it runs |

Two of these are sharper than they look ([keys](open-cloud.md#keys-and-scopes)):
- **`luau-execution-sessions:write` can publish**, since every task save publishes.
- **`legacy-asset:manage` can't be restricted to experiences**: it downloads every place
  the key's owner can access. It's the only scope that downloads place files.

## 8. Security

- **The key is the boundary.** Whoever holds a key with `luau-execution-sessions:write` or
  `universe-places:write` on a place can publish it, with or without place-stage. Keep
  each CI job's key to the scopes and experiences it needs (§7), in a protected
  environment for anything that reaches players.
- **The patch script runs with that power.** It executes in the target place and its
  result decides whether a save publishes. Only run scripts built by your own CI from
  reviewed code.
- **Reports contain no secrets:** never the key, only versions, hashes, the script's
  `record` and the task's logs. A script that logs secrets puts them in the report, and
  places a `promote` config took from secrets (§4.5) are in it too.
- place-stage sends the key only to `apis.roblox.com`, never to the CDN or storage URLs
  it downloads from and uploads to.
