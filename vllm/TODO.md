# TODO

## Installation

- [x] Write a script to install vllm system-wide — `install-vllm.sh` builds a root-owned venv at `/opt/vllm` and symlinks `/usr/local/bin/vllm`. `install.sh` calls it when vllm is absent (`INSTALL_VLLM=auto|force|skip`). The unit still sets `PATH` to the venv's `bin` so vllm's child processes resolve their own deps.
- [ ] `hermes_tool_parser.py` `extract_tool_calls` (non-streaming path) silently drops tool calls when the model emits `<tool_call>\n</tool_call>` (bare newline, no JSON). Patched locally: strip + skip empty captures before `json.loads`, matching what `_extract_tool_call_jsons` already does in the streaming path. Will be lost on vllm upgrade — watch for an upstream fix and drop the patch then.

## Security

- [ ] Restrict network exposure: `host: 0.0.0.0` in the model configs binds to all interfaces. Bind to localhost and put a reverse proxy (nginx/caddy) in front for TLS termination if the endpoint is externally reachable. Currently relies on a cloud NSG for inbound restriction.

## Reliability

- [ ] Set `RestartMaxDelaySec` / `StartLimitIntervalSec` + `StartLimitBurst` to prevent a crash-loop from spinning forever.

## Observability

- [ ] Configure journal retention (`journald.conf`) or forward logs to a central sink so logs survive across reboots.
- [ ] Expose vLLM's Prometheus metrics endpoint and wire it into a monitoring stack.

## Configuration

- [x] Move the model path out of the YAML — `select-model.sh` discovers the model under `/opt/models` or `~/models` and pairs it with `<model-name>.yaml`, passing the path to vLLM positionally. The configs are now portable across machines with different mount points.
- [ ] Build a tuned config per model type. Only `qwen3-next-80b-a3b-instruct.yaml` exists, so every other model needs its YAML written before the installer will run. Each needs its own `gpu_memory_utilization`, `max_model_len` and `tool_call_parser` for the model's size, quantisation and chat template. The five machine/model pairings in `bin/README.txt` are the obvious set to write.
