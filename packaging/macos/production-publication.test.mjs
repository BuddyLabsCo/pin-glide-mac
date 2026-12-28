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
  assertEnvironmentScopedValues,
  buildReleaseNotes,
  candidateArtifactExists,
  configureProductionRelease,
  createGhClient,
  determineProductionPlan,
  extractChangelogSection,
  parseCliArgs,
  parseVerifiedCandidateMarker,
  prepareProductionRelease,
  publishImmutableRelease,
  validateReleaseCandidate,
  verifiedCandidateMarker,
  verifyCandidateFiles,
  verifyMergedReleaseProposalCommit,
  verifyPublishedRelease,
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
    commit: commitSha,
    signing_mode: mode,
    dmg: { filename: dmgFilename, sha256: dmgSha, size: dmgBytes.length },
    checksums: {
      filename: SHA256SUMS_NAME,
      sha256: checksumSha,
      size: Buffer.byteLength(checksumText),
    },
  };
  writeFileSync(join(dir, "release-candidate.json"), `${JSON.stringify(candidate, null, 2)}\n`);
  return { dir, candidate, dmgBytes, dmgSha, checksumSha, checksumText, commitSha };
}

function makeFakeClient({
  releases = [],
  pulls = [],
  artifacts = [],
  artifactsByRun = {},
  tags = {},
} = {}) {
  const calls = [];
  const assetBytes = new Map();
  let nextReleaseId = 100;
  let nextAssetId = 1000;
  const clone = (value) => structuredClone(value);
  const findRelease = (id) => {
    const release = releases.find((entry) => String(entry.id) === String(id));
    if (!release) throw new Error(`HTTP 404 release ${id}`);
    return release;
  };
  const client = {
    async get(path) {
      calls.push({ method: "GET", path });
      if (/\/commits\/[0-9a-f]+\/pulls$/.test(path)) return clone(pulls);
      const releaseListMatch = /\/releases\?per_page=(\d+)&page=(\d+)$/.exec(path);
      if (releaseListMatch) {
        const perPage = Number(releaseListMatch[1]);
        const page = Number(releaseListMatch[2]);
        return clone(releases.slice((page - 1) * perPage, page * perPage));
      }
      const idMatch = /\/releases\/(\d+)$/.exec(path);
      if (idMatch) return clone(findRelease(idMatch[1]));
      const runArtifactsMatch = /\/actions\/runs\/([^/]+)\/artifacts\?/.exec(path);
      if (runArtifactsMatch) {
        const list = artifactsByRun[runArtifactsMatch[1]] ?? artifacts;
        return { artifacts: clone(list) };
      }
      const tagMatch = /\/git\/ref\/tags\/(.+)$/.exec(path);
      if (tagMatch) {
        const tag = tagMatch[1];
        if (!Object.hasOwn(tags, tag)) throw new Error(`HTTP 404 Not Found: ref ${tag}`);
        return { object: { sha: tags[tag], type: "commit" } };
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
      const release = findRelease(idMatch[1]);
      Object.assign(release, body);
      if (body.draft === false && release.tag_name) {
        tags[release.tag_name] = release.target_commitish;
      }
      return clone(release);
    },
    async deleteAsset({ repo, assetId }) {
      calls.push({ method: "DELETE_ASSET", repo, assetId });
      for (const release of releases) {
        const index = (release.assets ?? []).findIndex((asset) => asset.id === assetId);
        if (index !== -1) release.assets.splice(index, 1);
      }
      assetBytes.delete(assetId);
      return null;
    },
    async uploadAsset({ releaseId, filePath, filename }) {
      calls.push({ method: "UPLOAD", releaseId, filePath, filename });
      const release = releases.find((entry) => entry.id === releaseId);
      if (!release) throw new Error(`Missing release ${releaseId}`);
      const bytes = readFileSync(filePath);
      const asset = {
        id: nextAssetId,
        name: filename,
        state: "uploaded",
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
  return { client, calls, releases, assetBytes, tags };
}

function addDraftAssets(clientHarness, release, candidate, { state = "uploaded" } = {}) {
  let nextId = 5000;
  for (const [filename, bytes] of Object.entries({
    [candidate.candidate.dmg.filename]: candidate.dmgBytes,
    [SHA256SUMS_NAME]: Buffer.from(candidate.checksumText),
  })) {
    const id = nextId;
    nextId += 1;
    release.assets.push({
      id,
      name: filename,
      state,
      digest: `sha256:${sha256Hex(bytes)}`,
      size: bytes.length,
    });
    clientHarness.assetBytes.set(id, bytes);
  }
}

function expectedBodyFor(candidate, version = "0.1.0") {
  const notes = buildReleaseNotes({
    changelog: CHANGELOG,
    version,
    mode: candidate.candidate.signing_mode,
  });
  const marker = verifiedCandidateMarker({
    tag: `v${version}`,
    commitSha: candidate.commitSha,
    digests: {
      [candidate.candidate.dmg.filename]: candidate.dmgSha,
      [SHA256SUMS_NAME]: candidate.checksumSha,
    },
  });
  return `${notes}\n\n${marker}`;
}

function makeConfigRoot({ versionFile = "MARKETING_VERSION = 0.1.0\nCURRENT_PROJECT_VERSION = $(MARKETING_VERSION)\n", changelog = CHANGELOG } = {}) {
  const root = mkdtempSync(join(tmpdir(), "pin-glide-config-"));
  mkdirSync(join(root, "Config"), { recursive: true });
  writeFileSync(join(root, "Config", "Version.xcconfig"), versionFile);
  if (changelog !== null) writeFileSync(join(root, "CHANGELOG.md"), changelog);
  return root;
}

function publishedReleaseHarness(candidate, { version = "0.1.0", commitSha = candidate.commitSha } = {}) {
  const release = {
    id: 400,
    tag_name: `v${version}`,
    name: `Pin Glide v${version}`,
    body: expectedBodyFor(candidate, version),
    draft: false,
    target_commitish: commitSha,
    assets: [],
  };
  const harness = makeFakeClient({ releases: [release], tags: { [`v${version}`]: commitSha } });
  addDraftAssets(harness, release, candidate);
  return harness;
}

test("release notes are pure changelog sections for signed builds and append Gatekeeper guidance with docs link for unsigned", () => {
  assert.equal(extractChangelogSection(CHANGELOG, "0.1.0"), "### Added\n\n- Initial macOS receiver host.");
  assert.equal(buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "signed" }), "### Added\n\n- Initial macOS receiver host.");
  const unsigned = buildReleaseNotes({ changelog: CHANGELOG, version: "0.1.0", mode: "unsigned" });
  assert.ok(unsigned.startsWith("### Added\n\n- Initial macOS receiver host.\n\n---\n\n"));
  assert.ok(unsigned.includes(GATEKEEPER_NOTICE));
  assert.match(GATEKEEPER_NOTICE, /System Settings › Privacy & Security/);
  assert.match(GATEKEEPER_NOTICE, /packaging\/macos\/README\.md/);
  assert.throws(() => extractChangelogSection(CHANGELOG, "0.2.0"), /no "## \[0\.2\.0\]" section/);
  const marker = verifiedCandidateMarker({
    tag: "v0.1.0",
    commitSha: "c".repeat(40),
    digests: { [DMG_FILENAMES.signed]: "a".repeat(64), [SHA256SUMS_NAME]: "b".repeat(64) },
  });
  assert.match(marker, /^<!-- verified-candidate: tag=v0\.1\.0 commit=c{40} dmg-sha256=a{64} checksums-sha256=b{64} -->$/);
  assert.equal(parseVerifiedCandidateMarker(`notes\n\n${marker}`).raw, marker);
  assert.equal(parseVerifiedCandidateMarker("notes only"), null);
});

test("release candidates use the nested schema and verify files, sizes, and checksums", () => {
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
    assert.equal(verified.candidate.signing_mode, "unsigned");
    assert.throws(
      () =>
        validateReleaseCandidate({
          ...candidate.candidate,
          dmg: { ...candidate.candidate.dmg, filename: DMG_FILENAMES.signed },
        }),
      /dmg\.filename must be/,
    );
    assert.throws(
      () => validateReleaseCandidate({ ...candidate.candidate, commit: "bad" }),
      /commit must be/,
    );
    assert.throws(
      () => validateReleaseCandidate({ ...candidate.candidate, dmg: { ...candidate.candidate.dmg, size: 0 } }),
      /dmg\.size/,
    );
    writeFileSync(join(candidate.dir, SHA256SUMS_NAME), `${candidate.dmgSha} ${DMG_FILENAMES.unsigned}\n`);
    assert.throws(() => verifyCandidateFiles({ candidateDir: candidate.dir }), /two-space line/);
    writeFileSync(join(candidate.dir, SHA256SUMS_NAME), candidate.checksumText);
    writeFileSync(join(candidate.dir, DMG_FILENAMES.unsigned), "tampered");
    assert.throws(() => verifyCandidateFiles({ candidateDir: candidate.dir }), /DMG SHA-256 mismatch/);
    writeFileSync(join(candidate.dir, DMG_FILENAMES.unsigned), candidate.dmgBytes);
    writeFileSync(
      join(candidate.dir, "release-candidate.json"),
      JSON.stringify({ ...candidate.candidate, dmg: { ...candidate.candidate.dmg, size: 1 } }),
    );
    assert.throws(() => verifyCandidateFiles({ candidateDir: candidate.dir }), /DMG size mismatch/);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("publishImmutableRelease creates a draft, uploads two verified uploaded-state assets, embeds marker, and clears draft", async () => {
  const candidate = makeCandidate();
  const harness = makeFakeClient();
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      tag: "v0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    assert.equal(result.mode, "unsigned");
    assert.ok(result.notes.includes("## Installing this unsigned build on macOS"));
    assert.ok(result.notes.includes("<!-- verified-candidate:"));
    assert.equal(result.notes, expectedBodyFor(candidate));
    assert.equal(harness.calls.some((call) => String(call.path ?? "").includes("/git/refs")), false);

    const createCall = harness.calls.find((call) => call.method === "POST");
    assert.equal(createCall.body.draft, true);
    assert.equal(createCall.body.tag_name, "v0.1.0");
    assert.equal(createCall.body.target_commitish, candidate.commitSha);
    assert.equal(createCall.body.body, expectedBodyFor(candidate));

    const uploads = harness.calls.filter((call) => call.method === "UPLOAD").map((call) => call.filename);
    assert.deepEqual(uploads.sort(), [DMG_FILENAMES.unsigned, SHA256SUMS_NAME].sort());

    const patchCalls = harness.calls.filter((call) => call.method === "PATCH");
    assert.equal(patchCalls.at(-1).body.draft, false);
    assert.equal(harness.releases[0].draft, false);
    assert.deepEqual(
      harness.releases[0].assets.map((asset) => asset.name).sort(),
      [DMG_FILENAMES.unsigned, SHA256SUMS_NAME].sort(),
    );
    assert.ok(harness.releases[0].assets.every((asset) => asset.state === "uploaded"));

    harness.calls.length = 0;
    const rerun = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(rerun.status, "already-published");
    assert.equal(rerun.verified, true);
    assert.equal(harness.calls.some((call) => ["POST", "PATCH", "UPLOAD"].includes(call.method)), false);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("rerun recovery reuses an existing draft, patches marker notes, and uploads only missing assets", async () => {
  const candidate = makeCandidate({ mode: "signed" });
  const existingChecksumAsset = {
    id: 7001,
    name: SHA256SUMS_NAME,
    state: "uploaded",
    digest: `sha256:${candidate.checksumSha}`,
    size: Buffer.byteLength(candidate.checksumText),
  };
  const draft = {
    id: 200,
    tag_name: "v0.1.0",
    name: "Pin Glide v0.1.0",
    body: "old notes",
    draft: true,
    target_commitish: candidate.commitSha,
    assets: [existingChecksumAsset],
  };
  const harness = makeFakeClient({ releases: [draft] });
  harness.assetBytes.set(existingChecksumAsset.id, Buffer.from(candidate.checksumText));
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    const uploads = harness.calls.filter((call) => call.method === "UPLOAD");
    assert.deepEqual(uploads.map((call) => call.filename), [DMG_FILENAMES.signed]);
    assert.equal(harness.calls.filter((call) => call.method === "POST").length, 0);
    const patches = harness.calls.filter((call) => call.method === "PATCH");
    assert.equal(patches[0].body.body, expectedBodyFor(candidate));
    assert.deepEqual(patches.at(-1).body, { draft: false });
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("ensureCandidateAssets deletes 0-byte starter placeholder assets before uploading", async () => {
  const candidate = makeCandidate();
  const starterAsset = {
    id: 8001,
    name: DMG_FILENAMES.unsigned,
    state: "starter",
    digest: null,
    size: 0,
  };
  const draft = {
    id: 205,
    tag_name: "v0.1.0",
    name: "Pin Glide v0.1.0",
    body: expectedBodyFor(candidate),
    draft: true,
    target_commitish: candidate.commitSha,
    assets: [starterAsset],
  };
  const harness = makeFakeClient({ releases: [draft] });
  try {
    await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      candidateDir: candidate.dir,
      client: harness.client,
    });
    assert.deepEqual(harness.calls.find((call) => call.method === "DELETE_ASSET")?.assetId, 8001);
    const uploads = harness.calls.filter((call) => call.method === "UPLOAD").map((call) => call.filename);
    assert.deepEqual(uploads.sort(), [DMG_FILENAMES.unsigned, SHA256SUMS_NAME].sort());
    assert.equal(draft.assets.some((asset) => asset.state === "starter"), false);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("draft-only recovery verifies existing assets without a local candidate artifact and patches marker notes", async () => {
  const candidate = makeCandidate();
  const draft = {
    id: 201,
    tag_name: "v0.1.0",
    name: "Pin Glide v0.1.0",
    body: "old notes",
    draft: true,
    target_commitish: candidate.commitSha,
    assets: [],
  };
  const harness = makeFakeClient({ releases: [draft] });
  addDraftAssets(harness, draft, candidate);
  try {
    const result = await publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      client: harness.client,
    });
    assert.equal(result.status, "published");
    assert.equal(result.mode, "unsigned");
    assert.equal(result.notes, expectedBodyFor(candidate));
    assert.equal(harness.calls.filter((call) => call.method === "UPLOAD").length, 0);
    assert.equal(harness.calls.filter((call) => call.method === "DOWNLOAD").length, 2);
    const patches = harness.calls.filter((call) => call.method === "PATCH");
    assert.equal(patches[0].body.body, expectedBodyFor(candidate));
    assert.deepEqual(patches.at(-1).body, { draft: false });
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("publication rejects mismatched draft digests, starter/not-uploaded state, incomplete drafts, and extra assets", async () => {
  const candidate = makeCandidate();
  const mismatchedDraft = {
    id: 202,
    tag_name: "v0.1.0",
    body: "old",
    draft: true,
    target_commitish: candidate.commitSha,
    assets: [
      {
        id: 8002,
        name: DMG_FILENAMES.unsigned,
        state: "uploaded",
        digest: `sha256:${"0".repeat(64)}`,
      },
    ],
  };
  const harness = makeFakeClient({ releases: [mismatchedDraft] });
  harness.assetBytes.set(8002, Buffer.from("different"));
  try {
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        candidateDir: candidate.dir,
        client: harness.client,
      }),
      /Existing draft asset .*SHA-256 mismatch/,
    );
    assert.equal(harness.calls.some((call) => call.method === "PATCH" && call.body?.draft === false), false);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }

  const stateCandidate = makeCandidate();
  const stateDraft = {
    id: 203,
    tag_name: "v0.1.0",
    body: "old",
    draft: true,
    target_commitish: stateCandidate.commitSha,
    assets: [],
  };
  const stateHarness = makeFakeClient({ releases: [stateDraft] });
  addDraftAssets(stateHarness, stateDraft, stateCandidate, { state: "starter" });
  try {
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: stateCandidate.commitSha,
        changelog: CHANGELOG,
        client: stateHarness.client,
      }),
      /not uploaded|state must be "uploaded"/,
    );
  } finally {
    rmSync(stateCandidate.dir, { recursive: true, force: true });
  }

  const incomplete = makeFakeClient({
    releases: [{ id: 204, tag_name: "v0.1.0", draft: true, assets: [] }],
  });
  await assert.rejects(
    publishImmutableRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: "c".repeat(40),
      changelog: CHANGELOG,
      client: incomplete.client,
    }),
    /missing a DMG asset.*release candidate artifact/,
  );

  const candidate2 = makeCandidate();
  const extraDraft = {
    id: 206,
    tag_name: "v0.1.0",
    body: expectedBodyFor(candidate2),
    draft: true,
    target_commitish: candidate2.commitSha,
    assets: [],
  };
  const harnessExtra = makeFakeClient({ releases: [extraDraft] });
  extraDraft.assets.push({ id: 9001, name: "extra.txt", state: "uploaded", digest: `sha256:${"1".repeat(64)}` });
  harnessExtra.assetBytes.set(9001, Buffer.from("extra"));
  try {
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate2.commitSha,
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

test("stray tags and existing drafts with a different commit fail hard", async () => {
  const candidate = makeCandidate();
  const changelogRoot = makeConfigRoot();
  try {
    const stray = makeFakeClient({ tags: { "v0.1.0": candidate.commitSha } });
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        candidateDir: candidate.dir,
        client: stray.client,
      }),
      /Stray tag v0\.1\.0 exists/,
    );
    await assert.rejects(
      prepareProductionRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        rootDir: changelogRoot,
        runId: "1",
        client: stray.client,
      }),
      /Stray tag v0\.1\.0 exists/,
    );

    const draftWithStrayTag = makeFakeClient({
      releases: [
        {
          id: 301,
          tag_name: "v0.1.0",
          body: expectedBodyFor(candidate),
          draft: true,
          target_commitish: candidate.commitSha,
          assets: [],
        },
      ],
      tags: { "v0.1.0": candidate.commitSha },
    });
    await assert.rejects(
      prepareProductionRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        rootDir: changelogRoot,
        runId: "1",
        client: draftWithStrayTag.client,
      }),
      /Stray tag v0\.1\.0 exists/,
    );
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        candidateDir: candidate.dir,
        client: draftWithStrayTag.client,
      }),
      /Stray tag v0\.1\.0 exists/,
    );

    const mismatchedDraft = makeFakeClient({
      releases: [
        {
          id: 300,
          tag_name: "v0.1.0",
          body: expectedBodyFor(candidate),
          draft: true,
          target_commitish: "d".repeat(40),
          assets: [],
        },
      ],
    });
    await assert.rejects(
      publishImmutableRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        candidateDir: candidate.dir,
        client: mismatchedDraft.client,
      }),
      /Existing draft v0\.1\.0 targets d{40}, expected c{40}/,
    );
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
    rmSync(changelogRoot, { recursive: true, force: true });
  }
});

