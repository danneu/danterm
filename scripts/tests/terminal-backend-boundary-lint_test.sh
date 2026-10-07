#!/usr/bin/env bash
# Self-test for the Swift-engine import allowlist: the boundary lint has to
# reject an engine import outside the adapter files and accept one inside them.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LINT="$SCRIPT_DIR/../terminal-backend-boundary-lint.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

ENGINE_MODULES=(
    PaneProcessLifecycle
    TerminalCore
    TerminalCoreRecording
    TerminalPTYHost
    TerminalPaneSession
    TerminalRenderPlanning
    TerminalRenderExecution
)

mkdir -p "$TMP/allowed" "$TMP/denied"

# Every engine module is importable from every adapter file.
for file in SwiftTerminalSessionView.swift SwiftTerminalBackend.swift ThemeRenderBridge.swift \
    TerminalLinkURL.swift TerminalDeliveryShapeSampler.swift TerminalBenchmark.swift; do
    for module in "${ENGINE_MODULES[@]}"; do
        printf 'import %s\n' "$module" > "$TMP/allowed/$file"
        "$LINT" "$TMP/allowed" >/dev/null \
            || fail "engine import $module should be allowed in $file"
    done
    rm "$TMP/allowed/$file"
done

# The same import from any other app file is a boundary violation.
for module in "${ENGINE_MODULES[@]}"; do
    printf 'import Cocoa\nimport %s\n' "$module" > "$TMP/denied/AppRuntime.swift"
    if "$LINT" "$TMP/denied" >/dev/null 2>&1; then
        fail "non-allowlisted engine import $module should fail"
    fi
done

# An attribute in front of the import must not smuggle it past the check.
printf '@preconcurrency import TerminalCore\n' > "$TMP/denied/AppRuntime.swift"
if "$LINT" "$TMP/denied" >/dev/null 2>&1; then
    fail "attributed engine import should fail"
fi

# The allowlist matches whole file names, not substrings of them.
printf 'import TerminalCore\n' > "$TMP/denied/NotSwiftTerminalBackend.swift"
if "$LINT" "$TMP/denied" >/dev/null 2>&1; then
    fail "a file merely ending in an allowlisted name should not be exempt"
fi
rm "$TMP/denied/NotSwiftTerminalBackend.swift"

printf '// import TerminalCore\nimport TerminalCoreExtras\n' > "$TMP/denied/AppRuntime.swift"
"$LINT" "$TMP/denied" >/dev/null \
    || fail "comments and longer engine module names should pass"


# --- a lint that cannot find its subject must fail -------------------------
# A rename that outruns the target list has to go red naming the path, not report
# "passed" over nothing. `rg` exits non-zero on a missing path and `if rg` reads any
# non-zero status as "no violations", so the targets have to be resolved before the
# sweep rather than handed to the search.
assert_checked_nothing() {
    local label="$1"; shift
    local message
    if message="$("$LINT" "$@" 2>&1)"; then
        fail "$label should fail"
    fi
    case "$message" in
        *"checked nothing"*) ;;
        *) fail "$label should say the lint checked nothing: $message" ;;
    esac
    case "$message" in
        *"$1"*) ;;
        *) fail "$label should name the path: $message" ;;
    esac
}

assert_checked_nothing "a missing target" "$TMP/never-created"

# An existing directory holding no Swift file is the same hole with the path still in
# place: the subject moved out from under a name that survives an existence check.
mkdir -p "$TMP/empty"
assert_checked_nothing "a target directory holding no Swift file" "$TMP/empty"

echo "terminal backend boundary lint self-test passed"
