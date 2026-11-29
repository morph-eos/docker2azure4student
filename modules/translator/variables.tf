variable "name_prefix" {
  description = "Prefix applied to every resource name: the service is <prefix>-translator."
  type        = string
}

variable "location" {
  description = "Azure region of the service. The text is processed in this geography."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the resource group hosting the service."
  type        = string
}

variable "tags" {
  description = "Common tags to apply."
  type        = map(string)
  default     = {}
}

variable "sku_name" {
  description = "Pricing tier: F0 is free (a monthly allowance, refused beyond it, never billed), S1 is paid per character."
  type        = string
  default     = "F0"

  validation {
    condition     = contains(["F0", "S1"], var.sku_name)
    error_message = "sku_name must be F0 or S1."
  }
}
