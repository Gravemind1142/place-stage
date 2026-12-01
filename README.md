# place-stage

Copy, patch and publish Roblox places from CI, with a report of every version it touched.

```sh
place-stage promote promote.toml --report build/promote.json
```

Promoting a place (Dev to Stable, Stable to Prod) with Open Cloud means downloading one
place and uploading it to another, maybe running a patch script on the copy in a Luau
Execution task, and keeping track of which version is which. place-stage does that as
one command, refuses instead of overwriting anyone's work, and only publishes a patch that
says it succeeded.

## Install

With [Foreman](https://github.com/Roblox/foreman), add it to your project's `foreman.toml`
and run `foreman install`:

```toml
[tools]
place-stage = { github = "Gravemind1142/place-stage", version = "=0.1.0" }
```

Each [GitHub release](https://github.com/Gravemind1142/place-stage/releases) also has a
zip per platform (Linux x86_64 and aarch64, macOS aarch64, Windows x86_64) with the
executable in it.

You need an [Open Cloud API key](https://create.roblox.com/docs/cloud/auth/api-keys) in
`ROBLOX_API_KEY`, with the scopes in [Keys](#keys).

## A first promote

Copy Dev's latest version to Stable, patch it, and keep the result:

```toml
# promote.toml
[from]
place = "1111111111/2222222222"      # <universe>/<place>
version = "latest"

[to]
place = "3333333333/4444444444"

[patch]
script = "build/patch.luau"
inputs = { build = "build/managed.rbxm" }

[artifacts]
snapshot-result = "build/stable.rbxl"
```

```luau
-- build/patch.luau: one self-contained file
return function(ctx)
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

```sh
place-stage promote promote.toml --report build/promote.json
```

place-stage uploads the copy to Stable as a Saved version, runs the patch on it, and
saves the result, which publishes it, only if the script returned `ok = true`. If the
patch fails, nothing is published. Without `[patch]`, set `publish = true` under `[to]` to
copy and publish as is.

To promote a version that changes every run, like Stable → Prod, keep the config
committed without `[from] version` and pass the version on the command line, for example
the `to.version` from the Stable deploy's report:

```sh
place-stage promote deploy/prod.toml --from-version 4120 --report build/prod-report.json
```

Only the version can be overridden; the places, `publish` and `[patch]` stay in the
reviewed file. The report's `from.versionSource` says whether the version came from the
config or the command line.

**A task's save always publishes.** There's no way to save a patched version without
publishing it, so put a patch's checks inside the script, and test a changed patch with a
dry run first (`exec` without `--save`).

### Places from CI variables

To keep place IDs out of the repo but the config in it, write `${NAME}` in any string
value and set `NAME` in the job:

```toml
[from]
place = "${DEV_PLACE}"
version = "latest"

[to]
place = "${STABLE_PLACE}"
```

```yaml
- run: place-stage promote deploy/stable.toml --report build/promote.json
  env:
    DEV_PLACE: ${{ vars.DEV_PLACE }}
    STABLE_PLACE: ${{ secrets.STABLE_PLACE }}
```

An unset or empty variable is an error (exit 2), never a fallback. `$${` writes a literal
`${`. The API key's variable can't be substituted. **The report records the substituted
places**: GitHub masks secrets in logs, not in uploaded files, so a report you upload as an
artifact reveals them. See the [spec](docs/spec.md#45-promote) for the details.

## Commands

| Command | What it does |
|---|---|
| `snapshot <u>/<p>[@v] --out f.rbxl` | Download a version, with a sidecar naming its number and SHA-256 |
| `upload f.rbxl --to <u>/<p> --type saved\|published [--expect-latest n]` | Upload a file as a new version |
| `exec <u>/<p>[@v] --script f.luau [--input n=path]… [--arg n=v]… [--save]` | Run a patch script in a task; with `--save` on the latest version, publish the result |
| `rollback <u>/<p>@<older> --expect-latest <latest>` | Re-publish an older version's content |
| `promote promote.toml [--from-version n\|latest]` | Copy, then patch or publish, from a config file |

Every command takes `--format json` (the report on stdout), `--report <file>` and
`--api-key-env <NAME>`. Exit codes: 0 ok, 1 the patch failed or a guard refused, 2 bad
usage, 124 timeout, 125 Open Cloud failure.

## Keys

| Scope | Needed for |
|---|---|
| `legacy-asset:manage` | Downloading (`snapshot`, `promote`, `rollback`), and reading the latest version (`exec --save`, `--expect-latest`) |
| `universe-places:write` | Uploading (`upload`, `promote`, `rollback`) |
| `luau-execution-sessions:write` | Patching (`exec`, `promote` with `[patch]`) |

`luau-execution-sessions:write` can publish (every task save does), and
`legacy-asset:manage` can't be restricted to experiences, so it reads every place the key
can access. Give each CI job its own key with only what it needs.

## Documentation

- [Spec](docs/spec.md): every command in detail, the patch script contract, the report
  and the guarantees.
- [How Open Cloud behaves](docs/open-cloud.md): what we found out about downloading,
  uploading, saving and publishing places, and how.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), and [CHANGELOG.md](CHANGELOG.md) for what changed
in each release.

## License

[MIT](LICENSE)
