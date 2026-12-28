import { spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import {
  copyFileSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  realpathSync,
  renameSync,
  rmSync,
  rmdirSync,
  statSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { homedir as osHomedir } from "node:os";
import { basename, dirname, join, posix, resolve, sep } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
const LOCKFILE_NAME = "core.lock.json";
const CORE_DIR_NAME = ".core";
const SYNC_STATE_NAME = ".sync-state.json";
export const PACKAGE_SWIFT_NAME = "Package.swift";
export const SWIFT_MODULE_NAME = "ReceiverCoreFFI";
export const BINARY_TARGET_NAME = "ReceiverCoreFFIBinary";
export const XCFRAMEWORK_NAME = "ReceiverCoreFFI.xcframework";
export const SWIFT_BINDINGS_FILENAME = "ReceiverCoreFFI.swift";
const RELEASE_MANIFEST_NAME = "release-manifest.json";
const SHA256SUMS_NAME = "SHA256SUMS.txt";
const ATTESTATION_PREDICATE_TYPE = "https://in-toto.io/attestation/release/v0.2";
const ATTESTATION_ISSUER_SAN = "https://dotcom.releases.github.com";
export const MAXIMUM_MACOS_DEPLOYMENT_TARGET = "14.0";
const USER_AGENT = "pin-glide-mac-core-sync";
const REMEDIATION = 'Run "node scripts/core/sync.mjs" first.';
const XCFRAMEWORK_REQUIRED_FILES = [
  "Info.plist",
  "macos-arm64/libreceiver_core_ffi.a",
  "macos-arm64/Headers/module.modulemap",
];

const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const DEPLOYMENT_TARGET_RE = /^(0|[1-9]\d*)(?:\.(0|[1-9]\d*))?(?:\.(0|[1-9]\d*))?$/;
const RELEASE_TAG_RE = /^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const SHA1_RE = /^[0-9a-f]{40}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;
const REPO_RE = /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/;
const SHA256SUM_LINE_RE = /^([0-9a-f]{64}) [ *](\S.*)$/;
const CACHE_CONTENTION_CODES = new Set(["EEXIST", "EPERM", "EBUSY", "EACCES"]);

const USAGE = `Usage: node scripts/core/sync.mjs [--no-cache] [--verify-attestation]
       node scripts/core/sync.mjs --update <vX.Y.Z> [--no-cache]
       node scripts/core/sync.mjs --local <path>
       node scripts/core/sync.mjs --check

Modes:
  (default)             Hydrate .core/ from the verified local cache or GitHub Release in core.lock.json
  --no-cache            Bypass reading and writing the local archive cache
  --verify-attestation  Verify GitHub Immutable Release Sigstore attestations, release-manifest.json, and SHA256SUMS.txt
  --update <vX.Y.Z>     Verify target Immutable Release, check macos_deployment_target <= 14.0, update core.lock.json, and re-hydrate .core/
  --local <path>        Mount a local pin-glide-receiver-core checkout at .core via POSIX symlink
  --check               Verify .core/, .sync-state.json, package files, and macos_deployment_target offline
  -h, --help            Show this help message`;

const ALLOWED_FLAGS_BY_MODE = {
  sync: new Set(["noCache", "verifyAttestation"]),
  update: new Set(["noCache"]),
  local: new Set(),
  check: new Set(),
};

function assertValidReleaseTag(tag) {
  if (typeof tag !== "string" || !RELEASE_TAG_RE.test(tag)) {
    throw new Error(`Invalid release tag: ${JSON.stringify(tag)} (expected vX.Y.Z).\n${USAGE}`);
  }
}

function readFlagValue(argv, index, flag, missingMessage) {
  const arg = argv[index];
  if (arg === flag) {
    const next = argv[index + 1];
    if (!next || !next.trim() || next.startsWith("-")) {
      throw new Error(`${missingMessage}\n${USAGE}`);
    }
    return { value: next, nextIndex: index + 1 };
  }
  const value = arg.slice(`${flag}=`.length);
  if (!value.trim()) {
    throw new Error(`${missingMessage}\n${USAGE}`);
  }
  return { value, nextIndex: index };
}

export function parseArgs(argv) {
  let mode = null;
  let noCache = false;
  let verifyAttestation = false;
  let targetTag = null;
  let localPath = null;

  const setMode = (nextMode, flagLabel) => {
    if (mode !== null) {
      throw new Error(`--${mode} and ${flagLabel} cannot be combined.\n${USAGE}`);
    }
    mode = nextMode;
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--help" || arg === "-h") {
      return {
        mode: "help",
        noCache: false,
        verifyAttestation: false,
        targetTag: null,
        localPath: null,
      };
    }
    if (arg === "--check") {
      setMode("check", "--check");
      continue;
    }
    if (arg === "--no-cache") {
      noCache = true;
      continue;
    }
    if (arg === "--verify-attestation") {
      verifyAttestation = true;
      continue;
    }
    if (arg === "--update" || arg.startsWith("--update=")) {
      setMode("update", "--update");
      const { value, nextIndex } = readFlagValue(
        argv,
        i,
        "--update",
        "Missing release tag for --update (expected vX.Y.Z).",
      );
      i = nextIndex;
      assertValidReleaseTag(value);
      targetTag = value;
      continue;
    }
    if (arg === "--local" || arg.startsWith("--local=")) {
      setMode("local", "--local");
      const { value, nextIndex } = readFlagValue(argv, i, "--local", "Missing path for --local.");
      i = nextIndex;
      localPath = value;
      continue;
    }
    throw new Error(`Unknown argument: ${arg}\n${USAGE}`);
  }

  const effectiveMode = mode ?? "sync";
  const allowed = ALLOWED_FLAGS_BY_MODE[effectiveMode];
  for (const [flagKey, flagLabel, isSet] of [
    ["noCache", "--no-cache", noCache],
    ["verifyAttestation", "--verify-attestation", verifyAttestation],
  ]) {
    if (isSet && !allowed.has(flagKey)) {
      throw new Error(`--${effectiveMode} and ${flagLabel} cannot be combined.\n${USAGE}`);
    }
  }
  return {
    mode: effectiveMode,
    noCache,
    verifyAttestation,
    targetTag,
    localPath,
  };
}

export function compareVersions(left, right) {
  if (!DEPLOYMENT_TARGET_RE.test(left)) throw new Error(`Invalid version: ${left}`);
  if (!DEPLOYMENT_TARGET_RE.test(right)) throw new Error(`Invalid version: ${right}`);
  const leftParts = left.split(".").map(BigInt);
  const rightParts = right.split(".").map(BigInt);
  const length = Math.max(leftParts.length, rightParts.length);
  for (let i = 0; i < length; i += 1) {
    const a = leftParts[i] ?? 0n;
    const b = rightParts[i] ?? 0n;
    if (a !== b) return a > b ? 1 : -1;
  }
  return 0;
}

export function sha256Hex(buffer) {
  return createHash("sha256").update(buffer).digest("hex");
}

function assertNonEmptyString(value, sourceName, field) {
  if (typeof value !== "string" || value.trim() === "") {
    throw new Error(`Invalid ${sourceName}: ${field} must be a non-empty string.`);
  }
}

function assertPlainFilename(value, sourceName, field) {
  assertNonEmptyString(value, sourceName, field);
  if (
    basename(value) !== value ||
    value.includes("/") ||
    value.includes("\\") ||
    value === "." ||
    value === ".."
  ) {
    throw new Error(`Invalid ${sourceName}: ${field} must be a plain file name.`);
  }
}

function validateServiceContract(contract, sourceName) {
  if (!contract || typeof contract !== "object") {
    throw new Error(`Invalid ${sourceName}: missing service_contract.`);
  }
  if (typeof contract.repository !== "string" || !REPO_RE.test(contract.repository)) {
    throw new Error(`Invalid ${sourceName}: service_contract.repository must match owner/name.`);
  }
  assertNonEmptyString(contract.tag, sourceName, "service_contract.tag");
  if (typeof contract.commit !== "string" || !SHA1_RE.test(contract.commit)) {
    throw new Error(
      `Invalid ${sourceName}: service_contract.commit must be a 40-character lowercase hex SHA.`,
    );
  }
}

function validateAssetDescriptor(asset, sourceName, fieldPrefix) {
  if (!asset || typeof asset !== "object") {
    throw new Error(`Invalid ${sourceName}: missing ${fieldPrefix}.`);
  }
  assertPlainFilename(asset.filename, sourceName, `${fieldPrefix}.filename`);
  if (typeof asset.sha256 !== "string" || !SHA256_RE.test(asset.sha256)) {
    throw new Error(
      `Invalid ${sourceName}: ${fieldPrefix}.sha256 must be a 64-character lowercase hex SHA-256.`,
    );
  }
  if (!Number.isSafeInteger(asset.size) || asset.size <= 0) {
    throw new Error(`Invalid ${sourceName}: ${fieldPrefix}.size must be a positive integer.`);
  }
}

export function assertSupportedDeploymentTarget(target, sourceName, fieldPrefix) {
  if (typeof target !== "string" || !DEPLOYMENT_TARGET_RE.test(target)) {
    throw new Error(`Invalid ${sourceName}: ${fieldPrefix} must be a macOS version such as 14.0.`);
  }
  if (compareVersions(target, MAXIMUM_MACOS_DEPLOYMENT_TARGET) > 0) {
    throw new Error(
      `Unsupported ${sourceName}: ${fieldPrefix} ${target} exceeds the maximum supported macOS deployment target ${MAXIMUM_MACOS_DEPLOYMENT_TARGET}.`,
    );
  }
  return target;
}

function validateMacOSAsset(asset, sourceName, fieldPrefix) {
  validateAssetDescriptor(asset, sourceName, fieldPrefix);
  if (asset.target !== "aarch64-apple-darwin") {
    throw new Error(
      `Invalid ${sourceName}: ${fieldPrefix}.target must be "aarch64-apple-darwin".`,
    );
  }
  assertSupportedDeploymentTarget(
    asset.macos_deployment_target,
    sourceName,
    `${fieldPrefix}.macos_deployment_target`,
  );
}

function validateSwiftBindingsAsset(asset, sourceName, fieldPrefix) {
  validateAssetDescriptor(asset, sourceName, fieldPrefix);
  if (asset.language !== "swift") {
    throw new Error(`Invalid ${sourceName}: ${fieldPrefix}.language must be "swift".`);
  }
}

export function validateLock(lock, sourceName = LOCKFILE_NAME) {
  if (!lock || typeof lock !== "object" || Array.isArray(lock)) {
    throw new Error(`Invalid ${sourceName}: root must be a JSON object.`);
  }
  if (lock.schema_version !== 1) {
    throw new Error(`Unsupported ${sourceName} schema_version: ${lock.schema_version} (expected 1).`);
  }
  if (typeof lock.repository !== "string" || !REPO_RE.test(lock.repository)) {
    throw new Error(`Invalid ${sourceName}: repository must match owner/name.`);
  }
  assertNonEmptyString(lock.tag, sourceName, "tag");
  assertValidReleaseTag(lock.tag);
  if (typeof lock.version !== "string" || !SEMVER_RE.test(lock.version)) {
    throw new Error(`Invalid ${sourceName}: version must be X.Y.Z.`);
  }
  if (lock.tag !== `v${lock.version}`) {
    throw new Error(
      `Invalid ${sourceName}: tag ${lock.tag} does not match version ${lock.version}.`,
    );
  }
  if (typeof lock.commit !== "string" || !SHA1_RE.test(lock.commit)) {
    throw new Error(`Invalid ${sourceName}: commit must be a 40-character lowercase hex SHA.`);
  }
  if (typeof lock.uniffi_version !== "string" || !SEMVER_RE.test(lock.uniffi_version)) {
    throw new Error(`Invalid ${sourceName}: uniffi_version must be X.Y.Z.`);
  }
  validateServiceContract(lock.service_contract, sourceName);
  if (typeof lock.manifest_sha256 !== "string" || !SHA256_RE.test(lock.manifest_sha256)) {
    throw new Error(
      `Invalid ${sourceName}: manifest_sha256 must be a 64-character lowercase hex SHA-256.`,
    );
  }
  validateMacOSAsset(
    lock.assets?.macos_arm64_xcframework,
    sourceName,
    "assets.macos_arm64_xcframework",
  );
  validateSwiftBindingsAsset(lock.assets?.swift_bindings, sourceName, "assets.swift_bindings");
  return lock;
}

export function loadLockfile(rootDir = DEFAULT_ROOT) {
  const lockPath = join(rootDir, LOCKFILE_NAME);
  let raw;
  try {
    raw = readFileSync(lockPath, "utf8");
  } catch (error) {
    throw new Error(`Failed to read ${LOCKFILE_NAME} at ${lockPath}: ${error.message}`);
  }
  let lock;
  try {
    lock = JSON.parse(raw);
  } catch (error) {
    throw new Error(`Failed to parse ${LOCKFILE_NAME}: ${error.message}`);
  }
  return validateLock(lock, LOCKFILE_NAME);
}

export function resolveCacheDir({
  env = process.env,
  platform = process.platform,
  homedir = osHomedir(),
} = {}) {
  const override = env?.PINGLIDE_CORE_CACHE?.trim();
  if (override) return resolve(override);
  const xdgCache = env?.XDG_CACHE_HOME?.trim();
  const base =
    xdgCache ||
    (platform === "darwin"
      ? posix.join(homedir, "Library", "Caches")
      : posix.join(homedir, ".cache"));
  return posix.join(base, "pin-glide-dev-cache", "receiver-core");
}

function lstatPath(targetPath) {
  try {
    return lstatSync(targetPath);
  } catch (error) {
    if (error.code === "ENOENT") return null;
    throw error;
  }
}

function removePath(targetPath, isLink) {
  if (isLink) {
    try {
      unlinkSync(targetPath);
    } catch (error) {
      if (error.code === "EISDIR" || error.code === "EPERM") {
        rmdirSync(targetPath);
        return;
      }
      if (error.code !== "ENOENT") throw error;
    }
    return;
  }
  rmSync(targetPath, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
}

function verifyArchiveBytes(bytes, descriptor, sourceLabel) {
  if (bytes.byteLength !== descriptor.size) {
    throw new Error(
      `${sourceLabel} byte size mismatch for ${descriptor.filename}: expected ${descriptor.size}, got ${bytes.byteLength}.`,
    );
  }
  const actualSha = sha256Hex(bytes);
  if (actualSha !== descriptor.sha256) {
    throw new Error(
      `${sourceLabel} SHA-256 mismatch for ${descriptor.filename}: expected ${descriptor.sha256}, got ${actualSha}.`,
    );
  }
}

export function renderDebugPackageSwift() {
  return `// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "${SWIFT_MODULE_NAME}",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "${SWIFT_MODULE_NAME}",
            targets: ["${SWIFT_MODULE_NAME}"]
        ),
    ],
    targets: [
        .binaryTarget(
            name: "${BINARY_TARGET_NAME}",
            path: "${XCFRAMEWORK_NAME}"
        ),
        .target(
            name: "${SWIFT_MODULE_NAME}",
            dependencies: ["${BINARY_TARGET_NAME}"],
            path: "Sources/${SWIFT_MODULE_NAME}"
        ),
    ]
)
`;
}

function extractLockAssets(lock) {
  return {
    xcframework: lock.assets.macos_arm64_xcframework,
    swiftBindings: lock.assets.swift_bindings,
  };
}

function buildSyncState(lock) {
  const { xcframework, swiftBindings } = extractLockAssets(lock);
  return {
    mode: "release",
    repository: lock.repository,
    tag: lock.tag,
    version: lock.version,
    commit: lock.commit,
    uniffi_version: lock.uniffi_version,
    service_contract: {
      repository: lock.service_contract.repository,
      tag: lock.service_contract.tag,
      commit: lock.service_contract.commit,
    },
    manifest_sha256: lock.manifest_sha256,
    assets: {
      macos_arm64_xcframework: {
        filename: xcframework.filename,
        sha256: xcframework.sha256,
        size: xcframework.size,
        target: xcframework.target,
        macos_deployment_target: xcframework.macos_deployment_target,
      },
      swift_bindings: {
        filename: swiftBindings.filename,
        sha256: swiftBindings.sha256,
        size: swiftBindings.size,
        language: swiftBindings.language,
      },
    },
  };
}

function describeSyncStateMismatch(state, lock) {
  if (!state || typeof state !== "object" || Array.isArray(state)) {
    return "must be a JSON object";
  }
  const expected = buildSyncState(lock);
  const diffs = [];
  const compare = (path, actual, wanted) => {
    if (JSON.stringify(actual) !== JSON.stringify(wanted)) {
      diffs.push(`${path} (${JSON.stringify(actual)} !== ${JSON.stringify(wanted)})`);
    }
  };
  compare("mode", state.mode, expected.mode);
  compare("repository", state.repository, expected.repository);
  compare("tag", state.tag, expected.tag);
  compare("version", state.version, expected.version);
  compare("commit", state.commit, expected.commit);
  compare("uniffi_version", state.uniffi_version, expected.uniffi_version);
  for (const field of ["repository", "tag", "commit"]) {
    compare(
      `service_contract.${field}`,
      state.service_contract?.[field],
      expected.service_contract[field],
    );
  }
  compare("manifest_sha256", state.manifest_sha256, expected.manifest_sha256);
  for (const assetName of ["macos_arm64_xcframework", "swift_bindings"]) {
    for (const field of Object.keys(expected.assets[assetName])) {
      compare(
        `assets.${assetName}.${field}`,
        state.assets?.[assetName]?.[field],
        expected.assets[assetName][field],
      );
    }
  }
  return diffs.length ? diffs.join(", ") : null;
}

function readSyncState(coreDir) {
  const statePath = join(coreDir, SYNC_STATE_NAME);
  const stat = lstatPath(statePath);
  if (!stat || stat.isSymbolicLink() || !stat.isFile()) {
    return {
      ok: false,
      reason: `${CORE_DIR_NAME}/${SYNC_STATE_NAME} is missing or not a regular file`,
    };
  }
  try {
    const parsed = JSON.parse(readFileSync(statePath, "utf8"));
    return { ok: true, state: parsed };
  } catch (error) {
    return {
      ok: false,
      reason: `${CORE_DIR_NAME}/${SYNC_STATE_NAME} is unreadable or invalid JSON (${error.message})`,
    };
  }
}

function verifyPackagedXCFramework(coreDir, dirLabel) {
  const xcframeworkDir = join(coreDir, XCFRAMEWORK_NAME);
  let stat;
  try {
    stat = statSync(xcframeworkDir);
  } catch {
    throw new Error(`Hydrated ${dirLabel}/${XCFRAMEWORK_NAME} is missing. ${REMEDIATION}`);
  }
  if (!stat.isDirectory()) {
    throw new Error(`Hydrated ${dirLabel}/${XCFRAMEWORK_NAME} is not a directory. ${REMEDIATION}`);
  }
  for (const relPath of XCFRAMEWORK_REQUIRED_FILES) {
    const fullPath = join(xcframeworkDir, ...relPath.split("/"));
    let fileStat;
    try {
      fileStat = statSync(fullPath);
    } catch {
      throw new Error(
        `Hydrated ${dirLabel}/${XCFRAMEWORK_NAME} is missing ${relPath}. ${REMEDIATION}`,
      );
    }
    if (!fileStat.isFile()) {
      throw new Error(
        `Hydrated ${dirLabel}/${XCFRAMEWORK_NAME}/${relPath} is not a regular file. ${REMEDIATION}`,
      );
    }
  }
  const infoPlist = readFileSync(join(xcframeworkDir, "Info.plist"), "utf8");
  for (const marker of ["<string>arm64</string>", "<string>macos</string>"]) {
    if (!infoPlist.includes(marker)) {
      throw new Error(
        `Hydrated ${dirLabel}/${XCFRAMEWORK_NAME}/Info.plist does not declare ${marker}. ${REMEDIATION}`,
      );
    }
  }
}

function verifySwiftBindingsFile(coreDir, dirLabel) {
  const swiftPath = join(coreDir, "Sources", SWIFT_MODULE_NAME, SWIFT_BINDINGS_FILENAME);
  let stat;
  try {
    stat = statSync(swiftPath);
  } catch {
    throw new Error(
      `Hydrated ${dirLabel}/Sources/${SWIFT_MODULE_NAME}/${SWIFT_BINDINGS_FILENAME} is missing. ${REMEDIATION}`,
    );
  }
  if (!stat.isFile() || stat.size === 0) {
    throw new Error(
      `Hydrated ${dirLabel}/Sources/${SWIFT_MODULE_NAME}/${SWIFT_BINDINGS_FILENAME} is empty or not a regular file. ${REMEDIATION}`,
    );
  }
}

function verifyPackageManifest(coreDir, dirLabel, { exactManifest }) {
  const manifestPath = join(coreDir, PACKAGE_SWIFT_NAME);
  let manifest;
  try {
    manifest = readFileSync(manifestPath, "utf8");
  } catch (error) {
    throw new Error(
      `Failed to read hydrated ${dirLabel}/${PACKAGE_SWIFT_NAME} (${error.message}). ${REMEDIATION}`,
    );
  }
  if (exactManifest) {
    const normalized = manifest.replace(/\r\n/g, "\n");
    if (normalized !== renderDebugPackageSwift()) {
      throw new Error(
        `Hydrated ${dirLabel}/${PACKAGE_SWIFT_NAME} drifted from the canonical ${SWIFT_MODULE_NAME} package layout. ${REMEDIATION}`,
      );
    }
    return;
  }
  const requiredMarkers = [
    "// swift-tools-version: 6.0",
    `name: "${SWIFT_MODULE_NAME}"`,
    `name: "${BINARY_TARGET_NAME}"`,
    `path: "${XCFRAMEWORK_NAME}"`,
    `path: "Sources/${SWIFT_MODULE_NAME}"`,
    `dependencies: ["${BINARY_TARGET_NAME}"]`,
  ];
  for (const marker of requiredMarkers) {
    if (!manifest.includes(marker)) {
      throw new Error(
        `Invalid local ${dirLabel}/${PACKAGE_SWIFT_NAME}: missing ${marker}. ${REMEDIATION}`,
      );
    }
  }
}

function verifyPackagePayload(coreDir, { label, exactManifest = true }) {
  verifyPackageManifest(coreDir, label, { exactManifest });
  verifySwiftBindingsFile(coreDir, label);
  verifyPackagedXCFramework(coreDir, label);
}

function verifyHydratedCore(coreDir, lock, dirLabel = CORE_DIR_NAME) {
  verifyPackagePayload(coreDir, { label: dirLabel, exactManifest: true });
  assertSupportedDeploymentTarget(
    lock.assets.macos_arm64_xcframework.macos_deployment_target,
    LOCKFILE_NAME,
    "assets.macos_arm64_xcframework.macos_deployment_target",
  );
}

export function writeCacheAtomically(
  cachePath,
  bytes,
  descriptor,
  { writeFile = writeFileSync, rename = renameSync } = {},
) {
  mkdirSync(dirname(cachePath), { recursive: true });
  const tempPath = join(
    dirname(cachePath),
    `.${basename(cachePath)}.tmp-${process.pid}-${randomBytes(6).toString("hex")}`,
  );
  let moved = false;
  try {
    writeFile(tempPath, bytes);
    rename(tempPath, cachePath);
    moved = true;
  } catch (error) {
    if (CACHE_CONTENTION_CODES.has(error.code)) {
      const existingStat = lstatPath(cachePath);
      if (existingStat && !existingStat.isSymbolicLink() && existingStat.isFile()) {
        try {
          verifyArchiveBytes(readFileSync(cachePath), descriptor, "Concurrent cache entry");
          return;
        } catch {
          throw error;
        }
      }
    }
    throw error;
  } finally {
    if (!moved) {
      rmSync(tempPath, { force: true });
    }
  }
}

function runTool(command, args, label) {
  const result = spawnSync(command, args, {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) {
    throw new Error(`Failed to execute ${command} while ${label}: ${result.error.message}`);
  }
  if (result.status !== 0) {
    const details = (result.stderr || result.stdout || "").trim();
    throw new Error(
      `${command} ${args.join(" ")} failed (${result.signal ?? result.status})${details ? `: ${details}` : ""}`,
    );
  }
  return result.stdout ?? "";
}

function assertSafeArchiveEntries(entries, archiveLabel) {
  for (const rawEntry of entries) {
    const entry = rawEntry.replace(/^\.\/+/, "");
    if (!entry) continue;
    if (
      entry.startsWith("/") ||
      entry.startsWith("\\") ||
      entry.split(/[\\/]/).includes("..") ||
      /^[A-Za-z]:/.test(entry)
    ) {
      throw new Error(`${archiveLabel} contains an unsafe path: ${JSON.stringify(rawEntry)}`);
    }
  }
}

function defaultExtractXcframework({ archivePath, destinationDir }) {
  const entries = runTool("unzip", ["-Z1", archivePath], "listing XCFramework archive").split("\n");
  assertSafeArchiveEntries(entries.filter(Boolean), basename(archivePath));
  runTool("unzip", ["-q", archivePath, "-d", destinationDir], "extracting XCFramework archive");
  if (!existsSync(join(destinationDir, XCFRAMEWORK_NAME))) {
    throw new Error(`Unpacked package is missing ${XCFRAMEWORK_NAME}.`);
  }
}

function defaultExtractSwiftBindings({ archivePath, destinationDir }) {
  const entries = runTool("tar", ["-tzf", archivePath], "listing Swift bindings archive").split("\n");
  assertSafeArchiveEntries(entries.filter(Boolean), basename(archivePath));
  const match = entries.find((entry) => entry.replace(/^\.\//, "") === SWIFT_BINDINGS_FILENAME);
  if (!match) {
    throw new Error(`Swift bindings archive ${basename(archivePath)} is missing ${SWIFT_BINDINGS_FILENAME}.`);
  }
  runTool(
    "tar",
    ["-xzf", archivePath, "-C", destinationDir, match],
    "extracting Swift bindings archive",
  );
  if (!existsSync(join(destinationDir, match))) {
    throw new Error(`Swift bindings archive did not extract ${SWIFT_BINDINGS_FILENAME}.`);
  }
}

function replaceDirectoryAtomically(
  stageDir,
  targetDir,
  { renameFn = renameSync, removeFn = removePath, warn = console.warn, onSwapped = null } = {},
) {
  const existing = lstatPath(targetDir);
  let backupDir = null;
  if (existing) {
    backupDir = join(
      dirname(targetDir),
      `${CORE_DIR_NAME}.backup-${process.pid}-${randomBytes(6).toString("hex")}`,
    );
    renameFn(targetDir, backupDir);
  }
  let swappedToTarget = false;
  try {
    renameFn(stageDir, targetDir);
    swappedToTarget = true;
    if (onSwapped) onSwapped();
  } catch (error) {
    try {
      if (swappedToTarget) renameFn(targetDir, stageDir);
      if (backupDir) renameFn(backupDir, targetDir);
    } catch (rollbackError) {
      const backupNote = backupDir ? ` Previous ${CORE_DIR_NAME}/ remains at ${backupDir}.` : "";
      throw new Error(
        `Failed to swap ${CORE_DIR_NAME}/ (${error.message}); rollback${backupDir ? ` from ${backupDir}` : ""} also failed (${rollbackError.message}).${backupNote}`,
        { cause: error },
      );
    }
    throw error;
  }
  if (backupDir) {
    try {
      removeFn(backupDir, Boolean(existing?.isSymbolicLink()));
    } catch (cleanupError) {
      warn(
        `Warning: ${CORE_DIR_NAME}/ was updated, but removing previous backup ${backupDir} failed (${cleanupError.message}). Remove ${backupDir} manually.`,
      );
    }
  }
}

async function downloadReleaseFile(repository, tag, filename, { env, fetchImpl }) {
  const url = `https://github.com/${repository}/releases/download/${encodeURIComponent(tag)}/${encodeURIComponent(filename)}`;
  const headers = { "User-Agent": USER_AGENT };
  const token = env?.GH_TOKEN?.trim();
  if (token) headers.Authorization = `Bearer ${token}`;
  const response = await fetchImpl(url, {
    headers,
    signal: AbortSignal.timeout(120_000),
  });
  if (!response.ok) {
    throw new Error(`Failed to download ${url}: HTTP ${response.status}`);
  }
  return Buffer.from(await response.arrayBuffer());
}

export function parseSha256Sums(text) {
  const entries = new Map();
  const normalized = text.replace(/^\uFEFF/, "").replace(/\r\n/g, "\n");
  for (const rawLine of normalized.split("\n")) {
    const line = rawLine.trimEnd();
    if (!line) continue;
    const match = SHA256SUM_LINE_RE.exec(line);
    if (!match) {
      throw new Error(`Invalid ${SHA256SUMS_NAME} line: ${JSON.stringify(rawLine)}`);
    }
    const [, digest, filename] = match;
    if (entries.has(filename)) {
      throw new Error(`Duplicate ${SHA256SUMS_NAME} entry for ${filename}.`);
    }
    entries.set(filename, digest);
  }
  return entries;
}

export function parseReleaseManifest(manifestBytes, expectedTag) {
  const manifestSha256 = sha256Hex(manifestBytes);
  let manifest;
  try {
    manifest = JSON.parse(manifestBytes.toString("utf8"));
  } catch (error) {
    throw new Error(`Failed to parse ${RELEASE_MANIFEST_NAME}: ${error.message}`);
  }
  if (!manifest || typeof manifest !== "object" || Array.isArray(manifest)) {
    throw new Error(`Invalid ${RELEASE_MANIFEST_NAME}: root must be a JSON object.`);
  }
  if (manifest.schema_version !== 1) {
    throw new Error(
      `Unsupported ${RELEASE_MANIFEST_NAME} schema_version: ${manifest.schema_version} (expected 1).`,
    );
  }
  if (typeof manifest.tag !== "string" || manifest.tag !== expectedTag) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} tag mismatch: expected ${JSON.stringify(expectedTag)}, got ${JSON.stringify(manifest.tag)}.`,
    );
  }
  if (typeof manifest.version !== "string" || !SEMVER_RE.test(manifest.version)) {
    throw new Error(`Invalid ${RELEASE_MANIFEST_NAME}: version must be X.Y.Z.`);
  }
  if (manifest.tag !== `v${manifest.version}`) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} version mismatch: tag ${manifest.tag} does not match version ${manifest.version}.`,
    );
  }
  if (typeof manifest.commit !== "string" || !SHA1_RE.test(manifest.commit)) {
    throw new Error(
      `Invalid ${RELEASE_MANIFEST_NAME}: commit must be a 40-character lowercase hex SHA.`,
    );
  }
  if (typeof manifest.uniffi_version !== "string" || !SEMVER_RE.test(manifest.uniffi_version)) {
    throw new Error(`Invalid ${RELEASE_MANIFEST_NAME}: uniffi_version must be X.Y.Z.`);
  }
  validateServiceContract(manifest.service_contract, RELEASE_MANIFEST_NAME);
  validateMacOSAsset(
    manifest.assets?.macos_arm64_xcframework,
    RELEASE_MANIFEST_NAME,
    "assets.macos_arm64_xcframework",
  );
  validateSwiftBindingsAsset(
    manifest.assets?.swift_bindings,
    RELEASE_MANIFEST_NAME,
    "assets.swift_bindings",
  );
  return { manifest, manifestSha256 };
}

export function verifyManifestMatchesLock(manifest, manifestSha256, lock) {
  if (manifestSha256 !== lock.manifest_sha256) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} manifest_sha256 mismatch: expected ${lock.manifest_sha256}, got ${manifestSha256}.`,
    );
  }
  if (manifest.tag !== lock.tag) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} tag (${manifest.tag}) does not match ${LOCKFILE_NAME} (${lock.tag}).`,
    );
  }
  if (manifest.version !== lock.version) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} version (${manifest.version}) does not match ${LOCKFILE_NAME} (${lock.version}).`,
    );
  }
  if (manifest.commit !== lock.commit) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} commit (${manifest.commit}) does not match ${LOCKFILE_NAME} (${lock.commit}).`,
    );
  }
  if (manifest.uniffi_version !== lock.uniffi_version) {
    throw new Error(
      `${RELEASE_MANIFEST_NAME} uniffi_version (${manifest.uniffi_version}) does not match ${LOCKFILE_NAME} (${lock.uniffi_version}).`,
    );
  }
  for (const field of ["repository", "tag", "commit"]) {
    if (manifest.service_contract[field] !== lock.service_contract[field]) {
      throw new Error(
        `${RELEASE_MANIFEST_NAME} service_contract.${field} (${manifest.service_contract[field]}) does not match ${LOCKFILE_NAME} (${lock.service_contract[field]}).`,
      );
    }
  }
  const assetPairs = [
    ["macos_arm64_xcframework", ["filename", "sha256", "size", "target", "macos_deployment_target"]],
    ["swift_bindings", ["filename", "sha256", "size", "language"]],
  ];
  for (const [assetName, fields] of assetPairs) {
    for (const field of fields) {
      if (manifest.assets[assetName][field] !== lock.assets[assetName][field]) {
        throw new Error(
          `${RELEASE_MANIFEST_NAME} assets.${assetName}.${field} (${manifest.assets[assetName][field]}) does not match ${LOCKFILE_NAME} (${lock.assets[assetName][field]}).`,
        );
      }
    }
  }
  assertSupportedDeploymentTarget(
    manifest.assets.macos_arm64_xcframework.macos_deployment_target,
    RELEASE_MANIFEST_NAME,
    "assets.macos_arm64_xcframework.macos_deployment_target",
  );
}

