. "$PSScriptRoot\common.ps1"
Require-Command rosa
Require-Command aws
Require-ConfiguredValue "PublicSubnetId" $PublicSubnetId
Require-ConfiguredValue "PrivateSubnetId" $PrivateSubnetId
Require-ConfiguredValue "OidcConfigId" $OidcConfigId

$prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
& rosa describe cluster --cluster $ClusterName *> $null
$exists = ($LASTEXITCODE -eq 0); $ErrorActionPreference = $prev
if ($exists) { Write-Host "Cluster $ClusterName already exists."; rosa describe cluster --cluster $ClusterName; return }

# Pass the HCP account role ARNs explicitly so non-interactive mode never picks the wrong role set.
$AccountId = (& aws sts get-caller-identity --query Account --output text --region $AwsRegion).Trim()
if ($LASTEXITCODE -ne 0 -or -not $AccountId) { throw "Could not read the AWS account ID (aws sts get-caller-identity)." }
$rolePrefix = "arn:aws:iam::${AccountId}:role/$AccountRolesPrefix"
$createArgs = @('create', 'cluster', '--cluster-name', $ClusterName, '--region', $AwsRegion, '--sts', '--mode', 'auto', '--hosted-cp',
    '--role-arn', "$rolePrefix-HCP-ROSA-Installer-Role",
    '--support-role-arn', "$rolePrefix-HCP-ROSA-Support-Role",
    '--worker-iam-role', "$rolePrefix-HCP-ROSA-Worker-Role",
    '--operator-roles-prefix', $OperatorRolesPrefix, '--oidc-config-id', $OidcConfigId,
    '--subnet-ids', "$PublicSubnetId,$PrivateSubnetId", '--machine-cidr', $MachineCidr, '--yes')
if ($BillingAccountId) { $createArgs += @('--billing-account', $BillingAccountId) }

Write-Host "This creates a billable ROSA HCP cluster."
if ((Read-Host "Type CREATE to continue") -ne "CREATE") { throw "Cancelled." }
Invoke-CheckedNative rosa $createArgs
rosa describe cluster --cluster $ClusterName
