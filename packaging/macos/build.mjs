import { spawnSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import {
  chmodSync,
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { basename, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { resolveBinDir, sha256Hex } from "../../scripts/quality/install-tools.mjs";
import { requireOptionValue } from "../../scripts/quality/options.mjs";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const SIGNING_SECRET_NAMES = [
  "APPLE_DEVELOPER_ID_CERT_P12_BASE64",
  "APPLE_DEVELOPER_ID_CERT_PASSWORD",
  "APPLE_NOTARY_KEY_P8_BASE64",
  "APPLE_NOTARY_KEY_ID",
  "APPLE_NOTARY_ISSUER_ID",
];
export const DMG_FILENAMES = {
  signed: "Pin-Glide-arm64.dmg",
  unsigned: "Pin-Glide-arm64-unsigned.dmg",
};
export const SHA256SUMS_NAME = "SHA256SUMS.txt";
export const RELEASE_CANDIDATE_NAME = "release-candidate.json";
export const APP_NAME = "Pin Glide.app";
export const EXECUTABLE_NAME = "PinGlide";

const USAGE = `Usage: node packaging/macos/build.mjs [options]
       node packaging/macos/build.mjs --validate-service-url

Options:
  --root <path>              Repository root (default: ${DEFAULT_ROOT})
  --output-dir <path>        Output directory (default: target/packaging-output)
  --unsigned                 Force explicit ad-hoc unsigned packaging
  --signed                   Sign with a local Keychain identity and notarytool profile
  --identity <name>          Local Developer ID Application identity (with --signed)
  --keychain-profile <name>  Local notarytool keychain profile (with --signed)
  --candidate                Emit release-candidate.json alongside the .dmg
  --commit-sha <sha>         Commit SHA recorded in release-candidate.json
  --validate-service-url     Validate PINGLIDE_SERVICE_URL and exit
  -h, --help                 Show this help message`;

export function validateServiceOrigin(value, { allowEmpty = false } = {}) {
  if (typeof value !== "string") {
    throw new Error("PINGLIDE_SERVICE_URL must be a string HTTPS origin.");
  }
  if (value === "") {
    if (allowEmpty) return "";
    throw new Error("PINGLIDE_SERVICE_URL is required and must be an HTTPS origin (https://host[:port]).");
  }
  if (/[\s\r\n]/.test(value)) {
    throw new Error("PINGLIDE_SERVICE_URL must not contain whitespace.");
  }
  if (value.startsWith("https:") && !value.startsWith("https://")) {
    throw new Error(
      "PINGLIDE_SERVICE_URL is not a complete https:// origin (xcconfig treats '//' as a comment, truncating the value to 'https:').",
    );
  }
  if (!value.startsWith("https://")) {
    throw new Error(`PINGLIDE_SERVICE_URL must be an https:// origin (got '${value}').`);
  }
  let rest = value.slice("https://".length);
  if (rest.includes("@")) {
    throw new Error("PINGLIDE_SERVICE_URL must not include userinfo.");
  }
  if (rest.includes("?")) {
    throw new Error("PINGLIDE_SERVICE_URL must be an origin without a query string.");
  }
  if (rest.includes("#")) {
    throw new Error("PINGLIDE_SERVICE_URL must be an origin without a fragment.");
  }
  if (rest.endsWith("/")) rest = rest.slice(0, -1);
  if (rest.includes("/")) {
    throw new Error("PINGLIDE_SERVICE_URL must be an origin without a path.");
  }
  if (!rest) {
    throw new Error("PINGLIDE_SERVICE_URL is missing a host.");
  }

  let host;
  let port = null;
  if (rest.startsWith("[")) {
    const closing = rest.indexOf("]");
    if (closing === -1) {
      throw new Error("PINGLIDE_SERVICE_URL has an unterminated IPv6 literal.");
    }
    host = rest.slice(0, closing + 1);
    const after = rest.slice(closing + 1);
    if (after.startsWith(":")) {
      port = after.slice(1);
    } else if (after) {
      throw new Error("PINGLIDE_SERVICE_URL has unexpected characters after the IPv6 host.");
    }
    const interior = host.slice(1, -1);
    if (!isValidIPv6(interior)) {
      throw new Error(`PINGLIDE_SERVICE_URL has an invalid IPv6 host '${host}'.`);
    }
  } else {
    const colon = rest.indexOf(":");
    if (colon === -1) {
      host = rest;
    } else {
      host = rest.slice(0, colon);
      port = rest.slice(colon + 1);
    }
    if (!host) {
      throw new Error("PINGLIDE_SERVICE_URL is missing a host.");
    }
    if (host.length > 253) {
      throw new Error("PINGLIDE_SERVICE_URL host is too long.");
    }
    const hostnamePattern =
      /^[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*$/;
    if (!hostnamePattern.test(host)) {
      throw new Error(`PINGLIDE_SERVICE_URL has an invalid host '${host}'.`);
    }
    if (/^[0-9.]+$/.test(host)) {
      if (!isValidIPv4(host)) {
        throw new Error(`PINGLIDE_SERVICE_URL has an invalid IPv4 host '${host}'.`);
      }
    }
  }

  if (port !== null) {
    if (!/^[1-9][0-9]{0,4}$/.test(port) || Number.parseInt(port, 10) > 65535) {
      throw new Error(`PINGLIDE_SERVICE_URL has an invalid port '${port}'.`);
    }
  }
  return `https://${host}${port === null ? "" : `:${port}`}`;
}

function isValidIPv4(value) {
  const parts = value.split(".");
  if (parts.length !== 4) return false;
  return parts.every(
    (part) =>
      /^(0|[1-9][0-9]{0,2})$/.test(part) && Number.parseInt(part, 10) <= 255,
  );
}

function isValidIPv6(value) {
  if (!/^[0-9A-Fa-f:]+$/.test(value) || value.includes(":::")) return false;
  const halves = value.split("::");
  if (halves.length > 2) return false;
  const counts = halves.map((half) => (half === "" ? [] : half.split(":")));
  for (const groups of counts) {
    for (const group of groups) {
      if (!/^[0-9A-Fa-f]{1,4}$/.test(group)) return false;
    }
  }
  const total = counts[0].length + (counts[1]?.length ?? 0);
  if (halves.length === 1) return total === 8;
  return total <= 7;
}

export function resolveSigningMode({
  env = process.env,
  signed = false,
  unsigned = false,
  identity = null,
  keychainProfile = null,
} = {}) {
  if (signed && unsigned) {
    throw new Error("--signed and --unsigned are mutually exclusive.");
  }
  const present = SIGNING_SECRET_NAMES.filter(
    (name) => typeof env[name] === "string" && env[name].trim() !== "",
  );
  const missing = SIGNING_SECRET_NAMES.filter((name) => !present.includes(name));
  if (present.length > 0 && present.length < SIGNING_SECRET_NAMES.length) {
    throw new Error(
      `Partial Apple signing Secret configuration: present [${present.join(", ")}], missing [${missing.join(", ")}]. Configure all 5 Secrets or none; zero silent fallback is allowed.`,
    );
  }
  const allSecrets = present.length === SIGNING_SECRET_NAMES.length;
  if (unsigned) {
    if (allSecrets) {
      throw new Error("--unsigned cannot be combined with all 5 Apple signing/notarization Secrets.");
    }
    return { mode: "unsigned", source: "explicit" };
  }
  if (allSecrets) {
    return { mode: "signed", source: "env", secrets: collectSecrets(env) };
  }
  if (signed) return localSignedPlan(identity, keychainProfile);
  return { mode: "unsigned", source: "default" };
}

function localSignedPlan(identity, keychainProfile) {
  if (!identity || !keychainProfile) {
    throw new Error(
      "Local --signed requires both --identity (local Developer ID Application identity) and --keychain-profile (notarytool --keychain-profile).",
    );
  }
  if (!identity.startsWith("Developer ID Application:")) {
    throw new Error(
      `Local --identity must be a Developer ID Application identity (got '${identity}').`,
    );
  }
  return { mode: "signed", source: "local", identity, keychainProfile };
}

function collectSecrets(env) {
  return {
    p12Base64: env.APPLE_DEVELOPER_ID_CERT_P12_BASE64.trim(),
    p12Password: env.APPLE_DEVELOPER_ID_CERT_PASSWORD,
    p8Base64: env.APPLE_NOTARY_KEY_P8_BASE64.trim(),
    keyId: env.APPLE_NOTARY_KEY_ID.trim(),
    issuerId: env.APPLE_NOTARY_ISSUER_ID.trim(),
  };
}

export function redactSecrets(text, secrets = []) {
  let result = String(text ?? "");
  for (const secret of secrets) {
    if (typeof secret !== "string" || secret.length === 0) continue;
    result = result.split(secret).join("[REDACTED]");
  }
  return result;
}

export function defaultRun(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd ?? DEFAULT_ROOT,
    env: options.env ?? process.env,
    encoding: "utf8",
    input: options.input,
    maxBuffer: 128 * 1024 * 1024,
    stdio: [options.input === undefined ? "ignore" : "pipe", "pipe", "pipe"],
  });
  if (result.error) throw result.error;
  const stdout = result.stdout ?? "";
  const stderr = result.stderr ?? "";
  const combined = options.includeStderr ? [stdout, stderr].filter(Boolean).join("\n") : stdout;
  if (result.status !== 0) {
    const detail = redactSecrets(
      [stderr, stdout].filter(Boolean).join("\n").trim(),
      options.secrets ?? [],
    );
    const display = redactSecrets(args.join(" "), options.secrets ?? []);
    throw new Error(
      `${command} ${display} failed (${result.signal ?? result.status})${detail ? `: ${detail}` : ""}`,
    );
  }
  return combined;
}

export function parseKeychainList(output) {
  const paths = [];
  for (const match of String(output ?? "").matchAll(/"([^"]+)"/g)) {
    paths.push(match[1]);
  }
  if (paths.length > 0) return paths;
  return String(output ?? "")
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);
}

