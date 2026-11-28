# API spike results, 2026-11-27

All spikes ran against the two test universes in `.env` (source: Team Create on; target:
Team Create off), with one API key carrying `universe-places:write`,
`luau-execution-sessions:write` and `legacy-asset:manage`. Scripts are in this folder and
ran with Lute 1.0.0 (spikes 01–05) and nightly 1.0.1-nightly.20261120 (spike 06), via `lute run spikes/<name>.luau` with `.env` loaded; logs went to
`build/spike*.log`.

## Summary

| Question (spec §) | Answer |
|---|---|
| Does asset-delivery serve place files with an API key? (arch §8.2) | **Yes.** JSON with a short-lived CDN `location`; the CDN serves the binary `.rbxl`. `/version/{n}` works too. |
| How is `latest` resolved to a number? (§4.1, §9.2) | **`roblox-assetversionnumber` response header** on the asset-delivery call. It **lags for a few seconds** after a save (read 9 when latest was 13; read the old number right after a task saved). |
| Is the upload → download round trip byte-for-byte? (§4.2) | **Yes.** The Rojo fixture (553 B) and the Studio-published art place (107,751 B) both came back with identical SHA-256. |
| Does a task that changes the place but doesn't save leave a version? (§9.6) | **No**, whether it returns normally or errors. |
| Does an error *after* `SavePlaceAsync` undo the save? (§9.6) | **No.** The save lands immediately, while the task is still `PROCESSING` (4 of 4 retries). |
| Does `SavePlaceAsync` return the new version? (§9.2) | **No.** Returns nothing; `game.PlaceVersion` keeps the version the task loaded. |
| Two saves in one task? | Two versions. |
| Saving from an older version (§10 of the earlier list) | Task on @2 while latest was @4 saved **@5 with @2's content** (silently replaces newer work). |
| Can a task save in a Team Create universe with nobody in a session? | **Yes.** |
| Can `SavePlaceAsync` publish? (§9.1) | **Yes, always.** Creator Hub's version history (checked 2026-11-28) marks every task-saved version on the target (4–17) as published: plain `SavePlaceAsync()`, every option table (`{Foo=1}`, `{Publish=true}`, `{publish=true}`, `{IsPublished=true}`, `{VersionType='Published'}`), and saves whose task then errored. Saved uploads (3, 20–25) aren't marked; Published uploads (18, 19) are. Unknown options are ignored, so there's no known way to save from a task *without* publishing. |
| Publish by upload (§4.4 `reupload`) | **Works** with `universe-places:write`: `versionType=Published` returns the version number. |
| Assets API publish (`PATCH /assets/v1/assets/{id}`, `published: true`) | Needs **`universe:publish`**; 403 with our key. It also takes a file, so it's another re-upload, not a publish-in-place. |
| Byte-identical re-upload of Studio-published art (§9.4, arch §8.1) | **Engine view identical**: union (40 tris), 3 MeshParts with the same MeshId, 3 SurfaceAppearances, 3 PackageLinks, 612 terrain cells. Not checked visually itself, but byte-identical to the Studio-published file, and the re-serialized @26 passed the visual check. |
| Task save of Studio-published art (spike 08) | A task on the art copy (@19) that only saved published **@26: 286,552 bytes vs the original's 107,751** (the engine re-serializes), but the engine view is identical: same union, MeshParts, SurfaceAppearances, PackageLinks and terrain cells. **Visual check passed** (2026-11-28): in a live server of the target, @26 looks identical to the Art place. |
| Team Create freshness (spike 09, §9.5) | In a live session on the source place: a Part added at 1:03 was in **@7, saved 1:06**; a second added at 1:13 was in **@8, saved 1:14**. Closing Studio at 1:16 added no version (nothing had changed). Autosaves are **not published** (Creator Hub). So `latest` trails the session by about 1–3 minutes, and nothing was lost at close. Two samples only; not tested under continuous editing or with several people. |
| Scopes, one at a time (spike 10) | **`legacy-asset:manage` alone:** downloads from both universes, upload and task create `403`. Creator Hub offers **no experience restriction** for it, so it reads every place the key's owner can. **`luau-execution-sessions:write` alone, on the target:** task create `200`, and **`SavePlaceAsync` saved (26 → 27), so `exec --save` needs no `universe-places:write`**; downloads, uploads and tasks in the other universe `403`. |
| Patch size and time (spike 11) | rbxm-delivery's bundled `patch.luau` (Apply 0.1.0) is **33,944 bytes**; with a template-like wrapper (package refresh, PackageLink strip, `BuildInfo` stamp) and the prelude, the task source is **36,520 bytes, 3.5% of 1 MiB**. On a 106,136-instance place (100k parts, 5,000 managed scripts; build `managed.rbxm` 385 KB): task create → complete **5.6 s**; in-script apply **0.10 s**, 20 × `InsertService:LoadAsset` of a package **0.73 s** (~36 ms each), PackageLink scan of 106k instances **0.02 s**, save **2.64 s**; total **3.5 s** of the 300 s budget. Not covered: a real Dev place (meshes, unions, real PackageLinks to strip), refreshing many *different* packages. |
| Rojo-built parts in tasks (spike 11c/d) | Parts built by Rojo with a `Position` property load extremely slowly in a task: 10k parts took 114 s (another run timed out), 100k hit **`INTERNAL_ERROR` "Task timed out due to an internal error" after 10 minutes, with no logs**. The same 10k parts re-saved by the engine load in 3 s, and 100k parts built with `CFrame` instead load in seconds. Studio-saved places aren't affected; Rojo fixtures must use `CFrame`. |
| Patched code runs for players (spike 12, 2026-11-28) | A build from rbxm-publish (a server Script requiring a ModuleScript and the generated `BuildInfo`) applied by rbxm-delivery's patch in a task, through the prelude, onto the fixture, and saved (= published as @38). In a **live server** the Script ran: its sign showed commit `017f4d2df03c` and build time `2026-11-28T10:27:46Z`. The whole chain works end to end. Apply **added** the three containers, since the fixture had none. |
| CDN encoding (2026-11-28) | **Place downloads now come gzip-encoded**: the location URL carries `encoding=gzip` and the CDN answers `Content-Encoding: gzip` whatever `Accept-Encoding` says. The day before, the same endpoint served raw `.rbxl` (curl without `--compressed` saved `<roblox!`). Lute's HTTP client doesn't decode it, so place-promote decodes gzip itself (vendored pure-Luau inflate; ~5 s for 30 MB of hard-to-compress gzip) and checks the CRC-32. |
| Upload de-duplication (2026-11-28) | An upload whose bytes equal the place's **latest** version creates **no new version**: the API returns the latest version's number. This holds across version types: Saved, Saved, Published, Published, Saved of one file all returned version 50 on the target. **A de-duplicated Published upload publishes the existing version in place**: Creator Hub marks version 50 published, and likewise version 48, a Saved copy that `promote` then re-uploaded as Published. Saved uploads (43, 47) stay unpublished. |
| Script size limit (§9.7) | **1 MiB (1,048,576 bytes)**, rejected at create with `400 INVALID_ARGUMENT`. The docs say 4 MB. |
| Binary inputs per task (§9.3) | **One.** `binaryInput` is a single path; the script sees `({...})[1].BinaryInput` as a `buffer`. |
| Binary input flow (§9.3) | `POST /cloud/v2/universes/{u}/luau-execution-session-task-binary-inputs` `{size}` → `{path, uploadUri}`; `PUT` raw bytes to `uploadUri` (presigned S3) → 200; pass `path` as `binaryInput`. 1,080,004 bytes arrived intact. |
| Outbound HTTP (§4.3) | **Off by default**, controlled by the experience's "Allow HTTP requests" setting, not by tasks as such. |
| `--!native` in task source | **Works**: buffer loop 4.3× faster (0.074 s → 0.017 s), fib 1.3×. A comment line before the directive is fine. |
| `loadstring` | Not available, so code can't be shipped in a binary input and compiled. |
| `...` with no binary input | Empty (`n = 0`). |
| Return values | JSON: numbers, strings, booleans, tables; matches the docs. |
| Logs | `GET .../logs?view=STRUCTURED`: `print` → `OUTPUT`, `warn` → `WARNING`, errors → `ERROR` with stack. |
| Task without a version in the path | Runs on latest; the returned `path` names the concrete version, so `GET /cloud/v2/{path}` polls it. |
| Rate limits | Task create: `429` after 5 per minute, as documented. The `429` carries **`retry-after: 5`** (seconds) and `x-ratelimit-reset` (28 here, the window's end); waiting and retrying worked. |
| Task timeout format (spike 07) | A protobuf Duration string: **`"10s"`, `"2.5s"`** work; `"10"`, `"PT10S"` and `"abc"` are rejected with a misleading `400 Request body must contain a luauExecutionSessionTask`. Exceeding it fails the task with `DEADLINE_EXCEEDED` at the limit. |
| Binary input lifetime (spike 07) | **Expires at 15 minutes**, as documented: at 16 min, create answers `400 ... has expired`. |
| Directives in the wrapped script (spike 07b) | `--!native` **inside** `(function() ... end)()` is ignored (0.073 s vs 0.073 s); at the top of the source it works (0.017 s), and so does an `@native` function attribute inside the wrapper (0.017 s). |
| Prelude syntax (spike 07) | `local t = os.clock() (function() ... end)()` parses as a call on `os.clock()`'s result. The prelude must end the previous statement with `;` (or assign the wrapper: `local main = (function() ... end)()`). |
| Upload size limit (spikes 07, 07b) | **About 100 MiB.** 10, 50, 75, 90 and 100.0 MB (100,015,017 bytes) uploaded; 105,278,945 bytes got a gateway **HTML** `400 Bad request`, not JSON. 50 MB took 9 s up, 3 s down, and a task loaded it fine. |
| Lute as the implementation language (§3) | `@std/net` handles binary bodies both ways, `@lute/crypto` has SHA-256 (matched `sha256sum`), `@std/json`, `@std/fs`, `@std/process`, `@std/task` exist (1.0.0 and nightly 20261120). |
| TOML (spike 06) | 1.0.0 has none. The nightly's **`@batteries/toml`**, installed with `lute pkg install` from `pkg.luau`, parses the spec's `promote.toml` and rejects bad TOML with a position. Works under `lute pkg run`, or under `lute run` once vendored into `.lpm/` with a `.luaurc` alias. |
| Standalone executable | `lute compile` builds one (8 MB), but **Smart App Control blocks the unsigned exe** (Code Integrity 3033/3077), even with the build folder excluded: SAC has no exclusions. **With SAC off it runs**, with the batteries bundled. Needs signing for SAC machines, or run from source. |

## Consequences for the spec

1. **Save rule.** The prelude must make `SavePlaceAsync` its **last** action: anything that
   can fail must run before it. A failure before the save leaves no version; a failure
   after it does not undo it.
2. **Version after save.** Neither the call nor `PlaceVersion` gives it, and the header
   lags. Poll the header until it's above the version read before the task (targets are
   tool-owned, and `--expect-latest` already guarantees nobody else is saving). Or find the
   scope for `place-version-history-api` (it answered `403 Scope not authorized`).
