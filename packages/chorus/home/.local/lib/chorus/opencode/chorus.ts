/**
 * stack/chorus: the OpenCode adapter (units/chorus.md, plan 02). It only translates OpenCode's
 * plugin hooks into `chorus brief` and `chorus check`; the rules are chorus's. `chorus hooks
 * install` links it as ~/.config/opencode/plugins/chorus.ts (OpenCode loads every .ts and .js in
 * its global config directory's plugins/, through Bun), so it is in every OpenCode session on the
 * machine.
 *
 *   experimental.chat.system.transform   `chorus brief` of the session's directory pushed onto
 *                        output.system, worked out once per session (cached by sessionID);
 *                        nothing outside a project.
 *   tool.execute.before  the edit tools (edit, write: args.filePath; apply_patch: every path in
 *                        args.patchText; patch, multiedit and args.path as other versions name
 *                        them), relative to the session's directory, to `chorus --json check`.
 *                        block: throw, the message the reason and the brief (OpenCode fails the
 *                        tool call with it); warn, or a change a skip lets through: the call goes
 *                        on and the message is added to its output (tool.execute.after); not
 *                        governed or allowed: nothing.
 *   shell.env            CHORUS_AGENT=opencode in every shell the session runs: a skip an agent
 *                        runs is refused (77).
 *
 * chorus missing or failing is not a block: the edit goes through and the agent is told chorus
 * could not check (fail open, loudly). The only throw is a block.
 *
 * Cheap where it does nothing: no chorus process unless chorus's projects directory
 * (CHORUS_CONFIG_HOME, else XDG_CONFIG_HOME/chorus, else ~/.config/chorus) holds a project file,
 * and, for an edit, the path is in a git work tree (a walk up for .git). chorus runs with
 * spawnSync (Bun has node:child_process), an argument array (no shell) and a 5 s timeout. No
 * dependency beyond Node's. Bash commands are not inspected: a shell `git commit` on main is not
 * checked.
 *
 * One export, the default {id, server}: OpenCode calls every export of a plugin file that is not
 * one, so a second export would register the hooks twice.
 */

import { spawnSync } from "node:child_process";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { fileURLToPath } from "node:url";
import type { Plugin } from "@opencode-ai/plugin";

const AGENT = "opencode";
const TIMEOUT_MS = 5000;
// the tools that change files, and where each names its paths
const PATH_TOOLS = new Set(["edit", "write", "multiedit"]);
const PATCH_TOOLS = new Set(["apply_patch", "patch"]);

type Verdict = { kind: "none" } | { kind: "block"; text: string } | { kind: "note"; text: string };

function home(): string {
	return process.env.HOME || os.homedir();
}

// chorus's projects directory holds a project file
function hasProjects(): boolean {
	const env = process.env;
	const base = env.CHORUS_CONFIG_HOME || path.join(env.XDG_CONFIG_HOME || path.join(home(), ".config"), "chorus");
	try {
		return fs.readdirSync(path.join(base, "projects")).some((n) => n.endsWith(".yml"));
	} catch {
		return false;
	}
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
		env: { ...process.env, CHORUS_AGENT: AGENT },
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
		const p = args.filePath ?? args.path;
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
	if (!dir || !hasProjects()) return null;
	try {
		const out = chorus(["brief", "--", dir]).trim();
		return out || null;
	} catch {
		return null;
	}
}

const server: Plugin = async (input: any) => {
	const directory: string = (input && (input.directory || input.worktree)) || process.cwd();
	// the brief of each session: sessionID -> text (null: none)
	const briefs = new Map<string, string | null>();
	// messages for a tool call that goes on, added to its output: callID -> text
	const notes = new Map<string, string>();

	return {
		"experimental.chat.system.transform": async (inp: any, output: any) => {
			try {
				const sid = inp && inp.sessionID;
				if (!sid || !output || !Array.isArray(output.system)) return;
				let b = briefs.get(sid);
				if (b === undefined) {
					b = brief(directory);
					briefs.set(sid, b);
				}
				if (b) output.system.push(b);
			} catch {
				// the brief is help, never a reason to stop a request
			}
		},

		"tool.execute.before": async (inp: any, output: any) => {
			const said: string[] = [];
			let blocked = "";
			try {
				const paths = editPaths(inp && inp.tool, output && output.args);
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
			} catch (e: any) {
				said.push(couldNot("this change", e));
			}
			if (blocked) throw new Error(blocked);
			if (said.length && inp && inp.callID) notes.set(inp.callID, said.join("\n\n"));
		},

		"tool.execute.after": async (inp: any, output: any) => {
			const text = inp && notes.get(inp.callID);
			if (!text) return;
			notes.delete(inp.callID);
			if (output && typeof output.output === "string") output.output = output.output ? `${output.output}\n\n${text}` : text;
		},

		"shell.env": async (_inp: any, output: any) => {
			if (output && output.env) output.env.CHORUS_AGENT = AGENT;
		},
	};
};

export default { id: "chorus", server };
