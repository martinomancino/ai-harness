// The languages the harness's scripts recognise: which files are source, and which of those are
// tests. slop-check adds rules for each language by name; probe uses it to scope its replay.
// Adding a language here, and an adapter in ../adapters, is how the harness learns a new stack
// (docs/adapters.md).
export const LANGUAGES = [
  {
    name: "javascript",
    source: /\.(ts|tsx|mts|cts|js|jsx|mjs|cjs)$/,
    test: /\.(test|spec)\.[cm]?[jt]sx?$/,
  },
  {
    name: "python",
    source: /\.py$/,
    test: /(^|\/)(test_[^/]+|[^/]+_test)\.py$|(^|\/)conftest\.py$/,
  },
];

export const languageOf = (path) => LANGUAGES.find((l) => l.source.test(path));
export const isTest = (path) => Boolean(languageOf(path)?.test.test(path));
