import { spawnSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { requireOptionValue } from "../quality/options.mjs";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const VERSION_FILE = "Config/Version.xcconfig";
export const CHANGELOG_FILE = "CHANGELOG.md";
export const AUTO_RELEASE_BRANCH = "auto-release";
export const BASE_BRANCH = "main";
export const INITIAL_VERSION = "0.1.0";

const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

export function compareSemver(left, right) {
  if (!SEMVER_RE.test(left) || !SEMVER_RE.test(right)) {
    throw new Error(`Invalid SemVer comparison: '${left}' vs '${right}'`);
  }
  const a = left.split(".").map((part) => Number.parseInt(part, 10));
  const b = right.split(".").map((part) => Number.parseInt(part, 10));
  for (let index = 0; index < 3; index += 1) {
    if (a[index] !== b[index]) return a[index] > b[index] ? 1 : -1;
  }
  return 0;
}

export function bumpPatch(version) {
  if (!SEMVER_RE.test(version)) throw new Error(`Invalid SemVer version '${version}'`);
  const [major, minor, patch] = version.split(".").map((part) => Number.parseInt(part, 10));
  return `${major}.${minor}.${patch + 1}`;
}

export function parseVersionXcconfig(text) {
  const match = /^\s*MARKETING_VERSION\s*=\s*(\S+)\s*$/m.exec(text ?? "");
  if (!match) throw new Error("Config/Version.xcconfig is missing MARKETING_VERSION.");
  const version = match[1];
  if (!SEMVER_RE.test(version)) {
    throw new Error(`MARKETING_VERSION '${version}' must be SemVer X.Y.Z.`);
  }
  return version;
}

export function parseCurrentProjectVersion(text) {
  const match = /^\s*CURRENT_PROJECT_VERSION\s*=\s*(.+?)\s*$/m.exec(text ?? "");
  if (!match) throw new Error("Config/Version.xcconfig is missing CURRENT_PROJECT_VERSION.");
  return match[1].trim();
}

export function updateVersionXcconfig(text, version) {
  if (!SEMVER_RE.test(version)) throw new Error(`Invalid SemVer version '${version}'`);
  if (!/^\s*MARKETING_VERSION\s*=/m.test(text ?? "")) {
    throw new Error("Config/Version.xcconfig is missing MARKETING_VERSION.");
  }
  let updated = text.replace(/^(\s*MARKETING_VERSION\s*=\s*).*$/m, `$1${version}`);
  if (/^\s*CURRENT_PROJECT_VERSION\s*=/m.test(updated)) {
    updated = updated.replace(
      /^(\s*CURRENT_PROJECT_VERSION\s*=\s*).*$/m,
      "$1$(MARKETING_VERSION)",
    );
  }
  return updated;
}

export function computeTargetVersion({
  currentVersion,
  releasedVersions = [],
  remoteProposalVersion = null,
}) {
  if (!SEMVER_RE.test(currentVersion)) {
    throw new Error(`Invalid current version '${currentVersion}'`);
  }
  const released = new Set(releasedVersions.filter((version) => SEMVER_RE.test(version)));
  let target;
  if (released.has(currentVersion)) {
    target = bumpPatch(currentVersion);
  } else if (compareSemver(currentVersion, INITIAL_VERSION) > 0) {
    target = currentVersion;
  } else {
    target = INITIAL_VERSION;
  }
  while (released.has(target)) target = bumpPatch(target);
  if (
    remoteProposalVersion &&
    SEMVER_RE.test(remoteProposalVersion) &&
    !released.has(remoteProposalVersion) &&
    compareSemver(remoteProposalVersion, target) > 0
  ) {
    target = remoteProposalVersion;
    while (released.has(target)) target = bumpPatch(target);
  }
  return target;
}

export function updateChangelog(text, version, date) {
  if (!SEMVER_RE.test(version)) throw new Error(`Invalid SemVer version '${version}'`);
  const normalized = String(text ?? "").replace(/\r\n/g, "\n");
  if (new RegExp(`^## \\[v?${version.replace(/\./g, "\\.")}\\]`, "m").test(normalized)) {
    return normalized;
  }
  const unreleasedHeading = "## [Unreleased]";
  const headingIndex = normalized.indexOf(unreleasedHeading);
  if (headingIndex === -1) return normalized;
  const afterHeading = headingIndex + unreleasedHeading.length;
  const nextSection = normalized.indexOf("\n## [", afterHeading);
  const unreleasedBody = (
    nextSection === -1 ? normalized.slice(afterHeading) : normalized.slice(afterHeading, nextSection)
  ).trim();
  if (!unreleasedBody) return normalized;
  const prefix = normalized.slice(0, headingIndex);
  const suffix = nextSection === -1 ? "" : normalized.slice(nextSection);
  return `${prefix}${unreleasedHeading}\n\n## [${version}] - ${date}\n\n${unreleasedBody}\n${suffix}`;
}

export function updateChangelogWithFallback(text, version, date, fallbackBody) {
  const normalized = normalizeChangelog(text);
  if (hasVersionSection(normalized, version)) return normalized;
  if (extractUnreleasedBody(normalized)) return updateChangelog(normalized, version, date);
  if (!String(fallbackBody ?? "").trim()) return normalized;
  if (!/^## \[Unreleased\]$/m.test(normalized)) return normalized;
  const injected = replaceSectionBody(
    normalized,
    (line) => line === "## [Unreleased]",
    fallbackBody,
  );
  return updateChangelog(injected, version, date);
}

export function checkVersionConsistency({ versionFile, expectedVersion = null }) {
  const version = parseVersionXcconfig(versionFile);
  const currentProjectVersion = parseCurrentProjectVersion(versionFile);
  if (currentProjectVersion !== "$(MARKETING_VERSION)") {
    throw new Error(
      `CURRENT_PROJECT_VERSION must be $(MARKETING_VERSION) (found ${currentProjectVersion}).`,
    );
  }
  if (expectedVersion && version !== expectedVersion) {
    throw new Error(`MARKETING_VERSION ${version} does not match expected ${expectedVersion}.`);
  }
  return { version, currentProjectVersion };
}

function normalizeChangelog(text) {
  return String(text ?? "").replace(/\r\n/g, "\n");
}

function findSection(lines, headingPredicate) {
  const start = lines.findIndex((line) => headingPredicate(line.trim()));
  if (start === -1) return null;
  let end = lines.length;
  for (let index = start + 1; index < lines.length; index += 1) {
    if (/^## \[/.test(lines[index].trim())) {
      end = index;
      break;
    }
  }
  return { start, end, body: lines.slice(start + 1, end).join("\n").trim() };
}

export function extractUnreleasedBody(changelog) {
  const lines = normalizeChangelog(changelog).split("\n");
  const section = findSection(lines, (line) => line === "## [Unreleased]");
  return section ? section.body : "";
}

export function hasVersionSection(changelog, version) {
  const heading = new RegExp(`^## \\[v?${version.replace(/\./g, "\\.")}\\](?:\\s|$)`);
  return normalizeChangelog(changelog)
    .split("\n")
    .some((line) => heading.test(line.trim()));
}

function parseBodyGroups(body) {
  const groups = [];
  for (const rawLine of normalizeChangelog(body).split("\n")) {
    const line = rawLine.trim();
    if (!line) continue;
    if (/^###+\s/.test(line)) {
      groups.push({ heading: line, lines: [] });
    } else {
      if (groups.length === 0) groups.push({ heading: "", lines: [] });
      groups.at(-1).lines.push(line);
    }
  }
  return groups;
}

export function mergeChangelogBodies(primaryBody, extraBody) {
  const primary = parseBodyGroups(primaryBody);
  const order = [...primary];
  for (const group of parseBodyGroups(extraBody)) {
    let target = order.find((entry) => entry.heading === group.heading);
    if (!target) {
      target = { heading: group.heading, lines: [] };
      order.push(target);
    }
    for (const line of group.lines) {
      if (!target.lines.includes(line)) target.lines.push(line);
    }
  }
  return order
    .map((group) => {
      const lines = group.lines.join("\n");
      if (group.heading && lines) return `${group.heading}\n${lines}`;
      return group.heading || lines;
    })
    .filter(Boolean)
    .join("\n\n");
}

function replaceSectionBody(changelog, headingPredicate, newBody) {
  const normalized = normalizeChangelog(changelog);
  const trailingNewline = normalized.endsWith("\n");
  const lines = normalized.split("\n");
  const section = findSection(lines, headingPredicate);
  if (!section) {
    return `${normalized.trimEnd()}\n\n${newBody.trim()}\n`;
  }
  const rebuilt = [
    ...lines.slice(0, section.start + 1),
    "",
    ...newBody.trim().split("\n"),
    ...(section.end < lines.length ? ["", ...lines.slice(section.end)] : []),
  ].join("\n");
  return trailingNewline && !rebuilt.endsWith("\n") ? `${rebuilt}\n` : rebuilt;
}

export function mergeReleaseChangelog({
  remoteChangelog,
  mainChangelog,
  version,
  date,
  fallbackBody = null,
}) {
  const remote = normalizeChangelog(remoteChangelog);
  const mainUnreleased = extractUnreleasedBody(mainChangelog);
  const versionHeading = (line) =>
    new RegExp(`^## \\[v?${version.replace(/\./g, "\\.")}\\](?:\\s|$)`).test(line);
  if (hasVersionSection(remote, version)) {
    const lines = remote.split("\n");
    const section = findSection(lines, versionHeading);
    const mergedBody = mergeChangelogBodies(section.body, mainUnreleased);
    return replaceSectionBody(remote, versionHeading, mergedBody || section.body);
  }
  const remoteUnreleased = extractUnreleasedBody(remote);
  const mergedUnreleased = mergeChangelogBodies(remoteUnreleased, mainUnreleased);
  const withMergedUnreleased = replaceSectionBody(
    remote,
    (line) => line === "## [Unreleased]",
    mergedUnreleased,
  );
  return updateChangelogWithFallback(withMergedUnreleased, version, date, fallbackBody);
}

export function latestReleasedVersion(releasedVersions) {
  const valid = releasedVersions.filter((version) => SEMVER_RE.test(version));
  if (valid.length === 0) return null;
  return [...valid].sort(compareSemver).at(-1);
}

export function hasReleasableChanges(paths) {
  return paths.some((path) => {
    const normalized = String(path ?? "").trim();
    return normalized.length > 0 && !normalized.startsWith(".github/");
  });
}

export function listChangedFilesSinceTag({ rootDir, tag, run = defaultRun, remote = "origin" }) {
  const diff = () =>
    run("git", ["diff", "--name-only", `${tag}..HEAD`], { cwd: rootDir, capture: true });
  let output;
  try {
    output = diff();
  } catch {
    run("git", ["fetch", "--no-tags", remote, `refs/tags/${tag}:refs/tags/${tag}`], {
      cwd: rootDir,
      capture: true,
    });
    output = diff();
  }
  return output
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);
}

export function parseReleasedVersions(lsRemoteOutput) {
  const versions = [];
  for (const line of String(lsRemoteOutput ?? "").split(/\r?\n/)) {
    const match = /\trefs\/tags\/v(\S+)$/.exec(line.trim());
    if (match && SEMVER_RE.test(match[1])) versions.push(match[1]);
  }
  return [...new Set(versions)].sort(compareSemver);
}

export function parseRemoteBranchSha(lsRemoteOutput) {
  const line = String(lsRemoteOutput ?? "")
    .split(/\r?\n/)
    .map((entry) => entry.trim())
    .find(Boolean);
  return line ? line.split(/\s+/)[0] : "";
}

export function proposalTitle(version) {
  return `chore: propose release v${version}`;
}

export function proposalBody(version) {
  return [
    `## Release Proposal v${version}`,
    "",
    `- Bumps \`${VERSION_FILE}\` to \`${version}\`.`,
    `- Updates \`${CHANGELOG_FILE}\` for release \`v${version}\`.`,
    "",
    "This pull request is maintained automatically by `buddylabs-release-bot`.",
    "",
  ].join("\n");
}

export function assertReleaseProposalRace({
  openPullRequests,
  observedRemoteSha,
  currentRemoteSha,
}) {
  if (!Array.isArray(openPullRequests)) {
    throw new Error("gh pr list did not return an array.");
  }
  if (openPullRequests.length > 1) {
    throw new Error(
      `Race detected: found ${openPullRequests.length} open ${AUTO_RELEASE_BRANCH} -> ${BASE_BRANCH} pull requests.`,
    );
  }
  if (observedRemoteSha !== currentRemoteSha) {
    throw new Error(
      `Race detected: remote ${AUTO_RELEASE_BRANCH} branch moved from '${observedRemoteSha || "<none>"}' to '${currentRemoteSha || "<none>"}' while preparing the Release Proposal.`,
    );
  }
  return openPullRequests[0] ?? null;
}

export function defaultRun(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd ?? DEFAULT_ROOT,
    env: options.env ?? process.env,
    encoding: "utf8",
    input: options.input,
    maxBuffer: 32 * 1024 * 1024,
    stdio: [options.input === undefined ? "ignore" : "pipe", "pipe", "pipe"],
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    const detail = [result.stderr, result.stdout].filter(Boolean).join("\n").trim();
    throw new Error(
      `${command} ${args.join(" ")} failed (${result.status})${detail ? `: ${detail}` : ""}`,
    );
  }
  return result.stdout ?? "";
}

