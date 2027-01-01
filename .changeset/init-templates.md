---
marrow:
  bump: patch
---

# Align init templates with bundled recipes

The `minimal`, `rust`, `deno`, and `pnpm` templates created by `marrow init` now pin the same package versions as the bundled recipes, drop the unavailable `just` package from `rust`, and declare `pnpm` in `pnpm`.
Each template also includes a `check` script that runs right after `marrow sync` in an empty project.
