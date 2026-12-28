import assert from "node:assert/strict";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { sha256Hex } from "../../scripts/quality/install-tools.mjs";
import {
  CANDIDATE_ARTIFACT_NAME,
  GATEKEEPER_NOTICE,
  PLAN_BUILD,
  PLAN_RECOVER,
  PLAN_SKIP,
  assertEnvironmentScopedConfig,
  buildReleaseNotes,
  configureProductionRelease,
  determineProductionPlan,
  extractChangelogSection,
  publishImmutableRelease,
  validateReleaseCandidate,
  verifyCandidateFiles,
  verifyMergedReleaseProposalCommit,
} from "./production-publication.mjs";
import { DMG_FILENAMES, SHA256SUMS_NAME } from "./build.mjs";

const CHANGELOG = `# Changelog

All notable changes are documented here.

## [Unreleased]

## [0.1.0] - 2026-12-28

### Added

- Initial macOS receiver host.
`;

function makeCandidate({
  mode = "unsigned",
  version = "0.1.0",
  commitSha = "c".repeat(40),
  dmgBytes = Buffer.from("dmg-bytes"),
} = {}) {
  const dir = mkdtempSync(join(tmpdir(), "pin-glide-candidate-"));
  const dmgFilename = DMG_FILENAMES[mode];
  const dmgPath = join(dir, dmgFilename);
  writeFileSync(dmgPath, dmgBytes);
  const dmgSha = sha256Hex(dmgBytes);
  const checksumText = `${dmgSha}  ${dmgFilename}\n`;
  const checksumPath = join(dir, SHA256SUMS_NAME);
  writeFileSync(checksumPath, checksumText);
  const checksumSha = sha256Hex(Buffer.from(checksumText));
  const candidate = {
    schema_version: 1,
    version,
    tag: `v${version}`,
    commit_sha: commitSha,
    mode,
    dmg_filename: dmgFilename,
    dmg_sha256: dmgSha,
    checksum_filename: SHA256SUMS_NAME,
    checksum_sha256: checksumSha,
  };
  writeFileSync(join(dir, "release-candidate.json"), `${JSON.stringify(candidate, null, 2)}\n`);
  return { dir, candidate, dmgBytes, dmgSha, checksumSha, checksumText };
}

function makeFakeClient({
  releases = [],
  pulls = [],
  artifacts = [],
  repoVariables = [],
  repoSecrets = [],
  orgVariables = [],
  orgSecrets = [],
} = {}) {
  const calls = [];
  const assetBytes = new Map();
  let nextReleaseId = 100;
  let nextAssetId = 1000;
  const asObjects = (entries) =>
    entries.map((entry) => (typeof entry === "string" ? { name: entry } : entry));
  const clone = (value) => structuredClone(value);
  const client = {
    async get(path) {
      calls.push({ method: "GET", path });
      if (/\/commits\/[0-9a-f]+\/pulls$/.test(path)) return clone(pulls);
      if (/\/releases\?per_page=100$/.test(path)) return clone(releases);
      const idMatch = /\/releases\/(\d+)$/.exec(path);
      if (idMatch) {
        const release = releases.find((entry) => String(entry.id) === idMatch[1]);
        if (!release) throw new Error(`HTTP 404 release ${idMatch[1]}`);
        return clone(release);
      }
      if (path.includes("/actions/artifacts")) return { artifacts: clone(artifacts) };
      if (path.includes("/actions/variables")) {
        return {
          variables: path.startsWith("/orgs/")
            ? asObjects(orgVariables)
            : asObjects(repoVariables),
        };
      }
      if (path.includes("/actions/secrets")) {
        return {
          secrets: path.startsWith("/orgs/")
            ? asObjects(orgSecrets)
            : asObjects(repoSecrets),
        };
      }
      throw new Error(`Unexpected GET ${path}`);
    },
    async post(path, body) {
      calls.push({ method: "POST", path, body: clone(body) });
      if (/\/releases$/.test(path)) {
        const release = {
          id: nextReleaseId,
          tag_name: body.tag_name,
          name: body.name,
          body: body.body,
          draft: body.draft,
          prerelease: body.prerelease,
          target_commitish: body.target_commitish,
          assets: [],
        };
        nextReleaseId += 1;
        releases.push(release);
        return clone(release);
      }
      throw new Error(`Unexpected POST ${path}`);
    },
    async patch(path, body) {
      calls.push({ method: "PATCH", path, body: clone(body) });
      const idMatch = /\/releases\/(\d+)$/.exec(path);
      if (!idMatch) throw new Error(`Unexpected PATCH ${path}`);
      const release = releases.find((entry) => String(entry.id) === idMatch[1]);
      if (!release) throw new Error(`HTTP 404 release ${idMatch[1]}`);
      Object.assign(release, body);
      return clone(release);
    },
    async uploadAsset({ releaseId, filePath, filename }) {
      calls.push({ method: "UPLOAD", releaseId, filePath, filename });
      const release = releases.find((entry) => entry.id === releaseId);
      if (!release) throw new Error(`Missing release ${releaseId}`);
      const bytes = readFileSync(filePath);
      const asset = {
        id: nextAssetId,
        name: filename,
        digest: `sha256:${sha256Hex(bytes)}`,
        size: bytes.length,
      };
      nextAssetId += 1;
      assetBytes.set(asset.id, bytes);
      release.assets.push(asset);
      return clone(asset);
    },
    async downloadAsset({ assetId }) {
      calls.push({ method: "DOWNLOAD", assetId });
      const bytes = assetBytes.get(assetId);
      if (!bytes) throw new Error(`Missing asset bytes ${assetId}`);
      return Buffer.from(bytes);
    },
  };
  return { client, calls, releases, assetBytes, setAssetBytes: (map) => assetBytes.set(...map) };
}

