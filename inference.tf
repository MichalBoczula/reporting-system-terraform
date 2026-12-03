resource "azurerm_network_interface" "vm" {
  name                = "nic-${local.name}-inference"
  location            = var.location
  resource_group_name = azurerm_resource_group.dev.name
  ip_configuration {
    name                          = "private"
    subnet_id                     = azurerm_subnet.vm.id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost(one(azurerm_subnet.vm.address_prefixes), 4)
  }
  tags = local.tags
}
resource "azurerm_private_dns_a_record" "gateway" {
  name                = "inference"
  zone_name           = azurerm_private_dns_zone.service["inference"].name
  resource_group_name = azurerm_resource_group.dev.name
  ttl                 = 60
  records             = [azurerm_network_interface.vm.private_ip_address]
  tags                = local.tags
}
resource "azurerm_linux_virtual_machine" "inference" {
  name                            = "vm-${local.name}-inference"
  location                        = var.location
  resource_group_name             = azurerm_resource_group.dev.name
  size                            = "Standard_F4s_v2"
  admin_username                  = "rsadmin"
  disable_password_authentication = true
  admin_ssh_key {
    username   = "rsadmin"
    public_key = var.ssh_public_key
  }
  network_interface_ids = [azurerm_network_interface.vm.id]
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.workload["inference"].id]
  }
  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = 64
  }
  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
  boot_diagnostics {}
  depends_on = [azurerm_subnet_network_security_group_association.vm, azurerm_subnet_nat_gateway_association.vm]
  tags       = local.tags
}
