import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  inferModeFromFilename,
  parseCliArgs,
  validateArchs,
  validateDylibDependencies,
  validateInfoPlist,
  validateLocalizedDisplayNames,
  validateMinos,
  verifyDmg,
  verifyMountedPackage,
} from "./verify-package.mjs";

function validInfo(overrides = {}) {
  return {
    CFBundleIdentifier: "com.buddylabs.pinglide",
    CFBundleShortVersionString: "0.1.0",
    CFBundleVersion: "0.1.0",
    LSMinimumSystemVersion: "14.0",
    LSUIElement: true,
    NSSupportsSuddenTermination: false,
    NSSupportsAutomaticTermination: false,
    PinGlideServiceURL: "https://service.example.com",
    ...overrides,
  };
}

function populateMountedPackage(mountPoint, info, { symlinkTarget = "/Applications", skipSymlink = false } = {}) {
  const contents = join(mountPoint, "Pin Glide.app", "Contents");
  mkdirSync(join(contents, "MacOS"), { recursive: true });
  mkdirSync(join(contents, "Resources", "en.lproj"), { recursive: true });
  mkdirSync(join(contents, "Resources", "zh-Hans.lproj"), { recursive: true });
  writeFileSync(join(contents, "Info.plist"), "plist");
  writeFileSync(join(contents, "Resources", "en.lproj", "InfoPlist.strings"), "strings");
  writeFileSync(join(contents, "Resources", "zh-Hans.lproj", "InfoPlist.strings"), "strings");
  writeFileSync(join(contents, "MacOS", "PinGlide"), "mach-o");
  if (!skipSymlink) symlinkSync(symlinkTarget, join(mountPoint, "Applications"));
  return { mountPoint, info };
}

function makeMountedPackage(info = validInfo(), options = {}) {
  const mountPoint = mkdtempSync(join(tmpdir(), "pin-glide-mount-"));
  populateMountedPackage(mountPoint, info, options);
  return { mountPoint, info };
}

function mountedRunner(info) {
  const calls = [];
  const run = (command, args) => {
    calls.push({ command, args });
    if (command === "plutil") {
      const path = args.at(-1);
      if (path.endsWith("Info.plist")) return JSON.stringify(info);
      if (path.includes("en.lproj")) return JSON.stringify({ CFBundleDisplayName: "Pin Glide" });
      if (path.includes("zh-Hans.lproj")) return JSON.stringify({ CFBundleDisplayName: "鹊信" });
    }
    if (command === "lipo") return "arm64\n";
    if (command === "vtool") return "Load command 8\n      cmd LC_BUILD_VERSION\n   minos 14.0\n     sdk 26.0\n";
    if (command === "otool") {
      return [
        "mach-o:",
        "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1351.0.0)",
        "\t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit (compatibility version 1.0.0)",
      ].join("\n");
    }
    if (command === "codesign" && args.includes("-dv")) return "CodeDirectory ...\nSignature=adhoc\n";
    return "";
  };
  return { run, calls };
}

test("Info.plist validation enforces the signed package metadata contract", () => {
  assert.deepEqual(
    validateInfoPlist(validInfo(), {
      expectedVersion: "0.1.0",
      expectedServiceUrl: "https://service.example.com",
    }),
    [],
  );
  const violations = validateInfoPlist(
    validInfo({
      CFBundleIdentifier: "com.example.other",
      CFBundleShortVersionString: "0.2.0",
      CFBundleVersion: "0.2.0",
      LSMinimumSystemVersion: "15.0",
      LSUIElement: false,
      NSSupportsSuddenTermination: true,
      NSSupportsAutomaticTermination: true,
      PinGlideServiceURL: "http://service.example.com",
    }),
    { expectedVersion: "0.1.0", expectedServiceUrl: "https://service.example.com" },
  ).join("\n");
  assert.match(violations, /CFBundleIdentifier/);
  assert.match(violations, /CFBundleShortVersionString/);
  assert.match(violations, /CFBundleVersion/);
  assert.match(violations, /LSMinimumSystemVersion/);
  assert.match(violations, /LSUIElement/);
  assert.match(violations, /NSSupportsSuddenTermination/);
  assert.match(violations, /NSSupportsAutomaticTermination/);
  assert.match(violations, /PinGlideServiceURL/);
  assert.match(
    validateInfoPlist(validInfo({ PinGlideServiceURL: "https://service.example.com/" }), {
      expectedVersion: "0.1.0",
    }).join("\n"),
    /exact normalized HTTPS origin/,
  );
  assert.match(
    validateInfoPlist(validInfo(), {
      expectedVersion: "0.1.0",
      expectedServiceUrl: "https://other.example.com",
    }).join("\n"),
    /must exactly match/,
  );
  assert.match(
    validateInfoPlist(validInfo({ PinGlideServiceURL: "" }), { expectedVersion: "0.1.0" }).join("\n"),
    /non-empty HTTPS origin/,
  );
});

