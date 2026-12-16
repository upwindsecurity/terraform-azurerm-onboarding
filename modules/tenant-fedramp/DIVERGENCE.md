# Intentional divergence from tenant

`tenant-fedramp` is a fork of `tenant`, and changes to the commercial module are normally ported here (the
`fedramp-sync` check enforces this). The entries below are differences that are deliberate: do **not** port them in
either direction.

When a commercial change must not be ported, add an entry here in the same pull request. That satisfies the
`fedramp-sync` check.

## Upwind connection

| | Commercial (`tenant`) | FedRAMP (this module) |
| --- | --- | --- |
| Inputs | `upwind_region`, `upwind_auth_endpoint`, `upwind_integration_endpoint` | `upwind = { domain }`, default `upwind.us` |
| Token endpoint | `auth.[<region>.]upwind.io` | `oauth.<domain>` |
| API | `integration.[<region>.]upwind.io` | `agent.<domain>` |
| Console link in `upwind_next_step` | `console.upwind.io` | `console.<domain>` |

**Why:** FedRAMP is a separate platform with its own domain and host names, and must never be pointed at the
commercial one; a non-production FedRAMP environment (GovDev) is selected by domain, not by a region customers could
see. The domain must be one of the FedRAMP domains (`upwind.us`, `govdev.upwind.dev`).

**Scope:** the `upwind` variable in `variables.tf`, the endpoint locals in `auth.tf`, `upwind_next_step` in
`outputs.tf`, and `tests/upwind_domain.tftest.hcl` (`tests/upwind_region.tftest.hcl` in commercial).

## Default Azure region

| | Commercial (`tenant`) | FedRAMP (this module) |
| --- | --- | --- |
| `azure_cloudscanner_location` default | `westus` | `usgovvirginia` |

**Why:** FedRAMP tenants are onboarded in Azure Government, which has no `westus`; with the commercial default the
first resource group create fails.

**Scope:** the `azure_cloudscanner_location` variable in `variables.tf`, and `tests/location.tftest.hcl`.

## Key Vault private DNS zone

| | Commercial (`tenant`) | FedRAMP (this module) |
| --- | --- | --- |
| Org-wide Key Vault private DNS zone | `privatelink.vaultcore.azure.net` | `privatelink.vaultcore.usgovcloudapi.net` in an Azure Government region (`usgov*`, `usdod*`), `privatelink.vaultcore.azure.net` otherwise |

**Why:** a Key Vault private endpoint only resolves through its own cloud's privatelink zone, and FedRAMP onboards
Azure Government tenants as well as public ones. Terraform can't read the provider's cloud, so the zone follows
`azure_cloudscanner_location`, which must already be a region in that cloud.

**Scope:** the zone locals and `azurerm_private_dns_zone.orgwide_keyvault_dns_zone` in `cloudscanner_secrets.tf`, and
`tests/keyvault_dns_zone.tftest.hcl`.

## No permission that reads customer secret values

| | Commercial (`tenant`) | FedRAMP (this module) |
| --- | --- | --- |
| `azure_roles` default | includes `Cosmos DB Account Reader Role` | without it |
| `azure_custom_role_permissions` default | `Microsoft.Web/sites/config/list/Action` | empty, so no custom role is created |
| CloudScannerTargetRole actions | include `Microsoft.Web/sites/config/list/action` | without it |
| CloudScannerAppServiceScmRole (`Microsoft.Web/sites/publish/Action`) | created with DSPM | not created |

**Why:** these let Upwind read secret values: Cosmos DB read-only account keys, and App Service application settings
and connection strings (storage keys, database connection strings), which SCM (Kudu) access also returns. The FedRAMP
authorization states that Upwind is not granted them. Without them the App Service settings and connection string
collectors get 403, and CloudScanner cannot scan Azure Functions, which locates the function package through the
application settings.

**Scope:** `azure_roles` and `azure_custom_role_permissions` in `variables.tf`, `cloudscanner_target_role_actions` and
the absent SCM role in `cloudscanner_iam.tf`, and `tests/no_secret_read_roles.tftest.hcl`.

## Workload identity federation only

| | Commercial (`tenant`) | FedRAMP (this module) |
| --- | --- | --- |
| Self-hosted sign-in | WIF when a Fetcher app is given, otherwise a client secret | WIF only; `fetcher_app_client_id` or `fetcher_app_service_principal_object_id` is required |
| Existing app registration (`azure_application_client_id`, `azure_application_client_secret`, `azure_application_service_principal_object_id`) | supported | removed |
| Module-created app registration and client secret (`azure_application_name_prefix`, `azure_application_owners`, `azure_application_msgraph_roles`) | created when no Fetcher app or existing app is given | removed |
| Upwind API calls (`upwind_client_id`, `upwind_client_secret`, `create_organizational_credentials`; token request and organizational credential lookup and submission) | made in the client-secret flow | removed |
| `use_workload_identity_federation` | `false` selects the client-secret flow | only `true` is accepted |
| Outputs `azure_application_name`, `azure_application_client_secret`, `organizational_credentials`, `pending_tenant` | present | removed |

**Why:** the FedRAMP platform allows Azure workload identity federation only and refuses client secrets
(`UPWIND_AZURE_WIF_ONLY`): validate-tenant rejects a request that carries one, so these paths could only create a
secret in the customer's tenant and Terraform state, send it to Upwind and then fail.

**Scope:** `auth.tf`, the app registration, service principal, client secret and Upwind API resources in `main.tf`,
the variables above in `variables.tf`, the outputs above in `outputs.tf`, the `http` and `random` providers in
`versions.tf`, and `tests/wif_only.tftest.hcl`.
