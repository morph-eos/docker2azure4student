#!/usr/bin/env bash
# Decides which optional services already exist in Azure and are not yet in the
# Terraform state, so that the plan imports them instead of creating them again.
#
# It only reads: Azure through the CLI and the state through `terraform state
# list`. It prints what it found and, when GITHUB_ENV is set, exports the
# TF_VAR_adopt_* variables (and TF_VAR_email_domain_verified) for the next steps.
# Nothing is written to the state here: the import blocks do it, at apply, so a
# preview shows the imports and an abandoned preview leaves the state untouched.
#
# Environment:
#   ENVIRONMENT_NAME or environment_name in terraform.tfvars   the naming prefix
#   AZURE_SUBSCRIPTION_ID or the logged-in subscription
#   TF_VAR_communication_enabled, TF_VAR_translator_enabled    which services
#   TF_VAR_email_domain, TF_VAR_email_sender_usernames          the e-mail setup
set -euo pipefail

enabled() { [[ "${1:-false}" == "true" || "${1:-false}" == "True" || "${1:-false}" == "TRUE" ]]; }

COMMUNICATION_ENABLED="${TF_VAR_communication_enabled:-false}"
TRANSLATOR_ENABLED="${TF_VAR_translator_enabled:-false}"
EMAIL_DOMAIN="${TF_VAR_email_domain:-}"
SENDERS_JSON="${TF_VAR_email_sender_usernames:-}"
SENDERS_JSON="${SENDERS_JSON:-{\}}"

if ! enabled "$COMMUNICATION_ENABLED" && ! enabled "$TRANSLATOR_ENABLED"; then
  echo "Neither the communication nor the translator service is enabled: nothing to adopt."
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
base="/subscriptions/${sub}/resourceGroups/${rg}/providers"
api="api-version=2023-04-01"

state="$(terraform state list 2>/dev/null || true)"
in_state() { grep -qxF "$1" <<<"$state"; }

exists() { az resource show --ids "$1" --query id -o tsv --only-show-errors >/dev/null 2>&1; }

adopt_communication_service=false
adopt_email_service=false
adopt_email_domain=false
adopt_domain_association=false
adopt_translator=false
adopt_email_senders='[]'
email_domain_verified=false

if enabled "$COMMUNICATION_ENABLED"; then
  cs_id="${base}/Microsoft.Communication/communicationServices/${prefix}-cs"
  ms_id="${base}/Microsoft.Communication/emailServices/${prefix}-ms"
  domain_name="${EMAIL_DOMAIN:-AzureManagedDomain}"
  domain_id="${ms_id}/domains/${domain_name}"
  M='module.communication[0]'

  if ! in_state "$M.azurerm_communication_service.main" && exists "$cs_id"; then adopt_communication_service=true; fi
  if ! in_state "$M.azurerm_email_communication_service.main" && exists "$ms_id"; then adopt_email_service=true; fi
  if ! in_state "$M.azurerm_email_communication_service_domain.main" && exists "$domain_id"; then adopt_email_domain=true; fi

  # An Azure managed domain is verified at once; a custom one when its DNS records
  # are (DMARC is not required). Azure refuses to link a domain that is not.
  if [[ -z "$EMAIL_DOMAIN" ]]; then
    email_domain_verified=true
  elif exists "$domain_id"; then
    verified="$(az rest --method get --url "https://management.azure.com${domain_id}?${api}" --query "properties.verificationStates" -o json --only-show-errors 2>/dev/null \
      | python3 -c 'import json,sys
s=json.load(sys.stdin)
print("true" if all(s.get(k,{}).get("status")=="Verified" for k in ("Domain","SPF","DKIM","DKIM2")) else "false")' 2>/dev/null || echo false)"
    email_domain_verified="$verified"
  fi

  if enabled "$email_domain_verified" && ! in_state "$M.azurerm_communication_service_email_domain_association.main[0]" && exists "$cs_id"; then
    linked="$(az rest --method get --url "https://management.azure.com${cs_id}?${api}" --query "properties.linkedDomains" -o tsv --only-show-errors 2>/dev/null || true)"
    if grep -qiF "$domain_id" <<<"$linked"; then adopt_domain_association=true; fi
  fi

  if [[ -n "$EMAIL_DOMAIN" ]] && exists "$domain_id"; then
    existing="$(az rest --method get --url "https://management.azure.com${domain_id}/senderUsernames?${api}" --query "value[].name" -o tsv --only-show-errors 2>/dev/null || true)"
    wanted="$(python3 -c 'import json,sys
