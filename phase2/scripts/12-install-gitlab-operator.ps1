# Installs the GitLab Operator from its release manifest (GitLab's documented OpenShift method).
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
if (-not (Get-OcValue @('get', 'deployment', 'cert-manager-webhook', '-n', 'cert-manager', '-o', 'name'))) { throw "cert-manager is missing. Run .\scripts\11-install-cert-manager.ps1 first." }

$ocpVersion = Get-OcValue @('get', 'clusterversion', 'version', '-o', 'jsonpath={.status.desired.version}')
Write-Host "OpenShift version: $ocpVersion"

$operatorVersion = $GitLabOperatorVersion
if (-not $operatorVersion) {
    $releases = Invoke-RestMethod -Uri 'https://gitlab.com/api/v4/projects/18899486/releases?per_page=10' -UseBasicParsing -TimeoutSec 60
    $latest = @($releases | Where-Object { -not $_.upcoming_release }) | Select-Object -First 1
    if (-not $latest) { throw "Could not find a GitLab Operator release. Set `$GitLabOperatorVersion in the config." }
    $operatorVersion = $latest.tag_name
}
$operatorVersion = $operatorVersion.TrimStart('v')
Write-Host "GitLab Operator version: $operatorVersion (check it lists OpenShift $ocpVersion as supported in the operator docs)"

Ensure-Namespace $GitLabNamespace
$manifestUrl = "https://gitlab.com/api/v4/projects/18899486/packages/generic/gitlab-operator/$operatorVersion/gitlab-operator-openshift-$operatorVersion.yaml"
$manifest = (Invoke-WebRequest -Uri $manifestUrl -UseBasicParsing -TimeoutSec 120).Content
if ($manifest -is [byte[]]) { $manifest = [Text.Encoding]::UTF8.GetString($manifest) }
if ($GitLabNamespace -ne 'gitlab-system') { $manifest = $manifest -replace 'namespace: gitlab-system', "namespace: $GitLabNamespace" }
Write-Host "--> oc apply $manifestUrl"
$manifest | oc apply -f -
if ($LASTEXITCODE -ne 0) { throw "Applying the GitLab Operator manifest failed." }

Wait-Until "GitLab Operator controller available" -TimeoutMinutes 10 -IntervalSeconds 10 -Condition {
    (Get-OcValue @('get', 'deployment', 'gitlab-controller-manager', '-n', $GitLabNamespace, '-o', 'jsonpath={.status.availableReplicas}')) -ge 1
} | Out-Null

# Remember the versions for 13-deploy-gitlab.ps1.
$chart = $GitLabChartVersion
if (-not $chart) {
    $chartList = (Invoke-WebRequest -Uri "https://gitlab.com/gitlab-org/cloud-native/gitlab-operator/-/raw/$operatorVersion/CHART_VERSIONS" -UseBasicParsing -TimeoutSec 60).Content
    if ($chartList -is [byte[]]) { $chartList = [Text.Encoding]::UTF8.GetString($chartList) }
    $chart = @($chartList -split "`r?`n" | Where-Object { $_ -match '^\d+\.\d+\.\d+$' } | Sort-Object { [version]$_ } -Descending)[0]
    if (-not $chart) { throw "Could not read CHART_VERSIONS for operator $operatorVersion. Set `$GitLabChartVersion in the config." }
}
Write-Host "GitLab chart version: $chart"
$lines = @("`$GitLabOperatorVersionUsed = `"$operatorVersion`"", "`$GitLabChartVersionUsed = `"$chart`"")
if (Test-Path $BootstrapPath) { $keep = Get-Content $BootstrapPath | Where-Object { $_ -notmatch '^\$GitLab(Operator|Chart)VersionUsed' }; $lines = @($keep) + $lines }
Set-Content -Path $BootstrapPath -Value $lines
oc get pods -n $GitLabNamespace
