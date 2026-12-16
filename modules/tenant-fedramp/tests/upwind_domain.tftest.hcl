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
mock_provider "time" {}

variables {
  upwind_organization_id             = "org_test"
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
  fetcher_app_client_id              = "00000000-0000-0000-0000-0000000000f0"
}

run "defaults_to_upwind_us_hosts" {
  command = plan

  assert {
    condition     = strcontains(output.upwind_next_step, "https://console.upwind.us")
    error_message = "unexpected console URL"
  }
}

run "govdev_domain_used_for_the_console" {
  command = plan
  variables {
    upwind = { domain = "govdev.upwind.dev" }
  }

  assert {
    condition     = strcontains(output.upwind_next_step, "https://console.govdev.upwind.dev")
    error_message = "unexpected console URL"
  }
}

run "rejects_commercial_domain" {
  command = plan
  variables {
    upwind = { domain = "upwind.io" }
  }
  expect_failures = [var.upwind]
}

run "rejects_uppercase_commercial_domain" {
  command = plan
  variables {
    upwind = { domain = "UPWIND.IO" }
  }
  expect_failures = [var.upwind]
}

run "rejects_commercial_domain_trailing_dot" {
  command = plan
  variables {
    upwind = { domain = "upwind.io." }
  }
  expect_failures = [var.upwind]
}

run "rejects_commercial_dev_domain" {
  command = plan
  variables {
    upwind = { domain = "upwind.dev" }
  }
  expect_failures = [var.upwind]
}

run "rejects_url_instead_of_domain" {
  command = plan
  variables {
    upwind = { domain = "https://upwind.us" }
  }
  expect_failures = [var.upwind]
}

run "rejects_uppercase_fedramp_domain" {
  command = plan
  variables {
    upwind = { domain = "UPWIND.US" }
  }
  expect_failures = [var.upwind]
}

run "rejects_empty_domain" {
  command = plan
  variables {
    upwind = { domain = " " }
  }
  expect_failures = [var.upwind]
}
