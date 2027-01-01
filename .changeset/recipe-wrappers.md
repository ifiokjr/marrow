---
marrow: minor
---

# Install git, lua-language-server and restic, and cmake and swiftformat on Linux

You can now add `git`, `lua-language-server` and `restic` under `[packages]`, and `cmake` and `swiftformat` also install on Linux.
A recipe can expose a command under another name, strip a different number of directories per platform, unpack a single-file `.bz2` download, and start a tool through a small launcher that sets the variables it needs, such as `GIT_EXEC_PATH`.
These recipes declare `schema_version = 2`. Earlier Marrow releases refuse them and the lock entries they produce, so upgrade Marrow before you add one.
