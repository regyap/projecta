# Read-only diagnostics. Screenshot or copy the whole output when something fails.
. "$PSScriptRoot\common.ps1"
Require-Command oc
$ErrorActionPreference = "Continue"
function Section([string]$t) { Write-Host "`n===== $t =====" -ForegroundColor Cyan }
Section "Login";             oc whoami; oc whoami --show-server
Section "Builds";            oc get builds -n $ProjectName
$lastBuild = oc get builds -n $ProjectName -o name --sort-by=.metadata.creationTimestamp 2>$null | Select-Object -Last 1
if ($lastBuild) { Section "Last build log (tail)"; oc logs $lastBuild -n $ProjectName --tail=40 }
Section "Pods";              oc get pods -n $ProjectName -o wide
Section "Deployment";        oc describe deployment $ApplicationName -n $ProjectName | Select-Object -Last 25
$pod = oc get pods -n $ProjectName -l "app=$ApplicationName" -o name 2>$null | Select-Object -First 1
if ($pod) {
    Section "Pod describe ($pod)"; oc describe $pod -n $ProjectName | Select-Object -Last 30
    Section "Pod logs";            oc logs $pod -n $ProjectName --tail=40
}
Section "Route / Service / Endpoints"
oc get 'route,svc,endpoints' -n $ProjectName
Section "NetworkPolicy";     oc get networkpolicy -n $ProjectName -o yaml | Select-String -Pattern 'name:|policy-group'
Section "Router namespace labels"; oc get namespace openshift-ingress --show-labels
Section "Recent events";     oc get events -n $ProjectName --sort-by=.lastTimestamp | Select-Object -Last 25
