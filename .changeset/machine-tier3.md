---
marrow: minor
---

# Add machine configuration with services and rollback

`marrow machine <plan|sync|switch|rollback>` reads `marrow.machine.toml` and manages pinned packages, launchd or systemd services, macOS preferences, Homebrew casks and Linux sysctl settings as one generation.
`switch` restores the previous generation when a step fails, and `rollback` brings back earlier services, settings and macOS preference values. Run as root for system services or as your user for user services.
