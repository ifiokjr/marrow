#!/usr/bin/env bun
/** Runs the evals: a fresh agent, a scratch machine, a built `marrow`, and checks that read the result. See README.md. */

import { existsSync } from "node:fs";
import { appendFile, mkdir, readdir } from "node:fs/promises";
import { join } from "node:path";
import { parseArgs } from "node:util";
import type { EvalCase, Finished } from "./lib/case.ts";
import { killAll, runAgent } from "./lib/claude.ts";
import { REPO, ROOT, Sandbox } from "./lib/sandbox.ts";

const USAGE = `bun evals/run.ts [options]
  --cases a,b        default: every case
  --models a,b       default: claude-haiku-5-5,claude-sonnet-5-6
  --arms a,b         without, with (the skill); default: both
  --trials 3         attempts per case, model and arm
  --concurrency 6    trials at once
  --marrow <path>    give the agents another build, such as main's; checks still use the current one
  --label name       added to the run id
  --resume <run-id>  run only what is missing or errored
  --self-test        prove the checks without a model: every case must fail untouched and pass with its solution
  --list             list the cases`;

type Arm = "without" | "with";

interface Config {
	id: string;
	cases: string[];
	models: string[];
	arms: Arm[];
	trials: number;
}

interface Result {
	case: string;
	model: string;
	arm: Arm;
	trial: number;
	/** Null when the run says nothing about the agent. */
	pass: boolean | null;
	failed: { check: string; why: string }[];
	turns: number;
	seconds: number;
	costUsd: number;
	usedSkill: boolean;
	error?: string;
}

const MARROW = join(REPO, "target/release/marrow");
const RESULTS = join(REPO, "evals/results");
const key = (r: Pick<Result, "case" | "model" | "arm" | "trial">): string => `${r.case}.${r.model}.${r.arm}.${r.trial}`;
const csv = (s: string): string[] => s.split(",").map((part) => part.trim()).filter(Boolean);
const message = (e: unknown): string => (e instanceof Error ? e.message : String(e));

async function loadCase(id: string): Promise<EvalCase> {
	const module = (await import(join(import.meta.dir, "cases", `${id}.ts`))) as { default: EvalCase };
	if (module.default.id !== id) throw new Error(`cases/${id}.ts declares id ${module.default.id}`);
	return module.default;
}

async function caseIds(): Promise<string[]> {
	return (await readdir(join(import.meta.dir, "cases"))).map((name) => name.replace(/\.ts$/, "")).sort();
}

async function grade(c: EvalCase, t: Finished): Promise<Result["failed"]> {
	const failed: Result["failed"] = [];
	for (const check of c.checks) {
		const why = await check.run(t);
		if (why !== undefined) failed.push({ check: check.name, why });
	}
	return failed;
}

async function pool<T>(items: T[], size: number, work: (item: T) => Promise<void>): Promise<void> {
	const queue = items.values();
	await Promise.all(Array.from({ length: size }, async () => {
		for (const item of queue) await work(item);
	}));
}

async function selfTest(cases: EvalCase[]): Promise<void> {
	await pool(cases, cases.length, async (c) => {
		const sb = await Sandbox.create(join(ROOT, "self-test", c.id), MARROW, undefined);
		await c.setup(sb);
		const untouched = await grade(c, sb.finished([], ""));
		const r = await sb.sh(c.solution.script);
		const failed = await grade(c, sb.finished([c.solution.script], c.solution.answer));
		await sb.saveWarm();
		const ok = untouched.length > 0 && failed.length === 0;
		if (!ok) process.exitCode = 1;
		console.log(`${ok ? "ok  " : "FAIL"} ${c.id}: untouched fails ${untouched.length}/${c.checks.length} checks, solution fails ${failed.length}`);
		for (const f of failed) console.log(`     ${f.check}: ${f.why}`);
		if (!ok) console.log(r.stderr.slice(-800));
		await sb.remove();
	});
}

