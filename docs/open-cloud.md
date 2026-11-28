# How Open Cloud behaves for place promotion

place-promote depends on Open Cloud behaviour that the API reference leaves out or gets
wrong. This file records what we found, how we found it, and what re-checks it. For how
Luau Execution tasks behave as a runtime (errors, logs, return values, `loadstring`,
plugin APIs), see studio-run's
[cloud-behavior.md](https://github.com/Gravemind1142/studio-run/blob/main/docs/internals/cloud-behavior.md);
this file covers place versions: downloading, uploading, saving and publishing them.

Last checked: 2026-11-27 and 2026-11-28, against two test experiences (a source with Team
Create on, a target with it off) and one API key.

## Re-checking

- **`tests/integration.luau`** re-checks what place-promote relies on most: byte-for-byte
  copies, the version header, the latest-version guards, save-only-on-success,
  de-duplication and gzip downloads. See [CONTRIBUTING.md](../CONTRIBUTING.md#integration-test).
- **`spikes/`** holds the scripts that found each fact, run once and kept for re-running
  by hand ([spikes/README.md](../spikes/README.md)). The "How we know" column names them.
- **Creator Hub** is the only way to see whether a version is published: the place's
  Version History page has a Published column. Several findings below were read there.

If a finding stops holding, update it and its date here, and [spec.md](spec.md) and the
code if they relied on it.

## Downloads

| Finding | How we know | Check |
|---|---|---|
| `GET /asset-delivery-api/v1/assetId/{place}` (or `/version/{n}`) with an API key returns JSON with a short-lived CDN `location`, which serves the place file. It needs `legacy-asset:manage`. | Spike 01. | integration §1 |
| **The `roblox-assetversionnumber` response header names the version served**, so it resolves `latest` to a number. The JSON body doesn't. | Spike 01 (header 4 before an upload, 5 after). | integration §1 |
| **The header lags a save by seconds**: read right after a task saved, it still showed the old number; once it read 9 when the latest was 13. Repeated reads agree once it settles. | Spikes 02, 03, 05. | — (place-promote polls) |
| **Downloads are gzip-encoded** since 2026-11-28: the location has `encoding=gzip`, and the CDN answers `Content-Encoding: gzip` whatever `Accept-Encoding` says. On 2026-11-27 the same calls served the raw `.rbxl`. Lute's HTTP client doesn't decode it. | curl with and without `Accept-Encoding`; every source and target version checked on 2026-11-28. | unit `gzip`; integration §1 |
| A download of an uploaded version is **byte for byte** the uploaded file (after gzip decoding). | SHA-256 of the fixture and of a Studio-published place, uploaded and downloaded. | integration §1, §6, §8 |
| `place-version-history-api` answers `403 Scope not authorized` to a key with the three scopes below; the docs list `universe.place:read`. Not needed: the header gives the version. | Spike 01. | — |
| **No other endpoint returns place content.** The Assets API (`asset:read`) and Places API return metadata; the Place Instance API returns instance data capped at 500,000 bytes. | The Open Cloud reference, 2026-11-28. | — |

## Uploads

| Finding | How we know | Check |
|---|---|---|
| `POST /universes/v1/{universe}/places/{place}/versions?versionType=Saved\|Published` with the binary `.rbxl` as `application/octet-stream` returns `{"versionNumber": n}`. It needs `universe-places:write`. | Spike 01. | integration §1–2 |
| **An upload whose bytes equal the latest version's creates no version**: it returns the latest version's number. This holds whatever the version type: Saved, Saved, Published, Published, Saved of one file all returned 50. | A probe on the target, 2026-11-28. studio-run saw it once too. | unit `promote`; integration §2, §7 |
| **A de-duplicated Published upload publishes the existing version in place**: Creator Hub marks 50 published, and 48, a Saved copy re-uploaded as Published. Saved uploads (43, 47) stay unpublished. | Creator Hub, 2026-11-28. | — (Creator Hub only) |
| **The size limit is about 100 MiB**: 10, 50, 75, 90 and 100.0 MB (100,015,017 bytes) uploaded; 105,278,945 bytes got a gateway **HTML** `400 Bad request`, not JSON. A 50 MB upload took 9 s, its download 3 s. | Spikes 07, 07b, with incompressible Rojo-built places. | — (place-promote refuses before uploading) |
| Uploading the same file into another universe works: the copy is just another upload. | Every promote in the tests. | integration §2, §7 |
| The Assets API (`PATCH /assets/v1/assets/{place}`, `published: true`) also publishes, but takes a file too and needs `universe:publish` (`403` without it), so it adds nothing. | Spike 04. | — |

## Tasks

How place-promote uses Luau Execution. Runtime behaviour (errors, logs, return values) is
in studio-run's notes, which agree with ours where they overlap.

| Finding | How we know | Check |
|---|---|---|
| **A task's source is limited to 1 MiB** (1,048,576 bytes), refused at creation with `400 INVALID_ARGUMENT` "Script too large". The docs say 4 MB. | Spike 03 (3.99, 4.10 and 4.19 MB all refused, citing the limit). | unit `exec` size check |
| **One binary input per task**: `binaryInput` is a single path, and the script sees `({...})[1].BinaryInput`, a buffer. The flow: `POST /cloud/v2/universes/{u}/luau-execution-session-task-binary-inputs` with `{size}`, `PUT` the bytes to the returned `uploadUri`, pass the returned `path`. | Spike 03 (1,080,004 bytes, intact). | integration §3 |
| **A binary input expires 15 minutes after it's created**: at 16 minutes, task creation answers `400 … has expired`. | Spike 07. | unit `exec` (re-created once) |
| **The timeout is a Duration string**: `"10s"` and `"2.5s"` work; `"10"`, `"PT10S"` and `"abc"` are refused with a misleading `400 Request body must contain a luauExecutionSessionTask`. Over its timeout a task fails with `DEADLINE_EXCEEDED`. The maximum is 300 s (studio-run). | Spike 07. | integration §3 (`--timeout 120`) |
| **`--!native` at the top of the source applies to the whole source**, a wrapped script included: a buffer loop ran 4.3× faster. Inside the wrapper the directive is ignored; an `@native` function attribute there works. | Spikes 03, 05, 07b. | — |
| **A top-level `export type` compiles inside the `(function() … end)` wrapper**, in the engine (studio-run, engine 0.748) and in Lute. | Lute's compiler, 2026-11-28; studio-run's `export_type` check. | unit `prelude` |
| `loadstring` works only with ServerScriptService.LoadStringEnabled on (off by default), so code can't be shipped as data otherwise; a ModuleScript deserialized from the input can still be required. | Spike 05; studio-run. | — |
| Outbound HTTP follows the experience's "Allow HTTP requests" setting, off by default. | Spike 03. | — |
| A task without a version in its path runs on the latest version, and its returned `path` names that version (`…/versions/<n>/…`). | Spike 02. | unit `exec` dry run |
| Task creation allows 5 a minute; the `429` has `retry-after` in seconds (e.g. `5`) and `x-ratelimit-reset`. | Spike 07. | unit `openCloud` |
| **A task that can't load its place fails with `INTERNAL_ERROR` "Task timed out due to an internal error" after about 10 minutes, with no logs**, whatever its timeout. Seen with 100,000 parts built by Rojo with a `Position` property; 10,000 such parts took 114 s once and timed out another time. The same parts re-saved by the engine, or built with `CFrame`, load in seconds. Studio-saved places don't have this problem; Rojo fixtures must use `CFrame`. | Spikes 11b–d. | — |

## Saving from a task

| Finding | How we know | Check |
|---|---|---|
| **Every task save publishes.** Creator Hub marks all 14 task-saved versions on the target published: plain `SavePlaceAsync()`, with any option table (`{Foo = 1}`, `{Publish = true}`, `{IsPublished = true}`, `{VersionType = "Published"}`, …), and saves whose task errored afterwards. | Spikes 02, 03, 05; Creator Hub. | — (Creator Hub only) |
| **`SavePlaceAsync` ignores unknown options**, so there's no known way to save from a task without publishing. | Spike 03: every option table accepted silently. | — |
| **A save lands immediately, and an error after it doesn't undo it**: the new version was visible while the task was still `PROCESSING`, and 4 of 4 tasks that saved then errored left a version. | Spikes 03, 05. | unit `prelude` (save last) |
| **A task that changes the place without saving leaves no version**, whether it returns or errors. | Spike 02. | integration §5 |
| **A save creates latest + 1 with the content of the version the task ran on**: a task on @2 while the latest was @4 saved @5 with @2's content. Patching an older version silently discards the newer ones. | Spike 02. | integration §3 (refused) |
| `SavePlaceAsync` returns nothing, and `game.PlaceVersion` keeps the loaded version after it. Two saves in one task make two versions. | Spikes 02, 03. | — |
| A task can save a place in a Team Create universe when nobody is in a session. (Luau Execution refuses while a session is active; rbxm-delivery's spec.) | Spike 03. | — |
| **Task-saved places keep their art**: a Studio-published place with a union, MeshParts with SurfaceAppearances, a package and terrain, saved by a task (re-serialized, 107,751 → 286,552 bytes), has the same instances and properties to the engine and looked identical in a live server. A byte-identical re-upload does too. | Spikes 04, 04b, 08; a live server, 2026-11-28. | — (needs a Studio-published place) |
| **Code applied in a task runs for players**: a server Script and the ModuleScripts it requires, added by rbxm-delivery's Apply in a task and published by its save, ran in a live server. | Spike 11 with a live-check build, 2026-11-28. | — |

## Team Create

| Finding | How we know | Check |
|---|---|---|
| **In a live session, `latest` is the last autosave**, which caught changes 1–3 minutes after they were made (two samples, one editor). | Spike 09 (parts added at 1:03 and 1:13, in versions saved at 1:06 and 1:14). | — |
| Autosaves aren't published, and closing Studio with nothing new saves nothing. | Spike 09; Creator Hub. | — |
| Team Create is set per experience, so a place people edit and a place-promote target can't share a universe. | Creator Hub. | — |

## Keys and scopes

| Finding | How we know | Check |
|---|---|---|
| **`legacy-asset:manage` alone** downloads places (in any universe) but can't upload versions or create tasks (`403 Scope not authorized`). | Spike 10. | — |
| **`legacy-asset:manage` can't be restricted to experiences** in Creator Hub, so it reads every place the key's owner can access. | Creator Hub's key editor. | — |
| **`luau-execution-sessions:write` alone runs tasks and saves**, so it can publish; it can't download or upload. Restricted to one experience, tasks in another get `403 Resources not authorized`. | Spike 10. | — |
| `universe-places:write` is needed for uploads only. | Spikes 01, 10. | — |

## Performance

| Finding | How we know | Check |
|---|---|---|
| A patch applying a 385 KB build of 5,000 scripts to a 106,136-instance place took 3.5 s inside the task (apply 0.10 s, a PackageLink scan 0.02 s, the save 2.6 s) and 5.6 s from create to complete. A task's 300 s budget is far away. | Spike 11. | — |
| `InsertService:LoadAsset` of a package takes about 36 ms in a task. | Spike 11 (20 loads of one package). | — |
| Decoding 30 MB of hard-to-compress gzip with the vendored inflate takes about 5 s. | A local benchmark. | — |

## Open questions

- Whether some undocumented `SavePlaceAsync` option saves without publishing. Unknown
  options are ignored, so only a lucky guess or Roblox can say.
- What else `legacy-asset:manage` allows beyond downloads.
- Whether autosave timing differs under continuous editing or with several collaborators.
- How long a real Dev place, with meshes and unions, takes to load in a task.
