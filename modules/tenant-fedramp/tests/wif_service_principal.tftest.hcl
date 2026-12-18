# WIF mode never adopts an existing Fetcher service principal into state
# (UP-17677): terraform destroy would delete an SP the deployment didn't create.

mock_provider "azurerm" {
  mock_data "azurerm_subscription" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
    }
  }
  mock_data "azurerm_client_config" {
    defaults = {
      subscription_id = "00000000-0000-0000-0000-000000000000"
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
}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "http" {}
mock_provider "null" {}

variables {
  upwind_organization_id             = "org_test"
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
  fetcher_app_client_id              = "00000000-0000-0000-0000-00000000000c"
}

run "creates_the_sp_without_adopting_an_existing_one" {
  command = plan

  assert {
    condition     = length(azuread_service_principal.wif) == 1
    error_message = "WIF mode with only fetcher_app_client_id should create the Fetcher SP"
  }
  assert {
    condition     = azuread_service_principal.wif[0].use_existing == false
    error_message = "the Fetcher SP must not adopt an existing service principal into state"
  }
}

run "existing_sp_object_id_is_not_managed" {
  command = plan
  variables {
    fetcher_app_service_principal_object_id = "00000000-0000-0000-0000-00000000000b"
  }

  assert {
    condition     = length(azuread_service_principal.wif) == 0
    error_message = "an existing Fetcher SP passed by object ID must not be managed by this module"
  }
}