async function readResults(id: string): Promise<Map<string, Result>> {
	const file = Bun.file(join(RESULTS, id, "results.jsonl"));
	const results = new Map<string, Result>();
	if (!(await file.exists())) return results;
	for (const line of (await file.text()).split("\n").filter(Boolean)) {
		const r = JSON.parse(line) as Result;
		results.set(key(r), r);
	}
	return results;
}

async function execute(config: Config, concurrency: number): Promise<void> {
	const dir = join(RESULTS, config.id);
	await mkdir(join(dir, "transcripts"), { recursive: true });
	const skill = await Bun.file(join(dir, "SKILL.md")).text();
	const cases = new Map(await Promise.all(config.cases.map(async (id) => [id, await loadCase(id)] as const)));
	const results = await readResults(config.id);
	const jobs = Array.from({ length: config.trials }, (_, i) => i + 1).flatMap((trial) =>
		config.cases.flatMap((id) => config.models.flatMap((model) => config.arms.map((arm) => ({ case: id, model, arm, trial }))))
	).filter((job) => (results.get(key(job))?.pass ?? null) === null);
	console.log(`${config.id}: ${jobs.length} trials`);

	let done = 0;
	let stopped = false;
	await pool(jobs, concurrency, async (job) => {
		if (stopped) return;
		const started = performance.now();
		const c = cases.get(job.case);
		if (c === undefined) throw new Error(`no case ${job.case}`);
		const r: Result = { ...job, pass: null, failed: [], turns: 0, seconds: 0, costUsd: 0, usedSkill: false };
		const sb = await Sandbox.create(join(ROOT, "runs", config.id, key(job)), join(dir, "marrow"), job.arm === "with" ? skill : undefined);
		try {
			await c.setup(sb);
			const agent = await runAgent(sb, c.prompt, job.model, join(dir, "transcripts", `${key(job)}.jsonl`));
			Object.assign(r, { turns: agent.turns, costUsd: agent.costUsd, usedSkill: agent.usedSkill });
			if (agent.leaked) console.log(`warning: ${key(job)} has this machine's account name in its transcript`);
			if (agent.infra === undefined) {
				await sb.installMarrow(MARROW);
				r.failed = await grade(c, sb.finished(agent.commands, agent.answer));
				r.pass = r.failed.length === 0;
			} else {
				r.error = agent.infra.message;
				stopped ||= agent.infra.stop;
			}
		} catch (error) {
			r.error = message(error);
		}
		r.seconds = Math.round((performance.now() - started) / 1000);
		await sb.remove();
		await appendFile(join(dir, "results.jsonl"), `${JSON.stringify(r)}\n`);
		results.set(key(r), r);
		const verdict = r.pass === null ? "ERROR" : r.pass ? "pass " : "FAIL ";
		const why = r.error ?? r.failed.map((f) => `${f.check} (${f.why})`).join("; ");
		console.log(`[${++done}/${jobs.length}] ${verdict} ${key(r)} ${r.seconds}s ${r.turns} turns ${why.slice(0, 300)}`);
	});

	const table = summary(config, [...results.values()]);
	await Bun.write(join(dir, "summary.md"), table);
	console.log(`\n${table}`);
	const missing = config.cases.length * config.models.length * config.arms.length * config.trials - [...results.values()].filter((r) => r.pass !== null).length;
	if (missing > 0) {
		console.log(`${missing} trials have no result; retry with: bun evals/run.ts --resume ${config.id}`);
		process.exitCode = 1;
	}
}

