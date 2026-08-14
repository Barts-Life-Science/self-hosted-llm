#!/bin/bash
set -euo pipefail

# Finds the model to serve and the config that goes with it.
#
# Searches /opt/models then $HOME/models (override with VLLM_MODELS_DIRS) and
# takes the first model directory it finds. A model directory is one holding a
# config.json, so a stray empty directory is not mistaken for weights.
#
# The config must be <script-dir>/<model-dir-name>.yaml. There is no fallback:
# serving a model under another model's tuning silently produces bad results,
# so a missing config is a hard error.
#
# Prints: <model-dir><TAB><config-path>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

read -r -a SEARCH_DIRS <<< "${VLLM_MODELS_DIRS:-/opt/models $HOME/models}"

MODEL_DIR=""
for dir in "${SEARCH_DIRS[@]}"; do
    [[ -d "$dir" ]] || continue
    while IFS= read -r -d '' candidate; do
        if [[ -f "$candidate/config.json" ]]; then
            MODEL_DIR="$candidate"
            break
        fi
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type d -print0 | sort -z)
    [[ -n "$MODEL_DIR" ]] && break
done

if [[ -z "$MODEL_DIR" ]]; then
    echo "error: no model found in: ${SEARCH_DIRS[*]}" >&2
    echo "       A model is a directory containing config.json. Fetch one with:" >&2
    echo "         bash bin/hf-download.sh <owner>/<model>" >&2
    exit 1
fi

MODEL_NAME="$(basename "$MODEL_DIR")"
CONFIG="$SCRIPT_DIR/$MODEL_NAME.yaml"

if [[ ! -f "$CONFIG" ]]; then
    echo "error: found model '$MODEL_NAME' at $MODEL_DIR, but no config for it." >&2
    echo "       Expected: $CONFIG" >&2
    echo "" >&2
    echo "       Configs that do exist:" >&2
    for existing in "$SCRIPT_DIR"/*.yaml; do
        [[ -f "$existing" ]] && echo "         $(basename "$existing")" >&2
    done
    echo "" >&2
    echo "       Copy the closest one to $MODEL_NAME.yaml and tune it for this" >&2
    echo "       model's size and quantisation — see TUNE.md." >&2
    exit 1
fi

printf '%s\t%s\n' "$MODEL_DIR" "$CONFIG"
