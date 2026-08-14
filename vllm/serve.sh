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

# The unit bakes these in at install time. When run by hand they are unset, so
# fall back to the same discovery the installer used.
if [[ -z "${VLLM_MODEL_DIR:-}" || -z "${VLLM_CONFIG:-}" ]]; then
    IFS=$'\t' read -r VLLM_MODEL_DIR VLLM_CONFIG < <("$SCRIPT_DIR/select-model.sh")
fi

echo "model  : $VLLM_MODEL_DIR"
echo "config : $VLLM_CONFIG"

# The model directory is passed positionally so it wins over any `model:` left
# in the config file — the discovered path is authoritative.
exec vllm serve "$VLLM_MODEL_DIR" \
  --config "$VLLM_CONFIG" \
  --api-key "${VLLM_API_KEY}"
