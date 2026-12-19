$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$RepoRoot = Split-Path -Parent $ProjectRoot
$ConfigPath = Join-Path $ProjectRoot "config\phase2.config.ps1"
if (-not (Test-Path $ConfigPath)) { throw "Missing $ConfigPath. Copy phase2.config.example.ps1 to phase2.config.ps1 and edit it." }
. $ConfigPath

# Defaults for settings added after the first config was written (older configs keep working).
if (-not $ProjectName)                    { $ProjectName = "gitlab-platform" }
if (-not $ApplicationName)                { $ApplicationName = "webhook-dashboard" }
if (-not $GitLabNamespace)                { $GitLabNamespace = "gitlab-system" }
if (-not $RunnerNamespace)                { $RunnerNamespace = "gitlab-runner" }
if (-not $GitLabMachinePoolName)          { $GitLabMachinePoolName = "gitlab" }
if (-not $GitLabMachinePoolInstanceType)  { $GitLabMachinePoolInstanceType = "m5.2xlarge" }
if (-not $GitLabMachinePoolReplicas)      { $GitLabMachinePoolReplicas = 1 }
if (-not $GitLabAdminEmail)               { $GitLabAdminEmail = "admin@example.com" }
if (-not $GitLabProjectPath)              { $GitLabProjectPath = "projecta" }

# Windows PowerShell 5.1 defaults to TLS 1.0/1.1; GitLab, ROSA routes and gitlab.com need TLS 1.2+.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$BootstrapPath = Join-Path $ProjectRoot "config\gitlab-bootstrap.local.ps1"
if (Test-Path $BootstrapPath) { . $BootstrapPath }

function Require-Command { param([string]$Name); if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) { throw "Required command '$Name' is not installed or not in PATH." } }
function Require-ConfiguredValue { param([string]$Name,[string]$Value); if ([string]::IsNullOrWhiteSpace($Value) -or $Value -match "REPLACE") { throw "Set '$Name' in config\phase2.config.ps1." } }
function Invoke-CheckedNative {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "'$Command $($Arguments -join ' ')' failed with exit code $LASTEXITCODE."
    }
}
function Invoke-Oc {
    param([string[]]$Arguments)
    & oc @Arguments
    if ($LASTEXITCODE -ne 0) { throw "'oc $($Arguments -join ' ')' failed (exit $LASTEXITCODE)." }
}
# Returns trimmed stdout of an oc call, or $null when it fails (never throws).
function Get-OcValue {
    param([string[]]$Arguments)
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    try { $out = & oc @Arguments 2>$null } finally { $ErrorActionPreference = $prev }
    if ($LASTEXITCODE -ne 0) { return $null }
    return (($out | Out-String).Trim())
}
function Test-OcObject { param([string[]]$Arguments); return ($null -ne (Get-OcValue (@('get') + $Arguments + @('-o', 'name')))) }

# Renders a YAML template: replaces each __KEY__ with its value, then pipes to oc apply.
function Apply-Template {
    param([string]$Path, [hashtable]$Values = @{}, [string]$Namespace = "")
    $text = Get-Content $Path -Raw
    foreach ($k in $Values.Keys) { $text = $text.Replace("__${k}__", [string]$Values[$k]) }
    if ($text -match '__[A-Z_]+__') { throw "Unreplaced placeholder $($Matches[0]) in $Path" }
    Write-Host "--> oc apply $(Split-Path $Path -Leaf)"
    if ($Namespace) { $text | oc apply -n $Namespace -f - } else { $text | oc apply -f - }
    if ($LASTEXITCODE -ne 0) { throw "oc apply failed for $Path (exit $LASTEXITCODE)." }
}

function Wait-Until {
    param([string]$Description, [scriptblock]$Condition, [int]$TimeoutMinutes = 15, [int]$IntervalSeconds = 15)
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    Write-Host "Waiting for $Description (up to $TimeoutMinutes min)..."
    while ((Get-Date) -lt $deadline) {
        $result = & $Condition
        if ($result) { Write-Host "  OK: $Description" -ForegroundColor Green; return $result }
        Start-Sleep -Seconds $IntervalSeconds
    }
    throw "Timed out waiting for $Description. Run .\scripts\08-diagnose.ps1 or .\scripts\16-verify-gitlab.ps1."
}

function Assert-OcLogin {
    Require-Command oc
    $me = Get-OcValue @('whoami')
    if (-not $me) { throw "Not logged in to OpenShift. Run the 'oc login ...' command printed by 05-create-admin.ps1 first." }
    Write-Host "Logged in as $me to $(Get-OcValue @('whoami','--show-server'))"
    return $me
}