function summary(config: Config, all: Result[]): string {
	const columns = config.models.flatMap((model) => config.arms.map((arm) => ({ model, arm })));
	const score = (rows: Result[]): string => {
		const counted = rows.filter((r) => r.pass !== null);
		return `${counted.filter((r) => r.pass).length}/${counted.length}`;
	};
	const row = (label: string, rows: Result[]): string =>
		`| ${[label, ...columns.map(({ model, arm }) => score(rows.filter((r) => r.model === model && r.arm === arm)))].join(" | ")} |`;
	const failures = all.flatMap((r) => r.failed.map((f) => `- ${key(r)}: ${f.check} (${f.why})`));
	return [
		`| Case | ${columns.map(({ model, arm }) => `${model.replace("claude-", "")} ${arm}`).join(" | ")} |`,
		`| --- |${" --- |".repeat(columns.length)}`,
		...config.cases.map((id) => row(id, all.filter((r) => r.case === id))),
		row("**All**", all),
		"",
		`Runs: ${all.length}. Mean turns: ${columns.map(({ model, arm }) => {
			const rows = all.filter((r) => r.model === model && r.arm === arm && r.pass !== null);
			return `${model.replace("claude-", "")} ${arm} ${(rows.reduce((n, r) => n + r.turns, 0) / Math.max(1, rows.length)).toFixed(1)}`;
		}).join(", ")}. List-price cost: $${all.reduce((n, r) => n + r.costUsd, 0).toFixed(2)}.`,
		...(failures.length > 0 ? ["", "Failed checks:", ...failures] : []),
		"",
	].join("\n");
}

async function main(): Promise<void> {
	const { values } = parseArgs({
		options: {
			cases: { type: "string" },
			models: { type: "string", default: "claude-haiku-5-5,claude-sonnet-5-6" },
			arms: { type: "string", default: "without,with" },
			trials: { type: "string", default: "3" },
			concurrency: { type: "string", default: "6" },
			marrow: { type: "string", default: MARROW },
			label: { type: "string" },
			resume: { type: "string" },
			"self-test": { type: "boolean", default: false },
			list: { type: "boolean", default: false },
			help: { type: "boolean", short: "h", default: false },
		},
	});
	if (values.help) return console.log(USAGE);
	const ids = values.cases === undefined ? await caseIds() : csv(values.cases);
	if (values.list) {
		for (const id of ids) console.log(`${id}  ${(await loadCase(id)).title}`);
		return;
	}
	if (process.env.CI !== undefined) throw new Error("the evals use a personal login and cost money; they do not run in CI");
	if (values.resume !== undefined) {
		const config = (await Bun.file(join(RESULTS, values.resume, "config.json")).json()) as Config;
		return execute(config, Number(values.concurrency));
	}
	if (!existsSync(MARROW)) throw new Error("build the CLI first: blood build marrow.main --release -o target/release/marrow");
	if (values["self-test"]) return selfTest(await Promise.all(ids.map(loadCase)));

	const arms = csv(values.arms).map((arm): Arm => {
		if (arm !== "with" && arm !== "without") throw new Error(`unknown arm: ${arm}`);
		return arm;
	});
	const stamp = new Date().toISOString().slice(0, 19).replaceAll(/[-:]/g, "");
	const config: Config = {
		id: values.label === undefined ? stamp : `${stamp}-${values.label}`,
		cases: ids,
		models: csv(values.models),
		arms,
		trials: Number(values.trials),
	};
	// Freeze what is under test, so edits during a run do not change it.
	const dir = join(RESULTS, config.id);
	await Bun.write(join(dir, "config.json"), JSON.stringify(config, null, "\t"));
	// The owner in the repository URL is a real name, and a working URL would let an agent read the docs there.
	const skill = await Bun.file(join(REPO, "skills/marrow/SKILL.md")).text();
	await Bun.write(join(dir, "SKILL.md"), skill.replaceAll(/(github(?:usercontent)?\.com)\/[^\/]+\/marrow/g, "$1/example/marrow"));
	const copied = Bun.spawnSync(["/bin/cp", "-c", values.marrow, join(dir, "marrow")]);
	if (!copied.success) throw new Error(copied.stderr.toString());
	return execute(config, Number(values.concurrency));
}

for (const signal of ["SIGINT", "SIGTERM"] as const) {
	process.on(signal, () => {
		killAll();
		process.exit(130);
	});
}

try {
	await main();
} catch (error) {
	console.error(message(error));
	process.exitCode = 1;
}