function addDraftAssets(clientHarness, release, candidate) {
  let nextId = 5000;
  for (const [filename, bytes] of Object.entries({
    [candidate.candidate.dmg_filename]: candidate.dmgBytes,
    [SHA256SUMS_NAME]: Buffer.from(candidate.checksumText),
  })) {
    const id = nextId;
    nextId += 1;
    release.assets.push({
      id,
      name: filename,
      digest: `sha256:${sha256Hex(bytes)}`,
      size: bytes.length,
    });
    clientHarness.assetBytes.set(id, bytes);
  }
}

test("release notes are pure changelog sections for signed builds and append Gatekeeper guidance for unsigned", () => {
  assert.equal(extractChangelogSection(CHANGELOG, "0.1.0"), "### Added\n\n- Initial macOS receiver host.");
  assert.equal(buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "signed" }), "### Added\n\n- Initial macOS receiver host.");
  const unsigned = buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "unsigned" });
  assert.ok(unsigned.startsWith("### Added\n\n- Initial macOS receiver host.\n\n---\n\n"));
  assert.ok(unsigned.includes(GATEKEEPER_NOTICE));
  assert.match(GATEKEEPER_NOTICE, /System Settings › Privacy & Security/);
  assert.throws(() => extractChangelogSection(CHANGELOG, "0.2.0"), /no "## \[0\.2\.0\]" section/);
});

