locals {
  # This variable may be marked as sensitive if the scanner_client_id variable is sourced from a sensitive data source (e.g., Key Vault)
  # Always disabled in SaaS mode (no customer-side scanner infrastructure).
  # In private network mode the customer supplies the scanner secrets directly to the Key Vault, so scanner_client_id is not required to enable CloudScanner.
  cloudscanner_enabled_sensitive = !var.saas_enabled && var.azure_orchestrator_subscription_id != "" && (var.scanner_client_id != "" || var.key_vault_private_network)

  # Remove sensitive marking if present (e.g., from Key Vault data source), otherwise use value as-is
  # This handles both plaintext and sensitive-marked values gracefully
  cloudscanner_enabled = try(nonsensitive(local.cloudscanner_enabled_sensitive), local.cloudscanner_enabled_sensitive)

  # Azure Government regions are usgov* (usgovvirginia, usgovarizona, usgovtexas)
  # and, for DoD, usdod* (usdodeast, usdodcentral). Display names ("US Gov
  # Virginia") are accepted too. DoD shares Azure Government's endpoints, so both
  # map to usgovernment.
  azure_location_is_usgovernment = can(regex("^us(gov|dod)", lower(replace(var.azure_cloudscanner_location, " ", ""))))

  # The cloud the tenant lives in: azure_environment when set, else the one
  # azure_cloudscanner_location is in.
  azure_environment = coalesce(var.azure_environment, local.azure_location_is_usgovernment ? "usgovernment" : "public")
}

resource "azurerm_resource_group" "orgwide_resource_group" {
  count    = local.cloudscanner_enabled ? 1 : 0
  name     = "upwind-cs-rg-${var.upwind_organization_id}"
  location = var.azure_cloudscanner_location
  tags     = var.tags
}
