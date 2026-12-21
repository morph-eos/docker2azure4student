# Using docker2azure4student without cloning or forking it

You do not copy this repository. Your own **private** repository holds only what is yours (secrets, settings, two short workflow files) and **calls** the deploy and rollback workflows of this one, at a version you choose. A change to the template reaches you by changing that version, not by merging code.

```
your application repo ──pushes a bundle──▶ sync/<run>-<sha> branch of YOUR private repo
                                                   │ (push triggers YOUR caller workflow)
                                                   ▼
                       docker2azure4student/.github/workflows/deploy-from-sync.yml@v3   (this repository, public)
                          · checks out the Terraform and scripts of this repository at that version
                          · checks out your bundle from your sync/ branch
                          · signs in to Azure by OIDC as YOUR repository, applies, deploys the container
```

## What you need
- An Azure subscription (the Terraform targets Azure for Students) and rights to create an app registration with a federated credential.
- A **private** GitHub repository for the deployment (say `my-deploy`). GitHub Pro (free for students) gives you rulesets on private repositories; without it some of the protections below are not available.
- An application repository whose pipeline builds a bundle (`sync-bundle/` with a `Dockerfile` and `manifest.json`) and pushes it to a branch `sync/<run-id>-<short-sha>` of `my-deploy`. Preferably with a GitHub App's short-lived token, not a personal token ([AUTOMATION.md](AUTOMATION.md), workflow A).

