# Azure AI Translator (text translation). Keys are on, so the application
# authenticates with the key and the region.
resource "azurerm_cognitive_account" "main" {
  name                = "${var.name_prefix}-translator"
  location            = var.location
  resource_group_name = var.resource_group_name
  kind                = "TextTranslation"
  sku_name            = var.sku_name
  tags                = var.tags
}
