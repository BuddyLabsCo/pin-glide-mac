import {
  existsSync,
  lstatSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  rmSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { basename, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import {
  APP_NAME,
  DEFAULT_ROOT,
  EXECUTABLE_NAME,
  defaultRun,
  parseVersionXcconfig,
  validateServiceOrigin,
} from "./build.mjs";
import { requireOptionValue } from "../../scripts/quality/options.mjs";

export const EXPECTED_BUNDLE_ID = "com.buddylabs.pinglide";
export const EXPECTED_MINIMUM_MACOS = "14.0";
export const LOCALIZED_DISPLAY_NAMES = { en: "Pin Glide", "zh-Hans": "鹊信" };
const REQUIRED_INFO_KEYS = [
  "CFBundleIdentifier",
  "CFBundleShortVersionString",
  "CFBundleVersion",
  "LSMinimumSystemVersion",
  "LSUIElement",
  "NSSupportsSuddenTermination",
  "NSSupportsAutomaticTermination",
  "PinGlideServiceURL",
];

const USAGE = `Usage: node packaging/macos/verify-package.mjs --dmg <path> [options]

Options:
  --dmg <path>          Path to Pin-Glide-arm64*.dmg
  --candidate-dir <dir> Read dmg, mode, and version from release-candidate.json
  --mode <mode>         signed | unsigned (inferred from filename when omitted)
  --root <path>         Repository root (default: ${DEFAULT_ROOT})
  --service-url <url>   Expected exact HTTPS PinGlideServiceURL (default: PINGLIDE_SERVICE_URL env)
  -h, --help            Show this help message`;

export function validateInfoPlist(
  info,
  { expectedVersion, expectedServiceUrl = null, allowEmptyServiceUrl = false } = {},
) {
  const violations = [];
  if (!info || typeof info !== "object" || Array.isArray(info)) {
    return ["Info.plist did not parse as a dictionary"];
  }
  for (const key of REQUIRED_INFO_KEYS) {
    if (!Object.hasOwn(info, key)) violations.push(`Info.plist is missing ${key}`);
  }
  if (info.CFBundleIdentifier !== EXPECTED_BUNDLE_ID) {
    violations.push(
      `CFBundleIdentifier must be ${EXPECTED_BUNDLE_ID} (found ${JSON.stringify(info.CFBundleIdentifier ?? null)})`,
    );
  }
  if (!expectedVersion) {
    violations.push("Expected version is missing");
  } else {
    if (info.CFBundleShortVersionString !== expectedVersion) {
      violations.push(
        `CFBundleShortVersionString must match Config/Version.xcconfig ${expectedVersion} (found ${JSON.stringify(info.CFBundleShortVersionString ?? null)})`,
      );
    }
    if (info.CFBundleVersion !== expectedVersion) {
      violations.push(
        `CFBundleVersion must match Config/Version.xcconfig ${expectedVersion} (found ${JSON.stringify(info.CFBundleVersion ?? null)})`,
      );
    }
  }
  if (info.LSMinimumSystemVersion !== EXPECTED_MINIMUM_MACOS) {
    violations.push(
      `LSMinimumSystemVersion must be ${EXPECTED_MINIMUM_MACOS} (found ${JSON.stringify(info.LSMinimumSystemVersion ?? null)})`,
    );
  }
  if (info.LSUIElement !== true) {
    violations.push(`LSUIElement must be true (found ${JSON.stringify(info.LSUIElement ?? null)})`);
  }
  if (info.NSSupportsSuddenTermination !== false) {
    violations.push(
      `NSSupportsSuddenTermination must be false (found ${JSON.stringify(info.NSSupportsSuddenTermination ?? null)})`,
    );
  }
  if (info.NSSupportsAutomaticTermination !== false) {
    violations.push(
      `NSSupportsAutomaticTermination must be false (found ${JSON.stringify(info.NSSupportsAutomaticTermination ?? null)})`,
    );
  }
  const serviceUrl = info.PinGlideServiceURL;
  if (typeof serviceUrl !== "string" || serviceUrl.length === 0) {
    if (!allowEmptyServiceUrl) {
      violations.push("PinGlideServiceURL must be a non-empty HTTPS origin");
    }
  } else {
    try {
      const normalized = validateServiceOrigin(serviceUrl);
      if (normalized !== serviceUrl) {
        violations.push(
          `PinGlideServiceURL must be an exact normalized HTTPS origin (found '${serviceUrl}', expected '${normalized}')`,
        );
      }
      if (expectedServiceUrl && normalized !== validateServiceOrigin(expectedServiceUrl)) {
        violations.push(
          `PinGlideServiceURL must exactly match ${expectedServiceUrl} (found '${serviceUrl}')`,
        );
      }
    } catch (error) {
      violations.push(`PinGlideServiceURL is invalid: ${error.message}`);
    }
  }
  return violations;
}

export function validateLocalizedDisplayNames(localized) {
  const violations = [];
  for (const [locale, expected] of Object.entries(LOCALIZED_DISPLAY_NAMES)) {
    const value = localized?.[locale]?.CFBundleDisplayName;
    if (value !== expected) {
      violations.push(
        `Compiled ${locale} CFBundleDisplayName must be '${expected}' (found ${JSON.stringify(value ?? null)})`,
      );
    }
  }
  return violations;
}

export function validateArchs(output) {
  const archs = String(output ?? "").trim().split(/\s+/).filter(Boolean);
  if (JSON.stringify(archs) !== JSON.stringify(["arm64"])) {
    return [`Mach-O architectures must be strictly arm64 (found ${JSON.stringify(output ?? "")})`];
  }
  return [];
}

export function validateMinos(output) {
  if (!/\bminos\s+14\.0\b/.test(String(output ?? ""))) {
    return [`Mach-O must declare minos 14.0 (found ${JSON.stringify(output ?? "")})`];
  }
  return [];
}

export function validateDylibDependencies(output) {
  const lines = String(output ?? "")
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);
  const dependencies = [];
  const violations = [];
  for (const line of lines) {
    if (line.endsWith(":") || line.startsWith("Shared libraries")) continue;
    const match = /^(.+?)\s+\(compatibility version [^)]*\)$/.exec(line);
    if (!match) {
      violations.push(`Unparseable Mach-O dependency line '${line}'`);
      continue;
    }
    dependencies.push(match[1].trim());
  }
  if (dependencies.length === 0 && violations.length === 0) {
    return ["Mach-O dependency list was empty or unparseable"];
  }
  for (const dependency of dependencies) {
    const allowed = dependency.startsWith("/System/Library/") || dependency.startsWith("/usr/lib/");
    if (!allowed || dependency.includes("ReceiverCoreFFI")) {
      violations.push(
        `Mach-O must have zero non-system dylibs (found '${dependency}'); ReceiverCoreFFI must be statically linked`,
      );
    }
  }
  return violations;
}