function verifySha256Sums(sha256SumsBytes, { assetDescriptors, manifestSha256 }) {
  const entries = parseSha256Sums(sha256SumsBytes.toString("utf8"));
  for (const descriptor of assetDescriptors) {
    const recorded = entries.get(descriptor.filename);
    if (recorded !== descriptor.sha256) {
      throw new Error(
        `${SHA256SUMS_NAME} mismatch for ${descriptor.filename}: expected ${descriptor.sha256}, got ${recorded ?? "missing"}.`,
      );
    }
  }
  const recordedManifest = entries.get(RELEASE_MANIFEST_NAME);
  if (recordedManifest !== manifestSha256) {
    throw new Error(
      `${SHA256SUMS_NAME} mismatch for ${RELEASE_MANIFEST_NAME}: expected ${manifestSha256}, got ${recordedManifest ?? "missing"}.`,
    );
  }
}

function defaultRunGh(args, { env = process.env } = {}) {
  const result = spawnSync("gh", args, {
    env,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
  if (result.error) {
    throw new Error(`Failed to execute gh: ${result.error.message}`);
  }
  if (result.status !== 0) {
    const details = (result.stderr || result.stdout || "").trim();
    throw new Error(
      `gh ${args.join(" ")} failed (${result.signal ?? result.status})${details ? `: ${details}` : ""}`,
    );
  }
  return result.stdout ?? "";
}

function verifyReleaseAttestation(
  { repository, tag, commit, assets, manifestSha256, sha256SumsSha256 },
  { env, runGh },
) {
  const raw = runGh(["release", "verify", tag, "-R", repository, "--format", "json"], { env });
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch (error) {
    throw new Error(`Failed to parse JSON output from gh release verify: ${error.message}`);
  }
  const records = Array.isArray(parsed) ? parsed : [parsed];
  if (records.length === 0) {
    throw new Error(`gh release verify returned no attestation records for ${repository}@${tag}.`);
  }

  let matchedStatement = null;
  let lastReason = "no matching GitHub Immutable Release attestation found";
  for (const record of records) {
    const result = record?.verificationResult;
    const statement = result?.statement;
    if (!statement || typeof statement !== "object") {
      lastReason = "missing verificationResult.statement";
      continue;
    }
    if (statement.predicateType !== ATTESTATION_PREDICATE_TYPE) {
      lastReason = `unexpected attestation predicateType ${JSON.stringify(statement.predicateType)} (expected ${ATTESTATION_PREDICATE_TYPE})`;
      continue;
    }
    if (result?.signature?.certificate?.subjectAlternativeName !== ATTESTATION_ISSUER_SAN) {
      lastReason = `unexpected attestation certificate subjectAlternativeName ${JSON.stringify(result?.signature?.certificate?.subjectAlternativeName)} (expected ${ATTESTATION_ISSUER_SAN})`;
      continue;
    }
    if (statement.predicate?.repository !== repository || statement.predicate?.tag !== tag) {
      lastReason = `attestation predicate mismatch (${statement.predicate?.repository}@${statement.predicate?.tag} !== ${repository}@${tag})`;
      continue;
    }
    matchedStatement = statement;
    break;
  }
  if (!matchedStatement) {
    throw new Error(
      `GitHub Immutable Release attestation verification failed for ${repository}@${tag}: ${lastReason}.`,
    );
  }

  const subjects = Array.isArray(matchedStatement.subject) ? matchedStatement.subject : [];
  const expectedPurl = `pkg:github/${repository}@${tag}`;
  const tagSubject =
    subjects.find((entry) => entry?.uri === expectedPurl) ??
    subjects.find((entry) => typeof entry?.digest?.sha1 === "string");
  if (!tagSubject || tagSubject.digest?.sha1 !== commit) {
    throw new Error(
      `Attested release commit mismatch for ${repository}@${tag}: expected ${commit}, got ${tagSubject?.digest?.sha1 ?? "missing"}.`,
    );
  }

  const assetSubjects = new Map();
  for (const entry of subjects) {
    if (typeof entry?.name === "string" && typeof entry?.digest?.sha256 === "string") {
      assetSubjects.set(entry.name, entry.digest.sha256);
    }
  }
  const expectedSubjects = [
    ...assets.map((asset) => [asset.filename, asset.sha256]),
    [RELEASE_MANIFEST_NAME, manifestSha256],
    [SHA256SUMS_NAME, sha256SumsSha256],
  ];
  for (const [assetName, expectedDigest] of expectedSubjects) {
    const attestedDigest = assetSubjects.get(assetName);
    if (attestedDigest !== expectedDigest) {
      throw new Error(
        `Attested digest mismatch for ${assetName}: expected ${expectedDigest}, got ${attestedDigest ?? "missing"}.`,
      );
    }
  }
}

function verifyReleaseAssetAttestation(repository, tag, assetPath, { env, runGh }) {
  runGh(["release", "verify-asset", tag, assetPath, "-R", repository], { env });
}

async function fetchAndVerifyReleaseMetadata(
  repository,
  tag,
  { expectedLock = null, env, fetchImpl, runGh },
) {
  const [manifestBytes, sha256SumsBytes] = await Promise.all([
    downloadReleaseFile(repository, tag, RELEASE_MANIFEST_NAME, { env, fetchImpl }),
    downloadReleaseFile(repository, tag, SHA256SUMS_NAME, { env, fetchImpl }),
  ]);
  const { manifest, manifestSha256 } = parseReleaseManifest(manifestBytes, tag);
  assertSupportedDeploymentTarget(
    manifest.assets.macos_arm64_xcframework.macos_deployment_target,
    RELEASE_MANIFEST_NAME,
    "assets.macos_arm64_xcframework.macos_deployment_target",
  );
  if (expectedLock) {
    verifyManifestMatchesLock(manifest, manifestSha256, expectedLock);
  }
  const assetDescriptors = [
    manifest.assets.macos_arm64_xcframework,
    manifest.assets.swift_bindings,
  ];
  verifySha256Sums(sha256SumsBytes, { assetDescriptors, manifestSha256 });
  verifyReleaseAttestation(
    {
      repository,
      tag,
      commit: manifest.commit,
      assets: assetDescriptors.map((asset) => ({ filename: asset.filename, sha256: asset.sha256 })),
      manifestSha256,
      sha256SumsSha256: sha256Hex(sha256SumsBytes),
    },
    { env, runGh },
  );
  return { manifest, manifestSha256 };
}

function isHydratedCoreUpToDate(coreDir, lock) {
  const coreStat = lstatPath(coreDir);
  if (!coreStat || coreStat.isSymbolicLink() || !coreStat.isDirectory()) return false;
  const syncState = readSyncState(coreDir);
  if (!syncState.ok || describeSyncStateMismatch(syncState.state, lock) !== null) return false;
  try {
    verifyHydratedCore(coreDir, lock);
    return true;
  } catch {
    return false;
  }
}

async function obtainReleaseAsset(
  repository,
  tag,
  descriptor,
  { noCache, env, platform, homedir, fetchImpl, warn },
) {
  const cacheDir = noCache ? null : resolveCacheDir({ env, platform, homedir });
  const cachePath = cacheDir ? join(cacheDir, descriptor.sha256, descriptor.filename) : null;

  if (cachePath) {
    const cachedStat = lstatPath(cachePath);
    if (cachedStat) {
      if (cachedStat.isSymbolicLink() || !cachedStat.isFile()) {
        warn(`Removing unexpected non-file cache entry at ${cachePath}.`);
        removePath(cachePath, cachedStat.isSymbolicLink());
      } else {
        try {
          const candidate = readFileSync(cachePath);
          verifyArchiveBytes(candidate, descriptor, "Cached archive");
          return { bytes: candidate, source: "cache", cachePath };
        } catch (error) {
          warn(`Ignoring corrupted cached archive at ${cachePath}: ${error.message}`);
          rmSync(cachePath, { force: true });
        }
      }
    }
  }

  const bytes = await downloadReleaseFile(repository, tag, descriptor.filename, { env, fetchImpl });
  verifyArchiveBytes(bytes, descriptor, "Downloaded archive");
  return { bytes, source: "download", cachePath };
}

function stageAndSwapCore(rootDir, lock, archives, { verifyAttestation, onSwapped = null }, deps) {
  const { env, runGh, extractXcframework, extractSwiftBindings, rename, removeBackup, warn } = deps;
  const { xcframework, swiftBindings } = extractLockAssets(lock);
  const coreDir = join(rootDir, CORE_DIR_NAME);
  const workDir = mkdtempSync(join(rootDir, `${CORE_DIR_NAME}.tmp-`));
  try {
    const xcframeworkArchivePath = join(workDir, xcframework.filename);
    const swiftArchivePath = join(workDir, swiftBindings.filename);
    writeFileSync(xcframeworkArchivePath, archives.xcframework.bytes);
    writeFileSync(swiftArchivePath, archives.swiftBindings.bytes);

    if (verifyAttestation) {
      verifyReleaseAssetAttestation(lock.repository, lock.tag, xcframeworkArchivePath, {
        env,
        runGh,
      });
      verifyReleaseAssetAttestation(lock.repository, lock.tag, swiftArchivePath, { env, runGh });
    }
    for (const [descriptor, archive] of [
      [xcframework, archives.xcframework],
      [swiftBindings, archives.swiftBindings],
    ]) {
      if (archive.source === "download" && archive.cachePath) {
        writeCacheAtomically(archive.cachePath, archive.bytes, descriptor);
      }
    }

    const stageDir = join(workDir, "extracted");
    mkdirSync(stageDir, { recursive: true });
    writeFileSync(join(stageDir, PACKAGE_SWIFT_NAME), renderDebugPackageSwift(), "utf8");
    extractXcframework({ archivePath: xcframeworkArchivePath, destinationDir: stageDir });
    if (!existsSync(join(stageDir, XCFRAMEWORK_NAME))) {
      throw new Error(`Unpacked package is missing ${XCFRAMEWORK_NAME}.`);
    }
    const swiftStageDir = join(workDir, "swift-bindings");
    mkdirSync(swiftStageDir, { recursive: true });
    extractSwiftBindings({ archivePath: swiftArchivePath, destinationDir: swiftStageDir });
    const extractedSwiftPath = join(swiftStageDir, SWIFT_BINDINGS_FILENAME);
    if (!existsSync(extractedSwiftPath)) {
      throw new Error(`Swift bindings archive is missing ${SWIFT_BINDINGS_FILENAME}.`);
    }
    const swiftSourcesDir = join(stageDir, "Sources", SWIFT_MODULE_NAME);
    mkdirSync(swiftSourcesDir, { recursive: true });
    copyFileSync(extractedSwiftPath, join(swiftSourcesDir, SWIFT_BINDINGS_FILENAME));

    verifyPackagePayload(stageDir, { label: "staged bundle", exactManifest: true });
    writeFileSync(
      join(stageDir, SYNC_STATE_NAME),
      `${JSON.stringify(buildSyncState(lock), null, 2)}\n`,
      "utf8",
    );
    replaceDirectoryAtomically(stageDir, coreDir, {
      renameFn: rename,
      removeFn: removeBackup,
      warn,
      onSwapped,
    });
  } finally {
    rmSync(workDir, { recursive: true, force: true, maxRetries: 5, retryDelay: 50 });
  }
}

function defaultDeps() {
  return {
    extractXcframework: defaultExtractXcframework,
    extractSwiftBindings: defaultExtractSwiftBindings,
    rename: renameSync,
    removeBackup: removePath,
    runGh: defaultRunGh,
  };
}

export async function syncCore({
  rootDir = DEFAULT_ROOT,
  noCache = false,
  verifyAttestation = false,
  env = process.env,
  platform = process.platform,
  homedir = osHomedir(),
  fetch: fetchImpl = globalThis.fetch,
  runGh = defaultDeps().runGh,
  extractXcframework = defaultDeps().extractXcframework,
  extractSwiftBindings = defaultDeps().extractSwiftBindings,
  rename = renameSync,
  removeBackup = removePath,
  log = console.log,
  warn = console.warn,
} = {}) {
  const lock = loadLockfile(rootDir);
  const coreDir = join(rootDir, CORE_DIR_NAME);

  if (!verifyAttestation && isHydratedCoreUpToDate(coreDir, lock)) {
    log(`Core ${lock.tag} (${lock.commit.slice(0, 12)}) is already hydrated in ${CORE_DIR_NAME}/.`);
    return {
      status: "up-to-date",
      source: "none",
      sources: {},
      tag: lock.tag,
      cachePaths: [],
      attestationVerified: false,
    };
  }

  if (verifyAttestation) {
    await fetchAndVerifyReleaseMetadata(lock.repository, lock.tag, {
      expectedLock: lock,
      env,
      fetchImpl,
      runGh,
    });
  }

  const { xcframework, swiftBindings } = extractLockAssets(lock);
  const assetOptions = { noCache, env, platform, homedir, fetchImpl, warn };
  const xcframeworkArchive = await obtainReleaseAsset(
    lock.repository,
    lock.tag,
    xcframework,
    assetOptions,
  );
  const swiftBindingsArchive = await obtainReleaseAsset(
    lock.repository,
    lock.tag,
    swiftBindings,
    assetOptions,
  );

  stageAndSwapCore(
    rootDir,
    lock,
    { xcframework: xcframeworkArchive, swiftBindings: swiftBindingsArchive },
    { verifyAttestation },
    { env, runGh, extractXcframework, extractSwiftBindings, rename, removeBackup, warn },
  );

  const cachePaths = [xcframeworkArchive, swiftBindingsArchive]
    .map((archive) => archive.cachePath)
    .filter(Boolean);
  log(
    `Hydrated Core ${lock.tag} (${lock.commit.slice(0, 12)}) into ${CORE_DIR_NAME}/ from ${xcframeworkArchive.source}/${swiftBindingsArchive.source}${verifyAttestation ? " (attestation verified)" : ""}.`,
  );
  return {
    status: "hydrated",
    source: `${xcframeworkArchive.source}/${swiftBindingsArchive.source}`,
    sources: {
      xcframework: xcframeworkArchive.source,
      swiftBindings: swiftBindingsArchive.source,
    },
    tag: lock.tag,
    cachePaths,
    attestationVerified: verifyAttestation,
  };
}

export async function updateCore({
  rootDir = DEFAULT_ROOT,
  targetTag,
  noCache = false,
  env = process.env,
  platform = process.platform,
  homedir = osHomedir(),
  fetch: fetchImpl = globalThis.fetch,
  runGh = defaultDeps().runGh,
  extractXcframework = defaultDeps().extractXcframework,
  extractSwiftBindings = defaultDeps().extractSwiftBindings,
  rename = renameSync,
  removeBackup = removePath,
  log = console.log,
  warn = console.warn,
} = {}) {
  assertValidReleaseTag(targetTag);
  const currentLock = loadLockfile(rootDir);
  const repository = currentLock.repository;

  const { manifest, manifestSha256 } = await fetchAndVerifyReleaseMetadata(repository, targetTag, {
    env,
    fetchImpl,
    runGh,
  });
  assertSupportedDeploymentTarget(
    manifest.assets.macos_arm64_xcframework.macos_deployment_target,
    RELEASE_MANIFEST_NAME,
    "assets.macos_arm64_xcframework.macos_deployment_target",
  );

  const nextLock = validateLock(
    {
      schema_version: 1,
      repository,
      tag: manifest.tag,
      version: manifest.version,
      commit: manifest.commit,
      uniffi_version: manifest.uniffi_version,
      service_contract: {
        repository: manifest.service_contract.repository,
        tag: manifest.service_contract.tag,
        commit: manifest.service_contract.commit,
      },
      manifest_sha256: manifestSha256,
      assets: {
        macos_arm64_xcframework: {
          filename: manifest.assets.macos_arm64_xcframework.filename,
          sha256: manifest.assets.macos_arm64_xcframework.sha256,
          size: manifest.assets.macos_arm64_xcframework.size,
          target: manifest.assets.macos_arm64_xcframework.target,
          macos_deployment_target:
            manifest.assets.macos_arm64_xcframework.macos_deployment_target,
        },
        swift_bindings: {
          filename: manifest.assets.swift_bindings.filename,
          sha256: manifest.assets.swift_bindings.sha256,
          size: manifest.assets.swift_bindings.size,
          language: manifest.assets.swift_bindings.language,
        },
      },
    },
    `${RELEASE_MANIFEST_NAME} (${targetTag})`,
  );

  const { xcframework, swiftBindings } = extractLockAssets(nextLock);
  const assetOptions = { noCache, env, platform, homedir, fetchImpl, warn };
  const xcframeworkArchive = await obtainReleaseAsset(
    repository,
    targetTag,
    xcframework,
    assetOptions,
  );
  const swiftBindingsArchive = await obtainReleaseAsset(
    repository,
    targetTag,
    swiftBindings,
    assetOptions,
  );

  const lockPath = join(rootDir, LOCKFILE_NAME);
  const tempLockPath = join(
    rootDir,
    `.${LOCKFILE_NAME}.tmp-${process.pid}-${randomBytes(6).toString("hex")}`,
  );
  let lockCommitted = false;
  try {
    writeFileSync(tempLockPath, `${JSON.stringify(nextLock, null, 2)}\n`, "utf8");
    stageAndSwapCore(
      rootDir,
      nextLock,
      { xcframework: xcframeworkArchive, swiftBindings: swiftBindingsArchive },
      {
        verifyAttestation: true,
        onSwapped: () => {
          rename(tempLockPath, lockPath);
          lockCommitted = true;
        },
      },
      { env, runGh, extractXcframework, extractSwiftBindings, rename, removeBackup, warn },
    );
  } finally {
    if (!lockCommitted) {
      rmSync(tempLockPath, { force: true });
    }
  }

  log([
    `Updated ${LOCKFILE_NAME} (${currentLock.tag} -> ${nextLock.tag}, ${nextLock.commit.slice(0, 12)}) and hydrated ${CORE_DIR_NAME}/ from ${xcframeworkArchive.source}/${swiftBindingsArchive.source} (attestation verified).`,
    `Next steps: run "node scripts/core/sync.mjs --check", then commit ${LOCKFILE_NAME}.`,
  ].join("\n"));

  return {
    status: "updated",
    previousTag: currentLock.tag,
    tag: nextLock.tag,
    version: nextLock.version,
    commit: nextLock.commit,
    source: `${xcframeworkArchive.source}/${swiftBindingsArchive.source}`,
    attestationVerified: true,
  };
}

function isSameOrInsidePath(candidatePath, parentPath, platform) {
  let candidate = resolve(candidatePath);
  let parent = resolve(parentPath);
  if (platform === "win32") {
    candidate = candidate.toLowerCase();
    parent = parent.toLowerCase();
  }
  if (candidate === parent) return true;
  const prefix = parent.endsWith(sep) ? parent : `${parent}${sep}`;
  return candidate.startsWith(prefix);
}

function pathTraversesDir(targetPath, forbiddenDir, platform) {
  let prefix = resolve(targetPath);
  while (true) {
    let current = prefix;
    const visited = new Set();
    for (let depth = 0; depth < 40; depth += 1) {
      if (isSameOrInsidePath(current, forbiddenDir, platform)) return true;
      const key = platform === "win32" ? current.toLowerCase() : current;
      if (visited.has(key)) break;
      visited.add(key);
      const stat = lstatPath(current);
      if (!stat || !stat.isSymbolicLink()) break;
      current = resolve(dirname(current), readlinkSync(current));
    }
    const parent = dirname(prefix);
    if (parent === prefix) break;
    prefix = parent;
  }
  return false;
}

function resolveLocalPackageTarget(resolvedPath) {
  const spmTarget = join(resolvedPath, "target", "apple-debug-spm");
  if (existsSync(spmTarget)) {
    return { target: spmTarget, isDebugSpm: true };
  }
  if (existsSync(join(resolvedPath, PACKAGE_SWIFT_NAME))) {
    return { target: resolvedPath, isDebugSpm: false };
  }
  throw new Error(
    `Local Core checkout at ${resolvedPath} has neither ${PACKAGE_SWIFT_NAME} nor target/apple-debug-spm/Package.swift. Build it with "node scripts/ffi/build-apple.mjs --debug" first.`,
  );
}

export function linkLocalCore({
  rootDir = DEFAULT_ROOT,
  localPath,
  cwd = process.cwd(),
  platform = process.platform,
  symlink = symlinkSync,
  rename = renameSync,
  removeBackup = removePath,
  log = console.log,
  warn = console.warn,
} = {}) {
  if (typeof localPath !== "string" || localPath.trim() === "") {
    throw new Error(`Missing path for --local.\n${USAGE}`);
  }
  const resolvedInput = resolve(cwd, localPath);
  const coreDir = resolve(rootDir, CORE_DIR_NAME);

  let inputStat;
  try {
    inputStat = statSync(resolvedInput);
  } catch (error) {
    if (error.code === "ENOENT") {
      throw new Error(`Local Core checkout does not exist: ${resolvedInput}`);
    }
    throw new Error(`Failed to inspect local Core checkout ${resolvedInput}: ${error.message}`);
  }
  if (!inputStat.isDirectory()) {
    throw new Error(`Local Core checkout path is not a directory: ${resolvedInput}`);
  }
  if (pathTraversesDir(resolvedInput, coreDir, platform)) {
    throw new Error(
      `Local Core checkout path (${resolvedInput}) cannot point to or inside ${CORE_DIR_NAME}/.`,
    );
  }

  const { target: mountCandidate, isDebugSpm } = resolveLocalPackageTarget(resolvedInput);
  const mountTarget = lstatPath(mountCandidate)?.isSymbolicLink()
    ? realpathSync(mountCandidate)
    : mountCandidate;
  const existingCoreStat = lstatPath(coreDir);
  if (existingCoreStat && !existingCoreStat.isSymbolicLink()) {
    const realCore = realpathSync(coreDir);
    const realTarget = existsSync(mountTarget) ? realpathSync(mountTarget) : mountTarget;
    if (isSameOrInsidePath(realTarget, realCore, platform)) {
      throw new Error(
        `Local Core checkout path (${resolvedInput}) resolves to or inside ${CORE_DIR_NAME}/.`,
      );
    }
  }

  verifyPackagePayload(mountTarget, { label: "local Core package", exactManifest: false });

  const linkType = platform === "win32" ? "junction" : "dir";
  const tempLinkPath = join(
    rootDir,
    `${CORE_DIR_NAME}.local-tmp-${process.pid}-${randomBytes(6).toString("hex")}`,
  );
  let linked = false;
  try {
    symlink(mountTarget, tempLinkPath, linkType);
    replaceDirectoryAtomically(tempLinkPath, coreDir, {
      renameFn: rename,
      removeFn: removeBackup,
      warn,
    });
    linked = true;
  } finally {
    if (!linked && lstatPath(tempLinkPath)) {
      removePath(tempLinkPath, true);
    }
  }

  log(
    `Linked ${CORE_DIR_NAME} -> ${mountTarget} (${isDebugSpm ? "target/apple-debug-spm " : ""}symlink). Zero files were written inside ${mountTarget}. Note: --check rejects local overrides; to restore the locked release bundle, run "node scripts/core/sync.mjs".`,
  );
  return {
    status: "linked",
    mode: "local",
    target: mountTarget,
    linkType,
  };
}

export function checkCore({ rootDir = DEFAULT_ROOT } = {}) {
  const lock = loadLockfile(rootDir);
  assertSupportedDeploymentTarget(
    lock.assets.macos_arm64_xcframework.macos_deployment_target,
    LOCKFILE_NAME,
    "assets.macos_arm64_xcframework.macos_deployment_target",
  );
  const coreDir = join(rootDir, CORE_DIR_NAME);
  const coreStat = lstatPath(coreDir);

  if (!coreStat) {
    throw new Error(`${CORE_DIR_NAME}/ is missing. ${REMEDIATION}`);
  }
  if (coreStat.isSymbolicLink()) {
    throw new Error(
      `${CORE_DIR_NAME} is a symlink or directory junction (local override is not allowed for --check). ${REMEDIATION}`,
    );
  }
  if (!coreStat.isDirectory()) {
    throw new Error(`${CORE_DIR_NAME} is not a directory. ${REMEDIATION}`);
  }

  const syncState = readSyncState(coreDir);
  if (!syncState.ok) {
    throw new Error(`${syncState.reason}. ${REMEDIATION}`);
  }
  const stateMismatch = describeSyncStateMismatch(syncState.state, lock);
  if (stateMismatch) {
    throw new Error(
      `${CORE_DIR_NAME}/${SYNC_STATE_NAME} does not match ${LOCKFILE_NAME} (${stateMismatch}). ${REMEDIATION}`,
    );
  }

  verifyHydratedCore(coreDir, lock, CORE_DIR_NAME);

  return {
    status: "ok",
    tag: lock.tag,
    version: lock.version,
    commit: lock.commit,
    macosDeploymentTarget: lock.assets.macos_arm64_xcframework.macos_deployment_target,
  };
}

async function main(argv) {
  const parsed = parseArgs(argv);
  if (parsed.mode === "help") {
    console.log(USAGE);
    return;
  }
  if (parsed.mode === "check") {
    const result = checkCore({ rootDir: DEFAULT_ROOT });
    console.log(
      `Verified Core ${result.tag} (${result.commit.slice(0, 12)}) in ${CORE_DIR_NAME}/ (macOS ${result.macosDeploymentTarget}+).`,
    );
    return;
  }
  if (parsed.mode === "update") {
    await updateCore({
      rootDir: DEFAULT_ROOT,
      targetTag: parsed.targetTag,
      noCache: parsed.noCache,
    });
    return;
  }
  if (parsed.mode === "local") {
    linkLocalCore({ rootDir: DEFAULT_ROOT, localPath: parsed.localPath });
    return;
  }
  await syncCore({
    rootDir: DEFAULT_ROOT,
    noCache: parsed.noCache,
    verifyAttestation: parsed.verifyAttestation,
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main(process.argv.slice(2)).catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
