# Security

place-promote publishes Roblox places with an Open Cloud API key, so a flaw can let someone
publish to your game or read places they shouldn't. Please report security problems
privately through
[GitHub's private vulnerability reporting](https://github.com/Gravemind1142/place-promote/security/advisories/new),
not in a public issue.

Include what you found, how to reproduce it, and what an attacker could do with it.

## Supported versions

Only the latest release gets fixes while place-promote is pre-1.0.

## Trust model

See [spec §8](docs/spec.md#8-security). In short: the API key is the boundary.
`luau-execution-sessions:write` and `universe-places:write` can publish a place with or
without place-promote, and `legacy-asset:manage` can download every place its owner can
access. Keep each CI job's key minimal and in a protected environment, and only run patch
scripts your own CI built from reviewed code. place-promote sends the key only to
`apis.roblox.com` and never writes it to a report.
