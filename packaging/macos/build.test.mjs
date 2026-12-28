import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import {
  SIGNING_SECRET_NAMES,
  assertCoreNotLocalSymlink,
  assertSingleDeveloperIdIdentity,
  buildPackage,
  createStagingDirectory,
  parseCliArgs,
  redactSecrets,
  resolveSigningMode,
  validateServiceOrigin,
  withCiSigningKeychain,
  writeChecksums,
} from "./build.mjs";

function secretEnv(overrides = {}) {
  return {
    APPLE_DEVELOPER_ID_CERT_P12_BASE64: "cDEy",
    APPLE_DEVELOPER_ID_CERT_PASSWORD: "p12-password",
    APPLE_NOTARY_KEY_P8_BASE64: "cDg=",
    APPLE_NOTARY_KEY_ID: "KEYID123",
    APPLE_NOTARY_ISSUER_ID: "11111111-2222-3333-4444-555555555555",
    ...overrides,
  };
}

test("PINGLIDE_SERVICE_URL accepts only normalized HTTPS origins", () => {
  for (const value of [
    "https://service.example.com",
    "https://service.example.com/",
    "https://service.example.com:8443",
    "https://localhost:9443/",
    "https://127.0.0.1:8443",
    "https://[::1]:8443",
    "https://[2001:db8::1]/",
  ]) {
    assert.equal(validateServiceOrigin(value), value.replace(/\/$/, ""), value);
  }
  assert.throws(() => validateServiceOrigin(""), /required/);
  assert.equal(validateServiceOrigin("", { allowEmpty: true }), "");
  for (const value of [
    "https:",
    "https:/service.example.com",
    "http://service.example.com",
    "https://user:pass@service.example.com",
    "https://service.example.com/v2",
    "https://service.example.com/?x=1",
    "https://service.example.com?x=1",
    "https://service.example.com#frag",
    "https://service.example.com/",
    "https://service.example.com:0",
    "https://service.example.com:65536",
    "https://host name.example.com",
    "https://999.999.999.999",
    "https://[::1",
    "https://[zzz]:8443",
    "https://service.example.com\n",
  ]) {
    if (value === "https://service.example.com/") continue;
    assert.throws(() => validateServiceOrigin(value), new RegExp("PINGLIDE_SERVICE_URL|host|port|origin|whitespace|IPv6|IPv4"), value);
  }
});

test("signing mode is all-or-nothing across the 5 production Secrets", () => {
  assert.deepEqual(resolveSigningMode({ env: {}, signed: false, unsigned: false }), {
    mode: "unsigned",
    source: "default",
  });
  const signed = resolveSigningMode({ env: secretEnv(), signed: false, unsigned: false });
  assert.equal(signed.mode, "signed");
  assert.equal(signed.source, "env");
  assert.equal(signed.secrets.p12Password, "p12-password");

  for (let count = 1; count < 5; count += 1) {
    const env = {};
    for (const name of SIGNING_SECRET_NAMES.slice(0, count)) env[name] = secretEnv()[name];
    assert.throws(
      () => resolveSigningMode({ env }),
      /Partial Apple signing Secret configuration.*zero silent fallback/,
    );
  }

  assert.deepEqual(resolveSigningMode({ env: {}, unsigned: true }), {
    mode: "unsigned",
    source: "explicit",
  });
  assert.throws(() => resolveSigningMode({ env: secretEnv(), unsigned: true }), /cannot be combined/);
  assert.throws(() => resolveSigningMode({ env: {}, signed: true }), /requires both --identity/);
  assert.deepEqual(
    resolveSigningMode({
      env: {},
      signed: true,
      identity: "Developer ID Application: Example (TEAM)",
      keychainProfile: "pin-glide-notary",
    }),
    {
      mode: "signed",
      source: "local",
      identity: "Developer ID Application: Example (TEAM)",
      keychainProfile: "pin-glide-notary",
    },
  );
  assert.throws(
    () => resolveSigningMode({ env: {}, signed: true, unsigned: true }),
    /mutually exclusive/,
  );
});

