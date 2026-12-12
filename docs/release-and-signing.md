# Release, Code Signing, and Notarization Guide

How to build, sign, package, notarize, and publish **OpenSWSC** (`OpenSWSC.app`) for macOS 14+ using SwiftPM and the repository packaging scripts ([ADR-0002](adr/0002-swiftpm-app-bundle-packaging.md)).

## 1. Prerequisites

- **macOS 14 (Sonoma)** or later.
- **Swift 6 toolchain** (Xcode 16+ or matching Command Line Tools).
- Standard macOS system tools (all preinstalled under `/usr/bin` and `/usr/sbin`): `codesign`, `plutil`, `ditto`, `diskutil`/`hdiutil`, `iconutil`, `shasum`, and `xcrun` (`notarytool` / `stapler` for notarized releases).
- No external Swift packages, Homebrew dependencies, or `.xcodeproj` files are required.

Before cutting a release, verify the offline test suite passes with zero warnings:

```sh
swift build --build-tests
swift test
```

> With Command Line Tools only (no Xcode), pass the Swift Testing macro plugin explicitly if needed:
> `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`

## 2. Local Development Builds (`scripts/bundle-app.sh`)

`scripts/bundle-app.sh` builds the `OpenSWSC` executable with SwiftPM, assembles `OpenSWSC.app` with `Packaging/OpenSWSC/Info.plist` and `Packaging/OpenSWSC/AppIcon.icns`, and signs the bundle:

```sh
# Fast local debug bundle (.build/OpenSWSC.app), ad-hoc signed
./scripts/bundle-app.sh
open .build/OpenSWSC.app

# Local release bundle in a custom directory
./scripts/bundle-app.sh --release --output /tmp/openswsc-out

# Universal (arm64 + x86_64) release bundle with explicit version metadata
./scripts/bundle-app.sh --release --universal --version 1.0.0 --build-number 42
```

### Supported Options & Environment Variables

| Option / Variable | Default | Purpose |
| --- | --- | --- |
| `--debug` / `--release` (`SWSC_CONFIGURATION`) | `debug` | SwiftPM build configuration. |
| `--universal` (`SWSC_UNIVERSAL=1`) | `0` | Build a fat `arm64` + `x86_64` binary. |
| `--version <semver>` (`SWSC_VERSION`) | `Info.plist` | Override `CFBundleShortVersionString`. |
| `--build-number <num>` (`SWSC_BUILD_NUMBER`) | `Info.plist` | Override `CFBundleVersion`. |
| `--hardened-runtime` (`SWSC_HARDENED_RUNTIME=1`) | `0` | Add `--options runtime` (plus `--timestamp` for non-ad-hoc identities). |
| `--output <dir>` (`SWSC_OUTPUT_DIR`) | `.build` | Destination directory receiving `OpenSWSC.app`. |
| `SWSC_BUNDLE_ID` | `io.github.txhiago.open-swsc` | Override `CFBundleIdentifier`. |
| `SWSC_CODESIGN_IDENTITY` | `-` (ad-hoc) | Signing identity passed to `codesign --sign`. |

## 3. Keeping macOS TCC Permissions Stable Across Local Rebuilds

macOS **Input Monitoring** and **Accessibility** grants bind to an app's code signature designated requirement. Ad-hoc signatures (`codesign --sign -`) bind to the binary's CDHash, which changes on every rebuild and can force you to toggle OpenSWSC off and back on in System Settings.

To avoid re-granting permissions while developing locally, create a one-time self-signed code-signing certificate in Keychain Access:

1. Open **Keychain Access** (`login` keychain).
2. Choose **Keychain Access > Certificate Assistant > Create a Certificate...**
3. Enter a memorable name (for example, `OpenSWSC Local Dev`).
4. Set **Identity Type** to **Self Signed Root** and **Certificate Type** to **Code Signing**.
5. Click **Create**, then confirm the certificate appears in your `login` keychain.
6. Sign local builds with that identity:

```sh
export SWSC_CODESIGN_IDENTITY="OpenSWSC Local Dev"
./scripts/bundle-app.sh && open .build/OpenSWSC.app
```

Verify the signature and designated requirement at any time:

```sh
codesign --verify --deep --strict --verbose=2 .build/OpenSWSC.app
codesign -dr - .build/OpenSWSC.app
```

> Do **not** pass `--hardened-runtime` with a self-signed certificate unless you intend to test hardened runtime locally; timestamping (`--timestamp`) is only used for real CA-issued identities and requires Apple's timestamp service.

## 4. Packaging Distributable Archives (`scripts/release.sh`)

`scripts/release.sh` orchestrates a release build, invokes `scripts/bundle-app.sh --release`, creates a `.zip` (via `ditto`, preserving resource forks and signatures) and a compressed read-only `.dmg` (containing `OpenSWSC.app` and an `/Applications` symlink, verified with `hdiutil verify`), and writes a `.sha256` checksum manifest.

### Local / Ad-Hoc Release Packaging

```sh
# Builds release OpenSWSC.app, .dmg, .zip, and .sha256 under dist/
./scripts/release.sh --ad-hoc

# Explicit version, universal binary, and custom output folder
./scripts/release.sh --ad-hoc --universal --version 1.0.0 --output /tmp/openswsc-dist
```

If `--version` is omitted and `HEAD` is on an exact annotated or lightweight tag matching `v*` (such as `v1.0.0`), the script automatically strips the leading `v` and embeds that version into `Info.plist` and artifact filenames. If `--build-number` is omitted, it defaults to the Git commit count on `HEAD`.