test("release candidates are validated and verified against files and checksums", () => {
  const candidate = makeCandidate();
  try {
    const verified = verifyCandidateFiles({
      candidateDir: candidate.dir,
      expectedVersion: "0.1.0",
      expectedTag: "v0.1.0",
      expectedCommitSha: "c".repeat(40),
    });
    assert.deepEqual(verified.digests, {
      [DMG_FILENAMES.unsigned]: candidate.dmgSha,
      [SHA256SUMS_NAME]: candidate.checksumSha,
    });
    assert.throws(
      () => validateReleaseCandidate({ ...candidate.candidate, dmg_filename: DMG_FILENAMES.signed }),
      /dmg_filename must be/,
    );
    assert.throws(
      () => validateReleaseCandidate({ ...candidate.candidate, commit_sha: "bad" }),
      /commit_sha/,
    );
    writeFileSync(join(candidate.dir, SHA256SUMS_NAME), `${candidate.dmgSha} ${DMG_FILENAMES.unsigned}\n`);
    assert.throws(
      () => verifyCandidateFiles({ candidateDir: candidate.dir }),
      /two-space line/,
    );
    writeFileSync(join(candidate.dir, SHA256SUMS_NAME), candidate.checksumText);
    writeFileSync(join(candidate.dir, DMG_FILENAMES.unsigned), "tampered");
    assert.throws(() => verifyCandidateFiles({ candidateDir: candidate.dir }), /DMG SHA-256 mismatch/);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("publishImmutableRelease creates a draft, uploads two verified assets, and atomically clears draft", async () => {
  const candidate = makeCandidate();
  const harness = makeFakeClient();
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      tag: "v0.1.0",
      commitSha: "c".repeat(40),
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    assert.equal(result.mode, "unsigned");
    assert.ok(result.notes.includes("## Installing this unsigned build on macOS"));
    assert.equal(harness.calls.some((call) => call.path?.includes("/git/refs")), false);

    const createCall = harness.calls.find((call) => call.method === "POST");
    assert.equal(createCall.body.draft, true);
    assert.equal(createCall.body.tag_name, "v0.1.0");
    assert.equal(createCall.body.target_commitish, "c".repeat(40));
    assert.ok(createCall.body.body.includes(GATEKEEPER_NOTICE));

    const uploads = harness.calls.filter((call) => call.method === "UPLOAD").map((call) => call.filename);
    assert.deepEqual(uploads.sort(), [DMG_FILENAMES.unsigned, SHA256SUMS_NAME].sort());

    const patchCalls = harness.calls.filter((call) => call.method === "PATCH");
    assert.equal(patchCalls.length, 1);
    assert.deepEqual(patchCalls[0].body, { draft: false });
    assert.equal(harness.releases[0].draft, false);
    assert.deepEqual(
      harness.releases[0].assets.map((asset) => asset.name).sort(),
      [DMG_FILENAMES.unsigned, SHA256SUMS_NAME].sort(),
    );

    harness.calls.length = 0;
    const rerun = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(rerun.status, "already-published");
    assert.deepEqual(harness.calls.map((call) => `${call.method} ${call.path}`), [
      "GET /repos/BuddyLabsCo/pin-glide-mac/releases?per_page=100",
    ]);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("rerun recovery reuses a verified existing draft without rebuilding or re-uploading matching assets", async () => {
  const candidate = makeCandidate({ mode: "signed" });
  const existingChecksumAsset = {
    id: 7001,
    name: SHA256SUMS_NAME,
    digest: `sha256:${candidate.checksumSha}`,
  };
  const draft = {
    id: 200,
    tag_name: "v0.1.0",
    name: "Pin Glide v0.1.0",
    body: buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "signed" }),
    draft: true,
    assets: [existingChecksumAsset],
  };
  const harness = makeFakeClient({ releases: [draft] });
  harness.assetBytes.set(existingChecksumAsset.id, Buffer.from(candidate.checksumText));
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    const uploads = harness.calls.filter((call) => call.method === "UPLOAD");
    assert.deepEqual(uploads.map((call) => call.filename), [DMG_FILENAMES.signed]);
    const creates = harness.calls.filter((call) => call.method === "POST");
    assert.equal(creates.length, 0);
    const patch = harness.calls.find((call) => call.method === "PATCH");
    assert.deepEqual(patch.body, { draft: false });
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("draft-only recovery verifies existing assets without a local candidate artifact", async () => {
  const candidate = makeCandidate();
  const draft = {
    id: 201,
    tag_name: "v0.1.0",
    name: "Pin Glide v0.1.0",
    body: buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "unsigned" }),
    draft: true,
    assets: [],
  };
  const harness = makeFakeClient({ releases: [draft] });
  addDraftAssets(harness, draft, candidate);
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      changelog: CHANGELOG,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    assert.equal(result.mode, "unsigned");
    assert.equal(harness.calls.filter((call) => call.method === "UPLOAD").length, 0);
    assert.equal(harness.calls.filter((call) => call.method === "DOWNLOAD").length, 2);
    assert.deepEqual(harness.calls.find((call) => call.method === "PATCH").body, { draft: false });
    assert.equal(draft.draft, false);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("publication rejects mismatched draft digests, incomplete drafts, and extra assets", async () => {
  const candidate = makeCandidate();
  const mismatchedDraft = {
    id: 202,
    tag_name: "v0.1.0",
    body: buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "unsigned" }),
    draft: true,
    assets: [
      {
        id: 8001,
        name: DMG_FILENAMES.unsigned,
        digest: `sha256:${"0".repeat(64)}`,
      },
    ],
  };
  const harness = makeFakeClient({ releases: [mismatchedDraft] });
  harness.assetBytes.set(8001, Buffer.from("different"));
  try {
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        changelog: CHANGELOG,
        candidateDir: candidate.dir,
        client: harness.client,
      }),
      /does not match release-candidate/,
    );
    assert.equal(harness.calls.some((call) => call.method === "PATCH"), false);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }

  const incomplete = makeFakeClient({
    releases: [{ id: 203, tag_name: "v0.1.0", draft: true, assets: [] }],
  });
  await assert.rejects(
    publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      changelog: CHANGELOG,
      client: incomplete.client,
    }),
    /missing .*release candidate artifact/,
  );

  const candidate2 = makeCandidate();
  const extraDraft = {
    id: 204,
    tag_name: "v0.1.0",
    body: buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "unsigned" }),
    draft: true,
    assets: [{ id: 9001, name: "extra.txt", digest: `sha256:${"1".repeat(64)}` }],
  };
  const harnessExtra = makeFakeClient({ releases: [extraDraft] });
  harnessExtra.assetBytes.set(9001, Buffer.from("extra"));
  try {
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        changelog: CHANGELOG,
        candidateDir: candidate2.dir,
        client: harnessExtra.client,
      }),
      /exactly two assets/,
    );
  } finally {
    rmSync(candidate2.dir, { recursive: true, force: true });
  }
});

