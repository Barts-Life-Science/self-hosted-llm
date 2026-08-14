# vLLM Tuning Guide

A step-by-step process for tuning a `vllm/<model-name>.yaml` to match the hardware it runs on. The worked example throughout is `vllm/qwen3-next-80b-a3b-instruct.yaml`.
Work through each section in order: gather facts first, then decide, then apply and verify.

---

## 0. Why you must verify parameters before applying them

When this guide was first used, two parameters were applied that vLLM 0.23.0 does not
recognise:

- `swap_space` — existed from vLLM's early versions, heavily documented. Renamed to
  `kv_offloading_size` when the KV offloading subsystem was rearchitected. The rename
  happened close to the AI assistant's training cutoff, so training data contained
  the old name but not the change.

- `num_scheduler_steps` — added in vLLM 0.4.2 (late 2024) for multi-step decoding,
  appeared widely in tuning guides, then removed when async scheduling replaced the
  mechanism. Training data captured the "use this knob" phase, not the "it's gone" phase.

Both failures share the same root cause: parameters were applied from memory without
first checking the installed version's help output. vLLM's API changes frequently —
parameters are renamed, replaced, or removed between minor versions.

**The fix is to always run Step 2 before editing the YAML.** Do not rely on any
external source (docs, guides, or an AI assistant) for exact parameter names. The
only authoritative source is `vllm serve --help=all` on the machine you are tuning.

If vLLM rejects a parameter with `unrecognised arguments`, find the replacement:

```bash
# Search for the concept, not the old name:
vllm serve --help=all 2>&1 | grep -i "swap\|offload\|scheduler.step"
# Or browse the relevant config section:
vllm serve --help=CacheConfig
vllm serve --help=SchedulerConfig
```

---

## 1. Gather hardware facts

```bash
# GPU: model, total VRAM, currently free VRAM
nvidia-smi --query-gpu=name,memory.total,memory.free --format=csv,noheader

# System RAM and swap
free -h

# CPU cores
nproc

# vLLM version (determines which parameters exist)
vllm --version

# Model size on disk
du -sh ~/models/qwen3-next-80b-a3b-instruct
```

Write down: GPU VRAM (GiB), system RAM (GiB), vLLM version.
These drive every decision below.

---

## 2. Check which parameters this vLLM version supports

Parameter names change between versions. Always verify before editing the YAML.

```bash
# Browse by config group — the most relevant ones:
vllm serve --help=CacheConfig
vllm serve --help=SchedulerConfig
vllm serve --help=ParallelConfig

# Or dump everything at once and grep:
vllm serve --help=all 2>&1 | grep -E "^  --" | less

# Look up a specific flag by name (accepts - or _):
vllm serve --help=gpu-memory-utilization
vllm serve --help=kv-offloading-size
```

Key things to check:
- Does `--swap-space` exist, or is it `--kv-offloading-size`? (renamed in newer builds)
- Does `--num-scheduler-steps` exist, or is it `--async-scheduling`?
- Does `--max-num-seqs` exist under SchedulerConfig?

---

## 3. Decide GPU memory utilization

`gpu_memory_utilization` controls what fraction of VRAM vLLM claims for the KV cache
(the rest is already used by model weights).

| Deployment | Recommended |
|---|---|
| Shared GPU, multiple processes | 0.85–0.90 |
| Dedicated VM, single vLLM instance | 0.95–0.98 |
| Dedicated VM + you want headroom for OOM recovery | 0.95 |

Check how much VRAM the model weights actually consume, then confirm there is enough
left over for a useful KV cache:

```bash
# After vLLM starts, check actual VRAM usage:
nvidia-smi --query-gpu=memory.used,memory.free --format=csv,noheader

# vLLM logs report KV cache blocks at startup — look for a line like:
# "GPU blocks: 4096, CPU blocks: 0"
journalctl -u vllm --no-pager | grep -E "(blocks|KV cache|memory)" | tail -20
```

Rule of thumb: if GPU blocks < 500 after startup, lower `gpu_memory_utilization`
or reduce `max_model_len`.

---

## 4. Decide max_model_len and max_num_batched_tokens

`max_model_len` caps the context window. Longer = more VRAM consumed by the KV cache.

```bash
# Check the model's native context length:
cat ~/models/qwen3-next-80b-a3b-instruct/config.json | python3 -c \
  "import json,sys; c=json.load(sys.stdin); print(c.get('max_position_embeddings') or c.get('seq_length'))"
```

Set `max_model_len` to the model's native max unless VRAM forces you lower.

`max_num_batched_tokens` is the token budget per scheduler step across all concurrent
sequences. A good starting value: `max_model_len / 2` or the full value if VRAM allows.