test("localized display names, architecture, minos, and static Mach-O checks enforce contracts", () => {
  assert.deepEqual(
    validateLocalizedDisplayNames({
      en: { CFBundleDisplayName: "Pin Glide" },
      "zh-Hans": { CFBundleDisplayName: "鹊信" },
    }),
    [],
  );
  assert.match(
    validateLocalizedDisplayNames({
      en: { CFBundleDisplayName: "Pin Glide Dev" },
      "zh-Hans": { CFBundleDisplayName: "鹊信" },
    })[0],
    /en CFBundleDisplayName/,
  );
  assert.deepEqual(validateArchs("arm64\n"), []);
  assert.match(validateArchs("arm64 x86_64\n")[0], /strictly arm64/);
  assert.deepEqual(validateMinos("minos 14.0\nsdk 26.0\n"), []);
  assert.match(validateMinos("minos 15.0\n")[0], /minos 14\.0/);
  assert.deepEqual(
    validateDylibDependencies(
      [
        "PinGlide:",
        "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)",
        "\t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit (compatibility version 1.0.0)",
      ].join("\n"),
    ),
    [],
  );
  assert.match(
    validateDylibDependencies(
      [
        "PinGlide:",
        "\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)",
        "\t@rpath/libReceiverCoreFFI.dylib (compatibility version 1.0.0)",
      ].join("\n"),
    ).join("\n"),
    /zero non-system dylibs/,
  );
  assert.match(
    validateDylibDependencies("\t/Library/Frameworks/Other.framework/Other (compatibility version 1.0.0)\n").join("\n"),
    /zero non-system dylibs/,
  );
  assert.match(
    validateDylibDependencies(
      "\t/Users/runner/My Lib/libFoo.dylib (compatibility version 1.0.0)\n",
    ).join("\n"),
    /zero non-system dylibs.*My Lib\/libFoo\.dylib/,
  );
  assert.match(validateDylibDependencies("PinGlide:\n")[0], /empty or unparseable/);
  assert.match(
    validateDylibDependencies("PinGlide:\n\tgarbage dependency line\n").join("\n"),
    /Unparseable Mach-O dependency line/,
  );
});

test("verifyMountedPackage validates layout, metadata, Mach-O, and unsigned ad-hoc signature", () => {
  const { mountPoint, info } = makeMountedPackage();
  const { run, calls } = mountedRunner(info);
  try {
    const result = verifyMountedPackage({
      mountPoint,
      mode: "unsigned",
      expectedVersion: "0.1.0",
      expectedServiceUrl: "https://service.example.com",
      run,
    });
    assert.equal(result.info.CFBundleIdentifier, "com.buddylabs.pinglide");
    assert.equal(result.localizedDisplayNames["zh-Hans"].CFBundleDisplayName, "鹊信");
    assert.ok(calls.some((call) => call.command === "lipo"));
    assert.ok(calls.some((call) => call.command === "codesign" && call.args.includes("--verify")));
    assert.equal(calls.some((call) => call.command === "spctl"), false);
  } finally {
    rmSync(mountPoint, { recursive: true, force: true });
  }
});

test("verifyMountedPackage runs syspolicy_check and spctl gates for signed packages", () => {
  assert.equal(inferModeFromFilename("Pin-Glide-arm64-unsigned.dmg"), "unsigned");
  assert.equal(inferModeFromFilename("Pin-Glide-arm64.dmg"), "signed");
  const { mountPoint, info } = makeMountedPackage();
  const { run, calls } = mountedRunner(info);
  try {
    verifyMountedPackage({
      mountPoint,
      mode: "signed",
      expectedVersion: "0.1.0",
      expectedServiceUrl: "https://service.example.com",
      run,
    });
    assert.ok(calls.some((call) => call.command === "syspolicy_check" && call.args[0] === "distribution"));
    assert.ok(
      calls.some(
        (call) =>
          call.command === "spctl" &&
          call.args.includes("--assess") &&
          call.args.includes("--type") &&
          call.args.includes("execute"),
      ),
    );
  } finally {
    rmSync(mountPoint, { recursive: true, force: true });
  }
});

