#!/bin/bash
# Repository lint gate for open-swsc: architectural import boundaries, shell script syntax, bundle plist,
# `swift format` lint, and SwiftLint. Every check runs, then a summary is printed; any failure exits 1.
#
# Usage: scripts/lint.sh [--ci] [-h|--help]
#
# Portable with macOS /bin/bash 3.2 (no associative arrays, no mapfile).

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: scripts/lint.sh [--ci] [-h|--help]

Runs the repository lint checks in order:
  1. Import boundaries (AGENTS.md "Code Guidelines")
  2. Shell script syntax (bash -n scripts/*.sh)
  3. Bundle Info.plist validation (plutil -lint)
  4. swift format lint --strict (configuration: .swift-format)
  5. SwiftLint --strict (configuration: .swiftlint.yml)

Options:
  --ci        Strict mode for CI: a missing tool (swift format, swiftlint) is a failure.
              Without --ci, a missing tool is reported and its check is skipped.
  -h, --help  Show this help and exit.

Fix formatting with:
  swift format format --in-place --configuration .swift-format --recursive Sources Tests
EOF
}

ci_mode=0
while [ "$#" -gt 0 ]; do
    case "$1" in
    --ci)
        ci_mode=1
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        echo "error: unknown option: $1" >&2
        echo >&2
        usage >&2
        exit 2
        ;;
    esac
    shift
done

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

failed_checks=""
skipped_checks=""

section() {
    echo
    echo "==> $1"
}

record_failure() {
    failed_checks="${failed_checks}  - $1"$'\n'
}

record_skip() {
    skipped_checks="${skipped_checks}  - $1"$'\n'
}

# Reports a missing tool: a failure in --ci mode, a skipped check otherwise.
missing_tool() {
    local check="$1"
    local message="$2"
    if [ "$ci_mode" -eq 1 ]; then
        echo "error: $message" >&2
        record_failure "$check (tool missing)"
    else
        echo "warning: $message; skipping (use --ci to make this a failure)" >&2
        record_skip "$check (tool missing)"
    fi
}

# ---------------------------------------------------------------------------------------------------------------------
# 1. Import boundaries
# ---------------------------------------------------------------------------------------------------------------------

boundary_violations=0
# Newline-delimited `file:line` keys already reported, so overlapping rules report each import once.
reported_imports=$'\n'

# Prints `file:line:text` for every Swift import of module $2 under directory $1 (including submodules such as
# `IOKit.hid`, attributed imports such as `@preconcurrency import`, access-level imports such as `public import`
# (SE-0409), and scoped imports such as `import class`).
find_imports() {
    local dir="$1"
    local module="$2"
    [ -d "$dir" ] || return 0
    grep -rnE --include='*.swift' \
        "^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*((public|package|internal|fileprivate|private)[[:space:]]+)?import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?${module}([.[:space:]]|$)" \
        "$dir" || true
}

report_violations() {
    local reason="$1"
    local matches="$2"
    [ -n "$matches" ] || return 0
    local match rest key
    while IFS= read -r match; do
        # `match` is `file:line:text`; the key is `file:line`.
        rest="${match#*:}"
        key="${match%%:*}:${rest%%:*}"
        case "$reported_imports" in
        *$'\n'"$key"$'\n'*) continue ;;
        esac
        reported_imports="${reported_imports}${key}"$'\n'
        echo "error: $match"
        echo "       $reason"
        boundary_violations=$((boundary_violations + 1))
    done <<EOF
$matches
EOF
}

# Fails when any directory in "$@" imports one of the space-separated modules in $1.
forbid_imports() {
    local modules="$1"
    shift
    local dir module
    for dir in "$@"; do
        for module in $modules; do
            report_violations "'$module' must not be imported under $dir/" "$(find_imports "$dir" "$module")"
        done
    done
}

# Fails when module $1 is imported anywhere under Sources/ outside the directory prefixes in "$@".
allow_imports_only_in() {
    local module="$1"
    shift
    local matches filtered="" match prefix allowed
    matches="$(find_imports Sources "$module")"
    [ -n "$matches" ] || return 0
    while IFS= read -r match; do
        allowed=0
        for prefix in "$@"; do
            case "$match" in
            "$prefix"/*) allowed=1 ;;
            esac
        done
        if [ "$allowed" -eq 0 ]; then
            filtered="${filtered}${match}"$'\n'
        fi
    done <<EOF
$matches
EOF
    filtered="${filtered%$'\n'}"
    report_violations "'$module' may only be imported under: $*" "$filtered"
}

section "1/5 Import boundaries (AGENTS.md)"

# Pure Swift: protocol, transport vocabulary, profiles, engine, and probe CLI logic.
forbid_imports "IOKit CoreGraphics ApplicationServices AppKit ServiceManagement SwiftUI Observation" \
    Sources/SWSCKit/Protocol \
    Sources/SWSCKit/Transport \
    Sources/SWSCKit/Profiles \
    Sources/SWSCKit/Engine \
    Sources/SWSCKit/ProbeCLI

# Platform frameworks confined to their layers.
allow_imports_only_in IOKit Sources/SWSCKit/IOKitTransport
allow_imports_only_in CoreGraphics Sources/SWSCRuntime
allow_imports_only_in ApplicationServices Sources/SWSCRuntime
allow_imports_only_in ServiceManagement Sources/SWSCRuntime
allow_imports_only_in SwiftUI Sources/OpenSWSC
# AppKit: UI-level bridges in the app, and NSWorkspace monitoring in SWSCRuntime/System only.
allow_imports_only_in AppKit Sources/OpenSWSC Sources/SWSCRuntime/System
forbid_imports "AppKit" Sources/SWSCKit Sources/SWSCRuntime/Lifecycle Sources/SWSCRuntime/Synthesis

# Platform-independent app state behind the OpenSWSC UI.
forbid_imports "IOKit CoreGraphics ApplicationServices ServiceManagement SwiftUI AppKit" Sources/OpenSWSCCore

if [ "$boundary_violations" -eq 0 ]; then
    echo "ok: no import boundary violations"
else
    echo "error: $boundary_violations import boundary violation(s)" >&2
    record_failure "Import boundaries"
fi

# ---------------------------------------------------------------------------------------------------------------------
# 2. Shell scripts
# ---------------------------------------------------------------------------------------------------------------------

section "2/5 Shell script syntax (bash -n)"

shell_failures=0
for script in scripts/*.sh; do
    [ -e "$script" ] || continue
    if bash -n "$script"; then
        echo "ok: $script"
    else
        echo "error: syntax error in $script" >&2
        shell_failures=$((shell_failures + 1))
    fi
done
if [ "$shell_failures" -gt 0 ]; then
    record_failure "Shell script syntax"
fi

# ---------------------------------------------------------------------------------------------------------------------
# 3. Bundle Info.plist
# ---------------------------------------------------------------------------------------------------------------------

section "3/5 Bundle Info.plist (plutil -lint)"

if ! command -v plutil >/dev/null 2>&1; then
    missing_tool "Bundle Info.plist" "plutil not found (it ships with macOS)"
elif ! plutil -lint Packaging/OpenSWSC/Info.plist; then
    record_failure "Bundle Info.plist"
fi

# ---------------------------------------------------------------------------------------------------------------------
# 4. swift format
# ---------------------------------------------------------------------------------------------------------------------

section "4/5 swift format lint --strict"

swift_format=""
if command -v swift >/dev/null 2>&1 && swift format --version >/dev/null 2>&1; then
    swift_format="swift format"
elif command -v xcrun >/dev/null 2>&1 && xcrun --find swift-format >/dev/null 2>&1; then
    swift_format="xcrun swift-format"
elif command -v swift-format >/dev/null 2>&1; then
    swift_format="swift-format"
fi

if [ -z "$swift_format" ]; then
    missing_tool "swift format" "swift format not found (it ships with Swift 6 toolchains and Xcode 16+)"
else
    echo "using: $swift_format $($swift_format --version 2>/dev/null || echo unknown)"
    if $swift_format lint --strict --configuration .swift-format --recursive Sources Tests; then
        echo "ok: Sources and Tests are formatted"
    else
        echo "hint: swift format format --in-place --configuration .swift-format --recursive Sources Tests" >&2
        record_failure "swift format"
    fi
fi

# ---------------------------------------------------------------------------------------------------------------------
# 5. SwiftLint
# ---------------------------------------------------------------------------------------------------------------------

section "5/5 SwiftLint --strict"

if ! command -v swiftlint >/dev/null 2>&1; then
    missing_tool "SwiftLint" "swiftlint not found; install it with: brew install swiftlint"
else
    echo "using: swiftlint $(swiftlint version)"
    if swiftlint lint --strict --quiet --config .swiftlint.yml; then
        echo "ok: no SwiftLint violations"
    else
        record_failure "SwiftLint"
    fi
fi

# ---------------------------------------------------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------------------------------------------------

section "Summary"

if [ -n "$skipped_checks" ]; then
    echo "Skipped:"
    printf '%s' "$skipped_checks"
fi

if [ -n "$failed_checks" ]; then
    echo "FAILED:" >&2
    printf '%s' "$failed_checks" >&2
    exit 1
fi

echo "All lint checks passed."
