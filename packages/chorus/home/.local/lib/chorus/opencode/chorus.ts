/**
 * stack/chorus: the OpenCode adapter (units/chorus.md, plans 02 and 02b). It only translates
 * OpenCode's plugin hooks into `chorus brief` and `chorus check`; the rules are chorus's. `chorus
 * hooks install` links it as ~/.config/opencode/plugins/chorus.ts (OpenCode loads every .ts and .js
 * file directly in its global config directory's plugins/, through Bun), so it is in every
 * OpenCode session on the machine.
 *
 * Written against OpenCode 2.5.1's plugin API (@opencode/plugin 2.5.1, its promise API; the docs
 * at opencode.ai/docs/build/plugins and its v1 migration guide, 2026-12-11): a default export
 * {id, setup}, setup(ctx) registering hooks on ctx's domains. OpenCode 1's {id, server} returning
 * a hooks object is not loaded by 2.x ("Plugin must export a default definition with an id and an
 * effect or setup function": a warning in OpenCode's log, nothing else). TESTED below is the range
 * `chorus hooks status` checks the installed OpenCode against.
 *
 *   session.hook("context")         before each model request of a session: `chorus brief` of the
 *                        session's directory pushed onto event.system as a text part, worked out
 *                        once per session (cached by sessionID); nothing outside a project.
 *   tool.hook("execute.before")     the edit tools (edit, write: input.path; patch: every path in
 *                        input.patchText), relative to the session's directory, to `chorus --json
 *                        check`. block: throw, the message the reason and the brief (OpenCode
 *                        fails the tool call with it); warn, or a change a skip lets through: the
 *                        call goes on and the message is added to its result (execute.after);
 *                        not governed or allowed: nothing.
 *   shell.hook("create.before")     CHORUS_AGENT and DSM_AGENT=opencode in every shell the session runs: a skip
 *                        an agent runs is refused (77).
 *
 * chorus missing or failing is not a block: the edit goes through and the agent is told chorus
 * could not check (fail open, loudly). The only throw is a block.
 *
 * The session's directory: the session's own location (ctx.session.get; OpenCode 2 has a cd tool,
 * so it can move), else ctx.location.directory (where this plugin instance was loaded).
 *
 * Cheap where it does nothing: no chorus process unless chorus's cache of its projects
 * (CHORUS_CACHE_HOME, else XDG_CACHE_HOME/chorus, else ~/.cache/chorus: projects.tsv) lists one, or
 * there is none yet, and, for an edit, the path is in a git work tree (a walk up for .git). chorus runs with
 * spawnSync (Bun has node:child_process), an argument array (no shell) and a 5 s timeout. No
 * dependency beyond Node's (the types' import is erased). Bash commands are not inspected: a shell
 * `git commit` on main is not checked.
 */

import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import type { Plugin } from "@opencode/plugin";

const AGENT = "opencode";
const TIMEOUT_MS = 5000;
// the OpenCode versions this adapter was tested with: `chorus hooks status` reads this line
// (>=lowest <first-untested); TESTED is not used here
const TESTED = ">=2.5.1 <2.6.0";
// the tools that change files, and where each names its paths: OpenCode 2.5.1's edit and write
// (input.path) and patch (input.patchText; apply_patch is its other name). filePath and multiedit
// are OpenCode 1's, kept: a path is checked whatever the tool's version calls it
const PATH_TOOLS = new Set(["edit", "write", "multiedit"]);
const PATCH_TOOLS = new Set(["patch", "apply_patch"]);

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

