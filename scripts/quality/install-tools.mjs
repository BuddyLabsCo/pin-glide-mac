import { spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import {
  appendFileSync,
  chmodSync,
  copyFileSync,
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { requireOptionValue } from "./options.mjs";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const DEFAULT_BIN_DIR = join(DEFAULT_ROOT, "target", "quality-tools", "bin");
export const DEFAULT_LOCKFILE = fileURLToPath(new URL("./tools.lock.json", import.meta.url));

export const REQUIRED_TOOLS = ["xcodegen", "swiftlint"];
export const REQUIRED_TARGETS = ["darwin-arm64"];

const SHA256_PATTERN = /^[0-9a-f]{64}$/;

export function resolveBinDir(env = process.env) {
  return env.QUALITY_TOOLS_BIN_DIR ? resolve(env.QUALITY_TOOLS_BIN_DIR) : DEFAULT_BIN_DIR;
}

function isSafeFilename(name) {
  return (
    typeof name === "string" &&
    name.trim().length > 0 &&
    name === name.trim() &&
    name !== "." &&
    name !== ".." &&
    !name.includes("/") &&
    !name.includes("\\") &&
    basename(name) === name
  );
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

export function loadToolsLock(lockfilePath = DEFAULT_LOCKFILE) {
  const raw = readFileSync(lockfilePath, "utf8");
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch (error) {
    throw new Error(`Invalid JSON in ${lockfilePath}: ${error.message}`);
  }
  validateToolsLock(parsed, lockfilePath);
  return parsed;
}

export function validateToolsLock(lock, label = DEFAULT_LOCKFILE) {
  if (!isPlainObject(lock)) {
    throw new Error(`Expected JSON object in ${label}`);
  }
  if (lock.schema_version !== 1) {
    throw new Error(`Unsupported schema_version "${String(lock.schema_version)}" in ${label} (expected 1)`);
  }
  if (!Number.isSafeInteger(lock.required_xcode_major) || lock.required_xcode_major < 1) {
    throw new Error(`Missing or invalid required_xcode_major in ${label}`);
  }
  if (!isPlainObject(lock.tools)) {
    throw new Error(`Missing tools map in ${label}`);
  }
  for (const toolName of REQUIRED_TOOLS) {
    if (!isPlainObject(lock.tools[toolName])) {
      throw new Error(`Missing tools["${toolName}"] in ${label}`);
    }
  }
  for (const [toolName, tool] of Object.entries(lock.tools)) {
    if (!isPlainObject(tool)) {
      throw new Error(`Invalid entry for tools["${toolName}"] in ${label}`);
    }
    if (typeof tool.version !== "string" || !tool.version.trim()) {
      throw new Error(`Missing tools["${toolName}"].version in ${label}`);
    }
    if (typeof tool.repository !== "string" || !tool.repository.trim()) {
      throw new Error(`Missing tools["${toolName}"].repository in ${label}`);
    }
    if (typeof tool.tag !== "string" || !tool.tag.trim()) {
      throw new Error(`Missing tools["${toolName}"].tag in ${label}`);
    }
    if (!isPlainObject(tool.targets)) {
      throw new Error(`Missing tools["${toolName}"].targets in ${label}`);
    }
    for (const requiredTarget of REQUIRED_TARGETS) {
      if (!isPlainObject(tool.targets[requiredTarget])) {
        throw new Error(`Missing tools["${toolName}"].targets["${requiredTarget}"] in ${label}`);
      }
    }
    for (const [targetKey, entry] of Object.entries(tool.targets)) {
      const prefix = `tools["${toolName}"].targets["${targetKey}"]`;
      if (!isPlainObject(entry)) {
        throw new Error(`Invalid entry for ${prefix} in ${label}`);
      }
      const [expectedPlatform, expectedArch] = targetKey.split("-");
      if (entry.platform !== expectedPlatform) {
        throw new Error(`Mismatched platform for ${prefix} in ${label} (expected "${expectedPlatform}")`);
      }
      if (entry.arch !== expectedArch) {
        throw new Error(`Mismatched arch for ${prefix} in ${label} (expected "${expectedArch}")`);
      }
      if (typeof entry.triple !== "string" || !entry.triple.trim()) {
        throw new Error(`Missing triple for ${prefix} in ${label}`);
      }
      if (!isSafeFilename(entry.asset)) {
        throw new Error(`Invalid asset filename for ${prefix} in ${label}`);
      }
      if (typeof entry.url !== "string" || !entry.url.startsWith("https://")) {
        throw new Error(`Invalid URL for ${prefix} in ${label}`);
      }
      if (!isSafeFilename(entry.executable)) {
        throw new Error(`Invalid executable for ${prefix} in ${label}`);
      }
      if (typeof entry.sha256 !== "string" || !SHA256_PATTERN.test(entry.sha256.toLowerCase())) {
        throw new Error(`Invalid SHA-256 digest for ${prefix} in ${label}`);
      }
    }
  }
  return lock;
}

export function resolveToolTarget(
  lock,
  toolName,
  { platform = process.platform, arch = process.arch } = {},
) {
  const tool = lock?.tools?.[toolName];
  if (!isPlainObject(tool)) {
    throw new Error(`Unknown quality tool: ${toolName}`);
  }
  const key = `${platform}-${arch}`;
  const target = tool.targets?.[key];
  if (!isPlainObject(target)) {
    const supported = Object.keys(tool.targets ?? {}).sort().join(", ");
    throw new Error(
      `Unsupported host platform/arch "${key}" for ${toolName} (supported: ${supported})`,
    );
  }
  return {
    toolName,
    version: tool.version,
    repository: tool.repository,
    tag: tool.tag,
    key,
    ...target,
  };
}

export function sha256Hex(buffer) {
  return createHash("sha256").update(buffer).digest("hex");
}

export function verifySha256(buffer, expectedHex, label = "download") {
  const expected = String(expectedHex ?? "").toLowerCase();
  if (!SHA256_PATTERN.test(expected)) {
    throw new Error(`Invalid expected SHA-256 digest for ${label}: ${expectedHex}`);
  }
  const actual = sha256Hex(buffer);
  if (actual !== expected) {
    throw new Error(`SHA-256 mismatch for ${label}: expected ${expected}, got ${actual}`);
  }
  return actual;
}

async function downloadAsset(url, { fetchImpl = globalThis.fetch } = {}) {
  const response = await fetchImpl(url, { signal: AbortSignal.timeout(120_000) });
  if (!response.ok) {
    throw new Error(`Failed to download ${url}: HTTP ${response.status}`);
  }
  return Buffer.from(await response.arrayBuffer());
}

export function extractArchive({ archivePath, extractDir, asset }) {
  const isTarGz = asset.endsWith(".tar.gz") || asset.endsWith(".tgz");
  const command = isTarGz ? "tar" : "unzip";
  const args = isTarGz
    ? ["-xzf", archivePath, "-C", extractDir]
    : ["-q", archivePath, "-d", extractDir];
  const result = spawnSync(command, args, {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    const detail = [result.stderr, result.stdout].filter(Boolean).join("\n").trim();
    throw new Error(`${asset}: ${command} exited with ${result.status}${detail ? `: ${detail}` : ""}`);
  }
}

function findExtractedExecutables(rootDir, executableName) {
  const matches = [];
  const stack = [rootDir];
  while (stack.length > 0) {
    const current = stack.pop();
    for (const entry of readdirSync(current, { withFileTypes: true })) {
      const fullPath = join(current, entry.name);
      if (entry.isDirectory()) {
        stack.push(fullPath);
      } else if (entry.isFile() && entry.name === executableName) {
        matches.push(fullPath);
      }
    }
  }
  return matches;
}

function markerFilename(toolName) {
  return `.${toolName}.installed.json`;
}

function collectRelativeFiles(rootDir, prefix = "", results = []) {
  for (const entry of readdirSync(rootDir, { withFileTypes: true })) {
    const relative = prefix ? `${prefix}/${entry.name}` : entry.name;
    const fullPath = join(rootDir, entry.name);
    if (entry.isDirectory()) {
      collectRelativeFiles(fullPath, relative, results);
    } else if (entry.isFile()) {
      results.push({ relative, fullPath });
    }
  }
  return results;
}

function hashShareTree(sourceShareDir) {
  const files = {};
  for (const { relative, fullPath } of collectRelativeFiles(sourceShareDir)) {
    files[relative] = sha256Hex(readFileSync(fullPath));
  }
  return files;
}

function isToolAlreadyInstalled(binDir, target) {
  const executablePath = join(binDir, target.executable);
  const markerPath = join(binDir, markerFilename(target.toolName));
  if (!existsSync(executablePath) || !existsSync(markerPath)) {
    return false;
  }
  try {
    const marker = JSON.parse(readFileSync(markerPath, "utf8"));
    if (
      marker.tool !== target.toolName ||
      marker.version !== target.version ||
      marker.tag !== target.tag ||
      marker.target !== target.key ||
      marker.sha256 !== target.sha256.toLowerCase()
    ) {
      return false;
    }
    if (
      typeof marker.executableSha256 !== "string" ||
      sha256Hex(readFileSync(executablePath)) !== marker.executableSha256
    ) {
      return false;
    }
    if (!marker.shareFiles || typeof marker.shareFiles !== "object" || Array.isArray(marker.shareFiles)) {
      return false;
    }
    const shareRoot = join(dirname(resolve(binDir)), "share");
    for (const [relative, expectedDigest] of Object.entries(marker.shareFiles)) {
      const fullPath = join(shareRoot, ...relative.split("/"));
      if (!existsSync(fullPath) || sha256Hex(readFileSync(fullPath)) !== expectedDigest) {
        return false;
      }
    }
    return true;
  } catch {
    return false;
  }
}

export function appendGithubPath(githubPathFile, directory) {
  if (!githubPathFile) return false;
  const resolvedDir = resolve(directory);
  if (existsSync(githubPathFile)) {
    const existing = readFileSync(githubPathFile, "utf8")
      .split(/\r?\n/)
      .map((line) => line.trim());
    if (existing.includes(resolvedDir)) {
      return false;
    }
  }
  appendFileSync(githubPathFile, `${resolvedDir}\n`, "utf8");
  return true;
}

function replacePathFromStaging(stagePath, destinationPath) {
  const suffix = `${process.pid}-${randomBytes(6).toString("hex")}`;
  const backupPath = `${destinationPath}.backup-${suffix}`;
  const hadExisting = existsSync(destinationPath);
  if (hadExisting) renameSync(destinationPath, backupPath);
  try {
    renameSync(stagePath, destinationPath);
  } catch (error) {
    if (hadExisting && existsSync(backupPath)) renameSync(backupPath, destinationPath);
    throw error;
  }
  if (hadExisting) rmSync(backupPath, { recursive: true, force: true });
}

function copyAdjacentShareFiles(extractedExecutablePath, binDir) {
  const sourceShare = join(dirname(dirname(extractedExecutablePath)), "share");
  if (!existsSync(sourceShare)) return {};
  const destinationShare = join(dirname(resolve(binDir)), "share");
  mkdirSync(destinationShare, { recursive: true });
  const suffix = `${process.pid}-${randomBytes(6).toString("hex")}`;
  for (const entry of readdirSync(sourceShare, { withFileTypes: true })) {
    const source = join(sourceShare, entry.name);
    const destination = join(destinationShare, entry.name);
    const staged = join(destinationShare, `.${entry.name}.tmp-${suffix}`);
    try {
      cpSync(source, staged, { recursive: true });
      replacePathFromStaging(staged, destination);
    } finally {
      rmSync(staged, { recursive: true, force: true });
    }
  }
  return { shareFiles: hashShareTree(sourceShare) };
}

export async function installTool({
  toolName,
  lock = loadToolsLock(),
  platform = process.platform,
  arch = process.arch,
  binDir = resolveBinDir(),
  githubPath = process.env.GITHUB_PATH || null,
  fetchImpl = globalThis.fetch,
  extract = extractArchive,
  tmpBase = tmpdir(),
} = {}) {
  validateToolsLock(lock);
  const target = resolveToolTarget(lock, toolName, { platform, arch });
  const resolvedBinDir = resolve(binDir);
  const executablePath = join(resolvedBinDir, target.executable);

  if (isToolAlreadyInstalled(resolvedBinDir, target)) {
    appendGithubPath(githubPath, resolvedBinDir);
    return {
      tool: toolName,
      installed: false,
      reused: true,
      target: target.key,
      version: target.version,
      tag: target.tag,
      binDir: resolvedBinDir,
      executablePath,
    };
  }

  const archiveBytes = await downloadAsset(target.url, { fetchImpl });
  verifySha256(archiveBytes, target.sha256, target.asset);

  const stageDir = mkdtempSync(join(tmpBase, `quality-${toolName}-`));
  try {
    const archivePath = join(stageDir, basename(target.asset));
    const extractDir = join(stageDir, "extract");
    mkdirSync(extractDir, { recursive: true });
    writeFileSync(archivePath, archiveBytes);

    extract({ archivePath, extractDir, asset: target.asset, target });

    const matches = findExtractedExecutables(extractDir, target.executable);
    if (matches.length !== 1) {
      throw new Error(
        `${target.asset}: expected exactly one ${target.executable}, found ${matches.length}`,
      );
    }

    mkdirSync(resolvedBinDir, { recursive: true });
    const { shareFiles = {} } = copyAdjacentShareFiles(matches[0], resolvedBinDir);
    const executableSha256 = sha256Hex(readFileSync(matches[0]));
    const suffix = `${process.pid}-${randomBytes(6).toString("hex")}`;
    const stagedExecutable = join(resolvedBinDir, `.${target.executable}.tmp-${suffix}`);
    try {
      copyFileSync(matches[0], stagedExecutable);
      if (platform !== "win32") {
        chmodSync(stagedExecutable, 0o755);
      }
      replacePathFromStaging(stagedExecutable, executablePath);
    } finally {
      rmSync(stagedExecutable, { force: true });
    }
    const markerPath = join(resolvedBinDir, markerFilename(toolName));
    const stagedMarker = join(resolvedBinDir, `.${markerFilename(toolName)}.tmp-${suffix}`);
    try {
      writeFileSync(
        stagedMarker,
        `${JSON.stringify(
          {
            tool: toolName,
            version: target.version,
            tag: target.tag,
            target: target.key,
            asset: target.asset,
            sha256: target.sha256.toLowerCase(),
            executableSha256,
            shareFiles,
          },
          null,
          2,
        )}\n`,
        "utf8",
      );
      replacePathFromStaging(stagedMarker, markerPath);
    } finally {
      rmSync(stagedMarker, { force: true });
    }
    appendGithubPath(githubPath, resolvedBinDir);
    return {
      tool: toolName,
      installed: true,
      reused: false,
      target: target.key,
      version: target.version,
      tag: target.tag,
      binDir: resolvedBinDir,
      executablePath,
    };
  } finally {
    rmSync(stageDir, { recursive: true, force: true });
  }
}

export async function installTools({
  tools = [],
  lock = loadToolsLock(),
  platform = process.platform,
  arch = process.arch,
  binDir = resolveBinDir(),
  githubPath = process.env.GITHUB_PATH || null,
  fetchImpl = globalThis.fetch,
  extract = extractArchive,
  tmpBase = tmpdir(),
} = {}) {
  validateToolsLock(lock);
  const available = Object.keys(lock.tools);
  const requested = tools.length > 0 ? [...new Set(tools)] : available;
  for (const name of requested) {
    if (!Object.hasOwn(lock.tools, name)) {
      throw new Error(`Unknown quality tool: ${name}`);
    }
  }
  const results = {};
  for (const toolName of requested) {
    results[toolName] = await installTool({
      toolName,
      lock,
      platform,
      arch,
      binDir,
      githubPath,
      fetchImpl,
      extract,
      tmpBase,
    });
  }
  return results;
}

export function parseCliArgs(argv, env = process.env) {
  const parsed = {
    tools: [],
    lockfilePath: DEFAULT_LOCKFILE,
    binDir: resolveBinDir(env),
    githubPath: env.GITHUB_PATH || null,
    platform: process.platform,
    arch: process.arch,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--lockfile") {
      parsed.lockfilePath = resolve(requireOptionValue(argv, index, "--lockfile"));
      index += 1;
    } else if (arg === "--bin-dir") {
      parsed.binDir = resolve(requireOptionValue(argv, index, "--bin-dir"));
      index += 1;
    } else if (arg === "--github-path") {
      parsed.githubPath = requireOptionValue(argv, index, "--github-path");
      index += 1;
    } else if (arg === "--platform") {
      parsed.platform = requireOptionValue(argv, index, "--platform");
      index += 1;
    } else if (arg === "--arch") {
      parsed.arch = requireOptionValue(argv, index, "--arch");
      index += 1;
    } else if (arg.startsWith("-")) {
      throw new Error(`Unknown option: ${arg}`);
    } else {
      parsed.tools.push(arg);
    }
  }
  return parsed;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    const lock = loadToolsLock(args.lockfilePath);
    const results = await installTools({
      tools: args.tools,
      lock,
      platform: args.platform,
      arch: args.arch,
      binDir: args.binDir,
      githubPath: args.githubPath,
    });
    const printedDirs = new Set();
    for (const result of Object.values(results)) {
      if (!printedDirs.has(result.binDir)) {
        printedDirs.add(result.binDir);
        console.log(result.binDir);
      }
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
