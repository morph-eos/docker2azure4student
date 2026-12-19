variable "name_prefix" {
  description = "Prefix applied to every resource name."
  type        = string
}

variable "location" {
  description = "Azure region for the monitoring resources."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the resource group hosting the monitoring resources."
  type        = string
}

variable "tags" {
  description = "Common tags to apply."
  type        = map(string)
  default     = {}
}

variable "retention_days" {
  description = "Log Analytics workspace retention in days."
  type        = number
  default     = 30
}

variable "max_total_gb" {
  description = "Soft cap on total log size in GB, enforced as a daily ingestion quota (max_total_gb / retention_days). Set to -1 to disable the cap."
  type        = number
  default     = 3
}

variable "postgres_id" {
  description = "Resource ID of the PostgreSQL server to route diagnostics from."
  type        = string
}

variable "key_vault_id" {
  description = "Resource ID of the Key Vault to route diagnostics from."
  type        = string
}

variable "communication_logs_enabled" {
  description = "Route the e-mail logs of the communication service. A flag known at plan time, because the service itself may not exist yet and its ID is not."
  type        = bool
  default     = false
}

variable "communication_service_id" {
  description = "Optional resource ID of an Azure Communication Services resource whose e-mail send and delivery-status logs are routed to the workspace. Empty disables it."
  type        = string
  default     = ""
}

variable "vm_id" {
  description = "Resource ID of the VM whose available memory is alerted on."
  type        = string
}

variable "alert_email" {
  description = "Optional extra email address notified by alerts, in addition to the subscription Owners."
  type        = string
  default     = ""
}

variable "memory_alert_threshold_mb" {
  description = "The memory alert fires when the VM's average available memory over 15 minutes drops below this many MB."
  type        = number
  default     = 60
}

variable "vm_cpu_alert_threshold_percent" {
  description = "The CPU alert fires when the VM's average CPU over 30 minutes is above this percentage. 0 disables the alert."
  type        = number
  default     = 80
}

variable "automation_enabled" {
  description = "Whether the Automation Account exists. Enables the failed-job alert."
  type        = bool
  default     = false
}

variable "automation_account_id" {
  description = "Resource ID of the Automation Account, or null when it does not exist."
  type        = string
  default     = null
}

variable "translator_alert_enabled" {
  description = "Create the Translator alert. A flag known at plan time, because the service itself may not exist yet and its ID is not."
  type        = bool
  default     = false
}

variable "translator_id" {
  description = "Resource ID of the Azure AI Translator service the alert watches (used when translator_alert_enabled is true)."
  type        = string
  default     = ""
}

variable "translator_daily_characters_alert" {
  description = "Characters translated in a day above which the Translator alert fires. 0 disables it."
  type        = number
  default     = 100000
}
