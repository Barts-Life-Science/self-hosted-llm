#!/bin/bash
set -euo pipefail

wait_for() {
    local name="$1" url="$2" timeout="${3:-60}"
    local waited=0
    printf "  waiting for %s" "$name"
    until curl -sf "$url" >/dev/null 2>&1; do
        if [[ $waited -ge $timeout ]]; then
            echo " timed out after ${timeout}s"
            return 1
        fi
        printf "."
        sleep 2
        waited=$((waited + 2))
    done
    echo " ready (${waited}s)"
}

echo "==> starting vllm"
sudo systemctl start vllm
# Model loading takes several minutes
wait_for "vllm" "http://localhost:8000/health" 300

echo "==> starting litellm"
sudo systemctl start litellm
wait_for "litellm" "http://localhost:4000/health/liveliness" 60

echo ""
echo "done. both services running."
