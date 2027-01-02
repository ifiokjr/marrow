---
marrow: minor
---

# Add declarative host tool requirements

Support optional `[host]` (`requires = [...]`) and `[host.hints]` tables in `marrow.toml` to declare required system tools with no standalone upstream binary. `marrow sync` (online and `--offline`) fails closed with configured hints when any required tool is missing from `PATH`, and `marrow doctor` reports each host check in both human and JSON output, with zero overhead on warm `marrow env` activation.
