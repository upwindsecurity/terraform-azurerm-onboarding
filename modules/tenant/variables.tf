# region upwind

variable "upwind_organization_id" {
  description = "The identifier of the Upwind organization to integrate with."
  type        = string
}

variable "upwind_client_id" {
  description = "The client ID used for authentication with the Upwind Authorization Service. Required for legacy client-secret onboarding; not used when saas_enabled or use_workload_identity_federation is true (both are secretless and make no Upwind API call)."
  type        = string
  default     = ""

  validation {
    condition     = var.saas_enabled || var.use_workload_identity_federation || var.upwind_client_id != ""
    error_message = "upwind_client_id must be provided and cannot be empty for legacy client-secret onboarding (not required when saas_enabled or use_workload_identity_federation is true)."
  }
}

variable "upwind_client_secret" {
  description = "The client secret for authentication with the Upwind Authorization Service. Required for legacy client-secret onboarding; not used when saas_enabled or use_workload_identity_federation is true."
  type        = string
  sensitive   = true
  default     = ""

  validation {
    condition     = var.saas_enabled || var.use_workload_identity_federation || var.upwind_client_secret != ""
    error_message = "upwind_client_secret must be provided and cannot be empty for legacy client-secret onboarding (not required when saas_enabled or use_workload_identity_federation is true)."
  }
}

variable "scanner_client_id" {
  description = "The client ID used for authentication with the Upwind CloudScanner Service."
  type        = string
  default     = ""
}

variable "scanner_client_secret" {
  description = "The client secret for authentication with the Upwind CloudScanner Service."
  type        = string
  sensitive   = true
  default     = ""

  validation {
    condition     = var.scanner_client_id == "" || var.scanner_client_secret != ""
    error_message = "scanner_client_secret must be provided and non-empty when scanner_client_id is specified."
  }
}

variable "upwind_auth_endpoint" {
  description = "The Authentication API endpoint."
  type        = string
  default     = "https://auth.upwind.io"
}

variable "upwind_integration_endpoint" {
  description = "The Integration API endpoint."
  type        = string
  default     = "https://integration.upwind.io"
}

variable "upwind_region" {
  description = "The region where the Upwind components will be deployed. Must be 'us', 'eu', 'ap', 'au', 'ca', 'me', or 'pdcXX' (e.g. 'pdc02')"
  type        = string
  default     = "us"

  validation {
    condition     = contains(["us", "eu", "me", "ap", "au", "ca"], var.upwind_region) || can(regex("^pdc[0-9]{2}$", var.upwind_region))
    error_message = "upwind_region must be one of 'us', 'eu', 'ap', 'au', 'ca', 'me', or 'pdcXX' (where XX is two digits, e.g. 'pdc02')."
  }
}

# endregion upwind

# region azure

variable "azure_tenant_id" {
  description = "The Azure Tenant that will be onboarded to the Upwind organization."
  type        = string
  default     = ""
}

variable "azure_management_group_ids" {
  description = "List of management group names (not full resource IDs) to grant read access to. For example, use 'upwindsecurity-sandbox' instead of '/providers/Microsoft.Management/managementGroups/upwindsecurity-sandbox'. Can be combined with subscription include/exclude filters to further refine the scope."
  type        = list(string)
  default     = []

  validation {
    condition     = var.azure_tenant_id != "" || length(var.azure_management_group_ids) > 0
    error_message = "Either azure_tenant_id or at least one azure_management_group_ids must be provided to determine the scope of role assignments."
  }
}

variable "azure_application_client_id" {
  description = "Optional client ID of an existing Azure AD application. If provided, the module will use this existing application instead of creating a new one. Mutually exclusive with azure_application_name_prefix. MSGraph permissions need to be configured manually for the existing application. Note: for a multi-tenant application registered in a different tenant, a service principal for the application must already exist in the tenant being onboarded (e.g. created via `az ad sp create --id <client_id>` or via admin consent at <https://login.microsoftonline.com/{tenant_id}/adminconsent?client_id={app_id}>) before running this module. In the multi-tenant case you must also set azure_application_service_principal_object_id — otherwise the data-source lookup of the application object fails at plan time, because the app registration lives in the home tenant and is not visible to the runner."
  type        = string
  default     = null

  validation {
    condition     = var.azure_application_client_id == null || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.azure_application_client_id))
    error_message = "The azure_application_client_id must be a valid GUID format."
  }
}

