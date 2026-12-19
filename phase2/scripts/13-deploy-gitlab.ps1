# Creates the GitLab instance (GitLab CR) and waits until the web UI answers over HTTPS.
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
$chart = $GitLabChartVersion
if (-not $chart) { $chart = $GitLabChartVersionUsed }
if (-not $chart) { throw "Chart version unknown. Run .\scripts\12-install-gitlab-operator.ps1 first (or set `$GitLabChartVersion)." }
$domain = Get-AppsDomain
$gitlabHost = "gitlab.$domain"
Write-Host "Deploying GitLab chart $chart at https://$gitlabHost"

Apply-Template (Join-Path $ProjectRoot 'openshift\gitlab\gitlab.yaml') @{ CHART_VERSION = $chart; APPS_DOMAIN = $domain; ADMIN_EMAIL = $GitLabAdminEmail } -Namespace $GitLabNamespace

Write-Host "First install pulls ~15 images and creates volumes; 10-25 minutes is normal."
Wait-Until "GitLab web service available" -TimeoutMinutes 40 -IntervalSeconds 30 -Condition {
    $phase = Get-OcValue @('get', 'gitlab', 'gitlab', '-n', $GitLabNamespace, '-o', 'jsonpath={.status.phase}')
    $web = Get-OcValue @('get', 'deployment', 'gitlab-webservice-default', '-n', $GitLabNamespace, '-o', 'jsonpath={.status.availableReplicas}')
    $notReady = @((Get-OcValue @('get', 'pods', '-n', $GitLabNamespace, '--no-headers')) -split "`n" | Where-Object { $_ -and $_ -notmatch 'Running|Completed' }).Count
    Write-Host ("  {0:HH:mm:ss} GitLab phase='{1}' webservice={2} pods-not-ready={3}" -f (Get-Date), $phase, $web, $notReady)
    ($web -ge 1)
} | Out-Null

$routeHost = Get-OcValue @('get', 'route', '-n', $GitLabNamespace, '-o', "jsonpath={.items[?(@.spec.host==`"$gitlabHost`")].spec.host}")
if (-not $routeHost) { Write-Host "WARNING: no Route for $gitlabHost yet; the router may still be converting the Ingress." -ForegroundColor Yellow }

Wait-Until "https://$gitlabHost/users/sign_in to return 200" -TimeoutMinutes 15 -IntervalSeconds 20 -Condition {
    try {
        $p = @{ Uri = "https://$gitlabHost/users/sign_in"; UseBasicParsing = $true; TimeoutSec = 30 }
        if ($script:GitLabSkipTls -and $PSVersionTable.PSVersion.Major -ge 6) { $p.SkipCertificateCheck = $true }
        (Invoke-WebRequest @p).StatusCode -eq 200
    } catch {
        if (-not $script:GitLabSkipTls -and $_.Exception.ToString() -match 'trust|SSL|TLS|certificate') {
            Write-Host "  Router certificate is not publicly trusted; continuing with the cluster CA (runners get it in step 15)." -ForegroundColor Yellow
            Set-GitLabTlsBypass
        }
        $false
    }
} | Out-Null

$pw64 = Get-OcValue @('get', 'secret', 'gitlab-gitlab-initial-root-password', '-n', $GitLabNamespace, '-o', 'jsonpath={.data.password}')
$pw = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($pw64))
oc get 'gitlab,route' -n $GitLabNamespace
Write-Host ""
Write-Host "GitLab is up: https://$gitlabHost" -ForegroundColor Green
Write-Host "Username: root"
Write-Host "Password: $pw"
Write-Host "(Stored in secret gitlab-gitlab-initial-root-password in $GitLabNamespace. Change it after first login.)"
Write-Host "Next: .\scripts\14-install-runner-operator.ps1"
