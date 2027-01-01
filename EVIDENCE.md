# PostgreSQL Service Evidence Report

## Commit and Diffstat

- Branch: `feat/postgres-service`
- Base (`origin/main`): `6f06758015608e5f1aa037b01b15d2201eb55b08`
- Feature commit SHA: `9e65f5029b867a48af7dcec50630085e37aefa48`

```text
$ git diff --stat origin/main
 .changeset/postgres-service.md      |   8 ++
 README.md                           |   2 +-
 apps/marrow/cli.blood               |   2 +-
 apps/marrow/main.blood              |  21 +++-
 docs/manifest-spec.md               |  32 ++++-
 packages/index.toml                 |   2 +
 packages/postgresql_16.toml         |  23 ++++
 packages/postgresql_19.toml         |  23 ++++
 pkg/core/manifest.blood             |  15 ++-
 pkg/core/processes.blood            | 190 +++++++++++++++++++++++++++++-
 pkg/core/processes_tests.blood      |  96 +++++++++++++++
 pkg/core/toml.blood                 |  10 +-
 pkg/registry/postgresql_tests.blood |  61 ++++++++++
 pkg/store/processes.blood           | 228 +++++++++++++++++++++++++++---------
 pkg/store/processes_tests.blood     | 168 +++++++++++++++++++++++++-
 15 files changed, 807 insertions(+), 74 deletions(-)
```

## Deviations from Design

1. **Activation manifest parsing (`pkg/core/manifest.blood`)**: `parse_activation_manifest` parses `[services.postgres]` (without building `[processes]` or doing any I/O) so the implied `postgresql_<version>` package and `PGHOST`/`PGPORT` environment variables are visible to `load_project_snapshot` (Rust/tools projects) and the unsynced cold fallback of `marrow env`. Warm activation still serves the pre-rendered snapshot written by `marrow sync` directly with no extra work.
2. **Busy-port check (`pkg/core/processes.blood`)**: Unsets `PGHOSTADDR`, `PGSERVICE`, and `PGSSLMODE`, checks `psql -V >/dev/null` so a missing binary is not misreported as a busy port, then runs `LC_ALL=C PGCONNECT_TIMEOUT=3 psql -Xw -h 127.0.0.1 -p "$p" -d postgres -c ''` and requires `Connection refused` on stderr. Any TCP listener (PostgreSQL or non-PostgreSQL, whether sending non-PG data, closing, or stalling past the 3 s connect timeout) is rejected before initialisation without adding any dependency.
3. **Empty plan output (`pkg/store/processes.blood`)**: When `--skip` leaves nothing to start, `marrow up` writes `marrow up: nothing to start, every selected process is skipped` to stderr and exits 0.
4. **Init `psql` flags (`pkg/core/processes.blood`)**: Passes `-X` (`--no-psqlrc`) alongside `-v ON_ERROR_STOP=1` so a user's `~/.psqlrc` cannot affect first-run initialisation.
5. **Binary size (`pkg/core/processes.blood`, `pkg/store/processes.blood`)**: Raw binary growth is `+16,384` bytes (`+0.60%`, 4 ELF pages; gzipped `+7,815` bytes / `+0.61%`), right at the 16,384-byte target and well under the 5% limit. Idiomatic `@cold` annotations (matching existing usage in `pkg/core`, `pkg/store`, and `pkg/registry`) were placed on the non-hot-path process/service helpers rather than dropping validation or error messages.

## Required Repository Checks

All three commands were run from the repository root at commit `9e65f5029b867a48af7dcec50630085e37aefa48` with `LC_ALL=C`:

```text
check_exit=0
lint_exit=0
test_exit=0
```

### 1. `timeout 180 env BLOOD_JOBS=1 blood check` (exit 0)

```text
ok: check
```

### 2. `blood lint` (exit 0)

```text
pkg/core/hash.blood:66:1: advice lint[swappable_str_params] (marrow.core.env_key): function `marrow.core.env_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
pkg/core/hash.blood:53:1: advice lint[swappable_str_params] (marrow.core.store_key): function `marrow.core.store_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
```

*(Both `swappable_str_params` advices are pre-existing in untouched `pkg/core/hash.blood`; zero lints on changed files.)*

### 3. `timeout 900 env BLOOD_JOBS=1 BLOOD_NO_VERDICT_CACHE=1 BLOOD_TEST_TIMEOUT_MS=90000 LC_ALL=C blood test` (exit 0)

```text
ok listed=0 picked=492 executed=492 passed=492 failed=0 skipped=0 refused=0
```

## Release Binary Size Comparison

Built with `BLOOD_JOBS=1 blood build marrow.main --release -o <file>` on `origin/main` (`6f06758015608e5f1aa037b01b15d2201eb55b08`) and on `feat/postgres-service` (`9e65f5029b867a48af7dcec50630085e37aefa48`):