print("\n".join(json.loads(sys.argv[1] or "{}").keys()))' "$SENDERS_JSON" 2>/dev/null || true)"
    picked=()
    while IFS= read -r user; do
      [[ -z "$user" ]] && continue
      if grep -qxF "$user" <<<"$existing" && ! in_state "$M.azurerm_email_communication_service_domain_sender_username.sender[\"$user\"]"; then
        picked+=("$user")
      fi
    done <<<"$wanted"
    if ((${#picked[@]})); then
      adopt_email_senders="$(printf '%s\n' "${picked[@]}" | python3 -c 'import json,sys; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))')"
    fi
  fi
fi

if enabled "$TRANSLATOR_ENABLED"; then
  tr_id="${base}/Microsoft.CognitiveServices/accounts/${prefix}-translator"
  desired_sku="${TF_VAR_translator_sku:-F0}"
  if exists "$tr_id"; then
    live_sku="$(az resource show --ids "$tr_id" --query sku.name -o tsv --only-show-errors)"
    # Azure upgrades F0 to S1 in place but refuses to go from S1 to F0 (blocked by policy): the
    # service has to be deleted and made again, which changes its key. The key reaches the
    # application at every deployment, and the service holds no data, so it is safe, but it is a
    # destroy and it needs the same explicit switch as any other.
    if [[ "$live_sku" == "S1" && "$desired_sku" == "F0" ]]; then
      if [[ "${ALLOW_OPTIONAL_SERVICE_DESTROY:-false}" == "true" ]]; then
        echo "The Translator service is on S1 and F0 is wanted: deleting it so that it is created again on F0."
        tr_location="$(az resource show --ids "$tr_id" --query location -o tsv --only-show-errors)"
        az cognitiveservices account delete -g "$rg" -n "${prefix}-translator" --subscription "$sub" --only-show-errors
        az cognitiveservices account purge -g "$rg" -n "${prefix}-translator" -l "$tr_location" --subscription "$sub" --only-show-errors
      else
        echo "ERROR: the Translator service ${prefix}-translator is on S1 and translator_sku is F0. Azure cannot change S1 to F0 in place." >&2
        echo "Set translator_sku to S1 to keep it, or set the repository variable ALLOW_OPTIONAL_SERVICE_DESTROY to true for one run to delete it and create it again on F0 (a new key; nothing else is lost)." >&2
        exit 1
      fi
    fi
  fi
  if ! in_state 'module.translator[0].azurerm_cognitive_account.main' && exists "$tr_id"; then adopt_translator=true; fi
fi

echo "Naming prefix: ${prefix} (resource group ${rg})"
echo "Adopt communication service: ${adopt_communication_service}"
echo "Adopt e-mail service:        ${adopt_email_service}"
echo "Adopt sender domain:         ${adopt_email_domain}"
echo "Adopt sender addresses:      ${adopt_email_senders}"
echo "Adopt domain association:    ${adopt_domain_association}"
echo "Domain verified:             ${email_domain_verified}"
echo "Adopt translator:            ${adopt_translator}"

if [[ -n "${GITHUB_ENV:-}" ]]; then
  {
    echo "TF_VAR_adopt_communication_service=${adopt_communication_service}"
    echo "TF_VAR_adopt_email_service=${adopt_email_service}"
    echo "TF_VAR_adopt_email_domain=${adopt_email_domain}"
    echo "TF_VAR_adopt_email_senders=${adopt_email_senders}"
    echo "TF_VAR_adopt_domain_association=${adopt_domain_association}"
    echo "TF_VAR_email_domain_verified=${email_domain_verified}"
    echo "TF_VAR_adopt_translator=${adopt_translator}"
  } >> "$GITHUB_ENV"
fi