| Use case | Guidance |
|---|---|
| Interactive / low latency | Lower value (32768) — shorter steps, faster first-token |
| Throughput / batch workloads | Higher value (65536+) — fills the GPU each step |

---

## 5. Decide max_num_seqs

`max_num_seqs` limits how many requests are in-flight simultaneously.

| Use case | Guidance |
|---|---|
| Single interactive user | 4–8 — prevents memory fragmentation, prioritises latency |
| Small team (2–5 users) | 16–32 |
| Batch / API throughput | 64–128 (watch OOM) |

For a single user this is the most impactful latency knob. Lowering it means fewer
partially-decoded sequences competing for KV cache blocks.

---

## 6. Decide KV cache CPU offloading

Offloading spills KV cache blocks to CPU RAM when GPU is full, allowing longer
effective context at the cost of extra latency on cache misses.

```bash
# Check the parameter name for this vLLM version:
vllm serve --help=CacheConfig 2>&1 | grep -A3 offload
```

- vLLM ≥ 0.20 (approx): `kv_offloading_size: <GiB>`  
- Older builds: `swap_space: <GiB>`

Rules for sizing the CPU offload buffer:
- Must fit in free system RAM (leave 20–30 GiB for the OS and model loading)
- Only useful if `max_model_len` is large enough that GPU KV cache can fill up
- 32 GiB is a reasonable ceiling on a 216 GiB RAM machine

```bash
# Check free RAM before deciding:
free -h
```

Set to `0` (or omit) if you never expect to exceed the GPU KV cache capacity.

---

## 7. Decide async scheduling / scheduler steps

In vLLM 0.23+, async scheduling is enabled by default and overlaps CPU scheduling
with GPU decode. No explicit config is needed unless you want to disable it.

```bash
# Confirm it is on by default:
vllm serve --help=async-scheduling
```

Older vLLM builds (pre-0.20 approx) used `num_scheduler_steps` instead. Check
`--help=SchedulerConfig` to see which name your version uses.

---

## 8. Apply and validate

Edit `vllm/qwen3-next-80b-a3b-instruct.yaml` with your chosen values, then:

```bash
# Dry-run: does vLLM accept the config without errors?
source vllm/env.sh
vllm serve --config vllm/qwen3-next-80b-a3b-instruct.yaml --api-key test --help 2>&1 \
  | grep -i "unrecognized\|error\|invalid" | head -10
# If that grep returns nothing, the config parsed cleanly.

# Apply via the service:
sudo systemctl restart vllm

# Watch startup — look for weight loading, KV block count, "Application startup complete":
journalctl -u vllm -f

# Confirm health:
curl -sf http://localhost:8000/health && echo "healthy"

# Check KV cache allocation and block count:
journalctl -u vllm --no-pager | grep -E "(blocks|KV cache|memory)" | tail -20

# Run the full test suite:
bash test/test-litellm-endpoint.sh
bash test/test-claude.sh
```

If vLLM fails with `unrecognized arguments`, check the parameter name with
`vllm serve --help=<flag-name>` before re-applying.

---

## 9. Benchmark (optional)

```bash
# Tokens-per-second on a known prompt, via the litellm proxy:
source vllm/env.sh
time curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer anything" \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen-next","max_tokens":512,"messages":[{"role":"user","content":"Write a detailed explanation of how transformers work."}]}' \
  | python3 -c "import json,sys; r=json.load(sys.stdin); u=r['usage']; print(f\"{u['completion_tokens']} tokens, {u['completion_tokens']/r.get('elapsed',1):.0f} t/s\")" 2>/dev/null \
  || echo "(pipe the raw JSON through jq to inspect manually)"

# Check GPU utilisation while a request is running:
watch -n1 'nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader'
```

---

## Current config (`vllm/qwen3-next-80b-a3b-instruct.yaml`) and rationale

| Parameter | Value | Why |
|---|---|---|
| `gpu_memory_utilization` | 0.98 | Dedicated VM, nothing else uses the GPU |
| `max_model_len` | 131072 | Model's native 128K context |
| `max_num_batched_tokens` | 65536 | Half context — balances TTFT and throughput |
| `max_num_seqs` | 8 | Single user — minimises KV cache fragmentation |
| `kv_offloading_size` | 32 | 32 GiB CPU spill for long contexts (216 GiB RAM available) |
| `enable_prefix_caching` | true | Saves KV recompute on repeated system prompts |
| `enable_chunked_prefill` | true | Interleaves long prefills with decodes |
| `tool_call_parser` | qwen3_xml | Model outputs `<function=…>` XML, not JSON |
