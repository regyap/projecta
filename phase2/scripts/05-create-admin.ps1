. "$PSScriptRoot\common.ps1"
Require-Command rosa
Invoke-CheckedNative rosa @('create', 'admin', '--cluster', $ClusterName)
Write-Host ""
Write-Host "Copy the 'oc login ...' command above and run it. A new admin can take 1-5 minutes to work;" -ForegroundColor Yellow
Write-Host "retry the login if it says 'Login failed (401 Unauthorized)'. Then run .\scripts\06-deploy-app.ps1" -ForegroundColor Yellow
