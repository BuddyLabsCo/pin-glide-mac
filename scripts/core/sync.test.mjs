import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  renameSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import {
  assertSafeArchiveEntries,
  checkCore,
  compareVersions,
  defaultExtractSwiftBindings,
  linkLocalCore,
  loadLockfile,
  parseArgs,
  parseReleaseManifest,
  parseSha256Sums,
  renderDebugPackageSwift,
  replaceDirectoryAtomically,
  resolveCacheDir,
  sha256Hex,
  syncCore,
  updateCore,
  validateLock,
} from "./sync.mjs";

const REPOSITORY = "BuddyLabsCo/pin-glide-receiver-core";
const COMMIT = "a".repeat(40);
const SERVICE_COMMIT = "b".repeat(40);
const ATTESTATION_PREDICATE_TYPE = "https://in-toto.io/attestation/release/v0.2";
const ATTESTATION_ISSUER_SAN = "https://dotcom.releases.github.com";

function makeArchive(seed) {
  const bytes = Buffer.from(`fixture-archive-${seed}`);
  return { bytes, sha256: sha256Hex(bytes), size: bytes.byteLength };
}

function makeLockFixture({
  tag = "v0.1.0",
  deploymentTarget = "14.0",
  xcframeworkArchive = makeArchive("xcframework"),
  swiftArchive = makeArchive("swift"),
} = {}) {
  const version = tag.slice(1);
  return {
    schema_version: 1,
    repository: REPOSITORY,
    tag,
    version,
    commit: COMMIT,
    uniffi_version: "0.33.0",
    service_contract: {
      repository: "BuddyLabsCo/pin-glide-service",
      tag: "v1.0.4",
      commit: SERVICE_COMMIT,
    },
    manifest_sha256: "c".repeat(64),
    assets: {
      macos_arm64_xcframework: {
        filename: `ReceiverCoreFFI-${tag}-macos-arm64.xcframework.zip`,
        sha256: xcframeworkArchive.sha256,
        size: xcframeworkArchive.size,
        target: "aarch64-apple-darwin",
        macos_deployment_target: deploymentTarget,
      },
      swift_bindings: {
        filename: `receiver-core-swift-${tag}.tar.gz`,
        sha256: swiftArchive.sha256,
        size: swiftArchive.size,
        language: "swift",
      },
    },
  };
}

function makeManifestFixture(lock, { deploymentTarget = lock.assets.macos_arm64_xcframework.macos_deployment_target } = {}) {
  return {
    schema_version: 1,
    tag: lock.tag,
    version: lock.version,
    commit: lock.commit,
    rust_toolchain: "1.99.1",
    uniffi_version: lock.uniffi_version,
    service_contract: lock.service_contract,
    assets: {
      rust_source: {
        filename: `receiver-core-source-${lock.tag}.tar.gz`,
        sha256: "d".repeat(64),
        size: 100,
      },
      macos_arm64_xcframework: {
        filename: lock.assets.macos_arm64_xcframework.filename,
        sha256: lock.assets.macos_arm64_xcframework.sha256,
        size: lock.assets.macos_arm64_xcframework.size,
        target: "aarch64-apple-darwin",
        macos_deployment_target: deploymentTarget,
      },
      swift_bindings: {
        filename: lock.assets.swift_bindings.filename,
        sha256: lock.assets.swift_bindings.sha256,
        size: lock.assets.swift_bindings.size,
        language: "swift",
      },
    },
  };
}

function makeTempRoot(lock) {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-core-sync-"));
  writeFileSync(join(root, "core.lock.json"), `${JSON.stringify(lock, null, 2)}\n`);
  return root;
}

function makeFakeExtractors() {
  const extractXcframework = ({ destinationDir }) => {
    const base = join(destinationDir, "ReceiverCoreFFI.xcframework");
    mkdirSync(join(base, "macos-arm64", "Headers"), { recursive: true });
    writeFileSync(
      join(base, "Info.plist"),
      "<plist><string>arm64</string><string>macos</string></plist>",
    );
    writeFileSync(join(base, "macos-arm64", "libreceiver_core_ffi.a"), "fake-static-lib");
    writeFileSync(join(base, "macos-arm64", "Headers", "module.modulemap"), "module FFI {}");
  };
  const extractSwiftBindings = ({ destinationDir }) => {
    writeFileSync(join(destinationDir, "ReceiverCoreFFI.swift"), "public enum CoreFixture {}\n");
  };
  return { extractXcframework, extractSwiftBindings };
}

