import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { test } from "node:test";
import {
  assertReleaseProposalRace,
  bumpPatch,
  checkVersionConsistency,
  compareSemver,
  computeTargetVersion,
  listOpenAutoReleasePullRequests,
  maintainReleaseProposal,
  parseCliArgs,
  parseCurrentProjectVersion,
  parseReleasedVersions,
  parseRemoteBranchSha,
  proposalBody,
  proposalTitle,
  updateChangelog,
  updateVersionXcconfig,
} from "./propose-release.mjs";

const VERSION_FILE = "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n";
const CHANGELOG_FILE = `# Changelog

All notable changes to Pin Glide for macOS are documented in this file.

## [Unreleased]

### Added

- Bootstrap Core FFI sync and quality gates.
`;

test("computeTargetVersion starts at 0.1.0, bumps patches after release, and preserves higher maintainer/remote bumps", () => {
  assert.equal(computeTargetVersion({ currentVersion: "0.1.0" }), "0.1.0");
  assert.equal(
    computeTargetVersion({ currentVersion: "0.1.0", releasedVersions: [] }),
    "0.1.0",
  );
  assert.equal(
    computeTargetVersion({ currentVersion: "0.1.0", releasedVersions: ["0.1.0"] }),
    "0.1.1",
  );
  assert.equal(
    computeTargetVersion({ currentVersion: "0.2.0", releasedVersions: ["0.1.0"] }),
    "0.2.0",
  );
  assert.equal(
    computeTargetVersion({ currentVersion: "1.0.0", releasedVersions: [] }),
    "1.0.0",
  );
  assert.equal(
    computeTargetVersion({
      currentVersion: "0.1.0",
      releasedVersions: ["0.1.0", "0.1.1"],
    }),
    "0.1.2",
  );
  assert.equal(
    computeTargetVersion({
      currentVersion: "0.1.0",
      releasedVersions: ["0.1.0"],
      remoteProposalVersion: "0.1.5",
    }),
    "0.1.5",
  );
  assert.equal(
    computeTargetVersion({
      currentVersion: "0.1.0",
      releasedVersions: ["0.1.0", "0.1.1"],
      remoteProposalVersion: "0.1.1",
    }),
    "0.1.2",
  );
  assert.equal(
    computeTargetVersion({
      currentVersion: "0.2.0",
      releasedVersions: ["0.1.0"],
      remoteProposalVersion: "0.1.1",
    }),
    "0.2.0",
  );
  assert.equal(bumpPatch("1.2.9"), "1.2.10");
  assert.equal(compareSemver("0.2.0", "0.1.9"), 1);
  assert.throws(() => computeTargetVersion({ currentVersion: "1.0" }), /Invalid current version/);
});

