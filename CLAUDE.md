# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

All paths below are relative to the repository root.

## Architecture Overview

This is a three-tier LLM serving and proxying system:

1. **vLLM** (`vllm/`) — serves the Qwen-next model as an OpenAI-compatible API on port 8000
2. **LiteLLM** (`litellm/`) — proxies requests on port 4000, routing to vLLM or Azure Foundry backends
3. **Claude Code** — connects to the LiteLLM proxy via `ANTHROPIC_BASE_URL=http://localhost:4000`

Data flow: `Claude Code CLI → LiteLLM (localhost:4000) → vLLM (localhost:8000 or remote) or Azure Foundry`

## Secrets

No secrets are committed. Every credential is read from the environment at runtime:

| Variable | Used by | Purpose |
|----------|---------|---------|
| `VLLM_API_KEY` | `vllm/serve.sh` | Bearer token the vLLM endpoint requires |
| `LITELLM_MASTER_KEY` | both litellm configs, all clients | Key protecting the proxy itself |
| `QWEN_NEXT_URL` | `config.qwen-next.yaml` | Base URL of the vLLM endpoint, including `/v1` |
| `QWEN_NEXT_TOKEN` | `config.qwen-next.yaml` | Same value as `VLLM_API_KEY` on the vLLM host |
| `AZURE_GPT_API_BASE` | `config.gpt-4.1-mini.yaml` | Foundry resource endpoint |
| `AZURE_GPT_API_KEY` | `config.gpt-4.1-mini.yaml` | Foundry API key |

Templates live in `vllm/vllm.env.example` and `litellm/litellm.env.example`. The installers copy these to `/etc/vllm/vllm.env` and `/etc/litellm/litellm.env` (mode 600, root-owned) and systemd loads them via `EnvironmentFile`.

`.gitignore` excludes `*.env` and `*env.sh`. Never commit a real env file — use the `.example` variants. Both `serve.sh` scripts refuse to start when their key is empty, so a missing secret fails loudly instead of serving unauthenticated.

## Key Commands

### Start the full Claude Code + LiteLLM stack
```bash
export LITELLM_MASTER_KEY=...   # must match the proxy config

# Qwen-next backend
bash litellm/lite-me.sh config.qwen-next.yaml

# Azure GPT-4.1-mini backend
bash litellm/lite-me.sh config.gpt-4.1-mini.yaml
```
`lite-me.sh` kills stale litellm on port 4000, starts litellm via conda bound to `127.0.0.1`, waits for `/health/liveliness`, unsets `ANTHROPIC_*`/`CLAUDE_*` env vars, sets `ANTHROPIC_BASE_URL` and `ANTHROPIC_API_KEY`, then launches Claude Code with an empty MCP config. It cleans up litellm on exit.

### Download model weights
```bash
bash bin/hf-download.sh <owner>/<model> [--revision REF] [--exclude '*.bin']
```
Downloads into the default HF cache (`$HF_HUB_CACHE`, else `$HF_HOME/hub`, else `~/.cache/huggingface/hub`), then stages the snapshot under `~/models/<dest-name>` where `select-model.sh` will find it. Uses `huggingface_hub.snapshot_download` rather than the `hf` CLI. `--dry-run` reports the resolved commit and total size without downloading. Set `HF_TOKEN` for gated repos.

### Start vLLM model server
```bash
source vllm/env.sh        # local, gitignored; exports VLLM_API_KEY
bash vllm/serve.sh
```

Or as a managed service: `bash vllm/install.sh && sudo systemctl start vllm`.

`vllm/install.sh` installs the runtime first when `vllm` is missing from `PATH`, by calling `vllm/install-vllm.sh` (root-owned venv at `/opt/vllm`, symlinked to `/usr/local/bin/vllm`). Control with `INSTALL_VLLM=auto|force|skip`; pin a release with `VLLM_VERSION`.

### Verify endpoints
```bash
curl http://localhost:4000/health/liveliness          # LiteLLM health
curl http://localhost:4000/v1/models \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY"      # available models via proxy
bash test/test-vllm-endpoint.sh                       # upstream vLLM chat completion
```

### LiteLLM conda environment
```bash
# Create (first time)
conda env create -f litellm/environment.yaml

# Run litellm manually
conda run -n litellm litellm --config <config-file> --host 127.0.0.1 --port 4000
```

## Configuration Files

| File | Purpose |
|------|---------|
| `litellm/config.qwen-next.yaml` | Routes Claude model names to the vLLM backend at `$QWEN_NEXT_URL` |
| `litellm/config.gpt-4.1-mini.yaml` | Routes to Azure Foundry gpt-4.1-mini at `$AZURE_GPT_API_BASE` |
| `vllm/qwen3-next-80b-a3b-instruct.yaml` | vLLM server config, named for its model directory — see table below |
| `litellm/environment.yaml` | Conda env: Python 3.11 + `litellm[proxy]` |
| `TUNE.md` | Why the vLLM tuning values are what they are |

## LiteLLM Proxy Details

- **Auth:** `master_key` resolves from `LITELLM_MASTER_KEY`; clients send it as the bearer token
- **Bind address:** defaults to `127.0.0.1` via `LITELLM_HOST`. Only widen this if the proxy is behind a firewall or reverse proxy — it fronts upstream credentials
- **Models exposed:** `claude-sonnet-4-6`, `claude-haiku-4-5`, `claude-opus-5`, `claude-fable-5` all alias the same backend, so Claude Code works without model overrides
- **Switching backends:** set `LITELLM_CONFIG` in the env file

## Qwen-next vLLM Notes

- The model is discovered by `vllm/select-model.sh`: first directory containing a `config.json` under `/opt/models` then `~/models` (override with `VLLM_MODELS_DIRS`). Its config must be `vllm/<model-dir-name>.yaml` — a missing config is a hard error, not a fallback. `install.sh` resolves both and bakes them into the unit as `VLLM_MODEL_DIR` / `VLLM_CONFIG`
- Tool calling uses the `qwen3_xml` parser (`tool_call_parser` in the config)
- Prefix caching and chunked prefill enabled

Current tuning, for a dedicated single-user A100 80GB (see `TUNE.md` for rationale):

| Field | Value |
|-------|-------|
| `gpu_memory_utilization` | `0.98` |
| `max_model_len` | `131072` |
| `max_num_batched_tokens` | `65536` |
| `max_num_seqs` | `8` |
| `tool_call_parser` | `qwen3_xml` |

`host: 0.0.0.0` in the model config binds all interfaces. That is only safe behind a firewall or NSG that restricts inbound access — see `vllm/TODO.md`.
