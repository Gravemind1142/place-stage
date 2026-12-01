# Changelog

All notable changes to this project are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.2.0] - 2026-11-30

### Added

- `promote`: `${NAME}` in a config's string values is replaced with the environment
  variable `NAME`, so places can come from CI variables or secrets while the config stays
  committed. An unset or empty variable is a usage error; `$${` writes a literal `${`; the
  API key's variable can't be substituted. The report records the substituted values.
- `promote --from-version <n>|latest`: replace `[from] version` for one run, so a Stable →
  Prod config can stay committed while the Stable version changes per release. The report
  records where the version came from in `from.versionSource` (`config` or
  `command-line`).

## [0.1.0] - 2026-11-28

### Added

- First release.
- `snapshot`: download a place version, with a sidecar naming its number and SHA-256.
  Gzip-encoded downloads (the CDN's default since 2026-11-28) are decoded and checked.
- `upload`: upload a file as a Saved or Published version, with `--expect-latest`, and a
  100 MiB guard.
- `exec`: run a patch script on a version in an Open Cloud Luau Execution task, with
  `--input` and `--arg`. With `--save`, publish the result only if the script returned
  `ok = true`, and only on the latest version; without it, a dry run.
- `rollback`: re-publish an older version's content, byte for byte, with a required
  `--expect-latest`.
- `promote`: copy a version to another place, then patch it or publish it
  (`[to] publish = true`), and optionally download the result, from a TOML config.
- A JSON report of every version read or created (`--format json`, `--report`), and exit
  codes 0, 1, 2, 124 and 125.
- Compiled executables for Linux, macOS and Windows on GitHub releases, for Foreman.

[Unreleased]: https://github.com/Gravemind1142/place-stage/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/Gravemind1142/place-stage/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/Gravemind1142/place-stage/releases/tag/v0.1.0