test("determineProductionPlan skips published releases, recovers drafts/artifacts, and fails incomplete drafts", () => {
  assert.deepEqual(
    determineProductionPlan({
      release: { draft: false, assets: [] },
      candidateArtifactExists: true,
    }).plan,
    PLAN_SKIP,
  );
  assert.equal(determineProductionPlan({ release: null, candidateArtifactExists: false }).plan, PLAN_BUILD);
  assert.equal(determineProductionPlan({ release: null, candidateArtifactExists: true }).plan, PLAN_RECOVER);
  const uploaded = [
    { name: DMG_FILENAMES.signed, state: "uploaded" },
    { name: SHA256SUMS_NAME, state: "uploaded" },
  ];
  assert.equal(
    determineProductionPlan({
      release: { draft: true, assets: uploaded },
      candidateArtifactExists: false,
    }).plan,
    PLAN_RECOVER,
  );
  assert.equal(
    determineProductionPlan({
      release: { draft: true, assets: [] },
      candidateArtifactExists: true,
    }).plan,
    PLAN_RECOVER,
  );
  assert.equal(
    determineProductionPlan({
      release: {
        draft: true,
        assets: [{ name: SHA256SUMS_NAME, state: "starter" }],
      },
      candidateArtifactExists: true,
    }).plan,
    PLAN_RECOVER,
  );
  assert.throws(
    () =>
      determineProductionPlan({
        release: {
          tag_name: "v0.1.0",
          draft: true,
          assets: [
            { name: DMG_FILENAMES.signed, state: "starter" },
            { name: SHA256SUMS_NAME, state: "uploaded" },
          ],
        },
        candidateArtifactExists: false,
      }),
    /Incomplete draft release/,
  );
  assert.throws(
    () =>
      determineProductionPlan({
        release: {
          tag_name: "v0.1.0",
          draft: true,
          assets: [...uploaded, { name: "extra.txt", state: "uploaded" }],
        },
        candidateArtifactExists: false,
      }),
    /Incomplete draft release/,
  );
});

