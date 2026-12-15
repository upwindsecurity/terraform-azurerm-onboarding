# FedRAMP grants no permission that reads customer secret values: no Cosmos DB
# Account Reader Role (lists read-only keys), no custom role, and no App Service
# config list or SCM access on any identity.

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

run "self_hosted_grants_no_secret_read" {
  command = plan

  assert {
    condition     = !contains([for a in azurerm_role_assignment.builtin : a.role_definition_name], "Cosmos DB Account Reader Role")
    error_message = "the Cosmos DB Account Reader Role must not be assigned in FedRAMP"
  }
  assert {
    condition     = length(azurerm_role_definition.custom) == 0 && length(azurerm_role_assignment.custom) == 0
    error_message = "no custom role must be created in FedRAMP"
  }
  assert {
    condition     = length(azurerm_role_definition.target_role) > 0
    error_message = "the target role must still be created with CloudScanner enabled"
  }
  assert {
    condition = alltrue([
      for d in azurerm_role_definition.target_role :
      !contains([for a in flatten(d.permissions[*].actions) : lower(a)], "microsoft.web/sites/config/list/action")
    ])
    error_message = "the target role must not read App Service config in FedRAMP"
  }
  assert {
    condition = alltrue([
      for d in concat(
        [for r in azurerm_role_definition.deployer : r],
        [for r in azurerm_role_definition.scaling : r],
        [for r in azurerm_role_definition.cloudscanner_worker : r],
        [for r in azurerm_role_definition.cloudscanner_scaler : r],
        [for r in azurerm_role_definition.target_role : r],
      ) :
      !contains([for a in flatten(d.permissions[*].actions) : lower(a)], "microsoft.web/sites/publish/action")
    ])
    error_message = "no CloudScanner role may grant App Service SCM access in FedRAMP"
  }
}

run "saas_grants_no_secret_read" {
  command = plan

  variables {
    saas_enabled                             = true
    snapshot_app_service_principal_object_id = "00000000-0000-0000-0000-00000000000a"
    fetcher_app_service_principal_object_id  = "00000000-0000-0000-0000-00000000000b"
  }

  assert {
    condition     = !contains([for a in azurerm_role_assignment.saas_fetcher : a.role_definition_name], "Cosmos DB Account Reader Role")
    error_message = "the Fetcher SP must not get the Cosmos DB Account Reader Role in FedRAMP"
  }
  assert {
    condition     = length(azurerm_role_definition.saas_fetcher_custom_role) == 0
    error_message = "the Fetcher SP must get no custom role in FedRAMP"
  }
  assert {
    condition     = length(azurerm_role_definition.saas_snapshot_target_role) > 0
    error_message = "the Snapshot SP target role must still be created in SaaS mode"
  }
  assert {
    condition = alltrue([
      for d in azurerm_role_definition.saas_snapshot_target_role :
      !contains([for a in flatten(d.permissions[*].actions) : lower(a)], "microsoft.web/sites/config/list/action")
    ])
    error_message = "the Snapshot SP target role must not read App Service config in FedRAMP"
  }
}
