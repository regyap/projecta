# Adds a machine pool so GitLab fits next to the app (GitLab needs ~8 vCPU / 30 GiB). Billable.
. "$PSScriptRoot\common.ps1"
Require-Command rosa
Assert-OcLogin | Out-Null
$prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
$pools = & rosa list machinepools --cluster $ClusterName 2>&1 | Out-String
$ErrorActionPreference = $prev
Write-Host $pools
if ($pools -match "(?m)^\s*$([regex]::Escape($GitLabMachinePoolName))\s") {
    Write-Host "Machine pool '$GitLabMachinePoolName' already exists."
} else {
    Write-Host "Creating machine pool '$GitLabMachinePoolName': $GitLabMachinePoolReplicas x $GitLabMachinePoolInstanceType (billable)."
    $mpArgs = @('create', 'machinepool', '--cluster', $ClusterName, '--name', $GitLabMachinePoolName,
        '--replicas', "$GitLabMachinePoolReplicas", '--instance-type', $GitLabMachinePoolInstanceType)
    # HCP machine pools live in one private subnet.
    if ($PrivateSubnetId -and $PrivateSubnetId -notmatch 'REPLACE') { $mpArgs += @('--subnet', $PrivateSubnetId) }
    Invoke-CheckedNative rosa $mpArgs
}
$target = [int]$GitLabMachinePoolReplicas
Wait-Until "$target '$GitLabMachinePoolName' node(s) Ready" -TimeoutMinutes 25 -IntervalSeconds 30 -Condition {
    $ready = Get-OcValue @('get', 'nodes', '-l', "hypershift.openshift.io/nodePool=$ClusterName-$GitLabMachinePoolName",
        '-o', 'jsonpath={range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}')
    if (-not $ready) {
        # Fallback label used by ROSA classic / older HCP versions.
        $ready = Get-OcValue @('get', 'nodes', '-l', "node.kubernetes.io/instance-type=$GitLabMachinePoolInstanceType",
            '-o', 'jsonpath={range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}')
    }
    @($ready -split "`n" | Where-Object { $_ -eq 'True' }).Count -ge $target
} | Out-Null
oc get nodes -o wide
