# Marrow Architecture

Marrow reads project manifests, user package profiles and machine manifests. It shares downloaded artifacts and installed packages across environments.

---

## 1. Product Vision & Blood Foundation

Marrow aims to manage project tools, user configuration and machine settings with TOML manifests. Today it builds project environments, user profiles with dotfiles, and machine generations with services and system settings.

### Why Blood (`v0.0.28`)

[Blood](https://github.com/anomalyco/blood) compiles the CLI to a native executable. The entry point supplies host services and a live command runner. Functions declare the services they need, such as filesystem and environment access. Manifest parsing and environment key hashing take their inputs directly. Tests can supply a different command runner.

---

## 2. Isolated Environment View (Zero-Prefix Workflow)

`marrow sync` prepares a project directory containing links to installed binaries, executable wrappers and shell snapshots. The shell hook uses that directory on entry.

```mermaid
flowchart LR
    CD["Directory change"] --> HOOK["zsh, bash, fish or nu hook"]
    HOOK --> ENV["marrow env --synced-only"]
    ENV --> KEY["Hash target, project root, manifest and lockfile"]
    KEY --> VIEW["envs/&lt;env-key&gt;/"]
    VIEW --> BIN["bin/ with package links and script wrappers"]
    VIEW --> SNAP["ready and env.&lt;shell&gt;"]
    SNAP --> SHELL["Shell applies PATH and environment changes"]
```

### How Activation Works

1. **Trigger** — `marrow hook` prints shell code. Zsh and fish run it on directory changes. Bash checks for a directory change at the next prompt. Nushell watches `PWD` and requests JSON. All four call `marrow env --synced-only`.
2. **Lookup** — Marrow searches upward for `marrow.toml`, parses it and computes the environment key from the host target, absolute project root and exact contents of the manifest and lockfile. A missing lockfile contributes an empty string.
3. **Snapshot** — Marrow checks the key and root in `ready` and checks the format of `env.<shell>`. Explicit Rust toolchains and standalone tools require additional local checks. On a hit the shell applies the snapshot. On a miss the hook deactivates a previous environment or stays inactive. It never installs packages. Run `marrow sync` to prepare the view. Manual `marrow env` can render a missing snapshot for projects without standalone tools or an explicit Rust toolchain.
4. **Commands** — The first directory on `PATH` is `envs/<env-key>/bin`. Package binaries link to the store. Script wrappers run the configured shell with `-c`. With the ecosystem enabled and `expose_bins = true`, npm and pnpm add `<project>/node_modules/.bin` once. Deno adds `<project>/.deno/bin` and, when available, `$HOME/.deno/bin`.
5. **Isolation** — The default `overlay` mode keeps the previous `PATH` after those directories. In `strict` mode only `/usr/bin:/bin` follows them. With `restore = true` (the default), the hook saves the previous path and managed variables for restoration on exit.

### Git Hooks Integration

Run `marrow hooks install` to write one shim for each hook declared in `[hooks]`. It writes where Git reads hooks: the directory all linked worktrees share, or `core.hooksPath` when that is set. It stops without changing anything if a hook it did not write has the name; `--force` saves that hook and `marrow hooks uninstall` puts it back. A shim records the path of the `marrow` that installed it and falls back to `PATH`. It calls `marrow hooks run <hook>`, which runs the committing checkout's checks in order inside the project environment.

---

## 3. Unified 3-Tier Scope

The tiers have different levels of support.

```mermaid
flowchart TD
    M["Machine packages, services and settings"]
    U["User profile packages, environment and dotfiles"]
    P["Project packages, scripts and environment"]
    M --> U
    U --> P
```

| Tier | Manifest | Replaces | Activation Scope | Switch Semantics |
| --- | --- | --- | --- | --- |
| **1. Project** | `marrow.toml` + `marrow.lock` | Project shells | Directory tree | The shell hook applies or restores the environment. |
| **2. User Profile** | `marrow.profile.toml` | User package lists and dotfiles | Shells with the profile’s `current/bin` on `PATH`, and links under `$HOME` | `profile switch` updates the `[files]` links and the `current` symlink. `profile rollback` restores the previous generation. |
| **3. Machine** | `marrow.machine.toml` | Host configuration | Host system or one user’s services | `machine switch` applies services and settings and updates `current`. `machine rollback` restores the previous generation. |

Projects and profiles share the catalog, blob cache and package store. Profiles use exact recipe pins. `marrow profile sync` prepares the packages. Switching a profile changes only the files it declares and never edits shell configuration you own. Add `$XDG_STATE_HOME/marrow/profile/current/bin` (by default `~/.local/state/marrow/profile/current/bin`) to your path to use its tools. Project tools take precedence in overlay mode.

### Machine Generations

`marrow machine` reuses the profile pin resolution, package sync, generation staging, validation and writer lock. Its generations add launchd and systemd units, a sysctl drop-in and a snapshot of earlier macOS preferences, each recorded by SHA-256.

```mermaid
flowchart LR
    CHECK["Validate manifest, store and host files"] --> STAGE["Stage gen-N"]
    STAGE --> PEND["Write .pending"]
    PEND --> APPLY["Apply settings, flip current, update services"]
    APPLY -->|success| DONE["Remove .pending"]
    APPLY -->|failure or interruption| UNDO["Restore the previous generation"]
    UNDO --> DONE
```

- **Rollback by construction** — The marker names the newer generation. Undoing a failed switch, resuming an interrupted one and `machine rollback` all run the same steps back to that generation’s `prev`.
- **Host boundary** — Every host tool (`systemctl`, `launchctl`, `defaults`, `sysctl`, `brew`) runs through `CommandRunner`, and host directories can be overridden. Tests exercise both platforms without root.
- **Ownership** — Marrow never replaces or removes a host file without its marker comment.

See the [machine manifest](manifest-spec.md#5-marrowmachinetoml-tier-3--machine-configuration) for the format and limits.

---

## 4. Artifact Sourcing & Trust Hierarchy

Marrow uses prebuilt artifacts by default. The [lockfile rules](manifest-spec.md#2-marrowlock-deterministic-lockfile) describe digest resolution and offline operation.

1. **Upstream releases** — Recipes can name GitHub release assets or supply HTTPS URLs for other distributions.
   - Fetched over HTTPS (`curl --proto =https --proto-redir =https`). `GITHUB_TOKEN` is sent only to `github.com` / `api.github.com` on port 443.
   - During `sync`, prebuilt artifacts missing from `store/` must match the 64-hex SHA-256 digest in `marrow.lock` before extraction. Warm real `store/` directories are reused without reading or rehashing cached blobs.
   - **Provenance at lock**. A recipe with a `[provenance]` table pins the signer of its GitHub build provenance: the repository's numeric ID, the signing workflow, the source ref and the runner type. For such a package `marrow lock` fetches the artifact, checks its SHA-256, and verifies the Sigstore bundle for that digest before writing the entry. A failed or impossible check fails the lock. See [Lockfile & Trust Rules](manifest-spec.md#lockfile--trust-rules) for the record it writes, offline behaviour and the opt-out.
     - **Who checks the signature**. Marrow runs the GitHub CLI that its own catalog pins by SHA-256 (`gh attestation verify`), fetched into the store for this purpose and never put on a project's `PATH`. The CLI verifies the DSSE signature, the certificate chain to the Fulcio root, the transparency log entry and its signed time, using Sigstore trust roots it refreshes through TUF. Marrow then compares the verified certificate with the recipe's signer and the attested subject with the digest it is locking. Blood has no audited X.509 or ECDSA P-256/P-384 code, so Marrow contains no signature verification of its own.
     - **What anchors the verifier**. The CLI is trusted through the hash of `packages/gh.toml` compiled into Marrow, which fixes its download URLs and per-target digests. Nothing about it is verified at run time beyond that digest, because a tool cannot vouch for itself. When updating the recipe, check each new archive with a GitHub CLI you already trust: `gh attestation verify <archive> --repo cli/cli --signer-workflow cli/cli/.github/workflows/deployment.yml --source-ref refs/heads/trunk --deny-self-hosted-runners`. The 2.108.0 archives for macOS and Linux passed it.
     - **What this does not cover**. Only workflow-signed SLSA v1 build provenance is verified. GitHub's release attestations, which say an asset belongs to a release and not how it was built, are not used. A recipe whose `attestation` says `github-provenance` without a `[provenance]` table is still unverified metadata. User profiles (`marrow profile sync`), machine manifests (`marrow machine sync`) and the private tool runtimes do not verify attestations.
   - **Provenance in CI**. The [Verify Rust releases workflow](../.github/workflows/verify-rust-releases.yml) runs manually and on pull requests changing either covered recipe, the package index, the verifier, or the verification workflow. Each archive must match its SHA-256 and a verified GitHub SLSA v1 subject with the same filename and digest. Missing attestations fail the check.
     - For [fd](../packages/fd.toml), CI checks all five archives against the recipe pins and requires `sharkdp/fd` (repository ID `90793418`), `CICD.yml`, and the recipe's release tag as the source ref.
     - For [cargo-run-bin](../packages/cargo-run-bin.toml) 1.7.5, Marrow distributes `cargo-bin` at the archive root on macOS and Linux for both Arm64 and x86-64. The [verifier](../scripts/verify-rust-releases.sh) independently pins the target filenames and digests, checks the index and recipe, and compares each `.sha256` sidecar with the expected digest and filename. The tag `cargo-run-bin-v1.7.5` locates the downloads. The [build workflow](../.github/workflows/prebuilt-cargo-run-bin.yml) signs before publication in `ifiokjr/marrow` (repository ID `1519113648`). CI requires GitHub-hosted runners and pins both signer and source to the same commit on `refs/heads/main` for each target.
       - `darwin-arm64` and `linux-x86_64` require `28cbed83d826ad9f85559253613e5d96304d9d25`.
       - `darwin-x86_64` and `linux-arm64` require `1a13e5c2c668876368e37ee96e25be6932ee5215`.
   - **Runtime boundary**. The CI checks cover the reviewed catalog releases only, and version overrides do not inherit their digest pins. A version override of a recipe with `[provenance]` is still verified at lock against the same signer and the ref derived for that version. `marrow pkg info fd` displays `attestation` as metadata. `sync` and activation do no attestation work: with a matching lock, `sync` uses the lock digest and trusts the recorded verification.
   - Run `./scripts/verify-rust-releases.sh` from the repository root with Bash, curl, cmp, sha256sum, timeout, yq v4, jq, and gh. It fetches public assets and bundles without credentials or executing the archives. To cover another tool, review its upstream identity and asset names, add a policy to the verifier, and include the recipe in the workflow paths.
   - **Rust toolchains** use [generated offline pins](../pkg/registry/rust_dist_pins.blood). Run `./scripts/verify-rust-dist.sh --check` with Bash, curl, GNU coreutils, GnuPG (gpg and gpgv), yq v4 and jq. It verifies the pinned release key, detached signatures and exact dated manifest digests before parsing. No component archives are downloaded. Use `--write` to regenerate, then review the diff. Independently review any key or manifest digest change in the [verifier](../scripts/verify-rust-dist.sh).
   - **Trusted inputs**: Review `marrow.toml`, package recipes (`packages/<name>.toml`), committed `marrow.lock`, and upstream HTTPS endpoints (especially when locking without an existing pin or falling back to download-and-hash).
2. **Mirrors**
   - Marrow tries recipe mirrors before the project’s `[registries].mirrors`. The `default` setting selects a local recipe directory.
   - During `sync`, mirrors must still match the SHA-256 digest in `marrow.lock` before extraction. During `lock`, mirrors are tried if upstream download fails during the download-and-hash fallback.
3. **Source builds**
   - Packages may declare a `[source_build]` recipe with a `kind` and a `cmd`. Commands without `{version}` or `{tag}` accept only the recipe version. For `cargo-run-bin`, the opt-in command is `cargo install --locked --version =1.7.5 cargo-run-bin`.
   - Source builds require `marrow sync --from-source` or per-package `from_source = true` in `marrow.toml`. `marrow sync --offline` rejects the flag. With per-package opt-in, it reuses a valid local installation or fails without building.
   - Source-build lock entries record a synthetic `sha256` and `attestation = "none"`. `sync` verifies the lock command still matches the recipe before running `sh -c <cmd>`, and outputs are not content-hashed afterward.

---

## 5. Cache & Store Layout

Run `marrow cache path` to print the cache root. Marrow uses the first available value from `$MARROW_HOME`, `$XDG_CACHE_HOME/marrow` and `$HOME/.cache/marrow`, falling back to `.marrow-cache`. A project with a package and a script has this layout under the default root.

```text
~/.cache/marrow/
├── blobs/sha256/<64-hex-sha256>
├── store/<pkg>-<ver>-<target>-<store-key>/
│   └── rg
└── envs/<env-key>/
    ├── bin/
    │   ├── rg           # Symlink to the installed binary
    │   └── lint:format  # Executable script wrapper
    ├── env.sh
    ├── env.zsh
    ├── env.bash
    ├── env.fish
    ├── env.nu
    ├── env.json
    └── ready            # Environment key and project root
```

### Key Properties of the Store

- **Reuse** — The blob path depends on the SHA-256 digest. The store key also includes the package name, version and target.
- **Publication** — Sync verifies downloaded blobs before publishing them. It stages extracted packages and environment files before moving them into place. A later sync can repair a damaged view.
- **Cleanup** — `marrow cache gc` removes temporary entries, abandoned Rust staging directories, environments missing `ready` and corrupt blobs. It keeps complete environments, installed packages and valid blobs even when no project references them.

---

## 6. Platform Roadmap

| Milestone | Targets | Scope |
| --- | --- | --- |
| **Milestone 1** | `linux-x86_64`, `linux-arm64`, `darwin-arm64`, `darwin-x86_64` | Project environments, Bash, Zsh, fish and Nushell hooks, SHA-256 checks, build provenance verified at lock for recipes that pin a signer, user profiles with dotfiles, and machine generations with systemd or launchd services. The [104-package catalog](../packages/index.toml) varies by target. |
| **Milestone 2 (planned)** | `windows-x86_64`, `windows-arm64` | PowerShell and Nushell activation on Windows, executable links and ZIP extraction on Windows. |

Some recipes already include `windows-x86_64` assets and the CLI recognizes that target for locking. Windows activation remains planned, as does provenance verification for user profiles, machine manifests and the private tool runtimes. Other planned work includes garbage collection based on live project, profile and machine references.
