resource "azurerm_virtual_network" "dev" {
  name                = "vnet-${local.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  address_space       = ["10.84.0.0/16"]
  tags                = local.tags
}
resource "azurerm_subnet" "aca" {
  name                 = "aca"
  resource_group_name  = azurerm_resource_group.dev.name
  virtual_network_name = azurerm_virtual_network.dev.name
  address_prefixes     = ["10.84.0.0/23"]
  delegation {
    name = "aca"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}
resource "azurerm_subnet" "vm" {
  name                 = "inference"
  resource_group_name  = azurerm_resource_group.dev.name
  virtual_network_name = azurerm_virtual_network.dev.name
  address_prefixes     = ["10.84.2.0/27"]
}
resource "azurerm_subnet" "private" {
  name                 = "endpoints"
  resource_group_name  = azurerm_resource_group.dev.name
  virtual_network_name = azurerm_virtual_network.dev.name
  address_prefixes     = ["10.84.3.0/27"]
}
resource "azurerm_network_security_group" "vm" {
  name                = "nsg-${local.name}-vm"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  security_rule {
    name                       = "aca-to-gateway"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "8443"
    source_address_prefix      = one(azurerm_subnet.aca.address_prefixes)
    destination_address_prefix = one(azurerm_subnet.vm.address_prefixes)
  }
  security_rule {
    name                       = "deny-other-inbound"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
  tags = local.tags
}
resource "azurerm_subnet_network_security_group_association" "vm" {
  subnet_id                 = azurerm_subnet.vm.id
  network_security_group_id = azurerm_network_security_group.vm.id
}
resource "azurerm_public_ip" "egress" {
  name                = "pip-${local.name}-egress"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}
resource "azurerm_nat_gateway" "vm" {
  name                = "nat-${local.name}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  sku_name            = "Standard"
  tags                = local.tags
}
resource "azurerm_nat_gateway_public_ip_association" "egress" {
  nat_gateway_id       = azurerm_nat_gateway.vm.id
  public_ip_address_id = azurerm_public_ip.egress.id
}
resource "azurerm_subnet_nat_gateway_association" "vm" {
  subnet_id      = azurerm_subnet.vm.id
  nat_gateway_id = azurerm_nat_gateway.vm.id
}
locals {
  endpoints = {
    blob  = { zone = "privatelink.blob.core.windows.net", id = azurerm_storage_account.reports.id, group = "blob" }
    vault = { zone = "privatelink.vaultcore.azure.net", id = azurerm_key_vault.dev.id, group = "vault" }
  }
}
resource "azurerm_private_dns_zone" "service" {
  for_each            = merge({ for k, v in local.endpoints : k => v.zone }, { inference = var.inference_dns_zone })
  name                = each.value
  resource_group_name = azurerm_resource_group.dev.name
  tags                = local.tags
}
resource "azurerm_private_dns_zone_virtual_network_link" "dev" {
  for_each              = azurerm_private_dns_zone.service
  name                  = "reporting-dev"
  resource_group_name   = azurerm_resource_group.dev.name
  private_dns_zone_name = each.value.name
  virtual_network_id    = azurerm_virtual_network.dev.id
  tags                  = local.tags
}
resource "azurerm_private_endpoint" "service" {
  for_each            = local.endpoints
  name                = "pe-${local.name}-${each.key}"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  subnet_id           = azurerm_subnet.private.id
  private_service_connection {
    name                           = each.key
    private_connection_resource_id = each.value.id
    subresource_names              = [each.value.group]
    is_manual_connection           = false
  }
  private_dns_zone_group {
    name                 = "dev"
    private_dns_zone_ids = [azurerm_private_dns_zone.service[each.key].id]
  }
  tags = local.tags
}
resource "azurerm_private_endpoint" "atlas" {
  count               = var.atlas_private_link_service_id == null ? 0 : 1
  name                = "pe-${local.name}-mongo"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  subnet_id           = azurerm_subnet.private.id
  private_service_connection {
    name                           = "atlas"
    private_connection_resource_id = var.atlas_private_link_service_id
    is_manual_connection           = true
    request_message                = "Reporting System DEV private MongoDB connection"
  }
  tags = local.tags
}
