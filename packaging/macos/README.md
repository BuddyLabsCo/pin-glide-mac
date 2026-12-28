# macOS packaging and release pipeline

User-facing installation, Gatekeeper, Keychain upgrade, and reset instructions live in [docs/distribution.md](../../docs/distribution.md).

## Components

- `build.mjs` — headless deterministic UDIF `.dmg` builder with strict HTTPS `PINGLIDE_SERVICE_URL` validation, atomic `signed` / `unsigned` policy, temporary Keychain signing, notarization, stapling, and `SHA256SUMS.txt`.
- `verify-package.mjs` — automated verifier for the mounted image, `Info.plist`, compiled `en`/`zh-Hans` display names, `arm64` / `minos 14.0` / static-FFI Mach-O checks, and mode-specific signature gates.
- `production-publication.mjs` — production configuration checks, environment-scope enforcement, draft-first GitHub Immutable Release state machine, rerun recovery, and asset digest verification.
- `scripts/release/propose-release.mjs` — Release Proposal maintenance (`auto-release -> main`).

## `PINGLIDE_SERVICE_URL`

`PINGLIDE_SERVICE_URL` must be a non-empty HTTPS origin (`https://host[:port]`). `http://`, userinfo, query strings, fragments, non-root paths, whitespace, and xcconfig-truncated `https:` values are rejected before `xcodebuild` runs. The normalized origin is passed as an `xcodebuild` CLI build setting (`PINGLIDE_SERVICE_URL=...`) so `.xcconfig` `//` comment parsing cannot truncate it. `node scripts/core/sync.mjs --check` runs before every package build, and a `--local` symlinked `.core/` is rejected.

## Signing policy

Five optional `production` Environment Secrets drive the all-or-nothing policy:

| Secret | Purpose |
| --- | --- |
| `APPLE_DEVELOPER_ID_CERT_P12_BASE64` | Base64 `.p12` Developer ID Application certificate and key |
| `APPLE_DEVELOPER_ID_CERT_PASSWORD` | `.p12` password |
| `APPLE_NOTARY_KEY_P8_BASE64` | Base64 App Store Connect notary API key `.p8` |
| `APPLE_NOTARY_KEY_ID` | Notary key ID |
| `APPLE_NOTARY_ISSUER_ID` | Notary issuer ID |

- **All 5 present (or local `--signed --identity <Developer ID Application: ...> --keychain-profile <profile>`)**: compiles with `CODE_SIGNING_ALLOWED=NO`, signs `Pin Glide.app` with `codesign --force --options runtime --timestamp`, verifies `--verify --deep --strict`, creates `Pin-Glide-arm64.dmg` with `hdiutil create -fs HFS+ -format UDZO`, signs the DMG, submits with `notarytool submit --wait --timeout 30m`, staples and validates, then removes temporary Keychain/`.p12`/`.p8` files and restores the original Keychain search list in `finally`. In CI, a temporary Keychain is created under a `0700` directory, the `.p12` is imported, `security set-key-partition-list` is configured, and exactly one `Developer ID Application` identity must be found.
- **All 5 absent, or explicit `--unsigned`**: compiles with `CODE_SIGNING_ALLOWED=NO`, applies ad-hoc signing (`codesign --force --sign -`), verifies `Signature=adhoc`, and emits `Pin-Glide-arm64-unsigned.dmg`.
- **Any partial subset**: hard failure with zero fallback; no DMG is produced.
- Local `--signed` uses your existing Keychain identity and `notarytool --keychain-profile` without creating a temporary Keychain. `--signed` and `--unsigned` are mutually exclusive.

Notarization failures fetch `notarytool log` output without printing secret values.

## Local commands

