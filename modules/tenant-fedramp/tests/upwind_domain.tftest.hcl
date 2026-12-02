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
  mock_data "azuread_application_published_app_ids" {
    defaults = {
      result = { MicrosoftGraph = "00000003-0000-0000-c000-000000000000" }
    }
  }
}
mock_provider "random" {}
mock_provider "time" {}
mock_provider "http" {
  mock_data "http" {
    defaults = {
      status_code   = 200
      response_body = "{\"access_token\":\"test-token\"}"
    }
  }
}

# The organizational-credentials listing is decoded as a JSON array.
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
  azure_orchestrator_subscription_id = "00000000-0000-0000-0000-000000000000"
  azure_tenant_id                    = "00000000-0000-0000-0000-000000000002"
  azure_application_msgraph_roles    = []
}

run "defaults_to_upwind_us_hosts" {
  command = plan

  assert {
    condition     = data.http.upwind_get_access_token_request[0].url == "https://oauth.upwind.us/oauth/token"
    error_message = "unexpected auth URL"
  }
  assert {
    condition     = strcontains(data.http.upwind_get_access_token_request[0].request_body, "audience=https://agent.upwind.us&")
    error_message = "unexpected audience"
  }
  assert {
    condition     = data.http.upwind_get_organizational_credentials_request[0].url == "https://agent.upwind.us/v1/organizations/org_test/organizational-credentials/azure"
    error_message = "unexpected integration URL"
  }
  assert {
    condition     = strcontains(output.upwind_next_step, "https://console.upwind.us")
    error_message = "unexpected console URL"
  }
}

run "govdev_domain_used_for_every_host" {
  command = plan
  variables {
    upwind = { domain = "govdev.upwind.dev" }
  }

  assert {
    condition     = data.http.upwind_get_access_token_request[0].url == "https://oauth.govdev.upwind.dev/oauth/token"
    error_message = "unexpected auth URL"
  }
  assert {
    condition     = strcontains(data.http.upwind_get_access_token_request[0].request_body, "audience=https://agent.govdev.upwind.dev&")
    error_message = "unexpected audience"
  }
  assert {
    condition     = data.http.upwind_get_organizational_credentials_request[0].url == "https://agent.govdev.upwind.dev/v1/organizations/org_test/organizational-credentials/azure"
    error_message = "unexpected integration URL"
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
