#!/usr/bin/env node
// slop-check: cheap, deterministic heuristics on the *diff* for things linters miss —
// disabled tests, unexplained suppressions, needless indirection, defensive noise, untested changes.
// Secrets, env files, gate configs and the diff's shape are checked in any language; line rules
// are universal plus per language (languages.mjs says which files belong to which).
//
//   node ~/.claude/ai-harness/scripts/slop-check.mjs [--base <ref>] [--quiet] [--report] [paths...]
//
// Run from the repository root.
// --base    compare the working tree (incl. untracked files) to merge-base(<ref>, HEAD).
//           Default: origin/main, else main, else HEAD.
// --quiet   print errors only (used by the Stop hook).
// --report  print everything and always exit 0 (used by /deep-review).
// paths     only check these files (repo-relative); the Stop hook passes the files Claude edited.
// Exit 1 when there are errors. Warnings never fail; they are prompts for a human or reviewer.
// No dependencies. Thresholds are at the top; change them deliberately.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { languageOf } from "./languages.mjs";

const LIMITS = { addedLines: 400, changedFiles: 15, tinyFile: 15, casts: 3, defensive: 8, catches: 3 };
const IGNORE = /^(dist\/|coverage\/|supabase\/migrations\/)|\.d\.ts$|(^|\/)(pnpm-lock\.yaml|package-lock\.json)$/;
// Files that decide what counts as passing. Changing one needs a human to look.
const GATE_CONFIGS = /(^|\/)(eslint\.config\.\w+|\.eslintrc(\.\w+)?|\.oxlintrc\.json|oxlint\.config\.\w+|biome\.jsonc?|\.prettierrc(\.\w+)?|prettier\.config\.\w+|tsconfig[\w.]*\.json|(vitest|jest|vite)\.config\.\w+|knip\.jsonc?|\.dependency-cruiser\.c?js|\.squawk\.toml|stryker\.config\.\w+|lefthook\.ya?ml|\.husky\/.*|pnpm-workspace\.yaml|\.npmrc|ruff\.toml|\.github\/workflows\/.*|\.github\/dependabot\.yml|\.claude\/settings(\.local)?\.json|\.claude\/(hooks|skills|agents|rules)\/.*|CLAUDE\.md)$/;

