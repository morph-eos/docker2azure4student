# Optional services: e-mail (Azure Communication Services) and text translation
# (Azure AI Translator). Off by default. When one is on, a resource that already
# exists in Azure under the expected name is adopted into the state by an import
# block (the pipeline sets the adopt_* variables after checking what exists and
# what the state already tracks), then brought to the configuration; a missing
# one is created.

locals {
  provider_base = "/subscriptions/${local.subscription_id}/resourceGroups/${local.prefix}-rg/providers"

  communication_id = "${local.provider_base}/Microsoft.Communication/communicationServices/${local.prefix}-cs"
  email_id         = "${local.provider_base}/Microsoft.Communication/emailServices/${local.prefix}-ms"
  email_domain_id  = "${local.email_id}/domains/${var.email_domain != "" ? var.email_domain : "AzureManagedDomain"}"
  translator_id    = "${local.provider_base}/Microsoft.CognitiveServices/accounts/${local.prefix}-translator"

  # The service the e-mail logs are routed from: the one managed here, else the
  # resource ID given by hand.
  communication_log_source_id = var.communication_enabled ? module.communication[0].communication_service_id : var.communication_service_id
}

module "communication" {
  count               = var.communication_enabled ? 1 : 0
  source              = "./modules/communication"
  name_prefix         = local.prefix
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
  data_location       = var.communication_data_location
  email_domain        = var.email_domain
  sender_usernames    = var.email_sender_usernames
  link_domain         = var.email_domain == "" || var.email_domain_verified
}

module "translator" {
  count               = var.translator_enabled ? 1 : 0
  source              = "./modules/translator"
  name_prefix         = local.prefix
  location            = var.location
  resource_group_name = azurerm_resource_group.main.name
  tags                = var.tags
  sku_name            = var.translator_sku
}

import {
  for_each = var.adopt_communication_service ? toset(["adopt"]) : toset([])
  to       = module.communication[0].azurerm_communication_service.main
  id       = local.communication_id
}

import {
  for_each = var.adopt_email_service ? toset(["adopt"]) : toset([])
  to       = module.communication[0].azurerm_email_communication_service.main
  id       = local.email_id
}

import {
  for_each = var.adopt_email_domain ? toset(["adopt"]) : toset([])
  to       = module.communication[0].azurerm_email_communication_service_domain.main
  id       = local.email_domain_id
}

import {
  for_each = var.adopt_email_senders
  to       = module.communication[0].azurerm_email_communication_service_domain_sender_username.sender[each.key]
  id       = "${local.email_domain_id}/senderUsernames/${each.key}"
}

import {
  for_each = var.adopt_domain_association ? toset(["adopt"]) : toset([])
  to       = module.communication[0].azurerm_communication_service_email_domain_association.main[0]
  id       = "${local.communication_id}|${local.email_domain_id}"
}

import {
  for_each = var.adopt_translator ? toset(["adopt"]) : toset([])
  to       = module.translator[0].azurerm_cognitive_account.main
  id       = local.translator_id
}

resource "azurerm_key_vault_secret" "communication_connection_string" {
  count        = var.communication_enabled ? 1 : 0
  name         = "communication-connection-string"
  value        = module.communication[0].connection_string
  key_vault_id = module.keyvault.key_vault_id

  depends_on = [module.keyvault]
}

resource "azurerm_key_vault_secret" "translator_key" {
  count        = var.translator_enabled ? 1 : 0
  name         = "translator-key"
  value        = module.translator[0].key
  key_vault_id = module.keyvault.key_vault_id

  depends_on = [module.keyvault]
}
