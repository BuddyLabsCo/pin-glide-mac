import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { classifyChanges, detectChanges, isMacOSPath, parseNulPaths } from "./changes.mjs";

test("documentation and meta changes do not trigger macOS jobs", () => {
  for (const path of [
    "README.md",
    "CHANGELOG.md",
    "AGENTS.md",
    "code-architecture.md",
    "docs/development.md",
    "docs/agents/domain.md",
    "packaging/macos/README.md",
  ]) {
    assert.equal(isMacOSPath(path), false, path);
  }
  assert.deepEqual(classifyChanges(["docs/development.md", "README.md"]), { macos: false });
});

test("Swift, project, Core sync, quality, and CI inputs require macOS", () => {
  for (const path of [
    "PinGlide/App/main.swift",
    "Tests/PinGlideTests/AppMetadataTests.swift",
    "Config/Base.xcconfig",
    "Config/Local.xcconfig.example",
    "project.yml",
    "core.lock.json",
    ".swift-format",
    ".swiftlint.yml",
    "scripts/core/sync.mjs",
    "scripts/quality/check.mjs",
    "packaging/macos/build.mjs",
    "packaging/macos/verify-package.mjs",
    ".github/workflows/ci.yml",
    ".github/workflows/development-packaging.yml",
    ".github/workflows/production-release.yml",
    ".github/actions/setup/action.yml",
  ]) {
    assert.equal(isMacOSPath(path), true, path);
  }
});

test("parseNulPaths preserves paths with spaces and strips empty entries", () => {
  assert.deepEqual(parseNulPaths("PinGlide/App/main.swift\0docs/my guide.md\0\0"), [
    "PinGlide/App/main.swift",
    "docs/my guide.md",
  ]);
  assert.deepEqual(parseNulPaths(""), []);
});

test("range classification handles renames, deletions, and fails open when git comparison is unavailable", () => {
  const directory = mkdtempSync(join(tmpdir(), "pin-glide-changes-"));
  const git = (...args) => execFileSync("git", args, { cwd: directory, encoding: "utf8" }).trim();
  const add = (path) => {
    mkdirSync(join(directory, path, ".."), { recursive: true });
    writeFileSync(join(directory, path), path);
  };
  const commit = (message) => {
    git("add", "-A");
    git(
      "-c",
      "user.name=Fixture",
      "-c",
      "user.email=fixture@example.com",
      "-c",
      "commit.gpgsign=false",
      "commit",
      "-qm",
      message,
    );
    return git("rev-parse", "HEAD");
  };
  try {
    git("init", "-q");
    add("docs/guide.md");
    add("PinGlide/Core/old.swift");
    const base = commit("base");
    renameSync(join(directory, "PinGlide/Core/old.swift"), join(directory, "docs/old.swift"));
    const movedToDocs = commit("move");
    assert.deepEqual(detectChanges({ baseSha: base, headSha: movedToDocs, cwd: directory }).macos, true);
    add("packaging/macos/old build.mjs");
    const packaging = commit("packaging");
    renameSync(
      join(directory, "packaging/macos/old build.mjs"),
      join(directory, "docs/old build.mjs"),
    );
    const packagedToDocs = commit("archive packaging");
    const result = detectChanges({ baseSha: packaging, headSha: packagedToDocs, cwd: directory });
    assert.equal(result.failOpen, false);
    assert.equal(result.macos, true);

    add("docs/extra.md");
    const docs = commit("docs");
    assert.deepEqual(detectChanges({ baseSha: packagedToDocs, headSha: docs, cwd: directory }).macos, false);

    const fallback = detectChanges({ baseSha: "missing-base", headSha: docs, cwd: directory });
    assert.equal(fallback.failOpen, true);
    assert.equal(fallback.macos, true);
    assert.deepEqual(detectChanges({ baseSha: "", headSha: docs, cwd: directory }).macos, true);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

test("CI workflow wires Fast Checks, path-routed macOS, macOS 15, and the CI gate", () => {
  const workflow = readFileSync(new URL("../../.github/workflows/ci.yml", import.meta.url), "utf8");
  assert.match(workflow, /^  pull_request:/m);
  assert.match(workflow, /^  push:/m);
  assert.match(workflow, /^  workflow_dispatch:/m);
  assert.doesNotMatch(workflow, /^  schedule:/m);
  assert.match(workflow, /^  fast_checks:/m);
  assert.match(workflow, /^    name: Fast Checks$/m);
  assert.match(workflow, /^  macos:/m);
  assert.match(workflow, /^    name: macOS$/m);
  assert.match(workflow, /^  macos_15:/m);
  assert.match(workflow, /^    name: macOS 15$/m);
  assert.match(workflow, /^  ci-gate:$/m);
  assert.match(workflow, /^    name: CI$/m);
  assert.match(workflow, /runs-on:\s*ubuntu-24\.04/);
  assert.match(workflow, /runs-on:\s*macos-26/);
  assert.match(workflow, /runs-on:\s*macos-15/);
  assert.match(workflow, /node scripts\/quality\/changes\.mjs/);
  assert.match(workflow, /node scripts\/quality\/select-xcode\.mjs/);
  assert.match(workflow, /node scripts\/core\/sync\.mjs/);
  assert.match(workflow, /node scripts\/quality\/install-tools\.mjs/);
  assert.match(workflow, /node scripts\/quality\/check\.mjs source/);
  assert.match(workflow, /node scripts\/quality\/check\.mjs boundaries/);
  assert.match(workflow, /node scripts\/quality\/check\.mjs project/);
  assert.match(workflow, /node scripts\/quality\/check\.mjs test/);
  assert.match(workflow, /CODE_SIGN_IDENTITY/);
  assert.match(workflow, /CODE_SIGN_IDENTITY/);
  assert.match(workflow, /upload-artifact/);
  assert.match(workflow, /\.xcresult/);
  assert.match(workflow, /pin-glide-dev-cache\/receiver-core/);
  assert.match(workflow, /quality-tools/);
  assert.doesNotMatch(workflow, /DerivedData/);
  assert.match(workflow, /needs\.fast_checks\.outputs\.macos == 'true'/);
  assert.match(workflow, /github\.head_ref == 'auto-release'/);
  assert.match(workflow, /github\.base_ref == 'main'/);
  assert.match(workflow, /if: always\(\)/);
  assert.match(workflow, /CI_JOBS_JSON:\s*\$\{\{\s*toJSON\(needs\)\s*\}\}/);
});
