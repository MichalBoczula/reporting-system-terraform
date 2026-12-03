locals {
  shared_env = {
    MONGODB_DATABASE     = "reporting"
    INPUT_CONTAINER_URL  = azurerm_storage_container.reports["inputs"].url
    OUTPUT_CONTAINER_URL = azurerm_storage_container.reports["outputs"].url
  }
  api_env = merge(local.shared_env, {
    AZURE_CLIENT_ID       = azurerm_user_assigned_identity.workload["api"].client_id
    ENTRA_TENANT_ID       = var.tenant_id
    ENTRA_AUDIENCE        = azuread_application.api.client_id
    AZURE_SUBSCRIPTION_ID = var.subscription_id
    JOB_RESOURCE_GROUP    = azurerm_resource_group.dev.name
    JOB_NAME              = local.job_name
    JOB_CONTAINER         = "supervisor"
  })
  supervisor_env = merge(local.shared_env, {
    REPORTING_LANGSMITH_ENABLED = tostring(var.enable_langsmith)
    LANGSMITH_PROJECT           = "reporting-system-dev"
    LANGSMITH_TRACING           = "false"
    AZURE_CLIENT_ID             = azurerm_user_assigned_identity.workload["supervisor"].client_id
    INFERENCE_URL               = "https://${local.gateway_host}:8443"
    INFERENCE_SCOPE             = "${azuread_application_identifier_uri.resource["gateway"].identifier_uri}/.default"
  })
}
resource "azurerm_container_app_job" "supervisor" {
  count                        = local.deploy ? 1 : 0
  name                         = local.job_name
  location                     = var.location
  resource_group_name          = azurerm_resource_group.dev.name
  container_app_environment_id = azurerm_container_app_environment.dev.id
  workload_profile_name        = "Consumption"
  replica_timeout_in_seconds   = 1800
  replica_retry_limit          = 0
  manual_trigger_config {
    parallelism              = 1
    replica_completion_count = 1
  }
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.workload["supervisor"].id]
  }
  registry {
    server   = azurerm_container_registry.dev.login_server
    identity = azurerm_user_assigned_identity.workload["supervisor"].id
  }
  secret {
    name                = "mongodb"
    identity            = azurerm_user_assigned_identity.workload["supervisor"].id
    key_vault_secret_id = "${azurerm_key_vault.dev.vault_uri}secrets/mongodb-supervisor-uri"
  }
  dynamic "secret" {
    for_each = var.enable_langsmith ? [1] : []
    content {
      name                = "langsmith"
      identity            = azurerm_user_assigned_identity.workload["supervisor"].id
      key_vault_secret_id = "${azurerm_key_vault.dev.vault_uri}secrets/langsmith-api-key"
    }
  }
  template {
    container {
      name   = "supervisor"
      image  = "${azurerm_container_registry.dev.login_server}/reporting-system-supervisor@${var.workload_digests.supervisor}"
      cpu    = 1
      memory = "2Gi"
      env {
        name        = "MONGODB_URI"
        secret_name = "mongodb"
      }
      dynamic "env" {
        for_each = var.enable_langsmith ? [1] : []
        content {
          name        = "LANGSMITH_API_KEY"
          secret_name = "langsmith"
        }
      }
      dynamic "env" {
        for_each = local.supervisor_env
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }
  depends_on = [azurerm_role_assignment.langsmith, azurerm_role_assignment.pull, azurerm_role_assignment.mongo_secret, azurerm_role_assignment.blob, azuread_app_role_assignment.invoke, azurerm_private_dns_zone_virtual_network_link.dev, azurerm_private_endpoint.service]
  tags       = local.tags
}
resource "azurerm_container_app" "api" {
  count                        = local.deploy ? 1 : 0
  name                         = local.api_name
  resource_group_name          = azurerm_resource_group.dev.name
  container_app_environment_id = azurerm_container_app_environment.dev.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.workload["api"].id]
  }
  registry {
    server   = azurerm_container_registry.dev.login_server
    identity = azurerm_user_assigned_identity.workload["api"].id
  }
  secret {
    name                = "mongodb"
    identity            = azurerm_user_assigned_identity.workload["api"].id
    key_vault_secret_id = "${azurerm_key_vault.dev.vault_uri}secrets/mongodb-api-uri"
  }
  ingress {
    external_enabled = false
    target_port      = 8080
    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }
  template {
    # The API hosts the leased command dispatcher, which must keep polling while idle.
    min_replicas = 1
    max_replicas = 1
    container {
      name   = "api"
      image  = "${azurerm_container_registry.dev.login_server}/reporting-system-api@${var.workload_digests.api}"
      cpu    = 0.5
      memory = "1Gi"
      readiness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/ready"
      }
      env {
        name        = "MONGODB_URI"
        secret_name = "mongodb"
      }
      dynamic "env" {
        for_each = local.api_env
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }
  depends_on = [azurerm_role_assignment.launcher, azurerm_role_assignment.mongo_secret]
  tags       = local.tags
}
resource "azurerm_container_app" "web" {
  count                        = local.deploy ? 1 : 0
  name                         = local.web_name
  resource_group_name          = azurerm_resource_group.dev.name
  container_app_environment_id = azurerm_container_app_environment.dev.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.workload["web"].id]
  }
  registry {
    server   = azurerm_container_registry.dev.login_server
    identity = azurerm_user_assigned_identity.workload["web"].id
  }
  secret {
    name = "portal-config"
    value = jsonencode({
      tenantId = var.tenant_id
      clientId = azuread_application.portal.client_id
      apiScope = "${azuread_application_identifier_uri.resource["api"].identifier_uri}/access_as_user"
    })
  }
  ingress {
    external_enabled = true
    target_port      = 8080
    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }
  template {
    min_replicas = 0
    max_replicas = 1
    volume {
      name         = "config"
      storage_type = "Secret"
    }
    container {
      name   = "web"
      image  = "${azurerm_container_registry.dev.login_server}/reporting-system-web@${var.workload_digests.web}"
      cpu    = 0.25
      memory = "0.5Gi"
      env {
        name  = "REPORTING_API_ORIGIN"
        value = "https://${azurerm_container_app.api[0].ingress[0].fqdn}"
      }
      volume_mounts {
        name     = "config"
        path     = "/usr/share/nginx/html/config.json"
        sub_path = "portal-config"
      }
      readiness_probe {
        transport = "HTTP"
        path      = "/config.json"
        port      = 8080
      }
    }
  }
  depends_on = [azurerm_role_assignment.pull, azuread_application_pre_authorized.portal]
  tags       = local.tags
}