export function assertSingleDeveloperIdIdentity(output) {
  const identities = [];
  for (const match of String(output ?? "").matchAll(/^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"/gm)) {
    identities.push({ sha1: match[1], name: match[2] });
  }
  const developerIds = identities.filter((entry) =>
    entry.name.startsWith("Developer ID Application:"),
  );
  if (developerIds.length !== 1) {
    throw new Error(
      `Expected exactly 1 Developer ID Application code signing identity in the temporary Keychain, found ${developerIds.length}.`,
    );
  }
  return developerIds[0].name;
}

export function assertCoreNotLocalSymlink(rootDir = DEFAULT_ROOT) {
  const corePath = join(rootDir, ".core");
  let stat;
  try {
    stat = lstatSync(corePath);
  } catch {
    throw new Error(
      '.core/ is missing. Run "node scripts/core/sync.mjs" before packaging.',
    );
  }
  if (stat.isSymbolicLink()) {
    throw new Error(
      ".core/ is a symlink (--local override); packaging requires the hydrated locked Core package. Run \"node scripts/core/sync.mjs\".",
    );
  }
  if (!stat.isDirectory()) {
    throw new Error(".core/ must be a directory containing the hydrated ReceiverCoreFFI package.");
  }
}

function decodeBase64Strict(value, label) {
  const normalized = String(value ?? "").replace(/\s+/g, "");
  if (
    normalized.length === 0 ||
    normalized.length % 4 !== 0 ||
    !/^[A-Za-z0-9+/]+={0,2}$/.test(normalized)
  ) {
    throw new Error(`${label} must be valid non-empty base64.`);
  }
  const buffer = Buffer.from(normalized, "base64");
  if (buffer.length === 0 || buffer.toString("base64") !== normalized) {
    throw new Error(`${label} must be valid non-empty base64.`);
  }
  return buffer;
}

export async function withCiSigningKeychain(
  {
    secrets,
    run = defaultRun,
    tmpBase = tmpdir(),
    randomPassword = () => randomBytes(24).toString("hex"),
    env = process.env,
  },
  callback,
) {
  const tempDir = mkdtempSync(join(tmpBase, "pin-glide-signing-"));
  chmodSync(tempDir, 0o700);
  const keychainPath = join(tempDir, "signing.keychain-db");
  const p12Path = join(tempDir, "DeveloperID.p12");
  const p8Path = join(tempDir, "AuthKey.p8");
  const keychainPassword = randomPassword();
  let p12Buffer = null;
  let p8Buffer = null;
  let p8Text = "";
  let sensitive = [];
  let originalKeychains = [];
  let created = false;
  let searchListChanged = false;
  let callbackError = null;
  try {
    p12Buffer = decodeBase64Strict(secrets.p12Base64, "APPLE_DEVELOPER_ID_CERT_P12_BASE64");
    p8Buffer = decodeBase64Strict(secrets.p8Base64, "APPLE_NOTARY_KEY_P8_BASE64");
    p8Text = p8Buffer.toString("utf8");
    sensitive = [
      keychainPassword,
      secrets.p12Password,
      secrets.p12Base64,
      secrets.p8Base64,
      secrets.keyId,
      secrets.issuerId,
      p8Text,
    ];
    originalKeychains = parseKeychainList(
      run("security", ["list-keychains", "-d", "user"], { capture: true, env }),
    );
    writeFileSync(p12Path, p12Buffer);
    chmodSync(p12Path, 0o600);
    writeFileSync(p8Path, p8Buffer);
    chmodSync(p8Path, 0o600);

    run("security", ["create-keychain", "-p", keychainPassword, keychainPath], {
      secrets: sensitive,
      env,
    });
    created = true;
    run("security", ["set-keychain-settings", "-lut", "21600", keychainPath], {
      secrets: sensitive,
      env,
    });
    run("security", ["unlock-keychain", "-p", keychainPassword, keychainPath], {
      secrets: sensitive,
      env,
    });
    run(
      "security",
      [
        "import",
        p12Path,
        "-P",
        secrets.p12Password,
        "-k",
        keychainPath,
        "-T",
        "/usr/bin/codesign",
        "-T",
        "/usr/bin/security",
      ],
      { secrets: sensitive, env },
    );
    run(
      "security",
      [
        "set-key-partition-list",
        "-S",
        "apple-tool:,apple:,codesign:",
        "-s",
        "-k",
        keychainPassword,
        keychainPath,
      ],
      { secrets: sensitive, env },
    );
    run("security", ["list-keychains", "-d", "user", "-s", keychainPath, ...originalKeychains], {
      secrets: sensitive,
      env,
    });
    searchListChanged = true;
    const identityOutput = run("security", ["find-identity", "-v", "-p", "codesigning", keychainPath], {
      capture: true,
      secrets: sensitive,
      env,
    });
    const identity = assertSingleDeveloperIdIdentity(identityOutput);
    return await callback({ keychainPath, p8Path, identity, p8Text });
  } catch (error) {
    callbackError = error;
    throw error;
  } finally {
    let cleanupError = null;
    if (searchListChanged) {
      try {
        run("security", ["list-keychains", "-d", "user", "-s", ...originalKeychains], { env });
      } catch (error) {
        cleanupError = error;
      }
    }
    if (created) {
      try {
        run("security", ["delete-keychain", keychainPath], { env });
      } catch (error) {
        cleanupError ??= error;
      }
    }
    rmSync(tempDir, { recursive: true, force: true });
    if (!callbackError && cleanupError) throw cleanupError;
  }
}

function parseNotarySubmission(output) {
  try {
    const parsed = JSON.parse(output);
    if (parsed && typeof parsed === "object") {
      return { id: parsed.id ?? null, status: parsed.status ?? null };
    }
  } catch {
    // Fall back to line-oriented output below.
  }
  const idMatch = /\bid:\s*([0-9a-f-]{36})/i.exec(output) ?? /\b([0-9a-f-]{36})\b/i.exec(output);
  const statusMatch = /\bstatus:\s*([A-Za-z]+)/.exec(output);
  return { id: idMatch?.[1] ?? null, status: statusMatch?.[1] ?? null };
}

function assertSignature(output, expected) {
  if (!output.includes(expected)) {
    throw new Error(`Expected codesign output to contain "${expected}", got: ${output.trim()}`);
  }
}

function removeDSStore(rootDir) {
  if (!existsSync(rootDir)) return;
  for (const entry of readdirSync(rootDir, { withFileTypes: true })) {
    const fullPath = join(rootDir, entry.name);
    if (entry.isDirectory() && !entry.isSymbolicLink()) {
      removeDSStore(fullPath);
    } else if (entry.name === ".DS_Store") {
      rmSync(fullPath, { force: true });
    }
  }
}

export function signAdHocApp({ appPath, run = defaultRun, env = process.env }) {
  run("codesign", ["--force", "--sign", "-", appPath], { env });
  run("codesign", ["--verify", "--deep", "--strict", appPath], { env });
  const details = run("codesign", ["-dv", "--verbose=4", appPath], {
    includeStderr: true,
    capture: true,
    env,
  });
  assertSignature(details, "Signature=adhoc");
  return { mode: "unsigned" };
}

function fetchNotaryLog({ submissionId, authArgs, p8Secrets, run, env }) {
  if (!submissionId) return "";
  try {
    const logDetail = run(
      "xcrun",
      ["notarytool", "log", submissionId, ...authArgs, "--output-format", "json"],
      { capture: true, secrets: p8Secrets, env },
    );
    return `\nNotary log:\n${redactSecrets(logDetail, p8Secrets)}`;
  } catch (logError) {
    return `\nUnable to fetch notarytool log: ${redactSecrets(logError.message, p8Secrets)}`;
  }
}

async function notarizeAndStaple({ dmgPath, authArgs, p8Secrets, run, env = process.env }) {
  const submitArgs = [
    "notarytool",
    "submit",
    dmgPath,
    "--wait",
    "--timeout",
    "30m",
    ...authArgs,
    "--output-format",
    "json",
  ];
  let submitOutput = "";
  try {
    submitOutput = run("xcrun", submitArgs, { capture: true, secrets: p8Secrets, env });
  } catch (error) {
    const parsed = parseNotarySubmission(error.message);
    const logDetail = fetchNotaryLog({
      submissionId: parsed.id,
      authArgs,
      p8Secrets,
      run,
      env,
    });
    throw new Error(
      `Notarization failed for ${basename(dmgPath)}: ${redactSecrets(error.message, p8Secrets)}${logDetail}`,
    );
  }
  const parsed = parseNotarySubmission(submitOutput);
  if (parsed.status !== "Accepted") {
    const logDetail = fetchNotaryLog({
      submissionId: parsed.id,
      authArgs,
      p8Secrets,
      run,
      env,
    });
    throw new Error(
      `Notarization status was ${parsed.status ?? "<missing>"} for ${basename(dmgPath)}${logDetail}`,
    );
  }
  run("xcrun", ["stapler", "staple", dmgPath], { env });
  run("xcrun", ["stapler", "validate", dmgPath], { env });
  return parsed;
}

export function createStagingDirectory({ appPath, stageDir, run = defaultRun, env = process.env }) {
  mkdirSync(stageDir, { recursive: true });
  const stagedApp = join(stageDir, APP_NAME);
  cpSync(appPath, stagedApp, { recursive: true, verbatimSymlinks: true });
  removeDSStore(stageDir);
  run("xattr", ["-cr", stageDir], { env });
  symlinkSync("/Applications", join(stageDir, "Applications"));
  return stagedApp;
}

export function createDeterministicDmg({ stageDir, dmgPath, run = defaultRun, env = process.env }) {
  run(
    "hdiutil",
    [
      "create",
      "-fs",
      "HFS+",
      "-format",
      "UDZO",
      "-volname",
      "Pin Glide",
      "-srcfolder",
      stageDir,
      "-ov",
      dmgPath,
    ],
    { env },
  );
  return dmgPath;
}

export function sha256File(filePath) {
  return sha256Hex(readFileSync(filePath));
}

export function writeChecksums({ outputDir, dmgFilename, sha256 }) {
  const content = `${sha256}  ${dmgFilename}\n`;
  const checksumPath = join(outputDir, SHA256SUMS_NAME);
  writeFileSync(checksumPath, content, "utf8");
  return { checksumPath, content };
}

export function parseVersionXcconfig(text) {
  const match = /^\s*MARKETING_VERSION\s*=\s*(\S+)\s*$/m.exec(text ?? "");
  if (!match) throw new Error("Config/Version.xcconfig is missing MARKETING_VERSION.");
  if (!/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(match[1])) {
    throw new Error(`MARKETING_VERSION '${match[1]}' must be stable SemVer X.Y.Z.`);
  }
  return match[1];
}

export function writeReleaseCandidate({
  outputDir,
  version,
  commitSha,
  mode,
  dmgFilename,
  dmgSha256,
  dmgSize,
  checksumSha256,
  checksumSize,
}) {
  const candidate = {
    schema_version: 1,
    version,
    tag: `v${version}`,
    commit: commitSha,
    signing_mode: mode,
    dmg: { filename: dmgFilename, sha256: dmgSha256, size: dmgSize },
    checksums: {
      filename: SHA256SUMS_NAME,
      sha256: checksumSha256,
      size: checksumSize,
    },
  };
  const candidatePath = join(outputDir, RELEASE_CANDIDATE_NAME);
  writeFileSync(candidatePath, `${JSON.stringify(candidate, null, 2)}\n`, "utf8");
  return { candidatePath, candidate };
}

function ensureXcodeProject({ rootDir, run = defaultRun, env = process.env }) {
  const xcodegen = join(resolveBinDir(env), "xcodegen");
  if (existsSync(xcodegen)) {
    run(xcodegen, ["generate", "--spec", "project.yml"], { cwd: rootDir, env });
    return;
  }
  if (!existsSync(join(rootDir, "PinGlide.xcodeproj"))) {
    throw new Error(
      "PinGlide.xcodeproj is missing and pinned XcodeGen was not found. Run node scripts/quality/install-tools.mjs.",
    );
  }
}

async function signAndNotarizeDmg({
  plan,
  appPath,
  stageDir,
  tempDmgPath,
  run,
  tmpBase,
  env,
}) {
  const signApp = (signArgs, sensitive = []) => {
    run("codesign", ["--force", "--options", "runtime", "--timestamp", ...signArgs, appPath], {
      secrets: sensitive,
      env,
    });
    run("codesign", ["--verify", "--deep", "--strict", "--verbose=2", appPath], {
      secrets: sensitive,
      env,
    });
  };
  const buildUnsignedDmg = () => {
    createStagingDirectory({ appPath, stageDir, run, env });
    createDeterministicDmg({ stageDir, dmgPath: tempDmgPath, run, env });
  };
  const signDmg = (signArgs, sensitive = []) => {
    run("codesign", ["--force", "--timestamp", ...signArgs, tempDmgPath], {
      secrets: sensitive,
      env,
    });
    run("codesign", ["--verify", "--strict", "--verbose=2", tempDmgPath], {
      secrets: sensitive,
      env,
    });
  };

  if (plan.source === "local") {
    signApp(["--sign", plan.identity]);
    buildUnsignedDmg();
    signDmg(["--sign", plan.identity]);
    await notarizeAndStaple({
      dmgPath: tempDmgPath,
      authArgs: ["--keychain-profile", plan.keychainProfile],
      p8Secrets: [],
      run,
      env,
    });
    return;
  }

  await withCiSigningKeychain(
    { secrets: plan.secrets, run, tmpBase, env },
    async ({ keychainPath, p8Path, identity, p8Text }) => {
      const sensitive = [
        plan.secrets.p12Password,
        plan.secrets.p12Base64,
        plan.secrets.p8Base64,
        p8Text,
        plan.secrets.keyId,
        plan.secrets.issuerId,
      ];
      const signArgs = ["--sign", identity, "--keychain", keychainPath];
      signApp(signArgs, sensitive);
      buildUnsignedDmg();
      signDmg(signArgs, sensitive);
      await notarizeAndStaple({
        dmgPath: tempDmgPath,
        authArgs: [
          "--key",
          p8Path,
          "--key-id",
          plan.secrets.keyId,
          "--issuer",
          plan.secrets.issuerId,
        ],
        p8Secrets: sensitive,
        run,
        env,
      });
    },
  );
}

export async function buildPackage({
  rootDir = DEFAULT_ROOT,
  outputDir = join(rootDir, "target", "packaging-output"),
  env = process.env,
  signed = false,
  unsigned = false,
  identity = null,
  keychainProfile = null,
  candidate = false,
  commitSha = null,
  run = defaultRun,
  nodePath = process.execPath,
  xcodebuild = "xcodebuild",
  tmpBase = tmpdir(),
} = {}) {
  const serviceUrl = validateServiceOrigin(env.PINGLIDE_SERVICE_URL);
  assertCoreNotLocalSymlink(rootDir);
  const plan = resolveSigningMode({ env, signed, unsigned, identity, keychainProfile });
  let candidateVersion = null;
  if (candidate) {
    if (!commitSha || !/^[0-9a-f]{40}$/.test(commitSha)) {
      throw new Error("--candidate requires a 40-character --commit-sha.");
    }
    candidateVersion = parseVersionXcconfig(
      readFileSync(join(rootDir, "Config", "Version.xcconfig"), "utf8"),
    );
  }
  const runEnv = { ...process.env, ...env };
  run(nodePath, ["scripts/core/sync.mjs", "--check"], { cwd: rootDir, env: runEnv });
  ensureXcodeProject({ rootDir, run, env: runEnv });

  const derivedDataPath = join(rootDir, "target", "packaging-derived-data");
  const resolvedOutputDir = resolve(outputDir);
  const dmgFilename = DMG_FILENAMES[plan.mode];
  let workspace = null;
  try {
    rmSync(derivedDataPath, { recursive: true, force: true });
    run(
      xcodebuild,
      [
        "-project",
        "PinGlide.xcodeproj",
        "-scheme",
        "PinGlide",
        "-configuration",
        "Release",
        "-destination",
        "platform=macOS,arch=arm64",
        "-derivedDataPath",
        derivedDataPath,
        "CODE_SIGNING_ALLOWED=NO",
        `PINGLIDE_SERVICE_URL=${serviceUrl}`,
        "build",
      ],
      { cwd: rootDir, capture: true, env: runEnv },
    );
    const appPath = join(derivedDataPath, "Build", "Products", "Release", APP_NAME);
    if (!existsSync(appPath)) {
      throw new Error(`Release app was not produced at ${appPath}`);
    }

    mkdirSync(resolvedOutputDir, { recursive: true });
    workspace = mkdtempSync(join(resolvedOutputDir, ".packaging-"));
    chmodSync(workspace, 0o700);
    const stageDir = join(workspace, "stage");
    const tempDmgPath = join(workspace, dmgFilename);
    if (plan.mode === "unsigned") {
      signAdHocApp({ appPath, run, env: runEnv });
      createStagingDirectory({ appPath, stageDir, run, env: runEnv });
      createDeterministicDmg({ stageDir, dmgPath: tempDmgPath, run, env: runEnv });
    } else {
      await signAndNotarizeDmg({
        plan,
        appPath,
        stageDir,
        tempDmgPath,
        run,
        tmpBase,
        env: runEnv,
      });
    }

    const finalDmgPath = join(resolvedOutputDir, dmgFilename);
    renameSync(tempDmgPath, finalDmgPath);
    const dmgSha256 = sha256File(finalDmgPath);
    const { checksumPath, content } = writeChecksums({
      outputDir: resolvedOutputDir,
      dmgFilename,
      sha256: dmgSha256,
    });
    const checksumSha256 = sha256Hex(content);
    let candidateResult = null;
    if (candidate) {
      candidateResult = writeReleaseCandidate({
        outputDir: resolvedOutputDir,
        version: candidateVersion,
        commitSha,
        mode: plan.mode,
        dmgFilename,
        dmgSha256,
        dmgSize: statSync(finalDmgPath).size,
        checksumSha256,
        checksumSize: Buffer.byteLength(content, "utf8"),
      });
    }
    return {
      mode: plan.mode,
      source: plan.source,
      version: candidateResult?.candidate.version ?? null,
      dmgPath: finalDmgPath,
      dmgFilename,
      sha256: dmgSha256,
      checksumPath,
      candidatePath: candidateResult?.candidatePath ?? null,
      serviceUrl,
    };
  } finally {
    if (workspace) rmSync(workspace, { recursive: true, force: true });
    rmSync(derivedDataPath, { recursive: true, force: true });
  }
}

export function parseCliArgs(argv) {
  const parsed = {
    root: DEFAULT_ROOT,
    outputDir: null,
    signed: false,
    unsigned: false,
    identity: null,
    keychainProfile: null,
    candidate: false,
    commitSha: null,
    validateServiceUrl: false,
    help: false,
  };
  const valueOptions = new Set(["root", "output-dir", "identity", "keychain-profile", "commit-sha"]);
  const flagOptions = new Set(["signed", "unsigned", "candidate", "validate-service-url"]);
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "-h" || arg === "--help") {
      parsed.help = true;
      continue;
    }
    if (!arg.startsWith("--")) throw new Error(`Unknown option: ${arg}\n${USAGE}`);
    const name = arg.slice(2);
    if (flagOptions.has(name)) {
      const key = {
        signed: "signed",
        unsigned: "unsigned",
        candidate: "candidate",
        "validate-service-url": "validateServiceUrl",
      }[name];
      parsed[key] = true;
      continue;
    }
    if (!valueOptions.has(name)) throw new Error(`Unknown option: ${arg}\n${USAGE}`);
    const value = requireOptionValue(argv, index, arg);
    index += 1;
    if (name === "root") parsed.root = resolve(value);
    else if (name === "output-dir") parsed.outputDir = resolve(value);
    else if (name === "identity") parsed.identity = value;
    else if (name === "keychain-profile") parsed.keychainProfile = value;
    else if (name === "commit-sha") parsed.commitSha = value;
  }
  return parsed;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    if (args.help) {
      console.log(USAGE);
    } else if (args.validateServiceUrl) {
      const origin = validateServiceOrigin(process.env.PINGLIDE_SERVICE_URL);
      console.log(`Validated PINGLIDE_SERVICE_URL: ${origin}`);
    } else {
      const result = await buildPackage({
        rootDir: args.root,
        outputDir: args.outputDir ?? join(args.root, "target", "packaging-output"),
        env: process.env,
        signed: args.signed,
        unsigned: args.unsigned,
        identity: args.identity,
        keychainProfile: args.keychainProfile,
        candidate: args.candidate,
        commitSha: args.commitSha,
      });
      console.log(`Built ${result.dmgPath} (${result.mode}, sha256 ${result.sha256})`);
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
