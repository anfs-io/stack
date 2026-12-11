// Loads a harness adapter (OpenCode's plugin or Pi's extension) with a fake API, as the harness
// would, and calls its handlers with recorded events: what opencode.bats and pi.bats run. Node
// strips the adapter's types (node --experimental-strip-types; Bun, OpenCode's runtime, and jiti,
// Pi's loader, are not used). Prints one JSON object.
//
//   node adapter.mjs pi <adapter.ts> brief <cwd>              before_agent_start: the sections
//   node adapter.mjs pi <adapter.ts> edit <tool> <path> <cwd> tool_call, then tool_result
//   node adapter.mjs pi <adapter.ts> env                      CHORUS_AGENT once loaded
//   node adapter.mjs opencode <adapter.ts> <directory> brief <sessionID>   system.transform, twice
//   node adapter.mjs opencode <adapter.ts> <directory> edit <tool> <args JSON>   before, then after
//   node adapter.mjs opencode <adapter.ts> <directory> env    shell.env
//   node adapter.mjs opencode <adapter.ts> <directory> exports   the module's export names

import { pathToFileURL } from "node:url";

const [harness, file, ...rest] = process.argv.slice(2);
const mod = await import(pathToFileURL(file).href);
const out = (o) => process.stdout.write(JSON.stringify(o) + "\n");

if (harness === "pi") {
	const handlers = {};
	const pi = { on: (ev, fn) => (handlers[ev] ??= []).push(fn) };
	await mod.default(pi);
	const notified = [];
	const ctx = (cwd) => ({ cwd, hasUI: true, ui: { notify: (m, l) => notified.push([l, m]) } });
	const run = async (ev, event, c) => {
		let r;
		for (const fn of handlers[ev] ?? []) r = (await fn(event, c)) ?? r;
		return r;
	};
	const [op, ...a] = rest;
	if (op === "brief") {
		const event = { type: "before_agent_start", prompt: "hi", systemPromptOptions: { sections: { stale: "x", chorus: "old" } } };
		const r = await run("before_agent_start", event, ctx(a[0]));
		out({ returned: r ?? null, chorus: event.systemPromptOptions.sections.chorus ?? null, stale: event.systemPromptOptions.sections.stale });
	} else if (op === "edit") {
		const [tool, path, cwd] = a;
		const call = await run("tool_call", { type: "tool_call", toolName: tool, toolCallId: "t1", input: { path, content: "x" } }, ctx(cwd));
		let result = null;
		if (!call?.block) {
			const r = await run("tool_result", { type: "tool_result", toolName: tool, toolCallId: "t1", input: { path }, content: [{ type: "text", text: "done" }], isError: false }, ctx(cwd));
			result = r ?? null;
		}
		out({ call: call ?? null, result, notified, handlers: Object.keys(handlers).sort() });
	} else if (op === "env") {
		out({ CHORUS_AGENT: process.env.CHORUS_AGENT ?? null });
	}
} else if (harness === "opencode") {
	const [directory, op, ...a] = rest;
	if (op === "exports") {
		out({ exports: Object.keys(mod), id: mod.default?.id ?? null, server: typeof mod.default?.server });
		process.exit(0);
	}
	const hooks = await mod.default.server({ directory, worktree: directory, project: {}, client: {}, $: null, serverUrl: new URL("http://localhost") }, {});
	if (op === "brief") {
		const first = { system: ["base"] };
		await hooks["experimental.chat.system.transform"]({ sessionID: a[0], model: {} }, first);
		const second = { system: ["base"] };
		await hooks["experimental.chat.system.transform"]({ sessionID: a[0], model: {} }, second);
		const none = { system: ["base"] };
		await hooks["experimental.chat.system.transform"]({ model: {} }, none);
		out({ first: first.system, second: second.system, nosession: none.system });
	} else if (op === "edit") {
		const [tool, args] = a;
		const output = { args: JSON.parse(args) };
		let blocked = null;
		try {
			await hooks["tool.execute.before"]({ tool, sessionID: "s1", callID: "c1" }, output);
		} catch (e) {
			blocked = e instanceof Error ? e.message : String(e);
		}
		let after = null;
		if (blocked === null) {
			const o = { title: "", output: "done", metadata: {} };
			await hooks["tool.execute.after"]({ tool, sessionID: "s1", callID: "c1", args: output.args }, o);
			after = o.output;
		}
		out({ blocked, after, hooks: Object.keys(hooks).sort() });
	} else if (op === "env") {
		const o = { env: {} };
		await hooks["shell.env"]({ cwd: directory, sessionID: "s1", callID: "c1" }, o);
		out({ env: o.env, process: process.env.CHORUS_AGENT ?? null });
	}
}
