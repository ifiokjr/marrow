---
marrow: minor
---

# Report what changed during DevEnv migration

`marrow migrate devenv` now reads `devenv.yaml` and `devenv.lock` beside `devenv.nix` and ends with a report of every construct it found: translated, translated with a change, or not translated, each with its file, line, reason and what to do.
`--json` prints the report as data and `--check` exits `1` when anything was not translated.
Packages taken through an input alias such as `custom.mdt` resolve to their recipe and are marked as changed because they use the catalog version; input revisions in `devenv.yaml` and `devenv.lock` do not prove exact package versions. `$DEVENV_ROOT` in a copied script or process becomes `$MARROW_PROJECT_ROOT`.
