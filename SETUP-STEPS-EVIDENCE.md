# Setup Steps Evidence

## 1. Final Design and Deviations

- **Core parsing & matching** (`pkg/core/setup.blood`, `pkg/core/manifest.blood`, `pkg/core/toml.blood`, `pkg/core/hash.blood`):
  - `SetupSpec` holds `name`, `run`, `inputs`, `outputs`, `depends_on`.
  - Strict TOML rules apply to `[setup]` and `[setup.*]` in full manifest parses (`parse_manifest`), rejecting duplicate tables, duplicate keys, array tables, unknown keys, wrong types, invalid names (reusing `valid_process_name`), bad patterns, unknown dependencies, and dependency cycles (naming the steps involved).
  - `parse_activation_manifest` skips `[setup.*]` parsing, validation, and allocation.
  - Pure segment-based glob matcher supports `*`, `?`, and `**`, plus `pattern_literal_prefix` to walk only leading literal directory segments.
  - Fingerprints use length-prefixed SHA-256 over patterns and sorted matched entries (path, kind `'f'`/`'l'`, content hash). Store record directory is keyed by `setup_root_key(project_root)` only.
- **Store execution, caching & locking** (`pkg/store/setup.blood`):
  - Record files live at `<MARROW_HOME>/setup/<root_key>/<name>.rec` using a defensively parsed line-oriented format with length-prefixed command text, run token, fingerprint, snapshot wall-clock ns, dependency tokens, and per-input identity cache (`kind`, `len`, `inode`, `inode_hi`, `mtime_ns`, `ctime_ns`, `sha256`, `path`).
  - Racy-entry rule re-reads entries whose `mtime_ns` or non-zero `ctime_ns` is not at least 2 seconds older than the stored snapshot time; when up to date and cache entries were refreshed, the record is atomically rewritten keeping the existing run token.
  - Exclusive advisory file lock per checkout at `<record_dir>/.lock` reuses `try_acquire_blob_lock_at_path`, `sleep_lock_wait_slice`, and `close_blob_lock` from `pkg/store/download.blood`.
  - `marrow setup` and the post-`sync` due notice are dispatched in `apps/marrow/main.blood` (matching `marrow up`) so `dispatch` and existing CLI tests keep their original effect signatures without `std.sys.Clock`.
- **Deviations from prompt & notes**:
  - **Binary size target**: Release binary grew by `+65,536` bytes raw (`2.65%`) and `+33,811` bytes gzip-6 (`2.90%`). Both percentages are below 5%, but the absolute byte deltas exceed the 16,384-byte target because `.text` grew by `+62,528` bytes (even after eliminating `Map<str, str>` in favor of `Vec<SetupDepToken>` and sharing `collect_due_steps`). Exact section diff: `.text` `+62,528`, `.rodata` `+1,024`, `.blood_loc` `+2,221`, `.blood_blame` `+2,584`.
  - **Declaration tie-break order**: Uses the exact same single-pass iterative topological sort as `parse_processes` in `pkg/core/processes.blood`.
  - **No `hyperfine` installed**: Used bash loops around `date +%s%N` for timing measurements.
  - **`marrow setup` with missing plain input on first run**: `--check` reports `never run` when no record exists yet (first-check rule takes precedence over `input '<path>' is missing`), and running the step fails with `error: setup step '<name>' input '<path>' is missing` without running the command.
  - **Entry/hook/exec/run/up**: None were modified to run setup steps; `marrow sync` prints only the one-line `setup due: ...` notice when steps are due.

## 2. CLI Evidence Transcripts (a-l)

