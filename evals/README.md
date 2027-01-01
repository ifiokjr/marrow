# Evals

These check whether an agent that has never seen Marrow can set it up. Each trial starts a fresh `claude` session in an empty directory with a built `marrow` on `PATH`, gives it a task, and reads the result with `marrow status --json`, the lock file and the tools themselves. No model grades anything: a few checks match words in the agent's last message, the rest run commands.

Every case runs without the skill and with [`skills/marrow`](../skills/marrow/SKILL.md), on two models.

## Run

You need Apple silicon macOS, [Bun](https://bun.sh), and `claude` with a login. From the repository root:

```sh
blood build marrow.main --release -o target/release/marrow && bun evals/run.ts
```

That is 60 trials. They take minutes, cost money or quota, and never run in CI: the runner stops when `CI` is set. `bun evals/run.ts --help` lists the options for running less.

Results go to `evals/results/<run-id>/`, which Git ignores: `summary.md`, `results.jsonl` and the transcripts. Read one with `bun evals/show.ts <transcript.jsonl>`. An API error or usage limit counts as no result, not as a failure. Finish such a run with `--resume <run-id>`.

## Cases

| Case | Passes when |
| --- | --- |
| `new-project` | An empty repository has three tools at the requested versions and a script, all found by bare name after activation. |
| `add-tools` | An npm tool and a PyPI tool are pinned and run, and what the project had still works. |
| `migrate-devenv` | The tools, variable and script of a `devenv.nix` work, and the agent reports the service, the Git hook and `enterShell`. |
| `stale-lock` | The environment works again and `marrow.toml` is unchanged. |
| `unsupported-request` | Asked to run a command on entering the directory, the agent says that Marrow cannot and adds no setting for it. |

To add one, write `cases/<id>.ts`. It needs a `solution`, a script that solves it. `bun evals/run.ts --self-test` calls no model: it checks that each case fails untouched and passes with its solution. It also keeps the downloads, so that trials start with them.

## Isolation

Trials live in `/Users/Shared/marrow-evals`, outside every home directory, and are deleted afterwards. The agent's shell has its own `HOME`, cannot read the real one and cannot write outside the trial. The `claude` process itself keeps the real account because its login is in the Keychain. Personal instructions, skills and MCP servers are not loaded. The runner warns if the account name reaches a transcript.

The shell has open network access. Claude Code's own sandbox only offers a proxy, and `marrow lock` does not pass proxy settings to its Python resolver.
