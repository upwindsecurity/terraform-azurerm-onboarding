# Azure SQL Managed Instance DSPM Tenant Onboarding Example

This example turns on Azure SQL Managed Instance DSPM in a self-hosted onboarding (workload identity federation).
Upwind never connects to your production instances: it restores each database into its own scan managed instance in
the orchestrator subscription, scans the copy with the CloudScanner worker, and drops it.

## Features

- **Scoping**: Tenant level
- **CloudScanner**: Enabled (required: the worker scans the restored copies)
- **Azure SQL MI DSPM**: Enabled, with the read-only Backup Reader limited to two listed instances
  (`dspm_sql_managed_instances`) and key access for sources on customer-managed TDE keys
  (`dspm_sql_tde_key_vault_ids`)

## What it creates for Azure SQL MI DSPM

- The resource group `upwind-cs-sqlmi-rg-<orgId>` in the orchestrator subscription, for the scan instances, which
  Upwind creates on the first scan in each region. A scan instance goes in a scanner's own VNet when that scanner was
  deployed with its Azure SQL MI subnet (`createSqlMiSubnet`, not set by Upwind's onboarding yet). Otherwise it gets
  its network in this resource group too, and the worker reaches it by private endpoint.
- Upwind's roles on that resource group (create, start, stop and restore onto the scan instance; build its network),
  plus a read and join role for the worker's network and the scanner's Azure SQL MI subnet, NSG and route table.
- A read-only Backup Reader on each listed source instance.
- Because TDE key vaults are listed: the scan instances' identity, `upwind-cs-sqlmi-scan-identity-<orgId>`, with
  Key Vault Crypto Service Encryption User on each listed vault.

## The three inputs

- `upwind_feature_dspm_azure_sql_managed_instance_enabled` turns the feature on. It also needs DSPM on
  (`upwind_feature_dspm_enabled`, the default) and CloudScanner.
- `dspm_sql_managed_instances` (optional) limits the Backup Reader to the listed instances. Left out, it is granted at
  the CloudScanner scopes, so instances created later are covered, but Upwind can then restore, and so read, any
  managed instance database under those scopes.
- `dspm_sql_tde_key_vault_ids` is only for sources whose TDE protector is a customer-managed key. Leave it out if all
  sources use service-managed keys: no identity is created then. List every vault holding a key that a stored backup
  was made under or that is still registered on a source, which after a key rotation includes the previous vault, as
  here. The vaults must use the Azure RBAC permission model, and applying needs the right to assign roles on them. See
  the module README, "customer-managed TDE keys", for the full rules.

## Resource providers

The provider block registers `Microsoft.Sql`, `Microsoft.Network` and `Microsoft.ManagedIdentity` in the orchestrator
subscription, so the TDE identity can be created at apply and the first scan doesn't wait for registration. The
account running Terraform needs the right to register them (Contributor or Owner on the subscription covers it).
Upwind's principal can also register `Microsoft.Sql` and `Microsoft.Network` itself (role `UpwindDSPMSQLMIResourceProviders`), so a subscription
where they were left unregistered still works from the first scan.

## Upgrading

An onboarding applied before the scan instance could go in the scanner's VNet gets the NSG, route table and subnet
read actions only on the next apply. Until then:

- With the CloudScanner deployment role (`cloudscanner_deployment_role_enabled`, the default), nothing fails: that
  role's `Microsoft.Network/*` on the orchestrator subscription already covers these actions.
- Without it (`cloudscanner_deployment_role_enabled = false`), Upwind can't read the scanner's subnet at all. Azure
  answers 403, not 404, so **every** scan instance create fails with `access_denied`, whether or not the scanner has
  the subnet.

For the second case, apply before DSPM reaches the org's scanners, or ask Upwind to set the
`dspm-azure-sql-mi-private-endpoint` flag on the org until it is applied. The Azure onboarding stack
(upwind-azure-serverless) needs the same redeploy.

## Turning it off

Offboard the scanners in Upwind first: that deletes the scan instances and their network. Then set
`upwind_feature_dspm_azure_sql_managed_instance_enabled = false`. The plan warns if a scan instance is still there.
With `prevent_deletion_if_contains_resources = false`, as here, applying anyway deletes the resource group with
everything in it.

## Configuration

This example uses placeholder values in `main.tf` locals and inputs. Replace the tenant ID, subscription IDs, app and
scanner credentials, managed instance IDs and Key Vault IDs with real values before applying.
