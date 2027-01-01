# Setup Steps Follow-up Evidence

## 1. Changes by Numbered Item

- **Merge `origin/main`**: Merged `origin/main` (`7acf3e2`, Marrow v0.1.1) into `feat/setup-steps` via normal merge commit `78814b5`. Updated `build_child_env` call in `pkg/store/setup.blood` to pass the new 5th `maybe_lock` parameter.
- **A.1 — Fingerprint index mismatch**: `walk_prefix_for_patterns` now resolves unknown readdir entries via `lstat` and yields only `File` or `Symlink` (never FIFOs, sockets, or devices). `compute_step_fingerprint` builds `hashed_paths` alongside `kinds` and `hashes`, and passes `hashed_paths` to `setup_fingerprint` so all three arrays always match 1:1. Verified failing before the fix with `setup_defect1_non_regular_fifo_not_in_inputs_or_fingerprint` (`3 != 2`).
- **A.2 — Symlink ancestor escape**: Added `check_no_symlink_ancestors` and `plain_parent_dir`. For plain input paths, every proper ancestor directory is checked with `lstat`; for wildcard patterns, every component of `pattern_literal_prefix` is checked with `lstat`. Any symlink fails with `setup step '<name>' input '<pattern>' goes through the symbolic link '<rel>'`. A symlink as the last component of a plain path remains allowed and is hashed by link text. Verified failing before the fix with `setup_defect2_rejects_symlink_ancestor_in_inputs`.
- **A.3 — Newline in matched path**: `compute_step_fingerprint` rejects any matched path containing `\n` with `setup step '<name>' matched an input path containing a newline`. Verified failing before the fix with `setup_defect3_rejects_newline_in_matched_input_path`.
- **B.4 — Sorted cursor cache lookup**: Replaced quadratic `find_cached_input` scan with a single `cache_idx` cursor advancing across sorted `prev.inputs` alongside sorted `paths`. Unsorted entries in a corrupted record only cause cache misses (re-reads), never wrong results.
- **B.5 — Clock removed from read-only path**: Passed `now_ns: i64` into `compute_step_fingerprint` and `evaluate_setup_step`. `collect_due_steps` and `sync_setup_due_line` pass `0i64` and no longer require `std.sys.Clock`; `run_setup` reads `std.sys.Clock.wall().ns` once per step. Moved the `sync_setup_due_line` call back into `cmd_sync` in `apps/marrow/cli.blood` and removed the post-`dispatch` `sync` special case from `apps/marrow/main.blood` (keeping only `up` and `setup` dispatch in `main.blood`).
- **B.6 — Single catch in `sync_setup_due_line`**: Combined `load_project_files` and `collect_due_steps` into one `try { ... } catch { ... }` block so the explicit `StoreError` catch list appears once.
- **B.7 — Missing hermetic tests**: Added `setup_defect1_non_regular_fifo_not_in_inputs_or_fingerprint`, `setup_defect2_rejects_symlink_ancestor_in_inputs`, `setup_defect3_rejects_newline_in_matched_input_path`, and `setup_input_cmd_force_failure_restore_and_multiline_record` covering (a) input change propagation, (b) command change rerun, (c) forcing only a dependency (`dependency 'base' ran again`), (d) failing command exit status 23 / later step skipped, (e) failed rerun deleting the record before run so restoring old input leaves it due, and (f) multi-line command record round trip.
- **C — Bounded size pass**: Reused `marrow.core.EnvVar` in place of `SetupDepToken`, replaced `"${...}"` interpolation in `write_setup_record` with `buf_push_i64` / `push_u64`, unified the `sync_setup_due_line` catch block, and marked cold setup helpers `@inline(never)`. Compared against merged `origin/main` (`7acf3e2`), gzip-6 shrank by 168 bytes relative to the intermediate A+B build (`1,215,651` → `1,215,483`) and stayed `+257` bytes vs before-pass (`1,215,226` → `1,215,483`) because of the added defect 1–3 checks; raw remained `+4,096` page-aligned (`2,570,656` → `2,574,752`, `3.12%`).

