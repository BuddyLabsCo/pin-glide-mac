import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import {
  installTool,
  installTools,
  loadToolsLock,
  parseCliArgs,
  resolveToolTarget,
  sha256Hex,
  validateToolsLock,
  verifySha256,
} from "./install-tools.mjs";

function makeLockFixture() {
  return {
    schema_version: 1,
    required_xcode_major: 26,
    tools: {
      xcodegen: {
        version: "2.49.1",
        repository: "yonaskolb/XcodeGen",
        tag: "2.49.1",
        targets: {
          "darwin-arm64": {
            platform: "darwin",
            arch: "arm64",
            triple: "arm64-apple-darwin",
            asset: "xcodegen.zip",
            url: "https://example.invalid/xcodegen.zip",
            executable: "xcodegen",
            sha256: "a".repeat(64),
          },
        },
      },
      swiftlint: {
        version: "0.65.1",
        repository: "realm/SwiftLint",
        tag: "0.65.1",
        targets: {
          "darwin-arm64": {
            platform: "darwin",
            arch: "arm64",
            triple: "arm64-apple-darwin",
            asset: "portable_swiftlint.zip",
            url: "https://example.invalid/swiftlint.zip",
            executable: "swiftlint",
            sha256: "b".repeat(64),
          },
        },
      },
    },
  };
}

function makeFetchResponse(bytes, status = 200) {
  return {
    ok: status >= 200 && status < 300,
    status,
    async arrayBuffer() {
      return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
    },
  };
}

test("repository tools.lock.json pins XcodeGen 2.49.1, SwiftLint 0.65.1, and Xcode 26", () => {
  const lock = loadToolsLock();
  validateToolsLock(lock);
  assert.equal(lock.required_xcode_major, 26);
  assert.equal(lock.tools.xcodegen.tag, "2.49.1");
  assert.equal(lock.tools.xcodegen.version, "2.49.1");
  assert.equal(lock.tools.swiftlint.tag, "0.65.1");
  assert.equal(lock.tools.swiftlint.version, "0.65.1");

  const xcodegen = resolveToolTarget(lock, "xcodegen", { platform: "darwin", arch: "arm64" });
  assert.equal(xcodegen.key, "darwin-arm64");
  assert.equal(xcodegen.asset, "xcodegen.zip");
  assert.equal(
    xcodegen.url,
    "https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip",
  );
  assert.equal(
    xcodegen.sha256,
    "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b",
  );

  const swiftlint = resolveToolTarget(lock, "swiftlint", { platform: "darwin", arch: "arm64" });
  assert.equal(swiftlint.key, "darwin-arm64");
  assert.equal(swiftlint.asset, "portable_swiftlint.zip");
  assert.equal(
    swiftlint.url,
    "https://github.com/realm/SwiftLint/releases/download/0.65.1/portable_swiftlint.zip",
  );
  assert.equal(
    swiftlint.sha256,
    "c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0",
  );
});

test("tools lock validation rejects missing required tools, targets, and validators", () => {
  const valid = makeLockFixture();
  assert.doesNotThrow(() => validateToolsLock(valid));
  assert.throws(() => validateToolsLock({ ...valid, schema_version: 2 }), /Unsupported schema_version/);
  assert.throws(
    () => validateToolsLock({ ...valid, required_xcode_major: 0 }),
    /required_xcode_major/,
  );
  const missingTool = structuredClone(valid);
  delete missingTool.tools.swiftlint;
  assert.throws(() => validateToolsLock(missingTool), /Missing tools\["swiftlint"\]/);
  const missingTarget = structuredClone(valid);
  delete missingTarget.tools.xcodegen.targets["darwin-arm64"];
  assert.throws(() => validateToolsLock(missingTarget), /targets\["darwin-arm64"\]/);
  const badDigest = structuredClone(valid);
  badDigest.tools.xcodegen.targets["darwin-arm64"].sha256 = "zz";
  assert.throws(() => validateToolsLock(badDigest), /Invalid SHA-256 digest/);
  assert.throws(
    () => resolveToolTarget(valid, "xcodegen", { platform: "linux", arch: "x64" }),
    /Unsupported host platform\/arch "linux-x64"/,
  );
  assert.throws(() => resolveToolTarget(valid, "unknown", { platform: "darwin", arch: "arm64" }), /Unknown quality tool/);
});

test("verifySha256 rejects mismatched digests", () => {
  const bytes = Buffer.from("pinned-tool");
  const digest = sha256Hex(bytes);
  assert.equal(verifySha256(bytes, digest, "tool"), digest);
  assert.throws(() => verifySha256(bytes, "0".repeat(64), "tool"), /SHA-256 mismatch/);
  assert.throws(() => verifySha256(bytes, "not-a-digest", "tool"), /Invalid expected SHA-256/);
});

