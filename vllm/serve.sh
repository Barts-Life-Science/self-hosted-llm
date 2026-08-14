#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Refuse to start unauthenticated: vllm accepts an empty --api-key and then
# serves the model to anyone who can reach the port.
if [[ -z "${VLLM_API_KEY:-}" ]]; then
    echo "error: VLLM_API_KEY is unset or empty — refusing to serve without auth." >&2
    echo "       Set it in the service env file (default /etc/vllm/vllm.env)." >&2
    exit 1
fi

exec vllm serve --config "$SCRIPT_DIR/qwen-next.yaml" \
  --api-key "${VLLM_API_KEY}"