| Build | Raw bytes | `gzip -9 -c <file> \| wc -c` |
| --- | ---: | ---: |
| `origin/main` (`6f06758`) | 2,714,016 | 1,273,085 |
| `feat/postgres-service` (`9e65f50`) | 2,730,400 | 1,280,900 |
| Difference | +16,384 (+0.60%) | +7,815 (+0.61%) |

```text
/home/antigravity/work/marrow-base-rebased raw=2714016 gz=1273085
/home/antigravity/work/marrow-new-rebased raw=2730400 gz=1280900
raw:  base=2714016  branch=2730400  diff=+16384 (+0.60%)
gzip: base=1273085  branch=1280900  diff=+7815 (+0.61%)
```

## Evidence Transcripts — PostgreSQL 16

Run as ordinary user `antigravity` (uid 1001) with `LC_ALL=C`, isolated `MARROW_HOME`, `MARROW_REGISTRY=/home/antigravity/ifiokjr/marrow/packages`, fresh temporary projects outside the repository, timeouts on all long commands, and bounded polling (no fixed sleeps).

```text
================================================================
EVIDENCE RUN: PostgreSQL 16 (port 15432)
User: antigravity (uid=1001)
MARROW_HOME=/home/antigravity/work/ev-v16/home
MARROW_REGISTRY=/home/antigravity/ifiokjr/marrow/packages
================================================================

--- Step 1: lock and sync (PostgreSQL 16) ---

$ marrow lock
locked 1 package(s) for linux-x86_64 -> /home/antigravity/work/ev-v16/proj-main/marrow.lock
[exit 0]

$ PostgreSQL entry in marrow.lock

[package.postgresql_16]
name = "postgresql_16"
version = "16.16.0"
target = "linux-x86_64"
url = "https://github.com/theseus-rs/postgresql-binaries/releases/download/16.16.0/postgresql-16.16.0-x86_64-unknown-linux-gnu.tar.gz"
sha256 = "f668fbc685cdcb71d6a82f57035bed7d97b059e2d8a1d3adf317ec36c5e861d2"
source_kind = "github-release"
attestation = "checksum"
bins = ["postgres", "initdb", "pg_ctl", "psql", "pg_isready", "createdb", "dropdb", "createuser", "dropuser", "pg_dump", "pg_dumpall", "pg_restore"]
strip_components = 1
store_key = "540876795a0539ff"

$ marrow sync
synced 1 package(s) (downloaded: 1, cached: 0, source: 0)
env ready: 81c81de3762cfe3c (12 bins, 0 scripts) -> /home/antigravity/work/ev-v16/home/envs/81c81de3762cfe3c
[exit 0]

--- Step 2 & 3: first marrow up, dependent waits for readiness, then SIGINT ---

$ marrow up (background, polling for app.done)

$ verify sockets & modes while running
700 .marrow/postgres
700 .marrow/postgres/data
600 .marrow/.gitignore
*
srwxrwxrwx 1 antigravity antigravity 0 Jan  1 13:19 .marrow/postgres/.s.PGSQL.15432
ls: cannot access '/tmp/.s.PGSQL.15432': No such file or directory

$ kill -INT <marrow pid> and wait
[marrow exit=130, shutdown_elapsed=0.068s]

$ output from first marrow up
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are disabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v16/proj-main/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default max_connections ... 100
[postgres] selecting default shared_buffers ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v16/proj-main/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:12.324 UTC [90773] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:12.324 UTC [90773] LOG:  listening on IPv4 address "127.0.0.1", port 15432
[postgres] 2027-01-01 13:19:12.332 UTC [90773] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-main/.marrow/postgres/.s.PGSQL.15432"
[postgres] 2027-01-01 13:19:12.342 UTC [90779] LOG:  database system was shut down at 2027-01-01 13:19:08 UTC
[postgres] 2027-01-01 13:19:12.350 UTC [90773] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:12.407 UTC [90785] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres] 2027-01-01 13:19:12.610 UTC [90773] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:12.614 UTC [90773] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:12.616 UTC [90773] LOG:  background worker "logical replication launcher" (PID 90783) exited with exit code 1
[postgres] 2027-01-01 13:19:12.616 UTC [90777] LOG:  shutting down
[postgres] 2027-01-01 13:19:12.620 UTC [90777] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:14.842 UTC [90777] LOG:  checkpoint complete: wrote 1870 buffers (11.4%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.027 s, sync=2.180 s, total=2.226 s; sync files=606, longest=0.008 s, average=0.004 s; distance=8678 kB, estimate=8678 kB; lsn=0/1D74DC8, redo lsn=0/1D74DC8
[postgres] 2027-01-01 13:19:14.851 UTC [90773] LOG:  database system is shut down
[postgres] 2027-01-01 13:19:14.898 UTC [90648] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:14.898 UTC [90648] LOG:  listening on IPv4 address "127.0.0.1", port 15432
[postgres] 2027-01-01 13:19:14.907 UTC [90648] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-main/.marrow/postgres/.s.PGSQL.15432"
[postgres] 2027-01-01 13:19:14.920 UTC [90875] LOG:  database system was shut down at 2027-01-01 13:19:14 UTC
[postgres] 2027-01-01 13:19:14.958 UTC [90648] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:15.053 UTC [90883] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15432 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:19:15.225 UTC [90648] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:15.232 UTC [90648] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:15.234 UTC [90648] LOG:  background worker "logical replication launcher" (PID 90878) exited with exit code 1
[postgres] 2027-01-01 13:19:15.235 UTC [90873] LOG:  shutting down
[postgres] 2027-01-01 13:19:15.241 UTC [90873] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:15.283 UTC [90873] LOG:  checkpoint complete: wrote 8 buffers (0.0%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.009 s, sync=0.015 s, total=0.048 s; sync files=7, longest=0.005 s, average=0.003 s; distance=0 kB, estimate=0 kB; lsn=0/1D74E40, redo lsn=0/1D74E40
[postgres] 2027-01-01 13:19:15.287 UTC [90648] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 4: restart keeps data and does not rerun init ---

$ marrow up (restart)
[marrow exit=130]

$ output from restart
[postgres] 2027-01-01 13:19:15.662 UTC [91013] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:15.662 UTC [91013] LOG:  listening on IPv4 address "127.0.0.1", port 15432
[postgres] 2027-01-01 13:19:15.672 UTC [91013] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-main/.marrow/postgres/.s.PGSQL.15432"
[postgres] 2027-01-01 13:19:15.685 UTC [91029] LOG:  database system was shut down at 2027-01-01 13:19:15 UTC
[postgres] 2027-01-01 13:19:15.695 UTC [91013] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:15.830 UTC [91041] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15432 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:19:15.914 UTC [91013] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:15.920 UTC [91013] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:15.923 UTC [91013] LOG:  background worker "logical replication launcher" (PID 91032) exited with exit code 1
[postgres] 2027-01-01 13:19:15.925 UTC [91027] LOG:  shutting down
[postgres] 2027-01-01 13:19:15.929 UTC [91027] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:15.961 UTC [91027] LOG:  checkpoint complete: wrote 3 buffers (0.0%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.008 s, sync=0.004 s, total=0.036 s; sync files=2, longest=0.003 s, average=0.002 s; distance=0 kB, estimate=0 kB; lsn=0/1D74EB8, redo lsn=0/1D74EB8
[postgres] 2027-01-01 13:19:15.966 UTC [91013] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 5: interrupted first run leaves no data directory, then complete run succeeds once ---

$ marrow up (interrupt during init.sql after INSERT 0 1)
[interrupted marrow exit=130]
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are disabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default max_connections ... 100
[postgres] selecting default shared_buffers ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:20.549 UTC [91235] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:20.549 UTC [91235] LOG:  listening on IPv4 address "127.0.0.1", port 15433
[postgres] 2027-01-01 13:19:20.559 UTC [91235] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/.s.PGSQL.15433"
[postgres] 2027-01-01 13:19:20.569 UTC [91241] LOG:  database system was shut down at 2027-01-01 13:19:16 UTC
[postgres] 2027-01-01 13:19:20.577 UTC [91235] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:20.629 UTC [91248] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres] 2027-01-01 13:19:20.895 UTC [91235] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:20.900 UTC [91235] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:20.900 UTC [91263] FATAL:  terminating connection due to administrator command
[postgres] 2027-01-01 13:19:20.900 UTC [91263] STATEMENT:  SELECT pg_sleep(3);
[postgres] 2027-01-01 13:19:20.902 UTC [91235] LOG:  background worker "logical replication launcher" (PID 91246) exited with exit code 1
[postgres] Cancel request sent
[postgres] psql:db/init.sql:8: FATAL:  terminating connection due to administrator command
[postgres] psql:db/init.sql:8: server closed the connection unexpectedly
[postgres] 	This probably means the server terminated abnormally
[postgres] 	before or while processing the request.
[postgres] psql:db/init.sql:8: error: connection to server was lost
[postgres] error: interrupted; /home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/data was not created
[postgres] 2027-01-01 13:19:20.905 UTC [91239] LOG:  shutting down
[postgres] 2027-01-01 13:19:20.909 UTC [91239] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:23.188 UTC [91239] LOG:  checkpoint complete: wrote 1870 buffers (11.4%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.027 s, sync=2.236 s, total=2.284 s; sync files=606, longest=0.015 s, average=0.004 s; distance=8678 kB, estimate=8678 kB; lsn=0/1D74DC8, redo lsn=0/1D74DC8
[postgres] 2027-01-01 13:19:23.196 UTC [91235] LOG:  database system is shut down

$ ls -la .marrow/postgres (must have no data directory)
total 8
drwx------ 2 antigravity antigravity 4096 Jan  1 13:19 .
drwx------ 3 antigravity antigravity 4096 Jan  1 13:19 ..
confirmed: .marrow/postgres/data does not exist

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

$ marrow up (complete run after interruption)
[complete marrow exit=130]
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are disabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default max_connections ... 100
[postgres] selecting default shared_buffers ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:27.796 UTC [91407] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:27.797 UTC [91407] LOG:  listening on IPv4 address "127.0.0.1", port 15433
[postgres] 2027-01-01 13:19:27.805 UTC [91407] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/.s.PGSQL.15433"
[postgres] 2027-01-01 13:19:27.817 UTC [91412] LOG:  database system was shut down at 2027-01-01 13:19:23 UTC
[postgres] 2027-01-01 13:19:27.826 UTC [91407] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:27.879 UTC [91419] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres]  pg_sleep 
[postgres] ----------
[postgres]  
[postgres] (1 row)
[postgres] 
[postgres] 2027-01-01 13:19:31.079 UTC [91407] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:31.085 UTC [91407] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:31.087 UTC [91407] LOG:  background worker "logical replication launcher" (PID 91416) exited with exit code 1
[postgres] 2027-01-01 13:19:31.088 UTC [91410] LOG:  shutting down
[postgres] 2027-01-01 13:19:31.092 UTC [91410] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:33.463 UTC [91410] LOG:  checkpoint complete: wrote 1870 buffers (11.4%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.033 s, sync=2.319 s, total=2.376 s; sync files=606, longest=0.009 s, average=0.004 s; distance=8678 kB, estimate=8678 kB; lsn=0/1D74DC8, redo lsn=0/1D74DC8
[postgres] 2027-01-01 13:19:33.473 UTC [91407] LOG:  database system is shut down
[postgres] 2027-01-01 13:19:33.514 UTC [91277] LOG:  starting PostgreSQL 16.16 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:33.514 UTC [91277] LOG:  listening on IPv4 address "127.0.0.1", port 15433
[postgres] 2027-01-01 13:19:33.524 UTC [91277] LOG:  listening on Unix socket "/home/antigravity/work/ev-v16/proj-interrupt/.marrow/postgres/.s.PGSQL.15433"
[postgres] 2027-01-01 13:19:33.537 UTC [91563] LOG:  database system was shut down at 2027-01-01 13:19:33 UTC
[postgres] 2027-01-01 13:19:33.573 UTC [91277] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:33.657 UTC [91571] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15433 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:19:33.779 UTC [91277] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:33.785 UTC [91277] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:33.787 UTC [91277] LOG:  background worker "logical replication launcher" (PID 91568) exited with exit code 1
[postgres] 2027-01-01 13:19:33.790 UTC [91561] LOG:  shutting down
[postgres] 2027-01-01 13:19:33.796 UTC [91561] LOG:  checkpoint starting: shutdown immediate
[postgres] 2027-01-01 13:19:33.838 UTC [91561] LOG:  checkpoint complete: wrote 8 buffers (0.0%); 0 WAL file(s) added, 0 removed, 0 recycled; write=0.009 s, sync=0.016 s, total=0.048 s; sync files=7, longest=0.005 s, average=0.003 s; distance=0 kB, estimate=0 kB; lsn=0/1D74E40, redo lsn=0/1D74E40
[postgres] 2027-01-01 13:19:33.843 UTC [91277] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 6: major version change over existing data is refused and data untouched ---

$ marrow up (with version changed from 16 to 19)
[postgres] error: /home/antigravity/work/ev-v16/proj-main/.marrow/postgres/data holds a PostgreSQL 16 cluster but [services.postgres] asks for version 19
[postgres] To keep the data, set version = "16" again, or dump it with pg_dump first. To start empty, move or remove /home/antigravity/work/ev-v16/proj-main/.marrow/postgres/data yourself.
error: process 'postgres' exited before it was ready
[exit 1]
PG_VERSION before=16 after=16

--- Step 7: busy port (non-PostgreSQL listener) is refused before initialisation ---

$ marrow up postgres (port 15434 occupied by non-PostgreSQL listener)
[postgres] error: port 15434 on 127.0.0.1 is already in use; stop that server or set another port in [services.postgres]
error: process 'postgres' exited before it was ready
[exit 1]
confirmed: .marrow/postgres/data was not created

--- Step 8: --skip postgres starts dependents at once without starting server ---

$ marrow up --skip postgres
[web] web started with PGHOST=127.0.0.1 PGPORT=15435
[exit 0]
confirmed: .marrow/postgres was not created

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 9: activation output showing PGHOST and PGPORT ---

$ marrow env --shell sh | grep -E 'PGHOST|PGPORT'
if [ -z "${MARROW_PREV_SET_PGHOST+x}" ]; then
  if [ -n "${PGHOST+x}" ]; then
    export MARROW_PREV_SET_PGHOST=1
    export MARROW_PREV_VAR_PGHOST="$PGHOST"
    export MARROW_PREV_SET_PGHOST=0
export PGHOST='127.0.0.1'
if [ -z "${MARROW_PREV_SET_PGPORT+x}" ]; then
  if [ -n "${PGPORT+x}" ]; then
    export MARROW_PREV_SET_PGPORT=1
    export MARROW_PREV_VAR_PGPORT="$PGPORT"
    export MARROW_PREV_SET_PGPORT=0
export PGPORT='15432'
export MARROW_MANAGED_VARS='PGHOST PGPORT'

$ marrow exec -- sh -c 'printf "PGHOST=%s PGPORT=%s\n" "$PGHOST" "$PGPORT"'
PGHOST=127.0.0.1 PGPORT=15432
```

