# Development setup

Pin Glide for macOS targets Apple Silicon (`arm64`) with `MACOSX_DEPLOYMENT_TARGET = 14.0` and Swift 6 strict concurrency. The primary development environment is a local Apple Silicon Mac; CI runs the same gates on `macos-26` and `macos-15`.

## Prerequisites

- Apple Silicon Mac with macOS 15.6+ (or macOS 27+ with Xcode 27.x).
- Xcode 26.x or newer, with the macOS platform installed. Xcode 26.x is required in CI (`select-xcode.mjs --strict`); local development prefers 26.x and accepts newer Xcode versions with a notice.
- Node.js 24 LTS (CI pins `24.18.0`).
- An authenticated `gh` CLI (`gh auth login` or `GH_TOKEN`) for release attestation commands (`--verify-attestation` / `--update`). Pinned tool installation downloads archives directly over HTTPS.
- Optional: `rustup` and the `pin-glide-receiver-core` toolchain (`1.99.1`) plus `aarch64-apple-darwin` and `llvm-tools` only for local Swift-to-Rust co-debugging.

## First-time setup

```sh
node scripts/quality/install-tools.mjs
node scripts/core/sync.mjs
node scripts/quality/check.mjs static
```

`install-tools.mjs` downloads SHA-256-pinned XcodeGen and SwiftLint into `target/quality-tools/bin` from `scripts/quality/tools.lock.json`. `sync.mjs` hydrates gitignored `.core/` as an offline local Swift package (`ReceiverCoreFFI`) using `core.lock.json`, caching verified archives under `~/Library/Caches/pin-glide-dev-cache/receiver-core`.

Generate the Xcode project and open it:

```sh
target/quality-tools/bin/xcodegen generate --spec project.yml
open PinGlide.xcodeproj
```

Use `node scripts/quality/select-xcode.mjs` to print the selected `DEVELOPER_DIR` (locally prefers Xcode 26.x; `CI=true` or `--strict` requires 26.x).

## Local signing with `Pin Glide Local Dev`

Debug builds use bundle identifier `com.buddylabs.pinglide.dev` and ad-hoc signing (`-`) by default. For stable Keychain access prompts and `SMAppService` login-item registration across rebuilds, create a local self-signed code signing certificate once:

1. Open **Keychain Access › Certificate Assistant › Create a Certificate…**.
2. Name it `Pin Glide Local Dev`, choose **Self Signed Root**, set **Certificate Type** to **Code Signing**, and create it in the Login keychain.
3. Trust the certificate for code signing (or let the first `codesign` prompt trust it).
4. Copy `Config/Local.xcconfig.example` to gitignored `Config/Local.xcconfig`:

   ```xcconfig
   CODE_SIGN_STYLE[config=Debug] = Manual
   CODE_SIGN_IDENTITY[config=Debug] = Pin Glide Local Dev
   DEVELOPMENT_TEAM[config=Debug] =
   ```

Signing overrides are scoped to `Debug`; `Release` keeps `com.buddylabs.pinglide` with Hardened Runtime and Library Validation enabled, no relaxed entitlements, and no provisioning profile.

## `PINGLIDE_SERVICE_URL`

`PinGlideServiceURL` is baked into `Info.plist` from `PINGLIDE_SERVICE_URL`. Leave it empty for offline UI work and tests. Any non-empty value must be an HTTPS origin (`https://host[:port]`); a Run Script build phase rejects malformed values, non-`https://` URLs, and `http://`, paths, queries, fragments, or userinfo.

In xcconfig files, `//` starts a comment. Escape the scheme separator with `$()`:

```xcconfig
// Config/Local.xcconfig
PINGLIDE_SERVICE_URL = https:/$()/service.example.com
```

The trailing comment after `https:` truncation is caught by the build phase, which reports the `https:/$()/` fix.

## Optional local HTTPS Service with `mkcert`

`ReceiverCoreFFI` is compiled HTTPS/WSS-only; there is no `development-transport` feature. To test against a local `pin-glide-service` (`make dev` on `127.0.0.1:8080`):

```sh
brew install mkcert
mkcert -install
mkcert localhost 127.0.0.1
```