3. **`exec --save` needs `--expect-latest`.** Saving from an older version silently
   replaces newer work, the same race as upload.
4. **Script limit is 1 MiB** for prelude + patch script. The template's patch bundles
   `rbxm-apply`; measure it. Code can't move to a binary input (no `loadstring`), except as
   a ModuleScript deserialized from the input and `require`d.
5. **Inputs must be packed** into the one binary input (length-prefixed format, §4.3).
6. **Publishing.** A task's save publishes, so `exec --save` goes live at once, and a patch
   can only be checked before that by its own script or a dry run without `--save`. `reupload` works; the Assets API route is the same round trip with a
   bigger scope, so it adds nothing. The `task` strategy exists: a task that only saves
   publishes.
7. **TOML** comes from Lute's batteries, which means pinning a Lute nightly (spec §3).
8. **Distribution** may need code signing if the tool ships as a compiled executable.
9. **Timeout** is sent as `"<seconds>s"`; `DEADLINE_EXCEEDED` maps to exit 124.
10. **Binary inputs** are created right before the task, and re-created if a `429` wait
    could push them past 15 minutes.
11. **Size checks.** `upload` refuses files over 100 MiB itself, since the API's rejection
    is an HTML page. A Dev place near that size can't be promoted this way at all.
12. **Prelude** separates the wrapper from what precedes it with `;`, and a patch script
    that wants native code uses `@native` on its functions (its own `--!native` is ignored).

## Not tested

- **Other `legacy-asset:manage` powers.** It can't create place versions or run tasks, but
  other legacy asset operations it may allow weren't probed.
- **HTTP with "Allow HTTP requests" on**: an experience setting change.
- **Package refresh** (`InsertService:LoadAsset` returning the latest version, keeping per-copy settings): out of scope. It's the project's patch script's behaviour, not place-promote's; tracked in the template's architecture §8.14. Only its cost was measured here (spike 11: ~36 ms per load).
- **Art place removed** (2026-11-28). Spikes 04, 04b and 08 need a Studio-published place with unions, SurfaceAppearance, terrain and a package as `TEST_ART_PLACE_ID` (in the source universe) to rerun.
