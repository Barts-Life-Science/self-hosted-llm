#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLAUDE_SH="$SCRIPT_DIR/../claude/claude.sh"

PASS=0
FAIL=0

pass() { echo "PASS  $1"; ((PASS++)) || true; }
fail() { echo "FAIL  $1"; ((FAIL++)) || true; }

RESPONSE="$("$CLAUDE_SH" --dangerously-skip-permissions --print \
    "Reply with just the word pong." 2>&1 || true)"

if [[ -n "$RESPONSE" ]]; then
    pass "claude responded"
    echo "      reply: $RESPONSE"
else
    fail "claude returned empty response"
fi

echo ""
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
