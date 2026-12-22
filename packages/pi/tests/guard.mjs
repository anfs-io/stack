// Loads agm's guard plugin (agm-guard.ts) with a fake harness API, as the harness would, and
// calls its handlers with one recorded edit: what guard.bats runs. Node strips the types (node
// --experimental-strip-types). Prints one JSON object.
//
//   node guard.mjs pi <file> edit <tool> <path> <cwd>       tool_call, then tool_result
//   node guard.mjs pi <file> env                            AGM_AGENT, DSM_AGENT once loaded
//   node guard.mjs opencode <file> <dir> edit <tool> <input JSON>   execute.before, then .after
//   node guard.mjs opencode <file> <dir> env                shell.hook("create.before")

import { pathToFileURL } from "node:url";

const [harness, file, ...rest] = process.argv.slice(2);
const mod = await import(pathToFileURL(file).href);
const out = (o) => process.stdout.write(JSON.stringify(o) + "\n");

if (harness === "pi") {
	const handlers = {};
	await mod.default({ on: (ev, fn) => (handlers[ev] ??= []).push(fn) });
	const notified = [];
	const ctx = (cwd) => ({ cwd, hasUI: true, ui: { notify: (m, l) => notified.push([l, m]) } });
	const run = async (ev, event, c) => {
		let r;
		for (const fn of handlers[ev] ?? []) r = (await fn(event, c)) ?? r;
		return r;
	};
	const [op, ...a] = rest;
	if (op === "edit") {
		const [tool, path, cwd] = a;
		const call = await run("tool_call", { type: "tool_call", toolName: tool, toolCallId: "t1", input: { path, content: "x" } }, ctx(cwd));
		let result = null;
		if (!call?.block) result = (await run("tool_result", { type: "tool_result", toolName: tool, toolCallId: "t1", input: { path }, content: [{ type: "text", text: "done" }], isError: false }, ctx(cwd))) ?? null;
		out({ call: call ?? null, result, notified, handlers: Object.keys(handlers).sort() });
	} else if (op === "env") {
		out({ AGM_AGENT: process.env.AGM_AGENT ?? null, DSM_AGENT: process.env.DSM_AGENT ?? null });
	}
} else {
	const [directory, op, ...a] = rest;
	const hooks = {};
	const hook = (domain) => async (name, fn) => {
		hooks[`${domain}.${name}`] = fn;
		return { dispose: async () => {} };
	};
	const ctx = {
		location: { directory },
		session: { hook: hook("session"), get: async () => ({ location: { directory } }) },
		tool: { hook: hook("tool") },
		shell: { hook: hook("shell") },
	};
	await mod.default.setup(ctx);
	if (op === "edit") {
		const [tool, input] = a;
		const base = { tool, sessionID: "s1", id: "c1" };
		const before = { ...base, input: JSON.parse(input) };
		let blocked = null;
		try {
			await hooks["tool.execute.before"](before);
		} catch (e) {
			blocked = e instanceof Error ? e.message : String(e);
		}
		let after = null;
		if (blocked === null) {
			const ev = { ...base, input: before.input, status: "completed", result: { content: [{ type: "text", text: "done" }] } };
			await hooks["tool.execute.after"](ev);
			after = ev.result.content.map((p) => p.text).join("\n\n");
		}
		out({ id: mod.default.id, blocked, after, hooks: Object.keys(hooks).sort() });
	} else if (op === "env") {
		const ev = { command: "echo", env: {} };
		await hooks["shell.create.before"](ev);
		out({ env: ev.env });
	}
}
