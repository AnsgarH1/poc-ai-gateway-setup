# Load .env if it exists
set dotenv-load

cluster_name := "llm-gateway"

# Default recipe
default:
    @just --list

# Full setup: provision infra, Zot registry, Kind cluster, Flux bootstrap
setup:
    #!/usr/bin/env bash
    set -euo pipefail
    bin/tofu init -upgrade
    bin/tofu apply -auto-approve \
      -var="openrouter_api_key=${OPENROUTER_API_KEY}" \
      -var="creds_key=${CREDS_KEY}" \
      -var="jwt_secret=${JWT_SECRET}" \
      -var="jwt_refresh_secret=${JWT_REFRESH_SECRET}" \
      -var="meili_master_key=${MEILI_MASTER_KEY}"

# Tear down everything: cluster, registry, network
teardown:
    #!/usr/bin/env bash
    set -euo pipefail
    bin/tofu destroy -auto-approve \
      -var="openrouter_api_key=${OPENROUTER_API_KEY}" \
      -var="creds_key=${CREDS_KEY}" \
      -var="jwt_secret=${JWT_SECRET}" \
      -var="jwt_refresh_secret=${JWT_REFRESH_SECRET}" \
      -var="meili_master_key=${MEILI_MASTER_KEY}"

# Push manifest changes to Zot and trigger Flux reconcile
push:
    #!/usr/bin/env bash
    set -euo pipefail
    KC=$(bin/tofu output -raw kubeconfig_path)
    bin/flux push artifact oci://localhost:5050/clusters/local:latest \
      --path=./clusters/local \
      --source=local \
      --revision=local \
      --reproducible
    bin/flux reconcile source oci local --kubeconfig="$KC" -n flux-system

# Show status of Flux sources, kustomizations, HelmReleases, and pods
status:
    #!/usr/bin/env bash
    set -euo pipefail
    KC=$(bin/tofu output -raw kubeconfig_path)
    echo "=== Flux Sources ==="
    bin/flux get sources oci --kubeconfig="$KC" -n flux-system
    echo ""
    echo "=== Kustomizations ==="
    bin/flux get kustomizations --kubeconfig="$KC" -n flux-system
    echo ""
    echo "=== HelmReleases ==="
    bin/kubectl --kubeconfig="$KC" get helmrelease -A
    echo ""
    echo "=== Pods ==="
    bin/kubectl --kubeconfig="$KC" get pods -A --no-headers \
      | grep -v kube-system | grep -v flux-system

# Port-forward LibreChat (3080) and agentgateway (8080)
port-forward:
    #!/usr/bin/env bash
    set -euo pipefail
    KC=$(bin/tofu output -raw kubeconfig_path)
    echo "LibreChat    -> http://localhost:3080"
    echo "Agentgateway -> http://localhost:8080/v1"
    bin/kubectl --kubeconfig="$KC" port-forward \
      -n librechat svc/librechat-librechat-librechat 3080:3080 &
    bin/kubectl --kubeconfig="$KC" port-forward \
      -n agentgateway-system deployment/agentgateway-proxy 8080:80 &
    wait

# Test agentgateway end-to-end (requires port-forward running)
test:
    curl -s http://localhost:8080/v1/chat/completions \
      -H "Content-Type: application/json" \
      -d '{"model":"google/gemma-3-27b-it:free","messages":[{"role":"user","content":"Say hello in one word."}]}' \
      | jq .

# Tail logs from agentgateway-proxy and LibreChat
logs:
    #!/usr/bin/env bash
    set -euo pipefail
    KC=$(bin/tofu output -raw kubeconfig_path)
    AGPOD=$(bin/kubectl --kubeconfig="$KC" get pod \
      -n agentgateway-system -l app.kubernetes.io/name=agentgateway-proxy \
      -o name | head -1)
    LCPOD=$(bin/kubectl --kubeconfig="$KC" get pod \
      -n librechat -l app.kubernetes.io/name=librechat \
      -o name | head -1)
    echo "Streaming logs from $AGPOD and $LCPOD"
    bin/kubectl --kubeconfig="$KC" logs -n agentgateway-system "$AGPOD" -f &
    bin/kubectl --kubeconfig="$KC" logs -n librechat "$LCPOD" -f &
    wait

# Open a shell with KUBECONFIG set
shell:
    #!/usr/bin/env bash
    KC=$(bin/tofu output -raw kubeconfig_path)
    export KUBECONFIG="$KC"
    exec $SHELL

# Pass-through kubectl with cluster context
kubectl *args:
    #!/usr/bin/env bash
    KC=$(bin/tofu output -raw kubeconfig_path)
    bin/kubectl --kubeconfig="$KC" {{args}}
