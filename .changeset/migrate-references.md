---
marrow: minor
---

# Migrate DevEnv paths to Marrow references

`marrow migrate devenv` now writes `${config.env.DEVENV_ROOT}` in an `env` value as `{root}`, and `${pkgs.protobuf}` as `{package:protobuf}` when the package is in `[packages]`.
In copied scripts and processes, `$DEVENV_PROFILE/bin` becomes `$MARROW_ENV_DIR/bin`, and a tool called as `.devenv/profile/bin/<tool>` is called by its name.
Anything without an exact Marrow equivalent, such as `$DEVENV_PROFILE/lib`, is still copied unchanged and listed in the migration report.
