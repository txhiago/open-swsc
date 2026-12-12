#!/usr/bin/env bash
# Assembles and signs OpenSWSC.app from the SwiftPM build output (ADR-0002).
# Usage: ./scripts/bundle-app.sh [--debug | --release] [--output <dir>]

set -euo pipefail

readonly DEFAULT_BUNDLE_ID="io.github.txhiago.open-swsc"
readonly PRODUCT="OpenSWSC"

usage() {
    cat <<'USAGE'
Usage: ./scripts/bundle-app.sh [--debug | --release] [--output <dir>]

Builds the OpenSWSC executable with SwiftPM, assembles <output>/OpenSWSC.app, and signs it.

Options:
  --debug           Build the debug configuration (default).
  --release         Build the release configuration.
  --output <dir>    Directory that receives OpenSWSC.app, relative to the current directory
                    (default: .build in the repository root).
  -h, --help        Show this help.

Environment:
  SWSC_CONFIGURATION       debug or release (overridden by --debug / --release; default: debug).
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
# Empty means "not given": the default .build lives under the repository root.
output_dir="${SWSC_OUTPUT_DIR:-}"
# Unset uses the default; an explicit empty value is rejected below.
bundle_id="${SWSC_BUNDLE_ID-$DEFAULT_BUNDLE_ID}"
identity="${SWSC_CODESIGN_IDENTITY--}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) configuration="debug" ;;
        --release) configuration="release" ;;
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

echo "==> Building $PRODUCT ($configuration)"
swift build -c "$configuration" --product "$PRODUCT"
bin_path="$(swift build -c "$configuration" --show-bin-path)"
binary="$bin_path/$PRODUCT"
[[ -x "$binary" ]] || fail "built executable not found at $binary."

echo "==> Assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/$PRODUCT"
cp "$info_plist" "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"

if [[ "$bundle_id" != "$DEFAULT_BUNDLE_ID" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app/Contents/Info.plist"
fi

if [[ -f "$app_icon" ]]; then
    cp "$app_icon" "$app/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$app/Contents/Info.plist" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$app/Contents/Info.plist"
fi

plutil -lint "$app/Contents/Info.plist" >/dev/null

echo "==> Signing (identity: $identity)"
codesign --force --deep --sign "$identity" "$app"
codesign --verify --deep --strict "$app"

echo
echo "Bundle:        $app"
echo "Configuration: $configuration"
echo "Bundle ID:     $bundle_id"
if [[ "$identity" == "-" ]]; then
    echo "Signing:       ad-hoc (-); macOS may ask again for Input Monitoring and Accessibility after a rebuild"
else
    echo "Signing:       $identity"
fi
echo "Run it with:   open \"$app\""