### Output Layout

Running `./scripts/release.sh --ad-hoc --version 1.0.0` on Apple Silicon produces:

```text
dist/
├── OpenSWSC.app
├── OpenSWSC-1.0.0-arm64.dmg
├── OpenSWSC-1.0.0-arm64.zip
└── OpenSWSC-1.0.0-arm64.sha256
```

(With `--universal`, the architecture suffix becomes `universal`.)

Verify the artifacts locally:

```sh
codesign --verify --deep --strict --verbose=2 dist/OpenSWSC.app
hdiutil verify dist/OpenSWSC-1.0.0-arm64.dmg
(cd dist && shasum -a 256 -c OpenSWSC-1.0.0-arm64.sha256)
```

## 5. Developer ID Signing and Apple Notarization

Public macOS releases distributed outside the Mac App Store should be signed with a **Developer ID Application** certificate and notarized so Gatekeeper accepts them without warnings.

> **Security rule:** Never hardcode Apple IDs, Team IDs, signing identities, or app-specific passwords in scripts or committed files. Always supply them through Keychain profiles or environment variables.

### One-Time Keychain Setup (Recommended)

1. Install your **Developer ID Application** certificate in your `login` keychain (via Xcode Settings > Accounts or the Apple Developer portal).
2. Find the exact signing identity string:
   ```sh
   security find-identity -v -p codesigning
   ```
3. Store notarization credentials in the macOS Keychain under a named profile:
   ```sh
   xcrun notarytool store-credentials "openswsc-notary" \
     --apple-id "you@example.com" \
     --team-id "YOURTEAMID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```
   (Generate the app-specific password at [account.apple.com](https://account.apple.com).)

### Signed & Notarized Release Command

```sh
SWSC_CODESIGN_IDENTITY="Developer ID Application: Your Name (YOURTEAMID)" \
SWSC_NOTARY_PROFILE="openswsc-notary" \
  ./scripts/release.sh --universal --version 1.0.0 --notarize
```

For CI environments where a Keychain notary profile is unavailable, pass `SWSC_APPLE_ID`, `SWSC_TEAM_ID`, and `SWSC_APPLE_APP_PASSWORD` instead of `SWSC_NOTARY_PROFILE`.

When `--notarize` is enabled, `scripts/release.sh` automatically:

1. Builds `OpenSWSC.app` with `--hardened-runtime` (`--options runtime --timestamp`).
2. Creates a `.zip` and submits it via `xcrun notarytool submit ... --wait`.
3. Staples and validates the notarization ticket on `OpenSWSC.app`, then rebuilds the `.zip` from the stapled app.
4. Builds the `.dmg` from the stapled `OpenSWSC.app`, signs the `.dmg`, notarizes it, and staples + validates the `.dmg`.
5. Computes `.sha256` checksums over the final signed and stapled `.dmg` and `.zip`.

Validate Gatekeeper acceptance on the notarized artifacts:

```sh
spctl --assess --type execute --verbose=4 dist/OpenSWSC.app
spctl --assess --type open --context context:primary-signature --verbose=4 dist/OpenSWSC-1.0.0-universal.dmg
xcrun stapler validate dist/OpenSWSC.app
xcrun stapler validate dist/OpenSWSC-1.0.0-universal.dmg
```

## 6. Regenerating the App Icon

The macOS application icon (`Packaging/OpenSWSC/AppIcon.icns`) is generated deterministically from native macOS vector code in [`scripts/generate-app-icon.swift`](../scripts/generate-app-icon.swift) using `/usr/bin/iconutil`.

If you modify the icon artwork, regenerate the `.icns` file and visually check the preview PNGs:

```sh
swift scripts/generate-app-icon.swift --preview /tmp/openswsc-icon-preview
open /tmp/openswsc-icon-preview
rm -rf /tmp/openswsc-icon-preview
```

## 7. GitHub Release Publishing Checklist

Before publishing a tagged GitHub Release on `txhiago/open-swsc`:

1. **Offline CI & verification:** `swift build --build-tests`, `swift test`, and `swift build -c release` pass with zero warnings on `main`.
2. **Physical hardware smoke test (Strategic Commander `045e:0033`):**
   - Launch `OpenSWSC.app` from `/Applications` and verify background HID input while another app is frontmost.
   - Verify profile switch positions (`1`/`2`/`3`), `Shift` layers, puck deadzone/curves, amber button LEDs (`1`–`6`), blink cadence, and clean LED-off on sleep/quit.
   - Verify end-to-end on-the-fly `REC` macro recording (`REC` -> red LED fast-blink -> target button -> keystrokes -> `REC` saves -> immediate playback).
   - Verify Launch at Login (`SMAppService`) toggle and permissions onboarding flow.
3. **Tag & package:**
   ```sh
   git tag -a v1.0.0 -m "OpenSWSC 1.0.0"
   git push origin v1.0.0
   SWSC_CODESIGN_IDENTITY="Developer ID Application: ..." \
   SWSC_NOTARY_PROFILE="openswsc-notary" \
     ./scripts/release.sh --universal --notarize
   ```
4. **Publish:** Create a GitHub Release for `v1.0.0`, attach `OpenSWSC-1.0.0-universal.dmg`, `OpenSWSC-1.0.0-universal.zip`, and `OpenSWSC-1.0.0-universal.sha256`, and include release notes + macOS 14+ requirements.
