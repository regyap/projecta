# cert-manager is a GitLab Operator prerequisite (it issues the operator's webhook certificate).
. "$PSScriptRoot\common.ps1"
Assert-OcLogin | Out-Null
$existing = Get-OcValue @('get', 'deployment', 'cert-manager-webhook', '-n', 'cert-manager', '-o', 'name')
if ($existing) {
    Write-Host "cert-manager is already installed."
} else {
    Install-OlmOperator -Package 'openshift-cert-manager-operator' -Namespace 'cert-manager-operator' -TargetNamespaces @('cert-manager-operator') | Out-Null
}
foreach ($d in @('cert-manager', 'cert-manager-cainjector', 'cert-manager-webhook')) {
    Wait-Until "deployment $d available" -TimeoutMinutes 10 -IntervalSeconds 10 -Condition {
        (Get-OcValue @('get', 'deployment', $d, '-n', 'cert-manager', '-o', 'jsonpath={.status.availableReplicas}')) -ge 1
    } | Out-Null
}
oc get pods -n cert-manager
