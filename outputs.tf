output "kubeconfig_path" {
  description = "Path to the written kubeconfig file"
  value       = local_file.kubeconfig.filename
}

output "registry_url" {
  description = "Zot registry URL accessible from the host"
  value       = "localhost:${var.registry_port}"
}

output "registry_url_incluster" {
  description = "Zot registry URL accessible from inside the Kind cluster"
  value       = "zot:5050"
}

output "librechat_url" {
  description = "LibreChat UI (after just port-forward)"
  value       = "http://localhost:3080"
}

output "agentgateway_url" {
  description = "Agentgateway API endpoint (after just port-forward)"
  value       = "http://localhost:8080/v1"
}
