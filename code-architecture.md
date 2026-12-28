# Code architecture

This document defines the macOS Receiver (`pin-glide-mac`) workspace layout, Host boundaries, persistent state, Core FFI release consumption, quality gates, CI routing, and GitHub Immutable Release pipeline.

Core domain definitions (`Receiver`, `Sender`, `Pairing`, `Provisional Pairing`, `Enrollment`, `Receiver Recovery`, `Service`, `Delivery`, `Original`, `Receipt`, `Latest OTP`, `Unlock Candidate`, `AI Extraction`, `Core FFI Artifact`, `Swift Bindings Archive`, and `Release Manifest`) live in [`BuddyLabsCo/pin-glide-receiver-core`'s `GLOSSARY.md`][core-glossary] and are not duplicated here.

Authoritative design decisions originate from [`BuddyLabsCo/pin-glide-windows#143`][map]: [host stack research (#148)][research], [stack and Core integration (#149)][stack], [functional parity and UX (#150)][ux], [platform integration (#151)][platform], [build, testing, and distribution (#152)][dist], [approved UI prototype (#153)][ui-decision] ([`prototype/mac-ui` branch reference][ui-prototype]), and [local development setup (#154)][dev-env]. Note that [#153][ui-decision] supersedes [#150][ux] by removing all delivery-readiness UI indicators from the Main window titlebar and Menu Bar.

## 1. Runtime shape

`Pin Glide.app` runs as one Apple Silicon (`arm64`) process per macOS user, targeting macOS 14.0+ in Swift 6 strict concurrency mode (`SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`) with progressive Liquid Glass behind `#available(macOS 26, *)` and native Vibrancy/Material fallbacks on macOS 14 and 15.

AppKit owns `NSApplicationDelegate`, dynamic `.accessory` / `.regular` activation policy (`LSUIElement = YES`), `NSStatusItem`, non-activating floating `NSPanel` SMS popups, and click-through display identification overlays. SwiftUI renders standard window views and SMS card layouts.

During `applicationDidFinishLaunching`, the app acquires a non-blocking `flock` single-instance lock, pre-warms any existing Key Encryption Key (KEK) from the File-based Login Keychain into zeroizable memory, starts one `Core` instance through `ReceiverCoreClient`, reconciles initial screen lock state (starting fail-closed), invokes `startReceiver`, registers the Menu Bar item, and either opens the Main window or stays resident in the Menu Bar on silent login launch (`kAELaunchedAsLogInItem` or `--startup`). `EventWaker.wake()` schedules edge-triggered `@MainActor` draining guarded by `os.OSAllocatedUnfairLock` without re-entering Core. `applicationWillTerminate` stops UI command acceptance, tears down observers/hotkeys/panels, releases the App Nap activity token, and invokes synchronous `Core.stop()` on the main thread.

When running under Xcode test hosting (`XCTestConfigurationFilePath` present in the process environment), `main.swift` boots a no-op `TestingAppDelegate` and bypasses live `Core`, `NSStatusItem`, single-instance locking, global hotkeys, and `NWPathMonitor`.

## 2. Repository layout

```text
core.lock.json              # Pinned BuddyLabsCo/pin-glide-receiver-core release and hashes
.core/                      # Gitignored hydrated ReceiverCoreFFI local Swift Package
project.yml                 # Declarative XcodeGen specification (PinGlide.xcodeproj gitignored)
.swift-format               # Swift 6 built-in formatter rules
.swiftlint.yml              # SwiftLint strict complexity and safety rules
Config/
├── Version.xcconfig        # Single version source (MARKETING_VERSION / CURRENT_PROJECT_VERSION)
├── Base.xcconfig           # arm64, macOS 14.0, Swift 6 strict concurrency, optional Local.xcconfig
├── Debug.xcconfig          # com.buddylabs.pinglide.dev and isolated Pin Glide Dev paths
├── Release.xcconfig        # com.buddylabs.pinglide production identity and Hardened Runtime
└── Local.xcconfig.example  # Template for gitignored Config/Local.xcconfig
PinGlide/
├── App/                    # main.swift, AppDelegate, activation policy, startup and quit wiring
├── Core/                   # Sole production layer importing ReceiverCoreFFI; Swift domain mirrors
├── Platform/               # MenuBar, Keychain, LoginItem, HotKey, PopupPanel, Displays, Session, Connectivity, Clipboard, SingleInstance
├── Storage/                # Atomic versioned Host settings.json and Application Support paths
├── UI/                     # SwiftUI views, @Observable view models, progressive materials
└── Resources/              # Assets.xcassets, Localizable.xcstrings, InfoPlist.xcstrings, Info.plist
Tests/
├── PinGlideTests/          # App-hosted Swift Testing unit/state suites (FakeReceiverCoreClient)
└── PinGlideFFISmokeTests/  # App-hosted real ReceiverCoreFFI.xcframework smoke tests
scripts/
├── core/                   # Zero-dependency Node 24 Core FFI Swift Package sync CLI and tests
├── quality/                # tools.lock.json, install-tools.mjs, select-xcode.mjs, check.mjs, changes.mjs, ci-gate.mjs
└── release/                # Release Proposal automation and tests
packaging/macos/            # build.mjs, verify-package.mjs, production-publication.mjs, README.md
.github/workflows/          # ci.yml, auto-release-pr.yml, development-packaging.yml, production-release.yml
```

Keep every handwritten `.swift` file outside `.core/` within 500 physical lines. Allow zero third-party SwiftPM runtime dependencies; rely exclusively on Apple system frameworks and the local `.core/` (`ReceiverCoreFFI`) package.

## 3. Module boundaries and UI reference

- Only `PinGlide/Core/` (in production code) and `Tests/PinGlideFFISmokeTests/` may write `import ReceiverCoreFFI`. `PinGlide/UI/` and `PinGlide/Platform/` consume `Sendable` Swift domain models, handles, and `ReceiverCoreClient`.
- Canonical UI visuals, dimensions, materials, window behaviors, and bilingual (`en` / `zh-Hans`) copy follow [#153][ui-decision] and the archived interactive prototype in [`BuddyLabsCo/pin-glide-windows` branch `prototype/mac-ui` (`docs/prototypes/mac-ui-prototype/index.html`)][ui-prototype] (`50747d3f8c055847c4664cb752f3e1b51ef00a1e`):
  - Variant A (`Mac Native Calm`) governs all standard windows, Menu Bar (`Open Pin Glide`, `Settings… ⌘,` disabled while `Unregistered`, separator, `Quit Pin Glide ⌘Q` with zero readiness indicators), controls, and display overlays.
  - Fixed-height Main window (`~396 x 504–560 pt`, Welcome `~428–432 x 504–540 pt`, non-resizable, Zoom disabled) pins the header, hero card, and section title above an independently scrollable device list that auto-scrolls expanded inline editors and errors into view.
  - Separate native Settings window (`~484 pt` wide, `General` and `AI Extraction` toolbar tabs) animates height changes smoothly while suppressing transient scrollbars until settled, and renders an unclipped floating Display dropdown capped at 3 visible rows with click-through bottom-left (`48 pt`) display overlays.
  - Variant B (`Liquid Glass Floating`) governs top-right downward-stacking floating SMS `NSPanel` popups (max 5 globally, `22 pt` concentric radius, tinted `13 pt` OTP capsule expanding smoothly downward in place on AI completion, brand-teal `Copy code` pill, hover `×`, click-to-dismiss, strict countdown without hover pause).

## 4. Persistent state and secret protection

- **Release builds** (`com.buddylabs.pinglide`) store files under `~/Library/Application Support/Pin Glide/` (`0700` directory, `0600` Host files) and use Login Keychain service `com.buddylabs.pinglide.kek` (account `receiver-storage-kek`).
- **Local `Debug` builds** (`com.buddylabs.pinglide.dev`) isolate data under `~/Library/Application Support/Pin Glide Dev/` and Login Keychain service `com.buddylabs.pinglide.dev.kek`.
- **Automated tests** always inject temporary directories and an in-memory `SecretProtector`.
- **`settings.json` (Host-owned, `version: 1`)**: Stores `language` (`system` | `chinese` | `english`), `launch_at_login_initialized` (`bool`), arbitrary-precision positive integer `popup_duration_seconds` (default `30`), optional `popup_display` (default `1`), and optional `shortcut` (`key_code` + modifiers). Corrupt or `version > 1` files are never overwritten. Writes stage to a `0600` temp file with `fsync` before atomic `rename`.
- **Core-managed files**: `core-settings.json`, `registration.json` (v1–v6), `registration.pending.json`, `registration.cleanup.json`, and `diagnostics.log` (16 KiB rotation). SMS bodies and OTPs stay strictly in memory and never enter persistent storage or logs; cleanup never mutates the OS clipboard.
- **`SecretProtector`**: Stores one 256-bit KEK in the File-based Login Keychain (`login.keychain-db`, `kSecAttrSynchronizable = false`, no `kSecUseDataProtectionKeychain` or provisioning profile), pre-warmed read-only at startup and wrapping Core secrets in `PGK1` + 12-byte nonce + `CryptoKit` `AES.GCM` ciphertext + 16-byte tag (`PGK1` as AAD). `unprotect` never auto-creates a missing KEK and maps errors to `ReceiverCoreFFI.CoreError`.

## 5. Core FFI release hydration and `PINGLIDE_SERVICE_URL`

`core.lock.json` pins the `BuddyLabsCo/pin-glide-receiver-core` Immutable Release tag, version, commit SHA, `uniffi_version`, `service_contract` pin, `manifest_sha256`, and both macOS assets (`assets.macos_arm64_xcframework` and `assets.swift_bindings`).

`node scripts/core/sync.mjs` hydrates `.core/` as a local Swift Package (`ReceiverCoreFFI`, matching `pin-glide-receiver-core`'s `scripts/ffi/build-apple.mjs --debug` package and product names) with zero network access during `xcodebuild`:

| Command | Behavior |
| --- | --- |
| `node scripts/core/sync.mjs` | Hydrate `.core/` from the verified local cache (`$XDG_CACHE_HOME/pin-glide-dev-cache/receiver-core` or `~/Library/Caches/pin-glide-dev-cache/receiver-core`) or GitHub Release, skipping idempotently when `.sync-state.json` matches `core.lock.json` |
| `node scripts/core/sync.mjs --no-cache` | Bypass local cache reads and writes for clean-room packaging and release builds |
| `node scripts/core/sync.mjs --verify-attestation --no-cache` | Verify GitHub Immutable Release Sigstore attestations (`gh release verify` and `gh release verify-asset` for both macOS assets), `release-manifest.json`, and `SHA256SUMS.txt` |
| `node scripts/core/sync.mjs --update <vX.Y.Z>` | Verify target Immutable Release attestations, manifest, checksums, and `macos_deployment_target <= 14.0`, update `core.lock.json`, and re-hydrate `.core/` |
| `node scripts/core/sync.mjs --local <path>` | Symlink `.core` to `<path>/target/apple-debug-spm` (or `<path>` directly) for Swift-to-Rust LLDB co-debugging without modifying tracked files; rejected by `--check` |
| `node scripts/core/sync.mjs --check` | Offline integrity verification enforced by `scripts/quality/check.mjs` and `packaging/macos/build.mjs` |

Because `ReceiverCoreFFI` is compiled strictly with production default features (HTTPS/WSS-only), `PINGLIDE_SERVICE_URL` accepts HTTPS origins only (`https://host[:port]`, validated by `packaging/macos/build.mjs` via CLI `xcodebuild` injection and by a Run Script build phase inspecting `PinGlideServiceURL`, and never read from process environment variables at runtime).

## 6. Quality gates, CI routing, and distribution

- **Quality gates (`scripts/quality/check.mjs`)**:
  - `source`: `xcrun swift format lint --strict`, pinned `SwiftLint --strict`, and 500-line handwritten `.swift` limit.
  - `boundaries`: `node scripts/core/sync.mjs --check`, `import ReceiverCoreFFI` isolation scan, and zero-third-party-SwiftPM check on `project.yml`.
  - `project`: Pinned `xcodegen` generation and build-setting verification (`ARCHS = arm64`, `MACOSX_DEPLOYMENT_TARGET = 14.0`, `SWIFT_VERSION = 6.0`, `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`).
  - `test`: Node 24 `node --test` suites plus `xcodebuild test` (`PinGlideTests` and `PinGlideFFISmokeTests`) with ad-hoc test signing (`CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO`).
- **CI (`.github/workflows/ci.yml`)**: `Fast Checks` (`ubuntu-24.04`), path-routed `macOS` (`macos-26`, pinned Xcode `26.x` via `select-xcode.mjs`, plus conditional unsigned `.dmg` build and `verify-package.mjs`), `macOS 15` (`macos-15`, Xcode `26.x` runtime regression tests on `auto-release` PRs and `workflow_dispatch`), and `CI` (`ci-gate`, `ubuntu-24.04`) as the single Required Status Check on `main`. Never caches Xcode `DerivedData`.
- **Packaging and Immutable Releases**: Headless `hdiutil` UDIF `.dmg` (`Pin-Glide-arm64.dmg` when all 5 `production` Apple signing/notarization Secrets are configured; `Pin-Glide-arm64-unsigned.dmg` when all 5 are absent, with zero silent fallback) plus `SHA256SUMS.txt`, maintained via `auto-release-pr.yml` (`Config/Version.xcconfig` + `CHANGELOG.md`) and draft-first `production-release.yml` (`production-publication.mjs`).

[core-glossary]: https://github.com/BuddyLabsCo/pin-glide-receiver-core/blob/main/GLOSSARY.md
[map]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/143
[research]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/148#issuecomment-8118850662
[stack]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/149#issuecomment-8122198278
[ux]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/150#issuecomment-8122904685
[platform]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/151#issuecomment-8123820390
[dist]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/152#issuecomment-8124194441
[ui-decision]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/153#issuecomment-8125681400
[ui-prototype]: https://github.com/BuddyLabsCo/pin-glide-windows/tree/prototype/mac-ui/docs/prototypes/mac-ui-prototype
[dev-env]: https://github.com/BuddyLabsCo/pin-glide-windows/issues/154#issuecomment-8143795684
