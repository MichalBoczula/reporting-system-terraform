variable "subscription_id" {
  type     = string
  nullable = false
}
variable "tenant_id" {
  type     = string
  nullable = false
}
variable "location" {
  type    = string
  default = "francecentral"
}
variable "suffix" {
  description = "Globally distinguishing lowercase suffix for DEV resources."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]{4,10}$", var.suffix))
    error_message = "Use 4 to 10 lowercase letters or digits."
  }
}
variable "ssh_public_key" {
  description = "Existing public admin key for the private inference VM."
  type        = string
  validation {
    condition     = can(regex("^ssh-(rsa|ed25519) [A-Za-z0-9+/=]+", var.ssh_public_key))
    error_message = "Supply an OpenSSH public key."
  }
}
variable "inference_dns_zone" {
  description = "Private subdomain under a domain you control for the gateway TLS certificate."
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9-]+(\\.[a-z0-9-]+)+$", var.inference_dns_zone))
    error_message = "Use a DNS zone name without a trailing dot."
  }
}
variable "reader_group_ids" {
  type    = set(string)
  default = []
}
variable "operator_group_ids" {
  type    = set(string)
  default = []
}
variable "atlas_private_link_service_id" {
  description = "Azure resource ID of the Atlas project's regional private link service, when available."
  type        = string
  default     = null
}
variable "workload_digests" {
  description = "Enable the portal, API and job after copying these tested image digests into the DEV ACR."
  type        = object({ web = string, api = string, supervisor = string })
  default     = null
  validation {
    condition     = var.workload_digests == null ? true : alltrue([for d in values(var.workload_digests) : can(regex("^sha256:[0-9a-f]{64}$", d))])
    error_message = "Supply all three immutable sha256 digests."
  }
}
locals {
  name          = "rs-dev-${var.suffix}"
  compact       = "rsdev${var.suffix}"
  tags          = { project = "reporting-system", environment = "dev", managed_by = "terraform" }
  deploy        = var.workload_digests != null
  api_name      = "ca-${local.name}-api"
  web_name      = "ca-${local.name}-web"
  job_name      = "job-${local.name}"
  portal_origin = "https://${local.web_name}.${azurerm_container_app_environment.dev.default_domain}"
  gateway_host  = "inference.${var.inference_dns_zone}"
}