test("updateVersionXcconfig and updateChangelog bump only owned fields and are idempotent", () => {
  assert.equal(
    updateVersionXcconfig(VERSION_FILE, "0.1.1"),
    "MARKETING_VERSION = 0.1.1\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );
  assert.equal(
    updateVersionXcconfig(
      "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = 0.1.0\n",
      "0.2.0",
    ),
    "MARKETING_VERSION = 0.2.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );

  const bumped = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
  assert.match(bumped, /^## \[Unreleased\]\n\n## \[0\.1\.0\] - 2026-12-28\n\n### Added\n\n- Bootstrap/m);
  assert.equal(updateChangelog(bumped, "0.1.0", "2026-12-29"), bumped);

  const emptyUnreleased = "# Changelog\n\n## [Unreleased]\n\n## [0.1.0] - 2026-12-28\n\n### Added\n\n- x\n";
  assert.equal(updateChangelog(emptyUnreleased, "0.1.1", "2026-12-29"), emptyUnreleased);

  const noUnreleased = "# Changelog\n\n## [0.1.0] - 2026-12-28\n\n### Added\n\n- x\n";
  assert.equal(updateChangelog(noUnreleased, "0.1.1", "2026-12-29"), noUnreleased);
});

test("checkVersionConsistency requires stable MARKETING_VERSION and CURRENT_PROJECT_VERSION = $(MARKETING_VERSION)", () => {
  assert.deepEqual(
    checkVersionConsistency({ versionFile: VERSION_FILE, expectedVersion: "0.1.0" }),
    { version: "0.1.0", currentProjectVersion: "$(MARKETING_VERSION)" },
  );
  assert.equal(parseCurrentProjectVersion(VERSION_FILE), "$(MARKETING_VERSION)");
  assert.throws(
    () =>
      checkVersionConsistency({
        versionFile: "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = 0.1.0\n",
      }),
    /CURRENT_PROJECT_VERSION must be \$\(MARKETING_VERSION\)/,
  );
  assert.throws(
    () =>
      checkVersionConsistency({
        versionFile: "MARKETING_VERSION = 0.1.0-beta.1\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
      }),
    /must be SemVer/,
  );
  assert.throws(
    () => checkVersionConsistency({ versionFile: VERSION_FILE, expectedVersion: "0.2.0" }),
    /does not match expected 0\.2\.0/,
  );
});

test("remote parsing and race guards reject multiple PRs and moved auto-release branches", () => {
  assert.deepEqual(
    parseReleasedVersions(
      [
        "aaa\trefs/tags/v0.1.0",
        "bbb\trefs/tags/v0.2.0",
        "ccc\trefs/tags/not-a-version",
      ].join("\n"),
    ),
    ["0.1.0", "0.2.0"],
  );
  assert.equal(parseRemoteBranchSha("abc123\trefs/heads/auto-release\n"), "abc123");
  assert.equal(parseRemoteBranchSha(""), "");
  const pr = { number: 7, title: "chore: propose release v0.1.0" };
  assert.equal(
    assertReleaseProposalRace({
      openPullRequests: [pr],
      observedRemoteSha: "abc",
      currentRemoteSha: "abc",
    }),
    pr,
  );
  assert.equal(
    assertReleaseProposalRace({
      openPullRequests: [],
      observedRemoteSha: "",
      currentRemoteSha: "",
    }),
    null,
  );
  assert.throws(
    () =>
      assertReleaseProposalRace({
        openPullRequests: [pr, { number: 8 }],
        observedRemoteSha: "abc",
        currentRemoteSha: "abc",
      }),
    /Race detected.*2 open/,
  );
  assert.throws(
    () =>
      assertReleaseProposalRace({
        openPullRequests: [],
        observedRemoteSha: "abc",
        currentRemoteSha: "def",
      }),
    /branch moved/,
  );
  assert.equal(proposalTitle("0.1.0"), "chore: propose release v0.1.0");
  assert.match(proposalBody("0.1.0"), /Config\/Version\.xcconfig/);
});

function makeGitFixture() {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-release-"));
  const remote = join(root, "remote.git");
  const repo = join(root, "repo");
  const git = (cwd, ...args) => {
    const result = spawnSync("git", args, { cwd, encoding: "utf8" });
    if (result.status !== 0) {
      throw new Error(`git ${args.join(" ")} failed: ${result.stderr}`);
    }
    return result.stdout.trim();
  };
  mkdirSync(remote);
  git(remote, "init", "--bare", "-q");
  mkdirSync(repo);
  git(repo, "init", "-q", "-b", "main");
  git(repo, "config", "user.name", "Fixture");
  git(repo, "config", "user.email", "fixture@example.com");
  git(repo, "config", "commit.gpgsign", "false");
  mkdirSync(join(repo, "Config"), { recursive: true });
  writeFileSync(join(repo, "Config", "Version.xcconfig"), VERSION_FILE);
  writeFileSync(join(repo, "CHANGELOG.md"), CHANGELOG_FILE);
  git(repo, "add", "-A");
  git(repo, "commit", "-qm", "initial");
  git(repo, "remote", "add", "origin", remote);
  git(repo, "push", "-q", "origin", "main");
  return { root, remote, repo, git };
}

function realGitWithGh(ghHandler) {
  return (command, args, options = {}) => {
    if (command === "gh") return ghHandler(args, options);
    const result = spawnSync(command, args, {
      cwd: options.cwd,
      env: options.env ?? process.env,
      encoding: "utf8",
      maxBuffer: 32 * 1024 * 1024,
      stdio: ["ignore", "pipe", "pipe"],
    });
    if (result.error) throw result.error;
    if (result.status !== 0) {
      throw new Error(`${command} ${args.join(" ")} failed: ${result.stderr}`);
    }
    return result.stdout ?? "";
  };
}

test("maintainReleaseProposal creates the initial v0.1.0 proposal with force-with-lease and gh pr create", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    if (args[0] === "pr" && args[1] === "list") return "[]";
    return "";
  });
  try {
    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-28",
    });
    assert.equal(result.version, "0.1.0");
    assert.equal(result.title, "chore: propose release v0.1.0");
    assert.equal(result.pullRequest, "created");
    assert.match(fixture.git(fixture.repo, "log", "-1", "--pretty=%s"), /chore: propose release v0\.1\.0/);
    const pushedVersion = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:Config/Version.xcconfig",
    );
    assert.match(pushedVersion, /MARKETING_VERSION = 0\.1\.0/);
    const pushedChangelog = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:CHANGELOG.md",
    );
    assert.match(pushedChangelog, /## \[0\.1\.0\] - 2026-12-28/);
    const create = ghCalls.find((args) => args[0] === "pr" && args[1] === "create");
    assert.ok(create);
    assert.equal(create[create.indexOf("--title") + 1], "chore: propose release v0.1.0");
    assert.ok(create.includes("--head"));
    assert.equal(create[create.indexOf("--head") + 1], "auto-release");
    assert.equal(create[create.indexOf("--base") + 1], "main");

    // After v0.1.0 is released, a non-.github change bumps the next proposal to 0.1.1.
    fixture.git(fixture.repo, "checkout", "-q", "main");
    fixture.git(fixture.repo, "tag", "v0.1.0");
    fixture.git(fixture.repo, "push", "-q", "origin", "v0.1.0");
    writeFileSync(join(fixture.repo, "core.lock.json"), '{"version":"0.2.0"}\n');
    fixture.git(fixture.repo, "add", "core.lock.json");
    fixture.git(fixture.repo, "commit", "-qm", "bump core lock");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");
    ghCalls.length = 0;
    const second = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run: realGitWithGh((args) => {
        ghCalls.push(args);
        if (args[0] === "pr" && args[1] === "list") {
          return JSON.stringify([{ number: 7, title: "chore: propose release v0.1.0" }]);
        }
        return "";
      }),
      date: "2026-12-29",
    });
    assert.equal(second.version, "0.1.1");
    assert.equal(second.pullRequest, "updated");
    assert.equal(second.pullRequestNumber, 7);
    const edit = ghCalls.find((args) => args[0] === "pr" && args[1] === "edit");
    assert.equal(edit[2], "7");
    assert.equal(edit[edit.indexOf("--title") + 1], "chore: propose release v0.1.1");
    const leasedVersion = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:Config/Version.xcconfig",
    );
    assert.match(leasedVersion, /MARKETING_VERSION = 0\.1\.1/);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal refuses to push when gh reports multiple open auto-release PRs", () => {
  const fixture = makeGitFixture();
  const run = realGitWithGh((args) => {
    if (args[0] === "pr" && args[1] === "list") {
      return JSON.stringify([{ number: 1 }, { number: 2 }]);
    }
    return "";
  });
  try {
    assert.throws(
      () =>
        maintainReleaseProposal({
          rootDir: fixture.repo,
          repo: "BuddyLabsCo/pin-glide-mac",
          run,
          date: "2026-12-28",
        }),
      /Race detected.*2 open/,
    );
    const branches = spawnSync("git", ["ls-remote", "--heads", fixture.remote, "auto-release"], {
      encoding: "utf8",
    }).stdout.trim();
    assert.equal(branches, "");
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("listOpenAutoReleasePullRequests filters out cross-repository fork PRs", () => {
  const calls = [];
  const run = (command, args) => {
    calls.push({ command, args });
    return JSON.stringify([
      { number: 5, isCrossRepository: true },
      { number: 7, isCrossRepository: false, title: "chore: propose release v0.1.0" },
    ]);
  };
  const prs = listOpenAutoReleasePullRequests({
    rootDir: "/tmp/repo",
    repo: "BuddyLabsCo/pin-glide-mac",
    run,
    gh: "gh",
  });
  assert.deepEqual(prs.map((pr) => pr.number), [7]);
  assert.ok(calls[0].args.some((arg) => arg.includes("isCrossRepository")));
});

test("maintainReleaseProposal is a no-op on a merged auto-release commit before the tag exists", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    return "[]";
  });
  try {
    const mergedChangelog = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), mergedChangelog);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "merge release proposal");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");
    const beforeHead = fixture.git(fixture.repo, "rev-parse", "HEAD");
    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-28",
    });
    assert.equal(result.status, "noop");
    assert.equal(result.pullRequest, "unchanged");
    assert.equal(fixture.git(fixture.repo, "rev-parse", "HEAD"), beforeHead);
    assert.equal(ghCalls.length, 0);
    const branches = spawnSync("git", ["ls-remote", "--heads", fixture.remote, "auto-release"], {
      encoding: "utf8",
    }).stdout.trim();
    assert.equal(branches, "");
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal preserves a higher remote auto-release version and its changelog edits", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    if (args[0] === "pr" && args[1] === "list") {
      return JSON.stringify([{ number: 8, title: "chore: propose release v0.1.2" }]);
    }
    return "";
  });
  try {
    fixture.git(fixture.repo, "checkout", "-q", "-b", "auto-release");
    writeFileSync(
      join(fixture.repo, "Config", "Version.xcconfig"),
      "MARKETING_VERSION = 0.1.2\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
    );
    writeFileSync(
      join(fixture.repo, "CHANGELOG.md"),
      "# Changelog\n\n## [Unreleased]\n\n### Fixed\n\n- Maintainer edit on auto-release.\n",
    );
    fixture.git(fixture.repo, "add", "-A");
    fixture.git(fixture.repo, "commit", "-qm", "maintainer proposal");
    fixture.git(fixture.repo, "push", "-q", "origin", "auto-release");
    fixture.git(fixture.repo, "checkout", "-q", "main");
    fixture.git(fixture.repo, "branch", "-q", "-D", "auto-release");

    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-29",
    });
    assert.equal(result.version, "0.1.2");
    assert.equal(result.pullRequest, "updated");
    const changelog = fixture.git(fixture.remote, "show", "refs/heads/auto-release:CHANGELOG.md");
    assert.match(changelog, /Maintainer edit on auto-release\./);
    assert.match(changelog, /Bootstrap Core FFI sync and quality gates\./);
    assert.match(changelog, /## \[0\.1\.2\] - 2026-12-29/);
    const version = fixture.git(fixture.remote, "show", "refs/heads/auto-release:Config/Version.xcconfig");
    assert.match(version, /MARKETING_VERSION = 0\.1\.2/);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal detects concurrent remote auto-release branch movement", () => {
  const fixture = makeGitFixture();
  let autoReleaseListCount = 0;
  const run = realGitWithGh((args) => {
    if (args[0] === "pr" && args[1] === "list") return "[]";
    return "";
  });
  const wrappingRun = (command, args, options = {}) => {
    if (
      command === "git" &&
      args[0] === "ls-remote" &&
      args[2] === "refs/heads/auto-release"
    ) {
      autoReleaseListCount += 1;
      if (autoReleaseListCount === 2) {
        return `${"f".repeat(40)}\trefs/heads/auto-release\n`;
      }
    }
    return run(command, args, options);
  };
  try {
    assert.throws(
      () =>
        maintainReleaseProposal({
          rootDir: fixture.repo,
          repo: "BuddyLabsCo/pin-glide-mac",
          run: wrappingRun,
          date: "2026-12-28",
        }),
      /Race detected: remote auto-release branch moved/,
    );
    const branches = spawnSync("git", ["ls-remote", "--heads", fixture.remote, "auto-release"], {
      encoding: "utf8",
    }).stdout.trim();
    assert.equal(branches, "");
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal proposes a patch release for core.lock.json bumps with empty Unreleased", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    if (args[0] === "pr" && args[1] === "list") return "[]";
    return "";
  });
  try {
    const releasedChangelog = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), releasedChangelog);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "prepare release 0.1.0");
    fixture.git(fixture.repo, "tag", "v0.1.0");
    fixture.git(fixture.repo, "push", "-q", "origin", "main", "v0.1.0");
    writeFileSync(join(fixture.repo, "core.lock.json"), '{"version":"0.2.0"}\n');
    fixture.git(fixture.repo, "add", "core.lock.json");
    fixture.git(fixture.repo, "commit", "-qm", "bump core lock");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");

    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-29",
    });
    assert.equal(result.status, undefined);
    assert.equal(result.version, "0.1.1");
    assert.equal(result.pullRequest, "created");
    const changelog = fixture.git(fixture.remote, "show", "refs/heads/auto-release:CHANGELOG.md");
    assert.match(changelog, /## \[0\.1\.1\] - 2026-12-29/);
    assert.match(changelog, /### Changed\n\n- Release v0\.1\.1\./);
    const version = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:Config/Version.xcconfig",
    );
    assert.match(version, /MARKETING_VERSION = 0\.1\.1/);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal is a no-op for .github-only changes after a release", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    return "[]";
  });
  try {
    const releasedChangelog = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), releasedChangelog);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "prepare release 0.1.0");
    fixture.git(fixture.repo, "tag", "v0.1.0");
    fixture.git(fixture.repo, "push", "-q", "origin", "main", "v0.1.0");
    mkdirSync(join(fixture.repo, ".github", "workflows"), { recursive: true });
    writeFileSync(join(fixture.repo, ".github", "workflows", "helper.yml"), "name: Helper\n");
    fixture.git(fixture.repo, "add", ".github/workflows/helper.yml");
    fixture.git(fixture.repo, "commit", "-qm", "workflow tweak");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");
    const beforeHead = fixture.git(fixture.repo, "rev-parse", "HEAD");

    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-29",
    });
    assert.equal(result.status, "noop");
    assert.equal(result.pullRequest, "unchanged");
    assert.equal(fixture.git(fixture.repo, "rev-parse", "HEAD"), beforeHead);
    assert.equal(ghCalls.length, 0);
    assert.equal(
      spawnSync("git", ["ls-remote", "--heads", fixture.remote, "auto-release"], {
        encoding: "utf8",
      }).stdout.trim(),
      "",
    );
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal preserves newly merged main changelog entries while auto-release is open", () => {
  const fixture = makeGitFixture();
  let hasOpenPullRequest = false;
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    if (args[0] === "pr" && args[1] === "list") {
      return hasOpenPullRequest
        ? JSON.stringify([{ number: 7, title: "chore: propose release v0.1.0" }])
        : "[]";
    }
    if (args[0] === "pr" && args[1] === "create") hasOpenPullRequest = true;
    return "";
  });
  try {
    maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-28",
    });
    const opened = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:CHANGELOG.md",
    );
    assert.match(opened, /## \[0\.1\.0\] - 2026-12-28/);

    fixture.git(fixture.repo, "checkout", "-q", "main");
    const mainWithNewEntry = CHANGELOG_FILE.replace(
      "### Added",
      "### Fixed\n\n- New main fix.\n\n### Added",
    );
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), mainWithNewEntry);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "add main changelog entry");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");

    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-29",
    });
    assert.equal(result.version, "0.1.0");
    assert.equal(result.pullRequest, "updated");
    const updated = fixture.git(
      fixture.remote,
      "show",
      "refs/heads/auto-release:CHANGELOG.md",
    );
    assert.match(updated, /Bootstrap Core FFI sync and quality gates\./);
    assert.match(updated, /New main fix\./);
    assert.match(updated, /## \[0\.1\.0\] - /);
    assert.equal(updated.match(/New main fix\./g).length, 1);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("maintainReleaseProposal is a no-op after an auto-release merge even when origin/auto-release still exists", () => {
  const fixture = makeGitFixture();
  const ghCalls = [];
  const run = realGitWithGh((args) => {
    ghCalls.push(args);
    return "[]";
  });
  try {
    const mergedChangelog = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), mergedChangelog);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "merge release proposal");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");

    fixture.git(fixture.repo, "checkout", "-q", "-b", "auto-release");
    writeFileSync(
      join(fixture.repo, "CHANGELOG.md"),
      "# Changelog\n\n## [Unreleased]\n\n## [0.1.0] - 2026-12-27\n\n### Added\n\n- Stale remote entry.\n",
    );
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "stale remote proposal");
    fixture.git(fixture.repo, "push", "-q", "origin", "auto-release");
    fixture.git(fixture.repo, "checkout", "-q", "main");
    fixture.git(fixture.repo, "branch", "-q", "-D", "auto-release");
    const beforeHead = fixture.git(fixture.repo, "rev-parse", "HEAD");
    const beforeRemote = spawnSync(
      "git",
      ["ls-remote", "--heads", fixture.remote, "auto-release"],
      { encoding: "utf8" },
    ).stdout.trim();

    const result = maintainReleaseProposal({
      rootDir: fixture.repo,
      repo: "BuddyLabsCo/pin-glide-mac",
      run,
      date: "2026-12-29",
    });
    assert.equal(result.status, "noop");
    assert.equal(result.pullRequest, "unchanged");
    assert.equal(fixture.git(fixture.repo, "rev-parse", "HEAD"), beforeHead);
    assert.equal(ghCalls.length, 0);
    assert.equal(
      spawnSync("git", ["ls-remote", "--heads", fixture.remote, "auto-release"], {
        encoding: "utf8",
      }).stdout.trim(),
      beforeRemote,
    );
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("propose-release CLI reports no-op without a null commit SHA", () => {
  const fixture = makeGitFixture();
  const script = fileURLToPath(new URL("./propose-release.mjs", import.meta.url));
  try {
    const mergedChangelog = updateChangelog(CHANGELOG_FILE, "0.1.0", "2026-12-28");
    writeFileSync(join(fixture.repo, "CHANGELOG.md"), mergedChangelog);
    fixture.git(fixture.repo, "add", "CHANGELOG.md");
    fixture.git(fixture.repo, "commit", "-qm", "merge release proposal");
    fixture.git(fixture.repo, "push", "-q", "origin", "main");
    const result = spawnSync(
      process.execPath,
      [script, "--root", fixture.repo, "--repo", "BuddyLabsCo/pin-glide-mac"],
      { encoding: "utf8" },
    );
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Release Proposal unchanged for v0\.1\.0\./);
    assert.doesNotMatch(result.stdout, /at null/);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});

test("check-version CLI and parseCliArgs validate the repository version file", () => {
  const fixture = makeGitFixture();
  const script = fileURLToPath(new URL("./propose-release.mjs", import.meta.url));
  try {
    const ok = spawnSync(process.execPath, [script, "--root", fixture.repo, "--check-version"], {
      encoding: "utf8",
    });
    assert.equal(ok.status, 0, ok.stderr);
    assert.match(ok.stdout, /Version 0\.1\.0 is consistent/);
    writeFileSync(
      join(fixture.repo, "Config", "Version.xcconfig"),
      "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = 0.1.0\n",
    );
    const bad = spawnSync(process.execPath, [script, "--root", fixture.repo, "--check-version"], {
      encoding: "utf8",
    });
    assert.equal(bad.status, 1);
    assert.match(bad.stderr, /CURRENT_PROJECT_VERSION must be \$\(MARKETING_VERSION\)/);
    const args = parseCliArgs(["--check-version", "--root", fixture.repo], {
      GITHUB_REPOSITORY: "o/r",
    });
    assert.equal(args.checkVersion, true);
    assert.equal(args.repo, "o/r");
    assert.equal(args.rootDir, fixture.repo);
  } finally {
    rmSync(fixture.root, { recursive: true, force: true });
  }
});