// chorus: beside this file (<home>/.local/lib/chorus/opencode/chorus.ts and
// <home>/.local/bin/chorus, installed or in the package; the link OpenCode loads resolved), else
// the one on PATH; null: none
function chorusBin(): string | null {
	try {
		const self = fs.realpathSync(fileURLToPath(import.meta.url));
		const beside = path.resolve(path.dirname(self), "../../../bin/chorus");
		if (isExec(beside)) return beside;
	} catch {
		// no file URL: PATH below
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

// A path relative to <dir> (~ the home) made absolute
function resolvePath(p: string, dir: string): string {
	let s = p;
	if (s === "~") s = home();
	else if (s.startsWith("~/")) s = path.join(home(), s.slice(2));
	return path.resolve(dir || process.cwd(), s);
}

// The paths an edit tool's call changes, as given (relative or absolute)
function editPaths(tool: string, args: any): string[] {
	if (!args || typeof args !== "object") return [];
	if (PATH_TOOLS.has(tool)) {
		const p = args.path ?? args.filePath;
		return typeof p === "string" && p ? [p] : [];
	}
	if (PATCH_TOOLS.has(tool)) {
		const text = args.patchText ?? args.patch;
		if (typeof text !== "string") return [];
		const out: string[] = [];
		for (const line of text.split("\n")) {
			const m = /^\*\*\* (?:(?:Add|Update|Delete) File|Move to): (.+?)\s*$/.exec(line);
			if (m) out.push(m[1]);
		}
		return out;
	}
	return [];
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

// A tool result with <text> added to what the model reads (content: a string, parts, or none,
// when OpenCode makes it from output)
function withNote(result: any, text: string): any {
	const r = result && typeof result === "object" ? result : {};
	const c = r.content;
	let content: any;
	if (typeof c === "string") content = c ? `${c}\n\n${text}` : text;
	else if (Array.isArray(c)) content = [...c, { type: "text", text }];
	else if (r.output !== undefined) content = [{ type: "text", text: typeof r.output === "string" ? r.output : JSON.stringify(r.output) }, { type: "text", text }];
	else content = text;
	return { ...r, content };
}

async function setup(ctx: any) {
	const fallback: string = (ctx && ctx.location && ctx.location.directory) || process.cwd();
	// the brief of each session: sessionID -> text (null: none)
	const briefs = new Map<string, string | null>();
	// messages for a tool call that goes on, added to its result: call id -> text
	const notes = new Map<string, string>();

	// the session's directory (its location, which a cd moves), else where the plugin loaded
	async function dirOf(sessionID: any): Promise<string> {
		try {
			if (sessionID && ctx.session && typeof ctx.session.get === "function") {
				const s: any = await ctx.session.get({ sessionID });
				const d = s && ((s.location && s.location.directory) || (s.data && s.data.location && s.data.location.directory));
				if (typeof d === "string" && d) return d;
			}
		} catch {
			// the plugin's own location below
		}
		return fallback;
	}

	await ctx.session.hook("context", async (event: any) => {
		try {
			const sid = event && event.sessionID;
			if (!sid || !Array.isArray(event.system)) return;
			let b = briefs.get(sid);
			if (b === undefined) {
				b = brief(await dirOf(sid));
				briefs.set(sid, b);
			}
			if (b) event.system.push({ type: "text", text: b });
		} catch {
			// the brief is help, never a reason to stop a request
		}
	});

	await ctx.tool.hook("execute.before", async (event: any) => {
		const said: string[] = [];
		let blocked = "";
		try {
			const paths = editPaths(event && event.tool, event && event.input);
			if (paths.length && hasProjects()) {
				const needDir = paths.some((p) => !path.isAbsolute(p) && p !== "~" && !p.startsWith("~/"));
				const directory = needDir ? await dirOf(event.sessionID) : fallback;
				for (const p of paths) {
					let abs = p;
					let v: Verdict;
					try {
						abs = resolvePath(p, directory);
						v = check(abs);
					} catch (e: any) {
						v = { kind: "note", text: couldNot(abs, e) };
					}
					if (v.kind === "block") {
						blocked = v.text;
						break;
					}
					if (v.kind === "note") said.push(v.text);
				}
			}
		} catch (e: any) {
			said.push(couldNot("this change", e));
		}
		if (blocked) throw new Error(blocked);
		if (said.length && event && event.id) notes.set(event.id, said.join("\n\n"));
	});

	await ctx.tool.hook("execute.after", async (event: any) => {
		const text = event && notes.get(event.id);
		if (!text) return;
		notes.delete(event.id);
		try {
			if (event.status === "completed") event.result = withNote(event.result, text);
		} catch {
			// the note is help
		}
	});

	await ctx.shell.hook("create.before", async (event: any) => {
		if (event && event.env) { event.env.CHORUS_AGENT = AGENT; event.env.DSM_AGENT = AGENT; }
	});
}

// The only export: the definition OpenCode 2 validates ({id, setup}; Plugin.define is the identity,
// so it is not imported: the module needs nothing at run time beyond Node's)
const plugin: Plugin.Plugin = { id: "chorus", setup };
export default plugin;
