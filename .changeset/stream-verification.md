---
marrow: patch
---

# Stream package checksum verification during lock and sync

`marrow lock` and `marrow sync` now compute the SHA-256 of downloaded and cached package archives incrementally while reading them in small chunks instead of buffering each archive in memory for verification.
A file whose checksum does not match is still rejected before anything is unpacked, with the same error as before.
