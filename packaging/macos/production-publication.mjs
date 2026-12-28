import { spawnSync } from "node:child_process";
import {
  appendFileSync,
  existsSync,
  readFileSync,
} from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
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
  "See [packaging/macos/README.md](https://github.com/BuddyLabsCo/pin-glide-mac/blob/main/packaging/macos/README.md) and [docs/distribution.md](https://github.com/BuddyLabsCo/pin-glide-mac/blob/main/docs/distribution.md) for details.",
  "",
  "Developer ID builds are signed, notarized, and stapled, so they launch without this prompt and keep the same Keychain item across upgrades. Unsigned ad-hoc builds may prompt for Keychain access again after an upgrade because macOS identifies ad-hoc signed binaries by their build hash.",
].join("\n");

const SEMVER_RE = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
const SHA1_RE = /^[0-9a-f]{40}$/;
const SHA256_RE = /^[0-9a-f]{64}$/;
const SHA256SUMS_LINE_RE = /^([0-9a-f]{64})  ([^\n]+)\n$/;
const VERIFIED_MARKER_RE =
  /<!-- verified-candidate: tag=(\S+) commit=([0-9a-f]{40}) dmg-sha256=([0-9a-f]{64}) checksums-sha256=([0-9a-f]{64}) -->/;

function isNotFound(error) {
  return /\b404\b|Not Found/i.test(String(error?.message ?? ""));
}

