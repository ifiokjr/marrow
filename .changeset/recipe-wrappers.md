---
marrow: minor
---

# Recipe schema v2, command wrappers, and single-file `.bz2` assets

Package recipes now support `schema_version = 2` with per-target `[target.<target>]` tables (supporting per-target `strip_components` and `bins`), explicit `command=path` binary mappings, declarative `[wrap]` POSIX launchers for tools that need environment variables or real-path startup, and single-file `.bz2` binary archives.
The bundled catalog adds `git`, `lua-language-server`, and `restic`, and expands `cmake` and `swiftformat` to Linux x86_64 and Linux arm64 alongside macOS arm64.
Existing schema 1 recipes and lockfiles continue to work unchanged, while older Marrow releases safely reject schema 2 recipes and lock entries instead of misinterpreting them.
