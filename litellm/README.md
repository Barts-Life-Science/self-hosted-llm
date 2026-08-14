# LiteLLM proxy service

Runs an OpenAI-compatible proxy on port 4000, routing to either the local vLLM server or Azure Foundry backends. Managed by systemd.

## Prerequisites

- Linux with systemd and sudo access
- The `litellm` conda environment created from `environment.yaml`:
  ```bash
  conda env create -f environment.yaml
  ```
- Backend reachable (vLLM on port 8000 for qwen-next, or Azure credentials for gpt-4.1-mini)

## Install

```bash
chmod +x install.sh serve.sh
./install.sh
```

Set the required secret in `/etc/litellm/litellm.env` (the installer will remind you which one), then start:

```bash
sudo systemctl start litellm
```

**Install as a different user:**
```bash
SERVICE_USER=litellm-svc ./install.sh
```

## Configuration

### Secrets — `/etc/litellm/litellm.env`

No secrets are committed. The installer copies `litellm.env.example` to `/etc/litellm/litellm.env` (mode 600, owned by root) and lists any values still blank. Edit it to set secrets and switch configs:

| Variable | Purpose |
|----------|---------|
| `LITELLM_CONFIG` | Config file to load (relative to `litellm/` dir, or absolute path) |
| `LITELLM_HOST` | Bind address (default: `127.0.0.1`) |
| `LITELLM_PORT` | Listening port (default: `4000`) |
| `LITELLM_MASTER_KEY` | Key clients must present to the proxy — generate with `uuidgen` |
| `QWEN_NEXT_URL` | Base URL of the vLLM endpoint, including `/v1` |
| `QWEN_NEXT_TOKEN` | Bearer token for that endpoint (same value as `VLLM_API_KEY` on the vLLM host) |
| `AZURE_GPT_API_BASE` | Azure Foundry resource endpoint |
| `AZURE_GPT_API_KEY` | Azure Foundry API key |

Restart after changes: `sudo systemctl restart litellm`

`serve.sh` exits non-zero if `LITELLM_MASTER_KEY` is empty. Both configs resolve `master_key` from it, so starting without one would leave the proxy — and the upstream credentials it holds — open to anyone who can reach the port.

The proxy binds `127.0.0.1` by default. Only widen `LITELLM_HOST` if it sits behind a firewall or reverse proxy.

### Switching backends

Change `LITELLM_CONFIG` in `/etc/litellm/litellm.env`:

| Value | Backend |
|-------|---------|
| `config.qwen-next.yaml` | vLLM endpoint at `$QWEN_NEXT_URL` (needs `QWEN_NEXT_TOKEN`) |
| `config.gpt-4.1-mini.yaml` | Azure Foundry GPT-4.1-mini (needs `AZURE_GPT_API_BASE` + `AZURE_GPT_API_KEY`) |

## Service management

```bash
sudo systemctl start litellm
sudo systemctl stop litellm
sudo systemctl restart litellm
systemctl status litellm
journalctl -u litellm -f           # live logs
journalctl -u litellm --since -1h  # last hour
```

## Verify

```bash
curl http://localhost:4000/health/liveliness
curl http://localhost:4000/v1/models -H "Authorization: Bearer $LITELLM_MASTER_KEY"
```

`/health/liveliness` is unauthenticated; everything under `/v1` requires the master key.

## Connecting Claude Code

Point Claude Code at the proxy by setting these before launching it:

```bash
export ANTHROPIC_BASE_URL=http://localhost:4000
export ANTHROPIC_API_KEY="$LITELLM_MASTER_KEY"
claude
```

`../claude/claude.sh` does this for an already-running service. `lite-me.sh` additionally starts and tears down its own litellm instance. Both disable MCP for sandboxed sessions, and both refuse to run if `LITELLM_MASTER_KEY` is unset.

## Uninstall

```bash
sudo systemctl disable --now litellm
sudo rm /etc/systemd/system/litellm.service
sudo rm -rf /etc/litellm
sudo systemctl daemon-reload
```
