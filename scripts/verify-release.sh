#!/bin/bash
# Verifies the release artifacts written by scripts/release.sh: OpenSWSC.app signature (and fat arm64 + x86_64
# binary with --universal), the .dmg image and its contents, the .zip archive, and the .sha256 manifest.
#
# Usage: scripts/verify-release.sh [--universal] [<dist-dir>]
#
# Portable with macOS /bin/bash 3.2. Never launches the app.

set -euo pipefail

readonly PRODUCT="OpenSWSC"

usage() {
    cat <<'EOF'
Usage: scripts/verify-release.sh [--universal] [<dist-dir>]

Checks the artifacts that scripts/release.sh wrote to <dist-dir> (default: dist):
  - codesign --verify --deep --strict on OpenSWSC.app
  - lipo: the executable contains arm64 and x86_64 (with --universal)
  - hdiutil verify, then a read-only mount: OpenSWSC.app (validly signed) and the /Applications symlink
  - unzip -tqq on the .zip archive
  - shasum -a 256 -c on the .sha256 manifest

Options:
  --universal  Require a universal (arm64 + x86_64) executable.
  -h, --help   Show this help and exit.
EOF
}

fail() {
    echo "error: $*" >&2
    exit 1
}

universal=0
dist_dir=""
while [ "$#" -gt 0 ]; do
    case "$1" in
    --universal) universal=1 ;;
    -h | --help)
        usage
        exit 0
        ;;
    -*)
        echo "error: unknown option: $1" >&2
        usage >&2
        exit 2
        ;;
    *)
        [ -z "$dist_dir" ] || fail "only one directory may be given."
        dist_dir="$1"
        ;;
    esac
    shift
done
dist_dir="${dist_dir:-dist}"
[ -d "$dist_dir" ] || fail "no such directory: $dist_dir"
dist_dir="$(cd "$dist_dir" && pwd)"

app="$dist_dir/$PRODUCT.app"
executable="$app/Contents/MacOS/$PRODUCT"
[ -x "$executable" ] || fail "missing $executable."

# Exactly one artifact of each kind, so the checks below cannot verify a stale leftover.
only_one() {
    local pattern="$1"
    local matches count
    matches="$(find "$dist_dir" -maxdepth 1 -type f -name "$pattern" | sort)"
    count="$(printf '%s' "$matches" | grep -c . || true)"
    [ "$count" -eq 1 ] || fail "expected exactly one $pattern in $dist_dir, found $count."
    printf '%s\n' "$matches"
}
dmg="$(only_one "$PRODUCT-*.dmg")"
zip="$(only_one "$PRODUCT-*.zip")"
manifest="$(only_one "$PRODUCT-*.sha256")"

echo "==> codesign --verify --deep --strict $PRODUCT.app"
codesign --verify --deep --strict --verbose=2 "$app"

echo "==> lipo -info"
lipo_info="$(lipo -info "$executable")"
echo "$lipo_info"
if [ "$universal" -eq 1 ]; then
    archs="$(lipo -archs "$executable")"
    case " $archs " in
    *" arm64 "*) ;;
    *) fail "the executable has no arm64 slice ($archs)." ;;
    esac
    case " $archs " in
    *" x86_64 "*) ;;
    *) fail "the executable has no x86_64 slice ($archs)." ;;
    esac
fi

echo "==> hdiutil verify $(basename "$dmg")"
hdiutil verify "$dmg"

echo "==> Inspecting $(basename "$dmg") (read-only mount)"
mount_point="$(mktemp -d "${TMPDIR:-/tmp}/openswsc-dmg.XXXXXX")"
mounted=0
cleanup() {
    if [ "$mounted" -eq 1 ]; then
        hdiutil detach "$mount_point" -quiet || hdiutil detach "$mount_point" -force -quiet || true
    fi
    rmdir "$mount_point" 2>/dev/null || true
}
trap cleanup EXIT
# Newer macOS deprecates `hdiutil attach` in favor of `diskutil image attach` (as scripts/release.sh does for
# `create`); older releases, including the macos-15 runners, only have hdiutil.
if diskutil image attach --help >/dev/null 2>&1; then
    diskutil image attach --mountOptions nobrowse --readOnly --mountPoint "$mount_point" "$dmg" >/dev/null
else
    hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mount_point" "$dmg" >/dev/null
fi
mounted=1
[ -d "$mount_point/$PRODUCT.app" ] || fail "the image has no $PRODUCT.app."
[ -L "$mount_point/Applications" ] || fail "the image has no Applications symlink."
link_target="$(readlink "$mount_point/Applications")"
[ "$link_target" = "/Applications" ] || fail "the Applications symlink points to '$link_target'."
codesign --verify --deep --strict "$mount_point/$PRODUCT.app"
echo "ok: $PRODUCT.app (signature valid) and Applications -> /Applications"
hdiutil detach "$mount_point" -quiet
mounted=0

echo "==> unzip -tqq $(basename "$zip")"
unzip -tqq "$zip"

echo "==> shasum -a 256 -c $(basename "$manifest")"
(cd "$dist_dir" && shasum -a 256 -c "$(basename "$manifest")")

echo
echo "All release artifact checks passed."
