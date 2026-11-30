#!/usr/bin/env node
// Probe a candidate check before adopting it: how often would it have fired, and on what?
// Used by /harness-tune so a proposed rule comes with a measurement, not a guess.
//
//   node ~/.claude/ai-harness/scripts/probe.mjs (--pattern <regex> | --command <cmd>) [options]
//
//   --pattern <regex>   a line rule (JavaScript regex), checked on added lines
//   --command <cmd>     any check; run in a scratch checkout of each commit with PROBE_FILES (the
//                       changed files, one per line) and PROBE_BASE (the parent commit). It flags a
//                       commit by exiting non-zero, as linters do; its output is shown as the detail.
//                       (Output alone doesn't count: linters print summaries on clean files.) For a
//                       search, invert it: `! grep -n 'pattern' $PROBE_FILES`.
//   --scope <s>         source (default) | test | all: which files count (source and test files
//                       in any language listed in languages.mjs)
//   --commits <n>       how many recent commits to replay (default 100, merges skipped)
//   --bad <file>        an example the check must flag (repeatable): a recorded instance of the mistake
//   --good <file>       an example it must not flag (repeatable): correct code that looks similar
//   --show <n>          how many history hits to list for review (default 20)
//
// Run from the repository root. Read-only: the working tree is never touched.
import { execFileSync, spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, existsSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { isTest, languageOf } from "./languages.mjs";

const IGNORE = /(^|\/)(node_modules|dist|coverage)\/|\.d\.ts$|(^|\/)(pnpm-lock\.yaml|package-lock\.json|yarn\.lock)$/;

// Flag name → how to store its value.
const FLAGS = {
  "--pattern": (a, v) => { a.pattern = v; },
  "--command": (a, v) => { a.command = v; },
  "--scope": (a, v) => { a.scope = v; },
  "--commits": (a, v) => { a.commits = Number(v); },
  "--bad": (a, v) => { a.bad.push(v); },
  "--good": (a, v) => { a.good.push(v); },
  "--show": (a, v) => { a.show = Number(v); },
};

function parseArgs(argv) {
  const a = { pattern: null, command: null, scope: "source", commits: 100, bad: [], good: [], show: 20 };
  for (let i = 0; i < argv.length; i += 2) {
    const set = FLAGS[argv[i]];
    if (!set) fail(`unknown argument ${argv[i]}`);
    set(a, argv[i + 1]);
  }
  if (!a.pattern === !a.command) fail("give exactly one of --pattern or --command");
  if (!["source", "test", "all"].includes(a.scope)) fail("--scope must be source, test or all");
  return a;
}

function fail(msg) {
  console.error(`probe: ${msg}`);
  process.exit(2);
}

const git = (...args) => execFileSync("git", args, { encoding: "utf8", maxBuffer: 256 * 1024 * 1024 });

function inScope(path, scope) {
  if (IGNORE.test(path)) return false;
  if (scope === "all") return true;
  if (!languageOf(path)) return false;
  return scope === "test" ? isTest(path) : !isTest(path);
}

// Added lines per commit: [{ sha, files: [{ path, lines: [{ n, text }] }] }]
function history(n, scope) {
  const shas = git("log", "--no-merges", `-n${n}`, "--format=%H").split("\n").filter(Boolean);
  return shas
    .map((sha) => ({ sha, files: addedLines(git("show", "--unified=0", "--no-color", "--no-ext-diff", "--format=", sha), scope) }))
    .filter((c) => c.files.length);
}

function addedLines(diff, scope) {
  const files = [];
  let cur = null;
  let line = 0;
  for (const raw of diff.split("\n")) {
    if (raw.startsWith("+++ ")) {
      cur = fileEntry(raw.slice(4).replace(/^b\//, ""), scope);
      if (cur) files.push(cur);
    } else if (raw.startsWith("@@")) line = Number(/\+(\d+)/.exec(raw)?.[1] ?? 0);
    else if (cur && raw.startsWith("+")) cur.lines.push({ n: line++, text: raw.slice(1) });
  }
  return files;
}

const fileEntry = (path, scope) => (path !== "/dev/null" && inScope(path, scope) ? { path, lines: [] } : null);

function probePattern(re, commits) {
  return commits.flatMap((c) => c.files.flatMap((f) => f.lines
    .filter((l) => re.test(l.text))
    .map((l) => ({ sha: c.sha, where: `${f.path}:${l.n}`, detail: l.text.trim() }))));
}

// One scratch worktree, checked out commit by commit. Dependencies are borrowed from the main
// checkout (they may differ from those at the old commit; good enough for a probe).
function probeCommand(cmd, commits) {
  const dir = mkdtempSync(join(tmpdir(), "probe-"));
  const hits = [];
  try {
    git("worktree", "add", "--detach", "--quiet", dir, "HEAD");
    if (existsSync("node_modules")) symlinkSync(join(process.cwd(), "node_modules"), join(dir, "node_modules"));
    for (const c of commits) {
      execFileSync("git", ["-C", dir, "checkout", "--quiet", "--detach", "--force", c.sha]);
      const r = runCheck(cmd, dir, c.files.map((f) => f.path), `${c.sha}^`);
      if (r.flagged) hits.push({ sha: c.sha, where: c.files.map((f) => f.path).join(", "), detail: r.output });
    }
  } finally {
    spawnSync("git", ["worktree", "remove", "--force", dir]);
    rmSync(dir, { recursive: true, force: true });
  }
  return hits;
}

function runCheck(cmd, cwd, files, base) {
  const r = spawnSync("bash", ["-c", cmd], {
    cwd, encoding: "utf8", env: { ...process.env, PROBE_FILES: files.join("\n"), PROBE_BASE: base },
  });
  const output = `${r.stdout ?? ""}${r.stderr ?? ""}`.trim();
  return { flagged: r.status !== 0, output: output.split("\n").slice(0, 3).join(" | ").slice(0, 160) };
}

function checkExample(args, file) {
  if (args.pattern) {
    const re = new RegExp(args.pattern);
    return readFileSync(file, "utf8").split("\n").some((l) => re.test(l));
  }
  return runCheck(args.command, process.cwd(), [file], "HEAD").flagged;
}

function compileRegex(pattern) {
  try {
    return new RegExp(pattern);
  } catch (e) {
    return fail(`invalid regex: ${e.message}`);
  }
}

// Returns how many examples the check got wrong (missed bad ones plus flagged good ones).
function reportExamples(args) {
  if (!args.bad.length && !args.good.length) return 0;
  const missed = args.bad.filter((f) => !checkExample(args, f));
  const wrong = args.good.filter((f) => checkExample(args, f));
  console.log(`examples: ${args.bad.length - missed.length}/${args.bad.length} bad flagged, ${wrong.length}/${args.good.length} good flagged`);
  for (const f of missed) console.log(`  MISSED  ${f}`);
  for (const f of wrong) console.log(`  WRONGLY FLAGGED  ${f}`);
  return missed.length + wrong.length;
}

function reportHistory(args, re) {
  const commits = history(args.commits, args.scope);
  const hits = re ? probePattern(re, commits) : probeCommand(args.command, commits);
  const flagged = new Set(hits.map((h) => h.sha)).size;
  const added = commits.reduce((n, c) => n + c.files.reduce((m, f) => m + f.lines.length, 0), 0);
  console.log(`history: ${commits.length} commits touching ${args.scope} files (${added} added lines); ` +
    `flagged ${re ? `${hits.length} lines in ` : ""}${flagged} commits (${pct(flagged, commits.length)})`);
  if (!hits.length) return;
  console.log("Judge each: a real instance of the mistake, or a false positive?");
  for (const h of hits.slice(0, args.show)) console.log(`  ${h.sha.slice(0, 8)}  ${h.where}  ${h.detail}`);
  if (hits.length > args.show) console.log(`  ... ${hits.length - args.show} more (--show to list them)`);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (spawnSync("git", ["rev-parse", "--show-toplevel"]).status !== 0) fail("run it inside a git repository");
  const re = args.pattern ? compileRegex(args.pattern) : null;
  console.log(`probe: ${re ? `/${args.pattern}/` : `\`${args.command}\``} on ${args.scope} files`);
  const wrong = reportExamples(args);
  reportHistory(args, re);
  process.exit(wrong ? 1 : 0);
}

const pct = (a, b) => (b ? `${Math.round((a / b) * 100)}%` : "n/a");

main();
