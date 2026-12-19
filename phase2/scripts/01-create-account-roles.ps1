. "$PSScriptRoot\common.ps1"
Require-Command rosa
Invoke-CheckedNative rosa @('create', 'account-roles', '--hosted-cp', '--prefix', $AccountRolesPrefix, '--mode', 'auto', '--yes')
Invoke-CheckedNative rosa @('list', 'account-roles')