export function inferModeFromFilename(dmgPath) {
  return basename(dmgPath).includes("-unsigned") ? "unsigned" : "signed";
}

function plistToJson(plistPath, run) {
  const output = run("plutil", ["-convert", "json", "-o", "-", plistPath], { capture: true });
  return JSON.parse(output);
}

function verifyLocalizedResources({ resourcesDir, run, fsOps }) {
  const violations = [];
  const localized = {};
  for (const locale of Object.keys(LOCALIZED_DISPLAY_NAMES)) {
    const stringsPath = join(resourcesDir, `${locale}.lproj`, "InfoPlist.strings");
    if (!fsOps.existsSync(stringsPath)) {
      violations.push(`Compiled ${locale} InfoPlist.strings is missing at ${stringsPath}`);
      continue;
    }
    try {
      localized[locale] = plistToJson(stringsPath, run);
    } catch (error) {
      violations.push(`Compiled ${locale} InfoPlist.strings could not be decoded: ${error.message}`);
    }
  }
  violations.push(...validateLocalizedDisplayNames(localized));
  return { localized, violations };
}

export function verifyMountedPackage({
  mountPoint,
  mode,
  expectedVersion,
  expectedServiceUrl = null,
  run = defaultRun,
  fsOps = { existsSync, lstatSync, readlinkSync },
} = {}) {
  const violations = [];
  const appPath = join(mountPoint, APP_NAME);
  const applicationsLink = join(mountPoint, "Applications");
  if (!fsOps.existsSync(appPath)) {
    violations.push(`${APP_NAME} is missing from the mounted image`);
  }
  let linkStat = null;
  try {
    linkStat = fsOps.lstatSync(applicationsLink);
  } catch {
    violations.push("/Applications symlink is missing from the mounted image");
  }
  if (linkStat) {
    if (!linkStat.isSymbolicLink()) {
      violations.push("/Applications entry must be a symlink");
    } else if (fsOps.readlinkSync(applicationsLink) !== "/Applications") {
      violations.push(
        `/Applications symlink must point to /Applications (found ${fsOps.readlinkSync(applicationsLink)})`,
      );
    }
  }

  const contentsPath = join(appPath, "Contents");
  const infoPath = join(contentsPath, "Info.plist");
  let info = null;
  if (!fsOps.existsSync(infoPath)) {
    violations.push(`Info.plist is missing at ${infoPath}`);
  } else {
    try {
      info = plistToJson(infoPath, run);
      violations.push(
        ...validateInfoPlist(info, { expectedVersion, expectedServiceUrl }),
      );
    } catch (error) {
      violations.push(`Info.plist could not be decoded: ${error.message}`);
    }
  }

  const resourcesDir = join(contentsPath, "Resources");
  const localizedResult = verifyLocalizedResources({ resourcesDir, run, fsOps });
  violations.push(...localizedResult.violations);

  const executablePath = join(contentsPath, "MacOS", EXECUTABLE_NAME);
  if (!fsOps.existsSync(executablePath)) {
    violations.push(`Executable is missing at ${executablePath}`);
  } else {
    const archs = run("lipo", ["-archs", executablePath], { capture: true });
    violations.push(...validateArchs(archs));
    const minos = run("vtool", ["-show-build", executablePath], { capture: true });
    violations.push(...validateMinos(minos));
    const dylibs = run("otool", ["-L", executablePath], { capture: true });
    violations.push(...validateDylibDependencies(dylibs));

    if (mode === "unsigned") {
      run("codesign", ["--verify", "--deep", "--strict", appPath], { capture: true });
      const details = run("codesign", ["-dv", "--verbose=4", appPath], {
        capture: true,
        includeStderr: true,
      });
      if (!String(details).includes("Signature=adhoc")) {
        violations.push("Unsigned package must be ad-hoc signed (codesign Signature=adhoc)");
      }
    } else if (mode === "signed") {
      run("codesign", ["--verify", "--deep", "--strict", "--verbose=2", appPath], { capture: true });
      run("syspolicy_check", ["distribution", appPath], { capture: true });
      run("spctl", ["--assess", "--type", "execute", "--verbose=4", appPath], { capture: true });
    } else {
      violations.push(`Unknown verification mode '${mode}' (expected signed or unsigned)`);
    }
  }

  if (violations.length > 0) {
    throw new Error(
      `Package verification failed (${violations.length} violation(s)):\n${violations.map((line) => `- ${line}`).join("\n")}`,
    );
  }
  return { appPath, info, localizedDisplayNames: localizedResult.localized };
}

