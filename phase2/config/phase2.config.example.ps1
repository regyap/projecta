$AwsRegion = "ap-southeast-1"
$ClusterName = "rosa-gitlab-dev"
$MachineCidr = "10.40.0.0/16"
$PublicSubnetId = "subnet-REPLACE_PUBLIC"
$PrivateSubnetId = "subnet-REPLACE_PRIVATE"
$AccountRolesPrefix = "ManagedOpenShift"
$OperatorRolesPrefix = "rosa-gitlab-dev"
$OidcConfigId = "REPLACE_OIDC_CONFIG_ID"
# Optional: AWS account linked to ROSA for billing (only needed if rosa asks for it).
$BillingAccountId = ""
$AdminUser = "cluster-admin"
# Leave blank to build phase2/app on the cluster (recommended). Set a registry image to skip the build.
$ApplicationImage = ""
$ProjectName = "gitlab-platform"
$ApplicationName = "webhook-dashboard"

# --- GitLab on OpenShift (scripts 10-16) ---
$GitLabNamespace = "gitlab-system"
$RunnerNamespace = "gitlab-runner"
# GitLab needs roughly 8 vCPU / 30 GiB on top of the default workers. This adds a billable machine pool.
$GitLabMachinePoolName = "gitlab"
$GitLabMachinePoolInstanceType = "m5.2xlarge"
$GitLabMachinePoolReplicas = 1
# Used for the cert-manager Issuer the operator creates (not for real certificates; Routes use the router cert).
$GitLabAdminEmail = "admin@example.com"
# Leave blank to use the newest GitLab Operator release and its newest supported chart.
$GitLabOperatorVersion = ""
$GitLabChartVersion = ""
$GitLabProjectPath = "projecta"
