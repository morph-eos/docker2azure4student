output "id" {
  description = "Resource ID of the Translator service."
  value       = azurerm_cognitive_account.main.id
}

output "key" {
  description = "Primary key of the Translator service."
  sensitive   = true
  value       = azurerm_cognitive_account.main.primary_access_key
}

output "region" {
  description = "Region of the service, sent with the key in the Ocp-Apim-Subscription-Region header."
  value       = azurerm_cognitive_account.main.location
}