export function verifyDmg({
  dmgPath,
  mode = null,
  rootDir = DEFAULT_ROOT,
  expectedVersion = null,
  expectedServiceUrl = null,
  run = defaultRun,
  tmpBase = tmpdir(),
  env = process.env,
} = {}) {
  const resolvedDmg = resolve(dmgPath);
  if (!existsSync(resolvedDmg)) {
    throw new Error(`DMG was not found at ${resolvedDmg}`);
  }
  const resolvedMode = mode ?? inferModeFromFilename(resolvedDmg);
  if (!["signed", "unsigned"].includes(resolvedMode)) {
    throw new Error(`Invalid verification mode '${resolvedMode}' (expected signed or unsigned)`);
  }
  const version =
    expectedVersion ??
    parseVersionXcconfig(readFileSync(join(rootDir, "Config", "Version.xcconfig"), "utf8"));
  const serviceUrl =
    expectedServiceUrl ??
    (env.PINGLIDE_SERVICE_URL ? env.PINGLIDE_SERVICE_URL : null);
  if (serviceUrl) validateServiceOrigin(serviceUrl);

  run("hdiutil", ["verify", resolvedDmg], { capture: true });
  if (resolvedMode === "signed") {
    run("xcrun", ["stapler", "validate", resolvedDmg], { capture: true });
  }
  const mountPoint = mkdtempSync(join(tmpBase, "pin-glide-verify-"));
  let attached = false;
  try {
    run(
      "hdiutil",
      [
        "attach",
        "-readonly",
        "-nobrowse",
        "-noautoopen",
        "-mountpoint",
        mountPoint,
        resolvedDmg,
      ],
      { capture: true },
    );
    attached = true;
    return verifyMountedPackage({
      mountPoint,
      mode: resolvedMode,
      expectedVersion: version,
      expectedServiceUrl: serviceUrl,
      run,
    });
  } finally {
    if (attached) {
      try {
        run("hdiutil", ["detach", mountPoint], { capture: true });
      } catch {
        try {
          run("hdiutil", ["detach", "-force", mountPoint], { capture: true });
        } catch {
          // Mount cleanup is best-effort after verification.
        }
      }
    }
    rmSync(mountPoint, { recursive: true, force: true });
  }
}

