# Local LLM Gateway PoC

A proof-of-concept local Kubernetes setup running [Agentgateway](https://agentgateway.dev/) as an LLM proxy routing to [OpenRouter](https://openrouter.ai/), with [LibreChat](https://www.librechat.ai/) as the chat UI. Managed via GitOps with Flux CD, all running in a local Kind cluster provisioned by OpenTofu.

## Architecture

```
┌─────────────────────────────────────────────────────────────────────┐
│  Docker Network (llm-gateway)                                       │
│                                                                     │
│  ┌─────────┐        ┌──────────────────────────────────────────┐    │
│  │   Zot   │◀─push──│  OpenTofu (local-exec)                   │    │
│  │  :5050  │        └──────────────────────────────────────────┘    │
│  └────┬────┘                                                        │
│       │ pull (oci://zot:5050/clusters/local:latest)                 │
│       ▼                                                             │
│  ┌───────────────────────────────────────────────────────────────┐  │
│  │  Kind Cluster (llm-gateway)                                   │  │
│  │                                                               │  │
│  │  Flux CD ──reconcile──▶ clusters/local/ manifests             │  │
│  │       │                                                       │  │
│  │       ├─▶ Gateway API CRDs (v1.5.0)                           │  │
│  │       ├─▶ Agentgateway (HelmRelease v1.1.0)                   │  │
│  │       │     └─▶ AgentgatewayBackend → openrouter.ai           │  │
│  │       └─▶ LibreChat (HelmRelease)                             │  │
│  │             └─▶ MongoDB + MeiliSearch                         │  │
│  │                                                               │  │
│  │  LibreChat :3080 ──▶ agentgateway-proxy :80 ──▶ OpenRouter    │  │
│  └───────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────┘
```

**Flow**: User opens LibreChat UI (or any OpenAI-compatible client) → sends a message → agentgateway-proxy routes to `openrouter.ai/api/v1/chat/completions` with TLS + auth → response streams back.

## Prerequisites

- **Docker** installed and running
- [Hermit](https://cashapp.github.io/hermit/) manages all other binaries — no global installs needed

Activate Hermit with `. ./bin/activate-hermit` or prefix commands with `bin/`.

Managed tools: `tofu`, `kind`, `kubectl`, `flux`, `helm`, `just`

## Quick Start

```bash
# 1. Copy and fill in your secrets
cp .env.example .env
# Edit .env with your OpenRouter API key + random secrets

# 2. Create cluster, install Flux, deploy everything
just setup

# 3. Check status
just status

# 4. Port-forward and use
just port-forward
# LibreChat    -> http://localhost:3080
# Agentgateway -> http://localhost:8080/v1
```

## Configuration

### `.env`

```bash
OPENROUTER_API_KEY=sk-or-...        # Your OpenRouter API key
CREDS_KEY=<random-32-chars>          # LibreChat credential encryption
JWT_SECRET=<random-32-chars>         # LibreChat JWT signing
JWT_REFRESH_SECRET=<random-32-chars> # LibreChat JWT refresh
MEILI_MASTER_KEY=<random-16-chars>   # MeiliSearch master key
```

Secrets are injected into Kubernetes Secrets by OpenTofu at apply time — never committed to git or the OCI artifact.

### Models

The default model is `google/gemma-3-27b-it:free` (free tier on OpenRouter). Additional models configured in LibreChat:

- `openai/gpt-4o`
- `anthropic/claude-sonnet-4`
- `moonshotai/kimi-k2.6`

You can use any model available on [OpenRouter](https://openrouter.ai/models) by editing `clusters/local/librechat/helmrelease.yaml`.

## Using the Gateway with OpenCode

The agentgateway proxy exposes an OpenAI-compatible endpoint. After running `just port-forward`, you can use it as a custom provider in [OpenCode](https://opencode.ai):

Add to your `opencode.json` (project-level or `~/.config/opencode/opencode.json`):

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "agentgateway": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Agentgateway (local)",
      "options": {
        "baseURL": "http://localhost:8080/v1"
      },
      "models": {
        "google/gemma-3-27b-it:free": {
          "name": "Gemma 3 27B (free)"
        },
        "openai/gpt-4o": {
          "name": "GPT-4o via Gateway"
        },
        "moonshotai/kimi-k2.6": {
          "name": "Kimi k2.6 via Gateway"
        }
      }
    }
  }
}
```

Then run `/models` in OpenCode to select from the gateway models. No API key is needed — auth is handled by the gateway.

## Justfile Recipes

| Recipe | Description |
|--------|-------------|
| `just setup` | Full setup: OpenTofu apply (cluster, registry, Flux, secrets, manifests) |
| `just teardown` | OpenTofu destroy — removes everything |
| `just push` | Push manifest changes to Zot, trigger Flux reconcile |
| `just status` | Show Flux sources, kustomizations, HelmReleases, and pods |
| `just port-forward` | Forward LibreChat (3080) and agentgateway (8080) |
| `just test` | curl test against agentgateway directly |
| `just logs` | Tail logs from agentgateway-proxy and LibreChat |
| `just shell` | Open a shell with KUBECONFIG set |
| `just kubectl ...` | Pass-through kubectl with cluster context |

## Project Structure

```
.
├── .env.example              # Template for secrets
├── justfile                  # Task runner recipes
├── main.tf                   # OpenTofu: providers, resources, full lifecycle
├── variables.tf              # OpenTofu: input variables
├── outputs.tf                # OpenTofu: kubeconfig path, registry URL
├── versions.tf               # OpenTofu: provider version constraints
├── zot-config.json           # Zot registry configuration
├── kind-config.yaml          # Kind cluster config (unused — inline in TF)
├── bin/                      # Hermit-managed binaries
└── clusters/local/           # Flux-managed manifests (pushed to Zot as OCI)
    ├── kustomization.yaml    # Root kustomize entrypoint
    ├── flux-kustomizations.yaml # Flux Kustomization resources + dependencies
    ├── gateway-api/          # Gateway API CRDs (v1.5.0 from GitHub)
    ├── agentgateway/
    │   ├── namespace.yaml
    │   ├── oci-sources.yaml  # HelmRepositories (agentgateway + librechat)
    │   ├── helmreleases.yaml # agentgateway-crds + agentgateway HelmReleases
    │   └── backends/         # CRs that depend on agentgateway CRDs
    │       ├── gateway.yaml      # Gateway resource (port 80)
    │       ├── httproute.yaml    # HTTPRoute → AgentgatewayBackend
    │       └── backend.yaml      # AgentgatewayBackend → OpenRouter
    └── librechat/
        ├── namespace.yaml
        ├── mongodb.yaml      # Standalone MongoDB StatefulSet
        └── helmrelease.yaml  # LibreChat Helm chart config
```

## How It Works

### OpenTofu

OpenTofu manages the full infrastructure lifecycle:

1. Creates a shared Docker network
2. Runs a Zot OCI registry container on `:5050`
3. Creates the Kind cluster and connects it to the shared network
4. Installs Flux CD into the cluster
5. Injects secrets (namespaces + Kubernetes Secrets from `.env` vars)
6. Pushes `clusters/local/` manifests to Zot as an OCI artifact
7. Bootstraps Flux to watch the OCI source and reconcile

After bootstrap, Flux owns the reconciliation loop — changes are deployed via `just push`.

### Agentgateway

[Agentgateway](https://agentgateway.dev/) is a Gateway API-native proxy for LLM traffic. It uses custom resources:

- **`AgentgatewayBackend`** — defines an upstream LLM provider (host, port, path, auth, TLS)
- **`Gateway`** — listener accepting client connections
- **`HTTPRoute`** — routes traffic from the Gateway to a backend

Key config for OpenRouter in `backends/backend.yaml`:

```yaml
spec:
  ai:
    provider:
      openai: {}                          # OpenAI-compatible protocol
      host: openrouter.ai
      port: 443
      path: /api/v1/chat/completions      # OpenRouter's API path
  policies:
    auth:
      secretRef:
        name: openrouter-secret           # Injects Authorization header
    tls:
      sni: openrouter.ai                  # TLS with correct SNI
```

### Flux CD

Flux watches the OCI artifact in Zot and reconciles via layered Kustomizations:

1. **`gateway-api-crds`** — installs Gateway API CRDs from upstream GitHub
2. **`agentgateway`** — installs namespace, Helm sources, and HelmReleases (waits for CRDs to install)
3. **`agentgateway-backends`** — applies Gateway, HTTPRoute, AgentgatewayBackend CRs (depends on agentgateway)
4. **`librechat`** — installs namespace, MongoDB, and LibreChat HelmRelease

This layering ensures CRDs exist before custom resources are applied.

### LibreChat

LibreChat connects to agentgateway as a custom OpenAI-compatible endpoint. Config lives in the HelmRelease values under `librechat.configYamlContent`. MongoDB runs as a standalone StatefulSet (not the Bitnami subchart, which has image availability issues in Kind).

## Dev Loop

```bash
# Edit any manifest in clusters/local/
vim clusters/local/agentgateway/backends/backend.yaml

# Push to Zot → Flux auto-reconciles
just push

# Check status
just status
```

## Troubleshooting

```bash
# Check if all pods are running
just status

# Check agentgateway proxy logs for routing issues
just logs

# Test agentgateway directly (requires port-forward running)
just test

# Check Flux reconciliation
just kubectl get kustomizations -n flux-system

# Force reconcile
just kubectl annotate --overwrite ocirepository/local \
  -n flux-system reconcile.fluxcd.io/requestedAt="$(date +%s)"
```

## Teardown

```bash
just teardown
```

This destroys the entire stack (cluster, registry, network) via OpenTofu. Re-run `just setup` to start fresh.