export function readRemoteProposalState({ rootDir, run = defaultRun, remote = "origin" }) {
  const branchList = run(
    "git",
    ["ls-remote", remote, `refs/heads/${AUTO_RELEASE_BRANCH}`],
    { cwd: rootDir, capture: true },
  );
  const sha = parseRemoteBranchSha(branchList);
  if (!sha) return { sha: "", version: null, changelog: null };
  run("git", ["fetch", "--no-tags", remote, AUTO_RELEASE_BRANCH], {
    cwd: rootDir,
    capture: true,
  });
  const versionFile = run("git", ["show", `FETCH_HEAD:${VERSION_FILE}`], {
    cwd: rootDir,
    capture: true,
  });
  const changelog = run("git", ["show", `FETCH_HEAD:${CHANGELOG_FILE}`], {
    cwd: rootDir,
    capture: true,
  });
  return { sha, version: parseVersionXcconfig(versionFile), changelog };
}

export function listReleasedVersions({ rootDir, run = defaultRun, remote = "origin" }) {
  const output = run("git", ["ls-remote", "--tags", "--refs", remote], {
    cwd: rootDir,
    capture: true,
  });
  return parseReleasedVersions(output);
}

export function listOpenAutoReleasePullRequests({ rootDir, repo, run = defaultRun, gh = "gh" }) {
  const output = run(
    gh,
    [
      "pr",
      "list",
      "--repo",
      repo,
      "--head",
      AUTO_RELEASE_BRANCH,
      "--base",
      BASE_BRANCH,
      "--state",
      "open",
      "--json",
      "number,title,body,url,isCrossRepository",
    ],
    { cwd: rootDir, capture: true },
  );
  const parsed = JSON.parse(output || "[]");
  return parsed.filter((pullRequest) => pullRequest.isCrossRepository !== true);
}

