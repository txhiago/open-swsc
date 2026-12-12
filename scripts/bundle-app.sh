#!/usr/bin/env bash
# Assembles and signs OpenSWSC.app from the SwiftPM build output (ADR-0002).
# Usage: ./scripts/bundle-app.sh [--debug | --release] [--universal] [--version <ver>] [--build-number <num>] [--hardened-runtime] [--output <dir>]

set -euo pipefail

readonly DEFAULT_BUNDLE_ID="io.github.txhiago.open-swsc"
readonly PRODUCT="OpenSWSC"

usage() {
    cat <<'USAGE'
Usage: ./scripts/bundle-app.sh [options]

Builds the OpenSWSC executable with SwiftPM, assembles <output>/OpenSWSC.app, and signs it.

Options:
  --debug               Build the debug configuration (default).
  --release             Build the release configuration.
  --universal           Build a universal arm64 + x86_64 binary.
  --version <semver>    Override CFBundleShortVersionString in Info.plist.
  --build-number <num>  Override CFBundleVersion in Info.plist.
  --hardened-runtime    Sign with --options runtime (and --timestamp for non-ad-hoc identities).
  --output <dir>        Directory that receives OpenSWSC.app, relative to the current directory
                        (default: .build in the repository root).
  -h, --help            Show this help.

Environment:
  SWSC_CONFIGURATION       debug or release (overridden by --debug / --release; default: debug).
  SWSC_UNIVERSAL           1 to build arm64 + x86_64 (overridden by --universal; default: 0).
  SWSC_VERSION             Override CFBundleShortVersionString (overridden by --version).
  SWSC_BUILD_NUMBER        Override CFBundleVersion (overridden by --build-number).
  SWSC_HARDENED_RUNTIME    1 to enable hardened runtime signing (overridden by --hardened-runtime).
  SWSC_OUTPUT_DIR          Output directory, like --output (overridden by --output).
  SWSC_BUNDLE_ID           CFBundleIdentifier (default: io.github.txhiago.open-swsc).
  SWSC_CODESIGN_IDENTITY   codesign identity (default: "-", ad-hoc). Use a local self-signed
                           Keychain certificate or a Developer ID identity so macOS keeps the
                           Input Monitoring and Accessibility grants across rebuilds.

Example:
  ./scripts/bundle-app.sh && open .build/OpenSWSC.app
USAGE
}

fail() {
    echo "error: $*" >&2
    exit 1
}

configuration="${SWSC_CONFIGURATION:-debug}"
universal="${SWSC_UNIVERSAL:-0}"
app_version="${SWSC_VERSION:-}"
build_number="${SWSC_BUILD_NUMBER:-}"
hardened_runtime="${SWSC_HARDENED_RUNTIME:-0}"
# Empty means "not given": the default .build lives under the repository root.
output_dir="${SWSC_OUTPUT_DIR:-}"
# Unset uses the default; an explicit empty value is rejected below.
bundle_id="${SWSC_BUNDLE_ID-$DEFAULT_BUNDLE_ID}"
identity="${SWSC_CODESIGN_IDENTITY--}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) configuration="debug" ;;
        --release) configuration="release" ;;
        --universal) universal="1" ;;
        --hardened-runtime) hardened_runtime="1" ;;
        --version)
            [[ $# -ge 2 && -n "$2" ]] || fail "--version needs a value."
            app_version="$2"
            shift
            ;;
        --version=*)
            app_version="${1#--version=}"
            [[ -n "$app_version" ]] || fail "--version needs a value."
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
        -h | --help)
            usage
            exit 0
            ;;
        *) fail "unknown option '$1' (see --help)." ;;
    esac
    shift
done

case "$configuration" in
    debug | release) ;;
    *) fail "unsupported configuration '$configuration' (use debug or release)." ;;
esac
case "$universal" in
    0 | 1) ;;
    *) fail "SWSC_UNIVERSAL must be 0 or 1." ;;
esac
case "$hardened_runtime" in
    0 | 1) ;;
    *) fail "SWSC_HARDENED_RUNTIME must be 0 or 1." ;;
esac
[[ -n "$bundle_id" ]] || fail "SWSC_BUNDLE_ID must not be empty."
[[ -n "$identity" ]] || fail "SWSC_CODESIGN_IDENTITY must not be empty (use '-' for ad-hoc signing)."

# An explicit relative output directory is relative to where the script was called from.
if [[ -n "$output_dir" && "$output_dir" != /* ]]; then
    output_dir="$PWD/$output_dir"
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
output_dir="${output_dir:-$repo_root/.build}"

info_plist="Packaging/$PRODUCT/Info.plist"
app_icon="Packaging/$PRODUCT/AppIcon.icns"
[[ -f "$info_plist" ]] || fail "missing $info_plist."

mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
app="$output_dir/$PRODUCT.app"

arch_flags=()
arch_label="$(uname -m)"
if [[ "$universal" == "1" ]]; then
    arch_flags=(--arch arm64 --arch x86_64)
    arch_label="universal (arm64 + x86_64)"
fi

echo "==> Building $PRODUCT ($configuration, $arch_label)"
swift build -c "$configuration" ${arch_flags[@]+"${arch_flags[@]}"} --product "$PRODUCT"
bin_path="$(swift build -c "$configuration" ${arch_flags[@]+"${arch_flags[@]}"} --show-bin-path)"
binary="$bin_path/$PRODUCT"
[[ -x "$binary" ]] || fail "built executable not found at $binary."

echo "==> Assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/$PRODUCT"
cp "$info_plist" "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

if [[ "$bundle_id" != "$DEFAULT_BUNDLE_ID" ]]; then
    plutil -replace CFBundleIdentifier -string "$bundle_id" "$app/Contents/Info.plist"
fi
if [[ -n "$app_version" ]]; then
    plutil -replace CFBundleShortVersionString -string "$app_version" "$app/Contents/Info.plist"
fi
if [[ -n "$build_number" ]]; then
    plutil -replace CFBundleVersion -string "$build_number" "$app/Contents/Info.plist"
fi

if [[ -f "$app_icon" ]]; then
    cp "$app_icon" "$app/Contents/Resources/AppIcon.icns"
    plutil -replace CFBundleIconFile -string AppIcon "$app/Contents/Info.plist"
fi

plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign_args=(--force --deep --sign "$identity")
if [[ "$hardened_runtime" == "1" ]]; then
    codesign_args+=(--options runtime)
    if [[ "$identity" != "-" ]]; then
        codesign_args+=(--timestamp)
    fi
fi

echo "==> Signing (identity: $identity)"
codesign "${codesign_args[@]}" "$app"
codesign --verify --deep --strict "$app"

final_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
final_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"

echo
echo "Bundle:        $app"
echo "Version:       $final_version ($final_build)"
echo "Configuration: $configuration ($arch_label)"
echo "Bundle ID:     $bundle_id"
if [[ "$identity" == "-" ]]; then
    echo "Signing:       ad-hoc (-); macOS may ask again for Input Monitoring and Accessibility after a rebuild"
else
    echo "Signing:       $identity"
fi
echo "Run it with:   open \"$app\""
