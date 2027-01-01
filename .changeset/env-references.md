---
marrow:
  bump: minor
  version: "0.1.0"
---

# Point environment variables at the project and its packages

Write `{root}` or `{package:<name>}` in an `[env]` value to export the project root or a declared package's install directory, and list project directories in `PATH = ["{root}/.bin"]` to add them to the search path.
`marrow sync` resolves the references on each machine, so entering the directory stays as fast as before. Write `{{` and `}}` for literal braces.
Activation also exports `MARROW_ENV_DIR` next to `MARROW_PROJECT_ROOT`. Run `marrow sync` once in each project after upgrading.
