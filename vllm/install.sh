#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SERVICE_USER="${SERVICE_USER:-$(id -un)}"
ENV_FILE="${ENV_FILE:-/etc/vllm/vllm.env}"
SERVICE_NAME="vllm"
INSTALL_VLLM="${INSTALL_VLLM:-auto}"   # auto | force | skip

case "$INSTALL_VLLM" in
    force)
        "$SCRIPT_DIR/install-vllm.sh"
        hash -r
        ;;
    auto)
        if ! command -v vllm > /dev/null; then
            "$SCRIPT_DIR/install-vllm.sh"
            hash -r
        fi
        ;;
    skip) ;;
    *)
        echo "error: INSTALL_VLLM must be one of: auto, force, skip (got '$INSTALL_VLLM')" >&2
        exit 1
        ;;
esac

if ! VLLM_BIN="$(command -v vllm)"; then
    echo "error: 'vllm' not found in PATH — run $SCRIPT_DIR/install-vllm.sh" >&2
    exit 1
fi
# Resolve through the /usr/local/bin symlink so the unit's PATH points at the
# venv itself — vllm spawns child processes that must find their own deps.
VLLM_BIN="$(readlink -f "$VLLM_BIN")"
VLLM_BINDIR="$(dirname "$VLLM_BIN")"

# Resolve the model and its config now, so a missing config fails here rather
# than as a service that crash-loops after install.
IFS=$'\t' read -r MODEL_DIR MODEL_CONFIG < <("$SCRIPT_DIR/select-model.sh")

echo "Installing vllm systemd service"
echo "  user       : $SERVICE_USER"
echo "  env file   : $ENV_FILE"
echo "  serve.sh   : $SCRIPT_DIR/serve.sh"
echo "  vllm       : $VLLM_BIN"
echo "  model      : $MODEL_DIR"
echo "  config     : $MODEL_CONFIG"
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
Description=vLLM model server ($(basename "$MODEL_DIR"))
After=network.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${SCRIPT_DIR}
EnvironmentFile=${ENV_FILE}
Environment=PATH=${VLLM_BINDIR}:/usr/local/bin:/usr/bin:/bin
Environment=VLLM_MODEL_DIR=${MODEL_DIR}
Environment=VLLM_CONFIG=${MODEL_CONFIG}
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