```text
=== (a) fresh checkout: first marrow setup runs every step in order ===
$ marrow setup
setup first: echo first >> run.log && touch out-first
setup middle: echo middle >> run.log && touch out-middle
setup last: echo last >> run.log && touch out-last
setup unrelated: echo unrelated >> run.log && touch out-unrelated
exit=0
run.log:
first
middle
last
unrelated

=== (b) second marrow setup: every step is skipped ===
$ marrow setup
setup first: up to date
setup middle: up to date
setup last: up to date
setup unrelated: up to date
exit=0
run.log lines: 0

=== (c) change one input of middle step ===
$ marrow setup
setup first: up to date
setup middle: echo middle >> run.log && touch out-middle
setup last: echo last >> run.log && touch out-last
setup unrelated: up to date
exit=0
run.log:
middle
last

=== (d) failing step ===
$ marrow setup
setup ok: echo ok >> run.log
setup boom: echo boom >> run.log; exit 42
error: setup step 'boom' failed (exit 42)
exit=42
run.log:
ok
boom
$ marrow setup --check
boom: never run
after: dependency 'boom' is due
exit=1

=== (e) interrupted step (INT and KILL) ===
$ timeout -s INT 1 marrow setup
setup slow: echo started >> run.log; sleep 5; echo finished >> run.log
exit=124
$ marrow setup --check (after INT)
slow: never run
exit=1
$ timeout -s KILL 1 marrow setup
setup slow: echo started >> run.log; sleep 5; echo finished >> run.log
$TMP/run.sh: line 92: 21371 Killed                  timeout -s KILL 1 "$BIN" setup
exit=137
$ marrow setup --check (after KILL)
slow: never run
exit=1
$ timeout 15 marrow setup (full run after KILL)
setup slow: echo started >> run.log; sleep 5; echo finished >> run.log
exit=0
run.log:
started
started
started
finished

=== (f) two concurrent marrow setup runs with a slow step ===
run1 exit=0 stderr:
setup slow: echo ran >> run.log; sleep 2
run2 exit=0 stderr:
setup: waiting for another marrow setup in this checkout
setup slow: up to date
run.log lines: 1
ran

=== (g) second Git worktree has separate records ===
$ marrow setup (main worktree)
setup prep: echo prep-in-$PWD >> "$TMP/g.log"
exit=0
$ marrow setup --check (new worktree)
prep: never run
exit=1
$ marrow setup (new worktree)
setup prep: echo prep-in-$PWD >> "$TMP/g.log"
exit=0
$ marrow setup --check (original worktree)
setup: up to date
exit=0
g.log:
prep-in-$TMP/proj_g
prep-in-$TMP/proj_g_wt

=== (h) --check when due and when up to date ===
$ marrow setup --check (up to date)
setup: up to date
exit=0
$ marrow setup --check (due)
first: inputs changed
middle: dependency 'first' is due
last: dependency 'middle' is due
exit=1
$ marrow setup --check --force (usage error)
error: --check cannot be combined with --force
exit=2

=== (i) --force with and without step name ===
setup first: echo first >> run.log && touch out-first
setup middle: echo middle >> run.log && touch out-middle
setup last: echo last >> run.log && touch out-last
setup unrelated: up to date
exit=0
$ marrow setup --force first
setup first: echo first >> run.log && touch out-first
exit=0
run.log:
first
$ marrow setup --force
setup first: echo first >> run.log && touch out-first
setup middle: echo middle >> run.log && touch out-middle
setup last: echo last >> run.log && touch out-last
setup unrelated: echo unrelated >> run.log && touch out-unrelated
exit=0
run.log:
first
middle
last
unrelated

=== (j) dependency cycle and unknown dependency ===
$ marrow setup (cycle)
error: invalid marrow.toml: setup dependency cycle involving: a, b
exit=1
$ marrow setup (unknown dep)
error: invalid marrow.toml: setup step 'a' depends on unknown step 'missing'
exit=1

=== (k) deleted output, missing plain input, empty wildcard ===
$ marrow setup --check (missing plain input)
gen: never run
outonly: never run
exit=1
$ marrow setup gen (hard error on missing plain input)
error: setup step 'gen' input 'missing.in' is missing
exit=1
$ marrow setup outonly (empty wildcard is valid)
setup outonly: touch artifact.txt
exit=0
$ marrow setup --check (deleted output)
outonly: output 'artifact.txt' is missing
exit=1

=== (l) marrow sync due line (due and up to date) ===
$ marrow sync (due)
synced 0 package(s) (downloaded: 0, cached: 0, source: 0)
env ready: 620828d22a182dbe (0 bins, 0 scripts) -> $TMP/store/envs/620828d22a182dbe
setup due: prep (run `marrow setup`)
exit=0
run.log exists? no
$ marrow setup
setup prep: echo ran >> run.log
exit=0
$ marrow sync (up to date)
synced 0 package(s) (downloaded: 0, cached: 0, source: 0)
env ready: 620828d22a182dbe (0 bins, 0 scripts) -> $TMP/store/envs/620828d22a182dbe
exit=0
```

## 3. Timings (m: 1,000 small input files)

```text
=== (m) 1,000 small input files timing ===
first run (cold, hashes 1000 files): 128.61ms
second run (racy window, re-reads 1000 files): 38.55ms
steady-state marrow setup (20 runs): min=15.99ms median=17.36ms
steady-state marrow setup --check (20 runs): min=15.53ms median=15.98ms
plain no-op marrow sync (no setup) (20 runs): min=7.17ms median=7.54ms
```

## 4. Verification Command Outputs

### `timeout 180 env BLOOD_JOBS=1 blood check`
```text
ok: check
```

### `blood lint`
```text
pkg/core/hash.blood:66:1: advice lint[swappable_str_params] (marrow.core.env_key): function `marrow.core.env_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
pkg/core/hash.blood:53:1: advice lint[swappable_str_params] (marrow.core.store_key): function `marrow.core.store_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
```

### `timeout 900 env BLOOD_JOBS=1 BLOOD_NO_VERDICT_CACHE=1 BLOOD_TEST_TIMEOUT_MS=90000 LC_ALL=C blood test` (tail)
```text
ok listed=0 picked=434 executed=434 passed=434 failed=0 skipped=0 refused=0
```

## 5. Binary Sizes

```text
main raw: 2472352  feat raw: 2537888  diff: 65536 (2.65%)
main gz6: 1166991  feat gz6: 1200802  diff: 33811 (2.90%)
```

## 6. Untested or Uncertain

- Binary size delta exceeds the 16,384-byte absolute cap (`+65,536` raw / `+33,811` gzip-6), though it stays under the 5% cap (`2.65%` raw / `2.90%` gzip-6).
- `marrow.store.run_setup` was tested directly on Linux x86_64; macOS/darwin behavior was not executed in this VM.
- Multi-line command persistence in `.rec` files is implemented via `cmd_len=` length prefixing but was not separately exercised in the CLI transcript.
