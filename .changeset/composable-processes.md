---
marrow: minor
---

# Add colon process names and readiness checks

Allow colons in `[processes.<name>]` bare and quoted names (such as `db:start` and `server:up`), matching `[scripts]` naming, while continuing to reject leading/trailing colons, leading hyphens, path separators, whitespace, control characters, and `.` segments.
Add optional `ready_cmd`, `ready_interval_ms` (default `200`, bounds `10..60000`), and `ready_timeout_ms` (default `30000`, bounds `100..600000`) fields so `marrow up` waits for a dependency's readiness probe to exit `0` before starting dependents, and cleanly shuts down started process groups on early exit, timeout, or signal.
