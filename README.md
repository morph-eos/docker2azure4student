# Terraform blueprint for the student-friendly Azure stack

> **You do not fork or clone this repository to use it.** Your own private repository calls its deploy and rollback workflows at a version you choose (`@v3`, a release tag, or a commit SHA) and holds only your secrets and settings. How: [USING.md](USING.md).

This repository contains modular Terraform that stands up a small Azure footprint tailored for Azure for Students subscriptions: one Linux VM that runs your containerized workload and a managed PostgreSQL Flexible Server, with an Azure Key Vault for application secrets, Application Insights / Log Analytics for observability, and automation to keep costs predictable. The accompanying GitHub Actions pipeline deploys it **secretlessly** (Azure login via OpenID Connect, no long-lived credentials) and the VM reads its runtime configuration from Key Vault using its own managed identity.

## Architecture overview

Everything lives in a single resource group whose name is derived from `environment_name` (normalized and truncated to 45 characters). The Terraform is split into reusable modules under [`modules/`](modules/):

| Module | Resources |
| --- | --- |
| **network** | /16 virtual network with one VM subnet, NSG (HTTP/HTTPS open to the internet unless `web_allowed_source_prefixes` narrows it, SSH limited to `allowed_admin_cidrs`), a static Standard-SKU public IP, and the VM NIC. |
| **compute** | Ubuntu 24.04 LTS VM (`vm_image`, changeable; see *Upgrading the VM's operating system* in [USING.md](USING.md)) with a 64 GB Premium SSD OS disk, SSH-key auth only, and a **system-assigned managed identity**. |
| **database** | PostgreSQL Flexible Server (Burstable B1ms, 32 GB, auto-grow off by default to stay in the free tier) and the default `postgres` database. The endpoint is public but **firewalled to the VM's static public IP only**. |
| **storage** | Optional Azure Storage Account for blobs (`blob_storage_enabled`), Standard LRS, TLS 1.2 only, public access disabled, with **blob versioning and 7-day soft delete** for recoverability. |
| **automation** | Azure Automation account + runbooks, created only when at least one automation feature is enabled (VM start/stop schedules, ad-hoc snapshots, snapshot cleanup, on-demand PostgreSQL backups). |
| **keyvault** | Azure Key Vault holding the application secrets (see *Secret management* below), with access policies for the pipeline (read/write) and the VM identity (read). |
| **monitoring** | Log Analytics workspace (with a daily ingestion cap to keep costs modest), workspace-based Application Insights, diagnostic settings that route the PostgreSQL server log and the Key Vault audit log to the workspace (plus, optionally, the e-mail logs of an Azure Communication Services resource), a log alert on the daily cap, and a free observability **workbook** (requests / exceptions / traces over KQL). |
| **communication** | Optional (`communication_enabled`): Azure Communication Services for e-mail. The communication service (`<prefix>-cs`), the e-mail service (`<prefix>-ms`), the sender domain (a custom domain, or an Azure managed one) with its sender addresses, and the link between the domain and the communication service. Its connection string goes to the application as `ACS_CONNECTION_STRING`. See *Optional services* below. |
| **translator** | Optional (`translator_enabled`): an Azure AI Translator service for text translation (`<prefix>-translator`), free tier by default. Its key and region go to the application as `TRANSLATOR_KEY` and `TRANSLATOR_REGION`. See *Optional services* below. |

The root module wires the modules together, owns the resource group, stores the Application Insights connection string in Key Vault, and exposes connection details (SSH command, VM IP, database FQDN/connection string, storage account name, Key Vault name) as outputs.

## Optional services

Two services are off by default and are switched on by a variable. When one is on, the template **creates it when it does not exist and adopts it when it does**: a resource that already exists in Azure under the expected name (made by hand, or by an earlier deployment) is imported into the state and then brought to the configuration, instead of being created a second time. Nothing is deleted to do it.

| Service | Variable | Names it expects | What the application gets |
| --- | --- | --- | --- |
| E-mail (Azure Communication Services) | `communication_enabled` (repository variable `COMMUNICATION_ENABLED`) | `<prefix>-cs` (communication service), `<prefix>-ms` (e-mail service), the domain `email_domain` or the Azure managed one | `ACS_CONNECTION_STRING`; also the Key Vault secret `communication-connection-string` |
| Text translation (Azure AI Translator) | `translator_enabled` (repository variable `TRANSLATOR_ENABLED`) | `<prefix>-translator` | `TRANSLATOR_KEY`, `TRANSLATOR_REGION`; also the Key Vault secret `translator-key` |

`<prefix>` is the `environment_name` in lower case, as for every other resource. The other settings are variables of the same kind: `communication_data_location`, `email_domain`, `email_sender_usernames`, `translator_sku` (`F0`, free, or `S1`, paid), `translator_daily_characters_alert`. In a deployment through the caller workflows they are repository variables (`COMMUNICATION_DATA_LOCATION`, `EMAIL_DOMAIN`, `EMAIL_SENDER_USERNAMES` as a JSON object `{"username": "Display name"}`, `TRANSLATOR_SKU`, `TRANSLATOR_DAILY_CHARACTERS_ALERT`), so no secret is involved.

**How the adoption works.** Before the plan, `scripts/adopt-existing.sh` reads Azure and the state: for every enabled service it finds which resources exist and are not tracked yet, and sets the `adopt_*` variables, which switch on the `import` blocks of `optional_services.tf`. It writes nothing. The import happens when the plan is applied, so a rollback *preview* or a plan that is never applied leaves the state as it was. Once a resource is tracked, the script no longer proposes it. What is then compared with the configuration is only what the template manages: the tags and, for the Translator, the pricing tier. An `F0` service is upgraded to `S1` in place when `translator_sku` is `S1`. Azure does not allow the other way (`S1` to `F0` is blocked by policy), so an existing `S1` service with `translator_sku = "F0"` stops the deployment with a clear message, unless `ALLOW_OPTIONAL_SERVICE_DESTROY` is `true` for that run: the script then deletes the service and the plan creates it again on `F0` (a new key, which reaches the application in the same deployment; the service holds no data). The data location of a communication or e-mail service is never changed after creation, whatever case Azure reports it in.

**A plan that destroys one of them is refused.** After the plan, the workflows stop if it would destroy or replace anything in the `communication` or `translator` modules: they hold the sender domain with its DNS verification, the connection string and the key. This also protects a rollback to an older template version that does not know these services. To do it on purpose, set the repository variable `ALLOW_OPTIONAL_SERVICE_DESTROY` to `true` for that run.

**The e-mail domain.** With `email_domain` empty an Azure managed domain is used: nothing to verify, e-mails are sent from an `azurecomm.net` address. With a custom domain the template creates it unverified and prints the DNS records (SPF, DKIM, domain ownership) in the `email_domain_verification_records` output; **add them at your domain provider by hand**. Azure refuses to link a domain that is not verified, so the link between the domain and the communication service is made by the first deployment after the records are verified (the script reads the verification state), and an already verified domain is linked at once. `email_sender_usernames` lists the sender addresses (`{"noreply" = "No reply"}`). Keep the display names equal to the existing ones when you adopt a domain: they are what recipients see.

**Costs and limits.** An `F0` Translator service has a monthly allowance of characters and refuses requests beyond it (it is never billed); `S1` is billed per character. The characters translated per day are charged to a metric alert (`translator_daily_characters_alert`, 0 turns it off), sent through the same action group as the other alerts. The alert looks at a day, not at the month. Azure allows **one free `F0` Translator service per subscription** (a second one is refused with `CanNotCreateMultipleFreeAccounts`), so a second environment in the same subscription must use `S1`. Terraform 1.7 or later is required (import blocks with `for_each`).

## Network security

- The VM exposes only HTTP/HTTPS publicly; behind a proxy or CDN, set `web_allowed_source_prefixes` (the repository variable `WEB_ALLOWED_SOURCE_PREFIXES`, a JSON list such as `["173.245.48.0/20", "103.21.244.0/22"]`) to the provider's ranges so that the VM answers only the proxy and the proxy cannot be bypassed. Set it only once the proxy is serving the domain: until then the VM would refuse every visitor. Certificate renewal over HTTP keeps working while the proxy forwards the validation request. SSH is restricted to `allowed_admin_cidrs` and the pipeline opens a temporary, run-scoped SSH rule that is always removed afterwards.
- **PostgreSQL** keeps a public endpoint but is firewalled to a **single IP — the VM's static public IP**. The default `vm_public_ip_static = true` guarantees that IP is stable across VM stop/start, so the allow-list rule stays valid. (A full private endpoint / VNet-integrated server is intentionally not used: on a Flexible Server the networking model is fixed at creation and switching it is a destructive, data-migrating operation.)

## Authentication (secretless / OIDC)

The pipeline authenticates to Azure through **workload identity federation (OpenID Connect)** — there is no Service Principal secret stored anywhere:

- `azure/login` exchanges a short-lived GitHub OIDC token for an Azure access token, using the `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, and `AZURE_SUBSCRIPTION_ID` **repository variables** (these are identifiers, not secrets).
- The deployment job runs in the `production` GitHub environment, so the OIDC token's subject matches a **federated credential** registered on the Azure app registration.

## Workflow supply chain

Every third-party GitHub Action in `.github/workflows/` is pinned to a full commit SHA, with the tag it corresponds to in a trailing comment. Dependabot (`.github/dependabot.yml`) opens a weekly grouped pull request that moves the SHAs forward, so the pins do not go stale. When adding an action, pin it the same way instead of using a tag.

## Secret management (Key Vault)

Application secrets live in Azure Key Vault rather than in the application repository:

- The pipeline assembles the full application environment (static base + the live database connection and, when enabled, the storage account credentials) and publishes it to Key Vault as the `app-env` secret. The static base is seeded once from `APP_ENV_VARS_B64` and thereafter stored as `app-env-base`.
- The database connection string and the storage account name/key are also stored as individual Key Vault secrets, and so are the optional communication connection string and Translator key (*Optional services*).
- At deploy time the **VM fetches `app-env` from Key Vault using its managed identity** (via the instance metadata service) and writes `app.env`; the container then starts with `--env-file`. No application secret is copied over SSH.

## Observability (Application Insights / Log Analytics)

Telemetry and resource logs land in a single Log Analytics workspace, with cost kept predictable by design:

- **Application Insights** is workspace-based; its connection string is stored in Key Vault (`appinsights-connection-string`) and injected into the application environment, so the app reports requests, dependencies, exceptions, and traces.
- **Diagnostic settings** forward the PostgreSQL server log (`PostgreSQLLogs`) and the Key Vault audit log into the same workspace. PostgreSQL's session, table and transaction statistics and a copy of its platform metrics are not sent: they cost volume against the daily cap and nothing reads them (the database alerts use the platform metrics directly).
- **E-mail logs** (optional): set `communication_service_id` to the resource ID of an Azure Communication Services resource and its send (`EmailSendMailOperational`) and delivery-status (`EmailStatusUpdateOperational`) logs are routed too, so you can see what happened to one message (accepted, delivered, bounced, with the SMTP code). In a deployment through the caller workflows, set the repository variable `COMMUNICATION_SERVICE_ID` instead of editing `terraform.tfvars`. The logs hold the recipients' addresses and are kept for `retention_days`: take that into account in your privacy notice. With `communication_enabled` the service is the one this template manages and the logs of it are routed without setting the ID.
- A free Application Insights **workbook** (`<prefix> observability`) charts requests, top exceptions, and recent traces with ready-made KQL queries.
- A **daily ingestion cap** keeps the bill modest: `log_max_total_gb` (default `3`) is enforced as `daily_quota_gb = log_max_total_gb / retention_days`, 0.1 GB a day with the defaults. Set it to `-1` to disable the cap. The cap limits what is **ingested per day**, not what is stored: Azure deletes data older than `retention_days` (30 by default; Application Insights tables keep 90 days) on its own, so a shorter retention frees no room under the cap. When the cap is reached, Azure stops collecting every billable table (application telemetry included) until the workspace's reset hour, which cannot be configured.
- A **log alert** watches the cap, through the same action group as below: a warning when the last 24 hours reach 80% of it, before Azure stops collecting. It exists only while the cap is on. A log alert rule is billed per rule by how often it is evaluated and 15 minutes is the cheapest tier, so it is evaluated hourly (about 0.50 US dollars a month at the time of writing; check the Azure price list). It notifies at most once a day: the window slides over 24 hours, so on a day near the threshold every evaluation would fire, and the rule mutes its actions for 24 hours after it fires.

- A **low-memory alert** fires when the VM's average available memory over 15 minutes drops below `memory_alert_threshold_mb` (default `60`, which only catches a machine already out of memory; in a deployment through the caller workflows, set the repository variable `MEMORY_ALERT_THRESHOLD_MB`). Choose the number from the metric `Available Memory Bytes` over a normal week (`az monitor metrics list`): a value between the usual low and the level at which the VM starts to swap hard fires on a real squeeze and stays quiet otherwise. It notifies, through an email-only action group, every Owner of the subscription (Azure resolves the addresses itself) plus the optional `alert_email`. Confirm the metric alert price in the Azure portal, and use the portal's "Test action group" button once after the first apply to check the mail arrives.

Further alerts, all through the same action group:

- **VM CPU**: the average above `vm_cpu_alert_threshold_percent` (default `80`) for 30 minutes; `0` turns it off. In a deployment through the caller workflows, set the repository variable `VM_CPU_ALERT_THRESHOLD_PERCENT`. Choose the number from what the VM does when nothing is wrong: the metric `Percentage CPU` over a normal week (`az monitor metrics list`) shows the baseline, and a threshold a few times above it also catches a load that builds up slowly, not only a machine that is already saturated. A metric alert rule on a platform metric is one monitored time series: confirm the price in the Azure portal.
- **Database**: storage above 85% and CPU above 90% for 30 minutes.
- **Log Analytics daily cap**: 80% of it reached in the last 24 hours (see above).
- **Automation jobs**: any runbook job `Failed` or `Suspended` (only when the Automation Account exists).
- **Site availability and TLS**: not an Azure resource. Standard web tests are billed per execution, which does not fit the student budget, so the check is a scheduled GitHub Actions workflow of your application's pipeline (see *TLS certificate renewal and expiry monitoring* in `AUTOMATION.md`).

The VM's disk usage has no host metric, so it is not alerted on.

### Read access for the application's own figures

With `vm_metrics_roles_enabled = true` (in a deployment through the caller workflows, the repository variable `VM_METRICS_ROLES_ENABLED` set to `true`) the VM's managed identity gets two read-only roles: **Monitoring Reader** on the resource group (the Azure Monitor metrics of the VM and the database) and **Cost Management Reader** on the subscription (costs). An application on the VM can then report on its own infrastructure with the identity's token, without a stored key. It is off by default.

Creating a role assignment is more than *Contributor* may do, so the deploy identity needs one more role before the switch is turned on. The narrow one is *Role Based Access Control Administrator* on the subscription with a condition that allows only these two roles (replace the placeholders):

```bash
az role assignment create --assignee <deploy-identity-client-id> \
  --role "Role Based Access Control Administrator" \
  --scope /subscriptions/<subscription-id> \
  --condition-version 2.0 \
  --condition "((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {43d0d8ad-25c7-4714-9337-8ba259a9fe05, 72fafb9e-0641-4937-9268-a91bfd8191a3})) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {43d0d8ad-25c7-4714-9337-8ba259a9fe05, 72fafb9e-0641-4937-9268-a91bfd8191a3}))"
```

The two GUIDs are the built-in definitions of Monitoring Reader and Cost Management Reader. Preview the change first with the rollback workflow (`target: terraform`, `apply` off): the plan shows two role assignments to add and nothing else. Turning the variable off again removes both.

If the two roles were already given by hand (`az role assignment create` for the VM identity), turning the variable on is still safe: the step *Detect existing VM roles* (`scripts/adopt-vm-roles.sh`) finds the existing assignments, and the plan imports them (`import` blocks) instead of creating them again. It only reads; the state is written by the apply, so a preview shows two imports and no change in Azure. While the variable stays off, Terraform ignores the roles.

### Keeping the workspace under the cap

On a small deployment most of the volume is the PostgreSQL server log. Azure turns on `log_connections` and `log_disconnections`, which write 3 to 4 lines per connection; most connections are Azure's own management and health sessions (user `azuresu`, thousands a day), not the application's. See what fills the workspace:

```kusto
Usage | where TimeGenerated > ago(30d) and IsBillable
| summarize GB = round(sum(Quantity) / 1024, 2) by DataType | order by GB desc
```

The template leaves those two server parameters as Azure sets them (`db_log_connections = true`), because they are also the trail of who connected to the database. If you do not need it, set `db_log_connections = false` (in a deployment through the caller workflows, the repository variable `DB_LOG_CONNECTIONS`): Terraform then sets both parameters to `off`, which removes most of the PostgreSQL log volume. They are dynamic, so the server is not restarted, and a failed sign-in is logged either way. Application Insights adds performance counters, which can be turned off in the application's telemetry configuration. Raising `log_max_total_gb` is the last resort: ingestion above the free allowance of the Log Analytics price list is billed.

### Host preparation and container logs

Before each container start, the deploy runs `scripts/vm-prepare-host.sh` on the VM. It is idempotent and:

- creates a 2 GiB swap file (`/swapfile`), registers it in `/etc/fstab` and sets `vm.swappiness=10`; free memory is printed before and after in the deploy log;
- enables persistent journald with `SystemMaxUse=300M`.

The container runs with `--log-driver journald`, so nginx, Next.js and Django output survives the `docker rm` of every deploy, with disk usage capped by journald. Read it on the VM with `journalctl CONTAINER_NAME=app-service --since "2 days ago"` (or `docker logs`).

Where to look first for slowness:

1. Log Analytics `AppRequests` (Django request durations and failures).
2. VM metrics in the portal: available memory, and swap usage via `free -m` on the VM.
3. Host and container logs through `journalctl` on the VM (nginx timings, 4xx/5xx, Next.js errors).

## Remote state

Terraform state is stored remotely in Azure Storage so that it survives ephemeral CI runners, is shared across machines, and is protected against concurrent writes (the `azurerm` backend takes a blob lease, which stops two `terraform apply` runs from corrupting the state at the same time).

The backend is **bootstrapped automatically by the pipeline** — no manual setup, no extra file or secret:

- `versions.tf` declares an empty `backend "azurerm" {}`; the concrete settings are injected at `init` time via `-backend-config`.
- On every run the workflow ensures the backing resources exist (create-if-missing, idempotent):
  - **Resource group** `tfstate-rg`
  - **Storage account** named `<environment_name><suffix>`, where the suffix is derived deterministically from the subscription ID (globally unique yet stable across runs)
  - **Container** `tfstate`, state stored under the key `docker2azure.tfstate`
- The state storage account has **blob versioning** and **soft delete** (7 days) enabled, so a bad apply can be recovered.

To work against the same remote state locally, initialise with the matching backend settings:

```bash
terraform init \
  -backend-config=resource_group_name=tfstate-rg \
  -backend-config=storage_account_name=<the-account-name> \
  -backend-config=container_name=tfstate \
  -backend-config=key=docker2azure.tfstate
```

## Automation toggles

| Feature | Variables | What it does |
| --- | --- | --- |
| VM daily schedule | `vm_schedule_enabled`, `vm_schedule_start_time`, `vm_schedule_stop_time`, `vm_schedule_timezone` | Automation runbooks + schedules that start/stop the VM daily to save credits. |
| Manual VM snapshot | `vm_snapshot_runbook_enabled` | Deploys the `*-snapshot` runbook for on-demand OS-disk snapshots. |
| Snapshot cleanup | `vm_snapshot_cleanup_enabled`, `vm_snapshot_retention_days`, `vm_snapshot_cleanup_time`, `vm_snapshot_cleanup_timezone` | Scheduled runbook that deletes snapshots older than the retention window. |
| PostgreSQL on-demand backup | `db_backup_enabled`, `db_backup_time`, `db_backup_timezone` | Runbook + schedule that calls the Flexible Server REST API for an extra daily backup. |

Set the boolean flags to `false` when you do not need a capability; Terraform skips the related Automation modules, runbooks, schedules, and job bindings.

## Prerequisites

You do **not** need Terraform or the Azure CLI installed to use this — the pipeline provisions the remote state, the infrastructure, and the application end to end. The only requirements are:

- An Azure subscription with the deployment identity configured (OIDC federated credentials) and the repository's deployment variables/secrets set.
- An SSH public key (ed25519 or RSA), which becomes the only authentication method for the VM.

Everything else (state bootstrap, resource creation, secret distribution, container deploy) happens automatically on each run.

## Running it locally (optional)

The pipeline already does all of this; you only need the steps below if you want to drive Terraform yourself. They require Terraform >= 1.5 and an `az login` session.

```bash
# 1) provide values
cp terraform.tfvars.example terraform.tfvars   # then edit: environment_name, location,
                                               # admin_ssh_public_key, db_admin_password, ...

# 2) initialise against the shared remote state (see "Remote state" above) and apply
terraform init \
  -backend-config=resource_group_name=tfstate-rg \
  -backend-config=storage_account_name=<the-account-name> \
  -backend-config=container_name=tfstate \
  -backend-config=key=docker2azure.tfstate
terraform plan
terraform apply
```

## Outputs and what to do with them

- `resource_group_name` – Scope Azure CLI commands after deployment.
- `vm_public_ip` / `ssh_connection_string` – Connect to the VM.
- `database_fqdn` / `database_connection_string` – Configure your application. The connection string uses TLS (`sslmode=require`).
- `storage_account_name` – Available only when `blob_storage_enabled = true`.
- `key_vault_name` – The Key Vault that holds the application secrets (including the Application Insights connection string).

## Operations

Almost everything is automatic or configuration-driven — there are no manual post-deploy steps:

- **VM scheduling, snapshot cleanup, and PostgreSQL backups** run on their own once enabled via the automation toggles above.
- **Changing the infrastructure** (firewall CIDRs, VM size, automation toggles) means editing the Terraform variables; the next deploy reconciles everything, including the matching database firewall rule.
- Operator-initiated actions are taking an **on-demand VM snapshot** via the `*-snapshot` runbook (when enabled) and triggering a **rollback** of the container or the infrastructure via the rollback workflow (see *Rollback* below).

## GitHub Actions integration

The `sync/...` branches used by deployment automation are temporary delivery branches, not feature branches. Before any important infrastructure change, update the affected README or `.md` files (Terraform variables, deployment flow, required secrets, operational runbooks).

### Pull request validation

Every pull request targeting `main` runs [`.github/workflows/pr-validation.yml`](.github/workflows/pr-validation.yml):

1. `terraform fmt -check` and `terraform validate` always run (no cloud credentials required).
2. When Azure access is configured, it also runs `terraform plan` against the live remote state.
3. The validation output (and the plan, when produced) is published as a build artifact.

### Security scanning

[`.github/workflows/security-scan.yml`](.github/workflows/security-scan.yml) runs Trivy on every push and pull request:

- **IaC misconfiguration scan** of the Terraform (fails the job on `CRITICAL`/`HIGH` findings; an accepted baseline is documented in [`.trivyignore`](.trivyignore)).
- **Secret scan** of the working tree.
- Results are also uploaded as SARIF to the GitHub *Security* tab where Advanced Security is available.

### Continuous deployment

[`.github/workflows/deploy-from-sync.yml`](.github/workflows/deploy-from-sync.yml) is a reusable workflow (`workflow_call`), called by a short caller in your private repository ([`examples/caller-deploy.yml`](examples/caller-deploy.yml)) when a short-lived `sync/...` branch arrives there, carrying a `sync-bundle/` directory with the application artifacts and Dockerfile. It runs in the context of your repository and checks out this repository's Terraform at the version you called. The job:

1. Logs in to Azure via **OIDC** and ensures the remote state backend exists.
2. On a brand-new environment, adopts any pre-existing Azure resources into state; on a populated state this step is skipped.
3. Runs `terraform plan -out=tfplan`, publishes the plan as an artifact, and applies **exactly that plan**.
4. Builds and pushes the container image, publishes the assembled `app-env` to Key Vault, and has the VM load it via its managed identity.
5. Redeploys the container over SSH and always deletes the temporary NSG rule and the `sync/...` branch when it finishes.
6. Records two pointers in Key Vault — `app-image-current` and `app-image-previous` — so a rollback always knows the last known-good image (see *Rollback* below).

The job's `concurrency.group` is fixed per target environment (`deploy-<repo>-production`), not per sync branch — two deploys dispatched close together queue instead of racing each other's Terraform apply and SSH-based container steps against the same VM.

### Rollback

[`.github/workflows/rollback.yml`](.github/workflows/rollback.yml) is a reusable workflow called from a manual (`workflow_dispatch`) caller in your repository ([`examples/caller-rollback.yml`](examples/caller-rollback.yml)) for incident response. It has a `target` (either `container` or `terraform`) and an `apply` switch so you can **preview first and apply only after review**:

- **Container** — redeploys a previous, immutable image tag on the VM. The container registry already stores every image; by default the rollback uses `app-image-previous` from Key Vault (the last known-good tag), or you can pass an explicit `image_tag`. If you prune old images from the registry, keep the tags held by `app-image-current` and `app-image-previous` (and, on GHCR, the untagged child manifests that those tags point to, which the registry lists as versions without a tag). The application configuration on the VM is left untouched — only the image is swapped. Each deploy removes the images on the VM that no container uses before pulling the new one, so the VM holds the running image and the one before it; older ones are pulled again from the registry.
- **Terraform** — re-applies the infrastructure code from a known-good `git_ref` of this template (SHA, tag or branch) against the live remote state. A saved plan is deliberately **not** used for rollback because it goes stale as soon as the state changes; the canonical, reproducible description of the infrastructure is the git commit, and the state account's versioning + soft delete are the safety net.

Refer to `AUTOMATION.md` for the full automation playbook, including required secrets/variables and how the application and infrastructure repositories coordinate.

## Repository layout

```text
.
├── main.tf                # Root module: resource group + module wiring + Key Vault secrets
├── variables.tf           # Input variables with defaults and docs
├── locals.tf              # Naming helpers
├── roles.tf               # Optional read-only roles of the VM identity (vm_metrics_roles_enabled)
├── outputs.tf             # Connection details for operators and CI
├── moved.tf               # State `moved` blocks mapping resources to their module addresses
├── providers.tf / versions.tf  # Providers + remote azurerm backend declaration
├── modules/               # network, compute, database, automation, storage, keyvault, monitoring
├── .github/workflows/     # pr-validation.yml, security-scan.yml (own checks); deploy-from-sync.yml, rollback.yml (reusable, called by your repository)
├── examples/              # the two caller workflows to copy into your private repository
├── scripts/tfvars_meta.py # Utility used by CI to read tfvars metadata
├── scripts/adopt-vm-roles.sh # Finds VM roles that exist in Azure but not in the state, so the plan imports them
├── scripts/vm-prepare-host.sh # Idempotent VM prep: swap file, persistent journald
├── .trivyignore           # Accepted security-scan baseline
├── terraform.tfvars.example
├── README.md
├── USING.md               # how to use it without cloning or forking
└── AUTOMATION.md
```

## Settings of your private repository that matter

The workflows assume these; the template cannot set them for you. The full list, with the reasons, is in [USING.md](USING.md) (*Set it up* and *Security*).

- **Ruleset on `main`**: pull request required, no bypass actor. (A private repository needs GitHub Pro for rulesets; an organization on the free plan has none, and the points below that depend on one are then the open risk.)
- **Who may create `sync/**` branches**: a second ruleset on `refs/heads/sync/**` with the rules *creation*, *update* and *non fast forward*, and the deploy bot (its GitHub App) as the only bypass actor. Together with the repository variable `DEPLOY_PUSH_ACTOR` (the bot's login, `<app-slug>[bot]`: a push to `sync/**` by anyone else does not deploy) this decides who can start a deployment by push. Required reviewers on the environment would do it with a click, but GitHub offers them on private repositories only on paid team plans.
- **Environment `production`**: it carries the OIDC subject; the deployment secrets are **repository** secrets listed by name in the caller, because a called workflow sees no environment secrets.
- **Azure**: the federated credential of the deploy identity is bound to the environment (`...:environment:production`) of your repository.
- **SSH**: set the repository variable `VM_HOST_KEY` to the VM's host key line (`ssh-keyscan -t ed25519 <ip>` from a trusted network, once); the workflows then check the VM against it. Update it when the VM is recreated.
- **Dependabot** runs in this public repository only; your repository has no code to update. The version of the template you call is changed by hand.