test("environment scope enforcement rejects truthy repo/org variable and secret flags", () => {
  assert.deepEqual(assertEnvironmentScopedValues({ env: {} }), { ok: true });
  assert.throws(
    () =>
      assertEnvironmentScopedValues({
        env: { PINGLIDE_UNSCOPED_VAR_PINGLIDE_SERVICE_URL: "true" },
      }),
    /repository|repo\/org-scoped variable 'PINGLIDE_SERVICE_URL'/,
  );
  assert.throws(
    () =>
      assertEnvironmentScopedValues({
        env: { PINGLIDE_UNSCOPED_SECRET_APPLE_NOTARY_KEY_ID: "true" },
      }),
    /secret 'APPLE_NOTARY_KEY_ID'/,
  );
  assert.deepEqual(
    assertEnvironmentScopedValues({
      env: {
        PINGLIDE_UNSCOPED_VAR_PINGLIDE_SERVICE_URL: "false",
        PINGLIDE_UNSCOPED_SECRET_PINGLIDE_SERVICE_URL: "",
      },
      forbiddenNames: ["PINGLIDE_SERVICE_URL"],
    }),
    { ok: true },
  );
});

test("candidate artifact lookup is scoped to the current workflow run", async () => {
  const harness = makeFakeClient({
    artifactsByRun: {
      "11": [{ name: CANDIDATE_ARTIFACT_NAME, expired: false }],
    },
  });
  assert.equal(await candidateArtifactExists({ repo: "o/r", runId: "11", client: harness.client }), true);
  assert.equal(await candidateArtifactExists({ repo: "o/r", runId: "12", client: harness.client }), false);
  assert.equal(await candidateArtifactExists({ repo: "o/r", runId: null, client: harness.client }), false);
  assert.ok(
    harness.calls.every((call) =>
      call.method === "GET" ? /\/actions\/runs\/[^/]+\/artifacts\?/.test(call.path) : true,
    ),
  );
});

