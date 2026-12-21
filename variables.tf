variable "subscription_id" {
  description = "Subscription ID to use. Leave empty to rely on Azure CLI or environment authentication."
  type        = string
  default     = null
}

variable "tenant_id" {
  description = "Tenant ID to use. Leave empty to rely on Azure CLI or environment authentication."
  type        = string
  default     = null
}

variable "log_max_total_gb" {
  description = "Soft cap on total Log Analytics size in GB (enforced as a daily ingestion quota). Set to -1 to disable the cap."
  type        = number
  default     = 3
}

variable "communication_service_id" {
  description = "Optional resource ID of an Azure Communication Services resource whose e-mail send and delivery-status logs are routed to the Log Analytics workspace. Empty disables it. Normally set through the COMMUNICATION_SERVICE_ID repository variable (TF_VAR_communication_service_id)."
  type        = string
  default     = ""
}

variable "communication_enabled" {
  description = "Create and manage Azure Communication Services for e-mail (the communication service, the e-mail service, the sender domain and their association). An existing set with the names <prefix>-cs and <prefix>-ms is adopted into the state instead of being created again. Normally set through the COMMUNICATION_ENABLED repository variable (TF_VAR_communication_enabled)."
  type        = bool
  default     = false
}

variable "communication_data_location" {
  description = "Where the data of the communication and e-mail services is stored (for example Europe, France, Germany, United States). It cannot be changed afterwards."
  type        = string
  default     = "Europe"
}

variable "email_domain" {
  description = "Custom sender domain, for example example.org. Empty uses an Azure managed domain. The DNS records that verify a custom domain are in the email_domain_verification_records output and are added at the domain provider by hand."
  type        = string
  default     = ""
}

variable "email_sender_usernames" {
  description = "Sender addresses on the custom domain, as username => display name, for example {\"noreply\" = \"No reply\"}. Ignored for an Azure managed domain."
  type        = map(string)
  default     = {}
}

variable "email_domain_verified" {
  description = "A custom e-mail domain is linked to the communication service only once its DNS records are verified. The pipeline sets this from the verification state of the domain; set it by hand only if you run Terraform yourself. Ignored for an Azure managed domain, which is linked at once."
  type        = bool
  default     = false
}

variable "translator_enabled" {
  description = "Create and manage an Azure AI Translator service (text translation) named <prefix>-translator. An existing one with that name is adopted into the state, and its pricing tier is brought to translator_sku. Normally set through the TRANSLATOR_ENABLED repository variable (TF_VAR_translator_enabled)."
  type        = bool
  default     = false
}

variable "translator_sku" {
  description = "Pricing tier of the Translator service: F0 is free (a monthly allowance, refused beyond it, never billed), S1 is paid per character."
  type        = string
  default     = "F0"

  validation {
    condition     = contains(["F0", "S1"], var.translator_sku)
    error_message = "translator_sku must be F0 or S1."
  }
}

variable "translator_daily_characters_alert" {
  description = "Characters translated in a day above which an alert is sent through the action group. 0 disables the alert."
  type        = number
  default     = 100000
}

# Set by the pipeline, not by hand: which of the services above already exist in
# Azure and are not yet in the state, so the plan imports them instead of
# creating them. See scripts/adopt-existing.sh.
variable "adopt_communication_service" {
  description = "Pipeline-set: import the existing communication service."
  type        = bool
  default     = false
}

variable "adopt_email_service" {
  description = "Pipeline-set: import the existing e-mail service."
  type        = bool
  default     = false
}

variable "adopt_email_domain" {
  description = "Pipeline-set: import the existing sender domain."
  type        = bool
  default     = false
}

variable "adopt_email_senders" {
  description = "Pipeline-set: usernames of the existing sender addresses to import."
  type        = set(string)
  default     = []
}

variable "adopt_domain_association" {
  description = "Pipeline-set: import the existing association between the communication service and the domain."
  type        = bool
  default     = false
}

variable "adopt_translator" {
  description = "Pipeline-set: import the existing Translator service."
  type        = bool
  default     = false
}

variable "adopt_vm_monitoring_reader_id" {
  description = "Pipeline-set: ID of the existing Monitoring Reader assignment of the VM identity, to import."
  type        = string
  default     = ""
}

variable "adopt_vm_cost_management_reader_id" {
  description = "Pipeline-set: ID of the existing Cost Management Reader assignment of the VM identity, to import."
  type        = string
  default     = ""
}

variable "vm_cpu_alert_threshold_percent" {
  description = "Average VM CPU over 30 minutes above which an alert is sent through the action group. 0 disables the alert."
  type        = number
  default     = 80
}

variable "memory_alert_threshold_mb" {
  description = "The memory alert fires when the VM's average available memory over 15 minutes drops below this many MB. The default only catches a machine that is already out of memory: pick a value from the metric's baseline (README, Alerts)."
  type        = number
  default     = 60

  validation {
    condition     = var.memory_alert_threshold_mb > 0
    error_message = "memory_alert_threshold_mb must be above 0."
  }
}

variable "alert_email" {
  description = "Optional extra email address notified by alerts, in addition to the subscription Owners."
  type        = string
  default     = ""
}

variable "location" {
  description = "Azure region for every resource."
  type        = string
  default     = "francecentral"
}

variable "environment_name" {
  description = "Human readable environment or project name (used as prefix for resources)."
  type        = string
  default     = "student-app"
}

variable "tags" {
  description = "Common tags to apply to Azure resources."
  type        = map(string)
  default = {
    environment = "student"
    managed_by  = "terraform"
  }
}

variable "vm_size" {
  description = "Azure VM size hosting the container workload."
  type        = string
  default     = "Standard_B1s"
}

