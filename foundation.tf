resource "azurerm_resource_group" "dev" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}
resource "azurerm_log_analytics_workspace" "dev" {
  name                = "law-${local.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}
resource "azurerm_container_app_environment" "dev" {
  name                       = "cae-${local.name}"
  location                   = var.location
  resource_group_name        = azurerm_resource_group.dev.name
  infrastructure_subnet_id   = azurerm_subnet.aca.id
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.dev.id
  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
  tags = local.tags
}
resource "azurerm_container_registry" "dev" {
  name                                         = "acr${local.compact}"
  location                                     = var.location
  resource_group_name                          = azurerm_resource_group.dev.name
  sku                                          = "Basic"
  admin_enabled                                = false
  azuread_authentication_as_arm_policy_enabled = true
  role_assignment_mode                         = "LegacyRegistryPermissions"
  tags                                         = local.tags
}
resource "azurerm_storage_account" "reports" {
  name                            = "st${local.compact}"
  location                        = var.location
  resource_group_name             = azurerm_resource_group.dev.name
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  public_network_access_enabled   = false
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false
  blob_properties {
    versioning_enabled = true
    delete_retention_policy { days = 30 }
    container_delete_retention_policy { days = 30 }
  }
  tags = local.tags
}
resource "azurerm_storage_container" "reports" {
  for_each              = toset(["inputs", "outputs"])
  name                  = each.key
  storage_account_id    = azurerm_storage_account.reports.id
  container_access_type = "private"
}
resource "azurerm_key_vault" "dev" {
  name                          = "kv-${local.name}"
  location                      = var.location
  resource_group_name           = azurerm_resource_group.dev.name
  tenant_id                     = var.tenant_id
  sku_name                      = "standard"
  rbac_authorization_enabled    = true
  public_network_access_enabled = false
  purge_protection_enabled      = true
  soft_delete_retention_days    = 30
  tags                          = local.tags
}
resource "azurerm_user_assigned_identity" "workload" {
  for_each            = toset(["api", "web", "supervisor", "inference"])
  name                = "id-${local.name}-${each.key}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  tags                = local.tags
}
