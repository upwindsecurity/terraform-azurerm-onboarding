locals {
  # If tenant ID is supplied, use it as the management group
  # Otherwise use the provided management group IDs for backwards compatibility
  management_group_ids = var.azure_tenant_id != "" ? [var.azure_tenant_id] : var.azure_management_group_ids

  # Normalize management group IDs to handle both formats (name only or full resource ID)
  normalized_management_group_ids = [
    for mg_id in local.management_group_ids :
    startswith(mg_id, "/providers/Microsoft.Management/managementGroups/") ?
    mg_id : "/providers/Microsoft.Management/managementGroups/${mg_id}"
  ]

  # Bare management group names - the azurerm_management_group data source keys
  # off the name, never the full resource ID.
  management_group_names = [
    for mg_id in local.management_group_ids : reverse(split("/", mg_id))[0]
  ]

  orchestrator_subscription_scope = "/subscriptions/${var.azure_orchestrator_subscription_id}"
  using_sub_management_group      = var.azure_tenant_id == "" && length(var.azure_management_group_ids) > 0

  # An exclude filter is the only thing that has to expand a management-group /
  # tenant-root scope into an explicit per-subscription list.
  using_exclude_subscriptions = (
    length(var.cloudapi_exclude_subscriptions) > 0 ||
    length(var.cloudscanner_exclude_subscriptions) > 0
  )

  # Where that expansion sources its subscriptions from. Management-group scoped
  # onboarding walks its own hierarchy; only tenant-scoped onboarding reads the
  # tenant-wide subscription list (see the two data sources below).
  enumerate_management_group_subscriptions = local.using_exclude_subscriptions && local.using_sub_management_group
  enumerate_tenant_subscriptions           = local.using_exclude_subscriptions && !local.using_sub_management_group

  # Subscription universe the exclude filters are applied to.
  #
  # Management group scope (azure_management_group_ids set, azure_tenant_id empty):
  # only the subscriptions under those management groups, nested ones included.
  # It must never fall back to the tenant subscription list - that would grant
  # roles on subscriptions outside the management group hierarchy and require
  # tenant-wide visibility the runner may not have (the same failure mode the
  # subscription scope option fixes for runners without tenant-root RBAC admin).
  #
  # Tenant scope (azure_tenant_id set): every subscription visible to the
  # provider credentials, as before.
  exclude_candidate_subscription_ids = local.using_sub_management_group ? distinct([
    for sub_id in flatten([for mg in data.azurerm_management_group.scope : mg.all_subscription_ids]) :
    reverse(split("/", sub_id))[0]
    ]) : [
    for sub in flatten(data.azurerm_subscriptions.all[*].subscriptions) : sub.subscription_id
  ]

  # Determine effective scopes for service principal role assignments
  # Priority logic:
  # 1. If include list is provided: use only those subscriptions (overrides management groups)
  # 2. If exclude list is provided: expand to subscription-level assignments, excluding specified ones
  #    - Under a management group scope the expansion covers that hierarchy only;
  #      under a tenant scope it covers the tenant
  # 3. Otherwise: use management group scopes (or tenant root if azure_tenant_id is set)
  base_effective_scopes = length(var.cloudapi_include_subscriptions) > 0 ? [
    for sub_id in var.cloudapi_include_subscriptions :
    "/subscriptions/${sub_id}"
    ] : (
    length(var.cloudapi_exclude_subscriptions) > 0 ? [
      for sub_id in local.exclude_candidate_subscription_ids :
      "/subscriptions/${sub_id}"
      if !contains(var.cloudapi_exclude_subscriptions, sub_id)
    ] : local.normalized_management_group_ids
  )

  # Determine final effective scopes with orchestrator subscription handling:
  #
  # Scenario 1: Root tenant management group (azure_tenant_id is set)
  #   - Use the tenant root scope only
  #   - Don't add orchestrator subscription separately (already covered by tenant root)
  #
  # Scenario 2: Sub-management group (azure_management_group_ids is set, azure_tenant_id is empty)
  #   - Use the sub-management group scope
  #   - Add orchestrator subscription explicitly (may not be in the sub-management group hierarchy)
  #
  # Scenario 3: Explicit include/exclude subscription lists
  #   - Use the computed subscription list
  #   - Add orchestrator subscription only if not already in the list
  effective_scopes = (
    length(var.cloudapi_include_subscriptions) == 0 &&
    length(var.cloudapi_exclude_subscriptions) == 0 &&
    local.using_sub_management_group
    ) ? concat(local.base_effective_scopes, [local.orchestrator_subscription_scope]) : (
    # For include/exclude lists, only add orchestrator if not already present
    length(var.cloudapi_include_subscriptions) > 0 || length(var.cloudapi_exclude_subscriptions) > 0 ?
    (!contains(local.base_effective_scopes, local.orchestrator_subscription_scope) ?
      concat(local.base_effective_scopes, [local.orchestrator_subscription_scope]) :
      local.base_effective_scopes
    ) : local.base_effective_scopes
  )

  # Construct a map of role assignments using combinations of scopes and built-in roles.
  # This map is only created if there are valid scopes and roles to process.
  builtin_role_assignments = (
    !var.saas_enabled &&
    length(local.effective_scopes) > 0 &&
    length(var.azure_roles) > 0
    ? {
      for pair in setproduct(
        local.effective_scopes,
        var.azure_roles,
      ) :
      "${pair[0]}|${pair[1]}" => {
        scope = pair[0]
        role  = pair[1]
      }
    }
    : {}
  )

  # Define the scopes for custom role assignments.
  custom_role_assignments = (
    !var.saas_enabled &&
    length(var.azure_custom_role_permissions) > 0
    ? toset([
      for scope in local.effective_scopes :
      scope
    ])
    : []
  )

  # Self-hosted onboarding is workload identity federation only: the auth identity is the
  # org's Upwind-minted Fetcher (WIF) app registration, whose service principal this tenant
  # trusts. No app registration, client secret or credential submission. SaaS mode uses its
  # own app registrations (saas.tf).
  wif_enabled      = !var.saas_enabled
  create_wif_sp    = local.wif_enabled && var.fetcher_app_service_principal_object_id == ""
  wif_sp_object_id = var.fetcher_app_service_principal_object_id != "" ? var.fetcher_app_service_principal_object_id : one(azuread_service_principal.wif[*].object_id)

  # The Fetcher SP in self-hosted mode; null in SaaS mode (see saas.tf).
  service_principal_object_id = local.wif_enabled ? local.wif_sp_object_id : null
}

