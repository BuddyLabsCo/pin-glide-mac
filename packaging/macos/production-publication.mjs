import { spawnSync } from "node:child_process";
import {
  appendFileSync,
  existsSync,
  readFileSync,
} from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { sha256Hex } from "../../scripts/quality/install-tools.mjs";
import { requireOptionValue } from "../../scripts/quality/options.mjs";
import {
  DEFAULT_ROOT,
  DMG_FILENAMES,
  RELEASE_CANDIDATE_NAME,
  SHA256SUMS_NAME,
  SIGNING_SECRET_NAMES,
  defaultRun,
  parseVersionXcconfig,
} from "./build.mjs";

export const DEFAULT_RELEASE_BRANCH = "main";
export const CANDIDATE_ARTIFACT_NAME = "production-release-candidate";
export const PRODUCTION_SECRET_NAMES = ["PINGLIDE_SERVICE_URL", ...SIGNING_SECRET_NAMES];
export const PLAN_BUILD = "build";
export const PLAN_RECOVER = "recover";
export const PLAN_SKIP = "skip";

export const GATEKEEPER_NOTICE = [
  "## Installing this unsigned build on macOS",
  "",
  "This release is ad-hoc signed and not notarized by Apple. On macOS 15 and macOS 26, Gatekeeper blocks the first launch until you approve it:",
  "",
  "1. Open `Pin-Glide-arm64-unsigned.dmg` and drag **Pin Glide.app** to **Applications** before launching it. Running it from the mounted disk image triggers App Translocation, which breaks Keychain and login-item behavior.",
  "2. Open **System Settings › Privacy & Security**, scroll to the Security section, and click **Open Anyway** next to the Pin Glide message.",
  "3. Confirm **Open** in the Gatekeeper dialog. Pin Glide launches and opens normally from then on.",
  "",
  "Developer ID builds are signed, notarized, and stapled, so they launch without this prompt and keep the same Keychain item across upgrades. Unsigned ad-hoc builds may prompt for Keychain access again after an upgrade because macOS identifies ad-hoc signed binaries by their build hash.",
].join("\n");

const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const SHA1_RE = /^[0-9a-f]{40}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;
const SHA256SUMS_LINE_RE = /^([0-9a-f]{64})  ([^\n]+)\n$/;

function isNotFound(error) {
  return /\b404\b|Not Found/i.test(String(error?.message ?? ""));
}

