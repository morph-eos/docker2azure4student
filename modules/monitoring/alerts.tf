# Alerts beyond the VM memory one (main.tf). All notify the shared action group.

locals {
  # When the daily ingestion cap is on: a warning once the last 24 hours reach
  # 80% of it, ahead of Azure stopping collection when it is reached. A log alert
  # is billed per rule by how often it is evaluated, and 15 minutes is the
  # cheapest tier (an hourly rule costs the same), so the evaluation is hourly.
  log_cap_alerts = local.daily_quota_gb <= 0 ? {} : {
    warning = {
      summary   = "the last 24 hours of billable logs reached 80% of the daily cap (${local.daily_quota_gb * 1024} MB)"
      query     = "Usage | where IsBillable | summarize MB = sum(Quantity) | where MB > ${floor(local.daily_quota_gb * 1024 * 0.8)}"
      frequency = "PT1H"
      window    = "P1D"
    }
  }

  db_alerts = {
    storage = {
      metric    = "storage_percent"
      threshold = 85
      window    = "PT15M"
      summary   = "database storage is above 85%"
    }
    cpu = {
      metric    = "cpu_percent"
      threshold = 90
      window    = "PT30M"
      summary   = "database CPU has been above 90% for 30 minutes"
    }
  }
}

resource "azurerm_monitor_metric_alert" "db" {
  for_each            = local.db_alerts
  name                = "${var.name_prefix}-db-${each.key}"
  resource_group_name = var.resource_group_name
  scopes              = [var.postgres_id]
  description         = "PostgreSQL: ${each.value.summary}."
  severity            = 2
  frequency           = "PT5M"
  window_size         = each.value.window

  criteria {
    metric_namespace = "Microsoft.DBforPostgreSQL/flexibleServers"
    metric_name      = each.value.metric
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = each.value.threshold
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }

  tags = merge(var.tags, { component = "monitoring" })
}

# Sustained CPU on the VM host (no agent needed). A burstable size spends credits
# while it runs above its baseline, so a long stretch at a high average is the
# sign of load that is not going away by itself.
resource "azurerm_monitor_metric_alert" "vm_cpu_high" {
  count               = var.vm_cpu_alert_threshold_percent > 0 ? 1 : 0
  name                = "${var.name_prefix}-vm-cpu-high"
  resource_group_name = var.resource_group_name
  scopes              = [var.vm_id]
  description         = "VM CPU has averaged above ${var.vm_cpu_alert_threshold_percent}% for 30 minutes."
  severity            = 2
  frequency           = "PT5M"
  window_size         = "PT30M"

  criteria {
    metric_namespace = "Microsoft.Compute/virtualMachines"
    metric_name      = "Percentage CPU"
    aggregation      = "Average"
    operator         = "GreaterThan"
    threshold        = var.vm_cpu_alert_threshold_percent
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }

  tags = merge(var.tags, { component = "monitoring" })
}

resource "azurerm_monitor_metric_alert" "automation_job_failed" {
  count               = var.automation_enabled ? 1 : 0
  name                = "${var.name_prefix}-automation-job-failed"
  resource_group_name = var.resource_group_name
  scopes              = [var.automation_account_id]
  description         = "An Automation runbook job (snapshot, cleanup, schedule or backup) failed or was suspended."
  severity            = 2
  frequency           = "PT15M"
  window_size         = "PT1H"

  criteria {
    metric_namespace = "Microsoft.Automation/automationAccounts"
    metric_name      = "TotalJob"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = 0

    dimension {
      name     = "Status"
      operator = "Include"
      values   = ["Failed", "Suspended"]
    }
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }

  tags = merge(var.tags, { component = "monitoring" })
}

# Translator: characters translated in a day. The free tier refuses requests at
# its monthly allowance and a paid one is billed per character, so a day far
# above the usual volume is worth a look. Metric alerts cannot look at a month.
resource "azurerm_monitor_metric_alert" "translator_characters" {
  count               = var.translator_alert_enabled && var.translator_daily_characters_alert > 0 ? 1 : 0
  name                = "${var.name_prefix}-translator-characters"
  resource_group_name = var.resource_group_name
  scopes              = [var.translator_id]
  description         = "Translator: more than ${var.translator_daily_characters_alert} characters translated in a day."
  severity            = 3
  frequency           = "PT1H"
  window_size         = "P1D"

  criteria {
    metric_namespace = "Microsoft.CognitiveServices/accounts"
    metric_name      = "TextCharactersTranslated"
    aggregation      = "Total"
    operator         = "GreaterThan"
    threshold        = var.translator_daily_characters_alert
  }

  action {
    action_group_id = azurerm_monitor_action_group.ops.id
  }

  tags = merge(var.tags, { component = "monitoring" })
}

resource "azurerm_monitor_scheduled_query_rules_alert_v2" "log_cap" {
  for_each             = local.log_cap_alerts
  name                 = "${var.name_prefix}-law-cap-${each.key}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  scopes               = [azurerm_log_analytics_workspace.main.id]
  description          = "Log Analytics: ${each.value.summary}."
  severity             = 2
  evaluation_frequency = each.value.frequency
  window_duration      = each.value.window

  # The window slides over 24 hours, so on a day near the threshold every
  # evaluation fires; one notification a day is enough.
  mute_actions_after_alert_duration = "P1D"

  criteria {
    query                   = each.value.query
    time_aggregation_method = "Count"
    operator                = "GreaterThan"
    threshold               = 0
  }

  action {
    action_groups = [azurerm_monitor_action_group.ops.id]
  }

  tags = merge(var.tags, { component = "monitoring" })
}
