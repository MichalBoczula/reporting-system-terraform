provider "azurerm" {
  subscription_id                 = var.subscription_id
  tenant_id                       = var.tenant_id
  storage_use_azuread             = true
  resource_provider_registrations = "none"
  features {
    key_vault { purge_soft_delete_on_destroy = false }
  }
}

provider "azuread" { tenant_id = var.tenant_id }