function Get-AppsDomain {
    $d = Get-OcValue @('get', 'ingresses.config.openshift.io', 'cluster', '-o', 'jsonpath={.spec.domain}')
    if (-not $d) { throw "Could not read the cluster apps domain (are you cluster-admin?)." }
    return $d
}

function Ensure-Namespace {
    param([string]$Name)
    if (Test-OcObject @('namespace', $Name)) { Write-Host "Namespace $Name exists" }
    else { Invoke-Oc @('create', 'namespace', $Name) }
}

# Installs an operator from the cluster's OperatorHub, resolving its catalog and default channel.
function Install-OlmOperator {
    param([string]$Package, [string]$Namespace, [string[]]$TargetNamespaces, [int]$TimeoutMinutes = 15)
    $catalog = Get-OcValue @('get', 'packagemanifest', $Package, '-n', 'openshift-marketplace', '-o', 'jsonpath={.status.catalogSource}')
    $channel = Get-OcValue @('get', 'packagemanifest', $Package, '-n', 'openshift-marketplace', '-o', 'jsonpath={.status.defaultChannel}')
    if (-not $catalog -or -not $channel) { throw "Operator package '$Package' not found in OperatorHub (oc get packagemanifests -n openshift-marketplace)." }
    Write-Host "Installing $Package from $catalog channel $channel into $Namespace"
    Ensure-Namespace $Namespace
    $existingGroup = Get-OcValue @('get', 'operatorgroup', '-n', $Namespace, '-o', 'name')
    if (-not $existingGroup) {
        $targets = ($TargetNamespaces | ForEach-Object { "  - $_" }) -join "`n"
        $og = "apiVersion: operators.coreos.com/v1`nkind: OperatorGroup`nmetadata:`n  name: $Namespace`n  namespace: $Namespace`nspec:`n  targetNamespaces:`n$targets`n"
        $og | oc apply -f -
        if ($LASTEXITCODE -ne 0) { throw "Failed to create OperatorGroup in $Namespace." }
    }
    $sub = "apiVersion: operators.coreos.com/v1alpha1`nkind: Subscription`nmetadata:`n  name: $Package`n  namespace: $Namespace`nspec:`n  name: $Package`n  channel: $channel`n  source: $catalog`n  sourceNamespace: openshift-marketplace`n  installPlanApproval: Automatic`n"
    $sub | oc apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Failed to create Subscription for $Package." }
    $csv = Wait-Until "$Package CSV to install" -TimeoutMinutes $TimeoutMinutes -Condition {
        $name = Get-OcValue @('get', 'subscription', $Package, '-n', $Namespace, '-o', 'jsonpath={.status.installedCSV}')
        if ($name -and (Get-OcValue @('get', 'csv', $name, '-n', $Namespace, '-o', 'jsonpath={.status.phase}')) -eq 'Succeeded') { $name }
    }
    return $csv
}

# --- GitLab API helpers --------------------------------------------------------------------
function Set-GitLabTlsBypass {
    # Only used when the cluster router certificate is not publicly trusted.
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        if (-not ("TrustAllCertsPolicy" -as [type])) {
            Add-Type @"
using System.Net; using System.Security.Cryptography.X509Certificates;
public class TrustAllCertsPolicy : ICertificatePolicy { public bool CheckValidationResult(ServicePoint s, X509Certificate c, WebRequest r, int p) { return true; } }
"@
        }
        [Net.ServicePointManager]::CertificatePolicy = New-Object TrustAllCertsPolicy
    }
    $script:GitLabSkipTls = $true
}
function Invoke-GitLabApi {
    param([string]$Method = 'GET', [string]$Path, [hashtable]$Body, [string]$Token = $GitLabPat)
    $params = @{ Method = $Method; Uri = "https://$GitLabHost/api/v4$Path"; Headers = @{ 'PRIVATE-TOKEN' = $Token }; UseBasicParsing = $true; TimeoutSec = 60 }
    if ($Body) { $params.Body = $Body }
    if ($script:GitLabSkipTls -and $PSVersionTable.PSVersion.Major -ge 6) { $params.SkipCertificateCheck = $true }
    return Invoke-RestMethod @params
}
function Test-PublicTls {
    param([string]$Url)
    try { Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 5 | Out-Null; return $true }
    catch {
        $msg = $_.Exception.ToString()
        if ($msg -match 'trust|SSL|TLS|certificate') { return $false }
        return $true   # HTTP errors still mean TLS was fine
    }
}