## Evidence Transcripts — PostgreSQL 19

Run under the same conditions with `version = "19"`.

```text
================================================================
EVIDENCE RUN: PostgreSQL 19 (port 15442)
User: antigravity (uid=1001)
MARROW_HOME=/home/antigravity/work/ev-v19/home
MARROW_REGISTRY=/home/antigravity/ifiokjr/marrow/packages
================================================================

--- Step 1: lock and sync (PostgreSQL 19) ---

$ marrow lock
locked 1 package(s) for linux-x86_64 -> /home/antigravity/work/ev-v19/proj-main/marrow.lock
[exit 0]

$ PostgreSQL entry in marrow.lock

[package.postgresql_19]
name = "postgresql_19"
version = "19.0.0"
target = "linux-x86_64"
url = "https://github.com/theseus-rs/postgresql-binaries/releases/download/19.0.0/postgresql-19.0.0-x86_64-unknown-linux-gnu.tar.gz"
sha256 = "ec7044fb9e2f1126383a869e463c8028d403d161c6a4a88501f43ca64112b623"
source_kind = "github-release"
attestation = "checksum"
bins = ["postgres", "initdb", "pg_ctl", "psql", "pg_isready", "createdb", "dropdb", "createuser", "dropuser", "pg_dump", "pg_dumpall", "pg_restore"]
strip_components = 1
store_key = "a5e5d7e900ba7c99"

$ marrow sync
synced 1 package(s) (downloaded: 1, cached: 0, source: 0)
env ready: 5ddb2ea3c24e3aae (12 bins, 0 scripts) -> /home/antigravity/work/ev-v19/home/envs/5ddb2ea3c24e3aae
[exit 0]

--- Step 2 & 3: first marrow up, dependent waits for readiness, then SIGINT ---

$ marrow up (background, polling for app.done)

$ verify sockets & modes while running
700 .marrow/postgres
700 .marrow/postgres/data
600 .marrow/.gitignore
*
srwxrwxrwx 1 antigravity antigravity 0 Jan  1 13:19 .marrow/postgres/.s.PGSQL.15442
ls: cannot access '/tmp/.s.PGSQL.15442': No such file or directory

$ kill -INT <marrow pid> and wait
[marrow exit=130, shutdown_elapsed=0.077s]

$ output from first marrow up
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are enabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v19/proj-main/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default "max_connections" ... 100
[postgres] selecting default "shared_buffers" ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v19/proj-main/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:43.642 UTC [91966] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:43.642 UTC [91966] LOG:  listening on IPv4 address "127.0.0.1", port 15442
[postgres] 2027-01-01 13:19:43.651 UTC [91966] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-main/.marrow/postgres/.s.PGSQL.15442"
[postgres] 2027-01-01 13:19:43.665 UTC [91974] LOG:  database system was shut down at 2027-01-01 13:19:39 UTC
[postgres] 2027-01-01 13:19:43.673 UTC [91966] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:43.720 UTC [91982] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres] 2027-01-01 13:19:43.940 UTC [91966] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:43.946 UTC [91966] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:43.948 UTC [91966] LOG:  background worker "logical replication launcher" (PID 91977) exited with exit code 1
[postgres] 2027-01-01 13:19:43.949 UTC [91972] LOG:  shutting down
[postgres] 2027-01-01 13:19:43.954 UTC [91972] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:19:46.456 UTC [91972] LOG:  checkpoint complete: shutdown fast: wrote 1906 buffers (11.6%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.025 s, sync=2.459 s, total=2.507 s; sync files=610, longest=0.042 s, average=0.005 s; distance=8821 kB, estimate=8821 kB; lsn=0/01FF4030, redo lsn=0/01FF4030
[postgres] 2027-01-01 13:19:46.477 UTC [91966] LOG:  database system is shut down
[postgres] 2027-01-01 13:19:46.521 UTC [91835] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:46.521 UTC [91835] LOG:  listening on IPv4 address "127.0.0.1", port 15442
[postgres] 2027-01-01 13:19:46.530 UTC [91835] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-main/.marrow/postgres/.s.PGSQL.15442"
[postgres] 2027-01-01 13:19:46.542 UTC [92060] LOG:  database system was shut down at 2027-01-01 13:19:46 UTC
[postgres] 2027-01-01 13:19:46.562 UTC [92063] FATAL:  the database system is starting up
[postgres] 2027-01-01 13:19:46.578 UTC [91835] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:46.789 UTC [92075] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15442 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:19:46.903 UTC [91835] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:46.909 UTC [91835] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:46.912 UTC [91835] LOG:  background worker "logical replication launcher" (PID 92068) exited with exit code 1
[postgres] 2027-01-01 13:19:46.913 UTC [92058] LOG:  shutting down
[postgres] 2027-01-01 13:19:46.918 UTC [92058] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:19:46.959 UTC [92058] LOG:  checkpoint complete: shutdown fast: wrote 4 buffers (0.0%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.010 s, sync=0.013 s, total=0.046 s; sync files=6, longest=0.005 s, average=0.003 s; distance=4 kB, estimate=4 kB; lsn=0/01FF5408, redo lsn=0/01FF5408
[postgres] 2027-01-01 13:19:46.974 UTC [91835] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 4: restart keeps data and does not rerun init ---

$ marrow up (restart)
[marrow exit=130]

$ output from restart
[postgres] 2027-01-01 13:19:47.325 UTC [92203] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:47.325 UTC [92203] LOG:  listening on IPv4 address "127.0.0.1", port 15442
[postgres] 2027-01-01 13:19:47.335 UTC [92203] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-main/.marrow/postgres/.s.PGSQL.15442"
[postgres] 2027-01-01 13:19:47.347 UTC [92221] LOG:  database system was shut down at 2027-01-01 13:19:46 UTC
[postgres] 2027-01-01 13:19:47.355 UTC [92203] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:47.495 UTC [92231] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15442 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:19:47.580 UTC [92203] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:47.586 UTC [92203] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:47.588 UTC [92203] LOG:  background worker "logical replication launcher" (PID 92224) exited with exit code 1
[postgres] 2027-01-01 13:19:47.589 UTC [92219] LOG:  shutting down
[postgres] 2027-01-01 13:19:47.594 UTC [92219] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:19:47.623 UTC [92219] LOG:  checkpoint complete: shutdown fast: wrote 0 buffers (0.0%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.008 s, sync=0.004 s, total=0.034 s; sync files=2, longest=0.002 s, average=0.002 s; distance=0 kB, estimate=0 kB; lsn=0/01FF5488, redo lsn=0/01FF5488
[postgres] 2027-01-01 13:19:47.640 UTC [92203] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 5: interrupted first run leaves no data directory, then complete run succeeds once ---

$ marrow up (interrupt during init.sql after INSERT 0 1)
[interrupted marrow exit=130]
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are enabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default "max_connections" ... 100
[postgres] selecting default "shared_buffers" ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:52.023 UTC [92416] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:52.023 UTC [92416] LOG:  listening on IPv4 address "127.0.0.1", port 15443
[postgres] 2027-01-01 13:19:52.032 UTC [92416] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/.s.PGSQL.15443"
[postgres] 2027-01-01 13:19:52.043 UTC [92426] LOG:  database system was shut down at 2027-01-01 13:19:48 UTC
[postgres] 2027-01-01 13:19:52.050 UTC [92416] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:19:52.098 UTC [92431] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres] 2027-01-01 13:19:52.328 UTC [92416] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:19:52.333 UTC [92416] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:19:52.333 UTC [92446] FATAL:  terminating connection due to administrator command
[postgres] 2027-01-01 13:19:52.333 UTC [92446] DETAIL:  Signal sent by PID 92416, UID 1001.
[postgres] 2027-01-01 13:19:52.333 UTC [92446] STATEMENT:  SELECT pg_sleep(3);
[postgres] 2027-01-01 13:19:52.335 UTC [92448] LOG:  PID 92446 in cancel request did not match any process
[postgres] 2027-01-01 13:19:52.336 UTC [92416] LOG:  background worker "logical replication launcher" (PID 92429) exited with exit code 1
[postgres] Cancel request sent
[postgres] psql:db/init.sql:8: FATAL:  terminating connection due to administrator command
[postgres] psql:db/init.sql:8: server closed the connection unexpectedly
[postgres] 	This probably means the server terminated abnormally
[postgres] 	before or while processing the request.
[postgres] psql:db/init.sql:8: error: connection to server was lost
[postgres] error: interrupted; /home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/data was not created
[postgres] 2027-01-01 13:19:52.339 UTC [92424] LOG:  shutting down
[postgres] 2027-01-01 13:19:52.343 UTC [92424] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:19:54.589 UTC [92424] LOG:  checkpoint complete: shutdown fast: wrote 1906 buffers (11.6%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.026 s, sync=2.202 s, total=2.251 s; sync files=610, longest=0.041 s, average=0.004 s; distance=8821 kB, estimate=8821 kB; lsn=0/01FF4030, redo lsn=0/01FF4030
[postgres] 2027-01-01 13:19:54.611 UTC [92416] LOG:  database system is shut down

$ ls -la .marrow/postgres (must have no data directory)
total 8
drwx------ 2 antigravity antigravity 4096 Jan  1 13:19 .
drwx------ 3 antigravity antigravity 4096 Jan  1 13:19 ..
confirmed: .marrow/postgres/data does not exist

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

$ marrow up (complete run after interruption)
[complete marrow exit=130]
[postgres] The files belonging to this database system will be owned by user "antigravity".
[postgres] This user must also own the server process.
[postgres] 
[postgres] The database cluster will be initialized with locale "C".
[postgres] The default text search configuration will be set to "english".
[postgres] 
[postgres] Data page checksums are enabled.
[postgres] 
[postgres] creating directory /home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/data.init ... ok
[postgres] creating subdirectories ... ok
[postgres] selecting dynamic shared memory implementation ... posix
[postgres] selecting default "max_connections" ... 100
[postgres] selecting default "shared_buffers" ... 128MB
[postgres] selecting default time zone ... Etc/UTC
[postgres] creating configuration files ... ok
[postgres] running bootstrap script ... ok
[postgres] performing post-bootstrap initialization ... ok
[postgres] syncing data to disk ... ok
[postgres] 
[postgres] Success. You can now start the database server using:
[postgres] 
[postgres]     pg_ctl -D /home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/data.init -l logfile start
[postgres] 
[postgres] 2027-01-01 13:19:59.959 UTC [92605] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:19:59.959 UTC [92605] LOG:  listening on IPv4 address "127.0.0.1", port 15443
[postgres] 2027-01-01 13:19:59.970 UTC [92605] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/.s.PGSQL.15443"
[postgres] 2027-01-01 13:19:59.987 UTC [92615] LOG:  database system was shut down at 2027-01-01 13:19:55 UTC
[postgres] 2027-01-01 13:19:59.997 UTC [92605] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:20:00.019 UTC [92620] FATAL:  database "antigravity" does not exist
[postgres] CREATE ROLE
[postgres] You are now connected to database "app" as user "antigravity".
[postgres] CREATE TABLE
[postgres] INSERT 0 1
[postgres]  pg_sleep 
[postgres] ----------
[postgres]  
[postgres] (1 row)
[postgres] 
[postgres] 2027-01-01 13:20:03.379 UTC [92605] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:20:03.385 UTC [92605] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:20:03.388 UTC [92605] LOG:  background worker "logical replication launcher" (PID 92619) exited with exit code 1
[postgres] 2027-01-01 13:20:03.388 UTC [92613] LOG:  shutting down
[postgres] 2027-01-01 13:20:03.393 UTC [92613] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:20:05.917 UTC [92613] LOG:  checkpoint complete: shutdown fast: wrote 1906 buffers (11.6%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.025 s, sync=2.481 s, total=2.530 s; sync files=610, longest=0.053 s, average=0.005 s; distance=8821 kB, estimate=8821 kB; lsn=0/01FF4030, redo lsn=0/01FF4030
[postgres] 2027-01-01 13:20:05.940 UTC [92605] LOG:  database system is shut down
[postgres] 2027-01-01 13:20:05.989 UTC [92460] LOG:  starting PostgreSQL 19.0 on x86_64-pc-linux-gnu, compiled by gcc (Debian 12.2.0-14+deb12u1) 12.2.0, 64-bit
[postgres] 2027-01-01 13:20:05.989 UTC [92460] LOG:  listening on IPv4 address "127.0.0.1", port 15443
[postgres] 2027-01-01 13:20:05.999 UTC [92460] LOG:  listening on Unix socket "/home/antigravity/work/ev-v19/proj-interrupt/.marrow/postgres/.s.PGSQL.15443"
[postgres] 2027-01-01 13:20:06.010 UTC [92773] LOG:  database system was shut down at 2027-01-01 13:20:05 UTC
[postgres] 2027-01-01 13:20:06.050 UTC [92460] LOG:  database system is ready to accept connections
[postgres] 2027-01-01 13:20:06.150 UTC [92783] FATAL:  database "antigravity" does not exist
[app] app-start PGHOST=127.0.0.1 PGPORT=15443 has_pg_version=yes
[app] 1|seeded-once
[app] app_test
[app] app_user
[postgres] 2027-01-01 13:20:06.243 UTC [92460] LOG:  received fast shutdown request
[postgres] 2027-01-01 13:20:06.249 UTC [92460] LOG:  aborting any active transactions
[postgres] 2027-01-01 13:20:06.251 UTC [92460] LOG:  background worker "logical replication launcher" (PID 92778) exited with exit code 1
[postgres] 2027-01-01 13:20:06.252 UTC [92771] LOG:  shutting down
[postgres] 2027-01-01 13:20:06.257 UTC [92771] LOG:  checkpoint starting: shutdown fast
[postgres] 2027-01-01 13:20:06.301 UTC [92771] LOG:  checkpoint complete: shutdown fast: wrote 4 buffers (0.0%), wrote 3 SLRU buffers; 0 WAL file(s) added, 0 removed, 0 recycled; write=0.010 s, sync=0.015 s, total=0.050 s; sync files=6, longest=0.005 s, average=0.003 s; distance=4 kB, estimate=4 kB; lsn=0/01FF5408, redo lsn=0/01FF5408
[postgres] 2027-01-01 13:20:06.319 UTC [92460] LOG:  database system is shut down

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 6: major version change over existing data is refused and data untouched ---

$ marrow up (with version changed from 19 to 16)
[postgres] error: /home/antigravity/work/ev-v19/proj-main/.marrow/postgres/data holds a PostgreSQL 19 cluster but [services.postgres] asks for version 16
[postgres] To keep the data, set version = "19" again, or dump it with pg_dump first. To start empty, move or remove /home/antigravity/work/ev-v19/proj-main/.marrow/postgres/data yourself.
error: process 'postgres' exited before it was ready
[exit 1]
PG_VERSION before=19 after=19

--- Step 7: busy port (non-PostgreSQL listener) is refused before initialisation ---

$ marrow up postgres (port 15444 occupied by non-PostgreSQL listener)
[postgres] error: port 15444 on 127.0.0.1 is already in use; stop that server or set another port in [services.postgres]
error: process 'postgres' exited before it was ready
[exit 1]
confirmed: .marrow/postgres/data was not created

--- Step 8: --skip postgres starts dependents at once without starting server ---

$ marrow up --skip postgres
[web] web started with PGHOST=127.0.0.1 PGPORT=15445
[exit 0]
confirmed: .marrow/postgres was not created

$ pgrep -a -u antigravity -x postgres
[exit 1 - no postgres process left]

--- Step 9: activation output showing PGHOST and PGPORT ---

$ marrow env --shell sh | grep -E 'PGHOST|PGPORT'
if [ -z "${MARROW_PREV_SET_PGHOST+x}" ]; then
  if [ -n "${PGHOST+x}" ]; then
    export MARROW_PREV_SET_PGHOST=1
    export MARROW_PREV_VAR_PGHOST="$PGHOST"
    export MARROW_PREV_SET_PGHOST=0
export PGHOST='127.0.0.1'
if [ -z "${MARROW_PREV_SET_PGPORT+x}" ]; then
  if [ -n "${PGPORT+x}" ]; then
    export MARROW_PREV_SET_PGPORT=1
    export MARROW_PREV_VAR_PGPORT="$PGPORT"
    export MARROW_PREV_SET_PGPORT=0
export PGPORT='15442'
export MARROW_MANAGED_VARS='PGHOST PGPORT'

$ marrow exec -- sh -c 'printf "PGHOST=%s PGPORT=%s\n" "$PGHOST" "$PGPORT"'
PGHOST=127.0.0.1 PGPORT=15442
```

