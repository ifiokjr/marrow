---
marrow:
  bump: minor
  version: "0.1.0"
---

# Sync and activate standalone Go tools

Declare Go CLI tools under `[tools.go]` alongside npm and Python tools, then run `marrow lock` and `marrow sync` to install them into the project environment.
`marrow sync` verifies each locked prebuilt GitHub release archive and its embedded Go build information, caches the executable in the store, and links its command onto the project `PATH`.
Shell activation, `marrow exec`, and `marrow run` verify the linked executable offline without downloading or building from source.
