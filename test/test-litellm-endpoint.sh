#!/bin/bash
set -euo pipefail

BASE_URL="${LITELLM_BASE_URL:-http://localhost:4000}"

if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then
    echo "error: LITELLM_MASTER_KEY is unset — set it to the proxy's master_key." >&2
    exit 1
fi
API_KEY="$LITELLM_MASTER_KEY"

PASS=0
FAIL=0

pass() { echo "PASS  $1"; ((PASS++)) || true; }
fail() { echo "FAIL  $1"; ((FAIL++)) || true; }

# 1. Health
if curl -sf "$BASE_URL/health/liveliness" >/dev/null 2>&1; then
    pass "GET /health/liveliness"
else
    fail "GET /health/liveliness — is litellm running on $BASE_URL?"
fi

# 2. Models
MODELS_JSON="$(curl -sf -H "Authorization: Bearer $API_KEY" "$BASE_URL/v1/models" 2>/dev/null || true)"
if [[ -n "$MODELS_JSON" ]]; then
    pass "GET /v1/models"
    MODELS="$(echo "$MODELS_JSON" | python3 -c \
        "import sys,json; print(', '.join(m['id'] for m in json.load(sys.stdin)['data']))" 2>/dev/null || echo "?")"
    echo "      models: $MODELS"
    MODEL="$(echo "$MODELS_JSON" | python3 -c \
        "import sys,json; print(json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null || true)"
else
    fail "GET /v1/models"
    MODEL=""
fi

# 3. Chat completion (uses the first reported model)
if [[ -n "${MODEL:-}" ]]; then
    PAYLOAD="$(python3 -c "
import json, sys
print(json.dumps({
    'model': sys.argv[1],
    'messages': [{'role': 'user', 'content': 'Reply with just the word pong.'}],
    'max_tokens': 10,
}))
" "$MODEL")"

    RESPONSE="$(curl -sf \
        -H "Authorization: Bearer $API_KEY" \
        -H "Content-Type: application/json" \
        -d "$PAYLOAD" \
        "$BASE_URL/v1/chat/completions" 2>/dev/null || true)"

    if [[ -n "$RESPONSE" ]] && python3 -c \
        "import sys,json; assert json.loads(sys.argv[1]).get('choices')" "$RESPONSE" 2>/dev/null; then
        CONTENT="$(python3 -c \
            "import sys,json; print(json.loads(sys.argv[1])['choices'][0]['message']['content'].strip())" \
            "$RESPONSE" 2>/dev/null || echo "?")"
        pass "POST /v1/chat/completions (model=$MODEL)"
        echo "      reply: $CONTENT"
    else
        fail "POST /v1/chat/completions (model=$MODEL)"
        [[ -n "$RESPONSE" ]] && echo "      response: $RESPONSE"
    fi
fi

echo ""
echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
