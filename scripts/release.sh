#!/usr/bin/env bash
# Builds release artifacts for OpenSWSC: signed OpenSWSC.app, distributable .dmg and .zip archives,
# optional Apple notarization/stapling, and SHA-256 checksums (ADR-0002).
#
# Usage: ./scripts/release.sh [--ad-hoc] [--universal] [--version <ver>] [--build-number <num>] [--output <dir>] [--notarize]

set -euo pipefail

readonly PRODUCT="OpenSWSC"

usage() {
    cat <<'USAGE'
Usage: ./scripts/release.sh [options]

Builds a release OpenSWSC.app via scripts/bundle-app.sh, optionally signs with Developer ID and
notarizes via xcrun notarytool, and produces distributable .dmg, .zip, and .sha256 files.

Options:
  --version <semver>    Marketing version for CFBundleShortVersionString and archive filenames
                        (default: exact git tag vX.Y.Z without leading 'v', else Info.plist version).
  --build-number <num>  Build number for CFBundleVersion (default: git commit count on HEAD,
                        else Info.plist CFBundleVersion).
  --output <dir>        Directory for release artifacts, relative to the current directory
                        (default: dist in the repository root).
  --universal           Build a universal arm64 + x86_64 binary.
  --ad-hoc              Force ad-hoc signing ("-"), skipping Developer ID and notarization.
  --notarize            Submit .zip and .dmg to Apple notarization via xcrun notarytool and staple.
                        Requires a Developer ID identity and notary credentials in environment variables.
  -h, --help            Show this help.

Environment (never hardcode credentials or Team IDs):
  SWSC_CODESIGN_IDENTITY   codesign identity (default: "-", ad-hoc; ignored when --ad-hoc is set).
                           Example: "Developer ID Application: Example Name (TEAMID1234)"
  SWSC_BUNDLE_ID           Optional CFBundleIdentifier override forwarded to bundle-app.sh.
  SWSC_NOTARY_PROFILE      Preferred: Keychain credential profile name created with
                           `xcrun notarytool store-credentials`.
  SWSC_APPLE_ID            Alternative to SWSC_NOTARY_PROFILE: Apple ID email for notarytool.
  SWSC_TEAM_ID             Alternative to SWSC_NOTARY_PROFILE: 10-character Apple Developer Team ID.
  SWSC_APPLE_APP_PASSWORD  Alternative to SWSC_NOTARY_PROFILE: app-specific password for notarytool.

Examples:
  ./scripts/release.sh --ad-hoc
  ./scripts/release.sh --ad-hoc --version 1.0.0 --output /tmp/openswsc-release
  SWSC_CODESIGN_IDENTITY="Developer ID Application: ..." SWSC_NOTARY_PROFILE="openswsc-notary" \
    ./scripts/release.sh --universal --version 1.0.0 --notarize
USAGE
}

fail() {
    echo "error: $*" >&2
    exit 1
}

version=""
build_number=""
output_dir=""
universal="0"
ad_hoc="0"
notarize="0"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            [[ $# -ge 2 && -n "$2" ]] || fail "--version needs a value."
            version="$2"
            shift
            ;;
        --version=*)
            version="${1#--version=}"
            [[ -n "$version" ]] || fail "--version needs a value."
            ;;
        --build-number)
            [[ $# -ge 2 && -n "$2" ]] || fail "--build-number needs a value."
            build_number="$2"
            shift
            ;;
        --build-number=*)
            build_number="${1#--build-number=}"
            [[ -n "$build_number" ]] || fail "--build-number needs a value."
            ;;
        --output)
            [[ $# -ge 2 && -n "$2" ]] || fail "--output needs a directory."
            output_dir="$2"
            shift
            ;;
        --output=*)
            output_dir="${1#--output=}"
            [[ -n "$output_dir" ]] || fail "--output needs a directory."
            ;;
        --universal) universal="1" ;;
        --ad-hoc) ad_hoc="1" ;;
        --notarize) notarize="1" ;;
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "unknown option '$1' (see --help)." ;;
    esac
    shift
done

if [[ "$ad_hoc" == "1" && "$notarize" == "1" ]]; then
    fail "--ad-hoc cannot be combined with --notarize (Apple notarization requires Developer ID signing)."
fi

identity="${SWSC_CODESIGN_IDENTITY--}"
if [[ "$ad_hoc" == "1" ]]; then
    identity="-"
fi
[[ -n "$identity" ]] || fail "SWSC_CODESIGN_IDENTITY must not be empty (pass --ad-hoc for ad-hoc signing)."

notary_args=()
if [[ "$notarize" == "1" ]]; then
    [[ "$identity" != "-" ]] || fail "--notarize requires a Developer ID identity in SWSC_CODESIGN_IDENTITY."
    if [[ -n "${SWSC_NOTARY_PROFILE:-}" ]]; then
        notary_args=(--keychain-profile "$SWSC_NOTARY_PROFILE")
    elif [[ -n "${SWSC_APPLE_ID:-}" && -n "${SWSC_TEAM_ID:-}" && -n "${SWSC_APPLE_APP_PASSWORD:-}" ]]; then
        notary_args=(
            --apple-id "$SWSC_APPLE_ID"
            --team-id "$SWSC_TEAM_ID"
            --password "$SWSC_APPLE_APP_PASSWORD"
        )
    else
        fail "--notarize requires SWSC_NOTARY_PROFILE (recommended) or SWSC_APPLE_ID + SWSC_TEAM_ID + SWSC_APPLE_APP_PASSWORD."
    fi