export function extractChangelogSection(changelog, version) {
  const lines = String(changelog ?? "").replace(/\r\n/g, "\n").split("\n");
  const heading = new RegExp(`^## \\[v?${version.replace(/\./g, "\\.")}\\](?:\\s+-\\s+.*)?$`);
  const start = lines.findIndex((line) => heading.test(line.trim()));
  if (start === -1) {
    throw new Error(`CHANGELOG.md has no "## [${version}]" section for release notes.`);
  }
  const body = [];
  for (let index = start + 1; index < lines.length; index += 1) {
    if (/^##\s+\[/.test(lines[index])) break;
    body.push(lines[index]);
  }
  const text = body.join("\n").trim();
  if (!text) {
    throw new Error(`CHANGELOG.md section "## [${version}]" is empty.`);
  }
  return text;
}

export function buildReleaseNotes({ changelog, version, mode }) {
  if (mode !== "signed" && mode !== "unsigned") {
    throw new Error(`Invalid release mode '${mode}' (expected signed or unsigned).`);
  }
  const notes = extractChangelogSection(changelog, version);
  if (mode === "signed") return notes;
  return `${notes}\n\n---\n\n${GATEKEEPER_NOTICE}`;
}

export function validateReleaseCandidate(candidate) {
  const violations = [];
  if (!candidate || typeof candidate !== "object" || Array.isArray(candidate)) {
    throw new Error("release-candidate.json must be a JSON object.");
  }
  if (candidate.schema_version !== 1) violations.push("schema_version must be 1");
  if (typeof candidate.version !== "string" || !SEMVER_RE.test(candidate.version)) {
    violations.push("version must be SemVer X.Y.Z");
  }
  const expectedTag = typeof candidate.version === "string" ? `v${candidate.version}` : null;
  if (candidate.tag !== expectedTag) violations.push(`tag must be ${expectedTag}`);
  if (typeof candidate.commit_sha !== "string" || !SHA1_RE.test(candidate.commit_sha)) {
    violations.push("commit_sha must be a 40-character lowercase SHA");
  }
  if (candidate.mode !== "signed" && candidate.mode !== "unsigned") {
    violations.push("mode must be signed or unsigned");
  } else if (candidate.dmg_filename !== DMG_FILENAMES[candidate.mode]) {
    violations.push(`dmg_filename must be ${DMG_FILENAMES[candidate.mode]} for mode ${candidate.mode}`);
  }
  if (typeof candidate.dmg_sha256 !== "string" || !SHA256_RE.test(candidate.dmg_sha256)) {
    violations.push("dmg_sha256 must be a 64-character lowercase SHA-256");
  }
  if (candidate.checksum_filename !== SHA256SUMS_NAME) {
    violations.push(`checksum_filename must be ${SHA256SUMS_NAME}`);
  }
  if (typeof candidate.checksum_sha256 !== "string" || !SHA256_RE.test(candidate.checksum_sha256)) {
    violations.push("checksum_sha256 must be a 64-character lowercase SHA-256");
  }
  if (violations.length > 0) {
    throw new Error(
      `Invalid release-candidate.json (${violations.length} violation(s)):\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
  return candidate;
}

export function verifyCandidateFiles({
  candidateDir,
  expectedVersion = null,
  expectedTag = null,
  expectedCommitSha = null,
}) {
  const candidatePath = join(candidateDir, RELEASE_CANDIDATE_NAME);
  if (!existsSync(candidatePath)) {
    throw new Error(`Release candidate is missing ${candidatePath}`);
  }
  const candidate = validateReleaseCandidate(JSON.parse(readFileSync(candidatePath, "utf8")));
  if (expectedVersion && candidate.version !== expectedVersion) {
    throw new Error(
      `release-candidate.json version ${candidate.version} does not match expected ${expectedVersion}`,
    );
  }
  if (expectedTag && candidate.tag !== expectedTag) {
    throw new Error(`release-candidate.json tag ${candidate.tag} does not match expected ${expectedTag}`);
  }
  if (expectedCommitSha && candidate.commit_sha !== expectedCommitSha) {
    throw new Error(
      `release-candidate.json commit_sha ${candidate.commit_sha} does not match expected ${expectedCommitSha}`,
    );
  }
  const dmgPath = join(candidateDir, candidate.dmg_filename);
  const checksumPath = join(candidateDir, candidate.checksum_filename);
  if (!existsSync(dmgPath)) throw new Error(`Release candidate is missing ${candidate.dmg_filename}`);
  if (!existsSync(checksumPath)) throw new Error(`Release candidate is missing ${candidate.checksum_filename}`);
  const checksumText = readFileSync(checksumPath, "utf8");
  const expectedChecksumText = `${candidate.dmg_sha256}  ${candidate.dmg_filename}\n`;
  if (checksumText !== expectedChecksumText) {
    throw new Error("SHA256SUMS.txt must be exactly one two-space line matching release-candidate.json");
  }
  const actualDmgSha = sha256Hex(readFileSync(dmgPath));
  if (actualDmgSha !== candidate.dmg_sha256) {
    throw new Error(
      `DMG SHA-256 mismatch: release-candidate.json has ${candidate.dmg_sha256}, file has ${actualDmgSha}`,
    );
  }
  const actualChecksumSha = sha256Hex(Buffer.from(checksumText, "utf8"));
  if (actualChecksumSha !== candidate.checksum_sha256) {
    throw new Error(
      `SHA256SUMS.txt SHA-256 mismatch: release-candidate.json has ${candidate.checksum_sha256}, file has ${actualChecksumSha}`,
    );
  }
  return {
    candidate,
    files: {
      [candidate.dmg_filename]: dmgPath,
      [candidate.checksum_filename]: checksumPath,
    },
    digests: {
      [candidate.dmg_filename]: candidate.dmg_sha256,
      [candidate.checksum_filename]: candidate.checksum_sha256,
    },
  };
}

export function parseTwoSpaceChecksum(text) {
  const match = SHA256SUMS_LINE_RE.exec(String(text ?? ""));
  if (!match) {
    throw new Error("SHA256SUMS.txt must contain exactly one `<sha256>  <filename>\\n` line");
  }
  return { sha256: match[1], filename: match[2] };
}

async function remoteAssetSha256(asset, { repo, client }) {
  if (typeof asset.digest === "string" && asset.digest.startsWith("sha256:")) {
    return asset.digest.slice("sha256:".length).toLowerCase();
  }
  const bytes = await client.downloadAsset({ repo, assetId: asset.id, asset });
  return sha256Hex(bytes);
}

export async function verifyReleaseAssetDigests({ repo, release, expectedDigests, client }) {
  const violations = [];
  const assetsByName = new Map((release.assets ?? []).map((asset) => [asset.name, asset]));
  const resolved = {};
  for (const [filename, expected] of Object.entries(expectedDigests)) {
    const asset = assetsByName.get(filename);
    if (!asset) {
      violations.push(`release asset ${filename} is missing`);
      continue;
    }
    const actual = await remoteAssetSha256(asset, { repo, client });
    resolved[filename] = actual;
    if (actual !== expected) {
      violations.push(
        `release asset ${filename} SHA-256 mismatch: expected ${expected}, got ${actual}`,
      );
    }
  }
  if (violations.length > 0) {
    throw new Error(
      `Release asset verification failed (${violations.length} violation(s)):\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
  return resolved;
}

async function verifyDraftAssetsFromRelease({ repo, release, mode, client }) {
  const dmgFilename = DMG_FILENAMES[mode];
  const assetsByName = new Map((release.assets ?? []).map((asset) => [asset.name, asset]));
  const checksumAsset = assetsByName.get(SHA256SUMS_NAME);
  const dmgAsset = assetsByName.get(dmgFilename);
  if (!checksumAsset || !dmgAsset) {
    throw new Error(
      `Draft release is missing ${checksumAsset ? dmgFilename : SHA256SUMS_NAME}; a verified release candidate artifact is required to rebuild.`,
    );
  }
  const checksumBytes = await client.downloadAsset({ repo, assetId: checksumAsset.id, asset: checksumAsset });
  const checksumSha = sha256Hex(checksumBytes);
  const checksumDigest = await remoteAssetSha256(checksumAsset, { repo, client });
  if (checksumDigest !== checksumSha) {
    throw new Error("Draft SHA256SUMS.txt digest does not match embedded checksum digest.");
  }
  const parsed = parseTwoSpaceChecksum(checksumBytes.toString("utf8"));
  if (parsed.filename !== dmgFilename) {
    throw new Error(
      `Draft SHA256SUMS.txt names '${parsed.filename}', expected '${dmgFilename}'.`,
    );
  }
  const dmgBytes = await client.downloadAsset({ repo, assetId: dmgAsset.id, asset: dmgAsset });
  const dmgSha = sha256Hex(dmgBytes);
  if (dmgSha !== parsed.sha256) {
    throw new Error(
      `Draft DMG SHA-256 mismatch: SHA256SUMS.txt has ${parsed.sha256}, downloaded asset has ${dmgSha}`,
    );
  }
  const dmgDigest = await remoteAssetSha256(dmgAsset, { repo, client });
  if (dmgDigest !== dmgSha) {
    throw new Error("Draft DMG asset digest does not match downloaded SHA-256.");
  }
  return {
    digests: {
      [dmgFilename]: dmgSha,
      [SHA256SUMS_NAME]: checksumSha,
    },
  };
}

export function findReleaseForTag(releases, tag) {
  if (!Array.isArray(releases)) throw new Error("GitHub releases response must be an array.");
  return releases.find((release) => release.tag_name === tag) ?? null;
}

export function determineProductionPlan({ release, candidateArtifactExists }) {
  if (release && release.draft === false) {
    return { plan: PLAN_SKIP, reason: "release is already published" };
  }
  if (release && release.draft === true) {
    const names = new Set((release.assets ?? []).map((asset) => asset.name));
    const complete =
      names.has(SHA256SUMS_NAME) &&
      (names.has(DMG_FILENAMES.signed) || names.has(DMG_FILENAMES.unsigned));
    if (complete || candidateArtifactExists) {
      return { plan: PLAN_RECOVER, reason: "draft release or verified candidate artifact exists" };
    }
    return { plan: PLAN_BUILD, reason: "draft release is incomplete and no candidate artifact exists" };
  }
  if (candidateArtifactExists) {
    return { plan: PLAN_RECOVER, reason: "verified candidate artifact exists" };
  }
  return { plan: PLAN_BUILD, reason: "no release, draft, or candidate artifact exists" };
}

export async function verifyMergedReleaseProposalCommit({
  repo,
  commitSha,
  client,
  baseBranch = DEFAULT_RELEASE_BRANCH,
}) {
  if (!SHA1_RE.test(String(commitSha ?? ""))) {
    throw new Error(`Invalid commit SHA '${commitSha}' for production release configuration.`);
  }
  const pulls = await client.get(`/repos/${repo}/commits/${commitSha}/pulls`);
  if (!Array.isArray(pulls)) {
    throw new Error("GitHub commit pulls response was not an array.");
  }
  const match = pulls.find(
    (pull) =>
      pull &&
      pull.merged_at &&
      pull.base?.ref === baseBranch &&
      pull.base?.repo?.full_name === repo &&
      pull.head?.ref === "auto-release" &&
      pull.head?.repo?.full_name === repo &&
      pull.merge_commit_sha === commitSha,
  );
  if (!match) {
    throw new Error(
      `Commit ${commitSha} is not the exact merged same-repo auto-release -> ${baseBranch} Release Proposal commit.`,
    );
  }
  return match;
}

async function listConfiguredNames({ client, path }) {
  try {
    const response = await client.get(path);
    const entries = response?.variables ?? response?.secrets ?? [];
    return entries.map((entry) => entry.name).filter(Boolean);
  } catch (error) {
    if (isNotFound(error)) return [];
    throw error;
  }
}

export async function assertEnvironmentScopedConfig({
  repo,
  org = repo.split("/")[0],
  client,
  forbiddenNames = PRODUCTION_SECRET_NAMES,
}) {
  const forbidden = new Set(forbiddenNames);
  const queries = [
    { label: "repository variables", path: `/repos/${repo}/actions/variables?per_page=100` },
    { label: "repository secrets", path: `/repos/${repo}/actions/secrets?per_page=100` },
    { label: "organization variables", path: `/orgs/${org}/actions/variables?per_page=100` },
    { label: "organization secrets", path: `/orgs/${org}/actions/secrets?per_page=100` },
  ];
  const violations = [];
  for (const query of queries) {
    const names = await listConfiguredNames({ client, path: query.path });
    for (const name of names) {
      if (forbidden.has(name)) {
        violations.push(`forbidden ${query.label} entry '${name}'`);
      }
    }
  }
  if (violations.length > 0) {
    throw new Error(
      `Configuration must be scoped to the GitHub Environment; repo/org-scoped entries are rejected:\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
  return { ok: true, checked: queries.map((query) => query.label) };
}

export async function candidateArtifactExists({ repo, client }) {
  const response = await client.get(
    `/repos/${repo}/actions/artifacts?name=${CANDIDATE_ARTIFACT_NAME}&per_page=100`,
  );
  const artifacts = response?.artifacts ?? [];
  return artifacts.some((artifact) => !artifact.expired && artifact.name === CANDIDATE_ARTIFACT_NAME);
}

export async function configureProductionRelease({
  repo,
  org = repo.split("/")[0],
  commitSha,
  rootDir = DEFAULT_ROOT,
  client,
  baseBranch = DEFAULT_RELEASE_BRANCH,
}) {
  if (!SHA1_RE.test(String(commitSha ?? ""))) {
    throw new Error(`Invalid commit SHA '${commitSha}' for production release configuration.`);
  }
  const pulls = await client.get(`/repos/${repo}/commits/${commitSha}/pulls`);
  if (!Array.isArray(pulls)) {
    throw new Error("GitHub commit pulls response was not an array.");
  }
  const isAutoReleaseMerge = (pull) =>
    Boolean(
      pull &&
        pull.merged_at &&
        pull.base?.ref === baseBranch &&
        pull.head?.ref === "auto-release",
    );
  const exactMatch = pulls.find(
    (pull) =>
      isAutoReleaseMerge(pull) &&
      pull.base?.repo?.full_name === repo &&
      pull.head?.repo?.full_name === repo &&
      pull.merge_commit_sha === commitSha,
  );
  const version = parseVersionXcconfig(
    readFileSync(join(rootDir, "Config", "Version.xcconfig"), "utf8"),
  );
  const tag = `v${version}`;
  if (!exactMatch) {
    if (pulls.some(isAutoReleaseMerge)) {
      throw new Error(
        `Commit ${commitSha} is not the exact merged same-repo auto-release -> ${baseBranch} Release Proposal commit.`,
      );
    }
    return {
      plan: PLAN_SKIP,
      reason: "commit is not a merged Release Proposal",
      version,
      tag,
      commit_sha: commitSha,
    };
  }
  await assertEnvironmentScopedConfig({ repo, org, client });
  const releases = await client.get(`/repos/${repo}/releases?per_page=100`);
  const release = findReleaseForTag(releases, tag);
  const hasArtifact = await candidateArtifactExists({ repo, client });
  const decision = determineProductionPlan({ release, candidateArtifactExists: hasArtifact });
  return {
    plan: decision.plan,
    reason: decision.reason,
    version,
    tag,
    commit_sha: commitSha,
  };
}

function resolvePublicationMode({
  existing,
  candidateInfo,
  requestedMode,
  version,
  tag,
  commitSha,
}) {
  if (candidateInfo) {
    if (requestedMode && requestedMode !== candidateInfo.candidate.mode) {
      throw new Error(
        `Requested mode '${requestedMode}' does not match release-candidate.json mode '${candidateInfo.candidate.mode}'.`,
      );
    }
    return candidateInfo.candidate.mode;
  }
  if (!existing) {
    throw new Error(
      `No release-candidate directory and no existing draft release for ${tag}; build the release first.`,
    );
  }
  const names = (existing.assets ?? []).map((asset) => asset.name);
  const dmgName = names.find(
    (name) => name === DMG_FILENAMES.signed || name === DMG_FILENAMES.unsigned,
  );
  if (!dmgName) {
    throw new Error(
      `Draft release is missing a DMG asset for ${tag}; a verified release candidate artifact is required to rebuild.`,
    );
  }
  const mode = dmgName === DMG_FILENAMES.signed ? "signed" : "unsigned";
  if (requestedMode && requestedMode !== mode) {
    throw new Error(`Requested mode '${requestedMode}' does not match draft release mode '${mode}'.`);
  }
  if (commitSha && !SHA1_RE.test(commitSha)) {
    throw new Error(`Invalid commit SHA '${commitSha}'.`);
  }
  return mode;
}

async function ensureCandidateAssets({
  repo,
  releaseId,
  release,
  candidateInfo,
  expectedDigests,
  client,
  log,
}) {
  let currentRelease = release;
  for (const [filename, filePath] of Object.entries(candidateInfo.files)) {
    const expected = expectedDigests[filename];
    const matchingAsset = (currentRelease.assets ?? []).find((asset) => asset.name === filename);
    if (matchingAsset) {
      const remoteSha = await remoteAssetSha256(matchingAsset, { repo, client });
      if (remoteSha !== expected) {
        throw new Error(
          `Existing draft asset ${filename} does not match release-candidate.json (expected ${expected}, got ${remoteSha}).`,
        );
      }
      continue;
    }
    const uploaded = await client.uploadAsset({ repo, releaseId, filePath, filename });
    const uploadedSha =
      uploaded && typeof uploaded.digest === "string"
        ? String(uploaded.digest).replace(/^sha256:/, "")
        : null;
    if (uploadedSha && uploadedSha !== expected) {
      throw new Error(
        `Uploaded asset ${filename} digest mismatch: expected ${expected}, got ${uploadedSha}.`,
      );
    }
    currentRelease = await client.get(`/repos/${repo}/releases/${releaseId}`);
    const refreshedAsset = (currentRelease.assets ?? []).find((asset) => asset.name === filename);
    if (!refreshedAsset) {
      throw new Error(`Uploaded asset ${filename} is missing from draft release ${releaseId}.`);
    }
    const remoteSha = await remoteAssetSha256(refreshedAsset, { repo, client });
    if (remoteSha !== expected) {
      throw new Error(
        `Uploaded asset ${filename} SHA-256 mismatch: expected ${expected}, got ${remoteSha}.`,
      );
    }
    log(`Uploaded and verified ${filename}.`);
  }
  return currentRelease;
}

async function verifyAndFinalizeRelease({ repo, releaseId, expectedDigests, client }) {
  const currentRelease = await client.get(`/repos/${repo}/releases/${releaseId}`);
  const assets = currentRelease.assets ?? [];
  const expectedNames = Object.keys(expectedDigests).sort();
  const actualNames = assets.map((asset) => asset.name).sort();
  if (JSON.stringify(actualNames) !== JSON.stringify(expectedNames)) {
    throw new Error(
      `Draft release must contain exactly two assets (${expectedNames.join(", ")}); found [${actualNames.join(", ")}].`,
    );
  }
  await verifyReleaseAssetDigests({ repo, release: currentRelease, expectedDigests, client });
  const finalized = await client.patch(`/repos/${repo}/releases/${releaseId}`, { draft: false });
  if (!finalized || finalized.draft !== false) {
    throw new Error(`Finalizing release ${releaseId} did not clear the draft flag.`);
  }
  return actualNames;
}

export async function publishImmutableRelease({
  repo,
  version,
  tag = `v${version}`,
  commitSha = null,
  mode = null,
  changelog,
  candidateDir = null,
  client,
  rootDir = DEFAULT_ROOT,
  log = () => {},
}) {
  if (!/^[^/]+\/[^/]+$/.test(String(repo ?? ""))) {
    throw new Error(`Invalid repository '${repo}' (expected owner/name).`);
  }
  if (!SEMVER_RE.test(String(version ?? ""))) {
    throw new Error(`Invalid release version '${version}'.`);
  }
  const expectedTag = `v${version}`;
  if (tag !== expectedTag) {
    throw new Error(`Release tag '${tag}' must equal ${expectedTag}.`);
  }
  const releaseNotesSource = changelog ?? readFileSync(join(rootDir, "CHANGELOG.md"), "utf8");
  const releases = await client.get(`/repos/${repo}/releases?per_page=100`);
  let existing = findReleaseForTag(releases, expectedTag);
  if (existing && existing.draft === false) {
    log(`Release ${expectedTag} is already published; nothing to do.`);
    return { status: "already-published", releaseId: existing.id, tag: expectedTag };
  }

  const candidateInfo = candidateDir
    ? verifyCandidateFiles({
        candidateDir,
        expectedVersion: version,
        expectedTag,
        expectedCommitSha: commitSha,
      })
    : null;
  const resolvedMode = resolvePublicationMode({
    existing,
    candidateInfo,
    requestedMode: mode,
    version,
    tag: expectedTag,
    commitSha,
  });
  const notes = buildReleaseNotes({ changelog: releaseNotesSource, version, mode: resolvedMode });
  if (!existing) {
    existing = await client.post(`/repos/${repo}/releases`, {
      tag_name: expectedTag,
      target_commitish: commitSha ?? undefined,
      name: `Pin Glide ${expectedTag}`,
      body: notes,
      draft: true,
      prerelease: false,
    });
    if (!existing || existing.draft !== true) {
      throw new Error("Creating a draft release did not return a draft release.");
    }
    log(`Created draft release ${expectedTag} (id ${existing.id}).`);
  } else if (existing.body !== notes) {
    existing = await client.patch(`/repos/${repo}/releases/${existing.id}`, { body: notes });
  }
  const releaseId = existing.id;

  let expectedDigests;
  if (candidateInfo) {
    expectedDigests = candidateInfo.digests;
    existing = await ensureCandidateAssets({
      repo,
      releaseId,
      release: existing,
      candidateInfo,
      expectedDigests,
      client,
      log,
    });
  } else {
    const derived = await verifyDraftAssetsFromRelease({
      repo,
      release: existing,
      mode: resolvedMode,
      client,
    });
    expectedDigests = derived.digests;
    log(`Recovered verified draft assets for ${expectedTag} without rebuilding.`);
  }

  const actualNames = await verifyAndFinalizeRelease({
    repo,
    releaseId,
    expectedDigests,
    client,
  });
  log(`Published immutable release ${expectedTag} (${resolvedMode}).`);
  return {
    status: "published",
    releaseId,
    tag: expectedTag,
    mode: resolvedMode,
    notes,
    assets: actualNames,
  };
}

export function createGhClient({ run = defaultRun, gh = "gh", spawn = spawnSync } = {}) {
  const parseJson = (output) => {
    try {
      return JSON.parse(output);
    } catch (error) {
      throw new Error(`gh api returned invalid JSON: ${error.message}`);
    }
  };
  return {
    async get(path) {
      return parseJson(run(gh, ["api", path], { capture: true }));
    },
    async post(path, body) {
      return parseJson(
        run(gh, ["api", "--method", "POST", path, "--input", "-"], {
          capture: true,
          input: JSON.stringify(body),
        }),
      );
    },
    async patch(path, body) {
      return parseJson(
        run(gh, ["api", "--method", "PATCH", path, "--input", "-"], {
          capture: true,
          input: JSON.stringify(body),
        }),
      );
    },
    async uploadAsset({ repo, releaseId, filePath, filename }) {
      return parseJson(
        run(
          gh,
          [
            "api",
            "--method",
            "POST",
            "-H",
            "Content-Type: application/octet-stream",
            "--input",
            filePath,
            `https://uploads.github.com/repos/${repo}/releases/${releaseId}/assets?name=${encodeURIComponent(filename)}`,
          ],
          { capture: true },
        ),
      );
    },
    async downloadAsset({ repo, assetId }) {
      const result = spawn(
        gh,
        ["api", "-H", "Accept: application/octet-stream", `/repos/${repo}/releases/assets/${assetId}`],
        {
          encoding: null,
          maxBuffer: 512 * 1024 * 1024,
          stdio: ["ignore", "pipe", "pipe"],
        },
      );
      if (result.error) throw result.error;
      if (result.status !== 0) {
        throw new Error(
          `gh api asset download failed: ${String(result.stderr ?? "").trim()}`,
        );
      }
      return Buffer.from(result.stdout);
    },
  };
}