// Line rules run on every added line of a source file. scope: "src" (non-test), "test", or "any".
// UNIVERSAL_RULES apply to every language; RULES[language] add that language's own habits.
const UNIVERSAL_RULES = [
  { level: "warn", scope: "any", re: /\b(TODO|FIXME|HACK|XXX)\b(?!.*(https?:\/\/|#\d+))/, msg: "TODO without an issue link" },
  { level: "warn", scope: "src", re: /\b(class|interface|type|function|const|def|struct|trait|fn)\s+(Abstract\w*|Base[A-Z]\w*|\w+(Manager|Factory|Helpers?|Utils?|Wrapper|Impl|Strategy|Builder|Adapter|Orchestrator|Coordinator))\b/, msg: "pattern-name abstraction — is there more than one implementation today?" },
];

const RULES = {
  javascript: [
    { level: "error", scope: "test", re: /\b(it|test|describe)\.only\s*\(/, msg: "focused test (.only) — remove it" },
    { level: "error", scope: "test", re: /\b(it|test|describe)\.(skip|todo)\s*\(|\bx(it|describe)\s*\(/, msg: "test disabled (.skip/.todo) — fix the code or the test instead" },
    { level: "error", scope: "any", re: /(eslint|oxlint)-disable(?!.*\s--\s+\S)/, msg: "lint suppression without `-- reason`" },
    { level: "error", scope: "any", re: /\/\*\s*(eslint|oxlint)-disable\s*\*\//, msg: "blanket lint suppression for the whole file" },
    { level: "error", scope: "src", re: /\bas\s+unknown\s+as\b/, msg: "double cast (as unknown as) — fix the types" },
    { level: "warn", scope: "any", re: /^\s*\/\/\s*(const|let|var|if|for|while|return|await|import|export|function|class)\b|^\s*\/\/.*[;{]\s*$/, msg: "looks like commented-out code" },
    { level: "warn", scope: "src", re: /^\s*(export\s+)?(default\s+)?(abstract\s+)?class\s+\w+/, msg: "new class — functions + plain data unless this owns state with a lifecycle" },
    { level: "warn", scope: "src", re: /\binterface\s+I[A-Z]\w*/, msg: "I-prefixed interface — usually a one-implementation abstraction" },
    { level: "warn", scope: "test", re: /\b(vi|jest)\.mock\(\s*["'`](\.{1,2}\/|@\/|src\/)/, msg: "mocks our own module — test through the real code, mock only process boundaries" },
    { level: "warn", scope: "test", re: /\b(it|test)\.fails\s*\(/, msg: "expected-failure test (.fails) — fine while tests come first; turn it into a plain test once the code exists" },
    { level: "warn", scope: "test", re: /toMatch(Inline)?Snapshot\(/, msg: "snapshot assertion — assert the behaviour that matters instead" },
  ],
  python: [
    { level: "error", scope: "test", re: /@pytest\.mark\.skip\b(?!if)|\bpytest\.skip\(/, msg: "test disabled (pytest skip) — fix the code or the test instead" },
    { level: "error", scope: "any", re: /#\s*noqa(?!:\s*[A-Z]+\d)/, msg: "blanket `# noqa` — name the rule (`# noqa: E501`) and say why" },
    { level: "error", scope: "any", re: /#\s*type:\s*ignore(?!\[)/, msg: "blanket `# type: ignore` — name the error code and fix the type if you can" },
    { level: "warn", scope: "any", re: /^\s*#\s*(def|class|import|from|return|if|for|while|print)\b/, msg: "looks like commented-out code" },
    { level: "warn", scope: "test", re: /\bpytest\.mark\.xfail\b/, msg: "expected-failure test (xfail) — fine while tests come first; remove it once the code exists" },
  ],
};

// Secrets: checked on every changed file (code, config, docs, SQL), not just source.
// The value is never printed. A line containing "slop-check: allow-secret" is downgraded to a
// warning, for obviously fake test values; the marker itself is visible to reviewers.
const SECRET_RULES = [
  { name: "Anthropic API key", re: /sk-ant-[A-Za-z0-9_-]{20,}/ },
  { name: "OpenAI API key", re: /\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{32,}/ },
  { name: "Stripe live key", re: /\b(?:sk|rk)_live_[A-Za-z0-9]{16,}/ },
  { name: "Paddle live key", re: /\bpdl_live_[A-Za-z0-9_]{16,}/ },
  { name: "AWS access key", re: /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/ },
  { name: "GitHub token", re: /\bgh[pousr]_[A-Za-z0-9]{36,}|\bgithub_pat_[A-Za-z0-9_]{50,}/ },
  { name: "Slack token", re: /\bxox[abposr]-[A-Za-z0-9-]{10,}/ },
  { name: "Supabase secret key", re: /\bsb_secret_[A-Za-z0-9_-]{20,}/ },
  { name: "private key", re: /-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----/ },
];
const JWT = /eyJ[A-Za-z0-9_-]{10,}\.(eyJ[A-Za-z0-9_-]{10,})\.[A-Za-z0-9_-]{10,}/g;
const SECRET_SKIP = /(^|\/)(pnpm-lock\.yaml|package-lock\.json|yarn\.lock|slop-check\.mjs)$/;
const ENV_FILE = /(^|\/)\.env(\.[\w-]+)?$/;

function jwtRole(payload) {
  try {
    return JSON.parse(Buffer.from(payload, "base64url").toString("utf8")).role;
  } catch {
    return undefined;
  }
}

function findSecret(text) {
  const rule = SECRET_RULES.find((r) => r.re.test(text));
  if (rule) return rule.name;
  for (const m of text.matchAll(JWT)) if (jwtRole(m[1]) === "service_role") return "Supabase service-role JWT";
  return null;
}

function checkSecrets(path, f, out) {
  if (SECRET_SKIP.test(path)) return;
  if (ENV_FILE.test(path) && !path.endsWith(".env.example") && f.status !== "D") {
    out.push({ level: "error", where: path, msg: "env file in the change — keep it out of git (only .env.example belongs there)" });
  }
  for (const { line, text } of f.added) {
    const name = findSecret(text);
    if (!name) continue;
    const allowed = text.includes("slop-check: allow-secret");
    out.push({
      level: allowed ? "warn" : "error",
      where: `${path}:${line}`,
      msg: allowed
        ? `${name} marked as allowed — make sure it's a fake value`
        : `possible ${name} — never commit real credentials; rotate it if it was real`,
    });
  }
}

function parseArgs(argv) {
  const args = { base: null, quiet: false, report: false, paths: [] };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--base") args.base = argv[++i];
    else if (argv[i] === "--quiet") args.quiet = true;
    else if (argv[i] === "--report") args.report = true;
    else args.paths.push(argv[i].replace(/^\.\//, ""));
  }
  return args;
}

function git(...args) {
  return execFileSync("git", args, { encoding: "utf8", maxBuffer: 64 * 1024 * 1024, stdio: ["ignore", "pipe", "ignore"] });
}

function tryGit(...args) {
  try {
    return git(...args).trim();
  } catch {
    return null;
  }
}

function resolveBase(requested) {
  const candidates = requested ? [requested] : ["origin/main", "main", "HEAD"];
  for (const ref of candidates) {
    if (!tryGit("rev-parse", "--verify", "--quiet", `${ref}^{commit}`)) continue;
    return { ref, sha: tryGit("merge-base", ref, "HEAD") ?? ref };
  }
  if (requested) throw new Error(`base ref not found: ${requested}`);
  // A repository without commits has nothing to compare against.
  return null;
}

const nonEmptyLines = (text) => text.split("\n").filter(Boolean);

// Returns Map<path, {status, added: [{line, text}], removed}>
function collectChanges(baseSha) {
  const files = new Map();
  const entry = (path, status) => {
    if (!files.has(path)) files.set(path, { status, added: [], removed: 0 });
    return files.get(path);
  };
  if (baseSha) {
    for (const row of nonEmptyLines(git("diff", "--name-status", "--no-renames", baseSha))) {
      const [status, path] = row.split("\t");
      entry(path, status[0]);
    }
    readHunks(git("diff", "--unified=0", "--no-color", "--no-renames", "--no-ext-diff", baseSha), entry);
  }
  for (const path of nonEmptyLines(git("ls-files", "--others", "--exclude-standard"))) {
    if (!existsSync(path)) continue;
    const f = entry(path, "A");
    f.status = "A";
    f.added = readFileSync(path, "utf8").split("\n").map((text, i) => ({ line: i + 1, text }));
  }
  return files;
}

// Record added lines (with their new line numbers) and a count of removed lines per file.
function readHunks(diff, entry) {
  const state = { current: null, lineNo: 0 };
  for (const raw of diff.split("\n")) readHunkLine(raw, state, entry);
}

function readHunkLine(raw, state, entry) {
  if (raw.startsWith("+++ ")) state.current = raw === "+++ /dev/null" ? null : entry(raw.slice(6), "M");
  else if (raw.startsWith("@@")) state.lineNo = Number(/\+(\d+)/.exec(raw)?.[1] ?? 0);
  else if (state.current && isAdded(raw)) state.current.added.push({ line: state.lineNo++, text: raw.slice(1) });
  else if (state.current && isRemoved(raw)) state.current.removed++;
}
const isAdded = (raw) => raw.startsWith("+") && !raw.startsWith("+++ ");
const isRemoved = (raw) => raw.startsWith("-") && !raw.startsWith("--- ");

// "test" or "src" for a source file in a known language; null for anything else.
function scopeOf(path) {
  const lang = languageOf(path);
  if (!lang) return null;
  return lang.test.test(path) ? "test" : "src";
}

function checkLines(path, f, out) {
  const scope = scopeOf(path);
  const rules = [...UNIVERSAL_RULES, ...(RULES[languageOf(path).name] ?? [])].filter((r) => r.scope === "any" || r.scope === scope);
  for (const { line, text } of f.added) {
    for (const rule of rules) if (rule.re.test(text)) out.push({ level: rule.level, where: `${path}:${line}`, msg: rule.msg });
  }
}

function count(lines, re) {
  return lines.reduce((n, { text }) => n + (text.match(re)?.length ?? 0), 0);
}

// Counts in the added lines of one source file; each is a smell only above its limit.
const DENSITY_RULES = {
  javascript: [
    { re: /\bas\s+(?!const\b)[A-Z]\w*/g, limit: LIMITS.casts, msg: (n) => `${n} type assertions added — the types are probably wrong upstream` },
    { re: /\?\.|\?\?\s*(\[\]|\{\}|""|''|0|null|undefined)|\|\|\s*(\[\]|\{\})/g, limit: LIMITS.defensive, msg: (n) => `${n} defensive ?./??/|| fallbacks added — make the types say what can be missing` },
    { re: /\bcatch\s*(\(|\{)/g, limit: LIMITS.catches, msg: (n) => `${n} try/catch blocks added — catch only where you can handle or translate` },
  ],
  python: [
    { re: /^\s*except\b/g, limit: LIMITS.catches, msg: (n) => `${n} try/except blocks added — catch only where you can handle or translate` },
  ],
};
const BARREL_LINE = /^\s*export\s+(\*|\{|type\s+\{)[^;]*from\s/;

function checkFile(path, f, out) {
  const code = f.added.filter(({ text }) => text.trim() !== "");
  const source = scopeOf(path) === "src";
  if (source && !GATE_CONFIGS.test(path)) checkDensity(path, code, out);
  if (source && f.status === "A") checkNewFile(path, code, out);
  if (f.status === "D" && scopeOf(path) === "test") out.push({ level: "warn", where: path, msg: "test file deleted — confirm the behaviour it covered is gone or covered elsewhere" });
  if (GATE_CONFIGS.test(path)) checkGateConfig(path, out);
}

function checkDensity(path, code, out) {
  for (const rule of DENSITY_RULES[languageOf(path).name] ?? []) {
    const n = count(code, rule.re);
    if (n > rule.limit) out.push({ level: "warn", where: path, msg: rule.msg(n) });
  }
}

function checkNewFile(path, code, out) {
  if (code.length === 0) return;
  if (/(^|\/)index\.[cm]?[jt]sx?$/.test(path) && code.every(({ text }) => BARREL_LINE.test(text))) {
    out.push({ level: "warn", where: path, msg: "new barrel file — import from the real module" });
  } else if (code.length < LIMITS.tinyFile) {
    out.push({ level: "warn", where: path, msg: `new ${code.length}-line file — if it has one caller, keep it next to the caller` });
  }
}

function checkGateConfig(path, out) {
  // One warning per skill folder, not per file inside it.
  const where = /^(.*\/)?\.claude\/skills\/[^/]+/.exec(path)?.[0] ?? path;
  if (!out.some((finding) => finding.where === where)) out.push({ level: "warn", where, msg: "quality-gate config changed — needs explicit human sign-off" });
}

function readPkg(text) {
  try {
    const pkg = JSON.parse(text);
    return { ...pkg.dependencies, ...pkg.devDependencies };
  } catch {
    return {};
  }
}

function checkDependencies(baseSha, out) {
  if (!existsSync("package.json")) return;
  const before = readPkg((baseSha && tryGit("show", `${baseSha}:package.json`)) || "{}");
  const after = readPkg(readFileSync("package.json", "utf8"));
  for (const name of Object.keys(after).filter((n) => !(n in before))) {
    out.push({ level: "warn", where: "package.json", msg: `new dependency ${name} — justify why existing deps/platform can't do it` });
  }
}

function checkDiffShape(files, out) {
  const relevant = [...files].filter(([p]) => scopeOf(p) && !GATE_CONFIGS.test(p));
  const srcAdded = relevant.filter(([p]) => scopeOf(p) === "src").reduce((n, [, f]) => n + f.added.length, 0);
  if (srcAdded > LIMITS.addedLines) out.push({ level: "warn", where: "diff", msg: `${srcAdded} non-test lines added — split into smaller changes?` });
  if (relevant.length > LIMITS.changedFiles) out.push({ level: "warn", where: "diff", msg: `${relevant.length} source files touched — is this one change?` });
  const srcTouched = relevant.some(([p, f]) => scopeOf(p) === "src" && f.added.length > 20);
  const testsTouched = relevant.some(([p]) => scopeOf(p) === "test");
  if (srcTouched && !testsTouched) out.push({ level: "warn", where: "diff", msg: "source changed with no test changes" });
}

function analyse(args, base) {
  const changes = collectChanges(base?.sha);
  const all = args.paths.length ? new Map([...changes].filter(([p]) => args.paths.includes(p))) : changes;
  const findings = [];
  for (const [path, f] of all) checkSecrets(path, f, findings);
  const files = new Map([...all].filter(([p]) => !IGNORE.test(p)));
  for (const [path, f] of files) {
    if (scopeOf(path) && !/(^|\/)(slop-check|languages)\.mjs$/.test(path)) checkLines(path, f, findings);
    checkFile(path, f, findings);
  }
  if (!args.paths.length || args.paths.includes("package.json")) checkDependencies(base?.sha, findings);
  checkDiffShape(files, findings);
  return { files, findings };
}

function printSection(title, list) {
  console.log(title);
  for (const f of list) console.log(`  ${f.where}  ${f.msg}`);
}

function report(args, base, { files, findings }) {
  const errors = findings.filter((f) => f.level === "error");
  const warnings = findings.filter((f) => f.level === "warn");
  const added = [...files.values()].reduce((n, f) => n + f.added.length, 0);
  const removed = [...files.values()].reduce((n, f) => n + f.removed, 0);
  if (!args.quiet || errors.length) {
    console.log(`slop-check vs ${base ? `${base.ref} (${base.sha.slice(0, 8)})` : "empty repo"}: ${files.size} files, +${added}/-${removed}`);
  }
  if (errors.length) printSection("ERRORS", errors);
  if (!args.quiet && warnings.length) printSection("WARNINGS", warnings);
  if (!args.quiet && !findings.length) console.log("  clean");
  return errors.length;
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  if (tryGit("rev-parse", "--git-dir") === null) {
    console.log("slop-check: not a git repository, nothing to compare");
    process.exit(0);
  }
  const base = resolveBase(args.base);
  const errors = report(args, base, analyse(args, base));
  process.exit(errors && !args.report ? 1 : 0);
}

main();