function makeFetch(responses, calls = []) {
  return async (url, options) => {
    calls.push({ url, headers: options?.headers ?? {} });
    const filename = decodeURIComponent(url.split("/").pop());
    const bytes = responses[filename];
    if (!bytes) {
      return { ok: false, status: 404, async arrayBuffer() { return new ArrayBuffer(0); } };
    }
    return {
      ok: true,
      status: 200,
      async arrayBuffer() {
        return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      },
    };
  };
}

function makeReleaseResponses(lock, extras = {}) {
  const manifest = makeManifestFixture(lock, extras);
  const manifestBytes = Buffer.from(`${JSON.stringify(manifest, null, 2)}\n`);
  const sums = [
    `${manifest.assets.macos_arm64_xcframework.sha256}  ${manifest.assets.macos_arm64_xcframework.filename}`,
    `${manifest.assets.swift_bindings.sha256}  ${manifest.assets.swift_bindings.filename}`,
    `${sha256Hex(manifestBytes)}  release-manifest.json`,
    `${"d".repeat(64)}  receiver-core-source-${lock.tag}.tar.gz`,
  ].join("\n");
  const sumsBytes = Buffer.from(`${sums}\n`);
  const xcframeworkBytes = extras.xcframeworkBytes ?? Buffer.from(`xc-${lock.tag}`);
  const swiftBytes = extras.swiftBytes ?? Buffer.from(`swift-${lock.tag}`);
  return {
    manifest,
    manifestBytes,
    sumsBytes,
    responses: {
      "release-manifest.json": manifestBytes,
      "SHA256SUMS.txt": sumsBytes,
      [manifest.assets.macos_arm64_xcframework.filename]: xcframeworkBytes,
      [manifest.assets.swift_bindings.filename]: swiftBytes,
    },
  };
}

function attestationResponse({ lock, manifestSha256, sumsBytes, assets, override } = {}) {
  const statement = {
    predicateType: ATTESTATION_PREDICATE_TYPE,
    predicate: { repository: REPOSITORY, tag: lock.tag },
    subject: [
      { uri: `pkg:github/${REPOSITORY}@${lock.tag}`, digest: { sha1: lock.commit } },
      { name: "release-manifest.json", digest: { sha256: manifestSha256 } },
      { name: "SHA256SUMS.txt", digest: { sha256: sha256Hex(sumsBytes) } },
      ...assets.map((asset) => ({
        name: asset.filename,
        digest: { sha256: asset.sha256 },
      })),
    ],
  };
  if (override) override(statement);
  return JSON.stringify([
    {
      verificationResult: {
        statement,
        signature: { certificate: { subjectAlternativeName: ATTESTATION_ISSUER_SAN } },
      },
    },
  ]);
}

function makeRunGh({ response, calls = [] }) {
  return (args) => {
    calls.push(args);
    if (args[0] === "release" && args[1] === "verify") return response;
    if (args[0] === "release" && args[1] === "verify-asset") return "";
    throw new Error(`Unexpected gh invocation: ${args.join(" ")}`);
  };
}

function makeEnv(cacheDir) {
  return { PINGLIDE_CORE_CACHE: cacheDir };
}

test("parseArgs accepts documented modes and rejects conflicting flags", () => {
  assert.equal(parseArgs([]).mode, "sync");
  assert.equal(parseArgs(["--no-cache", "--verify-attestation"]).verifyAttestation, true);
  assert.deepEqual(parseArgs(["--update", "v0.2.0"]).targetTag, "v0.2.0");
  assert.equal(parseArgs(["--local", "/tmp/core"]).localPath, "/tmp/core");
  assert.equal(parseArgs(["--check"]).mode, "check");
  assert.throws(() => parseArgs(["--update", "0.2.0"]), /Invalid release tag/);
  assert.throws(() => parseArgs(["--check", "--no-cache"]), /cannot be combined/);
  assert.throws(() => parseArgs(["--local", "/tmp/core", "--verify-attestation"]), /cannot be combined/);
  assert.throws(() => parseArgs(["--bogus"]), /Unknown argument/);
});

