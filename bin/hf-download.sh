#!/bin/bash
set -euo pipefail

# Download a model from the Hugging Face Hub into the default HF cache
# (~/.cache/huggingface/hub, or $HF_HOME/hub, or $HF_HUB_CACHE if set).
#
# Prints the resulting snapshot path, which is what vllm/qwen-next.yaml's
# `model:` field expects. vLLM also accepts the bare repo id and will resolve
# it from this same cache.

usage() {
    cat <<'USAGE'
Usage: hf-download.sh <repo-id> [options]

Arguments:
  <repo-id>              e.g. Qwen/Qwen3-Next-80B-A3B-Instruct

Options:
  -r, --revision REF     Branch, tag or commit sha (default: main)
  -i, --include PATTERN  Only download matching files (repeatable)
  -e, --exclude PATTERN  Skip matching files (repeatable)
      --dry-run          Resolve and report, download nothing
  -h, --help             Show this message

Large repos often ship the same weights twice (.safetensors and .bin).
Excluding the duplicates can halve the transfer:
  hf-download.sh Qwen/Qwen3-Next-80B-A3B-Instruct --exclude '*.bin'

Set HF_TOKEN for gated or private repos.
USAGE
}

REPO_ID=""
REVISION="main"
DRY_RUN=0
INCLUDE=()
EXCLUDE=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -r|--revision) REVISION="${2:?--revision needs a value}"; shift 2 ;;
        -i|--include)  INCLUDE+=("${2:?--include needs a value}"); shift 2 ;;
        -e|--exclude)  EXCLUDE+=("${2:?--exclude needs a value}"); shift 2 ;;
        --dry-run)     DRY_RUN=1; shift ;;
        -h|--help)     usage; exit 0 ;;
        -*)            echo "error: unknown option: $1" >&2; usage >&2; exit 1 ;;
        *)
            if [[ -n "$REPO_ID" ]]; then
                echo "error: unexpected argument: $1" >&2
                exit 1
            fi
            REPO_ID="$1"; shift ;;
    esac
done

if [[ -z "$REPO_ID" ]]; then
    echo "error: no repo id given" >&2
    usage >&2
    exit 1
fi

if [[ "$REPO_ID" != */* ]]; then
    echo "error: '$REPO_ID' is not a repo id — expected the form <owner>/<model>" >&2
    exit 1
fi

if ! python3 -c 'import huggingface_hub' 2>/dev/null; then
    echo "error: the huggingface_hub Python package is not importable." >&2
    echo "       Install it into the environment you run this from:" >&2
    echo "         pip install huggingface_hub" >&2
    exit 1
fi

echo "repo     : $REPO_ID"
echo "revision : $REVISION"
[[ ${#INCLUDE[@]} -gt 0 ]] && echo "include  : ${INCLUDE[*]}"
[[ ${#EXCLUDE[@]} -gt 0 ]] && echo "exclude  : ${EXCLUDE[*]}"
echo ""

# Args go through argv, never interpolated into the Python source.
PYTHON_ARGS=("$REPO_ID" "$REVISION" "$DRY_RUN" "${#INCLUDE[@]}" "${INCLUDE[@]+"${INCLUDE[@]}"}" "${EXCLUDE[@]+"${EXCLUDE[@]}"}")

python3 - "${PYTHON_ARGS[@]}" <<'PYEOF'
import sys
from huggingface_hub import snapshot_download
from huggingface_hub.constants import HF_HUB_CACHE

repo_id, revision, dry_run, n_include = sys.argv[1], sys.argv[2], sys.argv[3] == "1", int(sys.argv[4])
rest = sys.argv[5:]
allow_patterns = rest[:n_include] or None
ignore_patterns = rest[n_include:] or None

print(f"cache    : {HF_HUB_CACHE}\n")

if dry_run:
    from huggingface_hub import HfApi
    info = HfApi().repo_info(repo_id, revision=revision, files_metadata=True)
    total = sum(f.size or 0 for f in info.siblings)
    print(f"resolved : {info.sha}")
    print(f"files    : {len(info.siblings)}")
    print(f"size     : {total / 1e9:.1f} GB (before include/exclude filtering)")
    print("\ndry run — nothing downloaded")
    sys.exit(0)

path = snapshot_download(
    repo_id=repo_id,
    revision=revision,
    allow_patterns=allow_patterns,
    ignore_patterns=ignore_patterns,
)
print(f"\nsnapshot : {path}")
PYEOF