variable "azure_application_client_secret" {
  description = "Client secret for the existing Azure AD application. Required when azure_application_client_id is provided and organizational credentials will be created. Should be managed externally (e.g., Azure Portal, CLI, or separate automation)."
  type        = string
  default     = null
  sensitive   = true
  validation {
    condition     = var.azure_application_client_id == null || (var.azure_application_client_secret != null && var.azure_application_client_secret != "")
    error_message = "The azure_application_client_secret must be provided and non-empty when azure_application_client_id is specified."
  }
  validation {
    condition     = var.azure_application_client_secret == null || !can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.azure_application_client_secret))
    error_message = "The azure_application_client_secret appears to be a GUID, which is the secret ID rather than the secret value. Use the actual secret value from the Azure Portal (Certificates & secrets > Value column), not the Secret ID."
  }
}

variable "azure_application_service_principal_object_id" {
  description = "The service principal object ID of the existing Azure AD application. Optional, if provided the module will skip looking up the service principal object ID. Useful if graph permissions cannot be configured for the TF runner App Registration. Required when onboarding via a multi-tenant application registered in a different tenant: the app registration is not visible in the tenant being onboarded, so the data-source lookup of the application would fail at plan time — supplying the SP object ID directly bypasses that lookup. Should be managed externally (e.g., Azure Portal, CLI, or separate automation)."
  type        = string
  default     = null

  validation {
    condition     = var.azure_application_service_principal_object_id == null || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.azure_application_service_principal_object_id))
    error_message = "The azure_application_service_principal_object_id must be a valid GUID format."
  }
}

variable "azure_application_name_prefix" {
  description = "The prefix used for the name of the Azure AD application. The prefix used for the name of the Azure AD application. Only used when creating a new application (when azure_application_client_id is not provided)."
  type        = string
  default     = "upwindsecurity"
}

variable "azure_application_owners" {
  description = "List of user IDs that will be set as owners of the Azure application. Each ID should be in the form of a GUID. If this list is left empty, the owner defaults to the authenticated principal. Only used when creating a new application (when azure_application_client_id is not provided)."
  type        = list(string)
  default     = []
}

variable "azure_application_msgraph_roles" {
  description = "List of Microsoft Graph API roles that should be granted to the Azure AD application. These permissions are required for platform functionality and will be applied to both new and existing applications."
  type        = list(string)
  default = [
    "User.Read.All",
    "Group.Read.All",
    "RoleManagement.Read.All",
    "Directory.Read.All",
    "Policy.Read.All",
    "UserAuthenticationMethod.Read.All",
  ]
}

variable "azure_roles" {
  description = "The names of the Azure roles that should be assigned to the service principal for CSPM inventory purposes."
  type        = list(string)
  default = [
    # Core read access
    "Reader",

    # Security and compliance readers
    "Security Reader",

    # Data and storage readers
    "Key Vault Reader",
    "Cosmos DB Account Reader Role",
    "Backup Reader",

    # Service-specific readers
    "Log Analytics Reader",
    "Cognitive Services Data Reader",
  ]
}

# tflint-ignore: terraform_unused_declarations
variable "azure_custom_role_name_prefix" {
  description = "DEPRECATED: no longer used. The custom role is named UpwindCustomRole-<org-id><suffix>-<scope id>, matching the ARM template. Kept so existing callers do not break."
  type        = string
  default     = "upwindsecurity"
}

variable "azure_custom_role_permissions" {
  description = "List of custom permissions that should be granted to the service principal through a custom role."
  type        = list(string)
  default = [
    "Microsoft.Web/sites/config/list/Action",
  ]
}

variable "azure_role_definition_wait_time" {
  description = "The duration of time to wait after Azure role definitions are created to ensure full propagation and prevent timing issues in dependent resources."
  type        = string
  default     = "10s"
}

# This is needed for the organizational credentials.
variable "azure_orchestrator_subscription_id" {
  description = "The subscription ID where the Upwind components will be deployed. The module will assume deployment permissions in this subscription via a custom role definition."
  type        = string
}

