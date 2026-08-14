# GPU Monitor Plan

## Context

Single Azure VM (AMD EPYC 24-core, NVIDIA A100 80GB PCIe) to be monitored at 1-minute resolution with weeks-to-months of historical data retained outside the VM, accessible after VM shutdown or destruction.

---

## Decision 1: Monitoring stack

**Options considered**

| Option | Summary | Pro | Con |
|--------|---------|-----|-----|
| Azure Monitor | Hypervisor-level CPU built-in; GPU via custom metrics API | Zero setup for CPU | GPU is second-class (DIY collection script, 30-day retention, custom metric cost); no DCGM-level detail |
| Prometheus + DCGM + Grafana | Industry-standard stack, runs on VM | Full GPU telemetry (SM util, memory BW, tensor cores); arbitrary retention; rich dashboards | Self-managed |

**Decision: Prometheus + DCGM exporter (node_exporter for CPU, dcgm-exporter for GPU)**

---

## Decision 2: Persistence (surviving VM destruction)

**Options considered**

| Option | Summary | Pro | Con |
|--------|---------|-----|-----|
| Grafana Cloud free tier | Prometheus remote_write to hosted SaaS | Zero infra | External SaaS; 14-day retention cap; ruled out |
| Azure Monitor Managed Prometheus | remote_write to Azure-managed Prometheus | 18-month retention; fully managed | ~$3/month ingestion + $65/month Managed Grafana Standard; GPU metrics still second-class in portal |
| Thanos + Azure Blob Storage | Thanos sidecar uploads TSDB blocks to Blob every 2h | Unlimited retention at blob prices (~$0/month data); ~$20/month flat (small VM); OSS Grafana = full features for free | One extra VM to manage; 2-hour upload cadence (up to 2h data loss on hard crash) |
| Blob snapshot exports | Cron job exports CSV/Parquet to Blob | Simplest | No live dashboard; lose data between snapshots; awkward for time-series exploration |

**Decision: Thanos + Azure Blob Storage (~$20/month total)**

Architecture:
- GPU VM runs: Prometheus, Thanos sidecar (uploads TSDB blocks to Blob every 2h)
- Small persistent VM (Standard_B2s) runs: Thanos Query, Grafana OSS
- Thanos Query reads from Blob — survives GPU VM destruction

---

## Decision 3: Visualisation

**Options considered**

| Option | Summary | Pro | Con |
|--------|---------|-----|-----|
| Azure Managed Grafana Essential | Free tier, Azure-hosted | $0 | No alerting; limited plugins; tied to Azure Monitor data source |
| Azure Managed Grafana Standard | Full Grafana, Azure-hosted | Fully managed | ~$65/month |
| Self-hosted Grafana OSS on small VM | Full Grafana, self-managed | Free; full features incl. alerting | One more service to run (co-located with Thanos Query) |

**Decision: Self-hosted Grafana OSS on the Thanos VM**

---

## Decision 4: Authentication and RBAC

**Options considered**

| Option | Summary | Pro | Con |
|--------|---------|-----|-----|
| Grafana OSS + Entra ID | OAuth2/OIDC SSO; folder-level permissions mapped from Entra groups | Free; SSO; good enough for team separation | Data source not restricted — users can query across team boundaries in Explore |
| Grafana Enterprise | Fine-grained RBAC, data source query restrictions | Hard enforcement | ~$200+/month |
| Per-team Grafana instances | Separate Grafana + Thanos per team | Hard enforcement, stays OSS | More infra |

**Decision: Grafana OSS + Entra ID SSO, folder-level RBAC**

- Entra ID groups mapped to Grafana teams
- Each team's dashboards in a dedicated folder with folder-level Viewer permission
- Separation is by convenience, not enforcement
- If hard enforcement is needed later: per-team Grafana instances (not Enterprise license)

---

## Metrics collected

### node_exporter (CPU & system)

| Category | Metrics |
|----------|---------|
| CPU | Per-core utilization by mode: `user`, `system`, `iowait`, `steal`, `idle` — all 24 cores (`node_cpu_seconds_total`) |
| Memory | Total / free / available / cached / buffers / swap used (`node_memory_*`) |
| Load | `node_load1`, `node_load5`, `node_load15` |
| Disk I/O | Read/write bytes and ops/sec per device, I/O wait time (`node_disk_*`) |
| Network | RX/TX bytes, packets, errors per interface (`node_network_*`) |
| Filesystem | Size / available / used per mount point (`node_filesystem_*`) |

### dcgm-exporter (GPU)

All metrics appear once per GPU, labeled `gpu="0"`, `gpu="1"`, etc.

**Standard metrics — always available**

| Category | Metrics |
|----------|---------|
| Utilization | SM (compute) util %, memory copy engine %, encoder %, decoder % (`DCGM_FI_DEV_GPU_UTIL`, `DCGM_FI_DEV_MEM_COPY_UTIL`, `DCGM_FI_DEV_ENC_UTIL`, `DCGM_FI_DEV_DEC_UTIL`) |
| VRAM | Used / free / total MB (`DCGM_FI_DEV_FB_USED`, `DCGM_FI_DEV_FB_FREE`) |
| Temperature | GPU die temperature °C (`DCGM_FI_DEV_GPU_TEMP`) |
| Power | Current draw W, cumulative energy J, power limit (`DCGM_FI_DEV_POWER_USAGE`, `DCGM_FI_DEV_TOTAL_ENERGY_CONSUMPTION`, `DCGM_FI_DEV_POWER_MGMT_LIMIT`) |
| Clocks | SM clock MHz, memory clock MHz (`DCGM_FI_DEV_SM_CLOCK`, `DCGM_FI_DEV_MEM_CLOCK`) |
| PCIe | TX/RX throughput, replay counter (`DCGM_FI_DEV_PCIE_TX_THROUGHPUT`, `DCGM_FI_DEV_PCIE_RX_THROUGHPUT`, `DCGM_FI_DEV_PCIE_REPLAY_COUNTER`) |
| NVLink | Total TX/RX bandwidth — relevant if 2 GPUs are NVLink-connected (`DCGM_FI_DEV_NVLINK_BANDWIDTH_TOTAL`) |
| ECC errors | Single-bit (corrected) and double-bit (uncorrected) errors, volatile and aggregate, retired pages (`DCGM_FI_DEV_ECC_SBE_VOL_TOTAL`, `DCGM_FI_DEV_ECC_DBE_VOL_TOTAL`, `DCGM_FI_DEV_RETIRED_SBE`, `DCGM_FI_DEV_RETIRED_DBE`) |
| XID errors | GPU-level error event counter (`DCGM_FI_DEV_XID_ERRORS`) |