function noopProposalResult(version) {
  return {
    status: "noop",
    version,
    tag: `v${version}`,
    title: null,
    commitSha: null,
    pullRequest: "unchanged",
    pullRequestNumber: null,
  };
}

function assessReleasableChanges({
  rootDir,
  run,
  remote,
  releasedVersions,
  mainChangelog,
  currentVersion,
}) {
  const latestTag = latestReleasedVersion(releasedVersions);
  if (latestTag) {
    const changedFiles = listChangedFilesSinceTag({
      rootDir,
      tag: `v${latestTag}`,
      run,
      remote,
    });
    return hasReleasableChanges(changedFiles);
  }
  return (
    Boolean(extractUnreleasedBody(mainChangelog)) ||
    compareSemver(currentVersion, INITIAL_VERSION) > 0
  );
}

function buildProposalFiles({
  mainVersionText,
  mainChangelog,
  targetVersion,
  date,
  releasableChanges,
  remoteState,
  releasedVersions,
}) {
  const fallbackBody = `### Changed\n\n- Release v${targetVersion}.`;
  const nextVersionFile = updateVersionXcconfig(mainVersionText, targetVersion);
  const useRemoteChangelog =
    remoteState.changelog !== null &&
    remoteState.version === targetVersion &&
    !releasedVersions.includes(targetVersion);
  const nextChangelog = useRemoteChangelog
    ? mergeReleaseChangelog({
        remoteChangelog: remoteState.changelog,
        mainChangelog,
        version: targetVersion,
        date,
        fallbackBody: releasableChanges ? fallbackBody : null,
      })
    : updateChangelogWithFallback(
        mainChangelog,
        targetVersion,
        date,
        releasableChanges ? fallbackBody : null,
      );
  return { nextVersionFile, nextChangelog };
}