Front the HTTP service with a TLS reverse proxy using the generated certificate (for example Caddy: `reverse_proxy 127.0.0.1:8080` with `tls ./localhost.pem ./localhost-key.pem`), then point `Config/Local.xcconfig` at the HTTPS listener:

```xcconfig
PINGLIDE_SERVICE_URL = https:/$()/localhost:8443
```

`mkcert -install` adds the local root CA to the macOS trust store so `rustls-platform-verifier` accepts the certificate.

## Swift-to-Rust LLDB co-debugging

1. In a local `pin-glide-receiver-core` checkout, build the unstripped Debug package:

   ```sh
   rustup target add aarch64-apple-darwin
   rustup component add llvm-tools
   node scripts/ffi/build-apple.mjs --debug
   ```

   This writes debug DWARF symbols and Swift bindings to `target/apple-debug-spm/`.

2. In `pin-glide-mac`, link that package into `.core` (a POSIX symlink; nothing inside the local checkout is modified):

   ```sh
   node scripts/core/sync.mjs --local /path/to/pin-glide-receiver-core
   target/quality-tools/bin/xcodegen generate --spec project.yml
   ```

   You can pass either the repository root or `target/apple-debug-spm` directly.

3. Run or attach from Xcode; LLDB can step across the Swift/UniFFI boundary into Rust frames.

4. Restore the locked release package with `node scripts/core/sync.mjs`. `node scripts/core/sync.mjs --check` and CI reject an active `--local` symlink.

## Quality gates and local verification

Run one gate or all of them:

```sh
node scripts/quality/check.mjs source     # swift format lint --strict, SwiftLint --strict, 500-line cap
node scripts/quality/check.mjs boundaries # sync --check, import ReceiverCoreFFI isolation, zero third-party SwiftPM
node scripts/quality/check.mjs project    # pinned xcodegen + Debug/Release build-setting validation
node scripts/quality/check.mjs test       # Node 24 node --test suites + hosted xcodebuild test
node scripts/quality/check.mjs static     # fast subset: line cap, import isolation, project.yml SwiftPM check
node scripts/quality/check.mjs all
```

`check.mjs test` runs `PinGlideTests` and `PinGlideFFISmokeTests` with `CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO`. Tests never read or modify `~/Library/Application Support/Pin Glide/`, `Pin Glide Dev/`, or the Login Keychain; they use temporary directories and an in-memory `SecretProtector`. Local Debug runs use `com.buddylabs.pinglide.dev`, `~/Library/Application Support/Pin Glide Dev/`, and Keychain service `com.buddylabs.pinglide.dev.kek`, isolated from production installs.

## Core sync CLI

| Command | Behavior |
| --- | --- |
| `node scripts/core/sync.mjs` | Hydrate `.core/` from the verified cache or GitHub Release, skipping when `.sync-state.json` matches `core.lock.json` |
| `node scripts/core/sync.mjs --no-cache` | Bypass cache reads and writes |
| `node scripts/core/sync.mjs --verify-attestation --no-cache` | Verify GitHub Immutable Release attestations with `gh release verify` / `gh release verify-asset`, `release-manifest.json`, and `SHA256SUMS.txt` |
| `node scripts/core/sync.mjs --update vX.Y.Z` | Verify the target release, require `macos_deployment_target <= 14.0`, update `core.lock.json`, and re-hydrate `.core/` |
| `node scripts/core/sync.mjs --local <path>` | Symlink `.core` to a local debug package |
| `node scripts/core/sync.mjs --check` | Offline verification of `.core/`, `.sync-state.json`, package contents, and deployment target |

## Troubleshooting

- **Xcode selection fails locally**: ensure Xcode 26 or newer is installed under `/Applications` or selected via `xcode-select -p`; Xcode 16.x is not supported.
- **SwiftLint/XcodeGen missing**: run `node scripts/quality/install-tools.mjs`.
- **`.core/` rejected by `--check`**: run `node scripts/core/sync.mjs` to restore the pinned release after `--local`.
- **Ad-hoc Keychain prompts**: create and use the `Pin Glide Local Dev` certificate as described above, or rely on the one-prompt-per-binary ad-hoc behavior.
