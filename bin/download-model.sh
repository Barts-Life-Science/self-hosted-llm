#!/bin/bash
set -euo pipefail

# Download a model from the llm-model-cache blob storage account to ~/models/<name>.
#
# Standalone use (dev VM, az login):
#   download-model.sh --storage-account stllmcacheabc123 --model-name qwen3-32b-awq
#
# On a GPU VM with managed identity, create /etc/llm/download.conf:
#   STORAGE_ACCOUNT=stllmcacheabc123
#   MODEL_NAME=qwen3-32b-awq
#   AUTH_TYPE=msi
#   IDENTITY_CLIENT_ID=<client-id>   # only needed for user-assigned identity
#
# Then run without arguments:
#   /opt/self-hosted-llm/bin/download-model.sh

CONF_FILE="${LLM_CONF_FILE:-/etc/llm/download.conf}"

STORAGE_ACCOUNT=""
MODEL_NAME=""
MODEL_DIR="/opt/models"
CONTAINER="models"
AUTH_TYPE="azcli"
IDENTITY_CLIENT_ID=""

usage() {
  cat <<EOF
Usage: $0 [options]

  --storage-account NAME     Blob storage account name
  --model-name NAME          Model directory name in the container (e.g. qwen3-32b-awq)
  --model-dir PATH           Local destination parent directory (default: ~/models)
  --container NAME           Blob container name (default: models)
  --auth-type azcli|msi      Auth method: azcli (az login) or msi (managed identity)
  --identity-client-id ID    Client ID for user-assigned managed identity (msi only)
  --config FILE              Config file path (default: /etc/llm/download.conf)

Options not supplied on the command line are read from the config file.
EOF
  exit 1
}

# Parse args first so --config can override the default conf file path
ARGS=("$@")
for ((i=0; i<${#ARGS[@]}; i++)); do
  if [[ "${ARGS[i]}" == "--config" ]]; then
    CONF_FILE="${ARGS[i+1]}"
  fi
done

# Load config file if present (provides defaults; CLI args override below)
if [[ -f "$CONF_FILE" ]]; then
  # shellcheck source=/dev/null
  source "$CONF_FILE"
  # Map config file vars to script vars (config file uses uppercase names)
  STORAGE_ACCOUNT="${STORAGE_ACCOUNT:-}"
  MODEL_NAME="${MODEL_NAME:-}"
  MODEL_DIR="${MODEL_DIR:-$HOME/models}"
  CONTAINER="${CONTAINER:-models}"
  AUTH_TYPE="${AUTH_TYPE:-azcli}"
  IDENTITY_CLIENT_ID="${IDENTITY_CLIENT_ID:-}"
fi

# Parse CLI args (override config file)
while [[ $# -gt 0 ]]; do
  case "$1" in
    --storage-account)    STORAGE_ACCOUNT="$2";    shift 2 ;;
    --model-name)         MODEL_NAME="$2";         shift 2 ;;
    --model-dir)          MODEL_DIR="$2";           shift 2 ;;
    --container)          CONTAINER="$2";           shift 2 ;;
    --auth-type)          AUTH_TYPE="$2";           shift 2 ;;
    --identity-client-id) IDENTITY_CLIENT_ID="$2"; shift 2 ;;
    --config)             shift 2 ;;  # already handled above
    -h|--help)            usage ;;
    *) echo "error: unknown argument: $1" >&2; usage ;;
  esac
done

[[ -z "$STORAGE_ACCOUNT" ]] && { echo "error: --storage-account required (or set in $CONF_FILE)"; usage; }
[[ -z "$MODEL_NAME" ]]      && { echo "error: --model-name required (or set in $CONF_FILE)"; usage; }

DEST_DIR="$MODEL_DIR/$MODEL_NAME"
SOURCE_URL="https://${STORAGE_ACCOUNT}.blob.core.windows.net/${CONTAINER}/${MODEL_NAME}"

echo "Source : $SOURCE_URL"
echo "Dest   : $DEST_DIR"
echo "Auth   : $AUTH_TYPE"
echo ""

if [[ -d "$DEST_DIR" ]]; then
  echo "note: $DEST_DIR already exists — syncing any missing files"
fi

mkdir -p "$DEST_DIR"

case "$AUTH_TYPE" in
  azcli)
    azcopy login --login-type=azcli
    ;;
  msi)
    if [[ -n "$IDENTITY_CLIENT_ID" ]]; then
      azcopy login --login-type=MSI --identity-client-id="$IDENTITY_CLIENT_ID"
    else
      azcopy login --login-type=MSI
    fi
    ;;
  *)
    echo "error: unknown auth-type '$AUTH_TYPE' — expected azcli or msi" >&2
    exit 1
    ;;
esac

azcopy copy "${SOURCE_URL}/*" "$DEST_DIR/" \
  --recursive \
  --overwrite=false

echo ""
echo "Done. Model '$MODEL_NAME' ready at $DEST_DIR"
