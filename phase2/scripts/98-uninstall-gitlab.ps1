# Removes GitLab, runners, operators and the GitLab machine pool. Deletes all GitLab data (PVCs).
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
$ErrorActionPreference = "Continue"
Write-Host "This deletes GitLab and ALL its data (repos, registry, database volumes)." -ForegroundColor Yellow
if ((Read-Host "Type DELETE-GITLAB to continue") -ne "DELETE-GITLAB") { throw "Cancelled." }
oc delete runners --all -n $RunnerNamespace --wait=true
oc delete namespace $RunnerNamespace --wait=false
oc delete gitlab gitlab -n $GitLabNamespace --wait=true --timeout=10m
oc delete pvc --all -n $GitLabNamespace
oc delete deployment gitlab-controller-manager -n $GitLabNamespace
oc delete namespace $GitLabNamespace --wait=false
oc delete rolebinding rosa-deployer-builder rosa-deployer-deployer rosa-deployer-image-puller -n $ProjectName
oc delete role gitlab-app-builder -n $ProjectName
if (Test-Path $BootstrapPath) { Remove-Item $BootstrapPath }
Write-Host "cert-manager is left installed (other workloads may use it)."
if ((Read-Host "Also delete machine pool '$GitLabMachinePoolName'? (y/N)") -eq 'y') { rosa delete machinepool --cluster $ClusterName $GitLabMachinePoolName --yes }