```sh
# Unsigned package
PINGLIDE_SERVICE_URL=https://service.example.com \
  node packaging/macos/build.mjs --unsigned --output-dir target/packaging-output
node packaging/macos/verify-package.mjs \
  --dmg target/packaging-output/Pin-Glide-arm64-unsigned.dmg --mode unsigned

# Validate only the service origin
PINGLIDE_SERVICE_URL=https://service.example.com \
  node packaging/macos/build.mjs --validate-service-url

# Local signed package (Keychain identity + notarytool profile)
PINGLIDE_SERVICE_URL=https://service.example.com \
  node packaging/macos/build.mjs --signed \
    --identity "Developer ID Application: Example (TEAMID)" \
    --keychain-profile pin-glide-notary

# Verify a signed package
node packaging/macos/verify-package.mjs --dmg target/packaging-output/Pin-Glide-arm64.dmg --mode signed
```

`SHA256SUMS.txt` contains exactly `<sha256>  <dmg-filename>\n` (two spaces) so both `shasum -a 256 -c` and `sha256sum -c` accept it.

## Workflows

- **`.github/workflows/ci.yml`**: the `macOS` job builds and verifies the unsigned Release DMG with `PINGLIDE_SERVICE_URL=https://service.example.com` when `packaging/macos/**` (excluding `*.md`), `Config/**`, `PinGlide/Resources/**`, `scripts/core/**`, `scripts/quality/**`, `core.lock.json`, `project.yml`, `.github/actions/**`, or the CI/packaging workflows change, and on `auto-release` PRs, pushes to `main`, and `workflow_dispatch`.
- **`.github/workflows/development-packaging.yml`**: manual `workflow_dispatch` preceded by an un-scoped `ubuntu-24.04` job that rejects repo/org-scoped `PINGLIDE_SERVICE_URL` through `vars`/`secrets` expressions. The macOS `development` Environment job validates the HTTPS-only origin, runs `node scripts/core/sync.mjs --no-cache`, builds and verifies `Pin-Glide-arm64-unsigned.dmg`, and uploads it with `SHA256SUMS.txt` as the `development-package` artifact. It never publishes a Release. Install development packages in a separate user account or VM when testing alongside a production install because they share the bundle identifier and Keychain service.
- **`.github/workflows/auto-release-pr.yml`**: on pushes to `main`, uses the `buddylabs-release-bot` GitHub App (`APP_ID` / `APP_PRIVATE_KEY`) to maintain the single open `auto-release -> main` Release Proposal PR titled `chore: propose release vX.Y.Z`. It owns only `Config/Version.xcconfig` and `CHANGELOG.md`, starts at `0.1.0`, bumps patch versions after a release, preserves higher SemVer bumps, validates `--check-version`, and detects races through `git ls-remote`, `gh pr list`, and `git push --force-with-lease`.
- **`.github/workflows/production-release.yml`**: on pushes to `main`, the `ubuntu-24.04` `configuration` job verifies the exact merged same-repo `auto-release -> main` commit and rejects repo/org-scoped `PINGLIDE_SERVICE_URL` or Apple signing/notarization Secrets using un-scoped `vars`/`secrets` expressions. The `macos-26` `package` job runs in the `production` Environment under `concurrency: { group: production-release, queue: max }`. A `prepare` step inside that concurrency lock validates `CHANGELOG.md` and computes the plan from current-run artifacts and existing releases/drafts; it hydrates Core with `node scripts/core/sync.mjs --verify-attestation --no-cache` only when `plan == "build"`, bundles `.dmg` + `SHA256SUMS.txt` + `release-candidate.json` as `production-release-candidate`, and recovers on reruns without rebuilding or re-notarizing when a verified candidate artifact or draft exists.
- **Draft-first Immutable Release**: `production-publication.mjs` creates (or recovers) a draft Release (`draft: true`, never pre-creating `POST /git/refs`), rejects stray tags and incomplete drafts without a candidate, uploads missing assets (replacing 0-byte `starter` placeholders), verifies both assets are `state == "uploaded"` with matching SHA-256 digests, embeds a deterministic `<!-- verified-candidate: ... -->` marker, appends the deterministic Gatekeeper notice linking to this README on `unsigned` releases (pure `CHANGELOG.md` notes plus marker on `signed` releases), and finally atomically `PATCH`es `{ draft: false }`. Published releases are re-verified for tag commit, notes, marker, and asset digests before reporting `already-published`.
