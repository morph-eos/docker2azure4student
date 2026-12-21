# Read-only roles for the VM's managed identity, so that the application on the
# VM can read the deployment's own Azure Monitor metrics and costs without a
# stored key. Off unless vm_metrics_roles_enabled is set.

resource "azurerm_role_assignment" "vm_monitoring_reader" {
  count                = var.vm_metrics_roles_enabled ? 1 : 0
  scope                = azurerm_resource_group.main.id
  role_definition_name = "Monitoring Reader"
  principal_id         = module.compute.vm_principal_id
}

resource "azurerm_role_assignment" "vm_cost_management_reader" {
  count                = var.vm_metrics_roles_enabled ? 1 : 0
  scope                = "/subscriptions/${local.subscription_id}"
  role_definition_name = "Cost Management Reader"
  principal_id         = module.compute.vm_principal_id
}
