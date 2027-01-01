# Releasing

Describe each user-facing change with `mc create --package marrow --bump patch --reason "…"` and commit the resulting file in `.changeset/`. Review the plan with `mc run release-pr --dry-run --diff`.

On pushes to `main`, monochange opens or refreshes the `chore/release-pr` pull request. Under **Settings → Actions → General → Workflow permissions**, **Allow GitHub Actions to create and approve pull requests** lets the workflow open the PR with `GITHUB_TOKEN`. The release tag supplies the version baseline. Monochange stamps the CLI constant and app manifest together, updates `CHANGELOG.md`, consumes the changesets and records the release under `.monochange/releases/`.

Both a squash merge and a merge commit work because `monochange step release-record --from HEAD --sha` identifies the commit that introduced the record on `main`, regardless of its message.

Merge that pull request to build all three native archives. After they pass verification, the workflow attests them, creates the `vX.Y.Z` tag, moves `marrow-latest` and publishes the archives and SHA-256 files together from a draft. The separate `cargo-run-bin-v*` releases keep their own workflow.

`scripts/install.sh` finds the latest version in `pkg/core/lib.blood` at the `marrow-latest` tag, without the rate-limited GitHub API. Only this workflow moves that tag, so a `cargo-run-bin-v*` release cannot change what the installer picks, whichever release GitHub marks as latest. Run `sh scripts/test-install.sh` to exercise the installer offline against a fake release, `curl` and `gh`.

For a local Linux x86_64 check, run `scripts/package-release.sh v0.1.0 linux-x86_64` with the pinned Blood compiler on `PATH`. Use the version in the checkout, then run the following from the repository root. Unpublished archives have no GitHub attestation, so use an environment where `gh` is missing or logged out. A logged-in `gh` stops the install.

```sh
HOME="$(mktemp -d)" MARROW_ARCHIVE="$PWD/target/release/marrow-v0.1.0-linux-x86_64.tar.gz" \
  dash scripts/install.sh 0.1.0
```
