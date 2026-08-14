# TODO

## Installation

- [ ] Write a script to install vllm system-wide (e.g. into `/usr/local/bin` or a shared venv under `/opt`) so the service doesn't depend on a user's local Python environment and `PATH` injection isn't needed in the unit file.
- [ ] `hermes_tool_parser.py` `extract_tool_calls` (non-streaming path) silently drops tool calls when the model emits `<tool_call>\n</tool_call>` (bare newline, no JSON). Patched locally: strip + skip empty captures before `json.loads`, matching what `_extract_tool_call_jsons` already does in the streaming path. Will be lost on vllm upgrade — watch for an upstream fix and drop the patch then.

## Security

- [ ] Restrict network exposure: `host: 0.0.0.0` in `qwen-next.yaml` binds to all interfaces. Bind to localhost and put a reverse proxy (nginx/caddy) in front for TLS termination if the endpoint is externally reachable. Currently relies on a cloud NSG for inbound restriction.

## Reliability

- [ ] Set `RestartMaxDelaySec` / `StartLimitIntervalSec` + `StartLimitBurst` to prevent a crash-loop from spinning forever.

## Observability

- [ ] Configure journal retention (`journald.conf`) or forward logs to a central sink so logs survive across reboots.
- [ ] Expose vLLM's Prometheus metrics endpoint and wire it into a monitoring stack.

## Configuration

- [ ] Move the model path out of `qwen-next.yaml` into `vllm.env` (or a separate var file) so the same config file works across machines with different model mount points.
