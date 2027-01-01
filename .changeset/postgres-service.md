---
marrow:
  bump: minor
---

# Run PostgreSQL with marrow up

Add `[services.postgres]` with `version = "16"` or `"19"` and `marrow up` runs a project-local PostgreSQL server as the process `postgres`, creating the listed databases and running an init script on the first run. Processes can declare a `ready` command, and their dependents wait until it succeeds. `marrow up --skip postgres` leaves the database to CI.
