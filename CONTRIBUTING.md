# Contributing

Thanks for helping. Bug reports, fixes, docs and new findings about Open Cloud are all
welcome. For anything bigger than a fix, please open an issue first so we can agree on the
approach. [docs/spec.md](docs/spec.md) describes how place-stage works, and
[docs/open-cloud.md](docs/open-cloud.md) what it relies on Open Cloud to do.

## Setup

Tools are pinned in [`foreman.toml`](foreman.toml): Lute (a nightly, for its TOML battery)
and Rojo (for the integration test's fixture). Install
[Foreman](https://github.com/Roblox/foreman), then:

```sh
foreman install
lute pkg install --vendor   # Lute's batteries, from pkg.lock.luau, into .lpm/
```

`.luaurc` points the `@batteries` alias at `.lpm/`, so plain `lute run`, `lute check`,
`lute test` and `lute compile` all resolve it.

## Layout

| Path | What it is |
|---|---|
| `src/main.luau` | Entry point: arguments, the API key, the report and exit codes |
| `src/commands/` | One module per command |
| `src/prelude.luau` | Builds a task's source from a patch script, and packs inputs |
| `src/openCloud.luau`, `delivery.luau`, `places.luau`, `luauExecution.luau` | The Open Cloud client and the three APIs |
| `src/gzip.luau`, `src/vendor/unzip/` | Gzip decoding for downloads (vendored inflate, MIT) |
| `tests/*.test.luau` | Unit tests; `tests/fakeCloud.luau` is a fake Open Cloud they share |
| `tests/integration.luau` | The integration test against real test experiences |
| `tests/fixture/` | The Rojo fixture place the integration test uploads |
| `spikes/` | The scripts that found what [docs/open-cloud.md](docs/open-cloud.md) records |

## Checks

```sh
lute check src/*.luau src/commands/*.luau tests/*.luau   # type check (strict for src/)
lute test tests                                          # unit tests
lute run src/main.luau --help                            # run from source
lute compile src/main.luau --output build/place-stage    # a standalone executable
```

The unit tests need no network. The prelude tests compile the real task source and run it
against a fake `game`, so the save rule is tested directly: if you change
`src/prelude.luau`, make sure a prelude that saves after a failed patch would fail them.
The command tests run against `tests/fakeCloud.luau`, which executes task sources the same
way. Change the fake only to match what [docs/open-cloud.md](docs/open-cloud.md) says the
real API does.

CI ([`ci.yml`](.github/workflows/ci.yml)) runs the type check and unit tests on every push
and pull request, on each platform releases ship for (Linux x86_64 and aarch64, macOS
aarch64, Windows x86_64). Once they pass, it runs the integration test on Linux only, when
its secrets are available.

## Integration test

`tests/integration.luau` runs the CLI against two experiences made only for this, since it
uploads and publishes many versions:

- a **source** experience with Team Create on, like Dev, and
- a **target** experience with Team Create off, like Stable or Prod.

Create both (an empty Baseplate is enough), and an API key restricted to them with
`universe-places:write`, `luau-execution-sessions:write` and `legacy-asset:manage`. Copy
`.env.example` to `.env` (gitignored) and fill it in. Then:

```sh
rojo build tests/fixture/fixture.project.json -o build/fixture.rbxl
set -a; . <(tr -d '\r' < .env); set +a
lute run tests/integration.luau
```

It takes a few minutes, mostly task rate limits. Set `PLACE_STAGE` to a compiled binary to
test that instead of the source. In CI the same values come from the repository secrets
`ROBLOX_API_KEY`, `TEST_SOURCE_UNIVERSE_ID`, `TEST_SOURCE_PLACE_ID`,
`TEST_TARGET_UNIVERSE_ID` and `TEST_TARGET_PLACE_ID`; for GitHub's runners, the key needs
the accepted IP `0.0.0.0/0`.

The fixture's parts use `CFrame`, never `Position`: Rojo-built parts with `Position` load so
slowly in a task that a large place never loads ([open-cloud.md](docs/open-cloud.md#tasks)).

## Finding out what Open Cloud does

Much of what place-stage relies on is undocumented or documented wrong.
[docs/open-cloud.md](docs/open-cloud.md) records each finding, how we know, and what
re-checks it. To investigate something new, write a spike in `spikes/` (see
[spikes/README.md](spikes/README.md)), run it against the test experiences, and add a row
for what it tells you. Some facts, like whether a version is published, can only be read in
Creator Hub's version history; say so in the row.

## Pull requests

Run the checks above, and the integration test if you changed anything that talks to Open
Cloud or the prelude; say in the pull request that it passed.

- Keep each pull request to one change.
- Add or update tests for behaviour changes.
- Update [docs/spec.md](docs/spec.md) and the README if you change options, output, exit
  codes or the patch script contract. The report (spec §5) and the script contract (spec
  §4.3) are public interfaces; changing the prelude's result shape needs a
  `prelude.PROTOCOL` bump.
- Add an entry under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md) for anything users
  would notice.

## Releasing

1. Bump the version in `src/version.luau`, move the `[Unreleased]` notes in
   [CHANGELOG.md](CHANGELOG.md) under the new version with the date, and merge.
2. Tag the merge commit `vX.Y.Z` and push the tag.
   [`release.yml`](.github/workflows/release.yml) checks the tag matches
   `src/version.luau`, runs the unit tests, compiles for Linux (x86_64, aarch64), macOS
   (aarch64) and Windows (x86_64), smoke-tests each binary, and publishes the zips as a
   GitHub release that Foreman can install.

## License

By contributing, you agree that your contributions are licensed under the
[MIT License](LICENSE).