test("determineProductionPlan skips published releases and recovers from drafts or artifacts", () => {
  assert.deepEqual(
    determineProductionPlan({
      release: { draft: false, assets: [] },
      candidateArtifactExists: true,
    }).plan,
    PLAN_SKIP,
  );
  assert.equal(
    determineProductionPlan({ release: null, candidateArtifactExists: false }).plan,
    PLAN_BUILD,
  );
  assert.equal(
    determineProductionPlan({ release: null, candidateArtifactExists: true }).plan,
    PLAN_RECOVER,
  );
  assert.equal(
    determineProductionPlan({
      release: {
        draft: true,
        assets: [{ name: DMG_FILENAMES.signed }, { name: SHA256SUMS_NAME }],
      },
      candidateArtifactExists: false,
    }).plan,
    PLAN_RECOVER,
  );
  assert.equal(
    determineProductionPlan({
      release: { draft: true, assets: [{ name: SHA256SUMS_NAME }] },
      candidateArtifactExists: false,
    }).plan,
    PLAN_BUILD,
  );
  assert.equal(
    determineProductionPlan({
      release: { draft: true, assets: [] },
      candidateArtifactExists: true,
    }).plan,
    PLAN_RECOVER,
  );
});

test("environment scope enforcement rejects repo and org variables and secrets", async () => {
  const clean = makeFakeClient();
  const ok = await assertEnvironmentScopedConfig({
    repo: "BuddyLabsCo/pin-glide-mac",
    client: clean.client,
  });
  assert.equal(ok.ok, true);

  const repoVariable = makeFakeClient({ repoVariables: [{ name: "PINGLIDE_SERVICE_URL" }] });
  await assert.rejects(
    assertEnvironmentScopedConfig({ repo: "BuddyLabsCo/pin-glide-mac", client: repoVariable.client }),
    /repository variables entry 'PINGLIDE_SERVICE_URL'/,
  );

  const orgSecret = makeFakeClient({ orgSecrets: [{ name: "APPLE_NOTARY_KEY_ID" }] });
  await assert.rejects(
    assertEnvironmentScopedConfig({ repo: "BuddyLabsCo/pin-glide-mac", client: orgSecret.client }),
    /organization secrets entry 'APPLE_NOTARY_KEY_ID'/,
  );

  const devScope = makeFakeClient({ repoSecrets: [{ name: "PINGLIDE_SERVICE_URL" }] });
  await assert.rejects(
    assertEnvironmentScopedConfig({
      repo: "BuddyLabsCo/pin-glide-mac",
      client: devScope.client,
      forbiddenNames: ["PINGLIDE_SERVICE_URL"],
    }),
    /repository secrets entry 'PINGLIDE_SERVICE_URL'/,
  );
});

