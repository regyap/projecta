param(
    # Optional: deploy a prebuilt image instead of building phase2/app on the cluster.
    [string]$Image
)
. "$PSScriptRoot\common.ps1"
Require-Command oc
# Every native call below is checked via $LASTEXITCODE; "Stop" would turn harmless oc stderr
# into terminating errors on Windows PowerShell 5.1.
$ErrorActionPreference = "Continue"
$ManifestPath = Join-Path $ProjectRoot "openshift"
$AppPath = Join-Path $ProjectRoot "app"

function Render-Manifest {
    param([string]$File, [string]$ImageRef = "")
    $text = Get-Content (Join-Path $ManifestPath $File) -Raw
    $text = $text -replace "__APPLICATION_NAME__", $ApplicationName
    if ($ImageRef) { $text = $text -replace "__APPLICATION_IMAGE__", $ImageRef }
    return $text
}
function Apply-Manifest {
    param([string]$File, [string]$ImageRef = "")
    Write-Host "--> oc apply $File"
    Render-Manifest $File $ImageRef | oc apply -n $ProjectName -f -
    if ($LASTEXITCODE -ne 0) { throw "oc apply failed for $File (exit $LASTEXITCODE)." }
}
function Invoke-Oc {
    param([string[]]$Arguments)
    & oc @Arguments
    if ($LASTEXITCODE -ne 0) { throw "'oc $($Arguments -join ' ')' failed (exit $LASTEXITCODE). Run .\scripts\08-diagnose.ps1" }
}

# 1. Logged in?
$me = & oc whoami 2>&1
if ($LASTEXITCODE -ne 0) { throw "Not logged in to OpenShift. Run the 'oc login ...' command printed by 05-create-admin.ps1 first." }
Write-Host "Logged in as $me to $(& oc whoami --show-server)"

# 2. Project (idempotent; avoids the PowerShell 5.1 stderr/ErrorActionPreference crash on re-runs)
$projects = @(& oc get projects -o name 2>$null)
if ($projects -contains "project.project.openshift.io/$ProjectName") {
    Write-Host "Project $ProjectName already exists"
} else {
    Invoke-Oc @('new-project', $ProjectName, '--display-name', 'GitLab platform dev')
}
Invoke-Oc @('project', $ProjectName)

# 3. Image: build phase2/app on the cluster unless a prebuilt image is given.
#    The old placeholder (origin-hello-openshift) is ignored because it is not the app.
if (-not $Image -and $ApplicationImage -and $ApplicationImage -notmatch 'origin-hello-openshift') { $Image = $ApplicationImage }
if ($Image) {
    $ImageRef = $Image
    Write-Host "Using prebuilt image $ImageRef"
} else {
    Apply-Manifest "imagestream.yaml"
    Apply-Manifest "buildconfig.yaml"
    Write-Host "--> Building $AppPath on the cluster (first build pulls UBI + pip packages, ~2-4 min)"
    Invoke-Oc @('start-build', $ApplicationName, "--from-dir=$AppPath", '--follow', '--wait', '-n', $ProjectName)
    $ImageRef = & oc get istag "${ApplicationName}:latest" -n $ProjectName -o 'jsonpath={.image.dockerImageReference}'
    if ($LASTEXITCODE -ne 0 -or -not $ImageRef) { throw "Build finished but image ${ApplicationName}:latest was not found." }
    Write-Host "Built image $ImageRef"
}

# 4. App manifests
Apply-Manifest "deployment.yaml" $ImageRef
foreach ($f in @("service.yaml", "route.yaml", "hpa.yaml", "networkpolicy.yaml")) { Apply-Manifest $f }

# 5. Wait for rollout
Invoke-Oc @('rollout', 'status', "deployment/$ApplicationName", '-n', $ProjectName, '--timeout=5m')
Invoke-Oc @('get', 'pods,svc,route', '-n', $ProjectName, '-l', "app=$ApplicationName", '-o', 'wide')
Invoke-Oc @('get', 'route', $ApplicationName, '-n', $ProjectName)
$HostName = & oc get route $ApplicationName -n $ProjectName -o 'jsonpath={.spec.host}'
Write-Host ""
Write-Host "Deployed. Open: https://$HostName" -ForegroundColor Green
Write-Host "Next: .\scripts\07-verify.ps1"
