---
marrow:
  bump: minor
  version: "0.1.0"
---

# Verify build provenance when locking

`marrow lock` now verifies GitHub build provenance for recipes that pin a signer, before it records a digest. Sixteen catalog recipes pin one. The first such lock downloads the pinned GitHub CLI (about 15 MB) and each artifact, and needs network access.
The lock fails if the attestation is missing, rejected or from a different signer, and `marrow.lock` records what was checked. `marrow lock --offline` reuses an earlier verified record and otherwise fails. Pass `--dangerously-skip-attestation-verification` to record a package as skipped, or set `require_attestations = true` under `[project]` to refuse any unverified package.
`marrow sync` does no attestation work. Run `marrow lock` first for a package that pins a signer.
