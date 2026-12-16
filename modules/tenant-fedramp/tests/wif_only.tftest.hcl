# FedRAMP self-hosted onboarding is workload identity federation only: Upwind's Fetcher
# app's service principal gets the roles, and no app registration, client secret or
# Upwind API call is part of the plan.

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
}
mock_provider "time" {}
mock_provider "null" {}

variables {
  upwind_organization_id             = "org_test"
  scanner_client_id                  = "scanner"
  scanner_client_secret              = "scanner-secret"
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
}

run "fetcher_client_id_creates_its_service_principal" {
  command = plan

  variables {
    fetcher_app_client_id = "00000000-0000-0000-0000-0000000000f0"
  }

  assert {
    condition     = length(azuread_service_principal.wif) == 1 && azuread_service_principal.wif[0].client_id == "00000000-0000-0000-0000-0000000000f0"
    error_message = "the Fetcher app's service principal must be created from fetcher_app_client_id"
  }
  assert {
    condition     = output.azure_application_client_id == "00000000-0000-0000-0000-0000000000f0"
    error_message = "azure_application_client_id must be the Fetcher app"
  }
}

run "fetcher_service_principal_object_id_is_used_as_is" {
  command = plan

  variables {
    fetcher_app_service_principal_object_id = "00000000-0000-0000-0000-0000000000f1"
  }

  assert {
    condition     = length(azuread_service_principal.wif) == 0
    error_message = "no service principal must be created when its object ID is supplied"
  }
  assert {
    condition     = output.azure_service_principal_id == "00000000-0000-0000-0000-0000000000f1"
    error_message = "roles must go to the supplied service principal"
  }
}

run "self_hosted_requires_the_fetcher_app" {
  command = plan

  expect_failures = [var.fetcher_app_client_id]
}

run "client_secret_onboarding_is_rejected" {
  command = plan

  variables {
    fetcher_app_client_id            = "00000000-0000-0000-0000-0000000000f0"
    use_workload_identity_federation = false
  }

  expect_failures = [var.use_workload_identity_federation]
}

run "saas_needs_no_self_hosted_fetcher_input" {
  command = plan

  variables {
    saas_enabled                             = true
    snapshot_app_service_principal_object_id = "00000000-0000-0000-0000-00000000000a"
    fetcher_app_service_principal_object_id  = "00000000-0000-0000-0000-00000000000b"
  }

  assert {
    condition     = length(azuread_service_principal.wif) == 0 && output.azure_service_principal_id == null
    error_message = "SaaS mode must not use the self-hosted Fetcher service principal"
  }
}