# All of the resources in the org-wide resource group will be deployed to this region.
# This will not have any effect on cloud scanners deployed to different regions.
# We can still deploy resources to westeurope even though we have the org-wide resource group in eastus.
variable "azure_cloudscanner_location" {
  description = "The region where the org-wide resource group will be deployed. Also the location of the Azure SQL MI DSPM resource group when it is first created (later changes are ignored for that group: its scan instances are created per scanned region regardless)."
  type        = string
  default     = "westus"
}

variable "cloudscanner_deployment_role_enabled" {
  description = "Set to false when you deploy the CloudScanners yourself instead of letting Upwind deploy them. The CloudScannerDeploymentRole and its assignment to the onboarding service principal are then not created, so Upwind cannot create, update or remove scanner infrastructure in the orchestrator subscription; the shared CloudScanner resources (resource group, Key Vault, identities, worker, scaler and target roles) are unchanged. Upwind then cannot scale them either: the scaler job that ships in the scanner deployment does, running in your tenant as the scaler identity this module creates. That job reads the Key Vault over its public endpoint, so false cannot be combined with key_vault_deny_traffic or key_vault_private_network. Ask Upwind to set your organization to manual scanner deployment before applying with false. Switching an existing tenant from true to false takes away Upwind's rights to update or remove the scanners it already deployed, including during offboarding, so have those scanners removed in Upwind first. Ignored when CloudScanner is not enabled or saas_enabled is true."
  type        = bool
  default     = true

  validation {
    condition     = var.cloudscanner_deployment_role_enabled || var.saas_enabled || !(var.key_vault_deny_traffic || var.key_vault_private_network)
    error_message = "cloudscanner_deployment_role_enabled = false cannot be combined with key_vault_deny_traffic or key_vault_private_network. The scanners you deploy are scaled by a job in your tenant that reads the Key Vault over its public endpoint, so with a restricted Key Vault they would never scale."
  }
}

variable "disable_function_scanning" {
  description = "Legacy opt-out (poorly named): if true, disables the Storage Blob Data Reader / Storage File Data Privileged Reader grants that back DSPM. Retained for backwards compatibility; prefer upwind_feature_dspm_enabled to control DSPM. DSPM is enabled only when upwind_feature_dspm_enabled is true AND this is false. Setting it true also turns off Azure SQL Managed Instance DSPM (upwind_feature_dspm_azure_sql_managed_instance_enabled)."
  type        = bool
  default     = false
}

variable "upwind_feature_dspm_enabled" {
  description = "Opt-in control for Upwind DSPM (Data Security Posture Management). When true (default), onboarding grants data-plane blob read (Storage Blob Data Reader / Storage File Data Privileged Reader) and, in SaaS mode, mints the DSPM marker role the CloudScanner feature gate detects. Setting this to false ALSO disables Azure Function scanning: Function apps store their code in an Azure storage account, and reading that code relies on the same Storage Blob Data Reader grant - so turning DSPM off removes function-code visibility too. Coexists with the legacy disable_function_scanning: DSPM (and function scanning) is provisioned only when this is true AND disable_function_scanning is false. Setting this to false also turns off Azure SQL Managed Instance DSPM (upwind_feature_dspm_azure_sql_managed_instance_enabled)."
  type        = bool
  default     = true
}

variable "cloudapi_include_subscriptions" {
  description = "Optional list of subscription IDs to include for cloudapi service principal role assignments. If provided, cloudapi roles will only be assigned to these subscriptions. Mutually exclusive with cloudapi_exclude_subscriptions. Can be combined with azure_management_group_ids or azure_tenant_id. This will enable us to discover these subscriptions and the resources in them. CloudAPI scope should be a superset of cloudscanner scope."
  type        = list(string)
  default     = []
}

variable "cloudapi_exclude_subscriptions" {
  description = "Optional list of subscription IDs to exclude from cloudapi service principal role assignments. If provided, cloudapi roles will be assigned at the subscription level to every subscription in scope except these (instead of at management group level). Mutually exclusive with cloudapi_include_subscriptions. Note: When used with azure_management_group_ids (and azure_tenant_id unset), role assignments switch from management-group-level to subscription-level for the subscriptions under those management groups only, nested groups included - the tenant-wide subscription list is not used. With azure_tenant_id set, the expansion covers all tenant subscriptions. This will enable us to exclude subscriptions from the discovery process. CloudAPI scope should be a superset of cloudscanner scope."
  type        = list(string)
  default     = []
}

