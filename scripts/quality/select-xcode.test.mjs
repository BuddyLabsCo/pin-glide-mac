import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import {
  compareVersions,
  discoverXcodes,
  majorVersion,
  parseXcodeVersion,
  selectXcode,
} from "./select-xcode.mjs";

const SELECT_SCRIPT = fileURLToPath(new URL("./select-xcode.mjs", import.meta.url));

function makeXcodeApp(applicationsDir, name, version) {
  const appPath = join(applicationsDir, name);
  mkdirSync(join(appPath, "Contents"), { recursive: true });
  writeFileSync(
    join(appPath, "Contents", "version.plist"),
    `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>${version}</string>
</dict></plist>`,
  );
  return {
    name,
    appPath,
    developerDir: join(appPath, "Contents", "Developer"),
    version,
  };
}

test("parseXcodeVersion reads CFBundleShortVersionString and majorVersion parses dotted versions", () => {
  const plist =
    "<plist><dict><key>CFBundleShortVersionString</key><string>26.4.1</string></dict></plist>";
  assert.equal(parseXcodeVersion(plist), "26.4.1");
  assert.equal(parseXcodeVersion("<plist></plist>"), null);
  assert.equal(majorVersion("26.4"), 26);
  assert.equal(majorVersion("27"), 27);
  assert.equal(majorVersion("bad"), null);
  assert.equal(compareVersions("26.10", "26.9"), 1);
  assert.equal(compareVersions("26.0", "26.0.0"), 0);
});

