# Pin Glide for macOS

Native Apple Silicon (`arm64`, macOS 14.0+) Receiver Host for Pin Glide (`鹊信`), built with Swift 6, SwiftUI, and AppKit on top of [`BuddyLabsCo/pin-glide-receiver-core`](https://github.com/BuddyLabsCo/pin-glide-receiver-core).

- **Architecture, FFI bridge, persistence, quality gates, and release pipeline**: [code-architecture.md](code-architecture.md)
- **Local setup, signing, co-debugging, and quality gates**: [docs/development.md](docs/development.md)
- **macOS distribution, Gatekeeper, Keychain upgrades, and local reset**: [docs/distribution.md](docs/distribution.md)
- **Packaging, signing policy, and release automation**: [packaging/macos/README.md](packaging/macos/README.md)
- **Canonical Receiver Core domain glossary**: [`BuddyLabsCo/pin-glide-receiver-core` `GLOSSARY.md`](https://github.com/BuddyLabsCo/pin-glide-receiver-core/blob/main/GLOSSARY.md)
- **Approved macOS UI prototype reference**: [`BuddyLabsCo/pin-glide-windows` branch `prototype/mac-ui` (`docs/prototypes/mac-ui-prototype/`)](https://github.com/BuddyLabsCo/pin-glide-windows/tree/prototype/mac-ui/docs/prototypes/mac-ui-prototype)
- **Design and architecture provenance**: [`BuddyLabsCo/pin-glide-windows#143`](https://github.com/BuddyLabsCo/pin-glide-windows/issues/143)

## Quick start

```sh
node scripts/quality/install-tools.mjs
node scripts/core/sync.mjs
node scripts/quality/check.mjs all
```

See [docs/development.md](docs/development.md) for Xcode setup, local signing, `PINGLIDE_SERVICE_URL`, `mkcert`, and Swift-to-Rust LLDB co-debugging.
