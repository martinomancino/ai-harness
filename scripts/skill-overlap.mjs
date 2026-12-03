#!/usr/bin/env node
// Finds skills whose descriptions compete for the same requests.
//
//   node scripts/skill-overlap.mjs [skills-dir ...] [--top N] [--max SCORE] [--allow FILE]
//
// Claude picks a skill by matching the request against every skill's name and description. When
// two descriptions use the same words, which one runs is a coin toss. This scores every pair of
// model-invocable skills (ones with `disable-model-invocation: true` never compete) by the cosine
// similarity of their TF-IDF vectors, the same lexical approximation addyosmani/agent-skills runs
// in CI. It can't judge meaning, but it catches the common bug: two descriptions sharing vocabulary.
//
// Prints the top N pairs (default 10). With --max, exits 1 if a pair scores above it and isn't
// listed in the allow file (tab-separated: skill, skill, reason). Default dir: ~/.claude/skills.
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const STOP = new Set(
  ("a an and any are as at be before by can do does for from has have how i if in into is it its " +
    "me my no not of on or so that the their them then there these they this to use used user uses " +
    "using want wants what when where which while who will with without you your skill skills")
    .split(" "),
);

export function parseSkill(text) {
  const fm = /^---\n([\s\S]*?)\n---/.exec(text);
  if (!fm) return null;
  const lines = fm[1].split("\n");
  const field = (key) => {
    const i = lines.findIndex((l) => l.startsWith(`${key}:`));
    if (i < 0) return "";
    const inline = lines[i].slice(key.length + 1).trim();
    if (!/^[|>][-+]?$/.test(inline)) return inline.replace(/^["']|["']$/g, "");
    const block = [];
    for (const l of lines.slice(i + 1)) {
      if (!/^\s/.test(l)) break;
      block.push(l.trim());
    }
    return block.join(" ");
  };
  return {
    name: field("name"),
    description: field("description"),
    userOnly: field("disable-model-invocation") === "true",
  };
}

const stem = (w) => w.replace(/(ing|ed|es|s)$/, "").replace(/(.)\1$/, "$1");

export function terms(text) {
  return text
    .toLowerCase()
    .split(/[^a-z0-9]+/)
    .filter((w) => w.length > 2 && !STOP.has(w))
    .map(stem);
}

function vectors(skills) {
  const df = new Map();
  const tf = skills.map((s) => {
    const counts = new Map();
    for (const t of terms(`${s.name.replace(/-/g, " ")} ${s.description}`)) {
      counts.set(t, (counts.get(t) ?? 0) + 1);
    }
    for (const t of counts.keys()) df.set(t, (df.get(t) ?? 0) + 1);
    return counts;
  });
  return tf.map((counts) => {
    const v = new Map();
    for (const [t, n] of counts) v.set(t, n * (1 + Math.log((1 + skills.length) / (1 + df.get(t)))));
    return v;
  });
}

const norm = (v) => Math.sqrt([...v.values()].reduce((s, x) => s + x * x, 0));

function cosine(a, b) {
  let dot = 0;
  for (const [t, x] of a) dot += x * (b.get(t) ?? 0);
  return dot / (norm(a) * norm(b) || 1);
}

const pairKey = (a, b) => [a, b].toSorted().join("|");

export function overlaps(skills) {
  const vs = vectors(skills);
  const pairs = [];
  for (let i = 0; i < skills.length; i++) {
    for (let j = i + 1; j < skills.length; j++) {
      pairs.push({ a: skills[i].name, b: skills[j].name, score: cosine(vs[i], vs[j]) });
    }
  }
  return pairs.toSorted((x, y) => y.score - x.score);
}

function load(dirs) {
  const skills = [];
  for (const dir of dirs) {
    for (const entry of existsSync(dir) ? readdirSync(dir) : []) {
      const file = join(dir, entry, "SKILL.md");
      const skill = existsSync(file) && parseSkill(readFileSync(file, "utf8"));
      if (skill && skill.name && !skill.userOnly) skills.push(skill);
    }
  }
  return skills;
}

function allowed(file) {
  if (!file) return new Set();
  return new Set(
    readFileSync(file, "utf8")
      .split("\n")
      .filter((l) => l && !l.startsWith("#"))
      .map((l) => pairKey(...l.split("\t"))),
  );
}

function parseArgs(argv) {
  const opt = { top: 10, max: Infinity, allow: "", dirs: [] };
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i];
    if (flag === "--top") opt.top = Number(argv[++i]);
    else if (flag === "--max") opt.max = Number(argv[++i]);
    else if (flag === "--allow") opt.allow = argv[++i];
    else opt.dirs.push(flag);
  }
  if (opt.dirs.length === 0) {
    opt.dirs.push(join(process.env.CLAUDE_CONFIG_DIR ?? join(homedir(), ".claude"), "skills"));
  }
  return opt;
}

function main(argv) {
  const opt = parseArgs(argv);
  const skills = load(opt.dirs);
  const ok = allowed(opt.allow);
  const competing = (p) => p.score > opt.max && !ok.has(pairKey(p.a, p.b));
  const pairs = overlaps(skills);
  console.log(`${skills.length} skills Claude can pick on its own; closest pairs:`);
  for (const p of pairs.slice(0, opt.top)) {
    const mark = p.score > opt.max ? (competing(p) ? "  <- competes" : "  (allowed)") : "";
    console.log(`  ${p.score.toFixed(2)}  ${p.a} / ${p.b}${mark}`);
  }
  return pairs.some(competing) ? 1 : 0;
}

if (import.meta.url === `file://${process.argv[1]}`) process.exit(main(process.argv.slice(2)));