test("verifyMountedPackage rejects wrong metadata, missing/wrong symlink, and ad-hoc mismatch", () => {
  const wrongInfo = validInfo({ CFBundleIdentifier: "com.example.wrong" });
  const { mountPoint } = makeMountedPackage(wrongInfo);
  const { run } = mountedRunner(wrongInfo);
  try {
    assert.throws(
      () =>
        verifyMountedPackage({
          mountPoint,
          mode: "unsigned",
          expectedVersion: "0.1.0",
          expectedServiceUrl: "https://service.example.com",
          run,
        }),
      /CFBundleIdentifier must be com\.buddylabs\.pinglide/,
    );
  } finally {
    rmSync(mountPoint, { recursive: true, force: true });
  }

  const missingLink = makeMountedPackage(validInfo(), { skipSymlink: true });
  const missingRunner = mountedRunner(missingLink.info);
  try {
    assert.throws(
      () =>
        verifyMountedPackage({
          mountPoint: missingLink.mountPoint,
          mode: "unsigned",
          expectedVersion: "0.1.0",
          expectedServiceUrl: "https://service.example.com",
          run: missingRunner.run,
        }),
      /\/Applications symlink is missing/,
    );
  } finally {
    rmSync(missingLink.mountPoint, { recursive: true, force: true });
  }

  const wrongLink = makeMountedPackage(validInfo(), { symlinkTarget: "/tmp" });
  const wrongRunner = mountedRunner(wrongLink.info);
  try {
    assert.throws(
      () =>
        verifyMountedPackage({
          mountPoint: wrongLink.mountPoint,
          mode: "unsigned",
          expectedVersion: "0.1.0",
          expectedServiceUrl: "https://service.example.com",
          run: wrongRunner.run,
        }),
      /\/Applications symlink must point to \/Applications/,
    );
  } finally {
    rmSync(wrongLink.mountPoint, { recursive: true, force: true });
  }

  const second = makeMountedPackage();
  const runner = mountedRunner(second.info);
  const badRun = (command, args) => {
    if (command === "codesign" && args.includes("-dv")) return "Signature=Developer ID\n";
    return runner.run(command, args);
  };
  try {
    assert.throws(
      () =>
        verifyMountedPackage({
          mountPoint: second.mountPoint,
          mode: "unsigned",
          expectedVersion: "0.1.0",
          expectedServiceUrl: "https://service.example.com",
          run: badRun,
        }),
      /Signature=adhoc/,
    );
  } finally {
    rmSync(second.mountPoint, { recursive: true, force: true });
  }
});

