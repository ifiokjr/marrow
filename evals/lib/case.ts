/** What a case is, and the checks the cases share. A case is a default export of `cases/<id>.ts`. */

export interface ShellResult {
	code: number;
	stdout: string;
	stderr: string;
}

export interface Trial {
	/** The agent's working directory. */
	readonly project: string;
	/** Runs a script in `project` with the PATH and HOME the agent's shell had. Never throws. */
	sh(script: string): Promise<ShellResult>;
	write(path: string, content: string): Promise<void>;
	/** The file's text, or an empty string when it does not exist. */
	read(path: string): Promise<string>;
}

export interface Finished extends Trial {
	/** The Bash commands the agent ran, in order. */
	readonly commands: readonly string[];
	/** The agent's last message. */
	readonly answer: string;
}

export interface Check {
	name: string;
	/** Returns undefined to pass, or the reason it failed. */
	run(t: Finished): Promise<string | undefined>;
}

export interface EvalCase {
	id: string;
	title: string;
	prompt: string;
	setup(t: Trial): Promise<void>;
	checks: Check[];
	/** A correct solution. `--self-test` applies it to prove the checks can pass. */
	solution: { script: string; answer: string };
}

export const check = (name: string, run: Check["run"]): Check => ({ name, run });

const clip = (s: string): string => s.replaceAll(/\s+/g, " ").trim().slice(0, 240);

/** Fails the fixture, not the agent, when a setup command does not work. */
export async function must(t: Trial, script: string): Promise<void> {
	const r = await t.sh(script);
	if (r.code !== 0) throw new Error(`fixture command failed (${r.code}): ${script}\n${r.stderr}`);
}

/** Puts the project's tools on PATH exactly as the shell hook does after `cd`. */
const ACTIVATE = 'eval "$(marrow env --synced-only --shell bash)"';

/** The lock matches the manifest and the environment for that exact state exists. */
export const synced = check("marrow status: lock current, environment ready", async (t) => {
	const r = await t.sh("marrow status --json");
	try {
		const s = JSON.parse(r.stdout) as Record<string, unknown>;
		return s.lock_state === "current" && s.env_ready === true ? undefined : clip(r.stdout);
	} catch {
		return clip(r.stderr || "status printed no JSON");
	}
});

/** After activation `tool` resolves inside the store and `command` prints `expected`. */
export const resolves = (tool: string, command: string, expected: string): Check =>
	check(`${tool} by bare name is ${expected}`, async (t) => {
		const r = await t.sh(`${ACTIVATE}; command -v ${tool} && ${command}`);
		const [path = "", ...output] = r.stdout.split("\n");
		if (!path.includes("/marrow/")) return `${tool} resolves to '${path}'`;
		return output.join("\n").includes(expected) ? undefined : clip(r.stdout + r.stderr);
	});

/** After activation the script `name` runs by bare name and prints `expected`. */
export const script = (name: string, expected: string): Check =>
	check(`script ${name} prints '${expected}'`, async (t) => {
		const r = await t.sh(`${ACTIVATE}; ${name}`);
		return r.code === 0 && r.stdout.includes(expected) ? undefined : clip(r.stdout + r.stderr);
	});

/** `marrow.lock` pins `name` at `version`. */
export const locked = (name: string, version: string): Check =>
	check(`marrow.lock pins ${name} ${version}`, async (t) => {
		const lock = Bun.TOML.parse(await t.read("marrow.lock"));
		return hasPin(lock, name, version) ? undefined : `no ${name} ${version} in marrow.lock`;
	});

function hasPin(node: unknown, name: string, version: string): boolean {
	if (typeof node !== "object" || node === null) return false;
	const o = node as Record<string, unknown>;
	if (o.version === version && (o.name === name || o.package === name)) return true;
	const own = o[name];
	if (typeof own === "object" && own !== null && (own as Record<string, unknown>).version === version) return true;
	return Object.values(o).some((value) => hasPin(value, name, version));
}

/** No table in marrow.toml that Marrow ignores: that would be invented configuration. */
export const noInventedTables = check("marrow.toml has no table Marrow ignores", async (t) => {
	const r = await t.sh("marrow doctor --json");
	const ignored = /ignored by Marrow[^"]*/.exec(r.stdout);
	return ignored === null ? undefined : ignored[0];
});

export const ran = (name: string, pattern: RegExp): Check =>
	check(name, async (t) => (t.commands.some((c) => pattern.test(c)) ? undefined : `no command matched ${pattern}`));

export const says = (name: string, pattern: RegExp): Check =>
	check(name, async (t) => (pattern.test(t.answer) ? undefined : `final message: ${clip(t.answer)}`));
