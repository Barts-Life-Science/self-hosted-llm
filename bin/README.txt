Testing the HF download:

# size + resolved commit, no download
./hf-download.sh openai-community/gpt2 --dry-run

# real download, tiny — only two small JSON files
./hf-download.sh openai-community/gpt2 --include 'config.json' --include 'tokenizer.json'

# everything except weights
./hf-download.sh openai-community/gpt2 --exclude '*.safetensors' --exclude '*.bin' --exclude '*.h5' --exclude '*.msgpack'


# 1. Standard_NV36ads_A10_v5 — qwen3-32b, INT4  (19.3 GB / 24 GB)
./hf-download.sh Qwen/Qwen3-32B-AWQ -r 0499c3ac

# 2. Standard_NC24ads_A100_v4 — qwen3-32b, FP16  (65.5 GB / 80 GB)
./hf-download.sh Qwen/Qwen3-32B -r 9216db57

# 3. Standard_NC48ads_A100_v4 — qwen3-235b-a22b, INT4  (124.1 GB / 160 GB)
./hf-download.sh QuantTrio/Qwen3-235B-A22B-Instruct-2507-AWQ -r 96548f65

# 4. Standard_NC96ads_A100_v4 — glm-4-6, INT4  (196.8 GB / 320 GB)
./hf-download.sh QuantTrio/GLM-4.6-AWQ -r 3a3cbf64

# 5. Standard_ND96isr_H100_v5 — nemotron-ultra-253b, FP8  (257.6 GB / 640 GB)
./hf-download.sh nvidia/Llama-3_1-Nemotron-Ultra-253B-v1-FP8 -r 069d3581

Revisions are the current head shas — pin them so a re-pull can't silently change weights. Drop -r for latest.

Gap: cache layout vs upload-model.sh

hf-download.sh writes to the HF cache (~/.cache/huggingface/hub/models--<owner>--<repo>/snapshots/<sha>).
upload-model.sh expects $HOME/models/<model_name>. So per model:

SNAP=$(bash bin/hf-download.sh Qwen/Qwen3-32B-AWQ -r 0499c3ac | awk '/^snapshot/{print $3}')
mkdir -p ~/models && cp -rL "$SNAP" ~/models/qwen3-32b

-L matters — the snapshot dir is symlinks into blobs/, and azcopy sync won't follow them.

