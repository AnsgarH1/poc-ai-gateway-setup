variable "cluster_name" {
  description = "Name of the Kind cluster and Docker network"
  type        = string
  default     = "llm-gateway"
}

variable "registry_port" {
  description = "Host port for the Zot OCI registry"
  type        = number
  default     = 5050
}

variable "kubeconfig_path" {
  description = "Path where the kubeconfig file will be written"
  type        = string
  default     = ""
}

variable "openrouter_api_key" {
  description = "OpenRouter API key (injected as Kubernetes Secret)"
  type        = string
  sensitive   = true
}

variable "creds_key" {
  description = "LibreChat credential encryption key"
  type        = string
  sensitive   = true
}

variable "jwt_secret" {
  description = "LibreChat JWT signing secret"
  type        = string
  sensitive   = true
}

variable "jwt_refresh_secret" {
  description = "LibreChat JWT refresh secret"
  type        = string
  sensitive   = true
}

variable "meili_master_key" {
  description = "MeiliSearch master key"
  type        = string
  sensitive   = true
}
