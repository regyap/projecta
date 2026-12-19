# Read-only health check of GitLab, runners and the latest pipeline. Screenshot the output.
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
$ErrorActionPreference = "Continue"
function Section([string]$t) { Write-Host "`n===== $t =====" -ForegroundColor Cyan }
$failed = $false
Section "Operators"
oc get csv -n cert-manager-operator
oc get deployment gitlab-controller-manager -n $GitLabNamespace
oc get csv -n $RunnerNamespace
Section "GitLab instance"
oc get gitlab -n $GitLabNamespace
oc get pods -n $GitLabNamespace
oc get route -n $GitLabNamespace
oc get pvc -n $GitLabNamespace
$bad = @((Get-OcValue @('get', 'pods', '-n', $GitLabNamespace, '--no-headers')) -split "`n" | Where-Object { $_ -and $_ -notmatch 'Running|Completed' })
if ($bad.Count) { Write-Host "FAIL: pods not ready:`n$($bad -join "`n")" -ForegroundColor Red; $failed = $true }
Section "Runners"
oc get 'runners,pods' -n $RunnerNamespace
if (-not $GitLabHost) { $GitLabHost = "gitlab.$(Get-AppsDomain)" }
if (-not (Test-PublicTls "https://$GitLabHost/users/sign_in")) { Set-GitLabTlsBypass }
try {
    $p = @{ Uri = "https://$GitLabHost/users/sign_in"; UseBasicParsing = $true; TimeoutSec = 30 }
    if ($script:GitLabSkipTls -and $PSVersionTable.PSVersion.Major -ge 6) { $p.SkipCertificateCheck = $true }
    $code = (Invoke-WebRequest @p).StatusCode
    Write-Host "PASS https://$GitLabHost/users/sign_in -> $code" -ForegroundColor Green
} catch { Write-Host "FAIL https://$GitLabHost -> $($_.Exception.Message)" -ForegroundColor Red; $failed = $true }
if ($GitLabPat) {
    try {
        $runners = @(Invoke-GitLabApi -Path '/runners/all?type=instance_type&per_page=100')
        $runners | ForEach-Object { Write-Host ("  runner {0,-14} status={1}" -f $_.description, $_.status) }
        if (@($runners | Where-Object { $_.status -eq 'online' }).Count -lt 2) { Write-Host "FAIL: expected 2 online runners" -ForegroundColor Red; $failed = $true }
        Section "Latest pipeline"
        $encoded = [uri]::EscapeDataString("root/$GitLabProjectPath")
        $pipe = @(Invoke-GitLabApi -Path "/projects/$encoded/pipelines?per_page=1")[0]
        if ($pipe) {
            Write-Host "Pipeline #$($pipe.id) on $($pipe.ref): $($pipe.status)  $($pipe.web_url)"
            Invoke-GitLabApi -Path "/projects/$encoded/pipelines/$($pipe.id)/jobs?per_page=50" | ForEach-Object { Write-Host ("  {0,-8} {1,-14} {2}" -f $_.stage, $_.name, $_.status) }
        } else { Write-Host "No pipeline yet." }
    } catch { Write-Host "GitLab API check failed: $($_.Exception.Message)" -ForegroundColor Red; $failed = $true }
} else { Write-Host "No saved API token yet (run 15-bootstrap-gitlab.ps1) - skipping runner/pipeline checks." -ForegroundColor Yellow }
if ($failed) { Write-Host "`nGitLab verification FAILED - screenshot this output." -ForegroundColor Red; exit 1 }
Write-Host "`nGitLab verification PASSED: https://$GitLabHost" -ForegroundColor Green
