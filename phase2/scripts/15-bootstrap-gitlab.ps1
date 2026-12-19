# Wires GitLab to the cluster: admin API token, in-cluster runners, RBAC for CI, project + first push.
# Idempotent: safe to re-run. Saves GitLab host/token to config\gitlab-bootstrap.local.ps1 (git-ignored).
. "$PSScriptRoot\common.ps1"
Require-Command git
Assert-OcLogin | Out-Null
$domain = Get-AppsDomain
$GitLabHost = "gitlab.$domain"
$toolbox = @('-n', $GitLabNamespace, 'deploy/gitlab-toolbox', '-c', 'toolbox')

if (-not (Test-PublicTls "https://$GitLabHost/users/sign_in")) { Set-GitLabTlsBypass; $needCa = $true } else { $needCa = $false }

function Save-Bootstrap {
    $keep = @()
    if (Test-Path $BootstrapPath) { $keep = @(Get-Content $BootstrapPath | Where-Object { $_ -notmatch '^\$(GitLabHost|GitLabPat) ' }) }
    Set-Content -Path $BootstrapPath -Value ($keep + @("`$GitLabHost = `"$GitLabHost`"", "`$GitLabPat = `"$GitLabPat`""))
}

# 1. Admin API token (created inside GitLab with the Rails runner, as GitLab documents)
$patOk = $false
if ($GitLabPat) { try { $u = Invoke-GitLabApi -Path '/user'; $patOk = ($u.username -eq 'root') } catch { $patOk = $false } }
if ($patOk) {
    Write-Host "Reusing saved GitLab API token."
} else {
    Write-Host "Creating a GitLab API token for root (takes ~1 minute)..."
    $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789'
    $GitLabPat = 'glpat-' + (-join (1..26 | ForEach-Object { $chars | Get-Random }))
    $ruby = @"
u = User.find_by_username('root')
u.personal_access_tokens.where(name: 'rosa-bootstrap', revoked: false).each(&:revoke!)
t = u.personal_access_tokens.create(scopes: ['api', 'create_runner', 'write_repository'], name: 'rosa-bootstrap', expires_at: 30.days.from_now)
t.set_token('$GitLabPat')
t.save!
puts 'ROSA_PAT_OK'
"@
    $prev = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    $out = $ruby | oc exec -i @toolbox -- sh -c 'cat > /tmp/rosa-pat.rb && gitlab-rails runner /tmp/rosa-pat.rb; rc=$?; rm -f /tmp/rosa-pat.rb; exit $rc' 2>&1 | Out-String
    $rc = $LASTEXITCODE; $ErrorActionPreference = $prev
    if ($rc -ne 0 -or $out -notmatch 'ROSA_PAT_OK') { throw "Creating the GitLab token failed:`n$out" }
    Save-Bootstrap
    Wait-Until "GitLab API token to work" -TimeoutMinutes 3 -IntervalSeconds 10 -Condition { try { (Invoke-GitLabApi -Path '/user').username -eq 'root' } catch { $false } } | Out-Null
}
Save-Bootstrap

# 2. RBAC for CI. The app must have been bootstrapped once by 06-deploy-app.ps1 (the deployer only patches).
if (-not (Test-OcObject @('deployment', $ApplicationName, '-n', $ProjectName))) { throw "Run .\scripts\06-deploy-app.ps1 first: CI updates the app but intentionally cannot create it." }
Ensure-Namespace $RunnerNamespace
foreach ($f in @('deployer-rbac.yaml', 'in-cluster-runner-rbac.yaml')) {
    $text = Get-Content (Join-Path $RepoRoot "gitlab\$f") -Raw
    $text = $text.Replace('namespace: gitlab-platform', "namespace: $ProjectName").Replace('namespace: gitlab-runner', "namespace: $RunnerNamespace").Replace('webhook-dashboard', $ApplicationName)
    Write-Host "--> oc apply gitlab/$f"
    $text | oc apply -f -
    if ($LASTEXITCODE -ne 0) { throw "oc apply gitlab/$f failed." }
}

# 3. Cluster CA for runners when the router certificate is not publicly trusted
$caLine = '# router certificate is publicly trusted; no custom CA'
if ($needCa) {
    $ca = Get-OcValue @('get', 'configmap', 'default-ingress-cert', '-n', 'openshift-config-managed', '-o', 'jsonpath={.data.ca-bundle\.crt}')
    if (-not $ca) { throw "Router certificate is untrusted and the cluster CA bundle could not be read." }
    $caFile = Join-Path ([IO.Path]::GetTempPath()) 'rosa-ingress-ca.crt'; Set-Content -Path $caFile -Value $ca
    $secretYaml = "apiVersion: v1`nkind: Secret`nmetadata:`n  name: rosa-gitlab-ca`n  namespace: $RunnerNamespace`ntype: Opaque`nstringData:`n  tls.crt: |`n" + (($ca -split "`r?`n" | ForEach-Object { "    $_" }) -join "`n") + "`n"
    $secretYaml | oc apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Creating the CA secret failed." }
    $caLine = 'ca: rosa-gitlab-ca'
}

