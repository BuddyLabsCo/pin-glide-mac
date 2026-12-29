import assert from "node:assert/strict";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import {
  collectSwiftFiles,
  countPhysicalLines,
  ffiImportViolations,
  findForbiddenFfiImports,
  parseBuildSettings,
  parseCliArgs,
  projectSwiftPMViolations,
  runBoundariesCheck,
  runProjectCheck,
  runQualityCheck,
  runSourceCheck,
  runStaticChecks,
  runNodeTests,
  runTestGate,
  swiftLineViolations,
  validateBuildSettings,
} from "./check.mjs";

const VALID_PROJECT_YML = `name: PinGlide
packages:
  ReceiverCoreFFI:
    path: .core
targets:
  PinGlide:
    type: application
    platform: macOS
    dependencies:
      - package: ReceiverCoreFFI
        product: ReceiverCoreFFI
`;

function makeRoot(files) {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-check-"));
  for (const [relPath, content] of Object.entries(files)) {
    mkdirSync(dirname(join(root, relPath)), { recursive: true });
    writeFileSync(join(root, relPath), content);
  }
  return root;
}

function makeFakeTools(root) {
  const binDir = join(root, "quality-tools", "bin");
  mkdirSync(binDir, { recursive: true });
  writeFileSync(join(binDir, "swiftlint"), "#!/bin/sh\n");
  writeFileSync(join(binDir, "xcodegen"), "#!/bin/sh\n");
  return binDir;
}

function validBuildSettings(configuration) {
  return {
    ARCHS: "arm64",
    MACOSX_DEPLOYMENT_TARGET: "14.0",
    SWIFT_VERSION: "6.0",
    SWIFT_STRICT_CONCURRENCY: "complete",
    SWIFT_TREAT_WARNINGS_AS_ERRORS: "YES",
    PRODUCT_NAME: "Pin Glide",
    EXECUTABLE_NAME: "PinGlide",
    PRODUCT_BUNDLE_IDENTIFIER:
      configuration === "Release" ? "com.buddylabs.pinglide" : "com.buddylabs.pinglide.dev",
    ENABLE_HARDENED_RUNTIME: configuration === "Release" ? "YES" : "NO",
    CODE_SIGN_ENTITLEMENTS: "",
    PROVISIONING_PROFILE_SPECIFIER: "",
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS: "NO",
  };
}

function settingsOutput(settings) {
  return [
    "Build settings for action build and target PinGlide:",
    ...Object.entries(settings).map(([key, value]) => `    ${key} = ${value}`),
  ].join("\n");
}

