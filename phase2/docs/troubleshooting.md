# Troubleshooting

- Enable ROSA in the AWS ROSA console before creating a cluster.
- `rosa verify permissions` validates non-STS installations and is not an HCP/STS IAM readiness check. Verify the HCP account/operator roles and trust relationships during role setup.
- Authenticate with `rosa login --use-auth-code` before preflight; after creating the cluster admin, run the printed `oc login` command before deploying.
- For this Single-AZ example, the public and private subnets must belong to the same VPC and Availability Zone.
- The VPC CIDR must match `MachineCidr`.
- Phase 1 now supports NAT egress (`enable_nat_gateway = true`). Apply it with the original Terraform state, then run `scripts/00-preflight.ps1`. See [network setup](../../terraform/README.md#rosa-network-egress).
- A missing private default route is a configuration suspect, not proof of a live cluster failure. Inspect `rosa describe cluster --cluster rosa-gitlab-dev` and `rosa logs install --cluster rosa-gitlab-dev` before recreating anything.
- Preflight rejects failed native commands, mismatched subnet VPC/AZ, disabled VPC DNS, and missing/inactive NAT/IGW routes. All AWS queries use the configured region.
- Inspect actual routes with `aws ec2 describe-route-tables --region ap-southeast-1 --filters "Name=vpc-id,Values=<actual-vpc-id>"`. Account for any manually managed networking.
- Use `rosa describe cluster -c <name> --debug` for cluster creation failures.


## Application deploy (06/07)

- **Route shows "Application is not available"** but pods are Ready: the NetworkPolicy must select the router namespace with `policy-group.network.openshift.io/ingress: ""` (OVN-Kubernetes on ROSA). The legacy `network.openshift.io/policy-group: ingress` label does not match. Fixed in `openshift/networkpolicy.yaml`; re-run `06-deploy-app.ps1`.
- **06 crashed on re-run with a NativeCommandError** (Windows PowerShell 5.1): fixed; the script no longer redirects `oc` stderr under `ErrorActionPreference=Stop`.
- **Verify fails on `/` body**: the old config deployed the `origin-hello-openshift` placeholder instead of the app. 06 now ignores that placeholder and builds `app/` on the cluster.
- **Build fails pulling the base image or pip packages**: worker nodes need egress (NAT). Check `oc logs bc/webhook-dashboard -n gitlab-platform`.
- **ImagePullBackOff with a GitLab registry image**: create a pull Secret from a `read_registry` deploy token and run `oc secrets link default <secret> --for=pull -n gitlab-platform`.
- **07 TLS error on Windows PowerShell 5.1**: 07 now enables TLS 1.2 before calling the Route.
