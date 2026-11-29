variable "name_prefix" {
  description = "Prefix applied to every resource name: the communication service is <prefix>-cs and the e-mail service <prefix>-ms."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the resource group hosting the services."
  type        = string
}

variable "tags" {
  description = "Common tags to apply."
  type        = map(string)
  default     = {}
}

variable "data_location" {
  description = "Where the data of the services is stored (for example Europe, France, Germany, United States). It cannot be changed afterwards."
  type        = string
  default     = "Europe"
}

variable "email_domain" {
  description = "Custom sender domain, for example example.org. Empty uses an Azure managed domain (no DNS records to add, sender on azurecomm.net)."
  type        = string
  default     = ""
}

variable "sender_usernames" {
  description = "Sender addresses on the custom domain, as username => display name. Ignored for an Azure managed domain, which comes with DoNotReply."
  type        = map(string)
  default     = {}
}

variable "link_domain" {
  description = "Link the sender domain to the communication service. An Azure managed domain is linkable at once; a custom domain only once its DNS records are verified, so keep this false until then."
  type        = bool
  default     = true
}