function writeGithubOutputs(filePath, outputs) {
  const lines = Object.entries(outputs)
    .map(([key, value]) => `${key}=${value}`)
    .join("\n");
  if (filePath) appendFileSync(filePath, `${lines}\n`, "utf8");
}

export function parseCliArgs(argv) {
  const parsed = {
    command: null,
    rootDir: DEFAULT_ROOT,
    repo: process.env.GITHUB_REPOSITORY ?? null,
    org: null,
    commitSha: process.env.GITHUB_SHA ?? null,
    version: null,
    tag: null,
    mode: null,
    candidateDir: null,
    names: null,
    githubOutput: process.env.GITHUB_OUTPUT ?? null,
    help: false,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "configure" || arg === "publish" || arg === "check-scope") {
      parsed.command = arg;
    } else if (arg === "-h" || arg === "--help") {
      parsed.help = true;
    } else if (arg === "--root") {
      parsed.rootDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--repo") {
      parsed.repo = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--org") {
      parsed.org = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--commit-sha") {
      parsed.commitSha = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--version") {
      parsed.version = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--tag") {
      parsed.tag = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--mode") {
      parsed.mode = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--candidate-dir") {
      parsed.candidateDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--names") {
      parsed.names = requireOptionValue(argv, index, arg)
        .split(",")
        .map((name) => name.trim())
        .filter(Boolean);
      index += 1;
    } else if (arg === "--github-output") {
      parsed.githubOutput = requireOptionValue(argv, index, arg);
      index += 1;
    } else {
      throw new Error(`Unknown option: ${arg}`);
    }
  }
  return parsed;
}