test("prepareProductionRelease validates changelog before build and recovers only current-run artifacts", async () => {
  const candidate = makeCandidate();
  const root = makeConfigRoot();
  const missingChangelogRoot = makeConfigRoot({ changelog: "# Changelog\n\n## [Unreleased]\n" });
  try {
    const empty = makeFakeClient();
    await assert.rejects(
      prepareProductionRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        rootDir: missingChangelogRoot,
        runId: "1",
        client: empty.client,
      }),
      /no "## \[0\.1\.0\]" section/,
    );
    assert.equal(empty.calls.length, 0);

    const planHarness = makeFakeClient({
      artifactsByRun: { "1": [{ name: CANDIDATE_ARTIFACT_NAME, expired: false }] },
    });
    const currentRecover = await prepareProductionRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      rootDir: root,
      runId: "1",
      client: planHarness.client,
    });
    assert.equal(currentRecover.plan, PLAN_RECOVER);
    const otherRun = await prepareProductionRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      rootDir: root,
      runId: "2",
      client: planHarness.client,
    });
    assert.equal(otherRun.plan, PLAN_BUILD);
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
    rmSync(root, { recursive: true, force: true });
    rmSync(missingChangelogRoot, { recursive: true, force: true });
  }
});

test("prepareProductionRelease verifies published releases, paginates releases, and rejects tampering", async () => {
  const candidate = makeCandidate();
  const root = makeConfigRoot();
  try {
    const published = publishedReleaseHarness(candidate);
    const skip = await prepareProductionRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      rootDir: root,
      runId: "1",
      client: published.client,
    });
    assert.equal(skip.plan, PLAN_SKIP);

    published.releases[0].body = published.releases[0].body.replace(
      "Initial macOS receiver host.",
      "tampered notes",
    );
    await assert.rejects(
      prepareProductionRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        version: "0.1.0",
        commitSha: candidate.commitSha,
        rootDir: root,
        runId: "1",
        client: published.client,
      }),
      /notes do not match/,
    );

    const filler = Array.from({ length: 100 }, (_, index) => ({
      id: 1000 + index,
      tag_name: `v0.0.${index + 1}`,
      draft: false,
      body: "",
      assets: [],
    }));
    const release = {
      id: 500,
      tag_name: "v0.1.0",
      body: expectedBodyFor(candidate),
      draft: false,
      target_commitish: candidate.commitSha,
      assets: [],
    };
    const paginated = makeFakeClient({
      releases: [...filler, release],
      tags: { "v0.1.0": candidate.commitSha },
    });
    addDraftAssets(paginated, release, candidate);
    const result = await prepareProductionRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      version: "0.1.0",
      commitSha: candidate.commitSha,
      rootDir: root,
      runId: "1",
      client: paginated.client,
    });
    assert.equal(result.plan, PLAN_SKIP);
    assert.ok(paginated.calls.some((call) => call.path?.includes("page=2")));
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
    rmSync(root, { recursive: true, force: true });
  }
});