test("repository core.lock.json pins receiver-core v0.1.0 and macOS deployment target 14.0", () => {
  const lock = loadLockfile();
  assert.equal(lock.repository, REPOSITORY);
  assert.equal(lock.tag, "v0.1.0");
  assert.equal(lock.version, "0.1.0");
  assert.equal(lock.commit, "a7775d70dd760573878a52121b473229ca6528bd");
  assert.equal(lock.uniffi_version, "0.33.0");
  assert.deepEqual(lock.service_contract, {
    repository: "BuddyLabsCo/pin-glide-service",
    tag: "v1.0.4",
    commit: "a6a2426ffca2fcd00aea67595373195da9e5946c",
  });
  assert.equal(
    lock.manifest_sha256,
    "1d32e0936ea2c4cf3581a6b9a6246899ae1cb823a80c476af814ec6cd96c4a7f",
  );
  assert.deepEqual(lock.assets.macos_arm64_xcframework, {
    filename: "ReceiverCoreFFI-v0.1.0-macos-arm64.xcframework.zip",
    sha256: "5b36b88f757accc8da1ff6882f88635546ceaa57b78fe33eaa6a708c3af114c2",
    size: 13514732,
    target: "aarch64-apple-darwin",
    macos_deployment_target: "14.0",
  });
  assert.deepEqual(lock.assets.swift_bindings, {
    filename: "receiver-core-swift-v0.1.0.tar.gz",
    sha256: "a7864f6c5001d235bbe7124119724b4e5c79995093eacf429db4d0edbe67e0fa",
    size: 20174,
    language: "swift",
  });
});

test("lock validation rejects malformed pins and deployment targets above 14.0", () => {
  const lock = makeLockFixture();
  assert.equal(validateLock(lock).tag, "v0.1.0");
  assert.throws(
    () => validateLock(makeLockFixture({ deploymentTarget: "14.1" })),
    /exceeds the maximum supported macOS deployment target 14\.0/,
  );
  assert.throws(
    () => validateLock({ ...lock, tag: "v0.2.0" }),
    /tag v0\.2\.0 does not match version 0\.1\.0/,
  );
  assert.throws(
    () => validateLock({ ...lock, assets: { ...lock.assets, swift_bindings: { ...lock.assets.swift_bindings, language: "kotlin" } } }),
    /language must be "swift"/,
  );
});

test("renderDebugPackageSwift matches receiver-core build-apple.mjs layout", () => {
  const manifest = renderDebugPackageSwift();
  for (const marker of [
    "// swift-tools-version: 6.0",
    '.macOS(.v14)',
    "name: \"ReceiverCoreFFI\"",
    "name: \"ReceiverCoreFFIBinary\"",
    'path: "ReceiverCoreFFI.xcframework"',
    'path: "Sources/ReceiverCoreFFI"',
  ]) {
    assert.ok(manifest.includes(marker), marker);
  }
});

test("resolveCacheDir honors PINGLIDE_CORE_CACHE, XDG_CACHE_HOME, and macOS fallback", () => {
  assert.equal(
    resolveCacheDir({ env: { PINGLIDE_CORE_CACHE: "/tmp/custom" }, platform: "darwin", homedir: "/Users/dev" }),
    "/tmp/custom",
  );
  assert.equal(
    resolveCacheDir({ env: { XDG_CACHE_HOME: "/tmp/xdg" }, platform: "darwin", homedir: "/Users/dev" }),
    "/tmp/xdg/pin-glide-dev-cache/receiver-core",
  );
  assert.equal(
    resolveCacheDir({ env: {}, platform: "darwin", homedir: "/Users/dev" }),
    "/Users/dev/Library/Caches/pin-glide-dev-cache/receiver-core",
  );
  assert.equal(
    resolveCacheDir({ env: {}, platform: "linux", homedir: "/home/dev" }),
    "/home/dev/.cache/pin-glide-dev-cache/receiver-core",
  );
});

test("compareVersions orders dot-separated versions numerics", () => {
  assert.equal(compareVersions("14.0", "14.0"), 0);
  assert.equal(compareVersions("14.0.1", "14.0"), 1);
  assert.equal(compareVersions("14.0", "14.1"), -1);
  assert.equal(compareVersions("14.10", "14.9"), 1);
});