variable "cloudscanner_include_subscriptions" {
  description = "Optional list of subscription IDs to include for cloudscanner managed identity role assignments. If provided, cloudscanner roles will only be assigned to these subscriptions. Mutually exclusive with cloudscanner_exclude_subscriptions. Can be combined with azure_management_group_ids or azure_tenant_id. This will enable us to scan resources in these subscriptions. Cloudscanner scope should be a subset of cloudapi scope."
  type        = list(string)
  default     = []
}

variable "cloudscanner_exclude_subscriptions" {
  description = "Optional list of subscription IDs to exclude from cloudscanner managed identity role assignments. If provided, cloudscanner roles will be assigned at the subscription level to every subscription in scope except these (instead of at management group level). Mutually exclusive with cloudscanner_include_subscriptions. Note: When used with azure_management_group_ids (and azure_tenant_id unset), role assignments switch from management-group-level to subscription-level for the subscriptions under those management groups only, nested groups included - the tenant-wide subscription list is not used. With azure_tenant_id set, the expansion covers all tenant subscriptions. This will enable us to exclude subscriptions from the scanning process. Cloudscanner scope should be a subset of cloudapi scope."
  type        = list(string)
  default     = []
}

variable "function_storage_accounts" {
  description = "DEPRECATED: renamed to dspm_storage_accounts, which takes precedence when set - this name survives for backwards compatibility only. The list scopes the DSPM-gated data-plane grants (Storage Blob Data Reader / Storage File Data Privileged Reader), so it constrains BOTH DSPM's visibility AND Azure Function scanning's AAD fallback - not just function scanning, as this name suggests."
  type        = list(string)
  default     = []
}

variable "dspm_storage_accounts" {
  description = "Optional list of storage account resource IDs to scope the DSPM data-plane grants (Storage Blob Data Reader / Storage File Data Privileged Reader) to. When set, the grants are assigned only on these accounts instead of every cloudscanner scope; storage accounts created later are invisible to DSPM and to Azure Function scanning's AAD fallback until the list is refreshed and re-applied. An EMPTY list is treated as unset and falls back to the broad scopes - to remove the grants entirely use upwind_feature_dspm_enabled = false. Use scripts/list-function-storage-accounts.sh to discover candidates. Replaces the deprecated function_storage_accounts (this variable wins when both are set). Example: [\"/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.Storage/storageAccounts/{name}\"]"
  type        = list(string)
  default     = null

  validation {
    # Both set explicitly to different non-empty lists is a config contradiction -
    # fail the plan rather than silently preferring one.
    condition = (
      var.dspm_storage_accounts == null ||
      length(var.function_storage_accounts) == 0 ||
      toset(coalesce(var.dspm_storage_accounts, [])) == toset(var.function_storage_accounts)
    )
    error_message = "dspm_storage_accounts and its deprecated alias function_storage_accounts are both set with different values. Set only dspm_storage_accounts."
  }
}

variable "upwind_feature_dspm_azure_sql_managed_instance_enabled" {
  description = "Opt-in for Upwind DSPM scanning of Azure SQL Managed Instances. Also requires DSPM to be enabled (upwind_feature_dspm_enabled true and the legacy disable_function_scanning false): either DSPM opt-out wins. When true, the orchestrator subscription gets one resource group (upwind-cs-sqlmi-rg-<orgId>) for the scan instances and everything the executor creates around them, the restore executor's custom roles (Scan Instance Operator and Scan Network, plus, in Outpost, worker network join and read on the CloudScanner worker identity, which the executor makes each scan instance's Entra admin, and on the orchestrator subscription the right to register the Microsoft.Sql and Microsoft.Network resource providers), and, only when dspm_sql_tde_key_vault_ids lists vaults, a user-assigned identity for the scan instances (upwind-cs-sqlmi-scan-identity-<orgId>) with key access on them. The customer's source managed instances also get a read-only Backup Reader role, so the executor can restore from their backups: at the CloudScanner scopes by default, or only on the instances in dspm_sql_managed_instances. The executor creates each region's scan instance network and the instance itself on the first scan there. The roles go to the onboarding service principal in Outpost (requires CloudScanner to be enabled) and to the Snapshot app's service principal in SaaS. Role assignments can take more than 25 minutes to take effect after apply, so the first scan after a change may report permission errors until they do. Offboarding: remove the scanners/org in Upwind first, which discards the scan instances and their associated resources while the roles still exist, then set this to false or run terraform destroy, which deletes the then-empty resource group. Turning this off first removes the roles Upwind needs and strands whatever is still in the RG; the plan warns when a scan instance is still there, but terraform destroy doesn't run that check, so there is no warning on destroy (see the module README). If destroy has to delete resources itself, the azurerm provider needs features { resource_group { prevent_deletion_if_contains_resources = false } }, and it may need a retry: Azure holds a managed instance subnet for up to about 90 minutes after the last instance in it is removed. Outpost: if the CloudScanner worker's VNet uses custom DNS servers instead of Azure DNS, they must forward the privatelink.*.database.windows.net zones to Azure DNS (168.63.129.16)."
  type        = bool
  default     = false
}

