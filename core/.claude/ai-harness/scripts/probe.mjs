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
//   --scope <s>         source (default) | test | all: which files count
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

const SOURCE = /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/;
const TEST = /\.(test|spec)\.[cm]?[jt]sx?$/;
const IGNORE = /(^|\/)(node_modules|dist|coverage)\/|\.d\.ts$|(^|\/)(pnpm-lock\.yaml|package-lock\.json|yarn\.lock)$/;

function parseArgs(argv) {
  const a = { pattern: null, command: null, scope: "source", commits: 100, bad: [], good: [], show: 20 };
  for (let i = 0; i < argv.length; i++) {
    const next = () => argv[++i];
    switch (argv[i]) {
      case "--pattern": a.pattern = next(); break;
      case "--command": a.command = next(); break;
      case "--scope": a.scope = next(); break;
      case "--commits": a.commits = Number(next()); break;
      case "--bad": a.bad.push(next()); break;
      case "--good": a.good.push(next()); break;
      case "--show": a.show = Number(next()); break;
      default: fail(`unknown argument ${argv[i]}`);
    }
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
  if (!SOURCE.test(path)) return false;
  return scope === "test" ? TEST.test(path) : !TEST.test(path);
}

// Added lines per commit: [{ sha, subject, files: [{ path, lines: [{ n, text }] }] }]
function history(n, scope) {
  const shas = git("log", "--no-merges", `-n${n}`, "--format=%H").split("\n").filter(Boolean);
  return shas.map((sha) => {
    const subject = git("log", "-1", "--format=%s", sha).trim();
    const diff = git("show", "--unified=0", "--no-color", "--no-ext-diff", "--format=", sha);
    const files = [];
    let cur = null, line = 0;
    for (const raw of diff.split("\n")) {
      if (raw.startsWith("+++ ")) {
        const path = raw.slice(4).replace(/^b\//, "");
        cur = path !== "/dev/null" && inScope(path, scope) ? { path, lines: [] } : null;
        if (cur) files.push(cur);
      } else if (raw.startsWith("@@")) {
        line = Number(/\+(\d+)/.exec(raw)?.[1] ?? 0);
      } else if (cur && raw.startsWith("+")) {
        cur.lines.push({ n: line++, text: raw.slice(1) });
      } else if (raw.startsWith(" ")) line++;
    }
    return { sha, subject, files };
  }).filter((c) => c.files.length);
}

function probePattern(re, commits) {
  const hits = [];
  for (const c of commits)
    for (const f of c.files)
      for (const l of f.lines) if (re.test(l.text)) hits.push({ sha: c.sha, where: `${f.path}:${l.n}`, detail: l.text.trim() });
  return hits;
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

function main() {
  const args = parseArgs(process.argv.slice(2));
  try { git("rev-parse", "--show-toplevel"); } catch { fail("run it inside a git repository"); }
  let re = null;
  if (args.pattern) {
    try { re = new RegExp(args.pattern); } catch (e) { fail(`invalid regex: ${e.message}`); }
  }

  console.log(`probe: ${args.pattern ? `/${args.pattern}/` : `\`${args.command}\``} on ${args.scope} files`);
  let missed = 0, wrong = 0;
  if (args.bad.length || args.good.length) {
    const bad = args.bad.map((f) => [f, checkExample(args, f)]);
    const good = args.good.map((f) => [f, checkExample(args, f)]);
    missed = bad.filter(([, hit]) => !hit).length;
    wrong = good.filter(([, hit]) => hit).length;
    console.log(`examples: ${bad.length - missed}/${bad.length} bad flagged, ${wrong}/${good.length} good flagged`);
    for (const [f, hit] of bad) if (!hit) console.log(`  MISSED  ${f}`);
    for (const [f, hit] of good) if (hit) console.log(`  WRONGLY FLAGGED  ${f}`);
  }

  const commits = history(args.commits, args.scope);
  const hits = re ? probePattern(re, commits) : probeCommand(args.command, commits);
  const flaggedCommits = new Set(hits.map((h) => h.sha)).size;
  const lines = commits.reduce((n, c) => n + c.files.reduce((m, f) => m + f.lines.length, 0), 0);
  console.log(`history: ${commits.length} commits touching ${args.scope} files (${lines} added lines); ` +
    `flagged ${re ? `${hits.length} lines in ` : ""}${flaggedCommits} commits (${pct(flaggedCommits, commits.length)})`);
  if (hits.length) {
    console.log(`Judge each: a real instance of the mistake, or a false positive?`);
    for (const h of hits.slice(0, args.show)) console.log(`  ${h.sha.slice(0, 8)}  ${h.where}  ${h.detail}`);
    if (hits.length > args.show) console.log(`  ... ${hits.length - args.show} more (--show to list them)`);
  }
  process.exit(missed || wrong ? 1 : 0);
}

const pct = (a, b) => (b ? `${Math.round((a / b) * 100)}%` : "n/a");

main();
