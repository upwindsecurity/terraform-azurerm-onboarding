# Microsoft Azure Tenant Onboarding Module

This Terraform module handles the onboarding of Microsoft Azure tenants to the Upwind platform, enabling users to
seamlessly connect their entire tenant for comprehensive monitoring and security analysis.

## Azure SQL Managed Instance DSPM: which instances Upwind can read

When `upwind_feature_dspm_azure_sql_managed_instance_enabled` is in effect, Upwind gets a read-only Backup Reader role
on the customer's source managed instances, so it can restore their databases into its own scan instance and scan the
copies. The scope depends on `dspm_sql_managed_instances`:

- **Empty (the default):** the role is granted at the CloudScanner scopes (the tenant root by default, or the
  management groups or subscriptions you configured), so instances created later are covered with no Terraform
  change. This lets Upwind's principal restore, and so read, **any** managed instance database under those scopes.
  The scanner's capability selectors in the Upwind console choose what is scanned, but they aren't enforced in Azure.
  This matches the storage DSPM default, which lets the same principal read every blob. The role's
  `Microsoft.Insights/metrics/read`, used for each source instance's storage in use, also covers the platform metrics
  of every other resource under those scopes, since Azure roles can't limit an action to one resource type. It gives
  no data-plane access and no logs.
- **A list of instance IDs:** the role is assigned on those instances only, `metrics/read` included. An instance
  added later isn't scanned until you add it to the list and re-apply.

## Azure SQL Managed Instance DSPM: customer-managed TDE keys

A source managed instance whose TDE protector is a customer-managed key in Azure Key Vault can only be restored by a
scan instance that can use the keys its backups were made under. When `dspm_sql_tde_key_vault_ids` lists at least one
vault, the module creates a user-assigned identity for the scan instances, `upwind-cs-sqlmi-scan-identity-<orgId>` in
`upwind-cs-sqlmi-rg-<orgId>`, and grants it the built-in **Key Vault Crypto Service Encryption User** role on each
listed vault. Upwind sets it as each scan instance's primary identity, which uses it to wrap and unwrap the keys. To do
that, Upwind's principal also gets `Microsoft.ManagedIdentity/userAssignedIdentities/read` and `assign/action` on the scan
resource group. `assign/action` lets its holder attach the identity, and so use its key access, to a resource it can
write: here only the scan managed instances, since the resource group holds no other identity.

If all your sources use service-managed keys, leave the list empty: no identity is created, Upwind gets no permission to
attach one, and the scan instances keep their own identity.

**What the grant allows.** The role allows reading keys and their metadata, wrapping and unwrapping with **every key in
the vault**, and creating, reading and deleting the vault's Event Grid subscriptions. A vault dedicated to TDE keys is
recommended. Anything that can act as the identity has that access:

- the scan instances it is attached to;
- in Outpost, Upwind's onboarding service principal: its CloudScanner deployment role can create compute in the
  orchestrator subscription and attach identities to it, so it could run code as this identity (as it can already
  as the CloudScanner disk encryption identity, which holds the same role on the orchestrator subscription);
- in either mode, code run inside a scan instance that can call out using its managed identity;
- anyone with Contributor, or with identity and compute write, on the orchestrator subscription or the scan resource
  group: they can add a federated credential to the identity or attach it to compute of their own;
- in the legacy client-secret flow, anyone who can read the Terraform state, which holds the onboarding app's secret.

Restrict write access on the orchestrator subscription and the scan resource group accordingly.

Upwind can already read the SQL data through the source's backups, so the extra exposure is mostly to whatever else
shares the vault. To keep it small: list only vaults dedicated to SQL Managed Instance TDE keys, keep the vault firewall
on with only trusted Microsoft services allowed, and alert on changes to the scan instances' identity and on key use in
the vaults' logs.

**Which vaults to list.** Every vault holding a key the source still needs or still has registered:

- **Every key a stored backup was made under.** Restoring to a point after a key rotation still needs the key the
  backups before it were made under, until a full backup under the new key is older than the retention period (Azure
  keeps backups up to a week longer than the configured retention). This also applies to a source moved from a
  customer-managed key to a service-managed one: its old key stays needed until every stored backup was made without
  it. Don't delete or disable those keys, or their vaults, while any backup needs them; your own point-in-time
  restores need them too.
- **Every key still registered on the source.** Before restoring, Upwind checks each key registered on the source
  (`az sql mi key list`). Once no stored backup needs a retired key, remove it from the source
  (`az sql mi key delete`) or keep its vault listed; otherwise the source is skipped.

A source with a key Upwind can't use is skipped and reported as `key_inaccessible`, naming the key's vault. Sources
that have only ever used service-managed keys need nothing here.

**Requirements on the vaults.**

- **RBAC permission model only.** Vaults using access policies aren't supported yet: the role assignment has no effect
  there. Managed HSM isn't supported.
- **Network:** if the vault's firewall is on, allow trusted Microsoft services. A vault in an enforced Network Security
  Perimeter overrides that exception: add a perimeter inbound access rule for the orchestrator subscription.
- **Resource locks:** a CanNotDelete lock on a vault (or its resource group or subscription), as Microsoft recommends
  for TDE vaults, doesn't stop the grant being created but does stop it being deleted: removing a vault from the list,
  turning the feature off and `terraform destroy` fail with `ScopeLocked` until the lock is lifted. Lift it for that
  apply.
- **Rights to apply:** assigning a role on a vault needs Owner, User Access Administrator or Role Based Access Control
  Administrator on it. Azure Policy or PIM rules on the vaults can make the apply fail.
- **IDs known at plan time:** the grants are keyed by vault ID, so pass IDs built from names. A vault created in the
  same apply (`azurerm_key_vault.tde.id`) fails the plan with "Invalid for_each argument".

**Other notes.**

- **Don't empty the list while scan instances use the identity.** Emptying it deletes the identity, but the scan
  instances keep it as their primary identity, so worker sign-in to them fails until Upwind replaces it. The plan warns
  when an apply would do this (check `dspm_sql_managed_instance_tde_identity_in_use`, one more list call per plan).
  Offboard the scanners in Upwind first, or keep at least one vault listed. `terraform destroy` doesn't run the check.