test("verifyPublishedRelease rejects tag commit and asset digest mismatches", async () => {
  const candidate = makeCandidate();
  const harness = publishedReleaseHarness(candidate);
  try {
    const result = await verifyPublishedRelease({
      repo: "BuddyLabsCo/pin-glide-mac",
      release: await harness.client.get(`/repos/BuddyLabsCo/pin-glide-mac/releases/${harness.releases[0].id}`),
      version: "0.1.0",
      tag: "v0.1.0",
      commitSha: candidate.commitSha,
      changelog: CHANGELOG,
      client: harness.client,
    });
    assert.equal(result.verified, true);
    harness.tags["v0.1.0"] = "d".repeat(40);
    await assert.rejects(
      verifyPublishedRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        release: harness.releases[0],
        version: "0.1.0",
        tag: "v0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        client: harness.client,
      }),
      /Tag v0\.1\.0 points to/,
    );
    harness.tags["v0.1.0"] = candidate.commitSha;
    harness.releases[0].assets[0].digest = `sha256:${"0".repeat(64)}`;
    await assert.rejects(
      verifyPublishedRelease({
        repo: "BuddyLabsCo/pin-glide-mac",
        release: harness.releases[0],
        version: "0.1.0",
        tag: "v0.1.0",
        commitSha: candidate.commitSha,
        changelog: CHANGELOG,
        client: harness.client,
      }),
      /SHA-256 mismatch/,
    );
  } finally {
    rmSync(candidate.dir, { recursive: true, force: true });
  }
});

