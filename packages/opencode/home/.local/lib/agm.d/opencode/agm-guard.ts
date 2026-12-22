/**
 * anfs/opencode: agm's guard in OpenCode (anfs-1cmao; agm help guard). It only translates
 * OpenCode's plugin hooks into `agm guard check`; the rules are agm's. The package's agm adapter
 * (hooks sync: agm sync runs it) links it as ~/.config/opencode/plugins/agm-guard.ts (OpenCode
 * loads every .ts and .js file in its global config directory's plugins/, through Bun), so it is
 * in every OpenCode session on the machine. Moved from chorus's adapter (chorus.ts) without its
 * brief, which stays chorus's until cxm's CONTEXT.md (anfs-rcld0).
 *
 * Written against OpenCode 2.5.1's plugin API (@opencode/plugin 2.5.1): a default export {id,
 * setup}, setup(ctx) registering hooks on ctx's domains.
 *
 *   tool.hook("execute.before")     the edit tools (edit, write: input.path; patch: every path in
 *                        input.patchText), relative to the session's directory, to `agm guard check
 *                        --json`. block: throw, the message agm's reason (OpenCode fails the tool
 *                        call with it); warn, or a change a skip lets through: the call goes on and
 *                        the message is added to its result (execute.after); else nothing.
 *   shell.hook("create.before")     AGM_AGENT and DSM_AGENT=opencode in every shell the session
 *                        runs: a skip an agent runs is refused (77).
 *
 * agm missing or failing is not a block: the edit goes through and the agent is told agm could not
 * check (fail open, loudly). The only throw is a block. Cheap where it does nothing: no agm process
 * unless agm's guard cache lists a repository (or there is none yet) and the path is in a git work
 * tree. agm runs with spawnSync, an argument array (no shell) and a 5 s timeout. No dependency
 * beyond Node's. Bash commands are not inspected: a shell `git commit` on main is not checked.
 */

import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { Plugin } from "@opencode/plugin";

const AGENT = "opencode";
const TIMEOUT_MS = 5000;
// the tools that change files, and where each names its paths: OpenCode 2.5.1's edit and write
// (input.path) and patch (input.patchText; apply_patch is its other name). filePath and multiedit
// are OpenCode 1's, kept: a path is checked whatever the tool's version calls it
const PATH_TOOLS = new Set(["edit", "write", "multiedit"]);
const PATCH_TOOLS = new Set(["patch", "apply_patch"]);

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

	await ctx.tool.hook("execute.before", async (event: any) => {
		const said: string[] = [];
		let blocked = "";
		try {
			const paths = editPaths(event && event.tool, event && event.input);
			if (paths.length && guarded()) {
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
		if (event && event.env) { event.env.AGM_AGENT = AGENT; event.env.DSM_AGENT = AGENT; }
	});
}

// The only export: the definition OpenCode 2 validates ({id, setup}; Plugin.define is the identity,
// so it is not imported: the module needs nothing at run time beyond Node's)
const plugin: Plugin.Plugin = { id: "agm-guard", setup };
export default plugin;
