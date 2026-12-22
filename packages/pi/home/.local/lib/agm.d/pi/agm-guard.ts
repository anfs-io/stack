/**
 * anfs/pi: agm's guard in Pi (anfs-1cmao; agm help guard). It only translates Pi's extension
 * events into `agm guard check`; the rules are agm's. The package's agm adapter (hooks sync: agm
 * sync runs it) links it as ~/.pi/agent/extensions/agm-guard.ts (Pi loads every .ts there, through
 * jiti), so it is in every Pi session on the machine. Moved from chorus's adapter (chorus.ts)
 * without its brief, which stays chorus's until cxm's CONTEXT.md (anfs-rcld0).
 *
 *   tool_call     write and edit (input.path, relative to ctx.cwd, `@` and `~` as Pi reads them)
 *                 to `agm guard check --json`. block: {block: true, reason}; warn, or a change a
 *                 skip lets through: the call goes on and the message is added to its result
 *                 (tool_result), and shown to the person when Pi has a UI; else nothing. A
 *                 codemode script's tool calls reach tool_call too.
 *   the bash tool AGM_AGENT=pi and DSM_AGENT=pi in Pi's own environment, which every bash call's
 *                 environment is copied from: a skip an agent runs is refused (77).
 *
 * Written against Pi 1.9.0 (docs/extensions.md). A tool_call handler that throws blocks the tool;
 * this one never throws: agm missing or failing lets the edit through and tells the agent (fail
 * open, loudly). No agm process unless agm's guard cache lists a repository (or there is none yet)
 * and the path is in a git work tree; spawnSync, no shell, a 5 s timeout. No dependency beyond
 * Node's. Bash commands are not inspected.
 */

import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const AGENT = "pi";
const TIMEOUT_MS = 5000;
const EDIT_TOOLS = new Set(["write", "edit"]);

type Verdict = { kind: "none" } | { kind: "block"; text: string } | { kind: "note"; text: string };

function home(): string {
	return process.env.HOME || os.homedir();
}

// agm's guard may cover something here: its cache lists a repository, or there is no cache yet
// (agm finds them, and writes it)
function guarded(): boolean {
	const env = process.env;
	const base = env.AGM_CACHE_HOME || path.join(env.XDG_CACHE_HOME || path.join(home(), ".cache"), "agm");
	let text: string;
	try {
		text = fs.readFileSync(path.join(base, "guard.tsv"), "utf8");
	} catch {
		return true;
	}
	return text.split("\n").some((l) => l !== "" && !l.startsWith("#"));
}

// <p>, or the nearest directory above it that exists, is in a git work tree (a .git there or above)
function inGit(p: string): boolean {
	let d = p;
	while (!isDir(d)) {
		const up = path.dirname(d);
		if (up === d) return false;
		d = up;
	}
	for (;;) {
		if (fs.existsSync(path.join(d, ".git"))) return true;
		const up = path.dirname(d);
		if (up === d) return false;
		d = up;
	}
}

function isDir(p: string): boolean {
	try {
		return fs.statSync(p).isDirectory();
	} catch {
		return false;
	}
}

function isExec(p: string): boolean {
	try {
		fs.accessSync(p, fs.constants.X_OK);
		return fs.statSync(p).isFile();
	} catch {
		return false;
	}
}

// agm: on PATH, else ~/.local/bin/agm; null: none
function agmBin(): string | null {
	for (const d of (process.env.PATH || "").split(path.delimiter)) {
		if (d && isExec(path.join(d, "agm"))) return path.join(d, "agm");
	}
	const h = path.join(home(), ".local", "bin", "agm");
	return isExec(h) ? h : null;
}

