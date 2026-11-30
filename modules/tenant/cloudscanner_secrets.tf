locals {
  # Generate key vault name with a hash of the org ID to avoid collisions
  # sha1() gives us 40 chars, we only take the first 14 to make it an even 24 characters - max allowed
  # Not using the resource suffix here, we've a better chance of global uniqueness with this approach.
  # Max length is 24, prefix 3 + suffix 10 + hash 11
  key_vault_name = "kv-${substr(sha1(var.upwind_organization_id), 0, 11)}${var.resource_suffix}"
}

# Create Azure Key Vault for organization-wide secrets
# No purge protection because we can just set up new secrets no bother.
resource "azurerm_key_vault" "orgwide_key_vault" {
  count                      = local.cloudscanner_enabled ? 1 : 0
  name                       = local.key_vault_name
  location                   = azurerm_resource_group.orgwide_resource_group[0].location
  resource_group_name        = azurerm_resource_group.orgwide_resource_group[0].name
  tenant_id                  = data.azurerm_subscription.orchestrator.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = true

  # Fully disable public network access when running in private network mode.
  # In that mode Terraform cannot reach the vault, so the scanner secrets are added manually by the customer.
  public_network_access_enabled = !var.key_vault_private_network

  # Deny public access if key_vault_deny_traffic is true
  dynamic "network_acls" {
    for_each = var.key_vault_deny_traffic ? [1] : []
    content {
      default_action = "Deny"                 # Block all access by default
      bypass         = "AzureServices"        # Allow trusted Microsoft services (Container Apps, etc.)
      ip_rules       = var.key_vault_ip_rules # IP addresses or CIDR blocks that should be able to access the Key Vault
    }
  }

  # UpwindKeyVaultRole names this vault's purpose. UpwindComponent / UpwindOrgId are what
  # onboarding-service searches on, and every Upwind resource in this resource group carries them,
  # so a second Key Vault added here for an unrelated reason would be indistinguishable by location
  # alone. This tag is what tells them apart. onboarding-service only reads it to break a tie, so
  # vaults deployed before it existed keep resolving without a backfill.
  tags = merge(var.tags, {
    "UpwindComponent"    = "CloudScanner"
    "UpwindOrgId"        = var.upwind_organization_id
    "DenyPublicAccess"   = var.key_vault_deny_traffic || var.key_vault_private_network ? "true" : "false"
    "UpwindKeyVaultRole" = "OrgWide"
  })
}

# Create private DNS zone for Key Vault, dns links will be added per cloudscanner deployment
resource "azurerm_private_dns_zone" "orgwide_keyvault_dns_zone" {
  count               = local.cloudscanner_enabled && (var.key_vault_deny_traffic || var.key_vault_private_network) ? 1 : 0
  name                = local.azure_environment == "usgovernment" ? "privatelink.vaultcore.usgovcloudapi.net" : "privatelink.vaultcore.azure.net"
  resource_group_name = azurerm_resource_group.orgwide_resource_group[0].name

  lifecycle {
    # The zone is created in azure_cloudscanner_location's cloud, so an explicit
    # azure_environment that names the other cloud would build the wrong zone name.
    precondition {
      condition     = var.azure_environment == null || (var.azure_environment == "usgovernment") == local.azure_location_is_usgovernment
      error_message = "azure_environment = \"${coalesce(var.azure_environment, "public")}\" does not match azure_cloudscanner_location = \"${var.azure_cloudscanner_location}\", which is in Azure ${local.azure_location_is_usgovernment ? "Government" : "public cloud"}. Leave azure_environment unset to follow the location, or fix whichever is wrong."
    }
  }
}

resource "azurerm_role_assignment" "kv_admin" {
  count                = local.cloudscanner_enabled ? 1 : 0
  scope                = azurerm_key_vault.orgwide_key_vault[0].id
  role_definition_name = "Key Vault Administrator"
  principal_id         = data.azuread_client_config.current.object_id
}

resource "azurerm_role_assignment" "kv_secrets_worker" {
  count                = local.cloudscanner_enabled ? 1 : 0
  scope                = azurerm_key_vault.orgwide_key_vault[0].id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.worker_user_assigned_identity[0].principal_id
}

resource "azurerm_role_assignment" "kv_secrets_scaler" {
  count                = local.cloudscanner_enabled ? 1 : 0
  scope                = azurerm_key_vault.orgwide_key_vault[0].id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.scaler_user_assigned_identity[0].principal_id
}

# Wait for the Key Vault Administrator role assignment to propagate to the vault data plane
# before writing secrets. RBAC assignments are eventually consistent: depends_on guarantees the
# assignment is created in ARM, but not that it has reached the data plane. Without this wait the
# first apply fails with a 403 on the secret write and only succeeds on a subsequent apply.
resource "time_sleep" "kv_admin_role_assignment_wait" {
  count           = local.cloudscanner_enabled && !var.key_vault_private_network ? 1 : 0
  depends_on      = [azurerm_role_assignment.kv_admin]
  create_duration = var.azure_role_definition_wait_time
}

# Add organization-wide secrets to Key Vault.
# Skipped in private network mode: Terraform cannot reach a vault with public network access
# disabled, so the customer must add 'upwind-client-id' and 'upwind-client-secret' manually
# (see the key_vault_name output).
resource "azurerm_key_vault_secret" "scanner_client_id" {
  count        = local.cloudscanner_enabled && !var.key_vault_private_network ? 1 : 0
  name         = "upwind-client-id"
  value        = var.scanner_client_id
  key_vault_id = azurerm_key_vault.orgwide_key_vault[0].id
  depends_on   = [time_sleep.kv_admin_role_assignment_wait]
  tags         = var.tags
}

resource "azurerm_key_vault_secret" "scanner_client_secret" {
  count        = local.cloudscanner_enabled && !var.key_vault_private_network ? 1 : 0
  name         = "upwind-client-secret"
  value        = var.scanner_client_secret
  key_vault_id = azurerm_key_vault.orgwide_key_vault[0].id
  depends_on   = [time_sleep.kv_admin_role_assignment_wait]
  tags         = var.tags
}

# Log Analytics Workspace for Key Vault diagnostic logging
resource "azurerm_log_analytics_workspace" "kv_logging" {
  count               = local.cloudscanner_enabled && var.key_vault_logging_enabled ? 1 : 0
  name                = "law-${local.key_vault_name}"
  location            = azurerm_resource_group.orgwide_resource_group[0].location
  resource_group_name = azurerm_resource_group.orgwide_resource_group[0].name
  sku                 = "PerGB2018"
  retention_in_days   = var.key_vault_logging_retention_in_days
  tags                = var.tags
}

# Diagnostic setting to capture Key Vault audit events and metrics
resource "azurerm_monitor_diagnostic_setting" "kv_diagnostics" {
  count                      = local.cloudscanner_enabled && var.key_vault_logging_enabled ? 1 : 0
  name                       = "kv-diagnostics"
  target_resource_id         = azurerm_key_vault.orgwide_key_vault[0].id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.kv_logging[0].id

  enabled_log {
    category = "AuditEvent"
  }

  enabled_metric {
    category = "AllMetrics"
  }
}
