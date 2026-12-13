#!/bin/bash
# Line coverage gate for open-swsc: runs the offline test suites with code coverage, exports a per-file summary
# with llvm-cov, and requires every library target (SWSCKit, SWSCRuntime, OpenSWSCCore) and their combined
# aggregate to reach the minimum line coverage. Prints a Markdown table and appends it to $GITHUB_STEP_SUMMARY.
#
# Usage: scripts/check-coverage.sh [--min-coverage <pct>] [--skip-test] [-h|--help]
#
# Portable with macOS /bin/bash 3.2 (no associative arrays, no mapfile).

set -euo pipefail

readonly REQUIRED_TARGETS="SWSCKit SWSCRuntime OpenSWSCCore"
readonly CLT_PATH="/Library/Developer/CommandLineTools"
readonly CLT_TESTING_PLUGINS="$CLT_PATH/usr/lib/swift/host/plugins/testing"

usage() {
    cat <<'EOF'
Usage: scripts/check-coverage.sh [--min-coverage <pct>] [--skip-test] [-h|--help]

Runs `swift test --enable-code-coverage`, exports line coverage for every test bundle with
`xcrun llvm-cov export --summary-only`, and checks that each library target (SWSCKit, SWSCRuntime,
OpenSWSCCore) and their combined aggregate reach the minimum line coverage.

Options:
  --min-coverage <pct>  Minimum line coverage in percent, 0...100 (default: 85.0).
  --skip-test           Reuse the existing coverage data (default.profdata) instead of running the tests.
  -h, --help            Show this help and exit.

Exit status: 0 when every target passes, 1 when a target is missing or below the minimum (or coverage
data cannot be produced), 2 on a usage error.

In GitHub Actions the Markdown summary is also appended to $GITHUB_STEP_SUMMARY.
EOF
}

usage_error() {
    echo "error: $*" >&2
    echo >&2
    usage >&2
    exit 2
}

fail() {
    echo "error: $*" >&2
    exit 1
}

min_coverage="85.0"
skip_test=0

while [ "$#" -gt 0 ]; do
    case "$1" in
    --min-coverage)
        [ "$#" -ge 2 ] || usage_error "--min-coverage needs a value."
        min_coverage="$2"
        shift
        ;;
    --min-coverage=*)
        min_coverage="${1#--min-coverage=}"
        ;;
    --skip-test)
        skip_test=1
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        usage_error "unknown option: $1"
        ;;
    esac
    shift
done