variable "dspm_sql_managed_instances" {
  description = "Azure SQL MI DSPM, optional allowlist: ARM resource IDs of the source managed instances Upwind may restore from, e.g. [\"/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.Sql/managedInstances/{name}\"]. Empty (the default) grants the read-only Upwind DSPM SQL MI Backup Reader role (read the instances and their databases, read backups, read the TDE protector and the keys registered on the instance, and read platform metrics, which Azure can't limit to managed instances, so it covers every resource in those scopes) at the CloudScanner scopes, like the storage DSPM data readers: managed instances created later are covered with no Terraform change, and which ones are scanned is chosen in the Upwind console with the scanner's capability selectors. Those selectors aren't enforced in Azure: with the restore rights the executor holds on the scan instance, the empty-list default lets the principal restore any managed instance database under the CloudScanner scopes (tenant-wide by default) into Upwind's scan instance, i.e. read all of their data, just as the storage DSPM default lets it read every blob. Set this list to limit that to the instances you name. When set, the role is assigned on the listed instances only, and an instance added later isn't scanned until it's added here and the module is re-applied. Only used when upwind_feature_dspm_azure_sql_managed_instance_enabled is in effect. Sources on a customer-managed TDE key also need key access: see dspm_sql_tde_key_vault_ids."
  type        = list(string)
  default     = []
  # null means "none", as [] does, for wrapper modules that forward an unset input.
  nullable = false

  validation {
    condition = alltrue([
      for id in var.dspm_sql_managed_instances :
      can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+/providers/Microsoft\\.Sql/managedInstances/[^/]+$", id))
    ])
    error_message = "Each dspm_sql_managed_instances entry must be a managed instance ARM resource ID: /subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.Sql/managedInstances/{name}."
  }
}

variable "dspm_sql_tde_key_vault_ids" {
  description = "Azure SQL MI DSPM, customer-managed TDE keys: ARM resource IDs of the Key Vaults holding the source managed instances' TDE keys, e.g. [\"/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.KeyVault/vaults/{name}\"]. When the list isn't empty, a user-assigned identity for the scan instances (upwind-cs-sqlmi-scan-identity-<orgId>, in upwind-cs-sqlmi-rg-<orgId>) is created and gets the built-in Key Vault Crypto Service Encryption User role on each vault; leave it empty if all sources use service-managed keys. Sources whose keys Upwind can't use are skipped and reported as key_inaccessible. Which vaults to list, and the requirements on them (RBAC permission model, firewall, resource locks, rights to apply), are in the module README under \"customer-managed TDE keys\". Pass IDs known at plan time (built from names), not attributes of a vault created in the same apply. Only used when upwind_feature_dspm_azure_sql_managed_instance_enabled is in effect."
  type        = list(string)
  default     = []
  # null means "none", as [] does, for wrapper modules that forward an unset input.
  nullable = false

  validation {
    condition = alltrue([
      for id in var.dspm_sql_tde_key_vault_ids :
      can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourceGroups/[^/]+/providers/Microsoft\\.KeyVault/vaults/[^/]+$", id))
    ])
    error_message = "Each dspm_sql_tde_key_vault_ids entry must be a Key Vault ARM resource ID: /subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.KeyVault/vaults/{name}. Managed HSM isn't supported."
  }
}

