locals {
  upwind_access_token = sensitive(
    try(
      jsondecode(
        data.http.upwind_get_access_token_request[0].response_body
      ).access_token,
      null
    )
  )

  # FedRAMP has no auth. or integration. hosts: tokens come from oauth. and the API is agent.
  upwind_domain               = trimspace(var.upwind.domain)
  upwind_auth_endpoint        = "https://oauth.${local.upwind_domain}"
  upwind_integration_endpoint = "https://agent.${local.upwind_domain}"
  upwind_console_url          = "https://console.${local.upwind_domain}"
}

# Skipped in SaaS and WIF modes: both are secretless and make no Upwind API
# call, so no access token is needed.
data "http" "upwind_get_access_token_request" {
  count = var.saas_enabled || local.wif_enabled ? 0 : 1

  method = "POST"

  url = format(
    "%s/oauth/token",
    local.upwind_auth_endpoint
  )

  request_headers = {
    "Content-Type" = "application/x-www-form-urlencoded"
  }

  request_body = join("&", [
    "grant_type=client_credentials",
    format("audience=%s", local.upwind_integration_endpoint),
    "client_id=${var.upwind_client_id}",
    "client_secret=${var.upwind_client_secret}",
  ])

  retry {
    attempts = 3
  }

  lifecycle {
    precondition {
      condition     = var.upwind_client_id != null && var.upwind_client_secret != null
      error_message = "Invalid client credentials. Please verify your client ID and client secret."
    }
  }
}
