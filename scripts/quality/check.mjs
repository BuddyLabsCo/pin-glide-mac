import { spawnSync } from "node:child_process";
import {
  existsSync,
  readdirSync,
  readFileSync,
  rmSync,
} from "node:fs";
import { join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { resolveBinDir } from "./install-tools.mjs";
import { requireOptionValue } from "./options.mjs";

export const DEFAULT_ROOT = fileURLToPath(new URL("../../", import.meta.url));
export const HANDWRITTEN_SWIFT_DIRS = ["PinGlide", "Tests"];
export const MAX_SWIFT_LINES = 500;
export const ALLOWED_FFI_IMPORT_PREFIXES = [
  "PinGlide/Core/",
  "Tests/PinGlideFFISmokeTests/",
];
export const APPROVED_SWIFT_PACKAGE = { name: "ReceiverCoreFFI", path: ".core" };
export const REQUIRED_BUILD_SETTINGS = {
  ARCHS: "arm64",
  MACOSX_DEPLOYMENT_TARGET: "14.0",
  SWIFT_VERSION: "6.0",
  SWIFT_STRICT_CONCURRENCY: "complete",
  SWIFT_TREAT_WARNINGS_AS_ERRORS: "YES",
};
const IGNORED_DIRS = new Set([".core", ".build", "target", "DerivedData", ".git"]);

export function countPhysicalLines(text) {
  if (!text) return 0;
  const normalized = text.replace(/\r\n/g, "\n");
  const lines = normalized.split("\n");
  return normalized.endsWith("\n") ? lines.length - 1 : lines.length;
}

function normalizePosix(relPath) {
  return relPath.split("\\").join("/");
}

function collectFiles(rootDir, relDir, extension) {
  const baseDir = join(rootDir, relDir);
  if (!existsSync(baseDir)) return [];
  const results = [];
  const stack = [baseDir];
  while (stack.length > 0) {
    const current = stack.pop();
    for (const entry of readdirSync(current, { withFileTypes: true })) {
      if (IGNORED_DIRS.has(entry.name)) continue;
      const fullPath = join(current, entry.name);
      if (entry.isDirectory()) {
        if (entry.name.endsWith(".xcodeproj")) continue;
        stack.push(fullPath);
      } else if (entry.isFile() && entry.name.endsWith(extension)) {
        results.push(normalizePosix(relativePosix(rootDir, fullPath)));
      }
    }
  }
  return results.sort();
}

function relativePosix(rootDir, fullPath) {
  const normalizedRoot = normalizePosix(resolve(rootDir));
  const normalizedPath = normalizePosix(resolve(fullPath));
  if (normalizedPath === normalizedRoot) return "";
  const prefix = normalizedRoot.endsWith("/") ? normalizedRoot : `${normalizedRoot}/`;
  return normalizedPath.startsWith(prefix) ? normalizedPath.slice(prefix.length) : normalizedPath;
}

export function collectSwiftFiles(rootDir = DEFAULT_ROOT, dirs = HANDWRITTEN_SWIFT_DIRS) {
  const files = [];
  for (const relDir of dirs) {
    files.push(...collectFiles(rootDir, relDir, ".swift"));
  }
  return [...new Set(files)].sort();
}

export function swiftLineViolations({
  rootDir = DEFAULT_ROOT,
  dirs = HANDWRITTEN_SWIFT_DIRS,
  maxLines = MAX_SWIFT_LINES,
} = {}) {
  const violations = [];
  const files = collectSwiftFiles(rootDir, dirs);
  for (const file of files) {
    const lines = countPhysicalLines(readFileSync(join(rootDir, file), "utf8"));
    if (lines > maxLines) {
      violations.push(`${file}: ${lines} physical lines (limit ${maxLines})`);
    }
  }
  return { ok: violations.length === 0, checkedCount: files.length, violations };
}

export function stripSwiftComments(source) {
  let out = "";
  let index = 0;
  let blockDepth = 0;
  const blank = (ch) => (ch === "\n" ? "\n" : " ");

  const rawStringStart = (position) => {
    if (source[position] !== "#") return null;
    let cursor = position;
    while (source[cursor] === "#") cursor += 1;
    if (source[cursor] !== '"') return null;
    return { hashes: cursor - position, quoteIndex: cursor };
  };

  while (index < source.length) {
    const ch = source[index];
    const next = source[index + 1];
    if (blockDepth > 0) {
      if (ch === "/" && next === "*") {
        blockDepth += 1;
        out += "  ";
        index += 2;
      } else if (ch === "*" && next === "/") {
        blockDepth -= 1;
        out += "  ";
        index += 2;
      } else {
        out += blank(ch);
        index += 1;
      }
      continue;
    }
    if (ch === "/" && next === "/") {
      while (index < source.length && source[index] !== "\n") {
        out += " ";
        index += 1;
      }
      continue;
    }
    if (ch === "/" && next === "*") {
      blockDepth = 1;
      out += "  ";
      index += 2;
      continue;
    }

    const raw = rawStringStart(index);
    if (raw) {
      const delimiter = "#".repeat(raw.hashes);
      const quoteStart = raw.quoteIndex;
      const multiline = source.slice(quoteStart, quoteStart + 3) === '"""';
      const quoteLength = multiline ? 3 : 1;
      const closing = `${multiline ? '"""' : '"'}${delimiter}`;
      out += " ".repeat(quoteStart - index + quoteLength);
      index = quoteStart + quoteLength;
      while (index < source.length) {
        if (source.startsWith(closing, index)) {
          out += " ".repeat(closing.length);
          index += closing.length;
          break;
        }
        out += blank(source[index]);
        index += 1;
      }
      continue;
    }

    if (ch === '"') {
      const multiline = source.slice(index, index + 3) === '"""';
      const closing = multiline ? '"""' : '"';
      out += " ".repeat(closing.length);
      index += closing.length;
      while (index < source.length) {
        if (source[index] === "\\" && index + 1 < source.length) {
          out += blank(source[index]) + blank(source[index + 1]);
          index += 2;
          continue;
        }
        if (source.startsWith(closing, index)) {
          out += " ".repeat(closing.length);
          index += closing.length;
          break;
        }
        out += blank(source[index]);
        index += 1;
      }
      continue;
    }

    out += ch;
    index += 1;
  }
  return out;
}

export function findForbiddenFfiImports(source, fileLabel = "<memory>") {
  const cleaned = stripSwiftComments(source);
  const violations = [];
  const lines = cleaned.split("\n");
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    if (/(?:^|[^A-Za-z0-9_])import\s+(?:(?:typealias|struct|class|enum|protocol|func|var|let)\s+)?ReceiverCoreFFI(?:\.|\b)/.test(line)) {
      violations.push(`${fileLabel}:${index + 1}: import ReceiverCoreFFI is only allowed in PinGlide/Core/ and Tests/PinGlideFFISmokeTests/`);
    }
  }
  return violations;
}

