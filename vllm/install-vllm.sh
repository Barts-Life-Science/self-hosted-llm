#!/bin/bash
set -euo pipefail

# Installs vllm system-wide into a root-owned venv and symlinks the entry point
# onto PATH, so the systemd service does not depend on any user's Python setup.

VENV_DIR="${VENV_DIR:-/opt/vllm}"
BIN_LINK="${BIN_LINK:-/usr/local/bin/vllm}"
PYTHON="${PYTHON:-python3}"
VLLM_VERSION="${VLLM_VERSION:-}"

read -r -a PIP_ARGS <<< "${VLLM_PIP_ARGS:-}"

if ! command -v "$PYTHON" > /dev/null; then
    echo "error: '$PYTHON' not found in PATH" >&2
    exit 1
fi

if ! "$PYTHON" -c 'import venv' 2> /dev/null; then
    echo "error: the venv module is missing for $PYTHON. Install it first:" >&2
    echo "         sudo apt-get install -y python3-venv" >&2
    exit 1
fi

if [[ -e "$BIN_LINK" && ! -L "$BIN_LINK" ]]; then
    echo "error: $BIN_LINK exists and is not a symlink." >&2
    echo "       Refusing to overwrite it — remove it yourself or set BIN_LINK=<other path>." >&2
    exit 1
fi

if [[ -n "$VLLM_VERSION" ]]; then
    VLLM_SPEC="vllm==$VLLM_VERSION"
else
    VLLM_SPEC="vllm"
fi

echo "Installing vllm system-wide"
echo "  venv       : $VENV_DIR"
echo "  symlink    : $BIN_LINK"
echo "  python     : $($PYTHON --version)"
echo "  package    : $VLLM_SPEC"
echo ""
echo "This downloads several GB (vllm plus its CUDA-enabled torch wheels)."
echo ""

if [[ -x "$VENV_DIR/bin/pip" ]]; then
    echo "note: reusing existing venv at $VENV_DIR"
else
    sudo "$PYTHON" -m venv "$VENV_DIR"
fi

sudo "$VENV_DIR/bin/pip" install --upgrade pip wheel
sudo "$VENV_DIR/bin/pip" install --upgrade "${PIP_ARGS[@]}" "$VLLM_SPEC"

# World-readable so the service user (which is not root) can execute it.
sudo chmod -R a+rX "$VENV_DIR"
sudo ln -sfn "$VENV_DIR/bin/vllm" "$BIN_LINK"

echo ""
echo "Installed: $("$VENV_DIR/bin/vllm" --version)"
echo "  $BIN_LINK -> $VENV_DIR/bin/vllm"
