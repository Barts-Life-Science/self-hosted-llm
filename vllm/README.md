# vLLM service

Runs the qwen-next model as an OpenAI-compatible API on port 8000, managed by systemd.

## Prerequisites

- Linux with systemd and sudo access
- NVIDIA GPU with CUDA drivers installed
- `python3` with the `venv` module (`sudo apt-get install -y python3-venv`)
- Model weights at the path set by `model:` in `qwen-next.yaml` — fetch them with `../bin/hf-download.sh <owner>/<model>`, which prints the snapshot path to use

## Install

```bash
chmod +x install.sh install-vllm.sh serve.sh
./install.sh
sudo systemctl start vllm
```

`install.sh` installs vllm itself if it is not already on `PATH`, then registers and enables the service. It does not start the service, so you can verify configuration first.

### The vllm runtime — `install-vllm.sh`

Installs vllm into a root-owned venv at `/opt/vllm` and symlinks `/usr/local/bin/vllm` to it, so the service does not depend on any user's Python environment. Run it directly to install or upgrade the runtime on its own. It pulls several GB (vllm plus CUDA-enabled torch wheels).

| Variable | Default | Purpose |
|----------|---------|---------|
| `VENV_DIR` | `/opt/vllm` | Where the venv is created |
| `BIN_LINK` | `/usr/local/bin/vllm` | Symlink placed on `PATH` |
| `PYTHON` | `python3` | Interpreter used to build the venv |
| `VLLM_VERSION` | — | Pin a release, e.g. `VLLM_VERSION=0.11.0` |
| `VLLM_PIP_ARGS` | — | Extra pip flags, e.g. `--extra-index-url ...` |

`install.sh` controls this step with `INSTALL_VLLM`:

```bash
INSTALL_VLLM=auto  ./install.sh   # default — install only if vllm is missing
INSTALL_VLLM=force ./install.sh   # install or upgrade the runtime, then the service
INSTALL_VLLM=skip  ./install.sh   # service only; use the vllm already on PATH
```

`install-vllm.sh` refuses to overwrite `/usr/local/bin/vllm` if it exists as a real file rather than a symlink. Upgrading the venv replaces vllm's site-packages, so any local patches to vllm source (see `TODO.md`) are lost and must be reapplied.

**Install as a different user:**
```bash
SERVICE_USER=vllm-svc ./install.sh
```

**Use a different env file path:**
```bash
ENV_FILE=/run/secrets/vllm.env ./install.sh
```

## Configuration

### API key — `/etc/vllm/vllm.env`

No key is committed. The installer copies `vllm.env.example` to `/etc/vllm/vllm.env` (mode 600, owned by root) and warns if the key is still blank. Set it before starting:

```bash
sudo sed -i "s|^VLLM_API_KEY=.*|VLLM_API_KEY=$(uuidgen)|" /etc/vllm/vllm.env
sudo systemctl restart vllm
```

`serve.sh` exits non-zero if `VLLM_API_KEY` is empty, rather than starting an endpoint that accepts unauthenticated requests.

If `/etc/vllm/vllm.env` already exists the installer leaves it untouched. To rotate, edit that file and restart.

For local (non-systemd) runs, `serve.sh` reads the variable from the environment; the gitignored `vllm/env.sh` is a convenient place to export it.

### Model and server settings — `qwen-next.yaml`

Tuned for a dedicated single-user A100 80GB. See `../TUNE.md` for the reasoning behind each value.

| Field | Value | Notes |
|-------|-------|-------|
| `model` | — | Path to model weights; change to match your machine |
| `port` | `8000` | Listening port |
| `host` | `0.0.0.0` | All interfaces — safe only behind a firewall/NSG |
| `max_model_len` | `131072` | Max context length (tokens) |
| `gpu_memory_utilization` | `0.98` | Fraction of GPU VRAM to use |
| `max_num_batched_tokens` | `65536` | Prefill batch budget |
| `max_num_seqs` | `8` | Max concurrent sequences |
| `tool_call_parser` | `qwen3_xml` | Tool-call format emitted by the model |

After editing `qwen-next.yaml`, restart the service. No reinstall needed — `serve.sh` resolves the config path relative to itself.

## Service management

```bash
sudo systemctl start vllm
sudo systemctl stop vllm
sudo systemctl restart vllm
systemctl status vllm
journalctl -u vllm -f          # live logs
journalctl -u vllm --since -1h  # last hour
```

The service restarts automatically on failure after 30 seconds. Model loading can take several minutes; the start timeout is 360 seconds and an `ExecStartPost` probe polls `/health` until the model is loaded.

## Verify

```bash
curl http://localhost:8000/v1/models \
  -H "Authorization: Bearer $(grep VLLM_API_KEY /etc/vllm/vllm.env | cut -d= -f2)"
```

## Uninstall

```bash
sudo systemctl disable --now vllm
sudo rm /etc/systemd/system/vllm.service
sudo rm -rf /etc/vllm
sudo systemctl daemon-reload

# also remove the runtime installed by install-vllm.sh
sudo rm -f /usr/local/bin/vllm
sudo rm -rf /opt/vllm
```
