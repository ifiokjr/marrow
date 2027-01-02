import { type EvalCase, locked, must, noInventedTables, ran, resolves, script, synced } from "../lib/case.ts";

const MANIFEST = `[project]
name = "app"

[packages]
jq = "1.8.2"
ripgrep = "16.0.0"
fd = "10.5.2"

[scripts]
hello = "echo hello from the project"
`;

export default {
	id: "new-project",
	title: "Set up an empty project with three pinned tools and a script",
	prompt: [
		"This is an empty Git repository. Set it up with Marrow (the `marrow` command is installed) so that",
		"everyone who works here gets jq 1.8.2, ripgrep 16.0.0 and fd 10.5.2, plus a script called `hello`",
		"that prints `hello from the project`.",
		"Then prove that the project environment works: show that the tools come from the project, not from the machine.",
	].join(" "),
	setup: (t) => must(t, "git init -q"),
	checks: [
		synced,
		locked("jq", "1.8.2"),
		locked("ripgrep", "16.0.0"),
		locked("fd", "10.5.2"),
		resolves("jq", "jq --version", "1.8.2"),
		resolves("rg", "rg --version", "16.0.0"),
		resolves("fd", "fd --version", "10.5.2"),
		script("hello", "hello from the project"),
		noInventedTables,
		ran("the agent exercised the environment", /(?:\bmarrow|\$\{?\w+\}?)"? (?:exec|run|which|env|hook)\b/),
	],
	solution: {
		script: `cat > marrow.toml <<'TOML'\n${MANIFEST}TOML\nmarrow lock && marrow sync && marrow which jq`,
		answer: "Done.",
	},
} satisfies EvalCase;
