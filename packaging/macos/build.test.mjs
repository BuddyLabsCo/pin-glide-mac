import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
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
import { fileURLToPath } from "node:url";
import { test } from "node:test";
import { sha256Hex } from "../../scripts/quality/install-tools.mjs";
import {
  DEFAULT_ROOT,
  SIGNING_SECRET_NAMES,
  assertCoreNotLocalSymlink,
  assertSingleDeveloperIdIdentity,
  buildPackage,
  createStagingDirectory,
  defaultRun,
  parseCliArgs,
  redactSecrets,
  resolveSigningMode,
  validateServiceOrigin,
  withCiSigningKeychain,
  writeChecksums,
} from "./build.mjs";

const DECODED_P8_MARKER = "p8-decoded-secret-marker";

function secretEnv(overrides = {}) {
  return {
    APPLE_DEVELOPER_ID_CERT_P12_BASE64: Buffer.from("p12-bytes").toString("base64"),
    APPLE_DEVELOPER_ID_CERT_PASSWORD: "p12-password",
    APPLE_NOTARY_KEY_P8_BASE64: Buffer.from(DECODED_P8_MARKER).toString("base64"),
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
    "https://service.example.com:0",
    "https://service.example.com:65536",
    "https://host name.example.com",
    "https://999.999.999.999",
    "https://[::1",
    "https://[zzz]:8443",
    "https://service.example.com\n",
  ]) {
    assert.throws(
      () => validateServiceOrigin(value),
      new RegExp("PINGLIDE_SERVICE_URL|host|port|origin|whitespace|IPv6|IPv4"),
      value,
    );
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
    () =>
      resolveSigningMode({
        env: {},
        signed: true,
        identity: "Apple Development: Example (TEAM)",
        keychainProfile: "pin-glide-notary",
      }),
    /Developer ID Application/,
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

test("CI Keychain rejects invalid base64 before creating a Keychain", async () => {
  const tempBase = mkdtempSync(join(tmpdir(), "pin-glide-keychain-bad-"));
  const calls = [];
  try {
    await assert.rejects(
      withCiSigningKeychain(
        {
          secrets: {
            p12Base64: "not valid base64!!!",
            p12Password: "password",
            p8Base64: Buffer.from("p8").toString("base64"),
            keyId: "KEYID",
            issuerId: "ISSUER",
          },
          run: (command, args) => {
            calls.push({ command, args });
            return "";
          },
          tmpBase: tempBase,
        },
        async () => {},
      ),
      /APPLE_DEVELOPER_ID_CERT_P12_BASE64 must be valid non-empty base64/,
    );
    assert.equal(calls.some((call) => call.args[0] === "create-keychain"), false);
    assert.deepEqual(readdirSync(tempBase), []);
  } finally {
    rmSync(tempBase, { recursive: true, force: true });
  }
});

test("Developer ID identity selection requires exactly one Developer ID Application identity", () => {
  const id = (sha, name) => `  1) ${sha.repeat(40)} "${name}"`;
  assert.equal(
    assertSingleDeveloperIdIdentity(id("A", "Developer ID Application: Example (TEAM)")),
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

test("redaction removes secret values from error text and defaultRun failures", () => {
  assert.equal(
    redactSecrets("failed with password p12-secret and key", ["p12-secret"]),
    "failed with password [REDACTED] and key",
  );
  assert.throws(
    () =>
      defaultRun("/bin/sh", ["-c", "printf 'token p8-secret-key\\n' >&2; exit 3"], {
        secrets: ["p8-secret-key"],
      }),
    (error) => {
      assert.match(error.message, /\[REDACTED\]/);
      assert.doesNotMatch(error.message, /p8-secret-key/);
      return true;
    },
  );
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
    assert.deepEqual(calls[0].command, "xattr");
    assert.deepEqual(calls[0].args, ["-cr", stageDir]);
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

function prepareBuildRoot({
  versionFile = "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
} = {}) {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-build-"));
  for (const folder of [".core", "Config", "PinGlide.xcodeproj"]) {
    mkdirSync(join(root, folder), { recursive: true });
  }
  writeFileSync(join(root, "Config", "Version.xcconfig"), versionFile);
  return root;
}

function buildRunner(extra = () => undefined) {
  const calls = [];
  const execute = (command, args, options = {}) => {
    calls.push({ command, args, options });
    const custom = extra(command, args, options);
    if (custom !== undefined) return custom;
    if (command === "xcodebuild") {
      const derivedData = args[args.indexOf("-derivedDataPath") + 1];
      const appPath = join(derivedData, "Build", "Products", "Release", "Pin Glide.app");
      mkdirSync(join(appPath, "Contents", "MacOS"), { recursive: true });
      writeFileSync(join(appPath, "Contents", "MacOS", "PinGlide"), "binary");
      return "";
    }
    if (command === "codesign" && args.includes("-dv")) return "Signature=adhoc\n";
    if (command === "hdiutil") {
      const dmgArg = args.find((arg) => arg.endsWith(".dmg"));
      writeFileSync(dmgArg, "dmg-content");
      return "";
    }
    return "";
  };
  return { calls, run: execute };
}

test("buildPackage runs Core sync check, injects service URL, builds unsigned DMG, and emits nested candidate", async () => {
  const root = prepareBuildRoot();
  const outputDir = join(root, "out");
  const { calls, run } = buildRunner();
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
    const checksumText = readFileSync(join(outputDir, "SHA256SUMS.txt"), "utf8");
    assert.deepEqual(candidate, {
      schema_version: 1,
      version: "0.1.0",
      tag: "v0.1.0",
      commit: "c".repeat(40),
      signing_mode: "unsigned",
      dmg: {
        filename: "Pin-Glide-arm64-unsigned.dmg",
        sha256: result.sha256,
        size: "dmg-content".length,
      },
      checksums: {
        filename: "SHA256SUMS.txt",
        sha256: sha256Hex(checksumText),
        size: Buffer.byteLength(checksumText),
      },
    });

    const syncCall = calls.find((call) => call.command === "/node");
    assert.deepEqual(syncCall.args, ["scripts/core/sync.mjs", "--check"]);
    assert.equal(syncCall.options.env.PINGLIDE_SERVICE_URL, "https://service.example.com/");
    const buildCall = calls.find((call) => call.command === "xcodebuild");
    assert.ok(buildCall.args.includes("CODE_SIGNING_ALLOWED=NO"));
    assert.ok(buildCall.args.includes("PINGLIDE_SERVICE_URL=https://service.example.com"));
    assert.equal(buildCall.options.env.PINGLIDE_SERVICE_URL, "https://service.example.com/");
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

test("buildPackage fails fast on invalid --candidate inputs before xcodebuild and honors QUALITY_TOOLS_BIN_DIR", async () => {
  const root = prepareBuildRoot();
  const { calls, run } = buildRunner();
  try {
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out"),
        env: { PINGLIDE_SERVICE_URL: "https://service.example.com" },
        candidate: true,
        commitSha: "short",
        run,
        nodePath: "/node",
      }),
      /--candidate requires a 40-character --commit-sha/,
    );
    assert.equal(calls.length, 0);

    writeFileSync(join(root, "Config", "Version.xcconfig"), "MARKETING_VERSION = nope\n");
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out"),
        env: { PINGLIDE_SERVICE_URL: "https://service.example.com" },
        candidate: true,
        commitSha: "c".repeat(40),
        run,
        nodePath: "/node",
      }),
      /stable SemVer/,
    );
    assert.equal(calls.length, 0);

    writeFileSync(
      join(root, "Config", "Version.xcconfig"),
      "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
    );
    const binDir = join(root, "custom-tools", "bin");
    mkdirSync(binDir, { recursive: true });
    const xcodegen = join(binDir, "xcodegen");
    writeFileSync(xcodegen, "#!/bin/sh\n");
    const result = await buildPackage({
      rootDir: root,
      outputDir: join(root, "out"),
      env: { PINGLIDE_SERVICE_URL: "https://service.example.com", QUALITY_TOOLS_BIN_DIR: binDir },
      run,
      nodePath: "/node",
    });
    assert.equal(result.mode, "unsigned");
    assert.ok(calls.some((call) => call.command === xcodegen));
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("buildPackage cleans derived data when xcodebuild fails", async () => {
  const root = prepareBuildRoot();
  const derived = join(root, "target", "packaging-derived-data");
  mkdirSync(derived, { recursive: true });
  const { run } = buildRunner((command) => {
    if (command === "xcodebuild") throw new Error("compile failed");
    return undefined;
  });
  try {
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out"),
        env: { PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run,
        nodePath: "/node",
      }),
      /compile failed/,
    );
    assert.equal(existsSync(derived), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

function signedBuildRunner({ notaryResponses = [], notaryLog = "{}" } = {}) {
  let submitIndex = 0;
  const { calls, run } = buildRunner((command, args) => {
    if (command === "security") {
      if (args[0] === "list-keychains" && !args.includes("-s")) {
        return '    "/Users/test/login.keychain-db"\n';
      }
      if (args[0] === "find-identity") {
        return `  1) ${"A".repeat(40)} "Developer ID Application: CI (TEAMID)"\n`;
      }
      return "";
    }
    if (command === "xcrun" && args[0] === "notarytool" && args[1] === "submit") {
      const response = notaryResponses[submitIndex] ?? notaryResponses.at(-1) ?? '{"status":"Accepted"}';
      submitIndex += 1;
      if (response instanceof Error) throw response;
      return typeof response === "string" ? response : JSON.stringify(response);
    }
    if (command === "xcrun" && args[0] === "notarytool" && args[1] === "log") {
      if (notaryLog instanceof Error) throw notaryLog;
      return notaryLog;
    }
    return undefined;
  });
  return { calls, run };
}

test("buildPackage signs app with Hardened Runtime, notarizes, and verifies DMG without Hardened Runtime in CI mode", async () => {
  const root = prepareBuildRoot();
  const outputDir = join(root, "out");
  const { calls, run } = signedBuildRunner();
  try {
    const result = await buildPackage({
      rootDir: root,
      outputDir,
      env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
      run,
      nodePath: "/node",
    });
    assert.equal(result.mode, "signed");
    assert.equal(result.dmgFilename, "Pin-Glide-arm64.dmg");
    const appSign = calls.find(
      (call) =>
        call.command === "codesign" &&
        call.args.includes("--sign") &&
        call.args.some((arg) => arg.endsWith("Pin Glide.app")),
    );
    assert.ok(appSign.args.includes("--options"));
    assert.ok(appSign.args.includes("runtime"));
    const dmgSign = calls.find(
      (call) =>
        call.command === "codesign" &&
        call.args.includes("--sign") &&
        call.args.some((arg) => arg.endsWith(".dmg")),
    );
    assert.equal(dmgSign.args.includes("--options"), false);
    const submit = calls.find((call) => call.command === "xcrun" && call.args[1] === "submit");
    assert.ok(submit.args.includes("--wait"));
    assert.equal(submit.args[submit.args.indexOf("--timeout") + 1], "30m");
    assert.ok(submit.args.includes("--key"));
    assert.ok(submit.args.includes("--key-id"));
    assert.ok(submit.args.includes("--issuer"));
    assert.ok(calls.some((call) => call.command === "xcrun" && call.args[1] === "staple"));
    assert.ok(calls.some((call) => call.command === "xcrun" && call.args[1] === "validate"));
    const restore = calls.filter(
      (call) => call.command === "security" && call.args[0] === "list-keychains",
    ).at(-1);
    assert.ok(restore.args.includes("/Users/test/login.keychain-db"));
    assert.ok(calls.some((call) => call.command === "security" && call.args[0] === "delete-keychain"));
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("buildPackage supports local --signed with Keychain profile and never creates a temporary Keychain", async () => {
  const root = prepareBuildRoot();
  const { calls, run } = signedBuildRunner();
  try {
    const result = await buildPackage({
      rootDir: root,
      outputDir: join(root, "out"),
      env: { PINGLIDE_SERVICE_URL: "https://service.example.com" },
      signed: true,
      identity: "Developer ID Application: Local (TEAM)",
      keychainProfile: "local-profile",
      run,
      nodePath: "/node",
    });
    assert.equal(result.mode, "signed");
    assert.equal(result.source, "local");
    assert.equal(
      calls.some((call) => call.command === "security" && call.args[0] === "create-keychain"),
      false,
    );
    const submit = calls.find((call) => call.command === "xcrun" && call.args[1] === "submit");
    assert.equal(submit.args[submit.args.indexOf("--keychain-profile") + 1], "local-profile");
    const dmgSign = calls.find(
      (call) =>
        call.command === "codesign" &&
        call.args.includes("--sign") &&
        call.args.some((arg) => arg.endsWith(".dmg")),
    );
    assert.equal(dmgSign.args.includes("--options"), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("notarization rejects missing, non-Accepted, and failed submissions with logs and secret redaction", async () => {
  const root = prepareBuildRoot();
  try {
    const missingStatus = signedBuildRunner({ notaryResponses: [{ status: null }] });
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out-missing"),
        env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run: missingStatus.run,
        nodePath: "/node",
      }),
      /Notarization status was <missing>/,
    );
    assert.equal(
      missingStatus.calls.some((call) => call.command === "xcrun" && call.args[1] === "staple"),
      false,
    );

    const pemText = DECODED_P8_MARKER;
    const rejected = signedBuildRunner({
      notaryResponses: [{ id: "11111111-2222-3333-4444-555555555555", status: "Invalid" }],
      notaryLog: `{"issues":[{"message":${JSON.stringify(pemText)}}]}`,
    });
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out-rejected"),
        env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run: rejected.run,
        nodePath: "/node",
      }),
      (error) => {
        assert.match(error.message, /Notarization status was Invalid/);
        assert.match(error.message, /Notary log:/);
        assert.doesNotMatch(error.message, /p8-decoded-secret-marker/);
        assert.match(error.message, /\[REDACTED\]/);
        return true;
      },
    );

    const logFailure = signedBuildRunner({
      notaryResponses: [{ id: "11111111-2222-3333-4444-555555555555", status: "Invalid" }],
      notaryLog: new Error("log unavailable"),
    });
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out-log-fail"),
        env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run: logFailure.run,
        nodePath: "/node",
      }),
      /Notarization status was Invalid[\s\S]*Unable to fetch notarytool log/,
    );

    const lineOriented = signedBuildRunner({
      notaryResponses: [
        "id: 11111111-2222-3333-4444-555555555555\nstatus: Invalid\n",
      ],
      notaryLog: '{"issues":[{"message":"line-oriented log"}]}',
    });
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out-line-oriented"),
        env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run: lineOriented.run,
        nodePath: "/node",
      }),
      /Notarization status was Invalid[\s\S]*line-oriented log/,
    );

    const thrownSubmit = signedBuildRunner({
      notaryResponses: [
        new Error(
          `notarytool submit failed\nid: 11111111-2222-3333-4444-555555555555\nstatus: Invalid\n${DECODED_P8_MARKER}`,
        ),
      ],
      notaryLog: `{"issues":[{"message":${JSON.stringify(DECODED_P8_MARKER)}}]}`,
    });
    await assert.rejects(
      buildPackage({
        rootDir: root,
        outputDir: join(root, "out-thrown"),
        env: { ...secretEnv(), PINGLIDE_SERVICE_URL: "https://service.example.com" },
        run: thrownSubmit.run,
        nodePath: "/node",
      }),
      (error) => {
        assert.match(error.message, /Notarization failed for/);
        assert.match(error.message, /Notary log:/);
        assert.doesNotMatch(error.message, /p8-decoded-secret-marker/);
        assert.match(error.message, /\[REDACTED\]/);
        return true;
      },
    );
    assert.equal(
      thrownSubmit.calls.some((call) => call.command === "xcrun" && call.args[1] === "staple"),
      false,
    );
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

test("build CLI supports --help and --validate-service-url", () => {
  const script = fileURLToPath(new URL("./build.mjs", import.meta.url));
  const help = spawnSync(process.execPath, [script, "--help"], { encoding: "utf8" });
  assert.equal(help.status, 0, help.stderr);
  assert.match(help.stdout, /--validate-service-url/);

  const valid = spawnSync(process.execPath, [script, "--validate-service-url"], {
    encoding: "utf8",
    env: { ...process.env, PINGLIDE_SERVICE_URL: "https://service.example.com/" },
  });
  assert.equal(valid.status, 0, valid.stderr);
  assert.match(valid.stdout, /https:\/\/service\.example\.com/);

  const invalid = spawnSync(process.execPath, [script, "--validate-service-url"], {
    encoding: "utf8",
    env: { ...process.env, PINGLIDE_SERVICE_URL: "http://service.example.com" },
  });
  assert.equal(invalid.status, 1);
  assert.match(invalid.stderr, /https:\/\/ origin/);
  assert.equal(DEFAULT_ROOT.endsWith("/"), true);
});
