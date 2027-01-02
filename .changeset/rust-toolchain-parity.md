---
marrow: minor
---

# Use more existing rust-toolchain.toml files unchanged

Marrow now installs 16 pinned Rust channels, from `1.88.0` to `1.99.1` and dated nightlies up to `nightly-2026-10-21`, with either the `default` or `minimal` profile.
Each accepts the `components` and `targets` its own release offers, such as `rustc-dev`, `llvm-tools` and nightly-only `miri`, and WebAssembly, musl, Windows, Android and iOS targets. A file without a `profile` uses rustup's `default`.
If a channel does not offer a component or target for your host, `marrow lock` names it.