# Retrieve the current Azure AD client configuration.
data "azuread_client_config" "current" {}

# to check that the principal applying this TF is pointed at the orchestrator subscription
data "azurerm_client_config" "current" {}

# Get all subscriptions visible to the provider credentials, for exclude logic.
# Read only by tenant-scoped onboarding: a management group scoped onboarding
# enumerates its own hierarchy instead (data.azurerm_management_group.scope), so
# it never depends on - or is widened by - the tenant subscription list.
data "azurerm_subscriptions" "all" {
  count = local.enumerate_tenant_subscriptions ? 1 : 0
}

# The configured management groups, used to enumerate the subscriptions beneath
# them for exclude logic. all_subscription_ids covers nested management groups,
# so an exclude filter on a management group scope stays inside that hierarchy.
data "azurerm_management_group" "scope" {
  for_each = local.enumerate_management_group_subscriptions ? toset(local.management_group_names) : toset([])

  name = each.value
}

# Retrieve the orchestrator Azure subscription details.
data "azurerm_subscription" "orchestrator" {
  subscription_id = var.azure_orchestrator_subscription_id

  lifecycle {
    precondition {
      condition     = data.azurerm_client_config.current.subscription_id == var.azure_orchestrator_subscription_id
      error_message = "The current subscription ID does not match the provided orchestrator subscription ID."
    }
  }
}

# Self-hosted mode: materialize the service principal of the org's Upwind-minted
# Fetcher (WIF) app registration (skipped when fetcher_app_service_principal_object_id
# is supplied). The app registration lives in Upwind's tenant with the
# azure-auth-service federated credential; this tenant only trusts its SP.
resource "azuread_service_principal" "wif" {
  count        = local.create_wif_sp ? 1 : 0
  client_id    = var.fetcher_app_client_id
  use_existing = true

  lifecycle {
    precondition {
      condition     = var.fetcher_app_client_id != ""
      error_message = "FedRAMP onboarding requires workload identity federation: set fetcher_app_client_id (to create the SP) or fetcher_app_service_principal_object_id (to use an existing one). Both are shown in the Upwind console after adding the Azure organization."
    }
  }
}

# Assign built-in roles to the service principal.
resource "azurerm_role_assignment" "builtin" {
  for_each = local.builtin_role_assignments

  principal_id         = local.service_principal_object_id
  role_definition_name = each.value.role
  scope                = each.value.scope
}

# Define custom role definition.
resource "azurerm_role_definition" "custom" {
  for_each = local.custom_role_assignments

  # Same name as the ARM template (mg-roles.bicep / sub-roles.bicep) and the SaaS
  # path (saas.tf): UpwindCustomRole-<org-id><suffix>-<scope id>, unique per scope.
  name  = "UpwindCustomRole-${local.resource_suffix}-${split("/", each.value)[length(split("/", each.value)) - 1]}"
  scope = each.value

  permissions {
    actions     = var.azure_custom_role_permissions
    not_actions = []
  }
}

# Assign the custom role to the service principal.
resource "azurerm_role_assignment" "custom" {
  for_each = local.custom_role_assignments

  principal_id       = local.service_principal_object_id
  role_definition_id = azurerm_role_definition.custom[each.value].role_definition_resource_id
  scope              = each.value
}

# endregion