function normalizeSha256Digest(digest) {
  if (typeof digest !== "string") return null;
  const value = digest.trim().toLowerCase();
  if (!value.startsWith("sha256:")) return null;
  const hex = value.slice("sha256:".length);
  return SHA256_RE.test(hex) ? hex : null;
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

export function verifiedCandidateMarker({ tag, commitSha, digests }) {
  const dmgName = Object.keys(digests).find(
    (name) => name === DMG_FILENAMES.signed || name === DMG_FILENAMES.unsigned,
  );
  if (!dmgName || !digests[SHA256SUMS_NAME]) {
    throw new Error("verified candidate marker requires dmg and SHA256SUMS.txt digests.");
  }
  if (!SHA1_RE.test(String(commitSha ?? ""))) {
    throw new Error(`verified candidate marker requires a 40-character commit SHA (got '${commitSha}').`);
  }
  return `<!-- verified-candidate: tag=${tag} commit=${commitSha} dmg-sha256=${digests[dmgName]} checksums-sha256=${digests[SHA256SUMS_NAME]} -->`;
}

export function parseVerifiedCandidateMarker(body) {
  const matches = [...String(body ?? "").matchAll(new RegExp(VERIFIED_MARKER_RE.source, "g"))];
  if (matches.length !== 1) return null;
  const match = matches[0];
  return {
    raw: match[0],
    tag: match[1],
    commitSha: match[2],
    dmgSha256: match[3],
    checksumsSha256: match[4],
  };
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
  if (typeof candidate.commit !== "string" || !SHA1_RE.test(candidate.commit)) {
    violations.push("commit must be a 40-character lowercase SHA");
  }
  if (candidate.signing_mode !== "signed" && candidate.signing_mode !== "unsigned") {
    violations.push("signing_mode must be signed or unsigned");
  } else if (candidate.dmg?.filename !== DMG_FILENAMES[candidate.signing_mode]) {
    violations.push(
      `dmg.filename must be ${DMG_FILENAMES[candidate.signing_mode]} for signing_mode ${candidate.signing_mode}`,
    );
  }
  if (typeof candidate.dmg?.sha256 !== "string" || !SHA256_RE.test(candidate.dmg.sha256)) {
    violations.push("dmg.sha256 must be a 64-character lowercase SHA-256");
  }
  if (!Number.isSafeInteger(candidate.dmg?.size) || candidate.dmg.size <= 0) {
    violations.push("dmg.size must be a positive integer");
  }
  if (candidate.checksums?.filename !== SHA256SUMS_NAME) {
    violations.push(`checksums.filename must be ${SHA256SUMS_NAME}`);
  }
  if (
    typeof candidate.checksums?.sha256 !== "string" ||
    !SHA256_RE.test(candidate.checksums.sha256)
  ) {
    violations.push("checksums.sha256 must be a 64-character lowercase SHA-256");
  }
  if (!Number.isSafeInteger(candidate.checksums?.size) || candidate.checksums.size <= 0) {
    violations.push("checksums.size must be a positive integer");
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
  if (expectedCommitSha && candidate.commit !== expectedCommitSha) {
    throw new Error(
      `release-candidate.json commit ${candidate.commit} does not match expected ${expectedCommitSha}`,
    );
  }
  const dmgPath = join(candidateDir, candidate.dmg.filename);
  const checksumPath = join(candidateDir, candidate.checksums.filename);
  verifyCandidateFileContents({ candidate, dmgPath, checksumPath });
  return {
    candidate,
    files: {
      [candidate.dmg.filename]: dmgPath,
      [candidate.checksums.filename]: checksumPath,
    },
    digests: {
      [candidate.dmg.filename]: candidate.dmg.sha256,
      [candidate.checksums.filename]: candidate.checksums.sha256,
    },
  };
}

function assertFileDigestAndSize({ label, bytes, expectedSha, expectedSize }) {
  const actualSha = sha256Hex(bytes);
  if (actualSha !== expectedSha) {
    throw new Error(
      `${label} SHA-256 mismatch: release-candidate.json has ${expectedSha}, file has ${actualSha}`,
    );
  }
  if (bytes.length !== expectedSize) {
    throw new Error(
      `${label} size mismatch: release-candidate.json has ${expectedSize}, file has ${bytes.length}`,
    );
  }
}

function verifyCandidateFileContents({ candidate, dmgPath, checksumPath }) {
  if (!existsSync(dmgPath)) throw new Error(`Release candidate is missing ${candidate.dmg.filename}`);
  if (!existsSync(checksumPath)) {
    throw new Error(`Release candidate is missing ${candidate.checksums.filename}`);
  }
  const checksumText = readFileSync(checksumPath, "utf8");
  const expectedChecksumText = `${candidate.dmg.sha256}  ${candidate.dmg.filename}\n`;
  if (checksumText !== expectedChecksumText) {
    throw new Error("SHA256SUMS.txt must be exactly one two-space line matching release-candidate.json");
  }
  assertFileDigestAndSize({
    label: "DMG",
    bytes: readFileSync(dmgPath),
    expectedSha: candidate.dmg.sha256,
    expectedSize: candidate.dmg.size,
  });
  assertFileDigestAndSize({
    label: "SHA256SUMS.txt",
    bytes: Buffer.from(checksumText, "utf8"),
    expectedSha: candidate.checksums.sha256,
    expectedSize: candidate.checksums.size,
  });
}

export function parseTwoSpaceChecksum(text) {
  const match = SHA256SUMS_LINE_RE.exec(String(text ?? ""));
  if (!match) {
    throw new Error("SHA256SUMS.txt must contain exactly one `<sha256>  <filename>\\n` line");
  }
  return { sha256: match[1], filename: match[2] };
}

async function remoteAssetSha256(asset, { repo, client }) {
  const digest = normalizeSha256Digest(asset.digest);
  if (digest) return digest;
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
    if (asset.state !== "uploaded") {
      violations.push(
        `release asset ${filename} state must be "uploaded" (found ${JSON.stringify(asset.state ?? null)})`,
      );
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
  for (const asset of [checksumAsset, dmgAsset]) {
    if (asset.state !== "uploaded") {
      throw new Error(
        `Draft release asset ${asset.name} is not uploaded (state ${JSON.stringify(asset.state ?? null)}).`,
      );
    }
  }
  const checksumBytes = await client.downloadAsset({
    repo,
    assetId: checksumAsset.id,
    asset: checksumAsset,
  });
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

export async function listReleases({ repo, client }) {
  const releases = [];
  let page = 1;
  while (true) {
    const batch = await client.get(`/repos/${repo}/releases?per_page=100&page=${page}`);
    if (!Array.isArray(batch)) throw new Error("GitHub releases response must be an array.");
    releases.push(...batch);
    if (batch.length < 100) return releases;
    page += 1;
  }
}

export function determineProductionPlan({ release, candidateArtifactExists: hasArtifact }) {
  if (release && release.draft === false) {
    return { plan: PLAN_SKIP, reason: "release is already published" };
  }
  if (release && release.draft === true) {
    const assets = release.assets ?? [];
    const uploadedNames = new Set(
      assets.filter((asset) => asset.state === "uploaded").map((asset) => asset.name),
    );
    const complete =
      assets.length === 2 &&
      assets.every((asset) => asset.state === "uploaded") &&
      uploadedNames.has(SHA256SUMS_NAME) &&
      (uploadedNames.has(DMG_FILENAMES.signed) || uploadedNames.has(DMG_FILENAMES.unsigned));
    if (complete || hasArtifact) {
      return { plan: PLAN_RECOVER, reason: "draft release or verified candidate artifact exists" };
    }
    throw new Error(
      `Incomplete draft release for ${release.tag_name ?? "release"} has no recoverable candidate artifact; refusing to rebuild over it.`,
    );
  }
  if (hasArtifact) {
    return { plan: PLAN_RECOVER, reason: "verified candidate artifact exists" };
  }
  return { plan: PLAN_BUILD, reason: "no release, draft, or candidate artifact exists" };
}

export function matchMergedReleaseProposalPull({ pulls, repo, commitSha, baseBranch = DEFAULT_RELEASE_BRANCH }) {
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
  const exact = pulls.find(
    (pull) =>
      isAutoReleaseMerge(pull) &&
      pull.base?.repo?.full_name === repo &&
      pull.head?.repo?.full_name === repo &&
      pull.merge_commit_sha === commitSha,
  );
  return { exact: exact ?? null, candidates: pulls.filter(isAutoReleaseMerge) };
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
  const { exact } = matchMergedReleaseProposalPull({ pulls, repo, commitSha, baseBranch });
  if (!exact) {
    throw new Error(
      `Commit ${commitSha} is not the exact merged same-repo auto-release -> ${baseBranch} Release Proposal commit.`,
    );
  }
  return exact;
}

function isTruthyConfigFlag(value) {
  if (typeof value !== "string") return false;
  const trimmed = value.trim().toLowerCase();
  return trimmed !== "" && trimmed !== "false" && trimmed !== "0";
}

export function assertEnvironmentScopedValues({
  env = process.env,
  forbiddenNames = PRODUCTION_SECRET_NAMES,
} = {}) {
  const violations = [];
  for (const name of forbiddenNames) {
    for (const [prefix, label] of [
      ["PINGLIDE_UNSCOPED_VAR_", "variable"],
      ["PINGLIDE_UNSCOPED_SECRET_", "secret"],
    ]) {
      const key = `${prefix}${name}`;
      if (isTruthyConfigFlag(env[key])) {
        violations.push(`forbidden repo/org-scoped ${label} '${name}'`);
      }
    }
  }
  if (violations.length > 0) {
    throw new Error(
      `Configuration must be scoped to the GitHub Environment; repo/org-scoped entries are rejected:\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
  return { ok: true };
}

export async function candidateArtifactExists({ repo, client, runId }) {
  if (!runId) return false;
  const response = await client.get(
    `/repos/${repo}/actions/runs/${runId}/artifacts?name=${CANDIDATE_ARTIFACT_NAME}&per_page=100`,
  );
  const artifacts = response?.artifacts ?? [];
  return artifacts.some((artifact) => !artifact.expired && artifact.name === CANDIDATE_ARTIFACT_NAME);
}

export async function tagRefExists({ repo, tag, client }) {
  try {
    await client.get(`/repos/${repo}/git/ref/tags/${tag}`);
    return true;
  } catch (error) {
    if (isNotFound(error)) return false;
    throw error;
  }
}

async function tagCommitSha({ repo, tag, client }) {
  const ref = await client.get(`/repos/${repo}/git/ref/tags/${tag}`);
  if (ref?.object?.type === "tag") {
    const tagObject = await client.get(`/repos/${repo}/git/tags/${ref.object.sha}`);
    return tagObject?.object?.sha ?? null;
  }
  return ref?.object?.sha ?? null;
}

export async function verifyPublishedRelease({
  repo,
  release,
  version,
  tag,
  commitSha = null,
  changelog,
  client,
}) {
  const names = (release.assets ?? []).map((asset) => asset.name);
  const dmgName = names.find(
    (name) => name === DMG_FILENAMES.signed || name === DMG_FILENAMES.unsigned,
  );
  if (!dmgName) throw new Error(`Published release ${tag} is missing a recognized DMG asset.`);
  const mode = dmgName === DMG_FILENAMES.signed ? "signed" : "unsigned";
  const marker = parseVerifiedCandidateMarker(release.body);
  if (!marker) throw new Error(`Published release ${tag} is missing the verified-candidate marker.`);
  if (marker.tag !== tag) {
    throw new Error(`Published release marker tag ${marker.tag} does not match ${tag}.`);
  }
  const expectedCommit = commitSha ?? marker.commitSha;
  if (marker.commitSha !== expectedCommit) {
    throw new Error(
      `Published release marker commit ${marker.commitSha} does not match expected ${expectedCommit}.`,
    );
  }
  const tagCommit = await tagCommitSha({ repo, tag, client });
  if (tagCommit !== expectedCommit) {
    throw new Error(
      `Tag ${tag} points to ${tagCommit ?? "<missing>"}, expected commit ${expectedCommit}.`,
    );
  }
  const expectedDigests = {
    [dmgName]: marker.dmgSha256,
    [SHA256SUMS_NAME]: marker.checksumsSha256,
  };
  if (JSON.stringify(names.slice().sort()) !== JSON.stringify(Object.keys(expectedDigests).sort())) {
    throw new Error(
      `Published release ${tag} must contain exactly two assets (${Object.keys(expectedDigests).join(", ")}).`,
    );
  }
  await verifyReleaseAssetDigests({ repo, release, expectedDigests, client });
  const expectedBody = `${buildReleaseNotes({ changelog, version, mode })}\n\n${marker.raw}`;
  if (release.body !== expectedBody) {
    throw new Error(`Published release ${tag} notes do not match CHANGELOG.md and verified-candidate marker.`);
  }
  return { status: "already-published", verified: true, releaseId: release.id, tag, mode };
}

export async function configureProductionRelease({
  repo,
  commitSha,
  rootDir = DEFAULT_ROOT,
  client,
  baseBranch = DEFAULT_RELEASE_BRANCH,
  env = process.env,
}) {
  if (!SHA1_RE.test(String(commitSha ?? ""))) {
    throw new Error(`Invalid commit SHA '${commitSha}' for production release configuration.`);
  }
  if (!/^[^/]+\/[^/]+$/.test(String(repo ?? ""))) {
    throw new Error(`Invalid repository '${repo}' (expected owner/name).`);
  }
  const pulls = await client.get(`/repos/${repo}/commits/${commitSha}/pulls`);
  const { exact } = matchMergedReleaseProposalPull({ pulls, repo, commitSha, baseBranch });
  const version = parseVersionXcconfig(
    readFileSync(join(rootDir, "Config", "Version.xcconfig"), "utf8"),
  );
  const tag = `v${version}`;
  if (!exact) {
    return {
      run: false,
      reason: "commit is not a merged Release Proposal",
      version,
      tag,
      commit_sha: commitSha,
    };
  }
  assertEnvironmentScopedValues({ env, forbiddenNames: PRODUCTION_SECRET_NAMES });
  return { run: true, version, tag, commit_sha: commitSha };
}

export async function prepareProductionRelease({
  repo,
  version,
  tag = `v${version}`,
  commitSha,
  rootDir = DEFAULT_ROOT,
  runId = process.env.GITHUB_RUN_ID,
  client,
}) {
  const expectedTag = `v${version}`;
  if (tag !== expectedTag) throw new Error(`Release tag '${tag}' must equal ${expectedTag}.`);
  const changelog = readFileSync(join(rootDir, "CHANGELOG.md"), "utf8");
  extractChangelogSection(changelog, version);
  const releases = await listReleases({ repo, client });
  const release = findReleaseForTag(releases, expectedTag);
  if (release && release.draft === false) {
    await verifyPublishedRelease({
      repo,
      release: await client.get(`/repos/${repo}/releases/${release.id}`),
      version,
      tag: expectedTag,
      commitSha,
      changelog,
      client,
    });
    return { plan: PLAN_SKIP, reason: "published release is complete and verified", version, tag: expectedTag, commit_sha: commitSha };
  }
  if (release && release.draft === true && release.target_commitish && commitSha && release.target_commitish !== commitSha) {
    throw new Error(
      `Existing draft ${expectedTag} targets ${release.target_commitish}, expected ${commitSha}.`,
    );
  }
  if ((!release || release.draft === true) && (await tagRefExists({ repo, tag: expectedTag, client }))) {
    throw new Error(
      `Stray tag ${expectedTag} exists without a matching published Release; resolve it before releasing.`,
    );
  }
  const hasArtifact = await candidateArtifactExists({ repo, runId, client });
  const decision = determineProductionPlan({ release, candidateArtifactExists: hasArtifact });
  return {
    plan: decision.plan,
    reason: decision.reason,
    version,
    tag: expectedTag,
    commit_sha: commitSha,
  };
}

function resolvePublicationMode({ existing, candidateInfo, requestedMode, tag, commitSha }) {
  if (candidateInfo) {
    const mode = candidateInfo.candidate.signing_mode;
    if (requestedMode && requestedMode !== mode) {
      throw new Error(
        `Requested mode '${requestedMode}' does not match release-candidate.json signing_mode '${mode}'.`,
      );
    }
    return mode;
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

async function assertUploadedAssetDigest({
  asset,
  filename,
  expected,
  repo,
  client,
  label,
}) {
  if (!asset) throw new Error(`${label} ${filename} is missing from draft release.`);
  if (asset.state !== "uploaded") {
    throw new Error(
      `${label} ${filename} state must be "uploaded" (found ${JSON.stringify(asset.state ?? null)}).`,
    );
  }
  const remoteSha = await remoteAssetSha256(asset, { repo, client });
  if (remoteSha !== expected) {
    throw new Error(
      `${label} ${filename} SHA-256 mismatch: expected ${expected}, got ${remoteSha}.`,
    );
  }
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
    let matchingAsset = (currentRelease.assets ?? []).find((asset) => asset.name === filename);
    if (matchingAsset && matchingAsset.state === "starter") {
      await client.deleteAsset({ repo, assetId: matchingAsset.id });
      currentRelease = await client.get(`/repos/${repo}/releases/${releaseId}`);
      matchingAsset = (currentRelease.assets ?? []).find((asset) => asset.name === filename);
      log(`Deleted 0-byte starter placeholder for ${filename}.`);
    }
    if (matchingAsset) {
      await assertUploadedAssetDigest({
        asset: matchingAsset,
        filename,
        expected,
        repo,
        client,
        label: "Existing draft asset",
      });
      continue;
    }
    const uploaded = await client.uploadAsset({ repo, releaseId, filePath, filename });
    const uploadedSha = normalizeSha256Digest(uploaded?.digest);
    if (uploadedSha && uploadedSha !== expected) {
      throw new Error(
        `Uploaded asset ${filename} digest mismatch: expected ${expected}, got ${uploadedSha}.`,
      );
    }
    currentRelease = await client.get(`/repos/${repo}/releases/${releaseId}`);
    const refreshedAsset = (currentRelease.assets ?? []).find((asset) => asset.name === filename);
    await assertUploadedAssetDigest({
      asset: refreshedAsset,
      filename,
      expected,
      repo,
      client,
      label: "Uploaded asset",
    });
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

function validatePublishRequest({ repo, version, tag }) {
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
  return expectedTag;
}

async function resolveExpectedDigests({ repo, existing, candidateInfo, mode, client }) {
  if (candidateInfo) return candidateInfo.digests;
  const derived = await verifyDraftAssetsFromRelease({
    repo,
    release: existing,
    mode,
    client,
  });
  return derived.digests;
}

async function upsertDraftRelease({ repo, existing, tag, commit, notes, client, log }) {
  if (!existing) {
    const created = await client.post(`/repos/${repo}/releases`, {
      tag_name: tag,
      target_commitish: commit,
      name: `Pin Glide ${tag}`,
      body: notes,
      draft: true,
      prerelease: false,
    });
    if (!created || created.draft !== true) {
      throw new Error("Creating a draft release did not return a draft release.");
    }
    log(`Created draft release ${tag} (id ${created.id}).`);
    return created;
  }
  if (existing.body !== notes) {
    await client.patch(`/repos/${repo}/releases/${existing.id}`, { body: notes });
  }
  return client.get(`/repos/${repo}/releases/${existing.id}`);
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
  const expectedTag = validatePublishRequest({ repo, version, tag });
  const releaseNotesSource = changelog ?? readFileSync(join(rootDir, "CHANGELOG.md"), "utf8");
  const releases = await listReleases({ repo, client });
  const existing = findReleaseForTag(releases, expectedTag);
  if (existing && existing.draft === false) {
    log(`Release ${expectedTag} is already published; verifying completeness.`);
    return verifyPublishedRelease({
      repo,
      release: await client.get(`/repos/${repo}/releases/${existing.id}`),
      version,
      tag: expectedTag,
      commitSha,
      changelog: releaseNotesSource,
      client,
    });
  }
  if ((!existing || existing.draft === true) && (await tagRefExists({ repo, tag: expectedTag, client }))) {
    throw new Error(
      `Stray tag ${expectedTag} exists without a matching published Release; resolve it before releasing.`,
    );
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
    tag: expectedTag,
    commitSha,
  });
  const resolvedCommit = candidateInfo?.candidate.commit ?? commitSha ?? existing?.target_commitish ?? null;
  if (existing?.target_commitish && resolvedCommit && existing.target_commitish !== resolvedCommit) {
    throw new Error(
      `Existing draft ${expectedTag} targets ${existing.target_commitish}, expected ${resolvedCommit}.`,
    );
  }
  const expectedDigests = await resolveExpectedDigests({
    repo,
    existing,
    candidateInfo,
    mode: resolvedMode,
    client,
  });
  const marker = verifiedCandidateMarker({
    tag: expectedTag,
    commitSha: resolvedCommit,
    digests: expectedDigests,
  });
  const notes = `${buildReleaseNotes({
    changelog: releaseNotesSource,
    version,
    mode: resolvedMode,
  })}\n\n${marker}`;
  const draftRelease = await upsertDraftRelease({
    repo,
    existing,
    tag: expectedTag,
    commit: resolvedCommit,
    notes,
    client,
    log,
  });
  const releaseId = draftRelease.id;

  if (candidateInfo) {
    await ensureCandidateAssets({
      repo,
      releaseId,
      release: draftRelease,
      candidateInfo,
      expectedDigests,
      client,
      log,
    });
  } else {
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
    if (!String(output ?? "").trim()) return null;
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
    async deleteAsset({ repo, assetId }) {
      return parseJson(
        run(gh, ["api", "--method", "DELETE", `/repos/${repo}/releases/assets/${assetId}`], {
          capture: true,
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
        throw new Error(`gh api asset download failed: ${String(result.stderr ?? "").trim()}`);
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

export function parseCliArgs(argv, env = process.env) {
  const parsed = {
    command: null,
    rootDir: DEFAULT_ROOT,
    repo: env.GITHUB_REPOSITORY ?? null,
    commitSha: env.GITHUB_SHA ?? null,
    runId: env.GITHUB_RUN_ID ?? null,
    version: null,
    tag: null,
    mode: null,
    candidateDir: null,
    names: null,
    githubOutput: env.GITHUB_OUTPUT ?? null,
    help: false,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "configure" || arg === "prepare" || arg === "publish" || arg === "check-scope") {
      parsed.command = arg;
    } else if (arg === "-h" || arg === "--help") {
      parsed.help = true;
    } else if (arg === "--root") {
      parsed.rootDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--repo") {
      parsed.repo = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--commit-sha") {
      parsed.commitSha = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--run-id") {
      parsed.runId = requireOptionValue(argv, index, arg);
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
  node packaging/macos/production-publication.mjs prepare --version <X.Y.Z> [--commit-sha <sha>] [--run-id <id>]
  node packaging/macos/production-publication.mjs publish --version <X.Y.Z> [--candidate-dir <dir>] [--commit-sha <sha>]
  node packaging/macos/production-publication.mjs check-scope --names <name1,name2>`;

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    if (args.help || !args.command) {
      console.log(USAGE);
      if (!args.help) process.exitCode = 1;
    } else if (args.command === "check-scope") {
      if (!args.names || args.names.length === 0) throw new Error("--names is required.");
      const result = assertEnvironmentScopedValues({ env: process.env, forbiddenNames: args.names });
      console.log(`Environment scope check passed (${result.ok ? args.names.join(", ") : ""}).`);
    } else if (!args.repo) {
      throw new Error("GITHUB_REPOSITORY or --repo is required.");
    } else {
      const client = createGhClient();
      if (args.command === "configure") {
        if (!args.commitSha) throw new Error("--commit-sha or GITHUB_SHA is required.");
        const result = await configureProductionRelease({
          repo: args.repo,
          commitSha: args.commitSha,
          rootDir: args.rootDir,
          client,
          env: process.env,
        });
        writeGithubOutputs(args.githubOutput, {
          run: result.run ? "true" : "false",
          version: result.version,
          tag: result.tag,
          commit_sha: result.commit_sha,
          reason: result.reason ?? "",
        });
        console.log(
          `Production release configuration: ${result.run ? "run" : "skip"} for ${result.tag} @ ${result.commit_sha}${result.reason ? ` (${result.reason})` : ""}`,
        );
      } else if (args.command === "prepare") {
        if (!args.version) throw new Error("--version is required.");
        if (!args.commitSha) throw new Error("--commit-sha or GITHUB_SHA is required.");
        const result = await prepareProductionRelease({
          repo: args.repo,
          version: args.version,
          tag: args.tag ?? `v${args.version}`,
          commitSha: args.commitSha,
          rootDir: args.rootDir,
          runId: args.runId,
          client,
        });
        writeGithubOutputs(args.githubOutput, {
          plan: result.plan,
          version: result.version,
          tag: result.tag,
          commit_sha: result.commit_sha,
          reason: result.reason,
        });
        console.log(`Production release plan: ${result.plan} (${result.reason}) for ${result.tag}.`);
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
