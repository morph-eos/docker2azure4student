# Automation playbook: app repo ↔ infra repo

This guide explains how the private application repository and this public Terraform repository collaborate to deploy code to Azure without leaking proprietary sources. The flow relies on short-lived `sync/...` branches that carry application artifacts only for the duration of the deployment.

> **Setup:** you do not copy this repository. Your private repository holds the secrets and two caller workflows and calls the workflows below at a chosen version; see [USING.md](USING.md). "This repo" in this playbook means the template; "your repository" the private one that calls it.

## Roles & responsibilities

| Repository | Purpose | Key artifacts |
| --- | --- | --- |
| **Private application repo** | Builds and tests the app, produces a sanitized bundle (`sync-bundle/`) with compiled binaries, Dockerfile, and `manifest.json`, and pushes it to a temporary branch inside `docker2azure4student`. | Workflow **A** (maintained in the private repo). |
| **docker2azure4student** | Holds Terraform IaC, automation scripts, and the GitHub Action that provisions Azure resources and redeploys the VM using the received bundle. Cleans up the temporary branch afterwards. | Workflow **B** ([.github/workflows/deploy-from-sync.yml](.github/workflows/deploy-from-sync.yml)). |

Keep this repository public (or internal) to share Terraform modules, but run Workflow A from a private repo so application sources never leave your perimeter.

## Workflow A (private repo) – what to implement

1. Trigger on `push` to the protected branch (usually `main`) and optionally on `workflow_dispatch`.
2. Build/publish the application. The existing environment uses .NET, but the Terraform side is agnostic as long as you produce the right artifacts.
3. Create `sync-bundle/` with at least:
   - `Dockerfile` – Runtime-only Dockerfile that copies the published output into the base image expected by your app (e.g., `mcr.microsoft.com/dotnet/aspnet:8.0`).
   - `manifest.json` – Include `sourceRepo`, `commit`, `imageTag`, and any metadata you want surfaced later.
   - `publish/` (or equivalent) – The files copied by the Dockerfile.
4. Clone `docker2azure4student`, checkout `main`, create a new branch named `sync/<run-id>-<short-sha>`, copy `sync-bundle/` into the repo root, and push.
5. Optionally delete local bundle files to avoid lingering secrets.

> Suggested environment variables: `INFRA_REPO`, `INFRA_REPO_DEFAULT_BRANCH` and `SYNC_BRANCH_PREFIX`. For the push use the short-lived installation token of a GitHub App installed on the infra repository with `contents: write` only (`actions/create-github-app-token`), not a personal access token: it expires after an hour and is not tied to a person. Its login (`<app-slug>[bot]`) is the value of `DEPLOY_PUSH_ACTOR` in this repository.

## Workflow B (this repo) – deploy-from-sync.yml

### Triggers

The template's workflow is reusable (`workflow_call`); the triggers belong to the caller in your repository ([`examples/caller-deploy.yml`](examples/caller-deploy.yml)):

- `push` to any `sync/**` branch (originating from Workflow A).
- `workflow_dispatch` with a `sync_branch` input to redeploy a specific bundle.

### Required secrets

Repository secrets of **your** repository, listed by name in the caller (a called workflow receives only what the caller passes).