variable "vm_image" {
  description = "Marketplace image of the VM's OS disk. Changing it REPLACES the VM (a new OS disk): the deploy workflow snapshots the old disk first. The default is Ubuntu 24.04 LTS (supported until 2029); Ubuntu 22.04 LTS is offer 0001-com-ubuntu-server-jammy, sku 22_04-lts-gen2."
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })
  default = {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }
}

variable "vm_admin_username" {
  description = "Admin username configured on the Linux VM."
  type        = string
  default     = "azureuser"
}

variable "admin_ssh_public_key" {
  description = "SSH public key that will be allowed to connect to the VM."
  type        = string
}

variable "vm_http_port" {
  description = "Public HTTP port exposed on the VM."
  type        = number
  default     = 80
}

variable "vm_https_port" {
  description = "Public HTTPS port exposed on the VM."
  type        = number
  default     = 443
}

variable "vm_public_ip_static" {
  description = "If true, allocates a static public IP for the VM. This is required for database connectivity: PostgreSQL is firewalled to the VM's IP only, and a static IP keeps that allow-list rule valid across VM stop/start. Disabling it removes the DB firewall rule and the app will not be able to reach PostgreSQL."
  type        = bool
  default     = true
}

variable "automation_location" {
  description = "Region used to host Azure Automation (defaults to an allowed Student-plan region)."
  type        = string
  default     = "eastus"
}

variable "vm_schedule_enabled" {
  description = "If true, automatically stop/start the VM on a daily schedule to save costs."
  type        = bool
  default     = false
}

variable "vm_schedule_timezone" {
  description = "Timezone used for the VM daily schedule (IANA/Windows compatible)."
  type        = string
  default     = "Europe/Rome"
}

variable "vm_schedule_start_time" {
  description = "Time of day (HH:MM) when the VM should be started."
  type        = string
  default     = "07:00"
}

variable "vm_schedule_stop_time" {
  description = "Time of day (HH:MM) when the VM should be stopped."
  type        = string
  default     = "19:00"
}

variable "db_admin_username" {
  description = "Username for the managed PostgreSQL server."
  type        = string
  default     = "pgadmin"
}

variable "db_admin_password" {
  description = "Password for the managed PostgreSQL server."
  type        = string
  sensitive   = true
}

variable "db_version" {
  description = "PostgreSQL major version."
  type        = string
  default     = "16"
}

variable "db_storage_mb" {
  description = "Storage allocated to the PostgreSQL flexible server (in MB)."
  type        = number
  default     = 32768
}

variable "db_auto_grow_enabled" {
  description = "Whether the PostgreSQL storage should auto-grow beyond the configured size (disabling it keeps you safely in the free tier)."
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Number of days to retain automatic backups."
  type        = number
  default     = 7
}

variable "db_log_connections" {
  description = "Whether PostgreSQL logs every connection and disconnection (Azure's default). False sets log_connections and log_disconnections to off, which removes most of the database log volume."
  type        = bool
  default     = true
}

variable "db_zone" {
  description = "Availability zone used by the PostgreSQL flexible server."
  type        = string
  default     = "1"
}

variable "db_backup_enabled" {
  description = "Enable Automation runbook that triggers an on-demand PostgreSQL backup once per day."
  type        = bool
  default     = true
}

variable "db_backup_time" {
  description = "Time of day (HH:MM) when the on-demand PostgreSQL backup should run."
  type        = string
  default     = "20:30"
}

variable "db_backup_timezone" {
  description = "Timezone for the PostgreSQL backup automation schedule."
  type        = string
  default     = "Europe/Rome"
}

variable "vm_snapshot_runbook_enabled" {
  description = "Deploys an Automation runbook to create manual snapshots of the VM OS disk."
  type        = bool
  default     = true
}

variable "vm_snapshot_cleanup_enabled" {
  description = "Enables the Automation workflow that deletes VM snapshots older than the retention window."
  type        = bool
  default     = true
}

variable "vm_snapshot_retention_days" {
  description = "Number of days to keep VM snapshots before the cleanup job removes them."
  type        = number
  default     = 90
}

variable "vm_snapshot_cleanup_time" {
  description = "Time of day (HH:MM) when the snapshot cleanup automation should run."
  type        = string
  default     = "03:00"
}

variable "vm_snapshot_cleanup_timezone" {
  description = "Timezone used by the snapshot cleanup schedule."
  type        = string
  default     = "Europe/Rome"
}

variable "allowed_admin_cidrs" {
  description = "List of IPv4 CIDR ranges allowed to SSH/HTTP/HTTPS into the VM."
  type        = list(string)
  default     = []
}

variable "web_allowed_source_prefixes" {
  description = "Source address ranges allowed to reach the VM on the HTTP and HTTPS ports. The default (a single \"*\") is open to the internet. Behind a proxy or CDN, list only its ranges so that the proxy cannot be bypassed by connecting to the VM directly."
  type        = list(string)
  default     = ["*"]

  validation {
    condition     = length(var.web_allowed_source_prefixes) > 0
    error_message = "web_allowed_source_prefixes needs at least one entry; use [\"*\"] for the whole internet."
  }
}

variable "vm_metrics_roles_enabled" {
  description = "If true, gives the VM's managed identity read-only access to the deployment's own figures: Monitoring Reader on the resource group (Azure Monitor metrics) and Cost Management Reader on the subscription (costs). An application running on the VM can then report on its own infrastructure without a stored key. Off by default; turning it on needs a deploy identity allowed to create these two role assignments (README, Observability)."
  type        = bool
  default     = false
}

variable "blob_storage_enabled" {
  description = "If true, creates an Azure Storage Account for blob storage. The account name and primary key are exported as outputs and injected into the application environment as AZURE_ACCOUNT_NAME and AZURE_ACCOUNT_KEY."
  type        = bool
  default     = false
}
