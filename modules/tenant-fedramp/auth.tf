locals {
  # FedRAMP onboarding is secretless: no Upwind API call is made, so only the console link is needed.
  upwind_domain      = trimspace(var.upwind.domain)
  upwind_console_url = "https://console.${local.upwind_domain}"
}
