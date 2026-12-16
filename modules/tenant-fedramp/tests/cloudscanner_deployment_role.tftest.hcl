# cloudscanner_deployment_role_enabled = false is for customers who deploy the
# scanners themselves: the onboarding service principal loses the deployer role
# and nothing else changes. The scaler job in their deployment scales the
# scanners, as the scaler identity.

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

# The scanners the customer deploys are scaled from inside their tenant, so the
# scaler identity and its role must stay as they are.
run "disabled_keeps_the_in_tenant_scaler_role" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled = false
  }

  assert {
    condition     = length(azurerm_role_definition.cloudscanner_scaler[0].permissions[0].actions) == 8
    error_message = "the in-tenant scaler role must not change"
  }
  assert {
    condition     = azurerm_role_assignment.cloudscanner_scaler[0].scope == "/subscriptions/00000000-0000-0000-0000-000000000000"
    error_message = "the in-tenant scaler role must be assigned on the orchestrator subscription"
  }
}

run "no_cloudscanner_creates_no_deployer_role" {
  command = plan
  variables {
    scanner_client_id                    = ""
    scanner_client_secret                = ""
    cloudscanner_deployment_role_enabled = false
  }

  assert {
    condition     = length(azurerm_role_definition.deployer) == 0
    error_message = "without CloudScanner there is nothing to deploy"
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

# The in-tenant scaler job reads the Key Vault over its public endpoint, so a
# restricted Key Vault would leave the customer's scanners unable to scale.
run "disabled_rejects_key_vault_deny_traffic" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled = false
    key_vault_deny_traffic               = true
    key_vault_ip_rules                   = ["203.0.113.10"]
  }

  expect_failures = [var.cloudscanner_deployment_role_enabled]
}

run "disabled_rejects_key_vault_private_network" {
  command = plan
  variables {
    cloudscanner_deployment_role_enabled = false
    key_vault_private_network            = true
  }

  expect_failures = [var.cloudscanner_deployment_role_enabled]
}

run "restricted_key_vault_is_still_allowed_with_the_deployer_role" {
  command = plan
  variables {
    key_vault_deny_traffic = true
    key_vault_ip_rules     = ["203.0.113.10"]
  }

  assert {
    condition     = length(azurerm_role_definition.deployer) == 1
    error_message = "a restricted Key Vault must stay available when Upwind deploys and scales the scanners"
  }
}