| Secret | Description |
| --- | --- |
| *Azure sign-in (variables, not secrets)* | `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`: `azure/login` uses OIDC with a federated credential, so no Azure secret is stored. `AZURE_PLAN_CLIENT_ID` (optional) is a read-only identity for the plan of pull requests; `DEPLOY_PUSH_ACTOR` and `VM_HOST_KEY` are described in the README. |
| `TFVARS_B64` | Base64 string (no newlines) of the **entire** `terraform.tfvars`. Every Terraform input—including SSH key, DB password, toggles—is read from this file. |
| `IMAGE_REGISTRY` / `IMAGE_NAME` | Registry namespace + repository used in the `docker build` step (for GHCR: `ghcr.io/<org>` and `<repo>`). |
| `REGISTRY_LOGIN_SERVER` | Host passed to `docker login` (e.g., `ghcr.io` or `<acr>.azurecr.io`). |
| `CONTAINER_REGISTRY_USERNAME` / `CONTAINER_REGISTRY_PASSWORD` | Credentials for the `docker login` on the VM (the password travels on stdin over SSH) and, unless `PUSH_REGISTRY_*` is passed, on the GitHub runner too. |
| `PUSH_REGISTRY_USERNAME` / `PUSH_REGISTRY_PASSWORD` | Optional. Credentials for the push on the runner only. For GHCR the caller can pass its own token (`${{ github.actor }}` and `${{ secrets.GITHUB_TOKEN }}`): the caller job needs `packages: write` (the template's job asks for it, so a caller that does not grant it fails to start), and the package must give the calling repository write access (package settings, Manage Actions access). `CONTAINER_REGISTRY_*` can then be a token that only reads (`read:packages` for GHCR). |
| `APP_ENV_VARS_B64` | Base64 string for the `.env` file copied to the VM (contains app runtime secrets). |
| `VM_SSH_USERNAME` | Linux username created on the VM (matches `var.vm_admin_username`). |
| `VM_SSH_KEY` | Private key able to log into the VM (the corresponding public key is stored in Terraform). |

### Creating TFVARS_B64 and APP_ENV_VARS_B64

```bash
# terraform.tfvars
base64 -w0 terraform.tfvars > TFVARS.b64

# application env file
base64 -w0 app.env > APP_ENV_VARS.b64
```

On macOS replace `-w0` with `| tr -d '\n'`. Paste the resulting strings into their respective secrets. Recreate them whenever the source files change.

### Job breakdown

1. **Resolve branch and checkout** – `sync-branch` step detects the branch to deploy (from the push ref or `workflow_dispatch` input) the workflow then checks out the template (Terraform and scripts, at the version it was called at) and your `sync/...` branch, and places `sync-bundle/` next to the Terraform.
2. **Restore configuration** – `terraform.tfvars` is reconstructed from `TFVARS_B64`. The remote-state settings are not a secret: the workflow derives the storage account from the subscription and passes them to `terraform init` as `-backend-config` arguments (see *Remote state* in the README).
2b. **Optional services** – when the e-mail or the translation service is enabled, `scripts/adopt-existing.sh` reads Azure and the state and sets the `adopt_*` variables so the plan imports what already exists; after the plan, a guard step refuses a plan that destroys or replaces an optional service (override: repository variable `ALLOW_OPTIONAL_SERVICE_DESTROY`). The managed connection string and key are appended to `app.env` like the database connection string.
3. **Terraform plan/apply** – `hashicorp/setup-terraform` installs Terraform, the workflow logs into Azure via `azure/login`, and `terraform apply -auto-approve` provisions/updates the stack. Before applying, the script `scripts/tfvars_meta.py` extracts metadata (subscription ID, environment name, flags) used to import existing resources when needed.
4. **Outputs + NSG window** – The pipeline reads `vm_public_ip` and `database_fqdn`. It temporarily adds an NSG rule (`gha-temp-<run-id>`) that allows SSH from the runner so Docker commands can be executed remotely; the rule is deleted at the end regardless of success.
5. **Build & push image** – The runner logs into the container registry (with `PUSH_REGISTRY_*` when the caller passes them, otherwise with `CONTAINER_REGISTRY_*`), builds `sync-bundle/Dockerfile`, tags the image as `${IMAGE_REGISTRY}/${IMAGE_NAME}:${imageTag}`, and pushes it.
6. **Prepare runtime secrets** – `APP_ENV_VARS_B64` is decoded into `app.env`. The workflow appends a `POSTGRES_CONNECTION_STRING` (built from Terraform outputs) so the container can reach the managed database.
7. **SSH deployment** – Using the provided private key, the workflow ensures Docker is installed on the VM, copies `app.env`, logs into the same registry from the VM (the password goes in on stdin, never on the command line), pulls the new image, and runs it as `${CONTAINER_SERVICE_NAME}` mapping ports `80->8080` and `443->8081`. `/etc/letsencrypt` is bind-mounted so certificates survive container restarts.
8. **Cleanup** – The temporary NSG rule is deleted even on failure. A dedicated `cleanup` job removes the `sync/...` branch via `actions/github-script` so bundles never linger in the public history.

### Runtime environment variables

Inside `deploy` job you can tune:

- `CONTAINER_SERVICE_NAME` (default `app-service`).
- `CONTAINER_HTTP_PORT` / `CONTAINER_INTERNAL_HTTP_PORT` (default `80/8080`).
- `CONTAINER_HTTPS_PORT` / `CONTAINER_INTERNAL_HTTPS_PORT` (default `443/8081`).

Modify them in the workflow file if your VM exposes different ports or if you run multiple containers side by side.

## TLS certificate renewal and expiry monitoring

The Let's Encrypt certificate lives in `/etc/letsencrypt` on the VM, bind-mounted into the container, so it survives every redeploy. Renewal does not depend on releases:

- **Renewal**: a supervisord program in the app image (`certbot-renew`) runs `certbot renew` every 12 hours. Certbot only renews when under 30 days remain and, after a renewal, runs `nginx -s reload`. There is **no downtime** and no container restart. Its output goes to the container logs, which the VM keeps in the persistent journal (`journalctl CONTAINER_NAME=app-service`).
- **Detection**: a scheduled GitHub workflow of your application's pipeline (the template does not ship it) runs every hour (GitHub schedules are best effort: runs can be delayed or skipped, so it catches an expiring certificate rather than guaranteeing outage detection time) and fails when `https://<DOMAIN>/landing` does not answer 200 or when the certificate has under 14 days left. A failed run sends GitHub's workflow-failure notification. Because renewal starts at 30 days, a failure at 14 days means renewal did not happen for two weeks. The check is a GitHub workflow and not an Azure availability test because standard web tests are billed per execution. Any equivalent works: a request to `https://<DOMAIN>/landing` and a look at the certificate's expiry date.
- **Verification without touching the live certificate**: run `certbot renew --dry-run` in the container (for example through `az vm run-command invoke` on the VM). It performs the full challenge against Let's Encrypt staging. Non-interactive runs wait a random delay of up to 8 minutes first.

## Branch hygiene & auditing

1. Workflow A always pushes bundles into `sync/<timestamp>-<short-sha>` built off the `main` branch of this repo. Terraform files remain untouched in the branch, so reviewers can inspect the diff confidently.
2. Workflow B deletes the branch in the `cleanup` job (`if: always()`). Even failed deployments remove the bundle so sensitive artifacts never linger.
3. Every bundle must include `manifest.json` with at least `imageTag` or the workflow falls back to the commit SHA as image tag. Keep `sourceRepo`, `commit`, and `runId` fields to trace deployments end-to-end.

## Recommended hardening

- Store secrets in a GitHub Environment (`production`, limited to `main` and `sync/**`), not in the repository; add required reviewers where the plan offers them, otherwise restrict who can create `sync/**` branches (README, *Settings of the private copy*).
- The remote state is shared with the CLI: run Terraform locally only against the same backend (README, *Remote state*), never with a local state next to CI's.
- Rotate registry credentials, the GitHub App key and app secrets regularly; Azure already uses OIDC with federated credentials.
- On GHCR, push with the workflow's own token (`PUSH_REGISTRY_*`, which needs `packages: write` in the caller) and give the VM a classic personal access token with only `read:packages` and an expiration. Fine-grained tokens and GitHub App tokens cannot access packages. The package must list the calling repository under *Manage Actions access* with the Write role.
- Add post-deploy smoke tests (curl health check, database migrations) before the workflow tears down the previous container.
- Monitor the Automation account runbooks (snapshot, cleanup, VM schedule, DB backup) through alerts so missed jobs are detected early.

Following this playbook keeps private code in its original repository, ensures Terraform stays the single source of truth, and automates VM deployments with minimal manual intervention.
