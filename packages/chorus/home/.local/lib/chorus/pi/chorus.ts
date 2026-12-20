/**
 * stack/chorus: the Pi adapter (units/chorus.md, plans 02 and 02b). It only translates Pi's extension
 * events into `chorus brief` and `chorus check`; the rules are chorus's. `chorus hooks install`
 * links it as ~/.pi/agent/extensions/chorus.ts (Pi loads every .ts there, through jiti), so it is
 * in every Pi session on the machine.
 *
 *   before_agent_start   `chorus brief` of the run's directory (ctx.cwd) as the system prompt
 *                        section `chorus` (a section, not a replaced systemPrompt: Pi's docs
 *                        prefer it); nothing, and the section taken out, outside a project.
 *   tool_call            write and edit (Pi's file-changing tools; input.path, relative to
 *                        ctx.cwd, `@` and `~` as Pi reads them) to `chorus --json check`.
 *                        block: {block: true, reason} with the reason and the brief; warn, or a
 *                        change a skip lets through: the call goes on and the message is added to
 *                        its result (tool_result), and shown to the person when Pi has a UI;
 *                        not governed or allowed: nothing.
 *   the bash tool        CHORUS_AGENT=pi and DSM_AGENT=pi in Pi's own environment, which every bash call's
 *                        environment is copied from: a skip an agent runs is refused (77).
 *
 * Written against Pi 1.4.0 and checked against Pi 1.9.0 (its docs/extensions.md and
 * docs/codemode.md, the types of @earendil-works/pi-coding-agent 1.9.0, 2026-12-11): the factory,
 * before_agent_start's systemPromptOptions.sections, tool_call's {block, reason}, tool_result's
 * partial patch, write and edit taking input.path, and the bash tool's environment copied from
 * process.env at each call are unchanged. A codemode script's tool calls reach tool_call too (with
 * parentToolCallId set), so they are checked the same way. TESTED below is the range `chorus hooks
 * status` checks the installed Pi against.
 *
 * A tool_call handler that throws blocks the tool. This adapter never throws: chorus missing or
 * failing lets the edit through and tells the agent chorus could not check (fail open, loudly).
 *
 * Cheap where it does nothing: no chorus process unless chorus's cache of its projects
 * (CHORUS_CACHE_HOME, else XDG_CACHE_HOME/chorus, else ~/.cache/chorus: projects.tsv) lists one, or
 * there is none yet, and, for an edit, the path is in a git work tree (a walk up for .git). chorus runs with
 * spawnSync, an argument array (no shell) and a 5 s timeout. No dependency beyond Node's.
 * Bash commands are not inspected: a shell `git commit` on main is not checked.
 */

import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const AGENT = "pi";
// the Pi versions this adapter was tested with: `chorus hooks status` reads this line
// (>=lowest <first-untested); TESTED is not used here
const TESTED = ">=1.9.0 <1.10.0";
const TIMEOUT_MS = 5000;
const EDIT_TOOLS = new Set(["write", "edit"]);

type Verdict = { kind: "none" } | { kind: "block"; text: string } | { kind: "note"; text: string };

function home(): string {
	return process.env.HOME || os.homedir();
}