**Profiling metrics — enabled in scrape config (free; one consumer at a time)**

These reveal *why* a GPU is busy — whether compute-bound, memory-bandwidth-bound, or idle between kernels. Key for ML training efficiency analysis.

| Metric | Meaning |
|--------|---------|
| `DCGM_FI_PROF_GR_ENGINE_ACTIVE` | Fraction of time compute engine is active |
| `DCGM_FI_PROF_SM_ACTIVE` | Fraction of SMs with at least one active warp — true compute utilization |
| `DCGM_FI_PROF_SM_OCCUPANCY` | Warp occupancy — how well-packed the SMs are |
| `DCGM_FI_PROF_PIPE_TENSOR_ACTIVE` | Tensor core utilization — primary ML training efficiency indicator |
| `DCGM_FI_PROF_DRAM_ACTIVE` | HBM memory bandwidth utilization |
| `DCGM_FI_PROF_PIPE_FP64_ACTIVE` | FP64 pipe utilization |
| `DCGM_FI_PROF_PIPE_FP16_ACTIVE` | FP16 pipe utilization |
| `DCGM_FI_PROF_NVLINK_TX_BYTES` | NVLink inter-GPU TX bytes |
| `DCGM_FI_PROF_NVLINK_RX_BYTES` | NVLink inter-GPU RX bytes |
| `DCGM_FI_PROF_PCIE_TX_BYTES` | PCIe host↔GPU TX bytes |
| `DCGM_FI_PROF_PCIE_RX_BYTES` | PCIe host↔GPU RX bytes |

### Interpreting GPU profiling metrics

The A100 has 108 SMs (Streaming Multiprocessors — the parallel compute units). Each SM executes warps: fixed groups of 32 threads that run in lockstep. The profiling metrics expose how well the hardware is actually being used, not just whether it is nominally "busy".

**Healthy ML training pattern**
- `SM_ACTIVE` and `PIPE_TENSOR_ACTIVE` high (>80%) during forward/backward passes — tensor cores doing matrix multiplications
- `DRAM_ACTIVE` spiking during weight and activation loads
- All three dropping to near zero between batches

Compute high, gaps between batches → **data pipeline is the bottleneck**, not the GPU.

**Other patterns to recognise**

| Observation | Likely cause |
|-------------|-------------|
| `SM_ACTIVE` high, `PIPE_TENSOR_ACTIVE` low | Compute is not hitting tensor cores — possibly non-matmul kernels, or FP32 ops that could be FP16 |
| `SM_ACTIVE` low, `DRAM_ACTIVE` high | Memory-bandwidth bound — large tensors, small batch sizes |
| `SM_OCCUPANCY` consistently low | Kernel doesn't expose enough parallelism to fill the SMs |
| `NVLINK_TX/RX` high | Active inter-GPU communication — expected during all-reduce in multi-GPU training |
| `ECC_DBE` > 0 | Uncorrected memory error — serious, warrants investigation |
| `XID_ERRORS` incrementing | GPU-level fault — check kernel logs |

---

## Terraform resource map

### Infrastructure

```
azurerm_resource_group            — shared resource group for monitoring infra

# Blob storage (Thanos backend)
azurerm_storage_account           — LRS, cool tier sufficient
azurerm_storage_container         — "thanos-blocks"

# Grafana / Thanos Query VM
azurerm_linux_virtual_machine     — Standard_B2s (~$20/month)
azurerm_network_interface
azurerm_public_ip                 — or private-only + Bastion/VPN
azurerm_network_security_group    — allow 3000 (Grafana) from permitted CIDRs only

# Identity: allow GPU VM to write blocks to Blob
azurerm_user_assigned_identity    — attached to GPU VM
azurerm_role_assignment           — Storage Blob Data Contributor on storage account
```

### Entra ID (azuread provider)

```
azuread_application               — app registration for Grafana OAuth2
azuread_service_principal
azuread_application_password      — client secret

azuread_group (data source)       — reference existing team groups, or create:
azuread_group "ml_team_1"
azuread_group "ml_team_2"
```

### Secrets

```
azurerm_key_vault                 — store Grafana client secret, storage account key
azurerm_key_vault_secret          — one per sensitive value
```

### Software (deployed via cloud-init or Ansible, not Terraform resources)

**GPU VM**
- `node_exporter` — CPU, memory, disk metrics
- `dcgm-exporter` — full A100 telemetry (SM utilisation, memory bandwidth, tensor core activity, temperature, power)
- `prometheus` — scrapes both exporters, 2h local retention
- `thanos sidecar` — uploads TSDB blocks to Blob, exposes StoreAPI

**Grafana/Thanos VM**
- `thanos query` — federates over sidecar StoreAPI + Blob object store
- `grafana` — dashboards, Entra ID OAuth, folder-level RBAC
