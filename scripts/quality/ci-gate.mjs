import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

export const CI_JOBS = [
  { id: "fast_checks", name: "Fast Checks" },
  { id: "macos", name: "macOS" },
  { id: "macos_15", name: "macOS 15" },
];

export const VALID_JOB_RESULTS = new Set(["success", "failure", "cancelled", "skipped"]);

const CI_JOB_BY_ID = new Map(CI_JOBS.map((job) => [job.id, job]));

function trimmedString(value) {
  return typeof value === "string" && value.trim().length > 0 ? value.trim() : "";
}

export function isAutoReleasePullRequest({ eventName, repository, headRepo, headRef, baseRef } = {}) {
  const repo = trimmedString(repository);
  const headRepository = trimmedString(headRepo);
  return (
    eventName === "pull_request" &&
    repo.length > 0 &&
    headRepository === repo &&
    headRef === "auto-release" &&
    baseRef === "main"
  );
}

export function classifyCiRoute({
  eventName,
  repository,
  headRepo,
  headRef,
  baseRef,
  ref,
} = {}) {
  if (eventName === "pull_request") {
    if (!trimmedString(repository)) {
      throw new Error("Missing CI_REPOSITORY for pull_request route classification");
    }
    if (isAutoReleasePullRequest({ eventName, repository, headRepo, headRef, baseRef })) {
      return { route: "auto_release_pr", label: "Release Proposal PR (auto-release -> main)" };
    }
    return { route: "normal_pr", label: "Normal PR" };
  }
  if (eventName === "push") {
    const normalizedRef = trimmedString(ref);
    if (normalizedRef && normalizedRef !== "refs/heads/main") {
      throw new Error(
        `Unsupported push ref "${normalizedRef}" for CI gate (expected refs/heads/main)`,
      );
    }
    return { route: "push_main", label: "Push to main" };
  }
  if (eventName === "workflow_dispatch") {
    return { route: "workflow_dispatch", label: "Manual workflow_dispatch" };
  }
  throw new Error(`Unsupported CI event "${String(eventName ?? "")}"`);
}

export function parseMacOSRequired(raw) {
  if (raw === true || raw === "true") return true;
  if (raw === false || raw === "false") return false;
  if (raw === "" || raw === null || raw === undefined) return null;
  throw new Error(`Invalid macos classification output: ${String(raw)}`);
}

export function expectedJobResults({ route, macosRequired }) {
  if (route === "normal_pr") {
    return {
      fast_checks: "success",
      macos: macosRequired === false ? "skipped" : "success",
      macos_15: "skipped",
    };
  }
  if (route === "auto_release_pr") {
    return {
      fast_checks: "success",
      macos: "success",
      macos_15: "success",
    };
  }
  if (route === "push_main") {
    return {
      fast_checks: "success",
      macos: "success",
      macos_15: "skipped",
    };
  }
  if (route === "workflow_dispatch") {
    return {
      fast_checks: "success",
      macos: "success",
      macos_15: "success",
    };
  }
  throw new Error(`Unsupported CI route: ${String(route)}`);
}

export function parseNeedsJobs(jobsInput) {
  let parsed = jobsInput;
  if (typeof jobsInput === "string") {
    if (!jobsInput.trim()) {
      throw new Error("Missing CI_JOBS_JSON payload");
    }
    try {
      parsed = JSON.parse(jobsInput);
    } catch (error) {
      throw new Error(`Invalid CI_JOBS_JSON payload: ${error.message}`);
    }
  }
  if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
    throw new Error("Expected CI jobs map object");
  }
  const results = {};
  let macosOutput;
  for (const [jobId, entry] of Object.entries(parsed)) {
    if (entry && typeof entry === "object" && !Array.isArray(entry)) {
      results[jobId] = entry.result;
      if (jobId === "fast_checks" && entry.outputs && typeof entry.outputs === "object") {
        macosOutput = entry.outputs.macos;
      }
    } else {
      results[jobId] = undefined;
    }
  }
  return { results, macosOutput };
}

export function evaluateCiGate({
  eventName,
  repository,
  ref,
  headRepo,
  headRef,
  baseRef,
  jobs,
} = {}) {
  const { route, label } = classifyCiRoute({
    eventName,
    repository,
    ref,
    headRepo,
    headRef,
    baseRef,
  });
  const { results: actual, macosOutput } = parseNeedsJobs(jobs);
  const macosRequired = parseMacOSRequired(macosOutput);
  const expected = expectedJobResults({ route, macosRequired });
  const errors = [];

  if (route === "normal_pr" && actual.fast_checks === "success" && macosRequired === null) {
    errors.push('Missing "macos" path-classification output from Fast Checks (fast_checks)');
  }

  for (const job of CI_JOBS) {
    const expectedResult = expected[job.id];
    const actualResult = actual[job.id];
    if (!VALID_JOB_RESULTS.has(actualResult)) {
      errors.push(
        `${job.name} (${job.id}) reported invalid or missing result "${String(actualResult ?? "")}" (expected "${expectedResult}")`,
      );
      continue;
    }
    if (actualResult !== expectedResult) {
      errors.push(`${job.name} (${job.id}) expected "${expectedResult}", got "${actualResult}"`);
    }
  }

  for (const [jobId, actualResult] of Object.entries(actual)) {
    if (CI_JOB_BY_ID.has(jobId)) continue;
    if (actualResult !== "success" && actualResult !== "skipped") {
      errors.push(`Unexpected CI job (${jobId}) ended with "${String(actualResult ?? "")}"`);
    }
  }

  return {
    ok: errors.length === 0,
    route,
    label,
    macosRequired,
    expected,
    actual,
    errors,
  };
}

export function evaluateCiGateFromEnv(env = process.env) {
  return evaluateCiGate({
    eventName: env.CI_EVENT_NAME,
    repository: env.CI_REPOSITORY,
    ref: env.CI_REF,
    headRepo: env.CI_HEAD_REPO,
    headRef: env.CI_HEAD_REF,
    baseRef: env.CI_BASE_REF,
    jobs: env.CI_JOBS_JSON,
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const result = evaluateCiGateFromEnv(process.env);
    if (!result.ok) {
      console.error(
        `CI gate failed for ${result.label} (${result.route}):\n${result.errors.map((e) => `- ${e}`).join("\n")}`,
      );
      process.exitCode = 1;
    } else {
      const summary = CI_JOBS.map((job) => `${job.id}=${result.actual[job.id]}`).join(", ");
      console.log(`CI gate passed for ${result.label} (${result.route}): ${summary}`);
    }
  } catch (error) {
    console.error(`CI gate error: ${error.message}`);
    process.exitCode = 1;
  }
}
