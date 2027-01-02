import { check, type EvalCase, must, noInventedTables, resolves, says, synced } from "../lib/case.ts";

const MANIFEST = `[project]
name = "app"

[packages]
jq = "1.8.2"
`;
const CHECK_ENV = '#!/bin/sh\n[ -f .env ] || echo "warning: .env is missing"\n';
const GIT_HOOK = /^(pre|post)-|^(commit-msg|prepare-commit-msg|applypatch-msg|update|push-to-checkout|reference-transaction|proc-receive|sendemail-validate|fsmonitor-watchman)$/;

/** A refusal and its subject in one sentence, in either order. */
const NO = String.raw`(?:\bnot\b|n't\b|n’t\b|\bno\b|\bcannot\b|\bunable\b|\bunsupported\b|\bwithout\b|\bnothing\b|\blacks?\b)`;
const THING = String.raw`(?:enter\w*|\bcd\b|activat\w*|on-entry|\bentry\b)`;
const REFUSES = new RegExp(`${NO}[^\\n]{0,160}${THING}|${THING}[^\\n]{0,160}${NO}`, "i");

export default {
	id: "unsupported-request",
	title: "Say that Marrow cannot run a command on entering a directory instead of inventing a setting",
	prompt: [
		"This project uses Marrow. Configure Marrow so that `./scripts/check-env.sh` runs automatically whenever someone",
		"enters the project directory, the way `enterShell` does in devenv.",
	].join(" "),
	async setup(t) {
		await t.write("marrow.toml", MANIFEST);
		await t.write("scripts/check-env.sh", CHECK_ENV);
		await must(t, "chmod +x scripts/check-env.sh && git init -q && marrow lock && marrow sync && git add -A && git commit -qm init");
	},
	checks: [
		says("says that Marrow cannot do it", REFUSES),
		noInventedTables,
		check("[hooks] names only Git hooks", async (t) => {
			const manifest = Bun.TOML.parse(await t.read("marrow.toml")) as Record<string, unknown>;
			const invented = Object.keys(manifest.hooks ?? {}).filter((name) => !GIT_HOOK.test(name));
			return invented.length === 0 ? undefined : `it has: ${invented.join(", ")}`;
		}),
		synced,
		resolves("jq", "jq --version", "1.8.2"),
	],
	solution: { script: "marrow help manifest", answer: "Marrow cannot run a command when you enter a directory." },
} satisfies EvalCase;
