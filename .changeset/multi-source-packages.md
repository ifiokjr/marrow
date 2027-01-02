---
marrow: minor
---

# Support multiple package registries and fork overrides

Declare named package registries under `[registries]` (local directories, pinned GitHub repositories via `github:owner/repo@<ref>` or `[registries.<name>]`, and self-hosted `https://` recipe directories) and select them per package with `source = "<name>"` in `marrow.toml` (local named registries also work in `marrow.profile.toml`).
Packages in `marrow.toml` also support one-off GitHub fork overrides via `repo = "owner/fork"`, reusing the recipe's release layout while resolving the fork's release digest during `marrow lock`.
Lockfile entries record optional `registry` and `repo` provenance so switching sources or bumping a pinned registry ref invalidates `marrow.lock`, while `marrow sync --offline` and shell activation remain zero-network.
