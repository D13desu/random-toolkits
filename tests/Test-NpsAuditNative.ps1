# Read-only Windows smoke test; no policy modification or audit-log changes.
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){Write-Output 'Native NPS audit query requires Windows; skipped.';return}
. (Join-Path $PSScriptRoot '../win/modules/Nps-Audit.ps1')
$raw=Invoke-PcNpsAuditPol Get
Write-Output $raw.Output
$policy=Get-PcNpsAuditPolicy
Write-Output $policy.NativeOutput
if($policy.Value -notin @(0,1,2,3)){throw 'Unexpected numeric audit flags.'}
if($policy.NativeName -ne 'Network Policy Server'){throw ('NPS GUID did not resolve to the expected subcategory on the English CI image: '+$policy.NativeName)}
Write-Output ('Verified read-only NPS query: '+$policy.Guid+' | Success '+$policy.Success+' | Failure '+$policy.Failure)
