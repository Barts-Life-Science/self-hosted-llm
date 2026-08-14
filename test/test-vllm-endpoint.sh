#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

# Optional local convenience file (gitignored) exporting VLLM_API_KEY
if [[ -f ../vllm/env.sh ]]; then
    . ../vllm/env.sh
fi

VLLM_URL="${VLLM_URL:-http://localhost:8000}"

if [[ -z "${VLLM_API_KEY:-}" ]]; then
    echo "error: VLLM_API_KEY is unset." >&2
    echo "       export it, or put it in vllm/env.sh (gitignored)." >&2
    exit 1
fi

curl -X POST "${VLLM_URL}/v1/chat/completions" \
  -H "Authorization: Bearer ${VLLM_API_KEY}" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "qwen-next",
    "messages": [{"role": "user", "content": "Hello, write a short poem"}],
    "max_tokens": 100
}'
