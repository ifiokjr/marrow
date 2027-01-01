#!/usr/bin/env bun
/** Prints a transcript readably: `bun evals/show.ts <transcript.jsonl> [max characters per entry]`. */

const [path, max = "400"] = process.argv.slice(2);
if (path === undefined) throw new Error("usage: bun evals/show.ts <transcript.jsonl> [max]");

interface Block {
	type?: string;
	name?: string;
	input?: unknown;
	content?: unknown;
	text?: string;
}

const clip = (v: unknown): string => (typeof v === "string" ? v : JSON.stringify(v) ?? "").slice(0, Number(max));

for (const line of (await Bun.file(path).text()).split("\n").filter(Boolean)) {
	const event = JSON.parse(line) as { message?: { content?: unknown } };
	const content = event.message?.content;
	if (!Array.isArray(content)) continue;
	for (const block of content as Block[]) {
		if (block.type === "text") console.log(`\n# ${clip(block.text)}`);
		if (block.type === "tool_use") console.log(`\n> ${block.name} ${clip(block.input)}`);
		if (block.type === "tool_result") console.log(`  ${clip(block.content).replaceAll("\\n", "\n  ")}`);
	}
}

export {};
