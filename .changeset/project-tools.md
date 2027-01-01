---
marrow: minor
---

# Add 27 project tools to the catalog

Pin Rust, Solana, Swift, build, security and infrastructure tools in `[packages]`, including `cargo-audit`, `pina`, `surfpool`, `swiftlint`, `ninja`, `protobuf` and `sops`.
Every recipe pins a SHA-256 for each platform it covers. Most support Apple silicon and both Linux architectures, while `cmake` and `swiftformat` are macOS only for now.