## What Was Not Tested

- `linux-arm64` and `darwin-arm64` PostgreSQL archives at runtime (the recipes, URLs, checksum URLs, and SHA-256 digests are covered by `postgresql_recipes_resolve_verified_targets_and_bins`, but only `linux-x86_64` binaries were downloaded and executed on this Ubuntu 24.04 x86_64 VM).
- macOS `/bin/sh` and BSD `wc`/`sed`/`sleep` execution of the generated PostgreSQL shell script (only Ubuntu 24.04 `/bin/sh` / `dash` and GNU coreutils were executed).
- Triggering the 30-second `SIGKILL` fallback against a real hanging PostgreSQL server during `marrow up` shutdown (only clean fast shutdown under `SIGINT` and the unit test's 5-second `stop_int`/`stop_timeout` handling were exercised).
- Interactive terminal `Ctrl-C` delivered by a TTY line discipline (evidence delivered `SIGINT` directly via `kill -INT` to the `marrow` PID).
- Running `pg_dump` / `pg_restore` to migrate data across a major version upgrade (only the version-mismatch refusal and untouched `PG_VERSION` were verified).
- A live PostgreSQL server occupying the configured port during Step 7 (Step 7 tested a non-PostgreSQL TCP listener; a PostgreSQL listener follows the same non-`Connection refused` failure path).