fi

# Resolve caller-relative output directory before changing directory to repo_root.
if [[ -n "$output_dir" && "$output_dir" != /* ]]; then
    output_dir="$PWD/$output_dir"
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
output_dir="${output_dir:-$repo_root/dist}"

info_plist="Packaging/$PRODUCT/Info.plist"
[[ -f "$info_plist" ]] || fail "missing $info_plist."

if [[ -z "$version" ]]; then
    if exact_tag="$(git describe --tags --exact-match 2>/dev/null)" && [[ "$exact_tag" == v* ]]; then
        version="${exact_tag#v}"
    else
        version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info_plist")"
    fi
fi
[[ "$version" =~ ^[0-9A-Za-z._-]+$ ]] || fail "version '$version' contains unsupported characters."

if [[ -z "$build_number" ]]; then
    if commit_count="$(git rev-list --count HEAD 2>/dev/null)" && [[ -n "$commit_count" ]]; then
        build_number="$commit_count"
    else
        build_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info_plist")"
    fi
fi
[[ "$build_number" =~ ^[0-9A-Za-z._-]+$ ]] || fail "build number '$build_number' contains unsupported characters."

mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"

arch_tag="$(uname -m)"
if [[ "$universal" == "1" ]]; then
    arch_tag="universal"
fi

base_name="${PRODUCT}-${version}-${arch_tag}"
app_path="$output_dir/${PRODUCT}.app"
zip_path="$output_dir/${base_name}.zip"
dmg_path="$output_dir/${base_name}.dmg"
checksum_path="$output_dir/${base_name}.sha256"

staging_dir="$(mktemp -d)"
cleanup() {
    rm -rf "$staging_dir"
}
trap cleanup EXIT

bundle_args=(
    --release
    --version "$version"
    --build-number "$build_number"
    --output "$output_dir"
)
hardened_runtime="0"
if [[ "$universal" == "1" ]]; then
    bundle_args+=(--universal)
fi
if [[ "$identity" != "-" ]]; then
    hardened_runtime="1"
    bundle_args+=(--hardened-runtime)
fi

echo "==> Packaging $PRODUCT $version ($build_number) [$arch_tag]"
# Pass every bundle-app.sh setting explicitly so ambient SWSC_* variables cannot change a release build.
SWSC_CODESIGN_IDENTITY="$identity" \
    SWSC_UNIVERSAL="$universal" \
    SWSC_HARDENED_RUNTIME="$hardened_runtime" \
    "$repo_root/scripts/bundle-app.sh" "${bundle_args[@]}"

create_zip() {
    rm -f "$zip_path"
    ditto -c -k --sequesterRsrc --keepParent "$app_path" "$zip_path"
}

echo "==> Creating ZIP archive: $(basename "$zip_path")"
create_zip

if [[ "$notarize" == "1" ]]; then
    echo "==> Notarizing $PRODUCT.app (via ZIP)"
    xcrun notarytool submit "$zip_path" "${notary_args[@]}" --wait
    echo "==> Stapling notarization ticket to $PRODUCT.app"
    xcrun stapler staple "$app_path"
    xcrun stapler validate "$app_path"
    echo "==> Rebuilding ZIP archive with stapled $PRODUCT.app"
    create_zip
fi

echo "==> Creating DMG image: $(basename "$dmg_path")"
dmg_staging="$staging_dir/dmg-root"
mkdir -p "$dmg_staging"
ditto "$app_path" "$dmg_staging/${PRODUCT}.app"
ln -s /Applications "$dmg_staging/Applications"

rm -f "$dmg_path"
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from \
        --format UDZO \
        --volumeName "$PRODUCT $version" \
        "$dmg_staging" \
        "$dmg_path" >/dev/null
else
    hdiutil create \
        -volname "$PRODUCT $version" \
        -srcfolder "$dmg_staging" \
        -ov \
        -format UDZO \
        -imagekey zlib-level=9 \
        "$dmg_path" >/dev/null
fi

echo "==> Verifying DMG image"
hdiutil verify "$dmg_path" >/dev/null

if [[ "$identity" != "-" ]]; then
    echo "==> Signing DMG image (identity: $identity)"
    codesign --force --timestamp --sign "$identity" "$dmg_path"
    codesign --verify --verbose=2 "$dmg_path"
fi

if [[ "$notarize" == "1" ]]; then
    echo "==> Notarizing DMG image"
    xcrun notarytool submit "$dmg_path" "${notary_args[@]}" --wait
    echo "==> Stapling notarization ticket to DMG image"
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
fi

echo "==> Generating SHA-256 checksums: $(basename "$checksum_path")"
(
    cd "$output_dir"
    shasum -a 256 "$(basename "$dmg_path")" "$(basename "$zip_path")" > "$(basename "$checksum_path")"
)

echo
echo "Release artifacts ready in $output_dir:"
echo "  App:       $app_path"
echo "  DMG:       $dmg_path"
echo "  ZIP:       $zip_path"
echo "  Checksums: $checksum_path"
echo "  Version:   $version ($build_number)"
echo "  Arch:      $arch_tag"
if [[ "$identity" == "-" ]]; then
    echo "  Signing:   ad-hoc (-)"
elif [[ "$notarize" == "1" ]]; then
    echo "  Signing:   $identity (notarized & stapled)"
else
    echo "  Signing:   $identity (not notarized)"
fi
