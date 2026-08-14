#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

CONFIG="${LITELLM_CONFIG:-config.qwen-next.yaml}"
PORT="${LITELLM_PORT:-4000}"
HOST="${LITELLM_HOST:-127.0.0.1}"

if [[ "$CONFIG" != /* ]]; then
    CONFIG="$SCRIPT_DIR/$CONFIG"
fi

if [[ ! -f "$CONFIG" ]]; then
    echo "error: config file not found: $CONFIG" >&2
    exit 1
fi

# The configs resolve master_key from this var; an empty value leaves the proxy
# — and the upstream credentials it holds — open to anyone who reaches the port.
if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then
    echo "error: LITELLM_MASTER_KEY is unset or empty — refusing to serve without auth." >&2
    echo "       Set it in the service env file (default /etc/litellm/litellm.env)." >&2
    exit 1
fi

exec conda run --no-capture-output -n litellm \
    litellm --config "$CONFIG" --host "$HOST" --port "$PORT"
