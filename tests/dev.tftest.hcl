mock_provider "azurerm" {}
mock_provider "azuread" {}

variables {
  tenant_id          = "00000000-0000-4000-8000-000000000001"
  subscription_id    = "00000000-0000-4000-8000-000000000002"
  suffix             = "test01"
  ssh_public_key     = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDV6rr/V/oGPyhwtCJfn3h96G960pFQlNPc5wnhicFeVFLvh3sCRxQQ9MKn4YJMncOMWnHG9hrnKR0maPtfw65k8pOpSfusMRF/lE999J2rEg3Zoj4bBqqVVLLh6vKi5O6wVNsdSn8x5alaxQReRhtbwC/rNWflubdz7wg4quywY03R+FdRlhoHva49VPowJXc4YPqO/miJg6ILXxGOdfmK/OY0dv1Qg+wFsECqQQQ+bxaJ0D2SIOx/LhVP/YXcNrAK9fWDkDWCALvFQr2n14y7jnuFQFtmBix0D4b6b1yytsjxgVhz0gmLCXmylN556HOIeS5PNe8F5AD+PXCLfwSX mock-plan"
  inference_dns_zone = "dev.reporting.example.org"
}
run "foundation" {
  command = plan
  assert {
    condition     = length(azurerm_container_app.api) == 0 && length(azurerm_container_app.web) == 0 && length(azurerm_container_app_job.supervisor) == 0
    error_message = "Foundation must be deployable before images and vault secrets are staged."
  }
  assert {
    condition     = azurerm_linux_virtual_machine.inference.size == "Standard_F4s_v2" && azurerm_network_interface.vm.ip_configuration[0].public_ip_address_id == null
    error_message = "The measured x86 VM size and private-only NIC are required."
  }
  assert {
    condition     = !azurerm_storage_account.reports.public_network_access_enabled && !azurerm_storage_account.reports.shared_access_key_enabled && azurerm_storage_account.reports.blob_properties[0].versioning_enabled && !azurerm_key_vault.dev.public_network_access_enabled
    error_message = "Reports require private, versioned storage and a private vault."
  }
}
run "workload_rollout" {
  command = plan
  variables {
    enable_langsmith = true
    workload_digests = {
      api        = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      web        = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
      supervisor = "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
    }
    reader_group_ids              = ["00000000-0000-4000-8000-000000000003"]
    operator_group_ids            = ["00000000-0000-4000-8000-000000000004"]
    atlas_private_link_service_id = "/subscriptions/00000000-0000-4000-8000-000000000002/resourceGroups/atlas/providers/Microsoft.Network/privateLinkServices/test"
  }
  assert {
    condition     = length(azurerm_role_assignment.langsmith) == 1 && contains([for s in azurerm_container_app_job.supervisor[0].secret : s.name], "langsmith")
    error_message = "Enabled tracing needs a worker-scoped Key Vault reference."
  }
  assert {
    condition     = azurerm_container_app.web[0].ingress[0].external_enabled && !azurerm_container_app.api[0].ingress[0].external_enabled && azurerm_container_app.api[0].template[0].min_replicas == 1
    error_message = "Expose the portal only and keep the API dispatcher active."
  }
  assert {
    condition     = length(azurerm_container_app_job.supervisor) == 1 && azurerm_container_app_job.supervisor[0].manual_trigger_config[0].parallelism == 1 && length(azurerm_private_endpoint.atlas) == 1
    error_message = "Provision one manually started worker job and the supplied Atlas endpoint."
  }
  assert {
    condition     = length(azuread_app_role_assignment.reader) == 2 && length(azuread_app_role_assignment.operator) == 1 && toset(one(azurerm_role_definition.launcher.permissions).actions) == toset(["Microsoft.App/jobs/read", "Microsoft.App/jobs/start/action"])
    error_message = "Readers and operators must be separated and the API's job permissions limited."
  }
}
run "reject_mutable_image" {
  command = plan
  variables {
    workload_digests = { api = "latest", web = "latest", supervisor = "latest" }
  }
  expect_failures = [var.workload_digests]
}
