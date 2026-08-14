#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SERVICE_USER="${SERVICE_USER:-$(id -un)}"
ENV_FILE="${ENV_FILE:-/etc/vllm/vllm.env}"
SERVICE_NAME="vllm"

if ! VLLM_BIN="$(command -v vllm)"; then
    echo "error: 'vllm' not found in PATH" >&2
    exit 1
fi
VLLM_BINDIR="$(dirname "$VLLM_BIN")"

echo "Installing vllm systemd service"
echo "  user       : $SERVICE_USER"
echo "  env file   : $ENV_FILE"
echo "  serve.sh   : $SCRIPT_DIR/serve.sh"
echo "  vllm       : $VLLM_BIN"
echo ""

# Install environment file
if [[ -f "$ENV_FILE" ]]; then
    echo "note: $ENV_FILE already exists — skipping. Edit it manually to change the API key."
else
    SOURCE_ENV="$SCRIPT_DIR/vllm.env"
    [[ -f "$SOURCE_ENV" ]] || SOURCE_ENV="$SCRIPT_DIR/vllm.env.example"
    sudo mkdir -p "$(dirname "$ENV_FILE")"
    sudo install -m 600 -o root -g root "$SOURCE_ENV" "$ENV_FILE"
    echo "installed $ENV_FILE (from $(basename "$SOURCE_ENV"))"
fi

if ! sudo grep -qE '^VLLM_API_KEY=.+' "$ENV_FILE"; then
    echo ""
    echo "warning: VLLM_API_KEY is empty in $ENV_FILE."
    echo "         The service will refuse to start until it is set — the endpoint"
    echo "         would otherwise accept unauthenticated requests. Generate one with:"
    echo "           uuidgen | sudo tee -a $ENV_FILE   # then edit into VLLM_API_KEY="
fi

# Generate service unit with resolved paths
sudo tee /etc/systemd/system/${SERVICE_NAME}.service > /dev/null <<EOF
[Unit]
Description=vLLM model server (qwen-next)
After=network.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${SCRIPT_DIR}
EnvironmentFile=${ENV_FILE}
Environment=PATH=${VLLM_BINDIR}:/usr/local/bin:/usr/bin:/bin
ExecStart=${SCRIPT_DIR}/serve.sh
ExecStartPost=/bin/bash -c 'for i in \$(seq 150); do curl -sf http://localhost:8000/health >/dev/null 2>&1 && exit 0; sleep 2; done; exit 1'
Restart=on-failure
RestartSec=30
TimeoutStartSec=360
TimeoutStopSec=60
KillSignal=SIGTERM
PrivateDevices=false

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable "$SERVICE_NAME"

echo ""
echo "Done. Run:"
echo "  sudo systemctl start $SERVICE_NAME"
echo "  journalctl -u $SERVICE_NAME -f"