// agm <args>: its stdout; check's block is exit 1 with its JSON on stdout. Throws when agm is
// missing, times out or fails otherwise
function agm(args: string[]): string {
	const bin = agmBin();
	if (!bin) throw new Error("agm is not installed (not on PATH, not ~/.local/bin/agm)");
	const r = spawnSync(bin, args, {
		encoding: "utf8",
		timeout: TIMEOUT_MS,
		stdio: ["ignore", "pipe", "pipe"],
		env: { ...process.env, AGM_AGENT: AGENT, DSM_AGENT: AGENT },
	});
	const out = typeof r.stdout === "string" ? r.stdout : "";
	if (!r.error && !r.signal && (r.status === 0 || (r.status === 1 && out.trim()))) return out;
	const why = r.signal ? `killed (${r.signal}, after ${TIMEOUT_MS / 1000} s?)` : r.error ? r.error.message : `exit ${r.status}`;
	const err = typeof r.stderr === "string" ? r.stderr.trim().split("\n")[0] : "";
	throw new Error(`agm guard check failed: ${why}${err ? `: ${err}` : ""}`);
}

// A path as Pi's write and edit read it: a leading @ dropped, ~ the home, relative to <cwd>
function resolvePath(p: string, cwd: string): string {
	let s = p.startsWith("@") ? p.slice(1) : p;
	if (s === "~") s = home();
	else if (s.startsWith("~/")) s = path.join(home(), s.slice(2));
	return path.resolve(cwd || process.cwd(), s);
}

// agm's verdict on changing <abs>
function check(abs: string): Verdict {
	if (!guarded() || !inGit(abs)) return { kind: "none" };
	let out: string;
	try {
		out = agm(["guard", "check", "--json", "--", abs]);
	} catch (e: any) {
		return { kind: "note", text: couldNot(abs, e) };
	}
	let r: any;
	try {
		r = JSON.parse(out);
	} catch {
		return { kind: "note", text: couldNot(abs, new Error("agm guard check --json gave no JSON")) };
	}
	switch (r.verdict) {
		case "block":
			return {
				kind: "block",
				text: `agm guard: this change is blocked: ${abs} is ${r.reason} (or a job's worktree). Do not ask for a skip: tell the person, who decides.`,
			};
		case "warn":
			return {
				kind: "note",
				text: `agm guard: warning: ${abs} is ${r.reason}. The space's level is warn: the change is not stopped, but it is against how the space works; say so to the person.`,
			};
		case "allowed":
			if (!r.skip) return { kind: "none" };
			return {
				kind: "note",
				text: `agm guard: ${abs} is ${r.reason}. This is the person's exception, not the space's way of working.`,
			};
		default:
			return { kind: "none" };
	}
}

function couldNot(abs: string, e: any): string {
	return `agm guard: could not check ${abs} (${e && e.message ? e.message : e}): the change went through unchecked. Tell the person; if a space's guard covers this path, the change may be against its rules.`;
}

export default function agmGuard(pi: ExtensionAPI) {
	// every bash call's environment is a copy of Pi's own (process.env, read at each call)
	process.env.AGM_AGENT = AGENT;
	process.env.DSM_AGENT = AGENT;

	// messages for a tool call that goes on, added to its result: toolCallId -> text
	const notes = new Map<string, string>();

	pi.on("tool_call", async (event: any, ctx: any) => {
		let v: Verdict;
		let abs = "";
		try {
			if (!event || !EDIT_TOOLS.has(event.toolName)) return undefined;
			const p = event.input && event.input.path;
			if (typeof p !== "string" || !p) return undefined;
			abs = resolvePath(p, ctx && ctx.cwd);
			v = check(abs);
		} catch (e: any) {
			v = { kind: "note", text: couldNot(abs || "this path", e) };
		}
		if (v.kind === "none") return undefined;
		try {
			if (ctx && ctx.hasUI) ctx.ui.notify(v.text.split("\n")[0], v.kind === "block" ? "error" : "warning");
		} catch {
			// no UI to tell: the agent is told below
		}
		if (v.kind === "block") return { block: true, reason: v.text };
		if (event.toolCallId) notes.set(event.toolCallId, v.text);
		return undefined;
	});

	pi.on("tool_result", (event: any) => {
		const text = event && notes.get(event.toolCallId);
		if (!text) return undefined;
		notes.delete(event.toolCallId);
		return {
			content: [...(Array.isArray(event.content) ? event.content : []), { type: "text", text }],
			structuredContent: event.structuredContent,
		};
	});
}
