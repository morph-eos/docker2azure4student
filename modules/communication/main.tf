# E-mail through Azure Communication Services: the communication service that
# sends, the e-mail service that owns the sender domain, the domain and the
# association between the two. A custom domain is created unverified: its DNS
# records are in the `domain_verification_records` output and are added at the
# domain provider by hand, and the association (which Azure refuses for an
# unverified domain) is made once `link_domain` is true. An already verified
# domain that is adopted into the state keeps its verification.

locals {
  custom_domain = var.email_domain != ""
}

resource "azurerm_communication_service" "main" {
  name                = "${var.name_prefix}-cs"
  resource_group_name = var.resource_group_name
  data_location       = var.data_location
  tags                = var.tags

  # The data location cannot be changed, and Azure reports it in a different
  # case for a service made in the portal ("france") than the one the provider
  # sends ("France"), which would force a replacement of a live service and a new
  # connection string. A change of it is never applied.
  lifecycle {
    ignore_changes = [data_location]
  }
}

resource "azurerm_email_communication_service" "main" {
  name                = "${var.name_prefix}-ms"
  resource_group_name = var.resource_group_name
  data_location       = var.data_location
  tags                = var.tags

  lifecycle {
    ignore_changes = [data_location]
  }
}

resource "azurerm_email_communication_service_domain" "main" {
  name              = local.custom_domain ? var.email_domain : "AzureManagedDomain"
  email_service_id  = azurerm_email_communication_service.main.id
  domain_management = local.custom_domain ? "CustomerManaged" : "AzureManaged"

  user_engagement_tracking_enabled = false
  tags                             = var.tags
}

resource "azurerm_email_communication_service_domain_sender_username" "sender" {
  for_each = local.custom_domain ? var.sender_usernames : {}

  name                    = each.key
  display_name            = each.value
  email_service_domain_id = azurerm_email_communication_service_domain.main.id
}

resource "azurerm_communication_service_email_domain_association" "main" {
  count = var.link_domain ? 1 : 0

  communication_service_id = azurerm_communication_service.main.id
  email_service_domain_id  = azurerm_email_communication_service_domain.main.id
}