# endregion azure

# region general

variable "resource_suffix" {
  description = "The suffix to append to all resources created by this module."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^[a-zA-Z0-9]{0,10}$", var.resource_suffix))
    error_message = "The resource suffix must be alphanumeric and cannot exceed 10 characters."
  }
}

variable "tags" {
  description = "Tags to apply to all resources."
  type        = map(string)
  default     = {}
}

variable "key_vault_deny_traffic" {
  type        = bool
  description = "Whether to deny traffic to the Key Vault using network ACLs. When true, only trusted Azure services and allowed IPs can access the vault."
  default     = false
}

variable "key_vault_ip_rules" {
  type        = list(string)
  description = "One or more IP Addresses, or CIDR Blocks which should be able to access the Key Vault. This is only relevant if key_vault_deny_traffic is set to true."
  default     = []
}

variable "key_vault_private_network" {
  type        = bool
  description = "Whether to provision the Key Vault with public network access fully disabled (private networking). When true, Terraform cannot reach the vault to write secrets, so the module will NOT create the 'upwind-client-id' and 'upwind-client-secret' secrets - you must add them manually (see the key_vault_name output). CloudScanner infrastructure is still provisioned without needing scanner_client_id/scanner_client_secret. Cannot be combined with key_vault_deny_traffic."
  default     = false

  validation {
    condition     = !(var.key_vault_private_network && var.key_vault_deny_traffic)
    error_message = "key_vault_private_network and key_vault_deny_traffic are mutually exclusive. Use key_vault_private_network for a fully private vault, or key_vault_deny_traffic with key_vault_ip_rules for IP-restricted public access."
  }
}

variable "key_vault_logging_enabled" {
  type        = bool
  description = "Whether to enable diagnostic logging for the Key Vault. When true, creates a Log Analytics Workspace and configures diagnostic settings to capture AuditEvent logs and AllMetrics."
  default     = false
}

variable "key_vault_logging_retention_in_days" {
  type        = number
  description = "The number of days to retain logs in the Log Analytics Workspace. Only relevant if key_vault_logging_enabled is true."
  default     = 30
}

# endregion general

# tflint-ignore: terraform_unused_declarations
variable "skip_app_service_provider_registration" {
  type        = bool
  description = "DEPRECATED: We have removed the need for this variable. Set to true to skip the Microsoft.App provider registration, recommended if running on Windows. If resource_providers_to_register is set to [\"Microsoft.App\"] on the azurerm provider, this can safely be set to true."
  default     = false
}

variable "create_organizational_credentials" {
  description = "Set to false to skip sending organizational credentials to Upwind. The default value for this variable should be set to true for onboarding deployments using 'terraform init && terraform apply' and set to false when offboarding using 'terraform destroy'. It is essential that it is reset appropriately for subsequent deploy / destroy attempts."
  type        = bool
  default     = true
}

# region saas

variable "saas_enabled" {
  description = "Enable SaaS (provider-hosted, secretless) onboarding. When true, the customer tenant only consents to Upwind's multi-tenant Snapshot and Fetcher app registrations and assigns them scoped roles at management-group (tenant-root) scope. No app registration, Key Vault, managed identities, scanner credentials, or Upwind API calls are created. It does create the central snapshots resource group and custom roles at the snapshot and read scopes (CloudScannerTargetRole, UpwindCustomRole and, with DSPM on, the UpwindDSPMEnabled marker). Azure SQL MI DSPM (upwind_feature_dspm_azure_sql_managed_instance_enabled), when on, also creates its scan resource group and custom roles, and, when dspm_sql_tde_key_vault_ids lists vaults, the scan instances' user-assigned identity; Upwind registers Microsoft.Sql and Microsoft.Network on the orchestrator subscription itself on the first scan, while Microsoft.ManagedIdentity must already be registered at apply when vaults are listed (see the module README). Self-hosted resources are skipped. Defaults to false (self-hosted, unchanged)."
  type        = bool
  default     = false
}

