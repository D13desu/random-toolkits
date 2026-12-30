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
# Exercise actual private-directory creation and download verification using a local copy, never the network.
$script:NativeCopyPath=$CollectorPath;$script:NativeCopySha=(Get-FileHash $CollectorPath).Hash;$script:NativeDownloadWork=$null
function Get-PcOneDrivePackage {[pscustomobject]@{Version='0.1.0';Uri='https://tools.d0xd.com/win/onedrive/dist/OneDriveCollector.exe';Sha256=$script:NativeCopySha}}
function Invoke-WebRequest {param($Uri,$OutFile,[switch]$UseBasicParsing,$TimeoutSec,$ErrorAction);$script:NativeDownloadWork=Split-Path $OutFile -Parent;Copy-Item -LiteralPath $script:NativeCopyPath -Destination $OutFile}
$downloaded=$null
try{$downloaded=New-PcOneDriveSession;Assert ([IO.File]::Exists($downloaded.Path) -and $downloaded.Sha256 -eq $script:NativeCopySha) 'Protected temporary directory and verified helper download work on this PowerShell version'}finally{if($downloaded){Remove-PcOneDriveSession $downloaded}}
Assert (-not [IO.Directory]::Exists($script:NativeDownloadWork)) 'Owned helper invocation directory is cleaned after use'
$script:NativeCopySha=('0'*64);$rejected=$false
try{$null=New-PcOneDriveSession}catch{$rejected=$_.Exception.Message -match 'checksum'}
Assert ($rejected -and -not [IO.Directory]::Exists($script:NativeDownloadWork)) 'Corrupt helper download is rejected and removed before any execution'
$session.Path=$FixturePath;$session.Sha256=(Get-FileHash $FixturePath).Hash
$old=$env:TOOLKIT_ONEDRIVE_FIXTURE;$oldPidFile=$env:TOOLKIT_ONEDRIVE_PIDFILE;$pidFile=Join-Path ([IO.Path]::GetTempPath()) ('onedrive-fixture-'+[guid]::NewGuid().ToString('N')+'.txt')
try{
 foreach($case in @(@('timeout','Timeout'),@('crash','Crashed'),@('overflow','OutputLimit'),@('stderr','OutputLimit'),@('malformed','Success'))){
  $env:TOOLKIT_ONEDRIVE_FIXTURE=$case[0];$native=Invoke-PcOneDriveCollector $session -Seconds 2
  Assert ($native.Status -eq $case[1]) ('Owned child process handles '+$case[0]+' within output/time bounds')
  if($case[0] -eq 'malformed'){$parsed=ConvertFrom-PcOneDriveOutput $native $identity;Assert (-not $parsed.Complete) 'Malformed successful process output is not successful collection'}
 }
 # Cancel an actively waiting pipeline and verify its owned fixture child exited.
 $env:TOOLKIT_ONEDRIVE_FIXTURE='timeout';$env:TOOLKIT_ONEDRIVE_PIDFILE=$pidFile
 $worker=[powershell]::Create()
 try{
  $null=$worker.AddScript({param($Module,$Session);. $Module;Invoke-PcOneDriveCollector $Session -Seconds 20}).AddArgument((Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1')).AddArgument($session)
  $pending=$worker.BeginInvoke();$wait=[Diagnostics.Stopwatch]::StartNew()
  $childId=$null
  while($null -eq $childId -and $wait.Elapsed.TotalSeconds -lt 5){try{$text=[IO.File]::ReadAllText($pidFile);if($text -match '^[1-9][0-9]*$'){$childId=[int]$text}}catch{};Start-Sleep -Milliseconds 25}
  Assert ($null -ne $childId) 'Cancellation fixture child started before the pipeline is stopped'
  $worker.Stop();try{$null=$worker.EndInvoke($pending)}catch{}
  $stillRunning=$false;try{$child=[Diagnostics.Process]::GetProcessById($childId);$stillRunning=-not $child.HasExited;$child.Dispose()}catch [ArgumentException]{}
  Assert (-not $stillRunning) 'Pipeline cancellation closes the verified owned child process'
 }finally{$worker.Dispose()}
 $session.Sha256=('0'*64);$native=Invoke-PcOneDriveCollector $session -Seconds 1
 Assert ($native.Status -eq 'Failed' -and $native.Error -match 'hash mismatch') 'Hash mismatch is rejected before the fixture can execute'
}finally{$env:TOOLKIT_ONEDRIVE_FIXTURE=$old;$env:TOOLKIT_ONEDRIVE_PIDFILE=$oldPidFile;if([IO.File]::Exists($pidFile)){[IO.File]::Delete($pidFile)}}
Write-Host 'Native process/Windows context checks passed. No configured OneDrive tenant or real sync integration is available in CI.'