test("packaging rejects a local --local symlinked .core directory", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-core-"));
  try {
    assert.throws(() => assertCoreNotLocalSymlink(root), /missing/);
    mkdirSync(join(root, ".core"));
    assert.doesNotThrow(() => assertCoreNotLocalSymlink(root));
    rmSync(join(root, ".core"), { recursive: true, force: true });
    const target = join(root, "local-core");
    mkdirSync(target);
    symlinkSync(target, join(root, ".core"));
    assert.equal(lstatSync(join(root, ".core")).isSymbolicLink(), true);
    assert.throws(() => assertCoreNotLocalSymlink(root), /symlink.*--local override/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("temporary CI Keychain cleanup restores the search list and deletes secrets in finally", async () => {
  const tempBase = mkdtempSync(join(tmpdir(), "pin-glide-keychain-test-"));
  const calls = [];
  const run = (command, args) => {
    calls.push({ command, args });
    if (command === "security" && args[0] === "list-keychains" && !args.includes("-s")) {
      return '    "/Users/test/Library/Keychains/login.keychain-db"\n';
    }
    if (command === "security" && args[0] === "find-identity") {
      return [
        `  1) ${"A".repeat(40)} "Developer ID Application: Example (TEAMID)"`,
        `  2) ${"B".repeat(40)} "Apple Development: Example (TEAMID)"`,
        "     2 valid identities found",
      ].join("\n");
    }
    return "";
  };
  try {
    await assert.rejects(
      withCiSigningKeychain(
        {
          secrets: {
            p12Base64: Buffer.from("p12-bytes").toString("base64"),
            p12Password: "p12-secret-password",
            p8Base64: Buffer.from("p8-bytes").toString("base64"),
            keyId: "KEYID123",
            issuerId: "ISSUER123",
          },
          run,
          tmpBase: tempBase,
          randomPassword: () => "keychain-password",
        },
        async ({ keychainPath, p8Path, identity }) => {
          const dir = join(keychainPath, "..");
          assert.equal(statSync(dir).mode & 0o777, 0o700);
          assert.equal(existsSync(p8Path), true);
          assert.ok(keychainPath.endsWith("signing.keychain-db"));
          assert.equal(identity, "Developer ID Application: Example (TEAMID)");
          const importCall = calls.find((call) => call.args[0] === "import");
          assert.ok(importCall.args.includes("-P"));
          assert.ok(importCall.args.includes("-T"));
          const partitionCall = calls.find((call) => call.args[0] === "set-key-partition-list");
          assert.deepEqual(partitionCall.args.slice(1, 4), [
            "-S",
            "apple-tool:,apple:,codesign:",
            "-s",
          ]);
          throw new Error("signing failed");
        },
      ),
      /signing failed/,
    );
    assert.deepEqual(readdirSync(tempBase), []);
    const restore = calls.filter((call) => call.args[0] === "list-keychains").at(-1);
    assert.deepEqual(restore.args, [
      "list-keychains",
      "-d",
      "user",
      "-s",
      "/Users/test/Library/Keychains/login.keychain-db",
    ]);
    assert.ok(calls.some((call) => call.args[0] === "delete-keychain"));
  } finally {
    rmSync(tempBase, { recursive: true, force: true });
  }
});

test("Developer ID identity selection requires exactly one Developer ID Application identity", () => {
  const id = (sha, name) => `  1) ${sha.repeat(40)} "${name}"`;
  assert.equal(
    assertSingleDeveloperIdIdentity(
      id("A", "Developer ID Application: Example (TEAM)"),
    ),
    "Developer ID Application: Example (TEAM)",
  );
  assert.throws(() => assertSingleDeveloperIdIdentity("     0 valid identities found"), /found 0/);
  assert.throws(
    () =>
      assertSingleDeveloperIdIdentity(
        [
          id("A", "Developer ID Application: Example (TEAM)"),
          `  2) ${"B".repeat(40)} "Developer ID Application: Example (TEAM)"`,
        ].join("\n"),
      ),
    /found 2/,
  );
  assert.throws(
    () => assertSingleDeveloperIdIdentity(id("C", "Apple Development: Example (TEAM)")),
    /found 0/,
  );
});

test("redaction removes secret values from error text", () => {
  const redacted = redactSecrets("failed with password p12-secret and key", ["p12-secret"]);
  assert.equal(redacted, "failed with password [REDACTED] and key");
});

test("staging strips .DS_Store, clears xattrs, and creates the /Applications symlink", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-stage-"));
  const appPath = join(root, "Pin Glide.app");
  const stageDir = join(root, "stage");
  mkdirSync(join(appPath, "Contents", "MacOS"), { recursive: true });
  writeFileSync(join(appPath, "Contents", "MacOS", "PinGlide"), "binary");
  writeFileSync(join(appPath, ".DS_Store"), "junk");
  const calls = [];
  const run = (command, args) => {
    calls.push({ command, args });
    return "";
  };
  try {
    createStagingDirectory({ appPath, stageDir, run });
    assert.equal(existsSync(join(stageDir, "Pin Glide.app", ".DS_Store")), false);
    assert.equal(existsSync(join(stageDir, "Pin Glide.app", "Contents", "MacOS", "PinGlide")), true);
    assert.equal(lstatSync(join(stageDir, "Applications")).isSymbolicLink(), true);
    assert.deepEqual(calls[0], { command: "xattr", args: ["-cr", stageDir] });
    const checksum = writeChecksums({
      outputDir: root,
      dmgFilename: "Pin-Glide-arm64-unsigned.dmg",
      sha256: "a".repeat(64),
    });
    assert.equal(
      readFileSync(checksum.checksumPath, "utf8"),
      `${"a".repeat(64)}  Pin-Glide-arm64-unsigned.dmg\n`,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("buildPackage runs Core sync check, injects service URL, builds unsigned DMG, and emits checksums and candidate", async () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-build-"));
  mkdirSync(join(root, ".core"), { recursive: true });
  mkdirSync(join(root, "Config"), { recursive: true });
  mkdirSync(join(root, "PinGlide.xcodeproj"), { recursive: true });
  writeFileSync(
    join(root, "Config", "Version.xcconfig"),
    "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );
  const outputDir = join(root, "out");
  const calls = [];
  const run = (command, args, options = {}) => {
    calls.push({ command, args, options });
    if (command === "/node") return "";
    if (command === "xcodebuild") {
      const derivedData = args[args.indexOf("-derivedDataPath") + 1];
      const appPath = join(derivedData, "Build", "Products", "Release", "Pin Glide.app");
      mkdirSync(join(appPath, "Contents", "MacOS"), { recursive: true });
      writeFileSync(join(appPath, "Contents", "MacOS", "PinGlide"), "binary");
      return "";
    }
    if (command === "codesign" && args.includes("-dv")) {
      return "Signature=adhoc\n";
    }
    if (command === "hdiutil") {
      const dmgArg = args.find((arg) => arg.endsWith(".dmg"));
      writeFileSync(dmgArg, "dmg-content");
      return "";
    }
    return "";
  };
  try {
    const result = await buildPackage({
      rootDir: root,
      outputDir,
      env: { PINGLIDE_SERVICE_URL: "https://service.example.com/" },
      candidate: true,
      commitSha: "c".repeat(40),
      run,
      nodePath: "/node",
    });
    assert.equal(result.mode, "unsigned");
    assert.equal(result.dmgFilename, "Pin-Glide-arm64-unsigned.dmg");
    assert.equal(existsSync(join(outputDir, "Pin-Glide-arm64-unsigned.dmg")), true);
    assert.equal(
      readFileSync(join(outputDir, "SHA256SUMS.txt"), "utf8"),
      `${result.sha256}  Pin-Glide-arm64-unsigned.dmg\n`,
    );
    const candidate = JSON.parse(readFileSync(join(outputDir, "release-candidate.json"), "utf8"));
    assert.equal(candidate.version, "0.1.0");
    assert.equal(candidate.mode, "unsigned");
    assert.equal(candidate.commit_sha, "c".repeat(40));
    assert.equal(candidate.dmg_sha256, result.sha256);

    const syncCall = calls.find((call) => call.command === "/node");
    assert.deepEqual(syncCall.args, ["scripts/core/sync.mjs", "--check"]);
    const buildCall = calls.find((call) => call.command === "xcodebuild");
    assert.ok(buildCall.args.includes("CODE_SIGNING_ALLOWED=NO"));
    assert.ok(buildCall.args.includes("PINGLIDE_SERVICE_URL=https://service.example.com"));
    assert.equal(buildCall.args.includes("POST"), false);
    const hdiutilCall = calls.find((call) => call.command === "hdiutil");
    assert.deepEqual(hdiutilCall.args.slice(0, 8), [
      "create",
      "-fs",
      "HFS+",
      "-format",
      "UDZO",
      "-volname",
      "Pin Glide",
      "-srcfolder",
    ]);
    assert.equal(existsSync(join(root, "target", "packaging-derived-data")), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("parseCliArgs accepts packaging options and rejects unknown flags", () => {
  const args = parseCliArgs([
    "--unsigned",
    "--output-dir",
    "/tmp/out",
    "--candidate",
    "--commit-sha",
    "a".repeat(40),
  ]);
  assert.equal(args.unsigned, true);
  assert.equal(args.outputDir, "/tmp/out");
  assert.equal(args.candidate, true);
  assert.equal(args.commitSha, "a".repeat(40));
  assert.throws(() => parseCliArgs(["--bogus"]), /Unknown option/);
  assert.throws(() => parseCliArgs(["--root"]), /Missing value/);
});
