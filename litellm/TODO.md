# TODO

## Security

- [ ] Serve the proxy over TLS, or keep it bound to `127.0.0.1`. The master key currently travels in clear text over the loopback interface, which is fine locally but not if `LITELLM_HOST` is ever widened.

## Installation

- [ ] Install litellm system-wide (e.g. into a shared venv under `/opt`) so the service doesn't depend on `conda run` for environment activation — same problem we hit with vllm's PATH.
- [ ] litellm 1.96.2 has a bug: it imports `get_flat_dependant` from `fastapi.dependencies.utils`, removed in FastAPI 0.140.7 (fastapi PR #16076). The fix (litellm PR #35773, merged Aug 9) replaces it with `get_flat_params` — already applied to the conda env manually. The patch will be lost if the conda env is rebuilt. Watch for a litellm release that includes PR #35773, then rebuild the env and drop this note.

## Reliability

- [ ] Add `After=vllm.service` and `Wants=vllm.service` to the unit when using the qwen-next config, so systemd brings up vLLM first. Consider a separate `litellm-qwen.service` override or a `ConditionPathExists` check.

## Configuration

- [ ] Consider a single active-config symlink (`config.yaml -> config.qwen-next.yaml`) instead of the `LITELLM_CONFIG` env var, to make switching backends a one-liner (`ln -sf`) without touching the env file.
