provider "docker" {}
provider "kind" {}

locals {
  repo_root      = path.module
  kubeconfig     = var.kubeconfig_path != "" ? var.kubeconfig_path : abspath("${path.module}/kubeconfig")
  bin            = abspath("${path.module}/bin")
  clusters_local = abspath("${path.module}/clusters/local")
  registry_name  = "zot"
  registry_url   = "localhost:${var.registry_port}"
}

# ─── Shared Docker Network ──────────────────────────────────────────────────────

resource "docker_network" "this" {
  name = var.cluster_name
}

# ─── Zot OCI Registry ──────────────────────────────────────────────────────────

resource "docker_image" "zot" {
  name = "ghcr.io/project-zot/zot-linux-amd64:latest"
}

resource "docker_volume" "zot_data" {
  name = "${var.cluster_name}-zot-data"
}

resource "docker_container" "zot" {
  name    = local.registry_name
  image   = docker_image.zot.image_id
  restart = "unless-stopped"

  networks_advanced {
    name = docker_network.this.name
  }

  ports {
    internal = 5050
    external = var.registry_port
  }

  volumes {
    host_path      = abspath("${path.module}/zot-config.json")
    container_path = "/etc/zot/config.json"
  }

  volumes {
    volume_name    = docker_volume.zot_data.name
    container_path = "/var/lib/zot"
  }
}

# ─── Kind Cluster ──────────────────────────────────────────────────────────────

resource "kind_cluster" "this" {
  name           = var.cluster_name
  wait_for_ready = true

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"
  }

  depends_on = [docker_network.this]
}

# ─── Write kubeconfig to disk ──────────────────────────────────────────────────

resource "local_file" "kubeconfig" {
  content         = kind_cluster.this.kubeconfig
  filename        = local.kubeconfig
  file_permission = "0600"
}

# ─── Connect Kind node(s) to shared Docker network ─────────────────────────────

resource "null_resource" "connect_network" {
  depends_on = [local_file.kubeconfig, docker_container.zot]

  triggers = {
    cluster_id = kind_cluster.this.id
    network    = docker_network.this.name
  }

  provisioner "local-exec" {
    command = "docker network connect ${docker_network.this.name} ${var.cluster_name}-control-plane 2>/dev/null || true"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "docker network disconnect ${self.triggers.network} ${self.triggers.cluster_id}-control-plane 2>/dev/null || true"
  }
}

# ─── Install Flux ──────────────────────────────────────────────────────────────

resource "null_resource" "flux_install" {
  depends_on = [null_resource.connect_network]

  triggers = {
    cluster_id = kind_cluster.this.id
  }

  provisioner "local-exec" {
    command = "${local.bin}/flux install --kubeconfig=${local.kubeconfig}"
  }
}

# ─── Inject Secrets ────────────────────────────────────────────────────────────

resource "null_resource" "inject_secrets" {
  depends_on = [null_resource.flux_install]

  triggers = {
    cluster_id         = kind_cluster.this.id
    openrouter_api_key = var.openrouter_api_key
    creds_key          = var.creds_key
    jwt_secret         = var.jwt_secret
    jwt_refresh_secret = var.jwt_refresh_secret
    meili_master_key   = var.meili_master_key
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      KC="--kubeconfig=${local.kubeconfig}"

      ${local.bin}/kubectl $KC create namespace agentgateway-system --dry-run=client -o yaml | ${local.bin}/kubectl $KC apply -f -
      ${local.bin}/kubectl $KC create namespace librechat --dry-run=client -o yaml | ${local.bin}/kubectl $KC apply -f -

      ${local.bin}/kubectl $KC create secret generic openrouter-secret \
        --namespace agentgateway-system \
        --from-literal=Authorization="${var.openrouter_api_key}" \
        --dry-run=client -o yaml | ${local.bin}/kubectl $KC apply -f -

      ${local.bin}/kubectl $KC create secret generic librechat-credentials-env \
        --namespace librechat \
        --from-literal=CREDS_KEY="${var.creds_key}" \
        --from-literal=JWT_SECRET="${var.jwt_secret}" \
        --from-literal=JWT_REFRESH_SECRET="${var.jwt_refresh_secret}" \
        --from-literal=MEILI_MASTER_KEY="${var.meili_master_key}" \
        --dry-run=client -o yaml | ${local.bin}/kubectl $KC apply -f -
    EOT
  }
}

# ─── Push manifests to Zot ─────────────────────────────────────────────────────

resource "null_resource" "flux_push" {
  depends_on = [null_resource.inject_secrets, docker_container.zot]

  triggers = {
    cluster_id = kind_cluster.this.id
    manifests_hash = sha256(join("", [
      for f in sort(fileset(local.clusters_local, "**")) :
      filesha256("${local.clusters_local}/${f}")
    ]))
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      ${local.bin}/flux push artifact \
        oci://${local.registry_url}/clusters/local:latest \
        --path=${local.clusters_local} \
        --source=local \
        --revision=local \
        --reproducible
    EOT
  }
}

# ─── Bootstrap Flux from Zot ───────────────────────────────────────────────────

resource "null_resource" "flux_bootstrap" {
  depends_on = [null_resource.flux_push]

  triggers = {
    cluster_id = kind_cluster.this.id
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -euo pipefail
      KC="--kubeconfig=${local.kubeconfig}"

      ${local.bin}/flux create source oci local \
        $KC \
        --url=oci://${local.registry_name}:5050/clusters/local \
        --tag=latest \
        --interval=30s \
        --insecure \
        --namespace=flux-system

      ${local.bin}/flux create kustomization local \
        $KC \
        --source=OCIRepository/local \
        --path=. \
        --prune=true \
        --interval=1m \
        --namespace=flux-system
    EOT
  }
}