export function maintainReleaseProposal({
  rootDir = DEFAULT_ROOT,
  repo,
  run = defaultRun,
  gh = "gh",
  remote = "origin",
  date = new Date().toISOString().slice(0, 10),
  log = () => {},
} = {}) {
  if (!repo) throw new Error("Repository (owner/name) is required.");
  const mainVersionText = readFileSync(join(rootDir, VERSION_FILE), "utf8");
  const mainChangelog = readFileSync(join(rootDir, CHANGELOG_FILE), "utf8");
  const currentVersion = parseVersionXcconfig(mainVersionText);
  const releasedVersions = listReleasedVersions({ rootDir, run, remote });
  const remoteState = readRemoteProposalState({ rootDir, run, remote });
  const targetVersion = computeTargetVersion({
    currentVersion,
    releasedVersions,
    remoteProposalVersion: remoteState.version,
  });
  log(
    `Preparing Release Proposal v${targetVersion} from main ${currentVersion} (remote auto-release ${remoteState.version ?? "<none>"}).`,
  );
  const noop = (reason) => {
    log(`No Release Proposal changes for v${targetVersion}: ${reason}`);
    return noopProposalResult(targetVersion);
  };
  if (targetVersion === currentVersion && hasVersionSection(mainChangelog, targetVersion)) {
    return noop("main already contains the release changelog section and awaits tagging");
  }
  const releasableChanges = assessReleasableChanges({
    rootDir,
    run,
    remote,
    releasedVersions,
    mainChangelog,
    currentVersion,
  });
  if (!releasableChanges) {
    return noop("no releasable changes outside .github/ since the latest release");
  }
  const { nextVersionFile, nextChangelog } = buildProposalFiles({
    mainVersionText,
    mainChangelog,
    targetVersion,
    date,
    releasableChanges,
    remoteState,
    releasedVersions,
  });
  checkVersionConsistency({ versionFile: nextVersionFile, expectedVersion: targetVersion });
  if (nextVersionFile === mainVersionText && nextChangelog === mainChangelog) {
    return noop("proposal files are already up to date");
  }

  run("git", ["checkout", "-B", AUTO_RELEASE_BRANCH], { cwd: rootDir, capture: true });
  writeFileSync(join(rootDir, VERSION_FILE), nextVersionFile, "utf8");
  writeFileSync(join(rootDir, CHANGELOG_FILE), nextChangelog, "utf8");

  run("git", ["add", "--", VERSION_FILE, CHANGELOG_FILE], { cwd: rootDir, capture: true });
  const staged = run("git", ["diff", "--cached", "--name-only"], { cwd: rootDir, capture: true })
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean)
    .sort();
  const ownedFiles = [CHANGELOG_FILE, VERSION_FILE].sort();
  if (staged.length === 0 || staged.some((file) => !ownedFiles.includes(file))) {
    throw new Error(
      `Release Proposal must only own ${VERSION_FILE} and ${CHANGELOG_FILE}; staged [${staged.join(", ")}].`,
    );
  }
  const title = proposalTitle(targetVersion);
  run("git", ["commit", "-m", title], { cwd: rootDir, capture: true });
  const commitSha = run("git", ["rev-parse", "HEAD"], { cwd: rootDir, capture: true }).trim();

  const latestBranchSha = parseRemoteBranchSha(
    run("git", ["ls-remote", remote, `refs/heads/${AUTO_RELEASE_BRANCH}`], {
      cwd: rootDir,
      capture: true,
    }),
  );
  const openPullRequests = listOpenAutoReleasePullRequests({ rootDir, repo, run, gh });
  const existingPullRequest = assertReleaseProposalRace({
    openPullRequests,
    observedRemoteSha: remoteState.sha,
    currentRemoteSha: latestBranchSha,
  });

  run(
    "git",
    [
      "push",
      `--force-with-lease=refs/heads/${AUTO_RELEASE_BRANCH}:${remoteState.sha}`,
      remote,
      `HEAD:refs/heads/${AUTO_RELEASE_BRANCH}`,
    ],
    { cwd: rootDir, capture: true },
  );

  const body = proposalBody(targetVersion);
  if (existingPullRequest) {
    run(
      gh,
      [
        "pr",
        "edit",
        String(existingPullRequest.number),
        "--repo",
        repo,
        "--title",
        title,
        "--body",
        body,
      ],
      { cwd: rootDir, capture: true },
    );
  } else {
    run(
      gh,
      [
        "pr",
        "create",
        "--repo",
        repo,
        "--base",
        BASE_BRANCH,
        "--head",
        AUTO_RELEASE_BRANCH,
        "--title",
        title,
        "--body",
        body,
      ],
      { cwd: rootDir, capture: true },
    );
  }
  return {
    version: targetVersion,
    tag: `v${targetVersion}`,
    title,
    commitSha,
    pullRequest: existingPullRequest ? "updated" : "created",
    pullRequestNumber: existingPullRequest?.number ?? null,
  };
}