variable "use_workload_identity_federation" {
  description = "Self-hosted (outpost) mode: authenticate via workload identity federation instead of a client secret (UP-3278). When true (the default), the module uses WIF ONLY IF a WIF identity is available - i.e. fetcher_app_client_id or fetcher_app_service_principal_object_id is set, which happens when the org has azure-auth-service enabled and the Upwind console has surfaced the Fetcher app. In WIF mode no app registration or client secret is created in this tenant and no credentials are submitted to Upwind; instead the service principal of the org's Upwind-minted WIF app registration (the same Fetcher app the SaaS mode consents) is materialized here and granted the self-hosted role set. AUTO-FALLBACK: if no fetcher_* input is provided (org WITHOUT azure auth service, or an existing client-secret deployment), the module keeps the legacy client-secret flow instead of failing - so those customers can still onboard. Set false to pin the legacy client-secret flow explicitly regardless of fetcher_* inputs. Ignored when saas_enabled is true."
  type        = bool
  default     = true
}

variable "snapshot_app_client_id" {
  description = "SaaS mode: client ID of Upwind's multi-tenant Snapshot app registration. Its service principal is materialized in the customer tenant and granted read-only roles at the tenant-root management group (Reader + a CloudScannerTargetRole custom role + Storage Blob/File data-plane readers), plus snapshot write/delete (Disk Snapshot Contributor) confined to the central snapshots resource group in the orchestrator subscription (see customer_snapshot_resource_group). Required when saas_enabled is true, unless snapshot_app_service_principal_object_id is provided."
  type        = string
  default     = ""

  validation {
    condition     = var.snapshot_app_client_id == "" || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.snapshot_app_client_id))
    error_message = "The snapshot_app_client_id must be a valid GUID format."
  }
}

variable "fetcher_app_client_id" {
  description = "Client ID of the org's Upwind-minted multi-tenant Fetcher (WIF) app registration, shown in the Upwind console. SaaS mode: its service principal is materialized in the customer tenant and granted, at the tenant-root management group, the outpost app-registration role set: the built-in read roles (var.azure_roles) + a custom role (var.azure_custom_role_permissions). WIF mode: the same service principal is materialized and granted the full self-hosted role set instead. Required when saas_enabled or use_workload_identity_federation is true, unless fetcher_app_service_principal_object_id is provided."
  type        = string
  default     = ""

  validation {
    condition     = var.fetcher_app_client_id == "" || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.fetcher_app_client_id))
    error_message = "The fetcher_app_client_id must be a valid GUID format."
  }
}

variable "snapshot_app_service_principal_object_id" {
  description = "SaaS mode (optional): object ID of an existing service principal for Upwind's Snapshot app registration in the customer tenant. Provide this when the SP has already been created out-of-band (e.g. via admin consent / `az ad sp create`) and the Terraform runner lacks Microsoft Graph permissions to create it. When set, the module skips creating the service principal and assigns roles to this object ID directly; snapshot_app_client_id is then not required."
  type        = string
  default     = ""

  validation {
    condition     = var.snapshot_app_service_principal_object_id == "" || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.snapshot_app_service_principal_object_id))
    error_message = "The snapshot_app_service_principal_object_id must be a valid GUID format."
  }
}

variable "fetcher_app_service_principal_object_id" {
  description = "SaaS or WIF mode (optional): object ID of an existing service principal for the org's Fetcher (WIF) app registration in the customer tenant. Provide this when the SP has already been created out-of-band (e.g. via admin consent / `az ad sp create`) and the Terraform runner lacks Microsoft Graph permissions to create it. When set, the module skips creating the service principal and assigns roles to this object ID directly; fetcher_app_client_id is then not required. WIF mode: required when the SP already exists in the tenant (for example after admin consent or from another deployment). Without it the apply fails with an already-exists error rather than taking over an SP that terraform destroy would then delete."
  type        = string
  default     = ""

  validation {
    condition     = var.fetcher_app_service_principal_object_id == "" || can(regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$", var.fetcher_app_service_principal_object_id))
    error_message = "The fetcher_app_service_principal_object_id must be a valid GUID format."
  }
}

variable "customer_snapshot_resource_group" {
  description = "SaaS mode: name of the central snapshots resource group created in the orchestrator subscription (azure_orchestrator_subscription_id). The Snapshot SP's snapshot write/delete roles (Disk Snapshot Contributor) are confined to this RG instead of being granted tenant-wide. Defaults to upwind-cs-rg-<upwind_organization_id> when empty."
  type        = string
  default     = ""
}

# endregion saas
