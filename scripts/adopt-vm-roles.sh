#!/usr/bin/env bash
# Decides whether the two read-only roles of the VM identity (Monitoring Reader
# on the resource group, Cost Management Reader on the subscription) already
# exist in Azure and are not yet in the Terraform state, so that the plan imports
# them instead of creating them again. This is the case when they were given by
# hand before vm_metrics_roles_enabled was turned on.
#
# It only reads: Azure through the CLI and the state through `terraform state
# list`. Nothing is written to the state here: the import blocks do it, at apply.
# When GITHUB_ENV is set it exports TF_VAR_adopt_vm_monitoring_reader_id and
# TF_VAR_adopt_vm_cost_management_reader_id (empty when there is nothing to adopt).
#
# Environment:
#   ENVIRONMENT_NAME or environment_name in terraform.tfvars   the naming prefix
#   AZURE_SUBSCRIPTION_ID or the logged-in subscription
#   TF_VAR_vm_metrics_roles_enabled                             the switch
set -euo pipefail

enabled() { [[ "${1:-false}" == "true" || "${1:-false}" == "True" || "${1:-false}" == "TRUE" ]]; }

if ! enabled "${TF_VAR_vm_metrics_roles_enabled:-false}"; then
  echo "vm_metrics_roles_enabled is off: no VM role to adopt."
  exit 0
fi

env_name="${ENVIRONMENT_NAME:-}"
if [[ -z "$env_name" && -f terraform.tfvars ]]; then
  env_name="$(grep -E '^[[:space:]]*environment_name[[:space:]]*=' terraform.tfvars | head -1 | sed -E 's/.*=[[:space:]]*"?([^"#]+)"?.*/\1/' | sed -E 's/[[:space:]]+$//')"
fi
env_name="${env_name:-student-app}"
normalized="$(printf '%s' "$env_name" | tr '[:upper:]' '[:lower:]')"
normalized="${normalized// /-}"
prefix="${normalized:0:45}"

sub="${AZURE_SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"
rg="${prefix}-rg"
rg_scope="/subscriptions/${sub}/resourceGroups/${rg}"
sub_scope="/subscriptions/${sub}"

state="$(terraform state list 2>/dev/null || true)"
in_state() { grep -qxF "$1" <<<"$state"; }

principal="$(az vm show -g "$rg" -n "${prefix}-vm" --query identity.principalId -o tsv --only-show-errors 2>/dev/null || true)"
[[ "$principal" == "None" ]] && principal=""

# The ID of the assignment of a role at exactly this scope, or nothing.
assignment_id() {
  local id
  id="$(az role assignment list --assignee-object-id "$principal" --role "$1" --scope "$2" \
    --query "[?scope=='$2'].id | [0]" -o tsv --only-show-errors 2>/dev/null || true)"
  [[ "$id" == "None" ]] && id=""
  printf '%s' "$id"
}

adopt_monitoring_reader=""
adopt_cost_management_reader=""
if [[ -n "$principal" ]]; then
  if ! in_state 'azurerm_role_assignment.vm_monitoring_reader[0]'; then
    adopt_monitoring_reader="$(assignment_id 'Monitoring Reader' "$rg_scope")"
  fi
  if ! in_state 'azurerm_role_assignment.vm_cost_management_reader[0]'; then
    adopt_cost_management_reader="$(assignment_id 'Cost Management Reader' "$sub_scope")"
  fi
else
  echo "The VM ${prefix}-vm has no managed identity yet: nothing to adopt."
fi

echo "Adopt Monitoring Reader:        ${adopt_monitoring_reader:-no}"
echo "Adopt Cost Management Reader:   ${adopt_cost_management_reader:-no}"

if [[ -n "${GITHUB_ENV:-}" ]]; then
  {
    echo "TF_VAR_adopt_vm_monitoring_reader_id=${adopt_monitoring_reader}"
    echo "TF_VAR_adopt_vm_cost_management_reader_id=${adopt_cost_management_reader}"
  } >> "$GITHUB_ENV"
fi