// chorus may have a project here: its cache of the projects it found lists one, or there is no
// cache yet (chorus finds them, and writes it)
function hasProjects(): boolean {
	const env = process.env;
	const base = env.CHORUS_CACHE_HOME || path.join(env.XDG_CACHE_HOME || path.join(home(), ".cache"), "chorus");
	let text: string;
	try {
		text = fs.readFileSync(path.join(base, "projects.tsv"), "utf8");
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

// chorus: beside this file (<home>/.local/lib/chorus/pi/chorus.ts and <home>/.local/bin/chorus,
// installed or in the package; the link Pi loads resolved), else the one on PATH; null: none
function chorusBin(): string | null {
	try {
		const self = fs.realpathSync(fileURLToPath(import.meta.url));
		const beside = path.resolve(path.dirname(self), "../../../bin/chorus");
		if (isExec(beside)) return beside;
	} catch {
		// no file URL (a loader that gives none): PATH below
	}
	for (const d of (process.env.PATH || "").split(path.delimiter)) {
		if (d && isExec(path.join(d, "chorus"))) return path.join(d, "chorus");
	}
	return null;
}

// chorus <args>: its stdout; check's block is exit 1 with its JSON on stdout. Throws when chorus
// is missing, times out or fails otherwise. spawnSync, not execFileSync: its result carries the
// exit status and stdout without an exception, the same in Node and Bun
function chorus(args: string[]): string {
	const bin = chorusBin();
	if (!bin) throw new Error("chorus is not installed (not beside this adapter, not on PATH)");
	const r = spawnSync(bin, args, {
		encoding: "utf8",
		timeout: TIMEOUT_MS,
		stdio: ["ignore", "pipe", "pipe"],
		env: { ...process.env, CHORUS_AGENT: AGENT, DSM_AGENT: AGENT },
	});
	const out = typeof r.stdout === "string" ? r.stdout : "";
	if (!r.error && !r.signal && (r.status === 0 || (r.status === 1 && out.trim()))) return out;
	const why = r.signal ? `killed (${r.signal}, after ${TIMEOUT_MS / 1000} s?)` : r.error ? r.error.message : `exit ${r.status}`;
	const err = typeof r.stderr === "string" ? r.stderr.trim().split("\n")[0] : "";
	throw new Error(`chorus ${args.find((a) => !a.startsWith("-"))} failed: ${why}${err ? `: ${err}` : ""}`);
}

// A path as Pi's write and edit read it: a leading @ dropped, ~ the home, relative to <cwd>
function resolvePath(p: string, cwd: string): string {
	let s = p.startsWith("@") ? p.slice(1) : p;
	if (s === "~") s = home();
	else if (s.startsWith("~/")) s = path.join(home(), s.slice(2));
	return path.resolve(cwd || process.cwd(), s);
}

// chorus's verdict on changing <abs>
function check(abs: string): Verdict {
	if (!hasProjects() || !inGit(abs)) return { kind: "none" };
	let out: string;
	try {
		out = chorus(["--json", "check", "--", abs]);
	} catch (e: any) {
		return { kind: "note", text: couldNot(abs, e) };
	}
	let r: any;
	try {
		r = JSON.parse(out);
	} catch {
		return { kind: "note", text: couldNot(abs, new Error("chorus check --json gave no JSON")) };
	}
	const brief = typeof r.brief === "string" && r.brief ? `\n\n${r.brief}` : "";
	switch (r.verdict) {
		case "block":
			return {
				kind: "block",
				text: `chorus: this change is blocked: ${abs} is ${r.reason} (or a job's worktree). Do not ask for a skip: tell the person, who decides.${brief}`,
			};
		case "warn":
			return {
				kind: "note",
				text: `chorus: warning: ${abs} is ${r.reason}. The project's level is warn: the change is not stopped, but it is against how the project works; say so to the person.${brief}`,
			};
		case "allowed":
			if (!r.skip) return { kind: "none" };
			return {
				kind: "note",
				text: `chorus: ${abs} is ${r.reason}. This is the person's exception, not the project's way of working.`,
			};
		default:
			return { kind: "none" };
	}
}

function couldNot(abs: string, e: any): string {
	return `chorus: could not check ${abs} (${e && e.message ? e.message : e}): the change went through unchecked. Tell the person; if this path is in a project chorus manages, the change may be against its rules.`;
}

// `chorus brief` of <dir>; null outside every project, or when chorus cannot say
function brief(dir: string): string | null {
	if (!dir) return null;
	try {
		const out = chorus(["brief", "--", dir]).trim();
		return out || null;
	} catch {
		return null;
	}
}

export default function chorusExtension(pi: ExtensionAPI) {
	// every bash call's environment is a copy of Pi's own (process.env, read at each call)
	process.env.CHORUS_AGENT = AGENT;
	process.env.DSM_AGENT = AGENT;

	// messages for a tool call that goes on, added to its result: toolCallId -> text
	const notes = new Map<string, string>();

	pi.on("before_agent_start", (event: any, ctx: any) => {
		try {
			const sections = event && event.systemPromptOptions && event.systemPromptOptions.sections;
			if (!sections) return;
			const b = brief(ctx && ctx.cwd);
			if (b) sections.chorus = b;
			else delete sections.chorus;
		} catch {
			// the brief is help, never a reason to stop a run
		}
	});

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