# 4. Runners: rosa-general (MR/test jobs, no cluster rights) and rosa-deploy (protected branches, rosa-deployer SA)
$runners = @(
    @{ Name = 'rosa-general'; Tags = 'rosa-general'; Untagged = 'true';  Access = 'not_protected'; Sa = 'default' },
    @{ Name = 'rosa-deploy';  Tags = 'rosa-deploy';  Untagged = 'false'; Access = 'ref_protected'; Sa = 'rosa-deployer' }
)
foreach ($r in $runners) {
    $secret = "$($r.Name)-token"
    if (Test-OcObject @('secret', $secret, '-n', $RunnerNamespace)) {
        Write-Host "Runner $($r.Name) already registered."
    } else {
        $created = Invoke-GitLabApi -Method POST -Path '/user/runners' -Body @{
            runner_type = 'instance_type'; description = $r.Name; tag_list = $r.Tags
            run_untagged = $r.Untagged; access_level = $r.Access; locked = 'false'
        }
        if (-not $created.token) { throw "GitLab did not return a token for runner $($r.Name)." }
        "apiVersion: v1`nkind: Secret`nmetadata:`n  name: $secret`n  namespace: $RunnerNamespace`ntype: Opaque`nstringData:`n  runner-token: $($created.token)`n" | oc apply -f -
        if ($LASTEXITCODE -ne 0) { throw "Creating secret $secret failed." }
        Write-Host "Registered runner $($r.Name) (id $($created.id))."
    }
    Apply-Template (Join-Path $ProjectRoot 'openshift\gitlab\runner.yaml') @{
        RUNNER_NAME = $r.Name; RUNNER_NAMESPACE = $RunnerNamespace; JOB_SERVICE_ACCOUNT = $r.Sa; GITLAB_HOST = $GitLabHost; CA_LINE = $caLine
    } -Namespace $RunnerNamespace
}
Wait-Until "both runners online in GitLab" -TimeoutMinutes 10 -IntervalSeconds 15 -Condition {
    try {
        $online = @(Invoke-GitLabApi -Path '/runners/all?type=instance_type&status=online&per_page=100')
        $names = $online | ForEach-Object { $_.description }
        ($names -contains 'rosa-general') -and ($names -contains 'rosa-deploy')
    } catch { $false }
} | Out-Null

# 5. Project and first push (triggers the pipeline)
$encoded = [uri]::EscapeDataString("root/$GitLabProjectPath")
try { $project = Invoke-GitLabApi -Path "/projects/$encoded" } catch { $project = $null }
if (-not $project) {
    $project = Invoke-GitLabApi -Method POST -Path '/projects' -Body @{ name = $GitLabProjectPath; path = $GitLabProjectPath; visibility = 'private'; initialize_with_readme = 'false' }
    Write-Host "Created project $($project.web_url)"
}
Push-Location $RepoRoot
try {
    if (git status --porcelain) { Write-Host "Note: uncommitted local changes are NOT pushed (only the current commit)." -ForegroundColor Yellow }
    $basic = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("root:$GitLabPat"))
    $gitArgs = @('-c', "http.extraHeader=Authorization: Basic $basic")
    if ($needCa) { $gitArgs += @('-c', 'http.sslBackend=openssl', '-c', "http.sslCAInfo=$caFile") }
    $gitArgs += @('push', "https://$GitLabHost/root/$GitLabProjectPath.git", 'HEAD:refs/heads/main')
    Write-Host "--> git push (current commit -> main on in-cluster GitLab)"
    & git @gitArgs
    if ($LASTEXITCODE -ne 0) { throw "git push failed. If main diverged, the GitLab copy is protected; push a branch and open an MR instead." }
} finally { Pop-Location }

Write-Host ""
Write-Host "GitLab:    https://$GitLabHost  (root / see 13-deploy-gitlab.ps1 output)" -ForegroundColor Green
Write-Host "Pipelines: $($project.web_url)/-/pipelines" -ForegroundColor Green
Write-Host "The pipeline runs tests, scans, builds on OpenShift and waits at 'deploy' (manual): click play on deploy."
Write-Host "Next: .\scripts\16-verify-gitlab.ps1"
