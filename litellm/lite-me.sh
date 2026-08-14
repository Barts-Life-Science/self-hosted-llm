#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [[ $# -lt 1 ]]; then
    echo "Usage: $(basename "$0") <config-file> [claude-args...]"
    exit 1
fi

CONFIG_FILE="$1"
shift

# Resolve relative to CWD, then script dir
if [[ "$CONFIG_FILE" != /* ]]; then
    if [[ -f "$CONFIG_FILE" ]]; then
        CONFIG_FILE="$(pwd)/$CONFIG_FILE"
    elif [[ -f "$SCRIPT_DIR/$CONFIG_FILE" ]]; then
        CONFIG_FILE="$SCRIPT_DIR/$CONFIG_FILE"
    else
        echo "Error: config file not found: $CONFIG_FILE" >&2
        exit 1
    fi
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
    echo "Error: config file not found: $CONFIG_FILE" >&2
    exit 1
fi

LITELLM_PORT=4000
LITELLM_HOST="${LITELLM_HOST:-127.0.0.1}"

if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then
    echo "Error: LITELLM_MASTER_KEY is unset — the configs resolve master_key from it." >&2
    echo "       Refusing to start an unauthenticated proxy." >&2
    exit 1
fi
export LITELLM_MASTER_KEY

# Kill any stale litellm processes on this port
lsof -ti ":$LITELLM_PORT" | xargs kill -9 2>/dev/null || true

echo "Starting litellm on $LITELLM_HOST:$LITELLM_PORT with config: $CONFIG_FILE"
conda run -n litellm litellm --config "$CONFIG_FILE" \
    --host "$LITELLM_HOST" --port "$LITELLM_PORT" &
LITELLM_PID=$!

cleanup() {
    echo "Stopping litellm (PID $LITELLM_PID)..."
    kill "$LITELLM_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

echo "Waiting for litellm..."
MAX_WAIT=30
WAITED=0
until curl -sf "http://localhost:$LITELLM_PORT/health/liveliness" >/dev/null 2>&1; do
    if ! kill -0 "$LITELLM_PID" 2>/dev/null; then
        echo "Error: litellm process died" >&2
        exit 1
    fi
    if [[ $WAITED -ge $MAX_WAIT ]]; then
        echo "Error: litellm did not start within ${MAX_WAIT}s" >&2
        exit 1
    fi
    sleep 1
    WAITED=$((WAITED + 1))
done
echo "litellm ready."

# Unset existing ANTHROPIC_* and CLAUDE_* vars
while IFS= read -r var; do
    unset "$var" 2>/dev/null || true
done < <(env | grep -oE '^(ANTHROPIC|CLAUDE)_[^=]+')

export ANTHROPIC_BASE_URL="http://localhost:$LITELLM_PORT"
export ANTHROPIC_API_KEY="$LITELLM_MASTER_KEY"

EMPTY_MCP="$(mktemp -t lite-me-mcp)"
echo '{"mcpServers":{}}' > "$EMPTY_MCP"

echo "Claude Code -> litellm proxy at $ANTHROPIC_BASE_URL (MCP disabled)"
claude --mcp-config "$EMPTY_MCP" --strict-mcp-config "$@"

rm -f "$EMPTY_MCP"
