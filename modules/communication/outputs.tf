output "communication_service_id" {
  description = "Resource ID of the communication service."
  value       = azurerm_communication_service.main.id
}

output "connection_string" {
  description = "Connection string of the communication service, for the application."
  sensitive   = true
  value       = azurerm_communication_service.main.primary_connection_string
}

output "domain_verification_records" {
  description = "DNS records that verify a custom sender domain (SPF, DKIM, domain ownership). Empty for an Azure managed domain."
  value       = azurerm_email_communication_service_domain.main.verification_records
}

output "sender_domain" {
  description = "Domain the e-mails are sent from."
  value       = azurerm_email_communication_service_domain.main.from_sender_domain
}
