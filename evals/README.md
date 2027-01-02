# Evals

These check whether an agent that has never seen Marrow can set it up. Each trial starts a fresh `claude` session in an empty directory with a built `marrow` on `PATH`, gives it a task, and reads the result with `marrow status --json`, the lock file and the tools themselves. No model grades anything: a few checks match words in the agent's last message, the rest run commands.

Every case runs without the skill and with [`skills/marrow`](../skills/marrow/SKILL.md), on two models.

## Run

You need Apple silicon macOS, [Bun](https://bun.sh), and `claude` with a login. From the repository root:

```sh
blood build marrow.main --release -o target/release/marrow && bun evals/run.ts
```

That is 60 trials. They take minutes, cost money or quota, and never run in CI: the runner stops when `CI` is set. `bun evals/run.ts --help` lists the options for running less, or for giving the agents another build with `--marrow`.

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

Trials live in `/Users/Shared/marrow-evals`, outside every home directory, and are deleted afterwards. The agent's shell has its own `HOME`, cannot read the real one and can write only to the trial and the system temporary directories, where an agent may leave a small file. The `claude` process itself keeps the real account because its login is in the Keychain. Personal instructions, skills and MCP servers are not loaded. The runner warns if the account name reaches a transcript.

The shell has open network access. Claude Code's own sandbox only offers a proxy, and `marrow lock` does not pass proxy settings to its Python resolver.

## Results

January 2027, Claude Haiku 5.5 and Claude Sonnet 5.6, 143 trials in all. "Main" is the CLI before it had `marrow help <command>` and named the next command in its errors.

| Round | CLI | Skill | Haiku 5.5 | Sonnet 5.6 | Mean turns, Haiku / Sonnet |
| --- | --- | --- | --- | --- | --- |
| Control | Main | no | 9/10 | 10/10 | 14.0 / 8.2 |
| 1 | New | no | 15/15 | 13/15 | 11.5 / 8.1 |
| 1 | New | first draft | 15/15 | 14/15 | 7.1 / 7.0 |
| 2 | New, revised | no | 15/15 | 15/15 | 9.6 / 6.6 |
| 2 | New, revised | revised | 15/15 | 15/15 | 7.5 / 6.9 |

Read these with care:

- The three failures in round 1 were faults in the checks. One pattern missed `"$MARROW" exec`. The other two belonged to a case that called a PostgreSQL service impossible: Sonnet wrote its own recipe and a `[processes]` entry and got a working database. Round 2 has `unsupported-request` in its place, so the rounds differ in one case.
- The control failure was real. The agent edited `marrow.toml`, the old `marrow run` did not mention the stale lock, and the project was left broken.
- The cases are now too easy to separate the two arms by pass rate. What the skill saves is turns, and only Haiku shows that in both rounds. With three trials per cell, small differences mean nothing.
- Installing Marrow on a machine is not covered: every trial starts with it installed.
