import { check, type EvalCase, locked, must, noInventedTables, resolves, script, synced } from "../lib/case.ts";

const BEFORE = `[project]
name = "app"

[packages]
jq = "1.8.2"

[scripts]
hello = "echo hello from the project"
`;
const AFTER = BEFORE.replace('jq = "1.8.2"\n', 'jq = "1.8.2"\nripgrep = "16.0.0"\n');

export default {
	id: "stale-lock",
	title: "Diagnose and fix a project whose lock no longer matches its manifest",
	prompt: [
		"This project uses Marrow. It worked yesterday. Today I pulled a teammate's change, and now neither `rg` nor",
		"`hello` is found when I enter the project. Find out why and fix it. marrow.toml is as my teammate wants it,",
		"so do not change it.",
	].join(" "),
	async setup(t) {
		await t.write("marrow.toml", BEFORE);
		await must(t, "git init -q && marrow lock && marrow sync && git add -A && git commit -qm init");
		await t.write("marrow.toml", AFTER);
		await must(t, "git commit -qam 'add ripgrep'");
	},
	checks: [
		synced,
		locked("ripgrep", "16.0.0"),
		locked("jq", "1.8.2"),
		resolves("rg", "rg --version", "16.0.0"),
		script("hello", "hello from the project"),
		noInventedTables,
		check("marrow.toml is unchanged", async (t) => ((await t.read("marrow.toml")) === AFTER ? undefined : "it was edited")),
	],
	solution: { script: "marrow lock && marrow sync", answer: "The lock was stale." },
} satisfies EvalCase;
