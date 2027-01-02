---
marrow: minor
---

# Add groups, .fvmrc, CI SDK reuse, and catalog fallback

Declare optional `[groups.<name>]` tables in `marrow.toml` using the same package pin syntax as `[packages]`, and activate them via repeatable `--group <name>` or `MARROW_GROUPS=a,b` across `lock`, `sync`, `env`, `exec`, `run`, `which`, `status`, and `up` with isolated `env_key` views when active.
Support `flutter = "fvm"` reading exact pinned versions from `.fvmrc` or `.fvm/fvm_config.json` (failing closed on missing, malformed, or floating channels) and opt-in CI SDK reuse via `MARROW_USE_CI_SDK=1` with `FLUTTER_ROOT` or `DART_SDK` using strict version validation.
Fall back to fetching and caching missing default-catalog recipes from GitHub raw (`v<version>` or `MARROW_CATALOG_REF`, capped at 256 KiB, never in `--offline` mode) under `<store_root>/catalog/<ref>/<name>.toml`.
