import { appendFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { requireOptionValue } from "./options.mjs";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const CATEGORIES = ["macos"];
const CLI_CATEGORIES = ["macos", "packaging"];

const ZERO_SHA = /^0{40}$/;

function normalizePath(filePath) {
  return filePath.split("\\").join("/").replace(/^\.\//, "");
}

export function failOpenClassification() {
  return { macos: true };
}

export function parseNulPaths(output) {
  if (!output) return [];
  return output.split("\0").filter((entry) => entry.length > 0);
}

const MACOS_PREFIXES = [
  "PinGlide/",
  "Tests/",
  "Config/",
  "scripts/core/",
  "scripts/quality/",
  ".github/actions/",
];
const MACOS_FILES = new Set([
  "project.yml",
  "core.lock.json",
  ".swift-format",
  ".swiftlint.yml",
  ".github/workflows/ci.yml",
  ".github/workflows/development-packaging.yml",
  ".github/workflows/production-release.yml",
]);
const PACKAGING_PREFIXES = [
  "Config/",
  "PinGlide/Resources/",
  "scripts/core/",
  "scripts/quality/",
  ".github/actions/",
];
const PACKAGING_FILES = new Set([
  "project.yml",
  "core.lock.json",
  ".github/workflows/ci.yml",
  ".github/workflows/development-packaging.yml",
  ".github/workflows/production-release.yml",
]);

function matchesPathSet(path, prefixes, files) {
  return prefixes.some((prefix) => path.startsWith(prefix)) || files.has(path);
}

function pathClassifier(prefixes, files) {
  return (filePath) => {
    const path = normalizePath(filePath);
    if (path.startsWith("packaging/macos/")) return !path.endsWith(".md");
    return matchesPathSet(path, prefixes, files);
  };
}

export const isMacOSPath = pathClassifier(MACOS_PREFIXES, MACOS_FILES);
export const isPackagingPath = pathClassifier(PACKAGING_PREFIXES, PACKAGING_FILES);

const CATEGORY_RULES = {
  macos: { predicate: isMacOSPath, failOpen: failOpenClassification },
  packaging: { predicate: isPackagingPath, failOpen: () => ({ packaging: true }) },
};

export function classifyChanges(paths, category = "macos") {
  const rule = CATEGORY_RULES[category];
  if (!rule) throw new Error(`Unknown category: ${category}`);
  return { [category]: paths.some((rawPath) => rule.predicate(rawPath)) };
}

export function formatClassification(classification) {
  return `${CATEGORIES.map((key) => `${key}=${classification[key] ? "true" : "false"}`).join("\n")}\n`;
}

function defaultRunGit(args, cwd) {
  const result = spawnSync("git", args, {
    cwd,
    encoding: "utf8",
    maxBuffer: 32 * 1024 * 1024,
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    const detail = (result.stderr || result.stdout || "").trim();
    throw new Error(`git ${args.join(" ")} failed (${result.status})${detail ? `: ${detail}` : ""}`);
  }
  return result.stdout ?? "";
}

export function detectChanges({
  baseSha,
  headSha,
  cwd = DEFAULT_ROOT,
  runGit = defaultRunGit,
  onFallback = null,
  category = "macos",
} = {}) {
  const rule = CATEGORY_RULES[category];
  if (!rule) throw new Error(`Unknown category: ${category}`);
  const base = typeof baseSha === "string" ? baseSha.trim() : "";
  const head = typeof headSha === "string" ? headSha.trim() : "";
  if (!base || !head || ZERO_SHA.test(head)) {
    const reason = "Missing or zero head/base SHA; failing open for all categories.";
    if (onFallback) onFallback(reason);
    return { ...rule.failOpen(), failOpen: true, reason, paths: [] };
  }

  try {
    const gitArgs = ZERO_SHA.test(base)
      ? ["ls-tree", "-r", "--name-only", "-z", head]
      : ["diff", "--no-renames", "--name-only", "-z", base, head];
    const output = runGit(gitArgs, cwd);
    const paths = parseNulPaths(output);
    return { ...classifyChanges(paths, category), failOpen: false, reason: null, paths };
  } catch (error) {
    const reason = `Git path classification failed (${error.message}); failing open for all categories.`;
    if (onFallback) onFallback(reason);
    return { ...rule.failOpen(), failOpen: true, reason, paths: [] };
  }
}

const VALUE_OPTIONS = {
  base: { key: "baseSha", allowEmpty: true },
  head: { key: "headSha", allowEmpty: true },
  root: { key: "cwd", transform: resolve },
  "github-output": { key: "githubOutput" },
  category: { key: "category" },
};

export function parseCliArgs(argv) {
  const parsed = {
    baseSha: null,
    headSha: null,
    cwd: DEFAULT_ROOT,
    githubOutput: null,
    category: "macos",
  };
  const positional = [];
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (!arg.startsWith("-")) {
      positional.push(arg);
      continue;
    }
    const spec = arg.startsWith("--") ? VALUE_OPTIONS[arg.slice(2)] : null;
    if (!spec) throw new Error(`Unknown option: ${arg}`);
    const value = requireOptionValue(argv, index, arg, { allowEmpty: Boolean(spec.allowEmpty) });
    parsed[spec.key] = spec.transform ? spec.transform(value) : value;
    index += 1;
  }
  if (!CLI_CATEGORIES.includes(parsed.category)) {
    throw new Error(`Unknown category: ${parsed.category}`);
  }
  if (parsed.baseSha === null && positional.length >= 1) parsed.baseSha = positional[0];
  if (parsed.headSha === null && positional.length >= 2) parsed.headSha = positional[1];
  return parsed;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    const result = detectChanges({
      baseSha: args.baseSha,
      headSha: args.headSha,
      cwd: args.cwd,
      category: args.category,
      onFallback: (reason) => console.error(`warning: ${reason}`),
    });
    const output =
      args.category === "macos"
        ? formatClassification(result)
        : `${args.category}=${result[args.category] ? "true" : "false"}\n`;
    if (args.githubOutput) {
      appendFileSync(args.githubOutput, output);
    }
    process.stdout.write(output);
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
