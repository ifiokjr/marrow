/** Runs the real `claude` CLI in a sandbox and reads its JSON stream. */

import { homedir } from "node:os";
import { join } from "node:path";
import { accountName, type Sandbox } from "./sandbox.ts";

const CLAUDE = Bun.which("claude");
const TIMEOUT_MS = 8 * 60_000;
const MAX_TURNS = 60;
type Json = Record<string, unknown>;
const record = (v: unknown): Json => (typeof v === "object" && v !== null && !Array.isArray(v) ? (v as Json) : {});
const list = (v: unknown): Json[] => (Array.isArray(v) ? v.map(record) : []);
const text = (v: unknown): string => (typeof v === "string" ? v : "");

export interface AgentRun {
	commands: string[];
	answer: string;
	turns: number;
	costUsd: number;
	/** Whether the Skill tool loaded the Marrow skill. */
	usedSkill: boolean;
	/** The transcript contains this machine's account name. */
	leaked: boolean;
	/** Set when the run says nothing about the agent: a usage limit, a crash, an API error. */
	infra?: { message: string; stop: boolean };
}

const running = new Set<number>();
export function killAll(): void {
	for (const pid of running) kill(pid);
}
function kill(pid: number): void {
	try {
		process.kill(-pid, "SIGKILL");
	} catch {
		// The group has already exited.
	}
}

export async function runAgent(sb: Sandbox, prompt: string, model: string, transcript: string): Promise<AgentRun> {
	if (CLAUDE === null) throw new Error("claude is not on PATH");
	// The profile around the shell does not cover the file tools, so keep those out of the real home too.
	const settings = { permissions: { deny: ["Read(~/**)", "Edit(~/**)"] }, sandbox: { enabled: false } };
	const proc = Bun.spawn(
		[
			CLAUDE, "-p", prompt,
			"--model", model,
			"--setting-sources", "project",
			"--strict-mcp-config",
			"--output-format", "stream-json", "--verbose",
			"--no-session-persistence",
			"--max-turns", String(MAX_TURNS),
			"--settings", JSON.stringify(settings),
			"--allowedTools", "Bash,Read,Edit,Write,Glob,Grep,Skill",
			"--disallowedTools", "WebSearch,WebFetch,Agent,Workflow,CronCreate,RemoteTrigger,SendMessage,AskUserQuestion",
		],
		{
			cwd: sb.project,
			// The login is in the Keychain, which needs the real account. Shells get `sb.env` through ZDOTDIR.
			env: { ...sb.env, HOME: homedir(), USER: accountName(), LOGNAME: accountName(), ZDOTDIR: sb.zdotdir, SHELL: sb.shell, CLAUDE_CODE_SHELL: sb.shell, CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1" },
			stdin: "ignore",
			stdout: Bun.file(transcript),
			stderr: Bun.file(`${transcript}.err`),
			detached: true,
		},
	);
	running.add(proc.pid);
	let timedOut = false;
	const timer = setTimeout(() => {
		timedOut = true;
		kill(proc.pid);
	}, TIMEOUT_MS);
	const code = await proc.exited;
	clearTimeout(timer);
	kill(proc.pid);
	running.delete(proc.pid);

	const raw = await Bun.file(transcript).text();
	const run = parse(raw);
	if (run.infra === undefined && !run.finished && !timedOut) {
		const stderr = await Bun.file(`${transcript}.err`).text();
		run.infra = { message: `claude exited ${code}: ${stderr.trim().slice(-300)}`, stop: false };
	}
	return run;
}

function parse(raw: string): AgentRun & { finished: boolean } {
	const run = { commands: [] as string[], answer: "", turns: 0, costUsd: 0, usedSkill: false, leaked: raw.includes(accountName()), finished: false, infra: undefined as AgentRun["infra"] };
	let limited = false;
	for (const line of raw.split("\n")) {
		if (line === "") continue;
		let event: Json;
		try {
			event = record(JSON.parse(line));
		} catch {
			continue; // A killed process leaves a partial last line.
		}
		if (event.type === "assistant") {
			for (const block of list(record(event.message).content)) {
				const input = record(block.input);
				if (block.type === "text") run.answer = text(block.text);
				if (block.name === "Bash") run.commands.push(text(input.command));
				if (block.name === "Skill") run.usedSkill ||= text(input.skill) === "marrow";
			}
		} else if (event.type === "rate_limit_event") {
			limited ||= record(event.rate_limit_info).status === "rejected";
		} else if (event.type === "result") {
			run.finished = true;
			run.turns = Number(event.num_turns ?? 0);
			run.costUsd = Number(event.total_cost_usd ?? 0);
			if (event.is_error === true && event.subtype !== "error_max_turns") {
				const message = text(event.result) || text(event.subtype);
				run.infra = { message, stop: limited || /\blimit\b/i.test(message) };
			}
		}
	}
	return run;
}
