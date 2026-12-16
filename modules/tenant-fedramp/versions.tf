terraform {
  # >= 1.9 required for cross-variable validation (the fetcher_app_client_id
  # validation references var.saas_enabled).
  required_version = ">= 1.9"

  required_providers {
    azuread = {
      source  = "hashicorp/azuread"
      version = ">= 2.53"
    }
    azurerm = {
      source = "hashicorp/azurerm"
      # Required for non deprecated field name, rbac_authorization_enabled of keyvault
      version = ">= 4.42"
    }
    time = {
      source  = "hashicorp/time"
      version = ">= 0.8"
    }
    null = {
      source  = "hashicorp/null"
      version = ">= 3"
    }
  }
}
