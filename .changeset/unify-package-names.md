---
marrow: minor
---

# Use unversioned package names across the catalog

Remove redundant major-version suffixes from package names because `[packages]` already pins an explicit version:

- Unify `postgresql_16` and `postgresql_19` into `postgresql`.
- Remove duplicate `nodejs_24` in favor of `node` (e.g. `node = "24.24.0"`).
- Rename `tailwindcss_4` to `tailwindcss` and `python3` to `python`.
- Map Nix versioned names (`nodejs_<N>`, `postgresql_<N>`, `tailwindcss_<N>`, `python3` / `python3<N>`) to the unified package names during `marrow migrate devenv`.
