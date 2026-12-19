. "$PSScriptRoot\common.ps1"
Require-Command oc
$ErrorActionPreference = "Continue"
# Windows PowerShell 5.1 defaults to old TLS versions; the ROSA router needs TLS 1.2+.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

Write-Host "===== Cluster =====" -ForegroundColor Cyan
if (Get-Command rosa -ErrorAction SilentlyContinue) { rosa describe cluster --cluster $ClusterName }
oc get nodes -o wide
Write-Host "===== Workload in $ProjectName =====" -ForegroundColor Cyan
oc get all -n $ProjectName
oc get 'hpa,networkpolicy' -n $ProjectName

$failed = $false
$ready = & oc get deployment $ApplicationName -n $ProjectName -o 'jsonpath={.status.readyReplicas}/{.spec.replicas}'
Write-Host "Ready replicas: $ready"
if ($LASTEXITCODE -ne 0 -or $ready -notmatch '^(\d+)/\1$') { Write-Host "FAIL: deployment not fully ready" -ForegroundColor Red; $failed = $true }

$HostName = & oc get route $ApplicationName -n $ProjectName -o 'jsonpath={.spec.host}'
if (-not $HostName) { throw "Route $ApplicationName not found." }
$Url = "https://$HostName"
Write-Host "===== HTTP checks against $Url =====" -ForegroundColor Cyan
foreach ($path in @('/readyz', '/healthz', '/')) {
    try {
        $r = Invoke-RestMethod -Uri "$Url$path" -TimeoutSec 20 -UseBasicParsing
        Write-Host "PASS $path -> $($r | ConvertTo-Json -Compress)" -ForegroundColor Green
        if ($path -eq '/' -and $r.message -ne 'ROSA Phase 2 application is running') { Write-Host "FAIL: unexpected body" -ForegroundColor Red; $failed = $true }
    } catch {
        Write-Host "FAIL $path -> $($_.Exception.Message)" -ForegroundColor Red; $failed = $true
    }
}
if ($failed) { Write-Host "Verification FAILED. Run .\scripts\08-diagnose.ps1 and screenshot the output." -ForegroundColor Red; exit 1 }
Write-Host "Verification PASSED. Open $Url in a browser for the screenshot." -ForegroundColor Green
