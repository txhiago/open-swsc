# ADR-0002: SwiftPM Single Source of Truth with Scripted `.app` Bundle Packaging

- **Status:** Accepted
- **Date:** 2026-12-12
- **Deciders:** Maintainer (`txhiago`), Lead Architect (`swsc-lead-architect`)
- **Related Issues:** `#12`, `#17`, `#18`

## Context

`open-swsc` currently uses a zero-dependency Swift Package (`Package.swift`, Swift 6 language mode, macOS 14+). Moving into Stages 4–6 introduces a native SwiftUI Menu Bar app (`OpenSWSC`). On macOS, a Menu Bar utility requires a real `.app` bundle rather than a bare CLI binary for several OS features:

- `LSUIElement = true` in `Info.plist` (Menu Bar agent app without a permanent Dock icon).
- Stable macOS TCC privacy identity for **Input Monitoring** and **Accessibility** (which bind to the bundle identifier and code signature).
- Native Launch at Login via `SMAppService.mainApp`.
- Application icon (`AppIcon.icns`) and distributable `.dmg`/`.zip` releases.

We evaluated three packaging approaches:

1. **SwiftPM single source of truth + `.app` bundle script (`scripts/bundle-app.sh`)**: Keep every library, CLI, app executable, and test target in `Package.swift`; assemble `OpenSWSC.app` from the SwiftPM build product with checked-in `Packaging/OpenSWSC/Info.plist` and ad-hoc or Developer ID `codesign`.
2. **XcodeGen (`project.yml`)**: Generate an `.xcodeproj` on demand, requiring contributors and CI/agents to install an external tool (`xcodegen`).
3. **Committed `.xcodeproj`**: Maintain a traditional Xcode project alongside `Package.swift`, risking frequent `.pbxproj` merge conflicts across parallel branches and drifting from CLI builds.

## Decision

Adopt **Option 1: SwiftPM as the single source of truth paired with a lightweight packaging script (`scripts/bundle-app.sh`)**.

- All targets (`SWSCKit`, `SWSCRuntime`, `swsc-probe`, `OpenSWSC`, `SWSCKitTests`, `SWSCRuntimeTests`) are declared exclusively in `Package.swift` with zero external dependencies.
- Bundle metadata and assets live in `Packaging/OpenSWSC/` (`Info.plist`, `AppIcon.icns`, optional entitlements).
- `scripts/bundle-app.sh` invokes `swift build`, assembles `.build/OpenSWSC.app/Contents/{MacOS,Resources,Info.plist}`, and applies `codesign` (ad-hoc `--sign -` by default, or an optional signing identity via `SWSC_CODESIGN_IDENTITY` — such as a local self-signed Keychain development certificate for stable macOS TCC grants across rebuilds, or a Developer ID identity for releases).
- `scripts/release.sh` (Stage 6.3) wraps `scripts/bundle-app.sh` to build release/universal binaries, `.dmg`/`.zip` archives, and SHA-256 checksums, with optional `notarytool` notarization.
- No `.xcodeproj` files are committed to the repository.

## Consequences

### Positive
- Every builder and reviewer agent can build and test the entire repository using plain `swift build` and `swift test` with zero external toolchain dependencies.
- Eliminates `.pbxproj` merge conflicts across parallel feature branches and git worktrees.
- Still opens cleanly in Xcode (`open Package.swift`) for interactive debugging or SwiftUI inspection when desired.
- Produces a genuine signed `OpenSWSC.app` bundle suitable for TCC permissions, `LSUIElement`, `SMAppService`, and notarized releases.

### Negative / Mitigations
- Developers launching `OpenSWSC` directly via `swift run OpenSWSC` will not have an `.app` bundle context (so `SMAppService` and `LSUIElement` behave differently than in the bundled app).
- macOS TCC binds ad-hoc signed binaries (`codesign --sign -`) by CDHash, which changes on every rebuild and can require re-granting Input Monitoring or Accessibility during local iteration.
- **Mitigation:** `LoginItemManager` gracefully detects unbundled execution; `scripts/bundle-app.sh` provides a single fast command (`./scripts/bundle-app.sh && open .build/OpenSWSC.app`) and supports `SWSC_CODESIGN_IDENTITY` so developers can sign local builds with a persistent self-signed Keychain certificate to keep TCC permissions intact across rebuilds.
