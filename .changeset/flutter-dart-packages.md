---
marrow:
  bump: minor
---

# Pin Flutter and Dart SDKs in marrow.toml

Declare `flutter` or `dart` under `[packages]` in `marrow.toml` to pin and sync verified Flutter and standalone Dart SDK versions on macOS (Apple silicon) and Linux.
`marrow lock` resolves published Flutter and Dart versions from Google's release checksums without downloading the full SDK archives, and `marrow sync` verifies the archive before exposing `flutter` and `dart` on `PATH`.
