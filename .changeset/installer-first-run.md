---
marrow: patch
---

# Make the installer work on a first run

`curl -fsSL https://raw.githubusercontent.com/ifiokjr/marrow/main/scripts/install.sh | sh` now installs the latest release without calling the rate-limited GitHub API.
When GitHub CLI is missing or logged out, the installer continues after the SHA-256 check and says that build provenance was not checked. A failed provenance check still stops the install.
Each failed download names the file and URL.
