#!/bin/bash
set -euo pipefail

# Download a model from the Hugging Face Hub into the default HF cache
# (~/.cache/huggingface/hub, or $HF_HOME/hub, or $HF_HUB_CACHE if set),
# then move the model files into ~/models/<dest-name> so they are ready
# for upload-model.sh. The HF cache entry is removed after the move.

usage() {
    cat <<'USAGE'
Usage: hf-download.sh <repo-id> [options]

Arguments:
  <repo-id>              e.g. Qwen/Qwen3-32B-AWQ

Options:
  -d, --dest-name NAME   Name for the directory under ~/models/ (default: repo
                         model slug lowercased, e.g. Qwen3-32B-AWQ -> qwen3-32b-awq)
  -r, --revision REF     Branch, tag or commit sha (default: main)
  -i, --include PATTERN  Only download matching files (repeatable)
  -e, --exclude PATTERN  Skip matching files (repeatable)
      --dry-run          Resolve and report, download nothing
  -h, --help             Show this message

Large repos often ship the same weights twice (.safetensors and .bin).
Excluding the duplicates can halve the transfer:
  hf-download.sh Qwen/Qwen3-32B-AWQ --exclude '*.bin'

Set HF_TOKEN for gated or private repos.
USAGE
}

REPO_ID=""
REVISION="main"
DRY_RUN=0
DEST_NAME=""
INCLUDE=()
EXCLUDE=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -d|--dest-name) DEST_NAME="${2:?--dest-name needs a value}"; shift 2 ;;
        -r|--revision)  REVISION="${2:?--revision needs a value}";   shift 2 ;;
        -i|--include)   INCLUDE+=("${2:?--include needs a value}");  shift 2 ;;
        -e|--exclude)   EXCLUDE+=("${2:?--exclude needs a value}");  shift 2 ;;
        --dry-run)      DRY_RUN=1; shift ;;
        -h|--help)      usage; exit 0 ;;
        -*)             echo "error: unknown option: $1" >&2; usage >&2; exit 1 ;;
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

# Derive dest name from repo model slug if not provided
if [[ -z "$DEST_NAME" ]]; then
    DEST_NAME=$(echo "${REPO_ID##*/}" | tr '[:upper:]' '[:lower:]' | tr '_' '-')
fi

MODELS_DIR="$HOME/models"
DEST_DIR="$MODELS_DIR/$DEST_NAME"

echo "repo     : $REPO_ID"
echo "revision : $REVISION"
echo "dest     : $DEST_DIR"
[[ ${#INCLUDE[@]} -gt 0 ]] && echo "include  : ${INCLUDE[*]}"
[[ ${#EXCLUDE[@]} -gt 0 ]] && echo "exclude  : ${EXCLUDE[*]}"
echo ""

# Use a temp file to capture the snapshot path from Python without altering output format
SNAP_FILE=$(mktemp)
trap 'rm -f "$SNAP_FILE"' EXIT

# Args go through argv, never interpolated into the Python source.
PYTHON_ARGS=("$REPO_ID" "$REVISION" "$DRY_RUN" "${#INCLUDE[@]}" "${INCLUDE[@]+"${INCLUDE[@]}"}" "${EXCLUDE[@]+"${EXCLUDE[@]}"}")

_HF_SNAP_FILE="$SNAP_FILE" python3 - "${PYTHON_ARGS[@]}" <<'PYEOF'
import sys, os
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

snap_file = os.environ.get('_HF_SNAP_FILE')
if snap_file:
    with open(snap_file, 'w') as f:
        f.write(path)
PYEOF

if [[ "$DRY_RUN" -eq 1 ]]; then
    exit 0
fi

SNAPSHOT_DIR=$(cat "$SNAP_FILE")

if [[ -z "$SNAPSHOT_DIR" || ! -d "$SNAPSHOT_DIR" ]]; then
    echo "error: could not determine snapshot path" >&2
    exit 1
fi

# Move model files into ~/models/<dest-name>. The HF snapshot dir holds named
# symlinks into blobs/ where the real files live. Resolve each symlink and mv
# the blob to the destination under the snapshot's filename — same filesystem
# so mv is a rename, no copy, no extra disk space.
if [[ -d "$DEST_DIR" ]]; then
    echo ""
    echo "note: $DEST_DIR already exists — skipping move (delete it first to re-download)"
else
    echo ""
    echo "Moving model files to $DEST_DIR ..."
    mkdir -p "$DEST_DIR"
    while IFS= read -r -d '' link; do
        fname=$(basename "$link")
        real=$(readlink -f "$link")
        mv "$real" "$DEST_DIR/$fname"
    done < <(find "$SNAPSHOT_DIR" -maxdepth 1 -type l -print0)
    # Only delete a path that really is the cache dir for one model: the strip
    # must have matched, and what remains must be a models--<owner>--<repo> dir.
    # Without this an unexpected snapshot path would leave HF_MODEL_CACHE equal
    # to SNAPSHOT_DIR, and the rm would take out the snapshot itself.
    HF_MODEL_CACHE="${SNAPSHOT_DIR%/snapshots/*}"
    if [[ "$HF_MODEL_CACHE" == "$SNAPSHOT_DIR" || "${HF_MODEL_CACHE##*/}" != models--* ]]; then
        echo "warning: $SNAPSHOT_DIR is not a models--*/snapshots/<sha> path" >&2
        echo "         leaving the HF cache untouched — remove it by hand if you want the space" >&2
    else
        rm -rf "$HF_MODEL_CACHE"
    fi
    echo "Done. Model ready at $DEST_DIR"
fi
