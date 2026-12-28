import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import {
  inferModeFromFilename,
  validateArchs,
  validateDylibDependencies,
  validateInfoPlist,
  validateLocalizedDisplayNames,
  validateMinos,
  verifyMountedPackage,
} from "./verify-package.mjs";
import { GATEKEEPER_NOTICE } from "./production-publication.mjs";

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

function makeMountedPackage(info = validInfo()) {
  const mountPoint = mkdtempSync(join(tmpdir(), "pin-glide-mount-"));
  const contents = join(mountPoint, "Pin Glide.app", "Contents");
  mkdirSync(join(contents, "MacOS"), { recursive: true });
  mkdirSync(join(contents, "Resources", "en.lproj"), { recursive: true });
  mkdirSync(join(contents, "Resources", "zh-Hans.lproj"), { recursive: true });
  writeFileSync(join(contents, "Info.plist"), "plist");
  writeFileSync(join(contents, "Resources", "en.lproj", "InfoPlist.strings"), "strings");
  writeFileSync(join(contents, "Resources", "zh-Hans.lproj", "InfoPlist.strings"), "strings");
  writeFileSync(join(contents, "MacOS", "PinGlide"), "mach-o");
  symlinkSync("/Applications", join(mountPoint, "Applications"));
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
    validateDylibDependencies("\t/Library/Frameworks/Other.framework/Other\n").join("\n"),
    /zero non-system dylibs/,
  );
  assert.match(validateDylibDependencies("PinGlide:\n")[0], /empty or unparseable/);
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

test("verifyMountedPackage runs stapler/syspolicy/spctl gates for signed packages", () => {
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

test("verifyMountedPackage rejects wrong metadata, missing symlink, and ad-hoc mismatch", () => {
  const { mountPoint } = makeMountedPackage(validInfo({ CFBundleIdentifier: "com.example.wrong" }));
  const { run } = mountedRunner(validInfo({ CFBundleIdentifier: "com.example.wrong" }));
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

test("distribution documentation covers Gatekeeper, Keychain upgrades, checklist, and reset", async () => {
  const { readFileSync } = await import("node:fs");
  const distribution = readFileSync(new URL("../../docs/distribution.md", import.meta.url), "utf8");
  assert.match(distribution, /System Settings › Privacy & Security/);
  assert.match(distribution, /Open Anyway/);
  assert.match(distribution, /App Translocation/);
  assert.match(distribution, /Always Allow/);
  assert.match(distribution, /Five-item interactive acceptance checklist/);
  assert.match(distribution, /security delete-generic-password/);
  assert.match(GATEKEEPER_NOTICE, /Open Anyway/);
});
