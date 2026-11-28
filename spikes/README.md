# Spikes

The scripts that found what [docs/open-cloud.md](../docs/open-cloud.md) records. Each was
run once against the test experiences and kept so it can be run again by hand; they aren't
tests, and some publish or upload many versions. `lib.luau` is a small helper they share.

Run one from the repo root with `.env` loaded (see
[CONTRIBUTING.md](../CONTRIBUTING.md#integration-test)):

```sh
set -a; . <(tr -d '\r' < .env); set +a
lute run spikes/03-task-env.luau
```

| Spike | What it probes |
|---|---|
| `01-upload-roundtrip` | Upload and download byte for byte; the version header; version-lookup endpoints |
| `02-tasks-save` | Task basics; saving; no version without a save; saving from an older version |
| `03-task-env` | When a save lands; two saves; `SavePlaceAsync` options; HTTP; `--!native`; binary inputs; script size |
| `04-publish-art`, `04b-inspect-art` | Publishing by upload; the Assets API; a Studio-published place with art, re-uploaded |
| `05-recheck` | Save-then-error, repeated; the header's freshness; native code; `loadstring` |
| `06-toml` | Lute's TOML battery |
| `07-limits`, `07b-recheck` | Timeout format; `Retry-After`; directives in the wrapper; upload size; input lifetime |
| `08-task-save-art` | Publishing a Studio-published place with art by a task save |
| `09-team-create` | Which versions a live Team Create session produces |
| `10-scope-probe` | What one key can do, run once per scope configuration |
| `11-patch-time`, `11b`–`11d` | Patch size and time on a large place; why Rojo-built parts load slowly |

Spikes 04, 04b and 08 need `TEST_ART_PLACE_ID`: a place in the source experience, published
from Studio, with a union, a MeshPart with a SurfaceAppearance, terrain and a package.
Spike 11 needs the generated projects under `build/patchtime/`, which aren't kept; its
header says how they were built. Results are in [docs/open-cloud.md](../docs/open-cloud.md),
not here.