test("installTool downloads, verifies SHA-256, copies executable and XcodeGen share files, and reuses marker", async () => {
  const fixture = makeLockFixture();
  const archiveBytes = Buffer.from("fake-xcodegen-archive");
  const sha = sha256Hex(archiveBytes);
  fixture.tools.xcodegen.targets["darwin-arm64"].sha256 = sha;
  const stage = mkdtempSync(join(tmpdir(), "pin-glide-tools-test-"));
  const binDir = join(stage, "quality-tools", "bin");
  const githubPath = join(stage, "github-path");
  let fetchCount = 0;
  const fetchImpl = async () => {
    fetchCount += 1;
    return makeFetchResponse(archiveBytes);
  };
  const extract = ({ extractDir }) => {
    const root = join(extractDir, "xcodegen");
    mkdirSync(join(root, "bin"), { recursive: true });
    mkdirSync(join(root, "share", "xcodegen", "SettingPresets"), { recursive: true });
    writeFileSync(join(root, "bin", "xcodegen"), "#!/bin/sh\necho xcodegen\n");
    writeFileSync(join(root, "share", "xcodegen", "SettingPresets", "base.yml"), "name: base\n");
  };
  try {
    const first = await installTool({
      toolName: "xcodegen",
      lock: fixture,
      platform: "darwin",
      arch: "arm64",
      binDir,
      githubPath,
      fetchImpl,
      extract,
    });
    assert.equal(first.installed, true);
    assert.equal(first.reused, false);
    assert.equal(fetchCount, 1);
    assert.ok(existsSync(join(binDir, "xcodegen")));
    assert.ok(existsSync(join(stage, "quality-tools", "share", "xcodegen", "SettingPresets", "base.yml")));
    assert.ok(existsSync(join(binDir, ".xcodegen.installed.json")));
    const marker = JSON.parse(readFileSync(join(binDir, ".xcodegen.installed.json"), "utf8"));
    assert.equal(marker.executableSha256, sha256Hex(readFileSync(join(binDir, "xcodegen"))));
    assert.equal(
      marker.shareFiles["xcodegen/SettingPresets/base.yml"],
      sha256Hex(readFileSync(join(stage, "quality-tools", "share", "xcodegen", "SettingPresets", "base.yml"))),
    );
    assert.match(readFileSync(githubPath, "utf8"), /quality-tools\/bin/);

    const second = await installTool({
      toolName: "xcodegen",
      lock: fixture,
      platform: "darwin",
      arch: "arm64",
      binDir,
      githubPath,
      fetchImpl,
      extract,
    });
    assert.equal(second.installed, false);
    assert.equal(second.reused, true);
    assert.equal(fetchCount, 1);
    assert.equal(readFileSync(githubPath, "utf8").trim().split("\n").length, 1);

    const staleShare = join(
      stage,
      "quality-tools",
      "share",
      "xcodegen",
      "SettingPresets",
      "stale.yml",
    );
    writeFileSync(staleShare, "stale\n");
    writeFileSync(join(binDir, "xcodegen"), "tampered executable\n");
    const repaired = await installTool({
      toolName: "xcodegen",
      lock: fixture,
      platform: "darwin",
      arch: "arm64",
      binDir,
      githubPath,
      fetchImpl,
      extract,
    });
    assert.equal(repaired.installed, true);
    assert.equal(fetchCount, 2);
    assert.equal(existsSync(staleShare), false);
    assert.equal(readFileSync(join(binDir, "xcodegen"), "utf8"), "#!/bin/sh\necho xcodegen\n");
    const shareFile = join(
      stage,
      "quality-tools",
      "share",
      "xcodegen",
      "SettingPresets",
      "base.yml",
    );
    const executableBeforeShareTamper = readFileSync(join(binDir, "xcodegen"));
    writeFileSync(shareFile, "tampered share\n");
    const shareRepaired = await installTool({
      toolName: "xcodegen",
      lock: fixture,
      platform: "darwin",
      arch: "arm64",
      binDir,
      githubPath,
      fetchImpl,
      extract,
    });
    assert.equal(shareRepaired.installed, true);
    assert.equal(fetchCount, 3);
    assert.equal(readFileSync(shareFile, "utf8"), "name: base\n");
    assert.deepEqual(readFileSync(join(binDir, "xcodegen")), executableBeforeShareTamper);

    rmSync(shareFile);
    const deletedShareRepaired = await installTool({
      toolName: "xcodegen",
      lock: fixture,
      platform: "darwin",
      arch: "arm64",
      binDir,
      githubPath,
      fetchImpl,
      extract,
    });
    assert.equal(deletedShareRepaired.installed, true);
    assert.equal(fetchCount, 4);
    assert.equal(readFileSync(shareFile, "utf8"), "name: base\n");
  } finally {
    rmSync(stage, { recursive: true, force: true });
  }
});

test("installTools rejects tampered downloads before extraction", async () => {
  const fixture = makeLockFixture();
  fixture.tools.swiftlint.targets["darwin-arm64"].sha256 = "f".repeat(64);
  const stage = mkdtempSync(join(tmpdir(), "pin-glide-tools-test-"));
  try {
    await assert.rejects(
      () =>
        installTools({
          tools: ["swiftlint"],
          lock: fixture,
          platform: "darwin",
          arch: "arm64",
          binDir: join(stage, "bin"),
          fetchImpl: async () => makeFetchResponse(Buffer.from("tampered")),
          extract: () => {
            throw new Error("extract must not run for tampered downloads");
          },
        }),
      /SHA-256 mismatch/,
    );
    assert.equal(existsSync(join(stage, "bin", "swiftlint")), false);
    await assert.rejects(
      () => installTools({ tools: ["unknown"], lock: fixture, platform: "darwin", arch: "arm64" }),
      /Unknown quality tool/,
    );
  } finally {
    rmSync(stage, { recursive: true, force: true });
  }
});

test("parseCliArgs parses tool names and path overrides", () => {
  const args = parseCliArgs(
    ["xcodegen", "--bin-dir", "/tmp/bin", "--github-path", "/tmp/path", "--platform", "darwin", "--arch", "arm64"],
    {},
  );
  assert.deepEqual(args.tools, ["xcodegen"]);
  assert.equal(args.binDir, "/tmp/bin");
  assert.equal(args.githubPath, "/tmp/path");
  assert.equal(args.platform, "darwin");
  assert.equal(args.arch, "arm64");
  assert.throws(() => parseCliArgs(["--bogus"], {}), /Unknown option/);
  assert.throws(() => parseCliArgs(["--bin-dir"], {}), /Missing value/);
});