const USAGE = `Usage:
  node packaging/macos/production-publication.mjs configure --root <repo> [--commit-sha <sha>]
  node packaging/macos/production-publication.mjs publish --version <X.Y.Z> [--candidate-dir <dir>] [--commit-sha <sha>]
  node packaging/macos/production-publication.mjs check-scope --names <name1,name2>`;

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    if (args.help || !args.command) {
      console.log(USAGE);
      if (!args.help) process.exitCode = 1;
    } else if (!args.repo) {
      throw new Error("GITHUB_REPOSITORY or --repo is required.");
    } else {
      const client = createGhClient();
      if (args.command === "configure") {
        if (!args.commitSha) throw new Error("--commit-sha or GITHUB_SHA is required.");
        const result = await configureProductionRelease({
          repo: args.repo,
          org: args.org ?? args.repo.split("/")[0],
          commitSha: args.commitSha,
          rootDir: args.rootDir,
          client,
        });
        writeGithubOutputs(args.githubOutput, {
          plan: result.plan,
          version: result.version,
          tag: result.tag,
          commit_sha: result.commit_sha,
          reason: result.reason,
        });
        console.log(
          `Production release plan: ${result.plan} (${result.reason}) for ${result.tag} @ ${result.commit_sha}`,
        );
      } else if (args.command === "check-scope") {
        if (!args.names || args.names.length === 0) throw new Error("--names is required.");
        const result = await assertEnvironmentScopedConfig({
          repo: args.repo,
          org: args.org ?? args.repo.split("/")[0],
          client,
          forbiddenNames: args.names,
        });
        console.log(`Environment scope check passed (${result.checked.join(", ")}).`);
      } else if (args.command === "publish") {
        if (!args.version) throw new Error("--version is required.");
        const result = await publishImmutableRelease({
          repo: args.repo,
          version: args.version,
          tag: args.tag ?? `v${args.version}`,
          commitSha: args.commitSha,
          mode: args.mode,
          candidateDir: args.candidateDir,
          rootDir: args.rootDir,
          client,
          log: (message) => console.log(message),
        });
        console.log(`Release ${result.status}: ${result.tag}`);
      }
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