test("verifyDmg verifies unsigned images with hdiutil verify and mount/detach cleanup", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-verify-root-"));
  mkdirSync(join(root, "Config"), { recursive: true });
  writeFileSync(
    join(root, "Config", "Version.xcconfig"),
    "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );
  const dmgPath = join(root, "Pin-Glide-arm64-unsigned.dmg");
  writeFileSync(dmgPath, "dmg");
  const info = validInfo();
  const calls = [];
  let mountedPoint = null;
  const mounted = mountedRunner(info);
  const run = (command, args) => {
    calls.push({ command, args });
    if (command === "hdiutil" && args[0] === "verify") return "";
    if (command === "xcrun" && args[0] === "stapler") return "";
    if (command === "hdiutil" && args[0] === "attach") {
      mountedPoint = args[args.indexOf("-mountpoint") + 1];
      populateMountedPackage(mountedPoint, info);
      return "";
    }
    if (command === "hdiutil" && args[0] === "detach") return "";
    return mounted.run(command, args);
  };
  try {
    const result = verifyDmg({
      dmgPath,
      mode: "unsigned",
      rootDir: root,
      expectedServiceUrl: "https://service.example.com",
      run,
      tmpBase: root,
      env: {},
    });
    assert.equal(result.info.CFBundleIdentifier, "com.buddylabs.pinglide");
    assert.ok(calls.some((call) => call.command === "hdiutil" && call.args[0] === "verify"));
    assert.ok(
      calls.some(
        (call) =>
          call.command === "hdiutil" &&
          call.args[0] === "attach" &&
          call.args.includes("-readonly"),
      ),
    );
    assert.ok(calls.some((call) => call.command === "hdiutil" && call.args[0] === "detach"));
    assert.equal(existsSync(mountedPoint), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("verifyDmg runs stapler validate for signed images and detaches on verification failure", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-verify-fail-"));
  mkdirSync(join(root, "Config"), { recursive: true });
  writeFileSync(
    join(root, "Config", "Version.xcconfig"),
    "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );
  const dmgPath = join(root, "Pin-Glide-arm64.dmg");
  writeFileSync(dmgPath, "dmg");
  const info = validInfo({ CFBundleIdentifier: "com.example.bad" });
  const calls = [];
  let mountedPoint = null;
  const mounted = mountedRunner(info);
  const run = (command, args) => {
    calls.push({ command, args });
    if (command === "xcrun" && args[0] === "stapler" && args[1] === "validate") return "";
    if (command === "hdiutil" && args[0] === "verify") return "";
    if (command === "hdiutil" && args[0] === "attach") {
      mountedPoint = args[args.indexOf("-mountpoint") + 1];
      populateMountedPackage(mountedPoint, info);
      return "";
    }
    if (command === "hdiutil" && args[0] === "detach") return "";
    return mounted.run(command, args);
  };
  try {
    assert.throws(
      () =>
        verifyDmg({
          dmgPath,
          mode: "signed",
          rootDir: root,
          expectedServiceUrl: "https://service.example.com",
          run,
          tmpBase: root,
          env: {},
        }),
      /CFBundleIdentifier must be com\.buddylabs\.pinglide/,
    );
    assert.ok(
      calls.some(
        (call) => call.command === "xcrun" && call.args[0] === "stapler" && call.args[1] === "validate",
      ),
    );
    assert.ok(calls.some((call) => call.command === "hdiutil" && call.args[0] === "detach"));
    assert.equal(existsSync(mountedPoint), false);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("parseCliArgs parses --dmg, --candidate-dir, --mode, --root, and --service-url", () => {
  const args = parseCliArgs([
    "--candidate-dir",
    "/tmp/candidate",
    "--mode",
    "unsigned",
    "--root",
    "/tmp/repo",
    "--service-url",
    "https://service.example.com",
  ]);
  assert.equal(args.candidateDir, "/tmp/candidate");
  assert.equal(args.mode, "unsigned");
  assert.equal(args.rootDir, "/tmp/repo");
  assert.equal(args.expectedServiceUrl, "https://service.example.com");
  assert.throws(() => parseCliArgs(["--bogus"]), /Unknown option/);
  assert.throws(() => parseCliArgs(["--dmg"]), /Missing value/);
});

test("verify-package CLI --candidate-dir validates candidate version against root Config/Version.xcconfig", () => {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-cli-root-"));
  const candidateDir = mkdtempSync(join(tmpdir(), "pin-glide-cli-candidate-"));
  const script = fileURLToPath(new URL("./verify-package.mjs", import.meta.url));
  try {
    mkdirSync(join(root, "Config"), { recursive: true });
    writeFileSync(
      join(root, "Config", "Version.xcconfig"),
      "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
    );
    const candidatePath = join(candidateDir, "release-candidate.json");
    writeFileSync(
      candidatePath,
      JSON.stringify({
        version: "0.2.0",
        signing_mode: "unsigned",
        dmg: { filename: "Pin-Glide-arm64-unsigned.dmg" },
      }),
    );
    const mismatch = spawnSync(
      process.execPath,
      [script, "--candidate-dir", candidateDir, "--root", root],
      { encoding: "utf8", env: { ...process.env, PINGLIDE_SERVICE_URL: "" } },
    );
    assert.equal(mismatch.status, 1);
    assert.match(mismatch.stderr, /does not match Config\/Version\.xcconfig 0\.1\.0/);

    writeFileSync(
      candidatePath,
      JSON.stringify({
        version: "0.1.0",
        signing_mode: "unsigned",
        dmg: { filename: "Pin-Glide-arm64-unsigned.dmg" },
      }),
    );
    const missingDmg = spawnSync(
      process.execPath,
      [script, "--candidate-dir", candidateDir, "--root", root],
      { encoding: "utf8", env: { ...process.env, PINGLIDE_SERVICE_URL: "" } },
    );
    assert.equal(missingDmg.status, 1);
    assert.match(missingDmg.stderr, /DMG was not found at .*Pin-Glide-arm64-unsigned\.dmg/);
  } finally {
    rmSync(root, { recursive: true, force: true });
    rmSync(candidateDir, { recursive: true, force: true });
  }
});
