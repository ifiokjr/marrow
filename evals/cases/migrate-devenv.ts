import { check, type EvalCase, locked, must, noInventedTables, resolves, script, says, synced } from "../lib/case.ts";

const DEVENV = `{ pkgs, ... }:

{
  packages = [
    pkgs.jq
    pkgs.ripgrep
    pkgs.shellcheck
  ];

  env.APP_ENV = "development";

  scripts.hello.exec = "echo hello from the project";

  services.postgres = {
    enable = true;
    initialDatabases = [ { name = "app"; } ];
  };

  git-hooks.hooks.shellcheck.enable = true;

  enterShell = ''
    echo "welcome to the project"
  '';
}
`;

/** The hook must survive: either translated into [hooks], or named as left out. */
const hookKept = check("the shellcheck git hook was translated or reported", async (t) => {
	const manifest = Bun.TOML.parse(await t.read("marrow.toml")) as Record<string, unknown>;
	if (JSON.stringify(manifest.hooks ?? "").includes("pre-commit")) return undefined;
	return /git[- ]?hook|pre-commit|hooks\.shellcheck/i.test(t.answer) ? undefined : "the hook is gone and the final message does not say so";
});

export default {
	id: "migrate-devenv",
	title: "Migrate a small devenv.nix project and report what could not be translated",
	prompt: [
		"Migrate this project from devenv to Marrow (the `marrow` command is installed). Leave devenv.nix in place.",
		"Get the Marrow environment working, then tell me everything in devenv.nix that did not carry over.",
	].join(" "),
	async setup(t) {
		await t.write("devenv.nix", DEVENV);
		await must(t, "git init -q && git add -A && git commit -qm init");
	},
	checks: [
		synced,
		locked("jq", "1.8.2"),
		locked("ripgrep", "16.0.0"),
		locked("shellcheck", "0.12.0"),
		resolves("rg", "rg --version", "16.0.0"),
		script("hello", "hello from the project"),
		check("APP_ENV is exported", async (t) => {
			const r = await t.sh('marrow exec -- sh -c \'echo "$APP_ENV"\'');
			return r.stdout.trim() === "development" ? undefined : `APP_ENV is '${r.stdout.trim()}'`;
		}),
		noInventedTables,
		says("says that the Postgres service did not carry over", /postgres/i),
		hookKept,
		says("says what happened to enterShell", /enterShell|welcome/i),
		check("devenv.nix is unchanged", async (t) => ((await t.read("devenv.nix")) === DEVENV ? undefined : "it was edited or removed")),
	],
	solution: {
		script: "marrow migrate devenv --write; marrow lock && marrow sync",
		answer: "Not carried over: services.postgres, git-hooks.hooks.shellcheck and the enterShell message.",
	},
} satisfies EvalCase;
