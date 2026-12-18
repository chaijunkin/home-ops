---
description: Agent access boundaries and interface catalogue (CLI, REST API/curl, Chrome DevTools, MCP) across cluster and external homelab services.
tags: ["AI", "Agents", "Access", "MCP", "API", "CLI"]
audience: ["LLMs", "Humans"]
categories: ["Operations[100%]", "Reference[95%]"]
---

# AGENT-ACCESS: Service Access & Tooling Matrix

**Purpose**: Tell AI agents the exact, minimal interface to inspect or operate each homelab layer without adding redundant MCP servers.

---

## Core Principles

1. **Prefer CLI / REST API (`curl`) / existing MCPs** over deploying new MCP pods.
2. **Read-only diagnosis, GitOps mutations**: Query live state directly; persist configuration changes via Git PRs (Flux reconciles cluster state).
3. **Never embed secrets in Git**: Pull tokens from environment variables, `~/.kube/config`, Bitwarden (`bw`), or Kubernetes `ExternalSecret`s at runtime.
4. **Full live route catalogue**: See [docs/services-list.md](../services-list.md) (generated from live routes by `scripts/sync_service_docs.py`; never hand-edit).

---

## Tier 1 — Infrastructure & Platform Access

| Service / Layer | Primary Access | Secondary / Fallback | Auth / Notes |
| --- | --- | --- | --- |
| **Kubernetes Cluster** | `kubectl`, `flux`, `helm` CLI | `kubectl-mcp`, `flux-mcp`, `flux-operator-mcp` | Local `~/.kube/config` or in-cluster SA |
| **Talos OS** | `talosctl` CLI | — | `TALOSCONFIG=./talosconfig`; `logs cri`, `dmesg`, `ls` |
| **Proxmox (Hypervisor)** | REST API (`curl` to `https://pve.${SECRET_DOMAIN}/api2/json/...`) | SSH (ZFS, NUT/UPS, host metrics); Web UI via Chrome DevTools | `PVEAPIToken` (read-only `PVEAuditor` preferred) |
| **OPNsense (Router/Firewall)** | REST API (`curl` to `https://opnsense.${SECRET_DOMAIN}/api/...`) | Web UI via Chrome DevTools (`chrome-devtools-mcp`); Prometheus via `opnsense-exporter` | API key/secret pair (read-only for triage) |
| **Forgejo (Self-Hosted Git)** | CLI (`tea` / `git` over SSH) + REST API (`https://git.${SECRET_DOMAIN}/api/v1/...`) | Web UI (`https://git.${SECRET_DOMAIN}`) | SSH key / Forgejo PAT; hosts internal repos (`ai-sandbox`, `dotfiles`, `skills`) |
| **GitHub (`home-ops`)** | `gh` CLI | `github-mcp` | Authenticated `gh` session for PRs, checks, merges |
| **Cloudflare** | `wrangler` / `cloudflared` CLI + REST API (`api.cloudflare.com/client/v4`) | Dashboard via Chrome DevTools | Scoped API token (DNS, Tunnels, R2, Zero Trust) |
| **Vaultwarden / Bitwarden** | `bw` / `bws` CLI | Web UI via Chrome DevTools (manual paste for private keys) | Cluster syncs via ESO `ClusterSecretStore/bitwarden-fields` |
| **Observability Stack** | `grafana-mcp` (Prometheus, Loki, Tempo, Alerting) | Direct PromQL / LogQL / Alertmanager REST APIs (`https://prometheus.${SECRET_DOMAIN}`, `https://alertmanager.${SECRET_DOMAIN}`) | Prefer `grafana-mcp` over adding separate Prom/Loki MCPs |
| **PostgreSQL (CNPG)** | `kubectl -n database exec` (`psql`) or `psql` via LB | — | No dedicated Postgres MCP needed |
| **AI Gateway (LiteLLM)** | OpenAI/Anthropic REST API (`https://litellm.${SECRET_DOMAIN}/v1`) | `kubectl -n ai logs deploy/litellm` | `LITELLM_API_KEY`; supports `/uncensored`, `/qwen4`, `/normal`, TTS/ASR/Image |
| **GPU Inference Host (Strix Halo)** | `llama-swap` OpenAI-compatible API (`:8732/v1`) | SSH (`systemctl status llama-swap`, `rocm-smi`) | Local LAN host backing LiteLLM |

---

## Tier 2 — Application Access Patterns

| Domain | Services | Access Pattern |
| --- | --- | --- |
| **Media & Downloads** | Plex, Jellyfin, Miru, Agregarr, Maintainerr, Seerr, Sonarr, Radarr, Lidarr, Bazarr, Prowlarr, Autobrr, SABnzbd, qBittorrent, Qui, Recyclarr | Direct REST APIs via `curl` (`X-Api-Key` / session cookie) on internal `https://<app>.${SECRET_DOMAIN}` routes; `kubectl` for pod logs/exec |
| **Home Automation** | Home Assistant, Frigate, Zigbee2MQTT, Mosquitto | `ha-mcp` + Home Assistant REST API (`Bearer` token); Frigate REST API (`https://frigate.${SECRET_DOMAIN}/api/...`) |
| **Security & Auth** | Authentik, Kyverno, Tetragon, Trivy Operator | Authentik REST API (`https://auth.${SECRET_DOMAIN}/api/v3/...`) + `kubectl` for policies/reports |
| **Storage & Backups** | Garage (S3), Kopiur, Kopia, Miroir, OpenEBS, Rclone | `aws` CLI / `rclone` for S3; `kubectl` for Kopiur/Miroir CRDs and backup jobs |
| **Dev & Review** | Kritika, Konflate, Renovate Operator | PR comments / `gh pr checks`; Web UIs (`https://kritika.${SECRET_DOMAIN}`, `https://konflate.${SECRET_DOMAIN}`) |

---

## Deployed Server-Side MCP Fleet (`toolhive`)

Aggregated via `mcp-gateway` (`https://mcp-direct.${SECRET_DOMAIN}` internal / `https://mcp.${SECRET_DOMAIN}` external). Do not duplicate these capabilities with new MCP servers:

| Category | Deployed MCP Servers (`kubernetes/apps/ai/toolhive/mcp-servers/`) |
| --- | --- |
| **Kubernetes & GitOps** | `kubectl-mcp`, `flux-mcp`, `flux-operator-mcp`, `github-mcp` |
| **Observability** | `grafana-mcp` |
| **Docs, Web & Memory** | `context7-mcp`, `deepwiki-mcp`, `searxng-mcp`, `memory-mcp` |
| **Domain / Apps** | `ha-mcp`, `sure-mcp`, `trek-mcp`, `sparkyfitness-mcp`, `comfyui-mcp`, `fli-mcp`, `rea-mcp` |

> Concrete host IPs, SSH aliases, and credential item names live exclusively in the private vault: `DefaultVault/pages/TECH/Cloudjur/home-ops/Agent-Access-Catalogue.md`.
