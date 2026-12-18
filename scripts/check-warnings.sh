#!/usr/bin/env bash
set -euo pipefail

# Lists the compiler warnings in a `swift build` log, once each, for this repository's own sources.
# On GitHub Actions they become annotations on the changed lines and a table in the job summary.
#
# Usage:
#   swift build --build-tests 2>&1 | tee build.log
#   ./scripts/check-warnings.sh build.log
#
# Budget (optional): the step fails when there are more warnings than the budget, so new ones
# cannot slip in. It is read from MACBREEZE_WARNING_BUDGET, or else from .github/warning-budget.
# Without a budget the warnings are only reported.

LOG="${1:?usage: check-warnings.sh <swift-build-log>}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUDGET_FILE="$ROOT_DIR/.github/warning-budget"

BUDGET="${MACBREEZE_WARNING_BUDGET:-}"
if [ -z "$BUDGET" ] && [ -f "$BUDGET_FILE" ]; then
    BUDGET="$(tr -d '[:space:]' < "$BUDGET_FILE")"
fi
if [ -n "$BUDGET" ] && ! [[ "$BUDGET" =~ ^[0-9]+$ ]]; then
    echo "Warning budget must be a whole number, got: $BUDGET" >&2
    exit 2
fi

# The compiler can print the same warning more than once (and colors it on a terminal),
# so strip colors, keep only this repository's files, and drop duplicates.
WARNINGS="$(
    perl -pe 's/\e\[[0-9;]*m//g' "$LOG" \
        | grep -E '^/[^:]+\.swift:[0-9]+:[0-9]+: warning: ' \
        | grep -F "$ROOT_DIR/" \
        | sed "s|^$ROOT_DIR/||" \
        | sort -u
)" || true
COUNT="$(printf '%s\n' "$WARNINGS" | grep -c . || true)"

printf '%s\n' "$WARNINGS" | while IFS= read -r warning; do
    [ -n "$warning" ] || continue
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        file="${warning%%:*}"
        rest="${warning#*:}"
        line="${rest%%:*}"
        rest="${rest#*:}"
        col="${rest%%:*}"
        message="${rest#*: warning: }"
        # Workflow commands treat %, CR, and LF specially.
        message="${message//%/%25}"
        echo "::warning file=$file,line=$line,col=$col::$message"
    else
        echo "$warning"
    fi
done

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "### Compiler warnings: $COUNT"
        if [ -n "$BUDGET" ]; then
            echo "Budget: $BUDGET"
        fi
        if [ "$COUNT" -gt 0 ]; then
            echo
            echo '```'
            printf '%s\n' "$WARNINGS" | head -n 100
            if [ "$COUNT" -gt 100 ]; then
                echo "… and $((COUNT - 100)) more"
            fi
            echo '```'
        fi
    } >> "$GITHUB_STEP_SUMMARY"
fi

echo "Compiler warnings: $COUNT${BUDGET:+ (budget $BUDGET)}"

if [ -n "$BUDGET" ]; then
    if [ "$COUNT" -gt "$BUDGET" ]; then
        echo "::error::$COUNT compiler warnings, more than the budget of $BUDGET. Fix the new ones (listed above)."
        exit 1
    elif [ "$COUNT" -lt "$BUDGET" ]; then
        echo "::notice::Only $COUNT compiler warnings now, below the budget of $BUDGET. Lower .github/warning-budget to $COUNT to keep it that way."
    fi
fi
