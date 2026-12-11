// Loads a harness adapter (OpenCode's plugin or Pi's extension) with a fake API, as the harness
// would, and calls its handlers with recorded events: what opencode.bats and pi.bats run. Node
// strips the adapter's types (node --experimental-strip-types; Bun, OpenCode's runtime, and jiti,
// Pi's loader, are not used). Prints one JSON object.
//
//   node adapter.mjs pi <adapter.ts> brief <cwd>              before_agent_start: the sections
//   node adapter.mjs pi <adapter.ts> edit <tool> <path> <cwd> [nested]   tool_call, then tool_result
//                                    (nested: a codemode script's call, Pi 1.9's ids)
//   node adapter.mjs pi <adapter.ts> env                      CHORUS_AGENT once loaded
//   node adapter.mjs opencode <adapter.ts> <directory> brief <sessionID> [<session dir>]
//                                    session.hook("context"), twice, then without a session
//   node adapter.mjs opencode <adapter.ts> <directory> edit <tool> <input JSON> [<session dir>]
//                                    tool.hook("execute.before"), then "execute.after"
//   node adapter.mjs opencode <adapter.ts> <directory> env    shell.hook("create.before")
//   node adapter.mjs opencode <adapter.ts> <directory> exports   the module's export names
// OpenCode's is OpenCode 2's plugin API (@opencode/plugin 2.5.1): setup(ctx) registers hooks on
// ctx.session, ctx.tool and ctx.shell; <directory> is ctx.location.directory (where the plugin was
// loaded); <session dir> the session's own location (ctx.session.get), none: get fails.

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
		const [tool, path, cwd, nested] = a;
		// nested: a call a codemode script made (Pi 1.9: id <parent>/<n>, parentToolCallId set)
		const ids = nested ? { toolCallId: "t1/1", parentToolCallId: "t1" } : { toolCallId: "t1" };
		const call = await run("tool_call", { type: "tool_call", toolName: tool, ...ids, input: { path, content: "x" } }, ctx(cwd));
		let result = null;
		if (!call?.block) {
			const r = await run("tool_result", { type: "tool_result", toolName: tool, ...ids, input: { path }, content: [{ type: "text", text: "done" }], isError: false }, ctx(cwd));
			result = r ?? null;
		}
		out({ call: call ?? null, result, notified, handlers: Object.keys(handlers).sort() });
	} else if (op === "env") {
		out({ CHORUS_AGENT: process.env.CHORUS_AGENT ?? null });
	}
} else if (harness === "opencode") {
	const [directory, op, ...a] = rest;
	if (op === "exports") {
		const d = mod.default;
		out({ exports: Object.keys(mod), id: d?.id ?? null, setup: typeof d?.setup, keys: d ? Object.keys(d).sort() : [] });
		process.exit(0);
	}
	// the session's directory: the last argument of brief and edit
	const sessionDir = op === "brief" ? a[1] : op === "edit" ? a[2] : undefined;
	const hooks = {};
	const hook = (domain) => async (name, fn) => {
		hooks[`${domain}.${name}`] = fn;
		return { dispose: async () => {} };
	};
	const ctx = {
		location: { directory, project: { id: "p", directory, canonical: directory } },
		options: {},
		session: {
			hook: hook("session"),
			get: async ({ sessionID }) => {
				if (!sessionDir) throw new Error("no such session");
				return { id: sessionID, location: { directory: sessionDir } };
			},
		},
		tool: { hook: hook("tool") },
		shell: { hook: hook("shell") },
	};
	await mod.default.setup(ctx);
	const texts = (system) => system.map((p) => p.text);
	if (op === "brief") {
		const ev = (sid) => ({ sessionID: sid, model: {}, agent: "build", system: [{ type: "text", text: "base" }], messages: [], options: {}, tools: {} });
		const first = ev(a[0]);
		await hooks["session.context"](first);
		const second = ev(a[0]);
		await hooks["session.context"](second);
		const none = ev(undefined);
		await hooks["session.context"](none);
		out({ first: texts(first.system), second: texts(second.system), nosession: texts(none.system) });
	} else if (op === "edit") {
		const [tool, input] = a;
		const base = { tool, codemode: false, sessionID: "s1", agent: "build", messageID: "m1", id: "c1" };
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
			const c = ev.result.content;
			after = typeof c === "string" ? c : c.map((p) => p.text).join("\n\n");
		}
		out({ blocked, after, hooks: Object.keys(hooks).sort() });
	} else if (op === "env") {
		const ev = { command: "echo", cwd: directory, timeout: 1000, shell: "/bin/sh", env: {} };
		await hooks["shell.create.before"](ev);
		out({ env: ev.env, process: process.env.CHORUS_AGENT ?? null });
	}
}
