---
marrow:
  bump: patch
---

# Verify large downloads without loading them into memory

`marrow lock` and `marrow sync` now check the SHA-256 of downloaded and cached archives while reading them in small pieces, so memory use stays flat no matter how large a package is.
A file whose checksum does not match is still rejected before anything is unpacked, with the same error as before.