function isAllowedFfiImportPath(filePath) {
  const normalized = normalizePosix(filePath);
  return ALLOWED_FFI_IMPORT_PREFIXES.some((prefix) => normalized.startsWith(prefix));
}

export function ffiImportViolations({ rootDir = DEFAULT_ROOT } = {}) {
  const files = collectSwiftFiles(rootDir);
  const violations = [];
  let checkedCount = 0;
  for (const file of files) {
    if (isAllowedFfiImportPath(file)) continue;
    checkedCount += 1;
    const source = readFileSync(join(rootDir, file), "utf8");
    violations.push(...findForbiddenFfiImports(source, file));
  }
  return { ok: violations.length === 0, checkedCount, violations };
}

function normalizePackagePath(rawPath) {
  return rawPath
    .trim()
    .replace(/^["']/, "")
    .replace(/["']$/, "")
    .replace(/^\.\//, "")
    .replace(/\/$/, "");
}

function parseInlineYamlMapping(text) {
  const fields = {};
  const inner = text
    .trim()
    .replace(/^\{/, "")
    .replace(/\}$/, "")
    .trim();
  if (!inner) return fields;
  const regex = /(["']?)([A-Za-z0-9_.-]+)\1\s*:\s*("[^"]*"|'[^']*'|[^,}]+)/g;
  let match;
  while ((match = regex.exec(inner))) {
    fields[match[2]] = match[3].trim();
  }
  return fields;
}

function parseYamlKeyValue(trimmed) {
  const match = /^(["']?)([A-Za-z0-9_.-]+)\1\s*:\s*(.*)$/.exec(trimmed);
  if (!match) return null;
  return { key: match[2], value: match[3].trim() };
}

export function projectSwiftPMViolations(projectYmlText, fileLabel = "project.yml") {
  const violations = [];
  const lines = projectYmlText.replace(/\r\n/g, "\n").split("\n");
  let inPackages = false;
  let packagesIndent = 0;
  let currentPackage = null;
  let currentPackageIndent = 0;
  const packages = new Map();

  for (const rawLine of lines) {
    const line = rawLine.replace(/\s+#.*$/, "");
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const indent = line.length - line.trimStart().length;

    if (inPackages && indent <= packagesIndent) {
      inPackages = false;
      currentPackage = null;
    }
    if (!inPackages && indent === 0 && /^packages:\s*$/.test(trimmed)) {
      inPackages = true;
      packagesIndent = indent;
      currentPackage = null;
      continue;
    }
    if (inPackages) {
      if (!currentPackage || indent <= currentPackageIndent) {
        const entry = parseYamlKeyValue(trimmed);
        if (!entry) {
          violations.push(`${fileLabel}: malformed package entry "${trimmed}"`);
          continue;
        }
        currentPackage = entry.key;
        currentPackageIndent = indent;
        if (entry.value.startsWith("{")) {
          packages.set(currentPackage, parseInlineYamlMapping(entry.value));
        } else {
          packages.set(currentPackage, entry.value ? { _inline: entry.value } : {});
        }
        continue;
      }
      const field = parseYamlKeyValue(trimmed);
      if (!field) {
        packages.get(currentPackage)._malformed = trimmed;
      } else {
        packages.get(currentPackage)[field.key] = field.value;
      }
      continue;
    }

    const dependencyRegex = /\bpackage:\s*(?:["']([^"']+)["']|([A-Za-z0-9_.-]+))/g;
    let match;
    while ((match = dependencyRegex.exec(trimmed))) {
      const name = match[1] ?? match[2];
      if (name !== APPROVED_SWIFT_PACKAGE.name) {
        violations.push(
          `${fileLabel}: dependency references unapproved SwiftPM package "${name}" (only local ${APPROVED_SWIFT_PACKAGE.name} from ${APPROVED_SWIFT_PACKAGE.path} is allowed)`,
        );
      }
    }
  }

  if (packages.size === 0) {
    violations.push(
      `${fileLabel}: missing packages section declaring local ${APPROVED_SWIFT_PACKAGE.name} at ${APPROVED_SWIFT_PACKAGE.path}`,
    );
    return violations;
  }
  for (const [name, fields] of packages.entries()) {
    if (name !== APPROVED_SWIFT_PACKAGE.name) {
      violations.push(
        `${fileLabel}: unapproved SwiftPM package "${name}" (zero third-party SwiftPM dependencies are allowed)`,
      );
      continue;
    }
    for (const fieldName of Object.keys(fields)) {
      if (fieldName !== "path") {
        violations.push(
          `${fileLabel}: package "${name}" must declare only "path: ${APPROVED_SWIFT_PACKAGE.path}" (found unsupported field "${fieldName}")`,
        );
      }
    }
    const declaredPath = fields.path === undefined ? null : normalizePackagePath(fields.path);
    if (declaredPath !== APPROVED_SWIFT_PACKAGE.path) {
      violations.push(
        `${fileLabel}: package "${name}" must use path ${APPROVED_SWIFT_PACKAGE.path} (found ${fields.path ?? "missing"})`,
      );
    }
  }
  if (!packages.has(APPROVED_SWIFT_PACKAGE.name)) {
    violations.push(
      `${fileLabel}: missing local ${APPROVED_SWIFT_PACKAGE.name} package at ${APPROVED_SWIFT_PACKAGE.path}`,
    );
  }
  return violations;
}

function defaultRun(command, args, options = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd ?? DEFAULT_ROOT,
    env: options.env,
    encoding: "utf8",
    maxBuffer: 128 * 1024 * 1024,
    stdio: options.capture ? ["ignore", "pipe", "pipe"] : "inherit",
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    const detail = options.capture
      ? [result.stderr, result.stdout].filter(Boolean).join("\n").trim()
      : "";
    throw new Error(
      `${command} ${args.join(" ")} failed (${result.signal ?? result.status})${detail ? `: ${detail}` : ""}`,
    );
  }
  return result.stdout ?? "";
}

function enforce(label, violations) {
  if (violations.length > 0) {
    throw new Error(
      `${label} (${violations.length} violation(s)):\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
}

export function runSourceCheck({
  rootDir = DEFAULT_ROOT,
  run = defaultRun,
  binDir = resolveBinDir(),
  xcrun = "xcrun",
} = {}) {
  run(xcrun, [
    "swift",
    "format",
    "lint",
    "--strict",
    "--recursive",
    "--configuration",
    ".swift-format",
    "PinGlide",
    "Tests",
  ], { cwd: rootDir });

  const swiftlintPath = join(binDir, "swiftlint");
  if (!existsSync(swiftlintPath)) {
    throw new Error(
      `Pinned SwiftLint was not found at ${swiftlintPath}. Run "node scripts/quality/install-tools.mjs" first.`,
    );
  }
  run(swiftlintPath, ["lint", "--strict", "--config", ".swiftlint.yml"], { cwd: rootDir });

  const lineResult = swiftLineViolations({ rootDir });
  enforce("Swift line limit check failed", lineResult.violations);
  return {
    checkedSwiftFiles: lineResult.checkedCount,
    maxLines: MAX_SWIFT_LINES,
  };
}

export function runStaticChecks({ rootDir = DEFAULT_ROOT } = {}) {
  const lineResult = swiftLineViolations({ rootDir });
  const importResult = ffiImportViolations({ rootDir });
  const projectPath = join(rootDir, "project.yml");
  const projectViolations = existsSync(projectPath)
    ? projectSwiftPMViolations(readFileSync(projectPath, "utf8"))
    : ["project.yml: missing"];
  enforce("Source static checks failed", [
    ...lineResult.violations,
    ...importResult.violations,
    ...projectViolations,
  ]);
  return {
    checkedSwiftFiles: lineResult.checkedCount,
    checkedImportFiles: importResult.checkedCount,
  };
}

export function runBoundariesCheck({
  rootDir = DEFAULT_ROOT,
  run = defaultRun,
  nodePath = process.execPath,
} = {}) {
  run(nodePath, ["scripts/core/sync.mjs", "--check"], { cwd: rootDir });
  const importResult = ffiImportViolations({ rootDir });
  const projectPath = join(rootDir, "project.yml");
  const projectViolations = existsSync(projectPath)
    ? projectSwiftPMViolations(readFileSync(projectPath, "utf8"))
    : ["project.yml: missing"];
  enforce("Boundary checks failed", [...importResult.violations, ...projectViolations]);
  return {
    checkedSwiftFiles: collectSwiftFiles(rootDir).length,
    checkedImportFiles: importResult.checkedCount,
  };
}

export function parseBuildSettings(output) {
  const settings = {};
  for (const line of output.replace(/\r\n/g, "\n").split("\n")) {
    const match = /^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/.exec(line);
    if (match) {
      settings[match[1]] = match[2].trim();
    }
  }
  return settings;
}

export function validateBuildSettings(settings, { configuration }) {
  const violations = [];
  const archs = (settings.ARCHS ?? "").split(/\s+/).filter(Boolean);
  if (JSON.stringify(archs) !== JSON.stringify(["arm64"])) {
    violations.push(`ARCHS must be arm64 (found ${JSON.stringify(settings.ARCHS ?? "")})`);
  }
  for (const [key, expected] of Object.entries(REQUIRED_BUILD_SETTINGS)) {
    if (key === "ARCHS") continue;
    if (settings[key] !== expected) {
      violations.push(`${key} must be ${expected} (found ${JSON.stringify(settings[key] ?? "")})`);
    }
  }
  if (settings.PRODUCT_NAME !== "Pin Glide") {
    violations.push(`PRODUCT_NAME must be "Pin Glide" (found ${JSON.stringify(settings.PRODUCT_NAME ?? "")})`);
  }
  if (settings.EXECUTABLE_NAME !== "PinGlide") {
    violations.push(
      `EXECUTABLE_NAME must be "PinGlide" (found ${JSON.stringify(settings.EXECUTABLE_NAME ?? "")})`,
    );
  }
  const expectedBundleId =
    configuration === "Release" ? "com.buddylabs.pinglide" : "com.buddylabs.pinglide.dev";
  if (settings.PRODUCT_BUNDLE_IDENTIFIER !== expectedBundleId) {
    violations.push(
      `PRODUCT_BUNDLE_IDENTIFIER for ${configuration} must be ${expectedBundleId} (found ${JSON.stringify(settings.PRODUCT_BUNDLE_IDENTIFIER ?? "")})`,
    );
  }
  if (configuration === "Release") {
    if (settings.ENABLE_HARDENED_RUNTIME !== "YES") {
      violations.push(
        `ENABLE_HARDENED_RUNTIME must be YES for Release (found ${JSON.stringify(settings.ENABLE_HARDENED_RUNTIME ?? "")})`,
      );
    }
    if ((settings.CODE_SIGN_ENTITLEMENTS ?? "").trim() !== "") {
      violations.push("Release must not declare CODE_SIGN_ENTITLEMENTS (zero relaxed entitlements)");
    }
    if ((settings.PROVISIONING_PROFILE_SPECIFIER ?? "").trim() !== "") {
      violations.push("Release must not declare PROVISIONING_PROFILE_SPECIFIER");
    }
    if (settings.CODE_SIGN_INJECT_BASE_ENTITLEMENTS !== "NO") {
      violations.push(
        `CODE_SIGN_INJECT_BASE_ENTITLEMENTS must be NO for Release (found ${JSON.stringify(settings.CODE_SIGN_INJECT_BASE_ENTITLEMENTS ?? "")})`,
      );
    }
  }
  return violations;
}

export function runProjectCheck({
  rootDir = DEFAULT_ROOT,
  run = defaultRun,
  binDir = resolveBinDir(),
  xcodebuild = "xcodebuild",
} = {}) {
  const xcodegenPath = join(binDir, "xcodegen");
  if (!existsSync(xcodegenPath)) {
    throw new Error(
      `Pinned XcodeGen was not found at ${xcodegenPath}. Run "node scripts/quality/install-tools.mjs" first.`,
    );
  }
  run(xcodegenPath, ["generate", "--spec", "project.yml"], { cwd: rootDir });
  const checkedConfigurations = [];
  for (const configuration of ["Debug", "Release"]) {
    const output = run(
      xcodebuild,
      [
        "-project",
        "PinGlide.xcodeproj",
        "-target",
        "PinGlide",
        "-configuration",
        configuration,
        "-showBuildSettings",
      ],
      { cwd: rootDir, capture: true },
    );
    const settings = parseBuildSettings(output);
    const violations = validateBuildSettings(settings, { configuration });
    enforce(`Project build settings check failed for ${configuration}`, violations);
    checkedConfigurations.push(configuration);
  }
  return { checkedConfigurations };
}

export function collectNodeTestFiles(rootDir = DEFAULT_ROOT) {
  const files = [];
  for (const relDir of ["scripts/core", "scripts/quality", "scripts/release", "packaging/macos"]) {
    const dir = join(rootDir, relDir);
    if (!existsSync(dir)) continue;
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      if (entry.isFile() && entry.name.endsWith(".test.mjs")) {
        files.push(`${relDir}/${entry.name}`);
      }
    }
  }
  return files.sort();
}

export const GITHUB_ENV_VARS = [
  "GITHUB_ENV",
  "GITHUB_PATH",
  "GITHUB_OUTPUT",
  "GITHUB_STEP_SUMMARY",
];

export function withoutGithubEnv(env = process.env) {
  const stripped = { ...env };
  for (const key of GITHUB_ENV_VARS) delete stripped[key];
  return stripped;
}

export function runNodeTests({
  rootDir = DEFAULT_ROOT,
  run = defaultRun,
  nodePath = process.execPath,
  env = process.env,
} = {}) {
  const files = collectNodeTestFiles(rootDir);
  if (files.length === 0) {
    throw new Error(
      "No Node test suites were found under scripts/core, scripts/quality, scripts/release, or packaging/macos.",
    );
  }
  run(nodePath, ["--test", ...files], { cwd: rootDir, env: withoutGithubEnv(env) });
  return { testFiles: files.length };
}

export function runXcodeTest({
  rootDir = DEFAULT_ROOT,
  run = defaultRun,
  binDir = resolveBinDir(),
  xcodebuild = "xcodebuild",
  resultBundle = null,
} = {}) {
  const xcodegenPath = join(binDir, "xcodegen");
  if (!existsSync(xcodegenPath)) {
    throw new Error(
      `Pinned XcodeGen was not found at ${xcodegenPath}. Run "node scripts/quality/install-tools.mjs" first.`,
    );
  }
  run(xcodegenPath, ["generate", "--spec", "project.yml"], { cwd: rootDir });
  if (resultBundle) {
    rmSync(resolve(rootDir, resultBundle), { recursive: true, force: true });
  }
  const args = [
    "test",
    "-project",
    "PinGlide.xcodeproj",
    "-scheme",
    "PinGlide",
    "-configuration",
    "Debug",
    "-destination",
    "platform=macOS,arch=arm64",
    "-derivedDataPath",
    "target/DerivedData",
    "CODE_SIGN_IDENTITY=-",
    "CODE_SIGNING_REQUIRED=NO",
  ];
  if (resultBundle) {
    args.push("-resultBundlePath", resultBundle);
  }
  run(xcodebuild, args, { cwd: rootDir });
  return { resultBundle };
}

export function runTestGate(options = {}) {
  const nodeResult = runNodeTests(options);
  runXcodeTest(options);
  return nodeResult;
}

export function runQualityCheck(
  mode = "all",
  {
    rootDir = DEFAULT_ROOT,
    run = defaultRun,
    binDir = resolveBinDir(),
    nodePath = process.execPath,
    xcrun = "xcrun",
    xcodebuild = "xcodebuild",
    resultBundle = null,
  } = {},
) {
  if (mode === "source") {
    return runSourceCheck({ rootDir, run, binDir, xcrun });
  }
  if (mode === "static") {
    return runStaticChecks({ rootDir });
  }
  if (mode === "boundaries") {
    return runBoundariesCheck({ rootDir, run, nodePath });
  }
  if (mode === "project") {
    return runProjectCheck({ rootDir, run, binDir, xcodebuild });
  }
  if (mode === "test") {
    return runTestGate({ rootDir, run, binDir, nodePath, xcodebuild, resultBundle });
  }
  if (mode === "all") {
    const source = runSourceCheck({ rootDir, run, binDir, xcrun });
    const boundaries = runBoundariesCheck({ rootDir, run, nodePath });
    const project = runProjectCheck({ rootDir, run, binDir, xcodebuild });
    const test = runTestGate({ rootDir, run, binDir, nodePath, xcodebuild, resultBundle });
    return { source, boundaries, project, test };
  }
  throw new Error(
    `Unknown quality check: ${mode}. Usage: node scripts/quality/check.mjs <source|static|boundaries|project|test|all>`,
  );
}

export function parseCliArgs(argv, env = process.env) {
  const parsed = {
    mode: "all",
    rootDir: DEFAULT_ROOT,
    binDir: resolveBinDir(env),
    resultBundle: null,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--root") {
      parsed.rootDir = resolve(requireOptionValue(argv, index, "--root"));
      index += 1;
    } else if (arg === "--bin-dir") {
      parsed.binDir = resolve(requireOptionValue(argv, index, "--bin-dir"));
      index += 1;
    } else if (arg === "--result-bundle") {
      parsed.resultBundle = requireOptionValue(argv, index, "--result-bundle");
      index += 1;
    } else if (arg.startsWith("-")) {
      throw new Error(`Unknown option: ${arg}`);
    } else {
      parsed.mode = arg;
    }
  }
  return parsed;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    const result = runQualityCheck(args.mode, {
      rootDir: args.rootDir,
      binDir: args.binDir,
      resultBundle: args.resultBundle,
    });
    if (args.mode === "source") {
      console.log(
        `Source quality checks passed (${result.checkedSwiftFiles} Swift files <= ${result.maxLines} lines).`,
      );
    } else if (args.mode === "static") {
      console.log(
        `Static checks passed (${result.checkedSwiftFiles} Swift files, ${result.checkedImportFiles} import-scanned files).`,
      );
    } else if (args.mode === "boundaries") {
      console.log(
        `Boundary checks passed (${result.checkedSwiftFiles} Swift files, ${result.checkedImportFiles} import-scanned files).`,
      );
    } else if (args.mode === "project") {
      console.log(`Project checks passed for ${result.checkedConfigurations.join("/")}.`);
    } else if (args.mode === "test") {
      console.log(`Test gate passed (${result.testFiles} Node test suites + xcodebuild test).`);
    } else {
      console.log("All quality gates passed (source, boundaries, project, test).");
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
