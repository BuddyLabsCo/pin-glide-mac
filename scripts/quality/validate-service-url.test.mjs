import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

const SCRIPT = fileURLToPath(new URL("./validate-service-url.sh", import.meta.url));

function validate(value, extraEnv = {}) {
  return spawnSync("/bin/sh", [SCRIPT], {
    encoding: "utf8",
    env: { ...process.env, PINGLIDE_SERVICE_URL: value, ...extraEnv },
  });
}

test("empty PinGlideServiceURL is allowed for offline Debug and CI builds", () => {
  const result = validate("");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, "");
});

test("valid HTTPS origins pass", () => {
  for (const value of [
    "https://service.example.com",
    "https://service.example.com/",
    "https://service.example.com:8443",
    "https://service.example.com:8443/",
    "https://127.0.0.1:8443",
    "https://localhost",
    "https://localhost:9443",
    "https://a-b.c1.example.co.uk",
    "https://[::1]",
    "https://[::1]:8443",
    "https://[2001:db8::1]/",
  ]) {
    const result = validate(value);
    assert.equal(result.status, 0, `${value}: ${result.stderr}`);
  }
});

test("malformed, non-HTTPS, non-origin, and xcconfig-truncated values fail with guidance", () => {
  for (const value of [
    "https:",
    "https:/service.example.com",
    "https://",
    "https:///service.example.com",
    "http://service.example.com",
    "ftp://service.example.com",
    "not-a-url",
    "https://user:pass@service.example.com",
    "https://service.example.com/path",
    "https://service.example.com/?x=1",
    "https://service.example.com?x=1",
    "https://service.example.com/#fragment",
    "https://service.example.com#fragment",
    "https://service.example.com/extra/path",
    "https://service.example.com:0",
    "https://service.example.com:65536",
    "https://service.example.com:abc",
    "https://service.example.com:",
    "https://host./",
    "https://-host.example.com",
    "https://host name.example.com",
    "https://999.999.999.999",
    "https://256.0.0.1",
    "https://127.0.0.01",
    "https://[::1",
    "https://[zzz]:8443",
    "https://[]:8443",
    "https://[:::]:8443",
    "https://[1:2:3:4:5:6:7:8::]",
    "https://[1:2:3:4:5:6:7:8:9]",
    "https://[12345::1]",
    "https://[::1]x",
    " https://service.example.com",
    "https://service.example.com\n",
  ]) {
    const result = validate(value);
    assert.notEqual(result.status, 0, value);
    assert.match(result.stderr, /https:\/\$\(\)\//, `${value}: ${result.stderr}`);
  }
});

test("xcconfig-truncated https: error explains the https:/$()/ escape", () => {
  const result = validate("https:");
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /https:\/\$\(\)\//);
  assert.match(result.stderr, /hint:/i);
});

test("build phase verifies Info.plist keeps the PINGLIDE_SERVICE_URL placeholder", () => {
  const directory = mkdtempSync(join(tmpdir(), "pin-glide-plist-"));
  try {
    const validPlist = join(directory, "Valid.plist");
    writeFileSync(
      validPlist,
      "<plist><dict>\n<key>PinGlideServiceURL</key>\n\t<string>$(PINGLIDE_SERVICE_URL)</string>\n</dict></plist>\n",
    );
    const valid = validate("", { PINGLIDE_INFO_PLIST: validPlist });
    assert.equal(valid.status, 0, valid.stderr);

    const literalPlist = join(directory, "Literal.plist");
    writeFileSync(
      literalPlist,
      "<plist><dict>\n<key>PinGlideServiceURL</key>\n\t<string>http://bad.example.com</string>\n</dict></plist>\n",
    );
    const literal = validate("", { PINGLIDE_INFO_PLIST: literalPlist });
    assert.notEqual(literal.status, 0);
    assert.match(literal.stderr, /PinGlideServiceURL must remain/);
    assert.ok(literal.stderr.includes("https:/$()/"));
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});