## Set it up
1. **The two callers.** In `my-deploy`, copy [`examples/caller-deploy.yml`](examples/caller-deploy.yml) to `.github/workflows/deploy-from-sync.yml` and [`examples/caller-rollback.yml`](examples/caller-rollback.yml) to `.github/workflows/rollback.yml`. The part after `@` is the version of the template (below). Nothing else of this repository is needed in `my-deploy`.
2. **Azure.** Create the app registration of the deploy identity and give it a *federated credential* for your repository and the environment `production`: subject `repo:<owner>/my-deploy:environment:production` (check the exact subject of your account in a run's token; accounts with a customised subject differ). Grant it *Contributor* on the subscription, and see the README (*Authentication*) for the rest.
3. **Environment.** In `my-deploy`: Settings, Environments, create `production`.
4. **Variables** (Settings, Secrets and variables, Actions, Variables): `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`. Optional: `DEPLOY_PUSH_ACTOR` (the login of the bot that pushes the bundles, `<app-slug>[bot]`: a push to `sync/**` by anyone else does not deploy), `VM_HOST_KEY` (the VM's host key line from `ssh-keyscan -t ed25519 <ip>`, taken once from a trusted network: SSH then checks the VM against it), `AZURE_PLAN_CLIENT_ID`, `COMMUNICATION_ENABLED`, `COMMUNICATION_DATA_LOCATION`, `EMAIL_DOMAIN`, `EMAIL_SENDER_USERNAMES`, `TRANSLATOR_ENABLED`, `TRANSLATOR_SKU`, `TRANSLATOR_DAILY_CHARACTERS_ALERT`, `VM_CPU_ALERT_THRESHOLD_PERCENT` (average VM CPU over 30 minutes that fires the CPU alert, `80` by default, `0` turns it off), `WEB_ALLOWED_SOURCE_PREFIXES` (a JSON list of the source ranges allowed on the HTTP and HTTPS ports, `["*"]` for the whole internet by default; narrow it to a proxy's ranges only once the proxy serves the domain), `VM_METRICS_ROLES_ENABLED` (`true` gives the VM's managed identity read-only access to its own Azure Monitor metrics and costs, off by default; the deploy identity needs one more role first, see the README, *Read access for the application's own figures*), `MEMORY_ALERT_THRESHOLD_MB` (average available memory over 15 minutes below which the memory alert fires, `60` by default), `DB_LOG_CONNECTIONS` (`false` stops PostgreSQL from logging every connection, `true` by default), `ALLOW_OPTIONAL_SERVICE_DESTROY` (the optional e-mail and translation services, see the README, *Optional services*), `COMMUNICATION_SERVICE_ID` (the resource ID of the Azure Communication Services resource that sends your e-mail: its send and delivery-status logs then go to the Log Analytics workspace).
5. **Secrets** (same page, Secrets, **repository** secrets): `TFVARS_B64` (the whole `terraform.tfvars`, base64 on one line), `IMAGE_REGISTRY`, `IMAGE_NAME`, `REGISTRY_LOGIN_SERVER`, `CONTAINER_REGISTRY_USERNAME`, `CONTAINER_REGISTRY_PASSWORD`, `VM_SSH_USERNAME`, `VM_SSH_KEY`, and optionally `APP_ENV_VARS_B64`. What each one is: [AUTOMATION.md](AUTOMATION.md), *Required secrets*. On GHCR the runner can push with the workflow's own token instead of a stored one: the caller passes `PUSH_REGISTRY_USERNAME` and `PUSH_REGISTRY_PASSWORD` (see `examples/caller-deploy.yml`), and `CONTAINER_REGISTRY_*` then only has to read.
6. **First deploy.** Push a bundle branch from the application pipeline, or run the *Deploy from sync bundle* workflow by hand with the name of an existing `sync/...` branch. A rollback in *preview* mode (the `apply` switch off) is a safe first test of the credentials.

## Versions
The template is released with tags. `v3.0.0` is an immutable release; `v3` moves to the newest `v3.x.y` (compatible changes only); a commit SHA freezes the exact code. Put the one you want after `@` in both callers:

| After `@` | You get | Use it when |
|---|---|---|
| `v3` | every compatible update, at your next deploy | you trust the template's maintainer and want the fixes |
| `v3.0.0` | exactly that release | you want to read the changes before taking them |
| a full commit SHA | exactly that code, even if a tag is moved | the deployment is critical or audited |

To update: change the version in the two callers, in a pull request of one line, and read the release notes first. The terraform rollback takes its `git_ref` from the **template** (a tag or commit of this repository), so a rollback to "the infrastructure of v3.0.0" is a one-word input.

## How it works
- The called workflow runs **in your repository's context**: `vars`, the environment, the concurrency group and the OIDC subject are yours, so the Azure credential is bound to your repository, not to this one.
- The workflow needs the template's own Terraform and scripts, but the `github` context does not say which commit of this repository it was called at. It reads that from the claims of its OIDC token (`job_workflow_ref` and `job_workflow_sha`) and checks that exact commit out: you always run the Terraform that belongs to the workflow version you chose.
- Only the secrets you list in the caller reach the called workflow (the caller's environment secrets do not: tested). That is why the secrets are repository secrets, and why the caller lists them by name.
- The bundle is taken from the `sync/...` branch of your repository, the same branch that triggered the run. The workflow refuses a branch whose name is not `sync/<letters, digits, . _ ->`, deletes the bundle branch when it ends, and removes the temporary SSH rule even on failure.

## Security: what to set and what you trust
- **You trust the version of the template you call.** It runs with your Azure access. Take updates deliberately (a tag or a SHA), and treat this repository's `main` as the supply chain of your deployment. `main` here requires a pull request and passing checks, with no bypass.
- **Who can start a deployment** is decided in your repository: a ruleset on `refs/heads/sync/**` with *creation*, *update* and *non fast forward*, and your deploy bot as the only bypass actor; plus `DEPLOY_PUSH_ACTOR`. Without a ruleset (a free organization) the variable is the only guard, and anyone with write access can still change the caller workflow.
- **A ruleset on `main`** of your repository: pull request required, no bypass. There is little to review (two short files), but it keeps a stolen token from editing the callers.
- Repository secrets are readable by any workflow on any branch of your repository, so keep write access to it small. GitHub gives a *called* workflow no access to environment secrets.
- Third-party actions inside the template are pinned to commit SHAs; set *Require actions to be pinned* in your repository too.

## Upgrading
### From v3.0 to v3.1 (optional e-mail and translation services)
`v3.1.0` adds two services that are **off by default**, so a deployment that sets nothing sees no change. It needs **Terraform 1.7 or later** (the workflows use the latest). The workflows gain a step that detects existing optional services and a step that refuses a plan which destroys one.

To turn one on, set its repository variable (`COMMUNICATION_ENABLED` and the others of the README, *Optional services*) and **preview first**: run the *Rollback deployment* workflow with the target `terraform`, `git_ref` the new version and the `apply` switch off. For a service that already exists under the expected name the plan must show it **imported** (`will be imported`) and at most in-place updates of tags (and of the Translator tier), and nothing destroyed or replaced; a service that does not exist shows as created. If the plan shows a replacement, stop and compare the names, the domain and the data location with the existing resource: the workflows refuse such a plan anyway.

A deployment that already passes the e-mail connection string through its own `APP_ENV_VARS_B64` keeps working: with the communication service managed here the `ACS_CONNECTION_STRING` line is replaced by the managed value (the same service, so the same string), and the line of the base environment can be removed later. Going back to an older version while a service is managed is refused by the guard unless `ALLOW_OPTIONAL_SERVICE_DESTROY` is `true`.

### From v2 to v3 (`packages: write`)
`v3.0.0` makes the deploy job ask for `packages: write`, so that a `GITHUB_TOKEN` passed as `PUSH_REGISTRY_PASSWORD` can push to GHCR. A called workflow can never hold more than its caller grants: add `packages: write` to the `permissions` of the `deploy` job in your `deploy-from-sync.yml` (see `examples/caller-deploy.yml`), or the workflow fails to start. Nothing else changes; no Terraform change, nothing to apply.

### From v2.0 to v2.1 (log volume and e-mail logs)
`v2.1.0` changes only what monitoring does, no VM, database or network resource: the PostgreSQL diagnostic setting sends `PostgreSQLLogs` only (no session, table and transaction statistics, no copy of the platform metrics), a log alert watches the Log Analytics daily cap (80% reached), and the optional `COMMUNICATION_SERVICE_ID` repository variable routes the e-mail logs. Nothing else needs to change. The plan should show a diagnostic setting updated, one scheduled query rule created and, with the variable set, one diagnostic setting created.

### From v2.1.0 to v2.1.1
`v2.1.1` keeps only the 80% warning on the daily cap: the second log alert (cap reached) is removed, so a deployment on `v2.1.0` sees one scheduled query rule destroyed. Log alerts are billed per rule and the warning already arrives ahead of the cap.

### From v1 to v2 (Ubuntu 24.04 and azurerm 5)
`v2.0.0` moves the VM from Ubuntu 22.04 to **Ubuntu 24.04 LTS** (supported until 2029; 22.04's standard support ends in 2027) and the Terraform provider from azurerm 3 to **5**. That is why it is a major version: the next deploy **replaces the VM** (a new OS disk). Expect about 8 minutes without the site, and:
- the Let's Encrypt certificate is issued again by the app's entrypoint when the container starts (the DNS name must still point at the VM's static IP, which does not change);
- the VM's SSH host key changes: update `VM_HOST_KEY` if you pinned it;
- the database, the Key Vault, the storage account and the network are untouched; the VM's managed identity is new and its Key Vault access policy is recreated in the same run;
- the deploy workflow takes a **snapshot of the old OS disk** before applying (a notice with its name, and the command to delete it, appears in the run) so that you can recover anything from it. Delete it when you have verified the new VM; it costs a little every month.

Before taking it, run a **preview**: the rollback workflow with `target: terraform`, `git_ref: v2.0.0` and `apply` off prints the plan against your real state without changing anything. It must show the VM and its Key Vault access policy "must be replaced", and nothing else you do not expect. To stay on Ubuntu 22.04 for now set `vm_image` in your `terraform.tfvars` (the commented example in `terraform.tfvars.example`) or stay on `@v1`.

### Changing the operating system image later
`vm_image` is a variable (publisher, offer, sku, version). Changing it always replaces the VM, with the snapshot and the steps above; `version = "latest"` never replaces it by itself, so an existing VM is not touched when Canonical publishes a new build. For the in-place alternative (`do-release-upgrade` on the VM) you would also set `lifecycle { ignore_changes = [source_image_reference] }` on the VM, which this template does not do: a rebuilt VM is what the pipeline knows how to configure from nothing.

## Limits
- One production environment per repository; the callers use the environment named `production`.
- The Terraform plan of pull requests (`pr-validation.yml`) belongs to this repository's own checks; your repository has no Terraform, so there is nothing to plan there. The terraform rollback's preview mode shows a plan on demand.
- Workflow A (building and pushing the bundle) is yours; [AUTOMATION.md](AUTOMATION.md) describes what it has to produce.
