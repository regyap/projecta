. "$PSScriptRoot\common.ps1"
Require-Command rosa
# Reuse the configured OIDC config instead of creating a new one on every run.
if ([string]::IsNullOrWhiteSpace($OidcConfigId) -or $OidcConfigId -match 'REPLACE') {
    Invoke-CheckedNative rosa @('create', 'oidc-config', '--mode', 'auto', '--yes')
    Invoke-CheckedNative rosa @('list', 'oidc-config')
    $OidcId = (Read-Host "Paste the OIDC configuration ID created above").Trim()
    if ([string]::IsNullOrWhiteSpace($OidcId)) { throw "OIDC ID cannot be blank." }
    # Persist it so 03-create-cluster.ps1 and re-runs use the same ID.
    $content = Get-Content $ConfigPath -Raw
    $content = $content -replace '(?m)^\$OidcConfigId\s*=.*$', "`$OidcConfigId = `"$OidcId`""
    Set-Content -Path $ConfigPath -Value $content -NoNewline
    Write-Host "Saved `$OidcConfigId = `"$OidcId`" to config\phase2.config.ps1"
} else {
    $OidcId = $OidcConfigId
    Write-Host "Reusing OIDC config $OidcId from config\phase2.config.ps1"
}
Invoke-CheckedNative rosa @('create', 'operator-roles', '--hosted-cp', '--prefix', $OperatorRolesPrefix, '--oidc-config-id', $OidcId, '--mode', 'auto', '--yes')
Invoke-CheckedNative rosa @('list', 'operator-roles', '--prefix', $OperatorRolesPrefix)
