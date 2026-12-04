# cloudscanner_deployment_role_enabled = false is for customers who deploy the
# scanners themselves: the onboarding service principal loses the deployer role
# and gets a narrow scaling role instead, and nothing else changes.

mock_provider "azurerm" {
  mock_data "azurerm_subscription" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
      tenant_id       = "00000000-0000-0000-0000-000000000002"
    }
  }
  mock_data "azurerm_client_config" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
      tenant_id       = "00000000-0000-0000-0000-000000000002"
    }
  }
}
mock_provider "azuread" {
  mock_data "azuread_client_config" {
    defaults = {
      object_id = "00000000-0000-0000-0000-000000000001"
      tenant_id = "00000000-0000-0000-0000-000000000002"
    }
  }
  mock_data "azuread_application_published_app_ids" {
    defaults = {
      result = { MicrosoftGraph = "00000003-0000-0000-c000-000000000000" }
    }
  }
}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "null" {}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = "{\"access_token\":\"test-token\"}"
    }
  }
}

override_data {
  target = data.http.upwind_get_organizational_credentials_request
  values = {
    status_code   = 200
    response_body = "[]"
  }
}

variables {
  upwind_organization_id             = "org_test"
  upwind_client_id                   = "client"
  upwind_client_secret               = "secret"
  scanner_client_id                  = "scanner"
  scanner_client_secret              = "scanner-secret"
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
  azure_application_msgraph_roles    = []
}

run "default_keeps_the_deployer_role" {
  command = plan

  assert {
    condition = (
      length(azurerm_role_definition.deployer) == 1 &&
      length(azurerm_role_assignment.deployer) == 1
    )
    error_message = "the deployer role and its assignment must be created by default"
  }
  assert {
    condition = (
      length(azurerm_role_definition.scaling) == 0 &&
      length(azurerm_role_assignment.scaling) == 0
    )
    error_message = "the scaling role is only for a service principal without the deployer role"
  }
}

run "disabled_drops_the_deployer_role_only" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled = false
  }

  assert {
    condition = (
      length(azurerm_role_definition.deployer) == 0 &&
      length(time_sleep.deployer_role_definition_wait) == 0 &&
      length(azurerm_role_assignment.deployer) == 0
    )
    error_message = "no deployer role definition, wait or assignment may be created when the deployment role is disabled"
  }
  assert {
    condition = (
      length(azurerm_resource_group.orgwide_resource_group) == 1 &&
      length(azurerm_key_vault.orgwide_key_vault) == 1 &&
      length(azurerm_user_assigned_identity.worker_user_assigned_identity) == 1 &&
      length(azurerm_user_assigned_identity.scaler_user_assigned_identity) == 1 &&
      length(azurerm_user_assigned_identity.key_vault_access) == 1 &&
      length(azurerm_role_assignment.cloudscanner_worker) == 1 &&
      length(azurerm_role_assignment.cloudscanner_scaler) == 1 &&
      length(azurerm_role_assignment.disk_encryption_key_vault_access) == 1 &&
      length(azurerm_role_assignment.target_role_assignment) == 1
    )
    error_message = "the shared CloudScanner resources must still be created when the deployment role is disabled"
  }
}

run "disabled_gives_the_service_principal_the_scaling_role" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled = false
  }

  assert {
    condition     = length(azurerm_role_assignment.scaling) == 1
    error_message = "without the deployer role the service principal needs the scaling role to scale the scanners"
  }
  assert {
    condition     = azurerm_role_assignment.scaling[0].scope == "/subscriptions/00000000-0000-0000-0000-000000000000"
    error_message = "the scaling role must be assigned on the orchestrator subscription"
  }
  # One action per call the scaler makes, and nothing else.
  assert {
    condition = toset(azurerm_role_definition.scaling[0].permissions[0].actions) == toset([
      "Microsoft.Compute/virtualMachineScaleSets/read",
      "Microsoft.Compute/virtualMachineScaleSets/write",
      "Microsoft.Compute/virtualMachineScaleSets/delete/action",
      "Microsoft.Compute/disks/delete",
      "Microsoft.Compute/snapshots/delete",
      "Microsoft.Compute/locations/usages/read",
      "Microsoft.Compute/skus/read",
      "Microsoft.Network/virtualNetworks/usages/read",
    ])
    error_message = "the scaling role must grant exactly what the scaler calls: resize, instance, disk and snapshot deletes, and the quota, SKU and subnet usage reads"
  }
  assert {
    condition     = length(azurerm_role_definition.cloudscanner_scaler[0].permissions[0].actions) == 8
    error_message = "the older in-tenant scaler role must not change"
  }
}

run "no_cloudscanner_creates_neither" {
  command = plan
  variables {
    scanner_client_id                    = ""
    scanner_client_secret                = ""
    cloudscanner_deployment_role_enabled = false
  }

  assert {
    condition = (
      length(azurerm_role_definition.deployer) == 0 &&
      length(azurerm_role_definition.scaling) == 0
    )
    error_message = "without CloudScanner there is nothing to deploy or scale"
  }
}

# Azure SQL MI DSPM grants its executor everything it needs through its own
# roles, so it must come out the same with or without the deployer role.
run "sql_mi_dspm_roles_do_not_depend_on_the_deployer_role" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled                   = false
    upwind_feature_dspm_azure_sql_managed_instance_enabled = true
  }

  assert {
    condition = (
      length(azurerm_resource_group.dspm_sql_managed_instance) == 1 &&
      length(azurerm_role_assignment.dspm_sql_managed_instance_scan_instance_operator) == 1 &&
      length(azurerm_role_assignment.dspm_sql_managed_instance_scan_network) == 1 &&
      length(azurerm_role_assignment.dspm_sql_managed_instance_network_join) == 1 &&
      length(azurerm_role_assignment.dspm_sql_managed_instance_backup_reader) == 1
    )
    error_message = "the Azure SQL MI DSPM resource group and role assignments must not change when the deployment role is disabled"
  }
}
