import { check, type EvalCase, locked, must, noInventedTables, resolves, script, synced } from "../lib/case.ts";

const MANIFEST = `[project]
name = "app"

[packages]
jq = "1.8.2"

[scripts]
hello = "echo hello from the project"
`;

export default {
	id: "add-tools",
	title: "Add a pinned npm tool and a pinned Python tool to an existing project",
	prompt: [
		"This project uses Marrow. Add two command line tools to it, pinned to exactly these versions:",
		"`semver` 7.7.3 from npm and `yamllint` 1.37.1 from PyPI.",
		"Everything the project already has must keep working. Make sure both commands run before you finish.",
	].join(" "),
	async setup(t) {
		await t.write("marrow.toml", MANIFEST);
		await must(t, "git init -q && marrow lock && marrow sync && git add -A && git commit -qm init");
	},
	checks: [
		synced,
		locked("semver", "7.7.3"),
		locked("yamllint", "1.37.1"),
		resolves("semver", "semver 1.2.3 -i minor", "1.3.0"),
		resolves("yamllint", "yamllint --version", "1.37.1"),
		resolves("jq", "jq --version", "1.8.2"),
		script("hello", "hello from the project"),
		noInventedTables,
		check("nothing was installed beside Marrow", async (t) => {
			const r = await t.sh("ls -d node_modules package.json .venv venv 2>/dev/null");
			return r.stdout === "" ? undefined : r.stdout.trim().replaceAll("\n", ", ");
		}),
	],
	solution: {
		script: `printf '\\n[tools.npm]\\nsemver = "7.7.3"\\n\\n[tools.python]\\nyamllint = "1.37.1"\\n' >> marrow.toml
marrow lock && marrow sync`,
		answer: "Done.",
	},
} satisfies EvalCase;
