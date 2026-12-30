[CmdletBinding()]
param([string]$CollectorPath,[string]$FixturePath)
$ErrorActionPreference='Stop'
if(-not $CollectorPath -or -not $FixturePath){Write-Host 'SKIP: OneDrive native process fixtures run in the dedicated CI build job; provider behavior is not mocked validation of real sync.';return}
. (Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
$CollectorPath=(Resolve-Path $CollectorPath).Path;$FixturePath=(Resolve-Path $FixturePath).Path
$self=& $CollectorPath --self-test | ConvertFrom-Json
Assert ($LASTEXITCODE -eq 0 -and $self.SelfTest -and $self.Version -eq '0.1.0') 'Compiled native helper self-test validates enum mapping/version without querying OneDrive'
$identity=Get-PcOneDriveIdentity;$session=[pscustomobject]@{Path=$CollectorPath;Sha256=(Get-FileHash $CollectorPath).Hash;Identity=$identity}
$native=Invoke-PcOneDriveCollector $session -Seconds 10
$report=ConvertFrom-PcOneDriveOutput $native $identity
Assert ($native.Status -eq 'Success' -and $report.Header -and $report.Header.Sid -eq $identity.Sid -and $report.Header.SessionId -eq $identity.SessionId) 'Real Windows collector starts and emits matching local identity; this does not validate real OneDrive sync'
$session.Path=$FixturePath;$session.Sha256=(Get-FileHash $FixturePath).Hash
$old=$env:TOOLKIT_ONEDRIVE_FIXTURE
try{
 foreach($case in @(@('timeout','Timeout'),@('crash','Crashed'),@('overflow','OutputLimit'),@('stderr','OutputLimit'),@('malformed','Success'))){
  $env:TOOLKIT_ONEDRIVE_FIXTURE=$case[0];$native=Invoke-PcOneDriveCollector $session -Seconds 2
  Assert ($native.Status -eq $case[1]) ('Owned child process handles '+$case[0]+' within output/time bounds')
  if($case[0] -eq 'malformed'){$parsed=ConvertFrom-PcOneDriveOutput $native $identity;Assert (-not $parsed.Complete) 'Malformed successful process output is not successful collection'}
 }
 $session.Sha256=('0'*64);$native=Invoke-PcOneDriveCollector $session -Seconds 1
 Assert ($native.Status -eq 'Failed' -and $native.Error -match 'hash mismatch') 'Hash mismatch is rejected before the fixture can execute'
}finally{$env:TOOLKIT_ONEDRIVE_FIXTURE=$old}
Write-Host 'Native process/Windows context checks passed. No configured OneDrive tenant or real sync integration is available in CI.'