if ! [[ "$min_coverage" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    usage_error "--min-coverage must be a number from 0 to 100 (got '$min_coverage')."
fi
if ! awk -v value="$min_coverage" 'BEGIN { exit !(value >= 0 && value <= 100) }'; then
    usage_error "--min-coverage must be a number from 0 to 100 (got '$min_coverage')."
fi

command -v python3 >/dev/null 2>&1 || fail "python3 not found (it ships with the Xcode Command Line Tools)."

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

bin_path="$(swift build --show-bin-path)"

# Command Line Tools without Xcode may not find the Swift Testing macro plugin (see README.md). Full Xcode,
# including the GitHub Actions macos-15 images, needs no extra flags.
test_flags=()
developer_dir="$(xcode-select -p 2>/dev/null || true)"
if [ "$developer_dir" = "$CLT_PATH" ] && [ -d "$CLT_TESTING_PLUGINS" ]; then
    test_flags=(-Xswiftc -plugin-path -Xswiftc "$CLT_TESTING_PLUGINS")
fi

if [ "$skip_test" -eq 0 ]; then
    # Drop raw profiles from earlier runs so they cannot be merged into this run's default.profdata.
    rm -rf "$bin_path/codecov"
    echo "==> swift test --enable-code-coverage ${test_flags[*]+${test_flags[*]}}"
    swift test --enable-code-coverage ${test_flags[@]+"${test_flags[@]}"}
fi

profdata="$bin_path/codecov/default.profdata"
if [ ! -f "$profdata" ]; then
    codecov_json="$(swift test --show-codecov-path ${test_flags[@]+"${test_flags[@]}"} 2>/dev/null || true)"
    if [ -n "$codecov_json" ]; then
        profdata="$(dirname "$codecov_json")/default.profdata"
    fi
fi
[ -f "$profdata" ] || fail "no default.profdata under $bin_path/codecov (run without --skip-test first)."

# Swift 6.0-6.2 (classic SwiftPM) builds one combined open-swscPackageTests.xctest; Swift 6.4 (Swift Build)
# builds one bundle per test target. Export coverage for every bundle found.
objects=()
while IFS= read -r bundle; do
    [ -n "$bundle" ] || continue
    stem="$(basename "$bundle" .xctest)"
    executable="$bundle/Contents/MacOS/$stem"
    if [ ! -f "$executable" ]; then
        fail "no test executable at $executable."
    fi
    objects+=("$executable")
done <<EOF
$(find "$bin_path" -maxdepth 2 -name '*.xctest' -type d | sort)
EOF
[ "${#objects[@]}" -gt 0 ] || fail "no .xctest bundles under $bin_path (run without --skip-test first)."

echo "==> llvm-cov export (${#objects[@]} test bundle(s))"
llvm_cov_args=(--summary-only "-instr-profile=$profdata" '--ignore-filename-regex=\.build|Tests/' "${objects[0]}")
index=1
while [ "$index" -lt "${#objects[@]}" ]; do
    llvm_cov_args+=("-object=${objects[$index]}")
    index=$((index + 1))
done

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT
coverage_json="$work_dir/coverage.json"
summary_md="$work_dir/summary.md"

xcrun llvm-cov export "${llvm_cov_args[@]}" >"$coverage_json"

status=0
python3 - "$coverage_json" "$repo_root" "$min_coverage" "$summary_md" "$REQUIRED_TARGETS" <<'PY' || status=$?
import json
import os
import sys

coverage_path, repo_root, minimum_text, summary_path, required_text = sys.argv[1:6]
minimum = float(minimum_text)
required = required_text.split()

with open(coverage_path) as handle:
    export = json.load(handle)

sources_root = os.path.join(os.path.realpath(repo_root), "Sources") + os.sep
totals = {}
for data in export.get("data", []):
    for entry in data.get("files", []):
        path = os.path.realpath(entry["filename"])
        if not path.startswith(sources_root):
            continue
        target = path[len(sources_root):].split(os.sep)[0]
        lines = entry["summary"]["lines"]
        covered, count = totals.get(target, (0, 0))
        totals[target] = (covered + lines["covered"], count + lines["count"])

def percent(covered, count):
    return 100.0 * covered / count if count else 0.0

rows = []
problems = []
aggregate_covered = 0
aggregate_count = 0
for target in required:
    covered, count = totals.get(target, (0, 0))
    if count == 0:
        rows.append((f"`{target}`", "-", "-", "-", "MISSING"))
        problems.append(f"{target}: no covered source lines found")
        continue
    aggregate_covered += covered
    aggregate_count += count
    value = percent(covered, count)
    passed = value >= minimum
    rows.append((f"`{target}`", str(covered), str(count), f"{value:.2f}%", "PASS" if passed else "FAIL"))
    if not passed:
        problems.append(f"{target}: {value:.2f}% < {minimum:.2f}%")

aggregate = percent(aggregate_covered, aggregate_count)
aggregate_passed = aggregate_count > 0 and aggregate >= minimum
rows.append((
    "**Aggregate**",
    str(aggregate_covered),
    str(aggregate_count),
    f"{aggregate:.2f}%",
    "PASS" if aggregate_passed else "FAIL",
))
if not aggregate_passed:
    problems.append(f"Aggregate: {aggregate:.2f}% < {minimum:.2f}%")

lines = [
    f"### Line coverage (minimum {minimum:.2f}%)",
    "",
    "| Target | Covered Lines | Total Lines | Coverage % | Status |",
    "| --- | ---: | ---: | ---: | --- |",
]
lines += ["| " + " | ".join(row) + " |" for row in rows]
lines.append("")
if problems:
    lines.append("**Coverage gate failed:**")
    lines.append("")
    lines += [f"- {problem}" for problem in problems]
else:
    lines.append("Coverage gate passed.")
lines.append("")

with open(summary_path, "w") as handle:
    handle.write("\n".join(lines))

sys.exit(1 if problems else 0)
PY

[ -f "$summary_md" ] || fail "could not read the llvm-cov export."

echo
cat "$summary_md"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    cat "$summary_md" >>"$GITHUB_STEP_SUMMARY"
fi

if [ "$status" -ne 0 ]; then
    echo "error: line coverage is below ${min_coverage}% or a required target is missing (see the table above)." >&2
    exit 1
fi