test("parseSha256Sums and manifest parsing reject bad payloads", () => {
  const entries = parseSha256Sums(`${"a".repeat(64)}  archive.zip\n${"b".repeat(64)} *file.tar.gz\n`);
  assert.equal(entries.get("archive.zip"), "a".repeat(64));
  assert.equal(entries.get("file.tar.gz"), "b".repeat(64));
  assert.throws(() => parseSha256Sums("not-a-digest  file\n"), /Invalid SHA256SUMS\.txt line/);

  const lock = makeLockFixture();
  const manifestBytes = Buffer.from(JSON.stringify(makeManifestFixture(lock)));
  const parsed = parseReleaseManifest(manifestBytes, lock.tag);
  assert.equal(parsed.manifestSha256, sha256Hex(manifestBytes));
  assert.throws(() => parseReleaseManifest(manifestBytes, "v0.2.0"), /tag mismatch/);
  const badBytes = Buffer.from(JSON.stringify(makeManifestFixture(lock, { deploymentTarget: "15.0" })));
  assert.throws(
    () => parseReleaseManifest(badBytes, lock.tag),
    /exceeds the maximum supported macOS deployment target/,
  );
});

test("default sync downloads verifies, hydrates .core, caches archives, and skips idempotently", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const cacheDir = join(root, "cache");
  const responses = {
    [lock.assets.macos_arm64_xcframework.filename]: xcframeworkArchive.bytes,
    [lock.assets.swift_bindings.filename]: swiftArchive.bytes,
  };
  const calls = [];
  const extractors = makeFakeExtractors();
  try {
    const result = await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses, calls),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    assert.equal(result.status, "hydrated");
    assert.equal(result.source, "download/download");
    assert.equal(result.attestationVerified, false);
    assert.equal(calls.length, 2);
    assert.ok(calls.every((call) => call.url.startsWith("https://github.com/")));
    assert.ok(calls.every((call) => !("Authorization" in call.headers)));

    const coreDir = join(root, ".core");
    assert.equal(
      readFileSync(join(coreDir, "Package.swift"), "utf8"),
      renderDebugPackageSwift(),
    );
    assert.ok(existsSync(join(coreDir, "ReceiverCoreFFI.xcframework", "Info.plist")));
    assert.ok(existsSync(join(coreDir, "Sources", "ReceiverCoreFFI", "ReceiverCoreFFI.swift")));
    const state = JSON.parse(readFileSync(join(coreDir, ".sync-state.json"), "utf8"));
    assert.equal(state.mode, "release");
    assert.equal(state.tag, lock.tag);
    assert.equal(state.assets.macos_arm64_xcframework.sha256, xcframeworkArchive.sha256);
    assert.equal(state.assets.swift_bindings.size, swiftArchive.size);

    assert.ok(
      existsSync(join(cacheDir, xcframeworkArchive.sha256, lock.assets.macos_arm64_xcframework.filename)),
    );
    assert.ok(existsSync(join(cacheDir, swiftArchive.sha256, lock.assets.swift_bindings.filename)));

    const check = checkCore({ rootDir: root });
    assert.equal(check.status, "ok");

    const secondCalls = [];
    const second = await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses, secondCalls),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    assert.equal(second.status, "up-to-date");
    assert.equal(secondCalls.length, 0);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("sync attaches GH_TOKEN bearer auth and --no-cache bypasses cache reads, writes, and idempotent skip", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const cacheDir = join(root, "cache");
  const responses = {
    [lock.assets.macos_arm64_xcframework.filename]: xcframeworkArchive.bytes,
    [lock.assets.swift_bindings.filename]: swiftArchive.bytes,
  };
  const extractors = makeFakeExtractors();
  try {
    await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    const cachedXcframeworkPath = join(
      cacheDir,
      xcframeworkArchive.sha256,
      lock.assets.macos_arm64_xcframework.filename,
    );
    assert.ok(existsSync(cachedXcframeworkPath));
    writeFileSync(cachedXcframeworkPath, "corrupted-cache");

    const calls = [];
    const result = await syncCore({
      rootDir: root,
      noCache: true,
      env: { ...makeEnv(cacheDir), GH_TOKEN: "test-token" },
      fetch: makeFetch(responses, calls),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    assert.equal(result.status, "hydrated");
    assert.equal(result.source, "download/download");
    assert.equal(calls.length, 2);
    assert.ok(calls.every((call) => call.headers.Authorization === "Bearer test-token"));
    assert.equal(readFileSync(cachedXcframeworkPath, "utf8"), "corrupted-cache");
    assert.equal(checkCore({ rootDir: root }).status, "ok");

    rmSync(cacheDir, { recursive: true, force: true });
    rmSync(join(root, ".core"), { recursive: true, force: true });
    const freshCalls = [];
    const fresh = await syncCore({
      rootDir: root,
      noCache: true,
      env: { ...makeEnv(cacheDir), GH_TOKEN: "test-token" },
      fetch: makeFetch(responses, freshCalls),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    assert.equal(fresh.source, "download/download");
    assert.equal(freshCalls.length, 2);
    assert.equal(existsSync(cacheDir), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("cache hits are re-verified and corrupted entries are redownloaded", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const cacheDir = join(root, "cache");
  const responses = {
    [lock.assets.macos_arm64_xcframework.filename]: xcframeworkArchive.bytes,
    [lock.assets.swift_bindings.filename]: swiftArchive.bytes,
  };
  const extractors = makeFakeExtractors();
  try {
    await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    rmSync(join(root, ".core"), { recursive: true, force: true });

    const cacheCalls = [];
    const cached = await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses, cacheCalls),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
    assert.equal(cached.source, "cache/cache");
    assert.equal(cacheCalls.length, 0);

    const cachedSwiftPath = join(cacheDir, swiftArchive.sha256, lock.assets.swift_bindings.filename);
    writeFileSync(cachedSwiftPath, "corrupted");
    rmSync(join(root, ".core"), { recursive: true, force: true });
    const repairCalls = [];
    const warnings = [];
    const repaired = await syncCore({
      rootDir: root,
      env: makeEnv(cacheDir),
      fetch: makeFetch(responses, repairCalls),
      ...extractors,
      log: () => {},
      warn: (message) => warnings.push(message),
    });
    assert.equal(repaired.source, "cache/download");
    assert.equal(repairCalls.length, 1);
    assert.ok(warnings.some((message) => message.includes("Ignoring corrupted cached archive")));
    assert.deepEqual(readFileSync(cachedSwiftPath), swiftArchive.bytes);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("download rejects byte size or SHA-256 mismatches", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const responses = {
    [lock.assets.macos_arm64_xcframework.filename]: Buffer.from("tampered-bytes"),
    [lock.assets.swift_bindings.filename]: swiftArchive.bytes,
  };
  try {
    await assert.rejects(
      () =>
        syncCore({
          rootDir: root,
          env: makeEnv(join(root, "cache")),
          fetch: makeFetch(responses),
          ...makeFakeExtractors(),
          log: () => {},
          warn: () => {},
        }),
      /byte size mismatch|SHA-256 mismatch/,
    );
    assert.equal(existsSync(join(root, ".core")), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--verify-attestation validates metadata, deployment target, and both asset attestations", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const { manifest, responses } = makeReleaseResponses(lock, {
    xcframeworkBytes: xcframeworkArchive.bytes,
    swiftBytes: swiftArchive.bytes,
  });
  const lockForMeta = { ...lock, manifest_sha256: sha256Hex(Buffer.from(`${JSON.stringify(manifest, null, 2)}\n`)) };
  writeFileSync(join(root, "core.lock.json"), `${JSON.stringify(lockForMeta, null, 2)}\n`);
  const ghCalls = [];
  const runGh = makeRunGh({
    calls: ghCalls,
    response: attestationResponse({
      lock: lockForMeta,
      manifestSha256: lockForMeta.manifest_sha256,
      sumsBytes: responses["SHA256SUMS.txt"],
      assets: [
        lockForMeta.assets.macos_arm64_xcframework,
        lockForMeta.assets.swift_bindings,
      ],
    }),
  });
  try {
    const result = await syncCore({
      rootDir: root,
      verifyAttestation: true,
      env: makeEnv(join(root, "cache")),
      fetch: makeFetch(responses),
      runGh,
      ...makeFakeExtractors(),
      log: () => {},
      warn: () => {},
    });
    assert.equal(result.attestationVerified, true);
    const verifyCalls = ghCalls.filter((args) => args[1] === "verify");
    const verifyAssetCalls = ghCalls.filter((args) => args[1] === "verify-asset");
    assert.equal(verifyCalls.length, 1);
    assert.equal(verifyAssetCalls.length, 2);
    for (const args of verifyAssetCalls) {
      assert.equal(args[0], "release");
      assert.equal(args[2], "v0.1.0");
      assert.equal(args[4], "-R");
      assert.equal(args[5], REPOSITORY);
    }

    rmSync(join(root, ".core"), { recursive: true, force: true });
    const badGhCalls = [];
    const badRunGh = makeRunGh({
      calls: badGhCalls,
      response: attestationResponse({
        lock: lockForMeta,
        manifestSha256: lockForMeta.manifest_sha256,
        sumsBytes: responses["SHA256SUMS.txt"],
        assets: [
          lockForMeta.assets.macos_arm64_xcframework,
          lockForMeta.assets.swift_bindings,
        ],
        override: (statement) => {
          statement.subject = statement.subject.filter(
            (entry) => entry.name !== lockForMeta.assets.swift_bindings.filename,
          );
        },
      }),
    });
    await assert.rejects(
      () =>
        syncCore({
          rootDir: root,
          verifyAttestation: true,
          env: makeEnv(join(root, "cache")),
          fetch: makeFetch(responses),
          runGh: badRunGh,
          ...makeFakeExtractors(),
          log: () => {},
          warn: () => {},
        }),
      /Attested digest mismatch/,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--update verifies target release, updates core.lock.json, and re-hydrates .core", async () => {
  const oldLock = makeLockFixture({ tag: "v0.1.0" });
  const newXcframework = makeArchive("new-xcframework");
  const newSwift = makeArchive("new-swift");
  const nextLock = {
    ...makeLockFixture({ tag: "v0.2.0", xcframeworkArchive: newXcframework, swiftArchive: newSwift }),
    commit: "e".repeat(40),
  };
  const root = makeTempRoot(oldLock);
  const { manifest, manifestBytes, sumsBytes, responses } = makeReleaseResponses(nextLock, {
    xcframeworkBytes: newXcframework.bytes,
    swiftBytes: newSwift.bytes,
  });
  const effectiveManifestSha = sha256Hex(manifestBytes);
  const effectiveLock = { ...nextLock, manifest_sha256: effectiveManifestSha };
  const ghCalls = [];
  const runGh = makeRunGh({
    calls: ghCalls,
    response: attestationResponse({
      lock: effectiveLock,
      manifestSha256: effectiveManifestSha,
      sumsBytes,
      assets: [effectiveLock.assets.macos_arm64_xcframework, effectiveLock.assets.swift_bindings],
    }),
  });
  try {
    const result = await updateCore({
      rootDir: root,
      targetTag: "v0.2.0",
      env: makeEnv(join(root, "cache")),
      fetch: makeFetch(responses),
      runGh,
      ...makeFakeExtractors(),
      log: () => {},
      warn: () => {},
    });
    assert.equal(result.status, "updated");
    assert.equal(result.tag, "v0.2.0");
    const writtenLock = JSON.parse(readFileSync(join(root, "core.lock.json"), "utf8"));
    assert.equal(writtenLock.tag, "v0.2.0");
    assert.equal(writtenLock.version, "0.2.0");
    assert.equal(writtenLock.commit, "e".repeat(40));
    assert.equal(writtenLock.manifest_sha256, effectiveManifestSha);
    assert.deepEqual(writtenLock.assets, effectiveLock.assets);
    const state = JSON.parse(readFileSync(join(root, ".core", ".sync-state.json"), "utf8"));
    assert.equal(state.tag, "v0.2.0");
    assert.equal(state.commit, "e".repeat(40));
    assert.equal(ghCalls.filter((args) => args[1] === "verify-asset").length, 2);
    assert.equal(writtenLock.assets.macos_arm64_xcframework.macos_deployment_target, "14.0");
    assert.equal(state.assets.macos_arm64_xcframework.macos_deployment_target, "14.0");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--update rejects a release whose macos_deployment_target exceeds 14.0", async () => {
  const oldLock = makeLockFixture({ tag: "v0.1.0" });
  const nextLock = makeLockFixture({ tag: "v0.2.0" });
  const root = makeTempRoot(oldLock);
  const { responses } = makeReleaseResponses(nextLock, { deploymentTarget: "15.0" });
  try {
    await assert.rejects(
      () =>
        updateCore({
          rootDir: root,
          targetTag: "v0.2.0",
          env: makeEnv(join(root, "cache")),
          fetch: makeFetch(responses),
          runGh: () => {
            throw new Error("gh should not run for unsupported deployment target");
          },
          ...makeFakeExtractors(),
          log: () => {},
          warn: () => {},
        }),
      /exceeds the maximum supported macOS deployment target/,
    );
    assert.equal(JSON.parse(readFileSync(join(root, "core.lock.json"), "utf8")).tag, "v0.1.0");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--local symlinks .core without writing inside the checkout, and plain sync restores release", async () => {
  const xcframeworkArchive = makeArchive("xcframework");
  const swiftArchive = makeArchive("swift");
  const lock = makeLockFixture({ xcframeworkArchive, swiftArchive });
  const root = makeTempRoot(lock);
  const localRepo = join(root, "pin-glide-receiver-core");
  const debugSpm = join(localRepo, "target", "apple-debug-spm");
  mkdirSync(join(debugSpm, "Sources", "ReceiverCoreFFI"), { recursive: true });
  writeFileSync(join(debugSpm, "Package.swift"), renderDebugPackageSwift());
  writeFileSync(
    join(debugSpm, "Sources", "ReceiverCoreFFI", "ReceiverCoreFFI.swift"),
    "// debug bindings\n",
  );
  makeFakeExtractors().extractXcframework({ destinationDir: debugSpm });
  const before = readFileSync(join(debugSpm, "Package.swift"), "utf8");
  try {
    const link = linkLocalCore({ rootDir: root, localPath: localRepo, log: () => {}, warn: () => {} });
    assert.equal(link.status, "linked");
    assert.equal(link.target, debugSpm);
    const corePath = join(root, ".core");
    assert.equal(lstatSync(corePath).isSymbolicLink(), true);
    assert.equal(readlinkSync(corePath), debugSpm);
    assert.equal(readFileSync(join(debugSpm, "Package.swift"), "utf8"), before);
    assert.equal(existsSync(join(debugSpm, ".sync-state.json")), false);
    assert.throws(() => checkCore({ rootDir: root }), /symlink or directory junction/);

    const direct = linkLocalCore({ rootDir: root, localPath: debugSpm, log: () => {}, warn: () => {} });
    assert.equal(direct.status, "linked");

    const responses = {
      [lock.assets.macos_arm64_xcframework.filename]: xcframeworkArchive.bytes,
      [lock.assets.swift_bindings.filename]: swiftArchive.bytes,
    };
    await syncCore({
      rootDir: root,
      env: makeEnv(join(root, "cache")),
      fetch: makeFetch(responses),
      ...makeFakeExtractors(),
      log: () => {},
      warn: () => {},
    });
    assert.equal(lstatSync(corePath).isDirectory(), true);
    assert.equal(lstatSync(corePath).isSymbolicLink(), false);
    assert.equal(checkCore({ rootDir: root }).status, "ok");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--local rejects invalid local package checkouts", () => {
  const root = makeTempRoot(makeLockFixture());
  const invalid = join(root, "core");
  mkdirSync(join(invalid, "target", "apple-debug-spm"), { recursive: true });
  try {
    assert.throws(
      () => linkLocalCore({ rootDir: root, localPath: invalid, log: () => {}, warn: () => {} }),
      /Failed to read hydrated local Core package\/Package\.swift/,
    );
    const insideCore = join(root, ".core", "local");
    mkdirSync(insideCore, { recursive: true });
    assert.throws(
      () => linkLocalCore({ rootDir: root, localPath: insideCore, log: () => {}, warn: () => {} }),
      /cannot point to or inside \.core/,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("--check rejects missing, drifted, or invalid hydrated packages", async () => {
  const lock = makeLockFixture();
  const root = makeTempRoot(lock);
  const responses = {
    [lock.assets.macos_arm64_xcframework.filename]: makeArchive("xcframework").bytes,
    [lock.assets.swift_bindings.filename]: makeArchive("swift").bytes,
  };
  const extractors = makeFakeExtractors();
  const rehydrate = () =>
    syncCore({
      rootDir: root,
      env: makeEnv(join(root, "cache")),
      fetch: makeFetch(responses),
      ...extractors,
      log: () => {},
      warn: () => {},
    });
  try {
    assert.throws(() => checkCore({ rootDir: root }), /\.core\/ is missing/);
    await rehydrate();
    assert.equal(checkCore({ rootDir: root }).status, "ok");

    writeFileSync(join(root, ".core", "Package.swift"), "// drifted\n");
    assert.throws(() => checkCore({ rootDir: root }), /drifted from the canonical/);
    await rehydrate();

    const statePath = join(root, ".core", ".sync-state.json");
    const validState = readFileSync(statePath, "utf8");
    rmSync(statePath);
    assert.throws(() => checkCore({ rootDir: root }), /is missing or not a regular file/);
    await rehydrate();
    writeFileSync(statePath, "{bad json");
    assert.throws(() => checkCore({ rootDir: root }), /unreadable or invalid JSON/);
    await rehydrate();
    const driftedState = JSON.parse(validState);
    driftedState.tag = "v9.9.9";
    writeFileSync(statePath, `${JSON.stringify(driftedState, null, 2)}\n`);
    assert.throws(() => checkCore({ rootDir: root }), /does not match core\.lock\.json/);
    await rehydrate();

    rmSync(join(root, ".core", "ReceiverCoreFFI.xcframework", "Info.plist"));
    assert.throws(() => checkCore({ rootDir: root }), /missing Info\.plist/);
    await rehydrate();
    rmSync(
      join(root, ".core", "ReceiverCoreFFI.xcframework", "macos-arm64", "libreceiver_core_ffi.a"),
    );
    assert.throws(() => checkCore({ rootDir: root }), /missing macos-arm64\/libreceiver_core_ffi\.a/);
    await rehydrate();
    writeFileSync(join(root, ".core", "Sources", "ReceiverCoreFFI", "ReceiverCoreFFI.swift"), "");
    assert.throws(() => checkCore({ rootDir: root }), /is empty or not a regular file/);
    await rehydrate();

    const unsupportedLock = {
      ...lock,
      assets: {
        ...lock.assets,
        macos_arm64_xcframework: {
          ...lock.assets.macos_arm64_xcframework,
          macos_deployment_target: "14.1",
        },
      },
    };
    writeFileSync(join(root, "core.lock.json"), `${JSON.stringify(unsupportedLock, null, 2)}\n`);
    assert.throws(
      () => checkCore({ rootDir: root }),
      /exceeds the maximum supported macOS deployment target 14\.0/,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("archive safety checks reject traversal, real tar extraction works, and atomic swap rolls back", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-extract-"));
  try {
    assert.doesNotThrow(() =>
      assertSafeArchiveEntries(
        ["ReceiverCoreFFI.xcframework/Info.plist", "./ReceiverCoreFFI.swift"],
        "fixture.zip",
      ),
    );
    for (const unsafe of ["../evil", "/etc/passwd", "C:\\evil", "a/../../b"]) {
      assert.throws(() => assertSafeArchiveEntries([unsafe], "fixture.zip"), /unsafe path/, unsafe);
    }

    const sourceDir = join(root, "swift-source");
    mkdirSync(sourceDir);
    writeFileSync(join(sourceDir, "ReceiverCoreFFI.swift"), "public enum Fixture {}\n");
    const archivePath = join(root, "receiver-core-swift.tar.gz");
    const tarResult = spawnSync(
      "tar",
      ["-czf", archivePath, "-C", sourceDir, "ReceiverCoreFFI.swift"],
      { encoding: "utf8" },
    );
    assert.equal(tarResult.status, 0, tarResult.stderr);
    const destinationDir = join(root, "swift-output");
    mkdirSync(destinationDir);
    defaultExtractSwiftBindings({ archivePath, destinationDir });
    assert.equal(
      readFileSync(join(destinationDir, "ReceiverCoreFFI.swift"), "utf8"),
      "public enum Fixture {}\n",
    );

    const targetDir = join(root, "target");
    const stageDir = join(root, "stage");
    mkdirSync(targetDir);
    mkdirSync(stageDir);
    writeFileSync(join(targetDir, "marker"), "old");
    writeFileSync(join(stageDir, "marker"), "new");
    assert.throws(
      () =>
        replaceDirectoryAtomically(stageDir, targetDir, {
          renameFn: (source, destination) => {
            if (source === stageDir && destination === targetDir) {
              throw new Error("simulated swap failure");
            }
            renameSync(source, destination);
          },
          removeFn: () => {},
          warn: () => {},
        }),
      /simulated swap failure/,
    );
    assert.equal(readFileSync(join(targetDir, "marker"), "utf8"), "old");
    assert.equal(readFileSync(join(stageDir, "marker"), "utf8"), "new");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
