# self-hosted-llm

Systemd services and tooling for running a self-hosted LLM behind an OpenAI-compatible proxy, so that Claude Code (or any OpenAI/Anthropic-API client) can talk to it.

```
Claude Code CLI  ->  LiteLLM :4000  ->  vLLM :8000        (self-hosted Qwen-next)
                                    \-> Azure AI Foundry  (gpt-4.1-mini)
```

Two independent systemd units, each with an installer that generates the unit file with resolved paths:

| Directory | What it does |
|-----------|--------------|
| `bin/` | Helper scripts — `hf-download.sh` fetches model weights from Hugging Face |
| `vllm/` | Serves a local model as an OpenAI-compatible API on port 8000 |
| `litellm/` | Proxy on port 4000; maps Claude model names onto whichever backend is configured |
| `claude/` | Launches Claude Code pointed at the proxy, with MCP disabled |
| `test/` | Endpoint smoke tests for each tier |
| `monitor/` | Plan for GPU/host monitoring (not yet implemented) |

`TUNE.md` records why the vLLM tuning values are what they are, including which ones were tried and rejected.

## Why

Claude Code speaks the Anthropic API. LiteLLM translates that to whatever the backend speaks, and exposes the Claude model names (`claude-sonnet-4-6`, `claude-opus-5`, …) as aliases for a single upstream. Point `ANTHROPIC_BASE_URL` at the proxy and the CLI works unmodified against a self-hosted model.

## Quick start

```bash
# 0. Model weights (into the default HF cache; prints the snapshot path)
bash bin/hf-download.sh Qwen/Qwen3-Next-80B-A3B-Instruct --exclude '*.bin'
#    weights land in ~/models/<name>; vllm/<name>.yaml must exist to match

# 1. vLLM
bash vllm/install.sh
sudo sed -i "s|^VLLM_API_KEY=.*|VLLM_API_KEY=$(uuidgen)|" /etc/vllm/vllm.env
sudo systemctl start vllm

# 2. LiteLLM
conda env create -f litellm/environment.yaml
bash litellm/install.sh
sudoedit /etc/litellm/litellm.env      # set LITELLM_MASTER_KEY, QWEN_NEXT_URL, QWEN_NEXT_TOKEN
sudo systemctl start litellm

# 3. Claude Code
export LITELLM_MASTER_KEY=...          # same value as in the env file
bash claude/claude.sh
```

`start-services.sh` and `stop-services.sh` bring both units up and down in dependency order, waiting for each to report healthy.

See `vllm/README.md` and `litellm/README.md` for per-service detail.

## Secrets

Nothing sensitive is committed, and `.gitignore` excludes `*.env` and `*env.sh`. Credentials are read from the environment at runtime and shipped as templates:

- `vllm/vllm.env.example` -> `/etc/vllm/vllm.env`
- `litellm/litellm.env.example` -> `/etc/litellm/litellm.env`

Installers write both as mode 600, root-owned, and systemd loads them via `EnvironmentFile`. Both `serve.sh` scripts exit non-zero when their key is empty, so a missing secret fails loudly instead of silently serving an unauthenticated endpoint.

## Deployment assumptions

This is infrastructure for one specific setup, published as a worked example rather than a general-purpose tool. It assumes:

- Linux with systemd and sudo
- An NVIDIA GPU; the vLLM config is tuned for a dedicated single-user A100 80GB
- `conda` available for the LiteLLM environment
- `vllm/qwen3-next-80b-a3b-instruct.yaml` sets `host: 0.0.0.0`, which is only safe behind a firewall or cloud NSG restricting inbound access

Each service's `TODO.md` lists known gaps and workarounds still in place.