test("configureProductionRelease verifies exact merged same-repo release proposal commit and env scope", async () => {
  const tmp = makeConfigRoot();
  const repo = "BuddyLabsCo/pin-glide-mac";
  const commitSha = "d".repeat(40);
  const exactPull = {
    merged_at: "2026-12-28T00:00:00Z",
    merge_commit_sha: commitSha,
    base: { ref: "main", repo: { full_name: repo } },
    head: { ref: "auto-release", repo: { full_name: repo } },
  };
  try {
    const exact = await configureProductionRelease({
      repo,
      commitSha,
      rootDir: tmp,
      client: makeFakeClient({ pulls: [exactPull] }).client,
      env: {},
    });
    assert.equal(exact.run, true);
    assert.equal(exact.version, "0.1.0");
    assert.equal(exact.tag, "v0.1.0");

    const nonRelease = await configureProductionRelease({
      repo,
      commitSha,
      rootDir: tmp,
      client: makeFakeClient({ pulls: [] }).client,
      env: {},
    });
    assert.equal(nonRelease.run, false);
    assert.match(nonRelease.reason, /not a merged Release Proposal/);

    const fork = makeFakeClient({
      pulls: [
        {
          ...exactPull,
          head: { ref: "auto-release", repo: { full_name: "fork/pin-glide-mac" } },
        },
      ],
    });
    assert.equal((await configureProductionRelease({ repo, commitSha, rootDir: tmp, client: fork.client, env: {} })).run, false);
    await assert.rejects(
      verifyMergedReleaseProposalCommit({ repo, commitSha, client: makeFakeClient({ pulls: [] }).client }),
      /exact merged same-repo/,
    );
    await assert.rejects(
      configureProductionRelease({
        repo,
        commitSha,
        rootDir: tmp,
        client: makeFakeClient({ pulls: [exactPull] }).client,
        env: { PINGLIDE_UNSCOPED_SECRET_APPLE_NOTARY_KEY_ID: "true" },
      }),
      /APPLE_NOTARY_KEY_ID/,
    );
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test("createGhClient issues gh api requests for reads, writes, uploads, deletes, and downloads", async () => {
  const runCalls = [];
  const run = (command, args, options = {}) => {
    runCalls.push({ command, args, options });
    if (args.includes("--method")) return '{"ok":true}';
    return '{"id":1}';
  };
  const spawnCalls = [];
  const spawn = (command, args, options) => {
    spawnCalls.push({ command, args, options });
    return { status: 0, stdout: Buffer.from("asset-bytes") };
  };
  const client = createGhClient({ run, spawn, gh: "gh" });
  assert.deepEqual(await client.get("/repos/o/r/releases?per_page=100&page=1"), { id: 1 });
  assert.deepEqual(await client.post("/repos/o/r/releases", { draft: true }), { ok: true });
  assert.deepEqual(await client.patch("/repos/o/r/releases/1", { draft: false }), { ok: true });
  assert.deepEqual(await client.deleteAsset({ repo: "o/r", assetId: 9 }), { ok: true });
  assert.deepEqual(
    await client.uploadAsset({ repo: "o/r", releaseId: 1, filePath: "/tmp/a.dmg", filename: "a b.dmg" }),
    { ok: true },
  );
  assert.equal((await client.downloadAsset({ repo: "o/r", assetId: 9 })).toString(), "asset-bytes");

  assert.deepEqual(runCalls[0].args, ["api", "/repos/o/r/releases?per_page=100&page=1"]);
  assert.deepEqual(runCalls[1].args.slice(0, 4), ["api", "--method", "POST", "/repos/o/r/releases"]);
  assert.equal(runCalls[1].options.input, JSON.stringify({ draft: true }));
  assert.deepEqual(runCalls[3].args, ["api", "--method", "DELETE", "/repos/o/r/releases/assets/9"]);
  assert.ok(
    runCalls[4].args.includes(
      "https://uploads.github.com/repos/o/r/releases/1/assets?name=a%20b.dmg",
    ),
  );
  assert.deepEqual(spawnCalls[0].args.slice(0, 3), [
    "api",
    "-H",
    "Accept: application/octet-stream",
  ]);
});

test("parseCliArgs parses commands and defaults from the injected env", () => {
  const args = parseCliArgs(
    [
      "prepare",
      "--root",
      "/tmp/repo",
      "--version",
      "0.1.0",
      "--tag",
      "v0.1.0",
      "--run-id",
      "42",
      "--github-output",
      "/tmp/out",
    ],
    {
      GITHUB_REPOSITORY: "o/r",
      GITHUB_SHA: "a".repeat(40),
      GITHUB_RUN_ID: "41",
      GITHUB_OUTPUT: "/tmp/default-out",
    },
  );
  assert.equal(args.command, "prepare");
  assert.equal(args.repo, "o/r");
  assert.equal(args.commitSha, "a".repeat(40));
  assert.equal(args.runId, "42");
  assert.equal(args.githubOutput, "/tmp/out");
  assert.equal(args.version, "0.1.0");
  const scope = parseCliArgs(["check-scope", "--names", "PINGLIDE_SERVICE_URL,APPLE_NOTARY_KEY_ID"], {});
  assert.deepEqual(scope.names, ["PINGLIDE_SERVICE_URL", "APPLE_NOTARY_KEY_ID"]);
  assert.throws(() => parseCliArgs(["--bogus"], {}), /Unknown option/);
});

test("workflows wire CI DMG gate/check-version, un-scoped development scope check, Release Proposal, and production release", () => {
  const read = (rel) => readFileSync(new URL(`../../${rel}`, import.meta.url), "utf8");
  const ci = read(".github/workflows/ci.yml");
  assert.match(ci, /packaging: \$\{\{ steps\.packaging\.outputs\.packaging \}\}/);
  assert.match(ci, /--category packaging/);
  assert.match(ci, /packaging\/macos\/build\.mjs --unsigned/);
  assert.match(ci, /packaging\/macos\/verify-package\.mjs/);
  assert.match(ci, /PINGLIDE_SERVICE_URL: https:\/\/service\.example\.com/);
  assert.match(ci, /needs\.fast_checks\.outputs\.packaging == 'true'/);
  assert.match(ci, /scripts\/release\/\*\.test\.mjs packaging\/macos\/\*\.test\.mjs/);
  assert.match(ci, /node scripts\/release\/propose-release\.mjs --check-version/);

  const dev = read(".github/workflows/development-packaging.yml");
  assert.match(dev, /^  workflow_dispatch:/m);
  assert.doesNotMatch(dev, /inputs\.service_url/);
  assert.match(dev, /^  scope_check:\n/m);
  assert.match(dev, /PINGLIDE_UNSCOPED_VAR_PINGLIDE_SERVICE_URL: \$\{\{ vars\.PINGLIDE_SERVICE_URL != '' \}\}/);
  assert.match(dev, /PINGLIDE_UNSCOPED_SECRET_PINGLIDE_SERVICE_URL: \$\{\{ secrets\.PINGLIDE_SERVICE_URL != '' \}\}/);
  assert.match(dev, /check-scope --names PINGLIDE_SERVICE_URL/);
  assert.match(dev, /^    needs: \[scope_check\]$/m);
  assert.match(dev, /^    environment: development$/m);
  assert.match(dev, /^\s+PINGLIDE_SERVICE_URL: \$\{\{ vars\.PINGLIDE_SERVICE_URL \}\}$/m);
  assert.doesNotMatch(dev, /secrets\.PINGLIDE_SERVICE_URL \}\}/);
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
  assert.match(production, /^permissions: \{contents: read\}$/m);
  assert.match(production, /pull-requests: read/);
  assert.match(production, /attestations: read/);
  assert.match(production, /actions: read/);
  assert.match(production, /contents: write/);
  assert.doesNotMatch(production, /^permissions: \{contents: write/m);
  assert.match(production, /runs-on: ubuntu-24\.04/);
  assert.match(production, /runs-on: macos-26/);
  assert.match(production, /environment: production/);
  assert.match(production, /group: production-release/);
  assert.match(production, /queue: max/);
  assert.match(production, /PINGLIDE_UNSCOPED_VAR_PINGLIDE_SERVICE_URL: "?\$\{\{ vars\.PINGLIDE_SERVICE_URL != '' \}\}"?/);
  assert.match(production, /PINGLIDE_UNSCOPED_SECRET_APPLE_NOTARY_KEY_ID: "?\$\{\{ secrets\.APPLE_NOTARY_KEY_ID != '' \}\}"?/);
  assert.match(production, /production-publication\.mjs prepare/);
  assert.match(production, /if: needs\.configuration\.outputs\.run == 'true'/);
  assert.match(production, /if: steps\.prepare\.outputs\.plan == 'build'/);
  assert.match(production, /scripts\/core\/sync\.mjs --verify-attestation --no-cache/);
  assert.match(production, /node packaging\/macos\/build\.mjs --candidate/);
  assert.match(production, /verify-package\.mjs --candidate-dir target\/production-release-candidate/);
  assert.match(production, /name: production-release-candidate/);
  assert.match(production, /run-id: \$\{\{ github\.run_id \}\}/);
  assert.match(production, /production-publication\.mjs publish/);
});
