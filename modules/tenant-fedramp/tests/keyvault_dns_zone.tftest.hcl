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

run "azure_government_region_gets_the_government_zone" {
  command = plan
  variables {
    scanner_client_id      = "scanner"
    scanner_client_secret  = "scanner-secret"
    key_vault_deny_traffic = true
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.usgovcloudapi.net"
    error_message = "the default usgovvirginia region should get the Azure Government Key Vault zone"
  }
}

run "dod_region_gets_the_government_zone" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    key_vault_private_network   = true
    azure_cloudscanner_location = "USDoDEast"
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.usgovcloudapi.net"
    error_message = "an Azure Government DoD region should get the Azure Government Key Vault zone"
  }
}

run "public_region_gets_the_public_zone" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    key_vault_deny_traffic      = true
    azure_cloudscanner_location = "eastus"
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.azure.net"
    error_message = "a public-cloud region should get the public Key Vault zone"
  }
}

run "government_display_name_gets_the_government_zone" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    key_vault_deny_traffic      = true
    azure_cloudscanner_location = "US Gov Virginia"
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.usgovcloudapi.net"
    error_message = "an Azure Government display name should get the Azure Government Key Vault zone"
  }
}

run "dod_display_name_gets_the_government_zone" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    key_vault_deny_traffic      = true
    azure_cloudscanner_location = "US DoD East"
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.usgovcloudapi.net"
    error_message = "an Azure Government DoD display name should get the Azure Government Key Vault zone"
  }
}

run "public_display_name_gets_the_public_zone" {
  command = plan
  variables {
    scanner_client_id           = "scanner"
    scanner_client_secret       = "scanner-secret"
    key_vault_deny_traffic      = true
    azure_cloudscanner_location = "East US"
  }

  assert {
    condition     = azurerm_private_dns_zone.orgwide_keyvault_dns_zone[0].name == "privatelink.vaultcore.azure.net"
    error_message = "a public-cloud display name should get the public Key Vault zone"
  }
}
