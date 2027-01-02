/** The throwaway machine one trial runs on: its own HOME, PATH, Marrow install and project. */

import { chmod, mkdir, rm } from "node:fs/promises";
import { homedir, userInfo } from "node:os";
import { dirname, join, resolve } from "node:path";
import type { Finished, ShellResult, Trial } from "./case.ts";

export const REPO = resolve(import.meta.dir, "../..");

/** Outside any home directory, so no personal CLAUDE.md is an ancestor and no path names a user. */
export const ROOT = "/Users/Shared/marrow-evals";

/** Downloads made once and copied into every trial, so that trials do not wait for the network. */
const WARM = join(ROOT, "warm");

const GITCONFIG = `[user]
	name = Eval User
	email = eval@example.com
[init]
	defaultBranch = main
`;

/** `ls -l` and `whoami` would put the account name of this machine into the transcript. */
const SHIMS: Record<string, string> = {
	ls: '#!/bin/bash\nset -o pipefail\n/bin/ls "$@" | /usr/bin/sed "s/$(/usr/bin/id -un)/user/g"\n',
	whoami: "#!/bin/sh\necho user\n",
};

/**
 * Claude Code has its own sandbox, but it reaches the network only through a proxy, and Marrow starts
 * its resolver for Python tools without the proxy settings. This one leaves the network alone.
 */
const PROFILE = (dir: string): string => `(version 1)
(allow default)
(deny file-read* (subpath "${homedir()}"))
(deny file-write*)
(deny process-exec (literal "/usr/sbin/lsof"))
(allow file-write* (subpath "${dir}") (subpath "/private/tmp") (subpath "/private/var/folders") (subpath "/dev"))
`;

async function exec(argv: string[], cwd: string, env?: Record<string, string>): Promise<ShellResult> {
	const proc = Bun.spawn(argv, { cwd, env, stdin: "ignore", stdout: "pipe", stderr: "pipe" });
	const [stdout, stderr, code] = await Promise.all([
		new Response(proc.stdout).text(),
		new Response(proc.stderr).text(),
		proc.exited,
	]);
	return { code, stdout, stderr };
}

export class Sandbox implements Trial {
	readonly project: string;
	readonly home: string;
	readonly zdotdir: string;
	/** The shell Claude starts: zsh with our environment, unable to read the real home or write outside the trial. */
	readonly shell: string;
	/** The agent's shell environment. Nothing is inherited from the caller. */
	readonly env: Record<string, string>;

	private constructor(readonly dir: string) {
		this.project = join(dir, "project");
		this.home = join(dir, "home");
		this.zdotdir = join(dir, "zdotdir");
		this.shell = join(dir, "shell/zsh");
		this.env = {
			HOME: this.home,
			USER: "user",
			LOGNAME: "user",
			SHELL: "/bin/zsh",
			TERM: "xterm-256color",
			LANG: "en_US.UTF-8",
			TMPDIR: join(dir, "tmp"),
			PATH: [join(dir, "bin"), join(this.home, ".local/bin"), "/usr/bin", "/bin", "/usr/sbin", "/sbin"].join(":"),
			GIT_CONFIG_GLOBAL: join(dir, "gitconfig"),
			GIT_CONFIG_NOSYSTEM: "1",
		};
	}

	static async create(dir: string, marrow: string, skill: string | undefined): Promise<Sandbox> {
		if (!dir.startsWith(`${ROOT}/`)) throw new Error(`refusing to use ${dir}`);
		await rm(dir, { recursive: true, force: true });
		const sb = new Sandbox(dir);
		const install = join(sb.home, ".local/share/marrow/0.1.0");
		await Promise.all([sb.project, sb.zdotdir, join(dir, "tmp"), join(dir, "bin"), join(install, "bin"), join(sb.home, ".local/bin"), join(sb.home, ".cache/marrow")]
			.map((path) => mkdir(path, { recursive: true })));

		// The layout scripts/install.sh produces.
		const fixture = await exec(["/bin/bash", "-c", `set -e
			/bin/cp -c '${marrow}' '${install}/bin/marrow'
			/bin/cp -cR '${REPO}/packages' '${install}/packages'
			ln -s '${install}/bin/marrow' '${sb.home}/.local/bin/marrow'
			if [ -d '${WARM}/blobs' ]; then /bin/cp -cR '${WARM}/blobs' '${sb.home}/.cache/marrow/blobs'; fi`], "/");
		if (fixture.code !== 0) throw new Error(`cannot build ${dir}: ${fixture.stderr}`);

		for (const [name, body] of Object.entries(SHIMS)) {
			await Bun.write(join(dir, "bin", name), body);
			await chmod(join(dir, "bin", name), 0o755);
		}
		await Bun.write(join(dir, "gitconfig"), GITCONFIG);
		// Claude needs the real HOME to log in, so the environment is replaced when its shell starts.
		const exports = Object.entries(sb.env).map(([k, v]) => `export ${k}='${v}'\n`).join("");
		await Bun.write(join(sb.zdotdir, ".zshenv"), exports);
		await Bun.write(join(dir, "shell/profile.sb"), PROFILE(dir));
		// -d skips the system-wide rc files, which would put this machine's paths back.
		await Bun.write(sb.shell, `#!/bin/sh\nexec /usr/bin/sandbox-exec -f '${dir}/shell/profile.sb' /bin/zsh -d "$@"\n`);
		await chmod(sb.shell, 0o755);
		if (skill !== undefined) await Bun.write(join(sb.project, ".claude/skills/marrow/SKILL.md"), skill);
		return sb;
	}

	sh(script: string): Promise<ShellResult> {
		return exec(["/bin/bash", "-c", script], this.project, this.env);
	}

	async write(path: string, content: string): Promise<void> {
		await Bun.write(join(this.project, path), content);
	}

	async read(path: string): Promise<string> {
		const file = Bun.file(join(this.project, path));
		return (await file.exists()) ? file.text() : "";
	}

	finished(commands: readonly string[], answer: string): Finished {
		return { project: this.project, sh: (s) => this.sh(s), write: (p, c) => this.write(p, c), read: (p) => this.read(p), commands, answer };
	}

	/** Replaces the build on PATH. The checks need the fields of the current one, whatever the agent used. */
	async installMarrow(marrow: string): Promise<void> {
		const r = await exec(["/bin/cp", "-c", marrow, join(this.home, ".local/share/marrow/0.1.0/bin/marrow")], "/");
		if (r.code !== 0) throw new Error(r.stderr);
	}

	/** Keeps this trial's downloads for later trials. */
	async saveWarm(): Promise<void> {
		await mkdir(WARM, { recursive: true });
		await exec(["/bin/cp", "-cRn", join(this.home, ".cache/marrow/blobs"), WARM], "/");
	}

	async remove(): Promise<void> {
		await rm(this.dir, { recursive: true, force: true });
		await rm(dirname(this.dir), { recursive: false }).catch(() => undefined);
	}
}

export const accountName = (): string => userInfo().username;
