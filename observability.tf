resource "azurerm_monitor_data_collection_rule" "gateway" {
  name                = "dcr-${local.name}-gateway"
  resource_group_name = azurerm_resource_group.dev.name
  location            = var.location
  kind                = "Linux"
  destinations {
    log_analytics {
      name                  = "law"
      workspace_resource_id = azurerm_log_analytics_workspace.dev.id
    }
  }
  data_sources {
    syslog {
      name           = "gateway"
      facility_names = ["local5"]
      log_levels     = ["Info"]
      streams        = ["Microsoft-Syslog"]
    }
  }
  data_flow {
    streams      = ["Microsoft-Syslog"]
    destinations = ["law"]
  }
  tags = local.tags
}
resource "azurerm_monitor_data_collection_rule_association" "gateway" {
  name                    = "reporting-gateway"
  target_resource_id      = azurerm_linux_virtual_machine.inference.id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.gateway.id
}
resource "azurerm_virtual_machine_extension" "monitor" {
  name                       = "AzureMonitorLinuxAgent"
  virtual_machine_id         = azurerm_linux_virtual_machine.inference.id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorLinuxAgent"
  type_handler_version       = "1.0"
  automatic_upgrade_enabled  = true
  auto_upgrade_minor_version = true
  settings = jsonencode({ authentication = { managedIdentity = {
    "identifier-name"  = "mi_res_id"
    "identifier-value" = azurerm_user_assigned_identity.workload["inference"].id
  } } })
  tags = local.tags
}
variable "enable_langsmith" {
  description = "Enable the worker's metadata-only LangSmith exporter after staging the langsmith-api-key vault secret."
  type        = bool
  default     = false
}
resource "azurerm_role_assignment" "langsmith" {
  count                            = local.deploy && var.enable_langsmith ? 1 : 0
  scope                            = "${azurerm_key_vault.dev.id}/secrets/langsmith-api-key"
  role_definition_name             = "Key Vault Secrets User"
  principal_id                     = azurerm_user_assigned_identity.workload["supervisor"].principal_id
  skip_service_principal_aad_check = true
}
