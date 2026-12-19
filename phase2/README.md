# ROSA GitLab Platform — Phase 2

Phase 2 provisions a ROSA with Hosted Control Planes (HCP) cluster with the ROSA CLI, deploys the
sample application, then runs **GitLab on the same OpenShift cluster** (GitLab Operator + GitLab Runner
Operator) with a pipeline that builds and deploys the app in-cluster.

## Cost warning
ROSA creates billable AWS and Red Hat resources. GitLab adds a billable machine pool
(default 1 x m5.2xlarge). Delete what you created when the lab is finished.

## Run everything (PowerShell, from this folder)
```powershell
Copy-Item .\config\phase2.config.example.ps1 .\config\phase2.config.ps1   # first time only
notepad .\config\phase2.config.ps1
rosa login --use-auth-code

# A. Cluster (skip if it already exists)
.\scripts\00-preflight.ps1
.\scripts\01-create-account-roles.ps1
.\scripts\02-create-oidc-and-operator-roles.ps1
.\scripts\03-create-cluster.ps1
.\scripts\04-watch-cluster.ps1
.\scripts\05-create-admin.ps1          # then run the printed 'oc login ...' command

# B. Sample app
.\scripts\06-deploy-app.ps1            # builds app/ on the cluster, deploys, waits for rollout
.\scripts\07-verify.ps1                # replicas + HTTPS /readyz /healthz /

# C. GitLab on OpenShift
.\scripts\10-gitlab-capacity.ps1       # machine pool for GitLab (~10 min)
.\scripts\11-install-cert-manager.ps1  # GitLab Operator prerequisite
.\scripts\12-install-gitlab-operator.ps1
.\scripts\13-deploy-gitlab.ps1         # GitLab instance (~15-25 min); prints URL + root password
.\scripts\14-install-runner-operator.ps1
.\scripts\15-bootstrap-gitlab.ps1      # API token, runners, CI RBAC, project, first push
.\scripts\16-verify-gitlab.ps1

# If anything fails
.\scripts\08-diagnose.ps1              # app namespace
.\scripts\16-verify-gitlab.ps1         # GitLab namespace, runners, latest pipeline
```
Every script is safe to re-run.

## What the GitLab setup looks like
- **GitLab** (CE, lab sizing) in `gitlab-system`, served at `https://gitlab.<apps domain>` through
  OpenShift Routes using the router's wildcard certificate. Routes cannot carry SSH, so clone/push over HTTPS.
- **Runners** in `gitlab-runner`: `rosa-general` (untagged jobs: tests, source scan; no cluster rights) and
  `rosa-deploy` (protected default branch only; job pods run as `rosa-deployer`, which can start the app
  BuildConfig and patch only the named app objects — see `../gitlab/in-cluster-runner-rbac.yaml`).
- **Pipeline** (`.gitlab-ci.yml`): unit tests → Trivy source scan → OpenShift build → Trivy image scan →
  **manual** deploy of the exact built digest → HTTPS verify. Open *Pipelines*, click ▶ on `deploy`.

## Cleanup
```powershell
.\scripts\98-uninstall-gitlab.ps1      # GitLab, runners, data, optional machine pool
.\scripts\99-delete-cluster.ps1        # the whole cluster
```

Before creating the cluster, [apply and verify Phase 1 NAT egress](../terraform/README.md#rosa-network-egress), select a matched subnet pair, and run `scripts/00-preflight.ps1`.