## 2. CLI Evidence Transcripts

```text
=== symlink-ancestor error ===
$ marrow setup
error: setup step 'prep' input 'link/sub/file.txt' goes through the symbolic link 'link'
exit=1
$ marrow setup (wildcard)
error: setup step 'prep' input 'link/sub/**' goes through the symbolic link 'link'
exit=1

=== marrow sync due line and clean no-due line ===
$ marrow sync (due)
synced 0 package(s) (downloaded: 0, cached: 0, source: 0)
env ready: 3451381f8ce925f6 (0 bins, 0 scripts) -> $TMP/store/envs/3451381f8ce925f6
setup due: prep (run `marrow setup`)
exit=0
run.log exists? no
$ marrow setup
setup prep: echo ran >> run.log
exit=0
$ marrow sync (up to date)
synced 0 package(s) (downloaded: 0, cached: 0, source: 0)
env ready: 3451381f8ce925f6 (0 bins, 0 scripts) -> $TMP/store/envs/3451381f8ce925f6
exit=0

=== (a) fresh checkout ===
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

=== (b) second marrow setup (skipped) ===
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

=== (f) two concurrent marrow setup runs ===
run1 exit=0 stderr:
setup slow: echo ran >> run.log; sleep 2
run2 exit=0 stderr:
setup: waiting for another marrow setup in this checkout
setup slow: up to date
run.log lines: 1
ran
```

## 3. Timings (1,000 and 10,000 small input files)

```text
=== 1,000 small input files ===
first run (cold, hashes 1000 files): 141.56ms
second run (racy window, re-reads 1000 files): 39.38ms
steady-state marrow setup (20 runs): min=14.30ms median=15.48ms
steady-state marrow setup --check (20 runs): min=14.26ms median=16.53ms

=== 10,000 small input files ===
steady-state marrow setup --check (10,000 inputs) (20 runs): min=74.41ms median=87.13ms
```

## 4. Verification Command Outputs

### `timeout 180 env BLOOD_JOBS=1 blood check`
```text
ok: check
```

### `blood lint`
Both `swappable_str_params` advice lines on `pkg/core/hash.blood` (`env_key` and `store_key`) also appear on `origin/main` (`7acf3e2`). The new `check_no_symlink_ancestors` helper also emits a `swappable_str_params` advice line (exit code 0, zero warnings/errors).
```text
pkg/core/hash.blood:66:1: advice lint[swappable_str_params] (marrow.core.env_key): function `marrow.core.env_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
pkg/core/hash.blood:53:1: advice lint[swappable_str_params] (marrow.core.store_key): function `marrow.core.store_key` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
pkg/store/setup.blood:296:1: advice lint[swappable_str_params] (marrow.store.check_no_symlink_ancestors): function `marrow.store.check_no_symlink_ancestors` takes 4 consecutive `str` parameters; adjacent strings are easy to transpose at call sites | fix: group related string arguments into a named struct or wrap distinct roles in newtypes
```

### `timeout 900 env BLOOD_JOBS=1 BLOOD_NO_VERDICT_CACHE=1 BLOOD_TEST_TIMEOUT_MS=90000 LC_ALL=C blood test` (tail)
```text
ok listed=0 picked=454 executed=454 passed=454 failed=0 skipped=0 refused=0
```

## 5. Binary Sizes

Measured against merged `origin/main` (`7acf3e2`):
```text
origin/main (7acf3e2): raw=2496928 gz6=1179550
before size pass:      raw=2570656 (+73728, 2.95%) gz6=1215226 (+35676, 3.02%)
after size pass:       raw=2574752 (+77824, 3.12%) gz6=1215483 (+35933, 3.05%)
pass delta:            raw=4096 gz6=257
```

## 6. Untested or Uncertain

- Absolute binary size growth (`+77,824` bytes raw / `+35,933` bytes gzip-6 vs merged `origin/main`) exceeds the 16,384-byte aspirational cap, though percentage growth (`3.12%` raw / `3.05%` gzip-6) stays well below 5%.
- Only Linux x86_64 was executed in this VM; macOS/darwin was not tested.
