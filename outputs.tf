output "dev" {
  description = "Non-secret deployment references for RS-12 and the private connectivity checks."
  value = {
    resource_group     = azurerm_resource_group.dev.name
    portal_url         = local.deploy ? local.portal_origin : null
    api_name           = local.api_name
    job_name           = local.job_name
    registry           = azurerm_container_registry.dev.login_server
    vault              = azurerm_key_vault.dev.name
    workspace_id       = azurerm_log_analytics_workspace.dev.id
    inputs             = azurerm_storage_container.reports["inputs"].url
    outputs            = azurerm_storage_container.reports["outputs"].url
    inference_vm       = azurerm_linux_virtual_machine.inference.name
    inference_url      = "https://${local.gateway_host}:8443"
    inference_audience = azuread_application.gateway.client_id
    atlas_endpoint_id  = one(azurerm_private_endpoint.atlas[*].id)
    atlas_endpoint_ip  = one(azurerm_private_endpoint.atlas[*].private_service_connection[0].private_ip_address)
  }
}
