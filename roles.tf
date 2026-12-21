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

# Set by the pipeline (scripts/adopt-vm-roles.sh), not by hand: the ID of a role
# that already exists in Azure and is not yet in the state, so the plan imports
# it instead of creating it again.
import {
  for_each = var.adopt_vm_monitoring_reader_id != "" ? toset(["adopt"]) : toset([])
  to       = azurerm_role_assignment.vm_monitoring_reader[0]
  id       = var.adopt_vm_monitoring_reader_id
}

import {
  for_each = var.adopt_vm_cost_management_reader_id != "" ? toset(["adopt"]) : toset([])
  to       = azurerm_role_assignment.vm_cost_management_reader[0]
  id       = var.adopt_vm_cost_management_reader_id
}
