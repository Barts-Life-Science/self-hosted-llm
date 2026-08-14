#!/bin/bash
set -euo pipefail

echo "==> stopping litellm"
sudo systemctl stop litellm

echo "==> stopping vllm"
sudo systemctl stop vllm

echo ""
echo "done. both services stopped."
