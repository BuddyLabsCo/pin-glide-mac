import { spawnSync } from "node:child_process";
import { appendFileSync, existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { basename, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { DEFAULT_LOCKFILE, loadToolsLock } from "./install-tools.mjs";
import { requireOptionValue } from "./options.mjs";

export function parseXcodeVersion(plistText) {
  const match =
    /<key>CFBundleShortVersionString<\/key>\s*<string>([^<]+)<\/string>/.exec(plistText) ??
    /<key>CFBundleVersion<\/key>\s*<string>([^<]+)<\/string>/.exec(plistText);
  if (!match) return null;
  const version = match[1].trim();
  return /^\d+(?:\.\d+)*$/.test(version) ? version : null;
}

export function majorVersion(version) {
  const match = /^(\d+)(?:\.|$)/.exec(String(version ?? ""));
  return match ? Number.parseInt(match[1], 10) : null;
}

export function compareVersions(left, right) {
  const a = String(left).split(".").map((part) => Number.parseInt(part, 10));
  const b = String(right).split(".").map((part) => Number.parseInt(part, 10));
  const length = Math.max(a.length, b.length);
  for (let index = 0; index < length; index += 1) {
    const av = a[index] ?? 0;
    const bv = b[index] ?? 0;
    if (av !== bv) return av > bv ? 1 : -1;
  }
  return 0;
}

export function readXcodeVersion(appPath) {
  for (const relative of ["Contents/version.plist", "Contents/Info.plist"]) {
    const candidate = join(appPath, relative);
    if (!existsSync(candidate)) continue;
    const version = parseXcodeVersion(readFileSync(candidate, "utf8"));
    if (version) return version;
  }
  return null;
}

export function resolveSelectedDeveloperDir(developerDir) {
  if (!developerDir) return null;
  const resolved = resolve(developerDir);
  const appPath = resolve(resolved, "..", "..");
  if (!/^Xcode.*\.app$/i.test(basename(appPath))) return null;
  const version = readXcodeVersion(appPath);
  if (!version) return null;
  return {
    name: basename(appPath),
    appPath,
    developerDir: resolved,
    version,
  };
}

export function discoverXcodes({
  applicationsDir = "/Applications",
  selectedDeveloperDir = null,
} = {}) {
  const xcodes = [];
  const seen = new Set();
  if (existsSync(applicationsDir)) {
    for (const entry of readdirSync(applicationsDir, { withFileTypes: true })) {
      if (!/^Xcode.*\.app$/i.test(entry.name)) continue;
      const appPath = join(applicationsDir, entry.name);
      let stat;
      try {
        stat = statSync(appPath);
      } catch {
        continue;
      }
      if (!stat.isDirectory()) continue;
      const version = readXcodeVersion(appPath);
      if (!version) continue;
      seen.add(appPath);
      xcodes.push({
        name: entry.name,
        appPath,
        developerDir: join(appPath, "Contents", "Developer"),
        version,
      });
    }
  }
  const selected = resolveSelectedDeveloperDir(selectedDeveloperDir);
  if (selected && !seen.has(selected.appPath)) {
    xcodes.push(selected);
  }
  return xcodes.sort(
    (left, right) => compareVersions(right.version, left.version) || left.name.localeCompare(right.name),
  );
}

function queryXcodeSelect(env = process.env) {
  const result = spawnSync("xcode-select", ["-p"], {
    encoding: "utf8",
    env,
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error || result.status !== 0) return null;
  const value = (result.stdout ?? "").trim();
  return value || null;
}

export function selectXcode({
  candidates,
  strict = false,
  requiredMajor = 26,
  log = () => {},
} = {}) {
  const valid = (candidates ?? []).filter((candidate) => majorVersion(candidate.version) !== null);
  if (valid.length === 0) {
    throw new Error("No installed Xcode applications were found in /Applications.");
  }

  const exact = valid.filter((candidate) => majorVersion(candidate.version) === requiredMajor);
  const sortedExact = [...exact].sort((left, right) => compareVersions(right.version, left.version));

  if (strict) {
    if (sortedExact.length === 0) {
      const installed = valid.map((candidate) => `${candidate.name} ${candidate.version}`).join(", ");
      throw new Error(
        `Xcode ${requiredMajor}.x is required in strict/CI mode but was not found (installed: ${installed}). Install Xcode ${requiredMajor}.x and re-run select-xcode.mjs.`,
      );
    }
    return { ...sortedExact[0], strict, requiredMajor };
  }

  if (sortedExact.length > 0) {
    return { ...sortedExact[0], strict, requiredMajor };
  }

  const newer = valid
    .filter((candidate) => majorVersion(candidate.version) >= requiredMajor)
    .sort((left, right) => compareVersions(right.version, left.version));
  if (newer.length === 0) {
    const installed = valid.map((candidate) => `${candidate.name} ${candidate.version}`).join(", ");
    throw new Error(
      `Xcode ${requiredMajor} or newer is required but only older versions were found (installed: ${installed}).`,
    );
  }
  const selected = newer[0];
  log(
    `Using Xcode ${selected.version} (${selected.name}); required minimum major version is ${requiredMajor}. Install Xcode ${requiredMajor}.x to match CI exactly.`,
  );
  return { ...selected, strict, requiredMajor };
}

export function parseCliArgs(argv, env = process.env) {
  const parsed = {
    strict: env.CI === "true",
    applicationsDir: "/Applications",
    lockfilePath: DEFAULT_LOCKFILE,
    githubEnv: env.GITHUB_ENV || null,
    useXcodeSelect: true,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--strict") {
      parsed.strict = true;
    } else if (arg === "--no-xcode-select") {
      parsed.useXcodeSelect = false;
    } else if (arg === "--applications-dir") {
      parsed.applicationsDir = resolve(requireOptionValue(argv, index, "--applications-dir"));
      index += 1;
    } else if (arg === "--lockfile") {
      parsed.lockfilePath = resolve(requireOptionValue(argv, index, "--lockfile"));
      index += 1;
    } else if (arg === "--github-env") {
      parsed.githubEnv = resolve(requireOptionValue(argv, index, "--github-env"));
      index += 1;
    } else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }
  return parsed;
}

function main(argv = process.argv.slice(2), env = process.env) {
  const args = parseCliArgs(argv, env);
  const lock = loadToolsLock(args.lockfilePath);
  const candidates = discoverXcodes({
    applicationsDir: args.applicationsDir,
    selectedDeveloperDir: args.useXcodeSelect ? queryXcodeSelect(env) : null,
  });
  const selected = selectXcode({
    candidates,
    strict: args.strict || env.CI === "true",
    requiredMajor: lock.required_xcode_major,
    log: (message) => console.error(message),
  });
  const line = `DEVELOPER_DIR=${selected.developerDir}`;
  if (args.githubEnv) {
    appendFileSync(args.githubEnv, `${line}\n`, "utf8");
  }
  console.log(line);
  return selected;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    main();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