test("production configuration verifies exact merged same-repo release proposal commit and computes plan", async () => {
  const tmp = mkdtempSync(join(tmpdir(), "pin-glide-config-"));
  mkdirSync(join(tmp, "Config"), { recursive: true });
  writeFileSync(
    join(tmp, "Config", "Version.xcconfig"),
    "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n",
  );
  const repo = "BuddyLabsCo/pin-glide-mac";
  const commitSha = "d".repeat(40);
  const exactPull = {
    merged_at: "2026-12-28T00:00:00Z",
    merge_commit_sha: commitSha,
    base: { ref: "main", repo: { full_name: repo } },
    head: { ref: "auto-release", repo: { full_name: repo } },
  };
  try {
    const buildHarness = makeFakeClient({ pulls: [exactPull] });
    const buildPlan = await configureProductionRelease({
      repo,
      commitSha,
      rootDir: tmp,
      client: buildHarness.client,
    });
    assert.equal(buildPlan.plan, PLAN_BUILD);
    assert.equal(buildPlan.version, "0.1.0");
    assert.equal(buildPlan.tag, "v0.1.0");

    const artifactHarness = makeFakeClient({
      pulls: [exactPull],
      artifacts: [{ name: CANDIDATE_ARTIFACT_NAME, expired: false }],
    });
    assert.equal(
      (
        await configureProductionRelease({
          repo,
          commitSha,
          rootDir: tmp,
          client: artifactHarness.client,
        })
      ).plan,
      PLAN_RECOVER,
    );

    const publishedHarness = makeFakeClient({
      pulls: [exactPull],
      releases: [{ id: 1, tag_name: "v0.1.0", draft: false, assets: [] }],
    });
    assert.equal(
      (
        await configureProductionRelease({
          repo,
          commitSha,
          rootDir: tmp,
          client: publishedHarness.client,
        })
      ).plan,
      PLAN_SKIP,
    );

    const nonReleaseHarness = makeFakeClient({ pulls: [] });
    const nonRelease = await configureProductionRelease({
      repo,
      commitSha,
      rootDir: tmp,
      client: nonReleaseHarness.client,
    });
    assert.equal(nonRelease.plan, PLAN_SKIP);
    assert.match(nonRelease.reason, /not a merged Release Proposal/);

    const forkHarness = makeFakeClient({
      pulls: [
        {
          ...exactPull,
          head: { ref: "auto-release", repo: { full_name: "fork/pin-glide-mac" } },
        },
      ],
    });
    await assert.rejects(
      configureProductionRelease({ repo, commitSha, rootDir: tmp, client: forkHarness.client }),
      /exact merged same-repo auto-release/,
    );
    await assert.rejects(
      verifyMergedReleaseProposalCommit({ repo, commitSha, client: makeFakeClient({ pulls: [] }).client }),
      /exact merged same-repo/,
    );
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test("workflows wire unsigned CI DMG gate, environment-scoped development packaging, Release Proposal, and production release", () => {
  const read = (rel) => readFileSync(new URL(`../../${rel}`, import.meta.url), "utf8");
  const ci = read(".github/workflows/ci.yml");
  assert.match(ci, /packaging: \$\{\{ steps\.packaging\.outputs\.packaging \}\}/);
  assert.match(ci, /--category packaging/);
  assert.match(ci, /packaging\/macos\/build\.mjs --unsigned/);
  assert.match(ci, /packaging\/macos\/verify-package\.mjs/);
  assert.match(ci, /PINGLIDE_SERVICE_URL: https:\/\/service\.example\.com/);
  assert.match(ci, /needs\.fast_checks\.outputs\.packaging == 'true'/);
  assert.match(ci, /scripts\/release\/\*\.test\.mjs packaging\/macos\/\*\.test\.mjs/);

  const dev = read(".github/workflows/development-packaging.yml");
  assert.match(dev, /^  workflow_dispatch:/m);
  assert.match(dev, /^    environment: development$/m);
  assert.match(dev, /check-scope --names PINGLIDE_SERVICE_URL/);
  assert.match(dev, /--validate-service-url/);
  assert.match(dev, /scripts\/core\/sync\.mjs --no-cache/);
  assert.match(dev, /build\.mjs --unsigned/);
  assert.match(dev, /verify-package\.mjs --dmg target\/development-package\/Pin-Glide-arm64-unsigned\.dmg/);
  assert.match(dev, /actions\/upload-artifact/);
  assert.doesNotMatch(dev, /gh release create|production-publication\.mjs publish/);

  const proposal = read(".github/workflows/auto-release-pr.yml");
  assert.match(proposal, /^  push:\n    branches: \[main\]/m);
  assert.match(proposal, /actions\/create-github-app-token/);
  assert.match(proposal, /app-id: \$\{\{ vars\.APP_ID \|\| secrets\.APP_ID \}\}/);
  assert.match(proposal, /private-key: \$\{\{ secrets\.APP_PRIVATE_KEY \}\}/);
  assert.match(proposal, /node scripts\/release\/propose-release\.mjs$/m);
  assert.match(proposal, /--check-version/);

  const production = read(".github/workflows/production-release.yml");
  assert.match(production, /^  push:\n    branches: \[main\]/m);
  assert.match(production, /runs-on: ubuntu-24\.04/);
  assert.match(production, /runs-on: macos-26/);
  assert.match(production, /environment: production/);
  assert.match(production, /group: production-release/);
  assert.match(production, /queue: max/);
  assert.match(production, /if: needs\.configuration\.outputs\.plan == 'build'\n\s+env:\n\s+GH_TOKEN: \$\{\{ github\.token \}\}\n\s+run: node scripts\/core\/sync\.mjs --verify-attestation --no-cache/);
  assert.match(production, /node packaging\/macos\/build\.mjs --candidate/);
  assert.match(production, /name: production-release-candidate/);
  assert.match(production, /actions\/download-artifact/);
  assert.match(production, /production-publication\.mjs publish/);
});
