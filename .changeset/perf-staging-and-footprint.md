---
marrow: patch
---

# Speed up environment staging and trim CLI binary size

Write staged environment snapshots and `ready` markers directly with exclusive `0600` creation inside the private staging directory instead of invoking per-file `fsync` + atomic rename seven times before the directory swap, cutting cold sync and script-edit re-materialization latency substantially on macOS and Linux.

Also deduplicate generic `Vec.sort_by` instantiations onto the shared string-index sorter and mark cold one-shot commands and parsers `@cold` to keep the native release binary lightweight.
