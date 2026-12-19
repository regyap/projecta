# Installs the GitLab Runner Operator from OperatorHub into its own namespace.
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
Install-OlmOperator -Package 'gitlab-runner-operator' -Namespace $RunnerNamespace -TargetNamespaces @($RunnerNamespace) | Out-Null
oc get csv -n $RunnerNamespace
Write-Host "Next: .\scripts\15-bootstrap-gitlab.ps1"