test("countPhysicalLines handles CRLF and trailing newlines, and Swift discovery excludes generated trees", () => {
  assert.equal(countPhysicalLines(""), 0);
  assert.equal(countPhysicalLines("a\nb\n"), 2);
  assert.equal(countPhysicalLines("a\r\nb"), 2);
  const root = makeRoot({
    "PinGlide/App/main.swift": "print(1)\n",
    "Tests/PinGlideTests/Example.swift": "import Testing\n",
    ".core/Sources/ReceiverCoreFFI/ReceiverCoreFFI.swift": "// generated\n",
    "PinGlide/Resources/Info.plist": "<plist/>",
  });
  try {
    const files = collectSwiftFiles(root);
    assert.deepEqual(files, ["PinGlide/App/main.swift", "Tests/PinGlideTests/Example.swift"]);
    const violations = swiftLineViolations({ rootDir: root });
    assert.equal(violations.checkedCount, 2);
    assert.deepEqual(violations.violations, []);
    writeFileSync(join(root, "PinGlide/App/Long.swift"), `${"x\n".repeat(501)}`);
    const tooLong = swiftLineViolations({ rootDir: root });
    assert.match(tooLong.violations[0], /501 physical lines/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("import ReceiverCoreFFI is only allowed in PinGlide/Core and Tests/PinGlideFFISmokeTests", () => {
  const root = makeRoot({
    "PinGlide/Core/ServiceOrigin.swift": "import ReceiverCoreFFI\n",
    "PinGlide/UI/Bad.swift": "import ReceiverCoreFFI\n",
    "Tests/PinGlideFFISmokeTests/Smoke.swift": "@testable import ReceiverCoreFFI\n",
    "Tests/PinGlideTests/Bad.swift": "import ReceiverCoreFFI.Submodule\n",
    "PinGlide/App/Comment.swift": [
      "// import ReceiverCoreFFI",
      "/* import ReceiverCoreFFI */",
      'let text = "do not import ReceiverCoreFFI"',
      'let raw = #"also do not import ReceiverCoreFFI"#',
      'let rawMultiline = ##"""',
      "import ReceiverCoreFFI",
      '"""##',
      'let multiline = """',
      "some text import ReceiverCoreFFI",
      '"""',
      "",
    ].join("\n"),
    "PinGlide/App/Semicolon.swift": "let x = 1;import ReceiverCoreFFI\n",
  });
  try {
    const result = ffiImportViolations({ rootDir: root });
    assert.equal(result.ok, false);
    assert.equal(result.violations.length, 3);
    assert.match(result.violations[0], /PinGlide\/App\/Semicolon\.swift:1/);
    assert.match(result.violations[1], /PinGlide\/UI\/Bad\.swift:1/);
    assert.match(result.violations[2], /Tests\/PinGlideTests\/Bad\.swift:1/);
    assert.deepEqual(findForbiddenFfiImports("// import ReceiverCoreFFI\n", "x.swift"), []);
    assert.deepEqual(
      findForbiddenFfiImports('let msg = "do not import ReceiverCoreFFI"\n', "x.swift"),
      [],
    );
    assert.deepEqual(
      findForbiddenFfiImports('let raw = #"import ReceiverCoreFFI"#\n', "x.swift"),
      [],
    );
    assert.deepEqual(
      findForbiddenFfiImports('let text = """\nimport ReceiverCoreFFI\n"""\n', "x.swift"),
      [],
    );
    assert.match(
      findForbiddenFfiImports("@testable import ReceiverCoreFFI\n", "x.swift")[0],
      /x\.swift:1/,
    );
    assert.match(
      findForbiddenFfiImports("let x = 1;import ReceiverCoreFFI\n", "x.swift")[0],
      /x\.swift:1/,
    );
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("project.yml must declare only the local .core ReceiverCoreFFI SwiftPM package", () => {
  assert.deepEqual(projectSwiftPMViolations(VALID_PROJECT_YML), []);
  assert.deepEqual(
    projectSwiftPMViolations(VALID_PROJECT_YML.replace("path: .core", "path: ./.core/")),
    [],
  );
  assert.match(
    projectSwiftPMViolations(VALID_PROJECT_YML.replace("path: .core", "url: https://example.invalid/pkg.git"))[0],
    /remote "url" package|must declare only "path: \.core"|must use path \.core/,
  );
  assert.match(
    projectSwiftPMViolations(
      VALID_PROJECT_YML.replace(
        "packages:\n",
        "packages:\n  ThirdParty:\n    url: https://example.invalid/third.git\n",
      ),
    ).join("\n"),
    /unapproved SwiftPM package "ThirdParty"/,
  );
  assert.match(
    projectSwiftPMViolations(VALID_PROJECT_YML.replace("path: .core", "path: vendor/core"))[0],
    /must use path \.core/,
  );
  assert.match(
    projectSwiftPMViolations(VALID_PROJECT_YML.replace("package: ReceiverCoreFFI", "package: Other"))[0],
    /unapproved SwiftPM package "Other"/,
  );
  assert.match(
    projectSwiftPMViolations("name: PinGlide\ntargets: {}\n")[0],
    /missing packages section/,
  );
  assert.match(
    projectSwiftPMViolations(
      VALID_PROJECT_YML.replace(
        "packages:\n",
        'packages:\n  ThirdParty: { url: "https://example.com" }\n',
      ),
    ).join("\n"),
    /unapproved SwiftPM package "ThirdParty"/,
  );
  assert.match(
    projectSwiftPMViolations(
      VALID_PROJECT_YML.replace(
        "packages:\n",
        'packages:\n  "ThirdParty":\n    path: vendor/other\n',
      ),
    ).join("\n"),
    /unapproved SwiftPM package "ThirdParty"/,
  );
  for (const field of [
    "github: example/other",
    "minVersion: 1.0.0",
    "minorVersion: 1.0.0",
    "url: https://example.invalid/other.git",
  ]) {
    assert.match(
      projectSwiftPMViolations(
        VALID_PROJECT_YML.replace("path: .core", field),
      ).join("\n"),
      /must declare only "path: \.core"/,
      field,
    );
  }
  assert.match(
    projectSwiftPMViolations(
      VALID_PROJECT_YML.replace("- package: ReceiverCoreFFI", "- { package: Other, product: Other }"),
    ).join("\n"),
    /unapproved SwiftPM package "Other"/,
  );
  assert.match(
    projectSwiftPMViolations(
      VALID_PROJECT_YML.replace("- package: ReceiverCoreFFI", '- package: "Other"'),
    ).join("\n"),
    /unapproved SwiftPM package "Other"/,
  );
  assert.deepEqual(
    projectSwiftPMViolations(
      "name: PinGlide\npackages:\n    ReceiverCoreFFI:\n        path: ./.core\n",
    ),
    [],
  );
});

test("validateBuildSettings enforces arch, deployment target, Swift 6, strict concurrency, and identities", () => {
  assert.deepEqual(validateBuildSettings(validBuildSettings("Debug"), { configuration: "Debug" }), []);
  assert.deepEqual(validateBuildSettings(validBuildSettings("Release"), { configuration: "Release" }), []);

  const wrong = {
    ...validBuildSettings("Debug"),
    ARCHS: "arm64 x86_64",
    MACOSX_DEPLOYMENT_TARGET: "15.0",
    SWIFT_VERSION: "5.0",
    SWIFT_STRICT_CONCURRENCY: "minimal",
    SWIFT_TREAT_WARNINGS_AS_ERRORS: "NO",
    PRODUCT_BUNDLE_IDENTIFIER: "com.buddylabs.pinglide",
  };
  const violations = validateBuildSettings(wrong, { configuration: "Debug" }).join("\n");
  assert.match(violations, /ARCHS must be arm64/);
  assert.match(violations, /MACOSX_DEPLOYMENT_TARGET must be 14\.0/);
  assert.match(violations, /SWIFT_VERSION must be 6\.0/);
  assert.match(violations, /SWIFT_STRICT_CONCURRENCY must be complete/);
  assert.match(violations, /SWIFT_TREAT_WARNINGS_AS_ERRORS must be YES/);
  assert.match(violations, /PRODUCT_BUNDLE_IDENTIFIER for Debug/);

  const release = {
    ...validBuildSettings("Release"),
    ENABLE_HARDENED_RUNTIME: "NO",
    CODE_SIGN_ENTITLEMENTS: "PinGlide/Resources/Entitlements.plist",
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS: "YES",
  };
  const releaseViolations = validateBuildSettings(release, { configuration: "Release" }).join("\n");
  assert.match(releaseViolations, /ENABLE_HARDENED_RUNTIME must be YES/);
  assert.match(releaseViolations, /must not declare CODE_SIGN_ENTITLEMENTS/);
  assert.match(releaseViolations, /CODE_SIGN_INJECT_BASE_ENTITLEMENTS must be NO/);
});

test("parseBuildSettings extracts xcodebuild showBuildSettings pairs", () => {
  const parsed = parseBuildSettings(settingsOutput(validBuildSettings("Debug")));
  assert.equal(parsed.ARCHS, "arm64");
  assert.equal(parsed.PRODUCT_NAME, "Pin Glide");
});

test("runSourceCheck invokes swift format, pinned SwiftLint, and enforces the 500-line cap", () => {
  const root = makeRoot({
    "PinGlide/App/main.swift": "print(1)\n",
    "Tests/PinGlideTests/A.swift": "import Testing\n",
  });
  const binDir = makeFakeTools(root);
  const calls = [];
  const run = (command, args, options) => {
    calls.push({ command, args, options });
    return "";
  };
  try {
    const result = runSourceCheck({ rootDir: root, run, binDir });
    assert.equal(result.checkedSwiftFiles, 2);
    assert.equal(calls[0].command, "xcrun");
    assert.deepEqual(calls[0].args.slice(0, 3), ["swift", "format", "lint"]);
    assert.ok(calls[0].args.includes("--strict"));
    assert.ok(calls[1].command.endsWith("swiftlint"));
    assert.deepEqual(calls[1].args, ["lint", "--strict", "--config", ".swiftlint.yml"]);

    writeFileSync(join(root, "PinGlide/App/Long.swift"), `${"x\n".repeat(501)}`);
    assert.throws(() => runSourceCheck({ rootDir: root, run, binDir }), /501 physical lines/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("runStaticChecks and runBoundariesCheck enforce imports, project.yml, and core sync check", () => {
  const root = makeRoot({
    "PinGlide/App/main.swift": "print(1)\n",
    "PinGlide/Core/ServiceOrigin.swift": "import ReceiverCoreFFI\n",
    "project.yml": VALID_PROJECT_YML,
  });
  try {
    const staticResult = runStaticChecks({ rootDir: root });
    assert.equal(staticResult.checkedSwiftFiles, 2);

    const calls = [];
    const run = (command, args, options) => {
      calls.push({ command, args, options });
      return "";
    };
    const boundaryResult = runBoundariesCheck({ rootDir: root, run, nodePath: "/node" });
    assert.equal(boundaryResult.checkedImportFiles, 1);
    assert.equal(calls.length, 1);
    assert.equal(calls[0].command, "/node");
    assert.deepEqual(calls[0].args, ["scripts/core/sync.mjs", "--check"]);

    writeFileSync(join(root, "PinGlide/App/Bad.swift"), "import ReceiverCoreFFI\n");
    assert.throws(() => runBoundariesCheck({ rootDir: root, run, nodePath: "/node" }), /PinGlide\/App\/Bad\.swift/);
    writeFileSync(join(root, "project.yml"), "name: PinGlide\n");
    assert.throws(() => runStaticChecks({ rootDir: root }), /missing packages section/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("runProjectCheck generates with pinned XcodeGen and validates Debug and Release settings", () => {
  const root = makeRoot({ "project.yml": VALID_PROJECT_YML });
  const binDir = makeFakeTools(root);
  const calls = [];
  const run = (command, args, options) => {
    calls.push({ command, args, options });
    if (args.includes("-showBuildSettings")) {
      const configuration = args[args.indexOf("-configuration") + 1];
      return settingsOutput(validBuildSettings(configuration));
    }
    return "";
  };
  try {
    const result = runProjectCheck({ rootDir: root, run, binDir });
    assert.deepEqual(result.checkedConfigurations, ["Debug", "Release"]);
    assert.equal(calls.length, 3);
    assert.ok(calls[0].command.endsWith("xcodegen"));
    assert.deepEqual(calls[0].args, ["generate", "--spec", "project.yml"]);
    assert.equal(calls[1].command, "xcodebuild");
    assert.ok(calls[1].args.includes("Debug"));
    assert.ok(calls[1].args.includes("-target"));
    assert.equal(calls[1].args[calls[1].args.indexOf("-target") + 1], "PinGlide");
    assert.ok(calls[2].args.includes("Release"));

    const badRun = (command, args) =>
      args.includes("-showBuildSettings") ? settingsOutput({ ...validBuildSettings("Debug"), ARCHS: "x86_64" }) : "";
    assert.throws(() => runProjectCheck({ rootDir: root, run: badRun, binDir }), /ARCHS must be arm64/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("runTestGate runs Node 24 suites plus ad-hoc signed xcodebuild test across both hosted targets", () => {
  const root = makeRoot({
    "project.yml": VALID_PROJECT_YML,
    "scripts/core/sync.test.mjs": "// test\n",
    "scripts/quality/check.test.mjs": "// test\n",
    "scripts/release/propose-release.test.mjs": "// test\n",
    "packaging/macos/build.test.mjs": "// test\n",
  });
  const binDir = makeFakeTools(root);
  const calls = [];
  const run = (command, args, options) => {
    calls.push({ command, args, options });
    return "";
  };
  try {
    const absoluteBundle = join(root, "target", "test.xcresult");
    mkdirSync(absoluteBundle, { recursive: true });
    writeFileSync(join(absoluteBundle, "stale-marker"), "stale");
    const result = runTestGate({ rootDir: root, run, binDir, nodePath: "/node", resultBundle: absoluteBundle });
    assert.equal(result.testFiles, 4);
    assert.equal(existsSync(join(absoluteBundle, "stale-marker")), false);
    assert.equal(calls[0].command, "/node");
    assert.deepEqual(calls[0].args, [
      "--test",
      "packaging/macos/build.test.mjs",
      "scripts/core/sync.test.mjs",
      "scripts/quality/check.test.mjs",
      "scripts/release/propose-release.test.mjs",
    ]);
    assert.ok(calls[1].command.endsWith("xcodegen"));
    const xcodebuildCall = calls[2];
    assert.equal(xcodebuildCall.command, "xcodebuild");
    assert.ok(xcodebuildCall.args.includes("test"));
    const schemeIndex = xcodebuildCall.args.indexOf("-scheme");
    assert.ok(schemeIndex >= 0);
    assert.equal(xcodebuildCall.args[schemeIndex + 1], "PinGlide");
    assert.ok(xcodebuildCall.args.includes("CODE_SIGN_IDENTITY=-"));
    assert.ok(xcodebuildCall.args.includes("CODE_SIGNING_REQUIRED=NO"));
    assert.ok(xcodebuildCall.args.includes("-resultBundlePath"));
    assert.ok(xcodebuildCall.args.includes(absoluteBundle));
    assert.ok(xcodebuildCall.args.includes("platform=macOS,arch=arm64"));
    assert.equal(runQualityCheck("static", { rootDir: root }).checkedSwiftFiles, 0);
    assert.throws(() => runQualityCheck("unknown", { rootDir: root }), /Unknown quality check/);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("runNodeTests strips GitHub Actions file-command variables from the node --test environment", () => {
  const root = makeRoot({ "scripts/quality/check.test.mjs": "// test\n" });
  const calls = [];
  const run = (command, args, options) => {
    calls.push({ command, args, options });
    return "";
  };
  try {
    const result = runNodeTests({
      rootDir: root,
      run,
      nodePath: "/node",
      env: {
        PATH: "/usr/bin",
        CI: "true",
        GITHUB_ENV: "/tmp/github-env",
        GITHUB_PATH: "/tmp/github-path",
        GITHUB_OUTPUT: "/tmp/github-output",
        GITHUB_STEP_SUMMARY: "/tmp/github-step-summary",
      },
    });
    assert.equal(result.testFiles, 1);
    assert.equal(calls[0].command, "/node");
    assert.deepEqual(calls[0].args, ["--test", "scripts/quality/check.test.mjs"]);
    assert.deepEqual(calls[0].options.env, { PATH: "/usr/bin", CI: "true" });
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("parseCliArgs parses modes, root, bin dir, and result bundle", () => {
  const args = parseCliArgs(
    ["test", "--root", "/tmp/repo", "--bin-dir", "/tmp/bin", "--result-bundle", "target/test.xcresult"],
    {},
  );
  assert.equal(args.mode, "test");
  assert.equal(args.rootDir, "/tmp/repo");
  assert.equal(args.binDir, "/tmp/bin");
  assert.equal(args.resultBundle, "target/test.xcresult");
  assert.throws(() => parseCliArgs(["--bogus"], {}), /Unknown option/);
});

test("repository project.yml PinGlide test scheme includes both hosted test targets", () => {
  const project = readFileSync(new URL("../../project.yml", import.meta.url), "utf8");
  const lines = project.split("\n");
  const schemesLine = lines.indexOf("schemes:");
  assert.notEqual(schemesLine, -1, "project.yml is missing a top-level schemes section");
  const pinGlideLine = lines.findIndex((line, index) => index > schemesLine && line === "  PinGlide:");
  assert.notEqual(pinGlideLine, -1, "schemes section is missing PinGlide");
  const testLine = lines.findIndex((line, index) => index > pinGlideLine && line === "    test:");
  assert.notEqual(testLine, -1, "PinGlide scheme is missing a test block");
  const testLines = [];
  for (let index = testLine + 1; index < lines.length; index += 1) {
    if (/^ {0,4}\S/.test(lines[index])) break;
    testLines.push(lines[index]);
  }
  const testBlock = testLines.join("\n");
  assert.match(testBlock, /^      config: Debug$/m);
  assert.match(testBlock, /^      targets:\n/m);
  assert.match(testBlock, /^        - name: PinGlideTests$/m);
  assert.match(testBlock, /^        - name: PinGlideFFISmokeTests$/m);
});
