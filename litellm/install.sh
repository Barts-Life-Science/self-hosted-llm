#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

SERVICE_USER="${SERVICE_USER:-$(id -un)}"
ENV_FILE="${ENV_FILE:-/etc/litellm/litellm.env}"
SERVICE_NAME="litellm"

# Find conda — needed at runtime to activate the litellm env
if CONDA_BIN="$(command -v conda 2>/dev/null)"; then
    :
else
    for candidate in /opt/miniconda/bin/conda /opt/anaconda/bin/conda \
                     "$HOME/miniconda3/bin/conda" "$HOME/anaconda3/bin/conda"; do
        if [[ -x "$candidate" ]]; then
            CONDA_BIN="$candidate"
            break
        fi
    done
fi

if [[ -z "${CONDA_BIN:-}" ]]; then
    echo "error: conda not found" >&2
    exit 1
fi

CONDA_BINDIR="$(dirname "$CONDA_BIN")"

if ! "$CONDA_BIN" env list 2>/dev/null | grep -q '^litellm '; then
    echo "error: conda env 'litellm' not found — run: conda env create -f environment.yaml" >&2
    exit 1
fi

echo "Installing litellm systemd service"
echo "  user       : $SERVICE_USER"
echo "  env file   : $ENV_FILE"
echo "  conda      : $CONDA_BIN"
echo "  serve.sh   : $SCRIPT_DIR/serve.sh"
echo ""

# Install environment file
if [[ -f "$ENV_FILE" ]]; then
    echo "note: $ENV_FILE already exists — skipping. Edit it manually to update secrets."
else
    SOURCE_ENV="$SCRIPT_DIR/litellm.env"
    [[ -f "$SOURCE_ENV" ]] || SOURCE_ENV="$SCRIPT_DIR/litellm.env.example"
    sudo mkdir -p "$(dirname "$ENV_FILE")"
    sudo install -m 600 -o root -g root "$SOURCE_ENV" "$ENV_FILE"
    echo "installed $ENV_FILE (from $(basename "$SOURCE_ENV"))"
fi

for required in LITELLM_MASTER_KEY QWEN_NEXT_URL QWEN_NEXT_TOKEN; do
    if ! sudo grep -qE "^${required}=.+" "$ENV_FILE"; then
        echo "note: ${required} is empty in $ENV_FILE — set it before starting the service."
    fi
done

# Generate service unit with resolved paths
sudo tee /etc/systemd/system/${SERVICE_NAME}.service > /dev/null <<EOF
[Unit]
Description=LiteLLM proxy (port 4000)
After=network.target

[Service]
Type=simple
User=${SERVICE_USER}
Group=${SERVICE_USER}
WorkingDirectory=${SCRIPT_DIR}
EnvironmentFile=${ENV_FILE}
Environment=PATH=${CONDA_BINDIR}:/usr/local/bin:/usr/bin:/bin
ExecStart=${SCRIPT_DIR}/serve.sh
ExecStartPost=/bin/bash -c 'for i in \$(seq 30); do curl -sf http://localhost:4000/health/liveliness >/dev/null 2>&1 && exit 0; sleep 2; done; exit 1'
Restart=on-failure
RestartSec=10
TimeoutStartSec=90
TimeoutStopSec=30
KillSignal=SIGTERM

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable "$SERVICE_NAME"

echo ""
echo "Done. Fill in secrets in $ENV_FILE, then run:"
echo "  sudo systemctl start $SERVICE_NAME"
echo "  journalctl -u $SERVICE_NAME -f"