export function parseCliArgs(argv, env = process.env) {
  const parsed = {
    checkVersion: false,
    expectedVersion: null,
    rootDir: DEFAULT_ROOT,
    repo: env.GITHUB_REPOSITORY ?? null,
    date: new Date().toISOString().slice(0, 10),
    help: false,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--check-version") {
      parsed.checkVersion = true;
    } else if (arg === "-h" || arg === "--help") {
      parsed.help = true;
    } else if (arg === "--expected-version") {
      parsed.expectedVersion = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--root") {
      parsed.rootDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--repo") {
      parsed.repo = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--date") {
      parsed.date = requireOptionValue(argv, index, arg);
      index += 1;
    } else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }
  return parsed;
}

const USAGE = `Usage:
  node scripts/release/propose-release.mjs [--root <repo>] [--repo <owner/name>] [--date YYYY-MM-DD]
  node scripts/release/propose-release.mjs --check-version [--expected-version X.Y.Z]`;

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    if (args.help) {
      console.log(USAGE);
    } else if (args.checkVersion) {
      const result = checkVersionConsistency({
        versionFile: readFileSync(join(args.rootDir, VERSION_FILE), "utf8"),
        expectedVersion: args.expectedVersion,
      });
      console.log(`Version ${result.version} is consistent with Config/Version.xcconfig.`);
    } else {
      const result = maintainReleaseProposal({
        rootDir: args.rootDir,
        repo: args.repo,
        date: args.date,
        log: (message) => console.log(message),
      });
      if (result.status === "noop") {
        console.log(`Release Proposal unchanged for v${result.version}.`);
      } else {
        console.log(
          `Release Proposal v${result.version} ${result.pullRequest} at ${result.commitSha}`,
        );
      }
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