test("discoverXcodes follows symlinks, scans Xcode*.app bundles, and includes xcode-select fallback", () => {
  const dir = mkdtempSync(join(tmpdir(), "pin-glide-xcodes-"));
  try {
    makeXcodeApp(dir, "Xcode.app", "27.3");
    makeXcodeApp(dir, "Xcode-beta.app", "26.5");
    const realApp = makeXcodeApp(join(dir, "real"), "Xcode_26.4.app", "26.4");
    symlinkSync(realApp.appPath, join(dir, "Xcode_26.4.app"), "dir");
    mkdirSync(join(dir, "Safari.app", "Contents"), { recursive: true });
    const found = discoverXcodes({ applicationsDir: dir });
    assert.deepEqual(
      found.map((entry) => `${entry.name}@${entry.version}`),
      ["Xcode.app@27.3", "Xcode-beta.app@26.5", "Xcode_26.4.app@26.4"],
    );

    const selectedDir = join(dir, "selected");
    const selectedApp = makeXcodeApp(selectedDir, "Xcode.app", "26.1");
    const fallback = discoverXcodes({
      applicationsDir: join(dir, "empty"),
      selectedDeveloperDir: join(selectedApp.appPath, "Contents", "Developer"),
    });
    assert.deepEqual(
      fallback.map((entry) => `${entry.name}@${entry.version}`),
      ["Xcode.app@26.1"],
    );
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("strict mode selects the latest Xcode 26.x and fails loudly without one", () => {
  const candidates = [
    { name: "Xcode.app", version: "27.3", developerDir: "/Applications/Xcode.app/Contents/Developer" },
    { name: "Xcode_26.2.app", version: "26.2", developerDir: "/Applications/Xcode_26.2.app/Contents/Developer" },
    { name: "Xcode_26.4.app", version: "26.4", developerDir: "/Applications/Xcode_26.4.app/Contents/Developer" },
  ];
  const selected = selectXcode({ candidates, strict: true, requiredMajor: 26 });
  assert.equal(selected.version, "26.4");
  assert.equal(selected.developerDir, "/Applications/Xcode_26.4.app/Contents/Developer");
  assert.throws(
    () => selectXcode({ candidates: [candidates[0]], strict: true, requiredMajor: 26 }),
    /Xcode 26\.x is required in strict\/CI mode but was not found/,
  );
});

test("local mode prefers 26.x, accepts 27.x with a notice, and rejects older Xcodes", () => {
  const selected26 = selectXcode({
    candidates: [
      { name: "Xcode.app", version: "27.3", developerDir: "/x27" },
      { name: "Xcode_26.3.app", version: "26.3", developerDir: "/x26" },
    ],
    strict: false,
    requiredMajor: 26,
  });
  assert.equal(selected26.developerDir, "/x26");

  const notices = [];
  const selected27 = selectXcode({
    candidates: [{ name: "Xcode.app", version: "27.3", developerDir: "/x27" }],
    strict: false,
    requiredMajor: 26,
    log: (message) => notices.push(message),
  });
  assert.equal(selected27.developerDir, "/x27");
  assert.match(notices[0], /Using Xcode 27\.3/);

  assert.throws(
    () =>
      selectXcode({
        candidates: [{ name: "Xcode.app", version: "16.4", developerDir: "/x16" }],
        strict: false,
        requiredMajor: 26,
      }),
    /Xcode 26 or newer is required/,
  );
});

test("CLI exports DEVELOPER_DIR to stdout and GITHUB_ENV with --strict", () => {
  const dir = mkdtempSync(join(tmpdir(), "pin-glide-xcode-cli-"));
  try {
    const apps = join(dir, "Applications");
    mkdirSync(apps, { recursive: true });
    const x26 = makeXcodeApp(apps, "Xcode_26.4.app", "26.4");
    makeXcodeApp(apps, "Xcode.app", "27.3");
    const githubEnv = join(dir, "github_env");
    writeFileSync(githubEnv, "");
    const stdout = execFileSync(
      process.execPath,
      [SELECT_SCRIPT, "--strict", "--no-xcode-select", "--applications-dir", apps, "--github-env", githubEnv],
      { encoding: "utf8", env: { ...process.env, CI: "" } },
    );
    assert.equal(stdout.trim(), `DEVELOPER_DIR=${x26.developerDir}`);
    assert.match(readFileSync(githubEnv, "utf8"), new RegExp(`^DEVELOPER_DIR=.*Xcode_26\\.4\\.app`));

    const missing = spawnSync(
      process.execPath,
      [SELECT_SCRIPT, "--no-xcode-select", "--applications-dir", join(dir, "missing")],
      { encoding: "utf8", env: { ...process.env, CI: "", GITHUB_ENV: "" } },
    );
    assert.notEqual(missing.status, 0);
    assert.match(missing.stderr, /No installed Xcode applications were found/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test("CI=true enforces strict Xcode 26.x selection without requiring --strict", () => {
  const dir = mkdtempSync(join(tmpdir(), "pin-glide-xcode-ci-"));
  try {
    const apps = join(dir, "Applications");
    mkdirSync(apps, { recursive: true });
    const x262 = makeXcodeApp(apps, "Xcode_26.2.app", "26.2");
    makeXcodeApp(apps, "Xcode.app", "27.3");
    const selected = spawnSync(
      process.execPath,
      [SELECT_SCRIPT, "--no-xcode-select", "--applications-dir", apps],
      { encoding: "utf8", env: { ...process.env, CI: "true", GITHUB_ENV: "" } },
    );
    assert.equal(selected.status, 0, selected.stderr);
    assert.equal(selected.stdout.trim(), `DEVELOPER_DIR=${x262.developerDir}`);

    const only27 = join(dir, "Only27");
    mkdirSync(only27, { recursive: true });
    makeXcodeApp(only27, "Xcode.app", "27.3");
    const rejected = spawnSync(
      process.execPath,
      [SELECT_SCRIPT, "--no-xcode-select", "--applications-dir", only27],
      { encoding: "utf8", env: { ...process.env, CI: "true", GITHUB_ENV: "" } },
    );
    assert.notEqual(rejected.status, 0);
    assert.match(rejected.stderr, /Xcode 26\.x is required in strict\/CI mode/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
