import assert from "node:assert/strict";
import { test } from "node:test";
import { classifyChanges } from "./changes.mjs";
import {
  CI_JOBS,
  classifyCiRoute,
  evaluateCiGate,
  expectedJobResults,
  isAutoReleasePullRequest,
  parseNeedsJobs,
} from "./ci-gate.mjs";

function makeNeeds(results, outputs = {}) {
  return Object.fromEntries(
    Object.entries(results).map(([jobId, result]) => [
      jobId,
      { result, outputs: outputs[jobId] ?? {} },
    ]),
  );
}

test("classifyCiRoute distinguishes normal PRs, same-repo auto-release PRs, pushes to main, and workflow_dispatch", () => {
  const base = { eventName: "pull_request", repository: "BuddyLabsCo/pin-glide-mac" };
  assert.deepEqual(classifyCiRoute(base), { route: "normal_pr", label: "Normal PR" });
  assert.deepEqual(
    classifyCiRoute({ ...base, headRepo: "BuddyLabsCo/pin-glide-mac", headRef: "auto-release", baseRef: "main" }),
    { route: "auto_release_pr", label: "Release Proposal PR (auto-release -> main)" },
  );
  assert.equal(
    isAutoReleasePullRequest({
      eventName: "pull_request",
      repository: "BuddyLabsCo/pin-glide-mac",
      headRepo: "fork/pin-glide-mac",
      headRef: "auto-release",
      baseRef: "main",
    }),
    false,
  );
  assert.deepEqual(classifyCiRoute({ eventName: "push", ref: "refs/heads/main" }), {
    route: "push_main",
    label: "Push to main",
  });
  assert.deepEqual(classifyCiRoute({ eventName: "workflow_dispatch" }), {
    route: "workflow_dispatch",
    label: "Manual workflow_dispatch",
  });
  assert.throws(() => classifyCiRoute({ eventName: "pull_request" }), /Missing CI_REPOSITORY/);
  assert.throws(() => classifyCiRoute({ eventName: "push", ref: "refs/heads/feature" }), /refs\/heads\/main/);
  assert.throws(() => classifyCiRoute({ eventName: "schedule" }), /Unsupported CI event/);
});

test("expectedJobResults encodes the three-tier route matrix", () => {
  assert.deepEqual(expectedJobResults({ route: "normal_pr", macosRequired: false }), {
    fast_checks: "success",
    macos: "skipped",
    macos_15: "skipped",
  });
  assert.deepEqual(expectedJobResults({ route: "normal_pr", macosRequired: true }), {
    fast_checks: "success",
    macos: "success",
    macos_15: "skipped",
  });
  assert.deepEqual(expectedJobResults({ route: "auto_release_pr", macosRequired: null }), {
    fast_checks: "success",
    macos: "success",
    macos_15: "success",
  });
  assert.deepEqual(expectedJobResults({ route: "push_main", macosRequired: null }), {
    fast_checks: "success",
    macos: "success",
    macos_15: "skipped",
  });
  assert.deepEqual(expectedJobResults({ route: "workflow_dispatch", macosRequired: null }), {
    fast_checks: "success",
    macos: "success",
    macos_15: "success",
  });
});

test("normal PRs accept docs-only and macOS-affecting routes", () => {
  const docs = classifyChanges(["docs/development.md"]);
  assert.equal(docs.macos, false);
  const docsVerdict = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    jobs: makeNeeds(
      { fast_checks: "success", macos: "skipped", macos_15: "skipped" },
      { fast_checks: { macos: String(docs.macos) } },
    ),
  });
  assert.equal(docsVerdict.ok, true, docsVerdict.errors.join("\n"));
  assert.equal(docsVerdict.macosRequired, false);

  const code = classifyChanges(["PinGlide/App/main.swift"]);
  assert.equal(code.macos, true);
  const codeVerdict = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    jobs: makeNeeds(
      { fast_checks: "success", macos: "success", macos_15: "skipped" },
      { fast_checks: { macos: String(code.macos) } },
    ),
  });
  assert.equal(codeVerdict.ok, true, codeVerdict.errors.join("\n"));
  assert.equal(codeVerdict.macosRequired, true);
});

test("missing classification output or unexpected job failures are rejected", () => {
  const missingOutput = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    jobs: makeNeeds({ fast_checks: "success", macos: "success", macos_15: "skipped" }),
  });
  assert.equal(missingOutput.ok, false);
  assert.ok(missingOutput.errors.some((line) => line.includes('Missing "macos"')));

  const failedMacOS = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    jobs: makeNeeds(
      { fast_checks: "success", macos: "failure", macos_15: "skipped" },
      { fast_checks: { macos: "true" } },
    ),
  });
  assert.equal(failedMacOS.ok, false);
  assert.ok(failedMacOS.errors.some((line) => line.includes('macOS (macos) expected "success"')));
});

test("auto-release PRs require macOS and macOS 15; pushes require macOS 15 skipped", () => {
  const autoRelease = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    headRepo: "BuddyLabsCo/pin-glide-mac",
    headRef: "auto-release",
    baseRef: "main",
    jobs: makeNeeds(
      { fast_checks: "success", macos: "success", macos_15: "success" },
      { fast_checks: { macos: "false" } },
    ),
  });
  assert.equal(autoRelease.ok, true, autoRelease.errors.join("\n"));
  assert.equal(autoRelease.route, "auto_release_pr");

  const autoReleaseSkipped = evaluateCiGate({
    eventName: "pull_request",
    repository: "BuddyLabsCo/pin-glide-mac",
    headRepo: "BuddyLabsCo/pin-glide-mac",
    headRef: "auto-release",
    baseRef: "main",
    jobs: makeNeeds({ fast_checks: "success", macos: "success", macos_15: "skipped" }),
  });
  assert.equal(autoReleaseSkipped.ok, false);

  const push = evaluateCiGate({
    eventName: "push",
    ref: "refs/heads/main",
    jobs: makeNeeds({ fast_checks: "success", macos: "success", macos_15: "skipped" }),
  });
  assert.equal(push.ok, true, push.errors.join("\n"));

  const dispatch = evaluateCiGate({
    eventName: "workflow_dispatch",
    jobs: makeNeeds({ fast_checks: "success", macos: "success", macos_15: "success" }),
  });
  assert.equal(dispatch.ok, true, dispatch.errors.join("\n"));

  const badDispatch = evaluateCiGate({
    eventName: "workflow_dispatch",
    jobs: makeNeeds({ fast_checks: "success", macos: "success", macos_15: "skipped" }),
  });
  assert.equal(badDispatch.ok, false);
});

test("parseNeedsJobs parses JSON strings and job outputs", () => {
  const parsed = parseNeedsJobs(
    JSON.stringify({ fast_checks: { result: "success", outputs: { macos: "true" } }, macos: { result: "success" } }),
  );
  assert.equal(parsed.results.fast_checks, "success");
  assert.equal(parsed.results.macos, "success");
  assert.equal(parsed.macosOutput, "true");
  assert.throws(() => parseNeedsJobs(""), /Missing CI_JOBS_JSON/);
  assert.throws(() => parseNeedsJobs("{bad"), /Invalid CI_JOBS_JSON/);
  assert.equal(CI_JOBS.length, 3);
});