- **Grant through the list only.** The identity is recreated, with a new principal, whenever the list is emptied or the
  feature (or DSPM, or CloudScanner in Outpost) is turned off and on again, which silently breaks a grant made to it
  directly.
- **Resource providers:** the identity is created at apply, so `Microsoft.ManagedIdentity` must already be registered
  on the orchestrator subscription when vaults are listed, or the apply fails with `MissingSubscriptionRegistration`.
  The SaaS examples other than `examples/tenant-saas-dspm-sql-mi` register only `Microsoft.Compute`. For the scan
  instance and its network, Upwind registers `Microsoft.Sql` and `Microsoft.Network` itself on the first scan (see
  "Resource providers" below).
- **Auditing:** each restore unwraps the key, which shows in the vault's logs and may raise Defender for Key Vault
  alerts.
- **Propagation:** a new grant can take several minutes to take effect.

### Resource providers

The executor creates the scan instance and its network in the orchestrator subscription, which only works once
`Microsoft.Sql` and `Microsoft.Network` are registered there. A subscription dedicated to Upwind may never have held a
SQL resource, and whether your Terraform registers them depends on your azurerm version and
`resource_provider_registrations`. So the module grants Upwind's principal (the onboarding service principal in
Outpost, the Snapshot app in SaaS) the custom role `UpwindDSPMSQLMIResourceProviders` on the orchestrator
subscription: register those two providers and read their state, nothing else. Registering a provider only switches
it on for the subscription and grants access to nothing. On the first scan the executor registers any that are
missing and waits for them before creating anything. Registering them yourself (as the SQL MI examples do) is still
fine and skips that wait. `Microsoft.ManagedIdentity` isn't covered: the TDE identity is created by this module at
apply, so your Terraform must register it when vaults are listed.

## Applying Azure SQL Managed Instance DSPM role changes

An apply that adds or changes the SQL MI DSPM roles on an existing tenant can take hours. The azurerm provider
waits after each role definition update and role assignment until Azure's role data has settled. On a dev tenant, a
role assignment took about an hour and a Scan Network role update almost 4 hours. Let the apply finish. If it is
interrupted, run the apply again.

## Turning off Azure SQL Managed Instance DSPM

Upwind removes the scan managed instances in `upwind-cs-sqlmi-rg-<orgId>`, and the network around them, with the
roles this module grants. Turning the feature off removes those roles before Terraform deletes the resource group. So
the order matters:

1. Offboard the scanners (or the organization) in Upwind first. This deletes the scan instances and their network,
   which empties the resource group.
2. Then set `upwind_feature_dspm_azure_sql_managed_instance_enabled = false` (or run `terraform destroy`). This also
   removes the scan instances' identity and its grants on the vaults in `dspm_sql_tde_key_vault_ids`; lift any delete
   lock on those vaults first.

If you turn the feature off while a scan managed instance is still in the resource group, the plan warns
(`dspm_sql_managed_instance_offboard_first`) and names it. The check costs one read call on every plan and apply: it
lists the orchestrator subscription's managed instances. It doesn't look for leftover network, which costs next to nothing but
still blocks the delete, and `terraform destroy` does not run it, so there is no warning on destroy: offboard in
Upwind first. If you apply anyway, the resource group delete fails, Upwind can no longer remove what is left, and a
scan instance keeps billing. To recover, turn the feature back on and offboard in Upwind, or delete the resource group
yourself. Alternatively, set `features { resource_group { prevent_deletion_if_contains_resources = false } }` on the
azurerm provider before applying, so Terraform deletes the resource group with everything in it, scan instances
included. Azure holds a managed instance subnet for up to about 90 minutes after the last instance in it is removed,
so the resource group delete may need a retry.

## Workload identity federation: a Fetcher service principal that already exists

In WIF mode the module creates the service principal of the org's Fetcher app registration in your tenant, from
`fetcher_app_client_id`. When that service principal already exists, also pass its object ID. It exists when:

- an earlier deployment for the same Upwind org created it: re-onboarding reuses the same Fetcher app registration, so
  this applies to a re-run with fresh state, or a tenant that was removed and onboarded again;
- the tenant was onboarded in SaaS mode before: SaaS consents the same app;
- an admin consented to the app, or someone ran `az ad sp create`.

Keep `fetcher_app_client_id` as it is, and look up the object ID:

```sh
az ad sp show --id <fetcher_app_client_id> --query id -o tsv
```

Set the result as `fetcher_app_service_principal_object_id`. When it is set, the module doesn't create or manage the
service principal: it only assigns roles to it, so `terraform destroy` leaves it in place. `fetcher_app_client_id`
then only fills the `azure_application_client_id` output. Without the object ID the apply fails, with an error that
the service principal already exists and must be imported. **Don't import it.** An imported service principal is deleted
by `terraform destroy`, and every deployment that relies on it loses access.

### Upgrading: check for a service principal the module took over

Earlier versions of the module took over an existing service principal without a warning, and `terraform destroy`
still deletes a service principal that is in the state. Upgrading doesn't change that, so check before you remove a
WIF deployment.

If the state holds the service principal (`terraform state list` shows
`module.<module name>.azuread_service_principal.wif[0]`), compare when it was created with when you first applied the
deployment:

```sh
az ad sp show --id <fetcher_app_client_id> --query createdDateTime -o tsv
```

If the service principal is older than the deployment, or another deployment uses it, remove it from the state
before you run `terraform destroy`. Then set `fetcher_app_service_principal_object_id` to its object ID before the
next apply, or the apply fails because the service principal already exists:

```sh
terraform state rm 'module.<module name>.azuread_service_principal.wif[0]'
```

If the deployment created the service principal, leave it in the state: `terraform destroy` removes it, as it should.

The first plan after upgrading shows an in-place update of `azuread_service_principal.wif[0]` (`use_existing` from
`true` to `false`). The apply writes the service principal's current settings back unchanged.

<!-- BEGIN_TF_DOCS -->

## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.9 |
| <a name="requirement_azuread"></a> [azuread](#requirement\_azuread) | >= 2.53 |
| <a name="requirement_azurerm"></a> [azurerm](#requirement\_azurerm) | >= 4.42 |
| <a name="requirement_http"></a> [http](#requirement\_http) | >= 3.4 |
| <a name="requirement_null"></a> [null](#requirement\_null) | >= 3 |
| <a name="requirement_random"></a> [random](#requirement\_random) | >= 3.5 |
| <a name="requirement_time"></a> [time](#requirement\_time) | >= 0.8 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_azuread"></a> [azuread](#provider\_azuread) | 3.9.0 |
| <a name="provider_azurerm"></a> [azurerm](#provider\_azurerm) | 4.81.0 |
| <a name="provider_http"></a> [http](#provider\_http) | 3.6.0 |
| <a name="provider_random"></a> [random](#provider\_random) | 3.9.0 |
| <a name="provider_time"></a> [time](#provider\_time) | 0.14.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [azuread_application.this](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/application) | resource |
| [azuread_application_api_access.msgraph](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/application_api_access) | resource |
| [azuread_application_password.client_secret](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/application_password) | resource |
| [azuread_service_principal.saas_fetcher](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/service_principal) | resource |
| [azuread_service_principal.saas_snapshot](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/service_principal) | resource |
| [azuread_service_principal.this](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/service_principal) | resource |
| [azuread_service_principal.wif](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/resources/service_principal) | resource |
| [azurerm_key_vault.orgwide_key_vault](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault) | resource |
| [azurerm_key_vault_secret.scanner_client_id](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault_secret) | resource |
| [azurerm_key_vault_secret.scanner_client_secret](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/key_vault_secret) | resource |
| [azurerm_log_analytics_workspace.kv_logging](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/log_analytics_workspace) | resource |
| [azurerm_monitor_diagnostic_setting.kv_diagnostics](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/monitor_diagnostic_setting) | resource |
| [azurerm_private_dns_zone.orgwide_keyvault_dns_zone](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/private_dns_zone) | resource |
| [azurerm_resource_group.dspm_sql_managed_instance](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_resource_group.orgwide_resource_group](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_resource_group.saas_snapshots](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/resource_group) | resource |
| [azurerm_role_assignment.app_service_scm_bearer_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.builtin](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.cloudscanner_scaler](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.cloudscanner_worker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.custom](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.deployer](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.disk_encryption_key_vault_access](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_backup_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_network_join](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_scan_instance_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_scan_network](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_tde_key_vault](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.dspm_sql_managed_instance_worker_identity_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.kv_admin](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.kv_secrets_scaler](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.kv_secrets_worker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_dspm_marker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_fetcher](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_fetcher_custom_role](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_snapshot](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_snapshot_target_role](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_snapshot_worker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.saas_snapshot_write](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.storage_file_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.storage_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_assignment.target_role_assignment](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_assignment) | resource |
| [azurerm_role_definition.app_service_scm_bearer_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.cloudscanner_scaler](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.cloudscanner_worker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.custom](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.deployer](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.dspm_sql_managed_instance_backup_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.dspm_sql_managed_instance_network_join](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.dspm_sql_managed_instance_scan_instance_operator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.dspm_sql_managed_instance_scan_network](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.dspm_sql_managed_instance_worker_identity_reader](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.saas_dspm_marker](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.saas_fetcher_custom_role](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.saas_snapshot_target_role](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_role_definition.target_role](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/role_definition) | resource |
| [azurerm_user_assigned_identity.dspm_sql_managed_instance_tde](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/user_assigned_identity) | resource |
| [azurerm_user_assigned_identity.key_vault_access](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/user_assigned_identity) | resource |
| [azurerm_user_assigned_identity.scaler_user_assigned_identity](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/user_assigned_identity) | resource |
| [azurerm_user_assigned_identity.worker_user_assigned_identity](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/resources/user_assigned_identity) | resource |
| [random_id.uid](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/id) | resource |
| [time_sleep.app_service_scm_bearer_reader_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.builtin_role_assignment_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.cloudscanner_scaler_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.cloudscanner_worker_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.deployer_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.dspm_sql_managed_instance_backup_reader_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.dspm_sql_managed_instance_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.kv_admin_role_assignment_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.saas_dspm_marker_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.saas_fetcher_custom_role_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.saas_snapshot_target_role_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [time_sleep.target_role_definition_wait](https://registry.terraform.io/providers/hashicorp/time/latest/docs/resources/sleep) | resource |
| [azuread_application_published_app_ids.well_known](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/data-sources/application_published_app_ids) | data source |
| [azuread_client_config.current](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/data-sources/client_config) | data source |
| [azuread_service_principal.existing](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/data-sources/service_principal) | data source |
| [azuread_service_principal.msgraph](https://registry.terraform.io/providers/hashicorp/azuread/latest/docs/data-sources/service_principal) | data source |
| [azurerm_client_config.current](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/client_config) | data source |
| [azurerm_management_group.scope](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/management_group) | data source |
| [azurerm_resources.dspm_sql_managed_instance_scan_instances](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/resources) | data source |
| [azurerm_subscription.orchestrator](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/subscription) | data source |
| [azurerm_subscriptions.all](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs/data-sources/subscriptions) | data source |
| [http_http.upwind_create_organizational_credentials_request](https://registry.terraform.io/providers/hashicorp/http/latest/docs/data-sources/http) | data source |
| [http_http.upwind_get_access_token_request](https://registry.terraform.io/providers/hashicorp/http/latest/docs/data-sources/http) | data source |
| [http_http.upwind_get_organizational_credentials_request](https://registry.terraform.io/providers/hashicorp/http/latest/docs/data-sources/http) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_azure_application_client_id"></a> [azure\_application\_client\_id](#input\_azure\_application\_client\_id) | Optional client ID of an existing Azure AD application. If provided, the module will use this existing application instead of creating a new one. Mutually exclusive with azure\_application\_name\_prefix. MSGraph permissions need to be configured manually for the existing application. Note: for a multi-tenant application registered in a different tenant, a service principal for the application must already exist in the tenant being onboarded (e.g. created via `az ad sp create --id <client_id>` or via admin consent at <https://login.microsoftonline.com/{tenant_id}/adminconsent?client_id={app_id}>) before running this module. In the multi-tenant case you must also set azure\_application\_service\_principal\_object\_id — otherwise the data-source lookup of the application object fails at plan time, because the app registration lives in the home tenant and is not visible to the runner. | `string` | `null` | no |
| <a name="input_azure_application_client_secret"></a> [azure\_application\_client\_secret](#input\_azure\_application\_client\_secret) | Client secret for the existing Azure AD application. Required when azure\_application\_client\_id is provided and organizational credentials will be created. Should be managed externally (e.g., Azure Portal, CLI, or separate automation). | `string` | `null` | no |
| <a name="input_azure_application_msgraph_roles"></a> [azure\_application\_msgraph\_roles](#input\_azure\_application\_msgraph\_roles) | List of Microsoft Graph API roles that should be granted to the Azure AD application. These permissions are required for platform functionality and will be applied to both new and existing applications. | `list(string)` | <pre>[<br/>  "User.Read.All",<br/>  "Group.Read.All",<br/>  "RoleManagement.Read.All",<br/>  "Directory.Read.All",<br/>  "Policy.Read.All",<br/>  "UserAuthenticationMethod.Read.All"<br/>]</pre> | no |
| <a name="input_azure_application_name_prefix"></a> [azure\_application\_name\_prefix](#input\_azure\_application\_name\_prefix) | The prefix used for the name of the Azure AD application. The prefix used for the name of the Azure AD application. Only used when creating a new application (when azure\_application\_client\_id is not provided). | `string` | `"upwindsecurity"` | no |
| <a name="input_azure_application_owners"></a> [azure\_application\_owners](#input\_azure\_application\_owners) | List of user IDs that will be set as owners of the Azure application. Each ID should be in the form of a GUID. If this list is left empty, the owner defaults to the authenticated principal. Only used when creating a new application (when azure\_application\_client\_id is not provided). | `list(string)` | `[]` | no |
| <a name="input_azure_application_service_principal_object_id"></a> [azure\_application\_service\_principal\_object\_id](#input\_azure\_application\_service\_principal\_object\_id) | The service principal object ID of the existing Azure AD application. Optional, if provided the module will skip looking up the service principal object ID. Useful if graph permissions cannot be configured for the TF runner App Registration. Required when onboarding via a multi-tenant application registered in a different tenant: the app registration is not visible in the tenant being onboarded, so the data-source lookup of the application would fail at plan time — supplying the SP object ID directly bypasses that lookup. Should be managed externally (e.g., Azure Portal, CLI, or separate automation). | `string` | `null` | no |
| <a name="input_azure_cloudscanner_location"></a> [azure\_cloudscanner\_location](#input\_azure\_cloudscanner\_location) | The region where the org-wide resource group will be deployed. Also the location of the Azure SQL MI DSPM resource group when it is first created (later changes are ignored for that group: its scan instances are created per scanned region regardless). | `string` | `"westus"` | no |
| <a name="input_azure_custom_role_name_prefix"></a> [azure\_custom\_role\_name\_prefix](#input\_azure\_custom\_role\_name\_prefix) | DEPRECATED: no longer used. The custom role is named UpwindCustomRole-<org-id><suffix>-<scope id>, matching the ARM template. Kept so existing callers do not break. | `string` | `"upwindsecurity"` | no |
| <a name="input_azure_custom_role_permissions"></a> [azure\_custom\_role\_permissions](#input\_azure\_custom\_role\_permissions) | List of custom permissions that should be granted to the service principal through a custom role. | `list(string)` | <pre>[<br/>  "Microsoft.Web/sites/config/list/Action"<br/>]</pre> | no |
| <a name="input_azure_management_group_ids"></a> [azure\_management\_group\_ids](#input\_azure\_management\_group\_ids) | List of management group names (not full resource IDs) to grant read access to. For example, use 'upwindsecurity-sandbox' instead of '/providers/Microsoft.Management/managementGroups/upwindsecurity-sandbox'. Can be combined with subscription include/exclude filters to further refine the scope. | `list(string)` | `[]` | no |
| <a name="input_azure_orchestrator_subscription_id"></a> [azure\_orchestrator\_subscription\_id](#input\_azure\_orchestrator\_subscription\_id) | The subscription ID where the Upwind components will be deployed. The module will assume deployment permissions in this subscription via a custom role definition. | `string` | n/a | yes |
| <a name="input_azure_role_definition_wait_time"></a> [azure\_role\_definition\_wait\_time](#input\_azure\_role\_definition\_wait\_time) | The duration of time to wait after Azure role definitions are created to ensure full propagation and prevent timing issues in dependent resources. | `string` | `"10s"` | no |
| <a name="input_azure_roles"></a> [azure\_roles](#input\_azure\_roles) | The names of the Azure roles that should be assigned to the service principal for CSPM inventory purposes. | `list(string)` | <pre>[<br/>  "Reader",<br/>  "Security Reader",<br/>  "Key Vault Reader",<br/>  "Cosmos DB Account Reader Role",<br/>  "Backup Reader",<br/>  "Log Analytics Reader",<br/>  "Cognitive Services Data Reader"<br/>]</pre> | no |
| <a name="input_azure_tenant_id"></a> [azure\_tenant\_id](#input\_azure\_tenant\_id) | The Azure Tenant that will be onboarded to the Upwind organization. | `string` | `""` | no |
| <a name="input_cloudapi_exclude_subscriptions"></a> [cloudapi\_exclude\_subscriptions](#input\_cloudapi\_exclude\_subscriptions) | Optional list of subscription IDs to exclude from cloudapi service principal role assignments. If provided, cloudapi roles will be assigned at the subscription level to every subscription in scope except these (instead of at management group level). Mutually exclusive with cloudapi\_include\_subscriptions. Note: When used with azure\_management\_group\_ids (and azure\_tenant\_id unset), role assignments switch from management-group-level to subscription-level for the subscriptions under those management groups only, nested groups included - the tenant-wide subscription list is not used. With azure\_tenant\_id set, the expansion covers all tenant subscriptions. This will enable us to exclude subscriptions from the discovery process. CloudAPI scope should be a superset of cloudscanner scope. | `list(string)` | `[]` | no |
| <a name="input_cloudapi_include_subscriptions"></a> [cloudapi\_include\_subscriptions](#input\_cloudapi\_include\_subscriptions) | Optional list of subscription IDs to include for cloudapi service principal role assignments. If provided, cloudapi roles will only be assigned to these subscriptions. Mutually exclusive with cloudapi\_exclude\_subscriptions. Can be combined with azure\_management\_group\_ids or azure\_tenant\_id. This will enable us to discover these subscriptions and the resources in them. CloudAPI scope should be a superset of cloudscanner scope. | `list(string)` | `[]` | no |
| <a name="input_cloudscanner_deployment_role_enabled"></a> [cloudscanner\_deployment\_role\_enabled](#input\_cloudscanner\_deployment\_role\_enabled) | Set to false when you deploy the CloudScanners yourself instead of letting Upwind deploy them. The CloudScannerDeploymentRole and its assignment to the onboarding service principal are then not created, so Upwind cannot create, update or remove scanner infrastructure in the orchestrator subscription; the shared CloudScanner resources (resource group, Key Vault, identities, worker, scaler and target roles) are unchanged. Upwind then cannot scale them either: the scaler job that ships in the scanner deployment does, running in your tenant as the scaler identity this module creates. That job reads the Key Vault over its public endpoint, so false cannot be combined with key_vault_deny_traffic or key_vault_private_network. Ask Upwind to set your organization to manual scanner deployment before applying with false. Switching an existing tenant from true to false takes away Upwind's rights to update or remove the scanners it already deployed, including during offboarding, so have those scanners removed in Upwind first. Ignored when CloudScanner is not enabled or saas\_enabled is true. | `bool` | `true` | no |
| <a name="input_cloudscanner_exclude_subscriptions"></a> [cloudscanner\_exclude\_subscriptions](#input\_cloudscanner\_exclude\_subscriptions) | Optional list of subscription IDs to exclude from cloudscanner managed identity role assignments. If provided, cloudscanner roles will be assigned at the subscription level to every subscription in scope except these (instead of at management group level). Mutually exclusive with cloudscanner\_include\_subscriptions. Note: When used with azure\_management\_group\_ids (and azure\_tenant\_id unset), role assignments switch from management-group-level to subscription-level for the subscriptions under those management groups only, nested groups included - the tenant-wide subscription list is not used. With azure\_tenant\_id set, the expansion covers all tenant subscriptions. This will enable us to exclude subscriptions from the scanning process. Cloudscanner scope should be a subset of cloudapi scope. | `list(string)` | `[]` | no |
| <a name="input_cloudscanner_include_subscriptions"></a> [cloudscanner\_include\_subscriptions](#input\_cloudscanner\_include\_subscriptions) | Optional list of subscription IDs to include for cloudscanner managed identity role assignments. If provided, cloudscanner roles will only be assigned to these subscriptions. Mutually exclusive with cloudscanner\_exclude\_subscriptions. Can be combined with azure\_management\_group\_ids or azure\_tenant\_id. This will enable us to scan resources in these subscriptions. Cloudscanner scope should be a subset of cloudapi scope. | `list(string)` | `[]` | no |
| <a name="input_create_organizational_credentials"></a> [create\_organizational\_credentials](#input\_create\_organizational\_credentials) | Set to false to skip sending organizational credentials to Upwind. The default value for this variable should be set to true for onboarding deployments using 'terraform init && terraform apply' and set to false when offboarding using 'terraform destroy'. It is essential that it is reset appropriately for subsequent deploy / destroy attempts. | `bool` | `true` | no |
| <a name="input_customer_snapshot_resource_group"></a> [customer\_snapshot\_resource\_group](#input\_customer\_snapshot\_resource\_group) | SaaS mode: name of the central snapshots resource group created in the orchestrator subscription (azure\_orchestrator\_subscription\_id). The Snapshot SP's snapshot write/delete roles (Disk Snapshot Contributor) are confined to this RG instead of being granted tenant-wide. Defaults to upwind-cs-rg-<upwind\_organization\_id> when empty. | `string` | `""` | no |
| <a name="input_disable_function_scanning"></a> [disable\_function\_scanning](#input\_disable\_function\_scanning) | Legacy opt-out (poorly named): if true, disables the Storage Blob Data Reader / Storage File Data Privileged Reader grants that back DSPM. Retained for backwards compatibility; prefer upwind\_feature\_dspm\_enabled to control DSPM. DSPM is enabled only when upwind\_feature\_dspm\_enabled is true AND this is false. Setting it true also turns off Azure SQL Managed Instance DSPM (upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled). | `bool` | `false` | no |
| <a name="input_dspm_sql_managed_instances"></a> [dspm\_sql\_managed\_instances](#input\_dspm\_sql\_managed\_instances) | Azure SQL MI DSPM, optional allowlist: ARM resource IDs of the source managed instances Upwind may restore from, e.g. ["/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.Sql/managedInstances/{name}"]. Empty (the default) grants the read-only Upwind DSPM SQL MI Backup Reader role (read the instances and their databases, read backups, read the TDE protector and the keys registered on the instance, and read platform metrics, which Azure can't limit to managed instances, so it covers every resource in those scopes) at the CloudScanner scopes, like the storage DSPM data readers: managed instances created later are covered with no Terraform change, and which ones are scanned is chosen in the Upwind console with the scanner's capability selectors. Those selectors aren't enforced in Azure: with the restore rights the executor holds on the scan instance, the empty-list default lets the principal restore any managed instance database under the CloudScanner scopes (tenant-wide by default) into Upwind's scan instance, i.e. read all of their data, just as the storage DSPM default lets it read every blob. Set this list to limit that to the instances you name. When set, the role is assigned on the listed instances only, and an instance added later isn't scanned until it's added here and the module is re-applied. Only used when upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled is in effect. Sources on a customer-managed TDE key also need key access: see dspm\_sql\_tde\_key\_vault\_ids. | `list(string)` | `[]` | no |
| <a name="input_dspm_sql_tde_key_vault_ids"></a> [dspm\_sql\_tde\_key\_vault\_ids](#input\_dspm\_sql\_tde\_key\_vault\_ids) | Azure SQL MI DSPM, customer-managed TDE keys: ARM resource IDs of the Key Vaults holding the source managed instances' TDE keys, e.g. ["/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.KeyVault/vaults/{name}"]. When the list isn't empty, a user-assigned identity for the scan instances (upwind-cs-sqlmi-scan-identity-<orgId>, in upwind-cs-sqlmi-rg-<orgId>) is created and gets the built-in Key Vault Crypto Service Encryption User role on each vault; leave it empty if all sources use service-managed keys. Sources whose keys Upwind can't use are skipped and reported as key\_inaccessible. Which vaults to list, and the requirements on them (RBAC permission model, firewall, resource locks, rights to apply), are in the module README under "customer-managed TDE keys". Pass IDs known at plan time (built from names), not attributes of a vault created in the same apply. Only used when upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled is in effect. | `list(string)` | `[]` | no |
| <a name="input_dspm_storage_accounts"></a> [dspm\_storage\_accounts](#input\_dspm\_storage\_accounts) | Optional list of storage account resource IDs to scope the DSPM data-plane grants (Storage Blob Data Reader / Storage File Data Privileged Reader) to. When set, the grants are assigned only on these accounts instead of every cloudscanner scope; storage accounts created later are invisible to DSPM and to Azure Function scanning's AAD fallback until the list is refreshed and re-applied. An EMPTY list is treated as unset and falls back to the broad scopes - to remove the grants entirely use upwind\_feature\_dspm\_enabled = false. Use scripts/list-function-storage-accounts.sh to discover candidates. Replaces the deprecated function\_storage\_accounts (this variable wins when both are set). Example: ["/subscriptions/{sub-id}/resourceGroups/{rg}/providers/Microsoft.Storage/storageAccounts/{name}"] | `list(string)` | `null` | no |
| <a name="input_fetcher_app_client_id"></a> [fetcher\_app\_client\_id](#input\_fetcher\_app\_client\_id) | Client ID of the org's Upwind-minted multi-tenant Fetcher (WIF) app registration, shown in the Upwind console. SaaS mode: its service principal is materialized in the customer tenant and granted, at the tenant-root management group, the outpost app-registration role set: the built-in read roles (var.azure\_roles) + a custom role (var.azure\_custom\_role\_permissions). WIF mode: the same service principal is materialized and granted the full self-hosted role set instead. Required when saas\_enabled or use\_workload\_identity\_federation is true, unless fetcher\_app\_service\_principal\_object\_id is provided. | `string` | `""` | no |
| <a name="input_fetcher_app_service_principal_object_id"></a> [fetcher\_app\_service\_principal\_object\_id](#input\_fetcher\_app\_service\_principal\_object\_id) | SaaS or WIF mode (optional): object ID of an existing service principal for the org's Fetcher (WIF) app registration in the customer tenant. Provide this when the SP has already been created out-of-band (e.g. via admin consent / `az ad sp create`) and the Terraform runner lacks Microsoft Graph permissions to create it. When set, the module skips creating the service principal and assigns roles to this object ID directly; fetcher\_app\_client\_id is then not required. WIF mode: required when the SP already exists in the tenant (for example after admin consent or from another deployment). Without it the apply fails with an already-exists error rather than taking over an SP that terraform destroy would then delete. | `string` | `""` | no |
| <a name="input_function_storage_accounts"></a> [function\_storage\_accounts](#input\_function\_storage\_accounts) | DEPRECATED: renamed to dspm\_storage\_accounts, which takes precedence when set - this name survives for backwards compatibility only. The list scopes the DSPM-gated data-plane grants (Storage Blob Data Reader / Storage File Data Privileged Reader), so it constrains BOTH DSPM's visibility AND Azure Function scanning's AAD fallback - not just function scanning, as this name suggests. | `list(string)` | `[]` | no |
| <a name="input_key_vault_deny_traffic"></a> [key\_vault\_deny\_traffic](#input\_key\_vault\_deny\_traffic) | Whether to deny traffic to the Key Vault using network ACLs. When true, only trusted Azure services and allowed IPs can access the vault. | `bool` | `false` | no |
| <a name="input_key_vault_ip_rules"></a> [key\_vault\_ip\_rules](#input\_key\_vault\_ip\_rules) | One or more IP Addresses, or CIDR Blocks which should be able to access the Key Vault. This is only relevant if key\_vault\_deny\_traffic is set to true. | `list(string)` | `[]` | no |
| <a name="input_key_vault_logging_enabled"></a> [key\_vault\_logging\_enabled](#input\_key\_vault\_logging\_enabled) | Whether to enable diagnostic logging for the Key Vault. When true, creates a Log Analytics Workspace and configures diagnostic settings to capture AuditEvent logs and AllMetrics. | `bool` | `false` | no |
| <a name="input_key_vault_logging_retention_in_days"></a> [key\_vault\_logging\_retention\_in\_days](#input\_key\_vault\_logging\_retention\_in\_days) | The number of days to retain logs in the Log Analytics Workspace. Only relevant if key\_vault\_logging\_enabled is true. | `number` | `30` | no |
| <a name="input_key_vault_private_network"></a> [key\_vault\_private\_network](#input\_key\_vault\_private\_network) | Whether to provision the Key Vault with public network access fully disabled (private networking). When true, Terraform cannot reach the vault to write secrets, so the module will NOT create the 'upwind-client-id' and 'upwind-client-secret' secrets - you must add them manually (see the key\_vault\_name output). CloudScanner infrastructure is still provisioned without needing scanner\_client\_id/scanner\_client\_secret. Cannot be combined with key\_vault\_deny\_traffic. | `bool` | `false` | no |
| <a name="input_resource_suffix"></a> [resource\_suffix](#input\_resource\_suffix) | The suffix to append to all resources created by this module. | `string` | `""` | no |
| <a name="input_saas_enabled"></a> [saas\_enabled](#input\_saas\_enabled) | Enable SaaS (provider-hosted, secretless) onboarding. When true, the customer tenant only consents to Upwind's multi-tenant Snapshot and Fetcher app registrations and assigns them scoped roles at management-group (tenant-root) scope. No app registration, Key Vault, managed identities, scanner credentials, or Upwind API calls are created. It does create the central snapshots resource group and custom roles at the snapshot and read scopes (CloudScannerTargetRole, UpwindCustomRole and, with DSPM on, the UpwindDSPMEnabled marker). Azure SQL MI DSPM (upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled), when on, also creates its scan resource group and custom roles, and, when dspm\_sql\_tde\_key\_vault\_ids lists vaults, the scan instances' user-assigned identity; Upwind registers Microsoft.Sql and Microsoft.Network on the orchestrator subscription itself on the first scan, while Microsoft.ManagedIdentity must already be registered at apply when vaults are listed (see the module README). Self-hosted resources are skipped. Defaults to false (self-hosted, unchanged). | `bool` | `false` | no |
| <a name="input_scanner_client_id"></a> [scanner\_client\_id](#input\_scanner\_client\_id) | The client ID used for authentication with the Upwind CloudScanner Service. | `string` | `""` | no |
| <a name="input_scanner_client_secret"></a> [scanner\_client\_secret](#input\_scanner\_client\_secret) | The client secret for authentication with the Upwind CloudScanner Service. | `string` | `""` | no |
| <a name="input_skip_app_service_provider_registration"></a> [skip\_app\_service\_provider\_registration](#input\_skip\_app\_service\_provider\_registration) | DEPRECATED: We have removed the need for this variable. Set to true to skip the Microsoft.App provider registration, recommended if running on Windows. If resource\_providers\_to\_register is set to ["Microsoft.App"] on the azurerm provider, this can safely be set to true. | `bool` | `false` | no |
| <a name="input_snapshot_app_client_id"></a> [snapshot\_app\_client\_id](#input\_snapshot\_app\_client\_id) | SaaS mode: client ID of Upwind's multi-tenant Snapshot app registration. Its service principal is materialized in the customer tenant and granted read-only roles at the tenant-root management group (Reader + a CloudScannerTargetRole custom role + Storage Blob/File data-plane readers), plus snapshot write/delete (Disk Snapshot Contributor) confined to the central snapshots resource group in the orchestrator subscription (see customer\_snapshot\_resource\_group). Required when saas\_enabled is true, unless snapshot\_app\_service\_principal\_object\_id is provided. | `string` | `""` | no |
| <a name="input_snapshot_app_service_principal_object_id"></a> [snapshot\_app\_service\_principal\_object\_id](#input\_snapshot\_app\_service\_principal\_object\_id) | SaaS mode (optional): object ID of an existing service principal for Upwind's Snapshot app registration in the customer tenant. Provide this when the SP has already been created out-of-band (e.g. via admin consent / `az ad sp create`) and the Terraform runner lacks Microsoft Graph permissions to create it. When set, the module skips creating the service principal and assigns roles to this object ID directly; snapshot\_app\_client\_id is then not required. | `string` | `""` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags to apply to all resources. | `map(string)` | `{}` | no |
| <a name="input_upwind_auth_endpoint"></a> [upwind\_auth\_endpoint](#input\_upwind\_auth\_endpoint) | The Authentication API endpoint. | `string` | `"https://auth.upwind.io"` | no |
| <a name="input_upwind_client_id"></a> [upwind\_client\_id](#input\_upwind\_client\_id) | The client ID used for authentication with the Upwind Authorization Service. Required for legacy client-secret onboarding; not used when saas\_enabled or use\_workload\_identity\_federation is true (both are secretless and make no Upwind API call). | `string` | `""` | no |
| <a name="input_upwind_client_secret"></a> [upwind\_client\_secret](#input\_upwind\_client\_secret) | The client secret for authentication with the Upwind Authorization Service. Required for legacy client-secret onboarding; not used when saas\_enabled or use\_workload\_identity\_federation is true. | `string` | `""` | no |
| <a name="input_upwind_feature_dspm_azure_sql_managed_instance_enabled"></a> [upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled](#input\_upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled) | Opt-in for Upwind DSPM scanning of Azure SQL Managed Instances. Also requires DSPM to be enabled (upwind\_feature\_dspm\_enabled true and the legacy disable\_function\_scanning false): either DSPM opt-out wins. When true, the orchestrator subscription gets one resource group (upwind-cs-sqlmi-rg-<orgId>) for the scan instances and everything the executor creates around them, the restore executor's custom roles (Scan Instance Operator and Scan Network, plus, in Outpost, worker network join and read on the CloudScanner worker identity, which the executor makes each scan instance's Entra admin, and on the orchestrator subscription the right to register the Microsoft.Sql and Microsoft.Network resource providers), and, only when dspm\_sql\_tde\_key\_vault\_ids lists vaults, a user-assigned identity for the scan instances (upwind-cs-sqlmi-scan-identity-<orgId>) with key access on them. The customer's source managed instances also get a read-only Backup Reader role, so the executor can restore from their backups: at the CloudScanner scopes by default, or only on the instances in dspm\_sql\_managed\_instances. The executor creates each region's scan instance network and the instance itself on the first scan there. The roles go to the onboarding service principal in Outpost (requires CloudScanner to be enabled) and to the Snapshot app's service principal in SaaS. Role assignments can take more than 25 minutes to take effect after apply, so the first scan after a change may report permission errors until they do. Offboarding: remove the scanners/org in Upwind first, which discards the scan instances and their associated resources while the roles still exist, then set this to false or run terraform destroy, which deletes the then-empty resource group. Turning this off first removes the roles Upwind needs and strands whatever is still in the RG; the plan warns when a scan instance is still there, but terraform destroy doesn't run that check, so there is no warning on destroy (see the module README). If destroy has to delete resources itself, the azurerm provider needs features { resource\_group { prevent\_deletion\_if\_contains\_resources = false } }, and it may need a retry: Azure holds a managed instance subnet for up to about 90 minutes after the last instance in it is removed. Outpost: if the CloudScanner worker's VNet uses custom DNS servers instead of Azure DNS, they must forward the privatelink.*.database.windows.net zones to Azure DNS (168.63.129.16). | `bool` | `false` | no |
| <a name="input_upwind_feature_dspm_enabled"></a> [upwind\_feature\_dspm\_enabled](#input\_upwind\_feature\_dspm\_enabled) | Opt-in control for Upwind DSPM (Data Security Posture Management). When true (default), onboarding grants data-plane blob read (Storage Blob Data Reader / Storage File Data Privileged Reader) and, in SaaS mode, mints the DSPM marker role the CloudScanner feature gate detects. Setting this to false ALSO disables Azure Function scanning: Function apps store their code in an Azure storage account, and reading that code relies on the same Storage Blob Data Reader grant - so turning DSPM off removes function-code visibility too. Coexists with the legacy disable\_function\_scanning: DSPM (and function scanning) is provisioned only when this is true AND disable\_function\_scanning is false. Setting this to false also turns off Azure SQL Managed Instance DSPM (upwind\_feature\_dspm\_azure\_sql\_managed\_instance\_enabled). | `bool` | `true` | no |
| <a name="input_upwind_integration_endpoint"></a> [upwind\_integration\_endpoint](#input\_upwind\_integration\_endpoint) | The Integration API endpoint. | `string` | `"https://integration.upwind.io"` | no |
| <a name="input_upwind_organization_id"></a> [upwind\_organization\_id](#input\_upwind\_organization\_id) | The identifier of the Upwind organization to integrate with. | `string` | n/a | yes |
| <a name="input_upwind_region"></a> [upwind\_region](#input\_upwind\_region) | The region where the Upwind components will be deployed. Must be 'us', 'eu', 'ap', 'au', 'me', or 'pdcXX' (e.g. 'pdc02') | `string` | `"us"` | no |
| <a name="input_use_workload_identity_federation"></a> [use\_workload\_identity\_federation](#input\_use\_workload\_identity\_federation) | Self-hosted (outpost) mode: authenticate via workload identity federation instead of a client secret (UP-3278). When true (the default), the module uses WIF ONLY IF a WIF identity is available - i.e. fetcher\_app\_client\_id or fetcher\_app\_service\_principal\_object\_id is set, which happens when the org has azure-auth-service enabled and the Upwind console has surfaced the Fetcher app. In WIF mode no app registration or client secret is created in this tenant and no credentials are submitted to Upwind; instead the service principal of the org's Upwind-minted WIF app registration (the same Fetcher app the SaaS mode consents) is materialized here and granted the self-hosted role set. AUTO-FALLBACK: if no fetcher\_* input is provided (org WITHOUT azure auth service, or an existing client-secret deployment), the module keeps the legacy client-secret flow instead of failing - so those customers can still onboard. Set false to pin the legacy client-secret flow explicitly regardless of fetcher\_* inputs. Ignored when saas\_enabled is true. | `bool` | `true` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_azure_application_client_id"></a> [azure\_application\_client\_id](#output\_azure\_application\_client\_id) | The unique identifier for the Azure AD application (client). In WIF mode this is the org's Upwind-minted WIF app registration (null when only fetcher\_app\_service\_principal\_object\_id was supplied). |
| <a name="output_azure_application_client_secret"></a> [azure\_application\_client\_secret](#output\_azure\_application\_client\_secret) | The client secret for the Azure AD application. |
| <a name="output_azure_application_name"></a> [azure\_application\_name](#output\_azure\_application\_name) | The display name for the Azure AD application. Null in WIF mode (the app registration lives in Upwind's tenant, not this one). |
| <a name="output_azure_service_principal_id"></a> [azure\_service\_principal\_id](#output\_azure\_service\_principal\_id) | The unique identifier for the Azure AD service principal. |
| <a name="output_azure_tenant_id"></a> [azure\_tenant\_id](#output\_azure\_tenant\_id) | The unique identifier for the current Azure tenant. |
| <a name="output_key_vault_log_analytics_workspace_id"></a> [key\_vault\_log\_analytics\_workspace\_id](#output\_key\_vault\_log\_analytics\_workspace\_id) | The ID of the Log Analytics Workspace used for Key Vault diagnostic logging, or null if logging is not enabled. |
| <a name="output_key_vault_name"></a> [key\_vault\_name](#output\_key\_vault\_name) | The name of the CloudScanner Key Vault, or null if CloudScanner is not enabled. When key\_vault\_private\_network is true, add the scanner credentials from the Upwind console to this vault as secrets named 'upwind-client-id' and 'upwind-client-secret' (names must be exact). |
| <a name="output_organizational_credentials"></a> [organizational\_credentials](#output\_organizational\_credentials) | The Upwind organizational credentials that were created to onboard the Azure tenant. Empty in SaaS and WIF modes (both secretless: no Upwind API call is made, so existing credentials are not queried). |
| <a name="output_pending_tenant"></a> [pending\_tenant](#output\_pending\_tenant) | The tenant ID that is pending onboarding, or null if already onboarded. Always the tenant ID in SaaS and WIF modes (the onboarding-status lookup is skipped along with the other Upwind API calls). |
| <a name="output_saas_fetcher_service_principal_object_id"></a> [saas\_fetcher\_service\_principal\_object\_id](#output\_saas\_fetcher\_service\_principal\_object\_id) | SaaS mode: object ID of the Fetcher app registration service principal - supplied via fetcher\_app\_service\_principal\_object\_id, or created by the module (null when saas\_enabled is false). |
| <a name="output_saas_snapshot_service_principal_object_id"></a> [saas\_snapshot\_service\_principal\_object\_id](#output\_saas\_snapshot\_service\_principal\_object\_id) | SaaS mode: object ID of the Snapshot app registration service principal - supplied via snapshot\_app\_service\_principal\_object\_id, or created by the module (null when saas\_enabled is false). |
| <a name="output_upwind_next_step"></a> [upwind\_next\_step](#output\_upwind\_next\_step) | The instructions for the next step in the process. |
<!-- END_TF_DOCS -->
