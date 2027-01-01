---
marrow:
  bump: minor
  version: "0.1.0"
---

# Verify build provenance when locking

`marrow lock` now verifies GitHub build provenance for the 17 catalog packages that pin a signer, and fails if it is missing, rejected or from someone else. `marrow.lock` records what was checked.
The first such lock needs network access and downloads a pinned GitHub CLI (about 15 MB). Later locks reuse the record, offline too, and `marrow sync` does no extra work.
Pass `--dangerously-skip-attestation-verification` to record a package as skipped, or set `require_attestations = true` under `[project]` to refuse any package without a verified record.
