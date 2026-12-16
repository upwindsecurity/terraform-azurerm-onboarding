output "upwind_next_step" {
  description = "The instructions for the next step in the process."
  value       = "Please proceed to the Upwind console at ${local.upwind_console_url} to continue with the next steps of the process."
}

output "azure_tenant_id" {
  description = "The unique identifier for the current Azure tenant."
  value       = data.azuread_client_config.current.tenant_id
}

output "azure_application_client_id" {
  description = "Client ID of the org's Upwind-minted Fetcher (WIF) app registration (null in SaaS mode, or when only fetcher_app_service_principal_object_id was supplied)."
  value       = local.wif_enabled && var.fetcher_app_client_id != "" ? var.fetcher_app_client_id : null
}

output "azure_service_principal_id" {
  description = "The unique identifier for the Azure AD service principal."
  value       = local.service_principal_object_id
}

output "key_vault_name" {
  description = "The name of the CloudScanner Key Vault, or null if CloudScanner is not enabled. When key_vault_private_network is true, add the scanner credentials from the Upwind console to this vault as secrets named 'upwind-client-id' and 'upwind-client-secret' (names must be exact)."
  value       = local.cloudscanner_enabled ? azurerm_key_vault.orgwide_key_vault[0].name : null
}

output "key_vault_log_analytics_workspace_id" {
  value       = var.key_vault_logging_enabled && local.cloudscanner_enabled ? azurerm_log_analytics_workspace.kv_logging[0].id : null
  description = "The ID of the Log Analytics Workspace used for Key Vault diagnostic logging, or null if logging is not enabled."
}

output "saas_snapshot_service_principal_object_id" {
  description = "SaaS mode: object ID of the Snapshot app registration service principal - supplied via snapshot_app_service_principal_object_id, or created by the module (null when saas_enabled is false)."
  value       = var.saas_enabled ? local.saas_snapshot_sp_object_id : null
}

output "saas_fetcher_service_principal_object_id" {
  description = "SaaS mode: object ID of the Fetcher app registration service principal - supplied via fetcher_app_service_principal_object_id, or created by the module (null when saas_enabled is false)."
  value       = var.saas_enabled ? local.saas_fetcher_sp_object_id : null
}