export function parseCliArgs(argv) {
  const parsed = {
    dmgPath: null,
    candidateDir: null,
    mode: null,
    rootDir: DEFAULT_ROOT,
    expectedServiceUrl: null,
    help: false,
  };
  for (let index = 0; index < argv.length; index += 1) {
    const arg = argv[index];
    if (arg === "--dmg") {
      parsed.dmgPath = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--candidate-dir") {
      parsed.candidateDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--mode") {
      parsed.mode = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "--root") {
      parsed.rootDir = resolve(requireOptionValue(argv, index, arg));
      index += 1;
    } else if (arg === "--service-url") {
      parsed.expectedServiceUrl = requireOptionValue(argv, index, arg);
      index += 1;
    } else if (arg === "-h" || arg === "--help") {
      parsed.help = true;
    } else {
      throw new Error(`Unknown option: ${arg}\n${USAGE}`);
    }
  }
  return parsed;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  try {
    const args = parseCliArgs(process.argv.slice(2));
    if (args.help) {
      console.log(USAGE);
    } else {
      let { dmgPath, mode } = args;
      let expectedVersion = null;
      if (args.candidateDir) {
        const candidate = JSON.parse(
          readFileSync(join(args.candidateDir, "release-candidate.json"), "utf8"),
        );
        const configVersion = parseVersionXcconfig(
          readFileSync(join(args.rootDir, "Config", "Version.xcconfig"), "utf8"),
        );
        if (candidate.version !== configVersion) {
          throw new Error(
            `release-candidate.json version ${candidate.version} does not match Config/Version.xcconfig ${configVersion}.`,
          );
        }
        dmgPath ??= join(args.candidateDir, candidate.dmg.filename);
        mode ??= candidate.signing_mode;
        expectedVersion = configVersion;
      }
      if (!dmgPath) throw new Error(`Missing required --dmg or --candidate-dir option\n${USAGE}`);
      const result = verifyDmg({
        dmgPath,
        mode,
        rootDir: args.rootDir,
        expectedVersion,
        expectedServiceUrl: args.expectedServiceUrl,
      });
      console.log(
        `Verified ${dmgPath} (v${result.info.CFBundleShortVersionString}, Pin Glide / 鹊信).`,
      );
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
