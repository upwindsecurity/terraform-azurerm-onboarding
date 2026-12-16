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
mock_provider "time" {}

variables {
  upwind_organization_id             = "org_test"
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
  fetcher_app_client_id              = "00000000-0000-0000-0000-0000000000f0"
}

run "defaults_to_an_azure_government_region" {
  command = plan
  # The org-wide resource group exists only with CloudScanner on.
  variables {
    scanner_client_id     = "scanner"
    scanner_client_secret = "scanner-secret"
  }

  assert {
    condition     = azurerm_resource_group.orgwide_resource_group[0].location == "usgovvirginia"
    error_message = "the org-wide resource group should default to usgovvirginia"
  }
}

run "location_can_be_overridden" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    azure_cloudscanner_location = "usgovarizona"
  }

  assert {
    condition     = azurerm_resource_group.orgwide_resource_group[0].location == "usgovarizona"
    error_message = "azure_cloudscanner_location should set the org-wide resource group's region"
  }
}
