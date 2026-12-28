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

export function isMacOSPath(filePath) {
  const path = normalizePath(filePath);
  if (
    path.startsWith("PinGlide/") ||
    path.startsWith("Tests/") ||
    path.startsWith("Config/") ||
    path.startsWith("scripts/core/") ||
    path.startsWith("scripts/quality/") ||
    path.startsWith("scripts/release/") ||
    path.startsWith(".github/actions/")
  ) {
    return true;
  }
  if (
    path === "project.yml" ||
    path === "core.lock.json" ||
    path === ".swift-format" ||
    path === ".swiftlint.yml" ||
    path === ".github/workflows/ci.yml" ||
    path === ".github/workflows/auto-release-pr.yml" ||
    path === ".github/workflows/development-packaging.yml" ||
    path === ".github/workflows/production-release.yml"
  ) {
    return true;
  }
  return path.startsWith("packaging/macos/") && !path.endsWith(".md");
}

export function isPackagingPath(filePath) {
  const path = normalizePath(filePath);
  if (
    path.startsWith("packaging/macos/") ||
    path.startsWith("Config/") ||
    path.startsWith("PinGlide/Resources/") ||
    path.startsWith("scripts/core/") ||
    path.startsWith("scripts/release/") ||
    path.startsWith(".github/workflows/")
  ) {
    return true;
  }
  return path === "project.yml" || path === "core.lock.json";
}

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
