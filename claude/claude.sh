#!/bin/bash
set -euo pipefail

LITELLM_BASE_URL="${LITELLM_BASE_URL:-http://localhost:4000}"

if [[ -z "${LITELLM_MASTER_KEY:-}" ]]; then
    echo "error: LITELLM_MASTER_KEY is unset — the proxy will reject requests." >&2
    echo "       It is the master_key set in the litellm env file." >&2
    exit 1
fi

if ! curl -sf "$LITELLM_BASE_URL/health/liveliness" >/dev/null 2>&1; then
    echo "error: litellm not reachable at $LITELLM_BASE_URL" >&2
    echo "       sudo systemctl start litellm" >&2
    exit 1
fi

# Clear any vars that would override or conflict with the proxy
while IFS= read -r var; do
    unset "$var" 2>/dev/null || true
done < <(env | grep -oE '^(ANTHROPIC|CLAUDE)_[^=]+')

export ANTHROPIC_BASE_URL="$LITELLM_BASE_URL"
export ANTHROPIC_API_KEY="$LITELLM_MASTER_KEY"

EMPTY_MCP="$(mktemp -t claude-litellm-mcp.XXXXXX)"
echo '{"mcpServers":{}}' > "$EMPTY_MCP"
trap 'rm -f "$EMPTY_MCP"' EXIT

exec claude --mcp-config "$EMPTY_MCP" --strict-mcp-config "$@"
