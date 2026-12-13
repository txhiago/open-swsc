# Release, Code Signing, and Notarization Guide

How to build, sign, package, notarize, and publish **OpenSWSC** (`OpenSWSC.app`) for macOS 14+ using SwiftPM and the repository packaging scripts ([ADR-0002](adr/0002-swiftpm-app-bundle-packaging.md)).

## 1. Prerequisites

- **macOS 14 (Sonoma)** or later.
- **Swift 6 toolchain** (Xcode 16+ or matching Command Line Tools).
- Standard macOS system tools (all preinstalled under `/usr/bin` and `/usr/sbin`): `codesign`, `plutil`, `ditto`, `diskutil`/`hdiutil`, `iconutil`, `shasum`, and `xcrun` (`notarytool` / `stapler` for notarized releases).
- No external Swift packages, Homebrew dependencies, or `.xcodeproj` files are required.

Before cutting a release, verify the offline test suite passes with zero warnings and the coverage gate holds:

```sh
swift build --build-tests -Xswiftc -warnings-as-errors
./scripts/check-coverage.sh --min-coverage 85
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

## 7. GitHub Actions CI and Automated Releases

Both workflows run on GitHub-hosted `macos-15` runners and need no Apple Developer account.

### 7.1 Continuous Integration (`.github/workflows/ci.yml`)

Runs on every pull request to `main`, every push to `main`, and on demand (`workflow_dispatch`). One job (`build-lint-test`, 30-minute timeout, read-only token) runs:

1. `./scripts/lint.sh --ci` (import boundaries, `bash -n`, `plutil -lint`, `swift format lint --strict`, `swiftlint lint --strict`; SwiftLint is installed with Homebrew when the runner lacks it).
2. `swift build --build-tests -Xswiftc -warnings-as-errors`.
3. `./scripts/check-coverage.sh --min-coverage 85`: runs `swift test --enable-code-coverage`, exports line coverage for every `.xctest` bundle with `xcrun llvm-cov export --summary-only` (Swift 6.0–6.2 builds one combined bundle, Swift 6.4 one per test target), and fails unless `SWSCKit`, `SWSCRuntime`, `OpenSWSCCore`, and their aggregate each reach 85% line coverage. The Markdown table is added to the job summary.
4. `swift build -c release --product OpenSWSC -Xswiftc -warnings-as-errors`, `./scripts/bundle-app.sh --release`, and `codesign --verify --deep --strict` on the bundle.

Runs on the same branch cancel each other, except on `main`. Run the same checks locally with the commands above; `./scripts/check-coverage.sh --skip-test` re-checks the last coverage data without running the tests again.

### 7.2 Automated Releases (`.github/workflows/release.yml`)

| Trigger | Version | Universal | Publishes a GitHub Release |
| --- | --- | --- | --- |
| Push a `v*` tag (`git push origin v1.0.0`) | Tag without the leading `v` | Always | Always; a version with a `-` suffix (`v1.0.0-beta.1`) is a prerelease |
| Manual run (**Actions > Release > Run workflow**), from a branch or a tag ref | `version` input, else `<Info.plist version>-dev.<short-sha>` | `universal` input (default on) | Only with `publish_release`; `prerelease` marks it as a prerelease, and any `-` suffix always does |

The job (45-minute timeout, `contents: write`) then:

1. Runs the same quality gate as CI (lint, warnings-as-errors build, tests with the 85% coverage gate) before packaging anything.
2. Validates the version (`MAJOR.MINOR.PATCH` with an optional `-prerelease` suffix) and runs `./scripts/release.sh --ad-hoc [--universal] --version <version> --output dist`. The build number is the commit count, so the checkout fetches the full history.
3. Verifies the artifacts with `./scripts/verify-release.sh [--universal] dist`: `codesign --verify --deep --strict`, `lipo` (`arm64` + `x86_64`), `hdiutil verify`, a read-only mount that checks `OpenSWSC.app` and the `/Applications` symlink, `unzip -tqq`, and `shasum -a 256 -c`.
4. Uploads the `.dmg`, `.zip`, and `.sha256` as workflow artifacts (kept 30 days) and lists them with their checksums in the job summary.
5. When publishing, creates or updates the GitHub Release `v<version>` with `gh release` (authenticated with the workflow's `GITHUB_TOKEN`), attaches the three files, and writes release notes with install, Gatekeeper, and permission instructions plus GitHub's generated changelog. A manual run creates the tag on the commit it built.

A manual run without `publish_release` is a dry run, even when started from a tag ref: only a tag push publishes on its own. Download the artifacts from the run page to test them.

### 7.3 Installing an Ad-Hoc Signed Release

Release builds are ad-hoc signed and not notarized, so Gatekeeper blocks the first launch of a downloaded copy:

1. Check the download: `shasum -a 256 -c OpenSWSC-<version>-universal.sha256`.
2. Open the `.dmg` and drag **OpenSWSC** to **Applications**.
3. Open OpenSWSC once, then go to **System Settings > Privacy & Security** and click **Open Anyway**. Alternatively, remove the quarantine flag: `xattr -dr com.apple.quarantine /Applications/OpenSWSC.app`.
4. Grant **Input Monitoring** and **Accessibility** ([user guide, Section 3](user-guide.md#3-macos-privacy-permissions)). Each ad-hoc build has a new signature, so after an upgrade turn OpenSWSC off and on again (or remove and re-add it) in both lists ([Section 3](#3-keeping-macos-tcc-permissions-stable-across-local-rebuilds)).

### 7.4 Upgrading to Developer ID Signing and Notarization

The release workflow is ready for signed and notarized builds without a rewrite. Once an Apple Developer account is available:

1. Add repository secrets (**Settings > Secrets and variables > Actions**): the Developer ID Application certificate (`.p12`, base64-encoded) and its password, `SWSC_CODESIGN_IDENTITY`, `SWSC_APPLE_ID`, `SWSC_TEAM_ID`, and `SWSC_APPLE_APP_PASSWORD`.
2. Add a step before **Package release artifacts** that imports the certificate into a temporary keychain.
3. In **Package release artifacts**, pass the secrets through `env:` and replace `--ad-hoc` with `--notarize`, as shown in the comment in `release.yml`. `scripts/release.sh` then enables the hardened runtime, notarizes, and staples ([Section 5](#5-developer-id-signing-and-apple-notarization)).
4. Update the release notes to drop the Gatekeeper workaround.

Never commit identities, Apple IDs, Team IDs, or passwords; keep them in secrets only.

## 8. GitHub Release Publishing Checklist

Before publishing a tagged GitHub Release on `txhiago/open-swsc`:

1. **Offline CI & verification:** the `CI` workflow is green on `main` (lint, warnings-as-errors build, tests with the 85% coverage gate, release bundle check).
2. **Physical hardware smoke test (Strategic Commander `045e:0033`):**
   - Launch `OpenSWSC.app` from `/Applications` and verify background HID input while another app is frontmost.
   - Verify profile switch positions (`1`/`2`/`3`), `Shift` layers, puck deadzone/curves, amber button LEDs (`1`–`6`), blink cadence, and clean LED-off on sleep/quit.
   - Verify end-to-end on-the-fly `REC` macro recording (`REC` -> red LED fast-blink -> target button -> keystrokes -> `REC` saves -> immediate playback).
   - Verify Launch at Login (`SMAppService`) toggle and permissions onboarding flow.
3. **Tag:** push the tag; the `Release` workflow builds, verifies, and publishes the universal ad-hoc signed `.dmg`, `.zip`, and `.sha256` ([Section 7.2](#72-automated-releases-githubworkflowsreleaseyml)):
   ```sh
   git tag -a v1.0.0 -m "OpenSWSC 1.0.0"
   git push origin v1.0.0
   ```
4. **Check the release:** confirm the workflow is green and the GitHub Release has the three files and the install notes. For a Developer ID signed and notarized release before the workflow is upgraded ([Section 7.4](#74-upgrading-to-developer-id-signing-and-notarization)), build it locally instead:
   ```sh
   SWSC_CODESIGN_IDENTITY="Developer ID Application: ..." \
   SWSC_NOTARY_PROFILE="openswsc-notary" \
     ./scripts/release.sh --universal --notarize
   ```
