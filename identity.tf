locals {
  permissions  = { for name in ["Reports.Read", "Reports.Generate", "Inference.Invoke", "access_as_user"] : name => uuidv5("url", "reporting-system/${name}") }
  board_groups = setunion(var.reader_group_ids, var.operator_group_ids)
}
resource "azuread_application" "api" {
  display_name     = "${local.name}-api"
  sign_in_audience = "AzureADMyOrg"
  api {
    requested_access_token_version = 2
    oauth2_permission_scope {
      id                         = local.permissions["access_as_user"]
      value                      = "access_as_user"
      type                       = "Admin"
      enabled                    = true
      admin_consent_display_name = "Access board reporting"
      admin_consent_description  = "Use the reporting API as the signed-in user."
    }
  }
  dynamic "app_role" {
    for_each = { "Reports.Read" = "Read published board editions", "Reports.Generate" = "Start and resume report runs" }
    content {
      id                   = local.permissions[app_role.key]
      value                = app_role.key
      display_name         = app_role.value
      description          = app_role.value
      enabled              = true
      allowed_member_types = ["User"]
    }
  }
  lifecycle { ignore_changes = [identifier_uris] }
}
resource "azuread_application" "gateway" {
  display_name     = "${local.name}-inference"
  sign_in_audience = "AzureADMyOrg"
  api { requested_access_token_version = 2 }
  optional_claims {
    access_token { name = "idtyp" }
  }
  app_role {
    id                   = local.permissions["Inference.Invoke"]
    value                = "Inference.Invoke"
    display_name         = "Invoke inference"
    description          = "Select a finding through the private inference gateway."
    enabled              = true
    allowed_member_types = ["Application"]
  }
  lifecycle { ignore_changes = [identifier_uris] }
}
resource "azuread_application_identifier_uri" "resource" {
  for_each       = { api = azuread_application.api, gateway = azuread_application.gateway }
  application_id = each.value.id
  identifier_uri = "api://${each.value.client_id}"
}
resource "azuread_application" "portal" {
  display_name     = "${local.name}-portal"
  sign_in_audience = "AzureADMyOrg"
  single_page_application { redirect_uris = ["${local.portal_origin}/"] }
  required_resource_access {
    resource_app_id = azuread_application.api.client_id
    resource_access {
      id   = local.permissions["access_as_user"]
      type = "Scope"
    }
  }
}
resource "azuread_application_pre_authorized" "portal" {
  application_id       = azuread_application.api.id
  authorized_client_id = azuread_application.portal.client_id
  permission_ids       = [local.permissions["access_as_user"]]
}
resource "azuread_service_principal" "resource" {
  for_each                     = { api = azuread_application.api.client_id, gateway = azuread_application.gateway.client_id, portal = azuread_application.portal.client_id }
  client_id                    = each.value
  app_role_assignment_required = each.key != "portal"
}
resource "azuread_app_role_assignment" "reader" {
  for_each            = local.board_groups
  principal_object_id = each.value
  app_role_id         = local.permissions["Reports.Read"]
  resource_object_id  = azuread_service_principal.resource["api"].object_id
}
resource "azuread_app_role_assignment" "operator" {
  for_each            = var.operator_group_ids
  principal_object_id = each.value
  app_role_id         = local.permissions["Reports.Generate"]
  resource_object_id  = azuread_service_principal.resource["api"].object_id
}
resource "azuread_app_role_assignment" "invoke" {
  principal_object_id = azurerm_user_assigned_identity.workload["supervisor"].principal_id
  app_role_id         = local.permissions["Inference.Invoke"]
  resource_object_id  = azuread_service_principal.resource["gateway"].object_id
}
resource "azurerm_role_assignment" "pull" {
  for_each                         = azurerm_user_assigned_identity.workload
  scope                            = azurerm_container_registry.dev.id
  role_definition_name             = "AcrPull"
  principal_id                     = each.value.principal_id
  skip_service_principal_aad_check = true
}
locals {
  blob_access = {
    api_inputs         = ["api", "inputs", "Storage Blob Data Reader"]
    api_outputs        = ["api", "outputs", "Storage Blob Data Reader"]
    supervisor_inputs  = ["supervisor", "inputs", "Storage Blob Data Reader"]
    supervisor_outputs = ["supervisor", "outputs", "Storage Blob Data Contributor"]
  }
}
resource "azurerm_role_assignment" "blob" {
  for_each                         = local.blob_access
  scope                            = azurerm_storage_container.reports[each.value[1]].id
  role_definition_name             = each.value[2]
  principal_id                     = azurerm_user_assigned_identity.workload[each.value[0]].principal_id
  skip_service_principal_aad_check = true
}
resource "azurerm_role_assignment" "mongo_secret" {
  for_each                         = local.deploy ? toset(["api", "supervisor"]) : toset([])
  scope                            = "${azurerm_key_vault.dev.id}/secrets/mongodb-${each.key}-uri"
  role_definition_name             = "Key Vault Secrets User"
  principal_id                     = azurerm_user_assigned_identity.workload[each.key].principal_id
  skip_service_principal_aad_check = true
}
resource "azurerm_role_definition" "launcher" {
  name        = "${local.name} start reporting job"
  scope       = azurerm_resource_group.dev.id
  description = "Read the supervisor template and start a manual execution."
  permissions {
    actions = ["Microsoft.App/jobs/read", "Microsoft.App/jobs/start/action"]
  }
  assignable_scopes = [azurerm_resource_group.dev.id]
}
resource "azurerm_role_assignment" "launcher" {
  count                            = local.deploy ? 1 : 0
  scope                            = azurerm_container_app_job.supervisor[0].id
  role_definition_id               = azurerm_role_definition.launcher.role_definition_resource_id
  principal_id                     = azurerm_user_assigned_identity.workload["api"].principal_id
  skip_service_principal_aad_check = true
}
