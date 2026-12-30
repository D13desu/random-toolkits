$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
. (Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function Reject($Action,[string]$Message){$failed=$false;try{& $Action}catch{$failed=$true};Assert $failed $Message}
$identity=[pscustomobject]@{Sid='S-1-5-21-1-2-3-1001';User='EXAMPLE\Technician';SessionId=1;Machine='FIXTURE'}
function New-Header($Identity=$identity,[int]$Count=1){[pscustomobject]@{Type='Header';Schema=1;Version='0.1.0';Sid=$Identity.Sid;User=$Identity.User;SessionId=$Identity.SessionId;SessionUser=$Identity.User;ContextVerified=$true;WindowsBuild=26100;ClientStatus='Running';ClientProcesses=@([pscustomobject]@{Pid=123;Version='26.1.2.3';ImagePath='C:\Fixture\OneDrive.exe'});RootCount=$Count;InventoryComplete=$true;InventoryError='';ApiGate='ProbeRequired'}}
function New-Root([int]$State=0,[string]$Query='Success',[string]$Suffix='Business1|library') {
    [pscustomobject]@{Type='Root';RootId=('OneDrive!'+$identity.Sid+'!'+$Suffix);Account='account@example.test';Library='Documents';Service='Business1';LocalPath='C:\Fixture\Documents';QueryStatus=$Query;RawState=$(if($Query -eq 'Success'){$State}else{$null});NativeState='ignored';StatusLabel='Provider label';Message='Provider message';ActionLabel='Suggested action';ActionDescription='Read this action description; never invoke';HResult='';Detail='';MetadataError='';QuotaStatus='Available';QuotaUsed=12L;QuotaTotal=100L;QuotaLabel='12 of 100'}
}
function New-Native($Rows,[string]$Status='Success') {[pscustomobject]@{Status=$Status;StdOut=(@($Rows | ForEach-Object {ConvertTo-Json -InputObject $_ -Compress -Depth 12}) -join "`n")+"`n";StdErr='';ExitCode=0;Error='Fixture native outcome';DurationSeconds=0.01}}
function New-Packet($Root=(New-Root),$Header=(New-Header)) {
    $i=$Root | Select-Object *;$i.Type='Inventory';$i.QueryStatus='NotQueried';$i.RawState=$null
    New-Native @($Header,$i,$Root,([pscustomobject]@{Type='End';RootCount=$Header.RootCount;InitializationError=''}))
}
foreach($pair in @(@(0,'InSync'),@(1,'Syncing'),@(2,'Paused'),@(3,'Error'),@(4,'Warning'),@(5,'Offline'))){
    $report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root $pair[0])) $identity
    Assert ($report.Complete -and $report.Results[0].State -eq $pair[1] -and $report.Results[0].RawState -eq $pair[0]) ('Authoritative native state '+$pair[0]+' = '+$pair[1])
}
$unknown=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root 99)) $identity
Assert (-not $unknown.Complete -and $unknown.Results[0].State -eq 'Unknown (99)' -and $unknown.Results[0].RawState -eq 99) 'Unknown states preserve the raw value without becoming InSync'
foreach($bad in @('0',$true,0.5,[double]::NaN)){Reject {Get-PcOneDriveStateName $bad} 'Invalid state types/values are rejected'}
foreach($query in @('APIUnavailable','QueryFailed','UnsupportedWindows','ClientStopped','ClientUnknown')){
    $report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root 0 $query)) $identity
    Assert (-not $report.Complete -and $report.Results[0].State -eq 'Unavailable' -and $null -eq $report.Results[0].RawState) ($query+': not a successful sync result')
}
$header=New-Header;$header.ApiGate='UnsupportedWindows';$header.WindowsBuild=22000
$report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root 0 UnsupportedWindows) $header) $identity
Assert (-not $report.Complete -and ($report.Coverage.Detail -join ' ') -match '23504') 'Unsupported Windows retains registry inventory and explains the API baseline'
$header=New-Header;$header.ClientStatus='Stopped';$header.ApiGate='ClientStopped';$header.ClientProcesses=@()
$report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root 0 ClientStopped) $header) $identity
Assert ($report.Header.ClientStatus -eq 'Stopped' -and $report.Results[0].State -eq 'Unavailable') 'Stopped OneDrive stays stopped; client absence is distinct from a native sync failure'
$header=New-Header;$header.ContextVerified=$false;$header.SessionUser='EXAMPLE\AffectedUser'
$report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root 0 WrongUserContext) $header) $identity
Assert (-not $report.Complete -and $report.Results[0].State -eq 'Unavailable' -and ($report.Coverage.Source -contains 'User context')) 'Alternate administrator context has partial coverage, never another user state'
$other=New-Header;$other.Sid='S-1-5-18'
$report=ConvertFrom-PcOneDriveOutput (New-Packet (New-Root) $other) $identity
Assert (-not $report.Complete -and $report.Results.Count -eq 0) 'A collector running under another identity is rejected before exposing its roots'
$system=[pscustomobject]@{Sid='S-1-5-18';SessionId=0;User='NT AUTHORITY\SYSTEM'};$header=New-Header $system;$header.ContextVerified=$false;$header.RootCount=0
$report=ConvertFrom-PcOneDriveOutput (New-Native @($header,([pscustomobject]@{Type='End';RootCount=0;InitializationError=''}))) $system
Assert (-not $report.Complete -and ($report.Coverage.Source -contains 'User context')) 'SYSTEM/noninteractive collection explicitly reports incomplete affected-user coverage'
$header=New-Header -Count 0
$report=ConvertFrom-PcOneDriveOutput (New-Native @($header,([pscustomobject]@{Type='End';RootCount=0;InitializationError=''}))) $identity
Assert ($report.Results.Count -eq 0 -and ($report.Coverage.Detail -join ' ') -match 'No registered') 'Successful empty inventory is explicit and never fabricated InSync'
$one=New-Root;$inv=$one | Select-Object *;$inv.Type='Inventory';$inv.QueryStatus='NotQueried';$inv.RawState=$null
$report=ConvertFrom-PcOneDriveOutput (New-Native @((New-Header),$inv) Timeout) $identity
Assert (-not $report.Complete -and $report.Results.Count -eq 1 -and $report.Results[0].State -eq 'Unavailable') 'Timeout retains complete prior inventory without certifying a query'
$report=ConvertFrom-PcOneDriveOutput ([pscustomobject]@{Status='Crashed';StdOut='not json';StdErr='failure';Error='crashed';DurationSeconds=1}) $identity
Assert (-not $report.Complete -and $report.Results.Count -eq 0) 'Crashed collector and malformed output fail closed with coverage'
$bad=New-Root;$bad.RawState=$null
$report=ConvertFrom-PcOneDriveOutput (New-Packet $bad) $identity
Assert (-not $report.Complete -and $report.Results[0].State -ne 'InSync') 'Missing successful state never defaults to numeric zero'
$bad=New-Root;$bad.QuotaUsed=-1
$report=ConvertFrom-PcOneDriveOutput (New-Packet $bad) $identity
Assert (-not $report.Complete) 'Malformed quota is not displayed as legitimate capacity'
$truncated=New-Root;$truncated | Add-Member NoteProperty Truncated $true
$report=ConvertFrom-PcOneDriveOutput (New-Packet $truncated) $identity
Assert (-not $report.Complete -and ($report.Coverage.Detail -join ' ') -match 'truncated') 'Truncated native metadata remains partial coverage'
$script:Native=New-Packet
function Invoke-PcOneDriveCollector {$script:Native}
function Get-CimInstance {
    [CmdletBinding()]param($ClassName,$Filter,$OperationTimeoutSec)
    Assert ($ClassName -eq 'Win32_LogicalDisk' -and $Filter -eq "DeviceID='C:' AND (DriveType=3 OR DriveType=2)" -and $OperationTimeoutSec -eq 3) 'Local capacity checks request only the mapped fixed/removable drive; no root path is opened'
    [pscustomobject]@{FreeSpace=20GB;Size=100GB}
}
$session=[pscustomobject]@{Identity=$identity};$report=Get-PcOneDriveSnapshot $session
Assert ($report.Results[0].DiskFreeBytes -eq 20GB -and $report.Results[0].QuotaUsed -eq 12) 'Local free space and cloud quota remain separate measurements'
$tracker=@{};Update-PcOneDriveObservations $report $tracker 1;Update-PcOneDriveObservations $report $tracker 61
Assert ($report.Results[0].ObservedSeconds -eq 60 -and -not $report.Results[0].Transition) 'Repeated successful observations retain elapsed observed state time'
$script:Native=New-Packet (New-Root 1);$report=Get-PcOneDriveSnapshot $session;Update-PcOneDriveObservations $report $tracker 66
Assert ($report.Results[0].Transition -eq 'InSync -> Syncing' -and $report.Results[0].ObservedSeconds -eq 0) 'State transitions are explicit and reset observed duration'
Update-PcOneDriveObservations $report $tracker 36066
Assert ($report.Results[0].State -eq 'Syncing' -and $report.Results[0].ObservedSeconds -eq 36000) 'Long Syncing never becomes an inferred failure'
$script:Native=New-Packet (New-Root 0 QueryFailed);$gap=Get-PcOneDriveSnapshot $session;Update-PcOneDriveObservations $gap $tracker 36067
$script:Native=New-Packet (New-Root 1);$report=Get-PcOneDriveSnapshot $session;Update-PcOneDriveObservations $report $tracker 36070
Assert ($report.Results[0].ObservedSeconds -eq 0 -and -not $report.Results[0].Transition) 'Unavailable gaps break elapsed-state continuity and do not invent transitions'
# Monitor controls are synthetic; no timers, OneDrive API or client process is invoked.
$script:Native=New-Packet;$script:Controls=[Collections.Generic.Queue[string]]::new();foreach($value in @('Refresh','Pause','Stop')){$script:Controls.Enqueue($value)}
function Test-PcMenuKeyboard {$true}
function Read-PcOneDriveMonitorControl($Milliseconds,$Keyboard){Assert ($Milliseconds -ge 1 -and $Milliseconds -le 5000) 'Monitor targets five seconds between captures';$script:Controls.Dequeue()}
function Write-PcOneDriveMonitorFrame {}
$script:Shown=0
function Show-PcOneDriveReport {$script:Shown++}
Start-PcOneDriveMonitor $session
Assert ($script:PcOneDriveLastReport.TotalCaptured -eq 3 -and $script:Shown -eq 2) 'Refresh, pause/details and stop retain history without changing OneDrive'
$script:Counter=0
function Read-PcOneDriveMonitorControl {$script:Counter++;if($script:Counter -ge 65){'Stop'}else{'Next'}}
Start-PcOneDriveMonitor $session
Assert ($script:PcOneDriveLastReport.Results.Count -eq 60 -and $script:PcOneDriveLastReport.TotalCaptured -eq 65) 'History retains only the latest 60 samples'
function Read-PcOneDriveMonitorControl {throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}
Reject {Start-PcOneDriveMonitor $session} 'Monitor cancellation propagates to the toolkit quit handler'
Assert (-not $script:PcOneDriveLastReport.Complete -and $script:PcOneDriveLastReport.Results.Count -eq 1) 'Cancelled monitor retains a clearly partial in-session report'
function Test-PcMenuKeyboard {$false}
Start-PcOneDriveMonitor $session
Assert ($script:PcOneDriveLastReport.TotalCaptured -eq 1) 'Noninteractive terminal captures one sample without an uncontrollable refresh loop'
# Publication stamps a pinned binary hash into the module; no online manifest trust or endpoint compilation.
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1'))
Assert ($source -notmatch 'Add-Type|regsvr32|Restart-Process|Start-Process|/reset|CfHydratePlaceholder|Invoke-CimMethod') 'Endpoint contains no client compilation, repairs, COM registration or hydration'
Assert ($source -match 'ComputeHash\(\$pin\)' -and $source -match '\[IO.FileShare\]::Read') 'Execution re-verifies the pinned file while denying writes/deletion'
$published=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
Assert ($published.Contains("'21' { Start-PcOneDriveTroubleshooting }") -and $published.Contains('Start-PcFileLockFinder')) 'OneDrive menu and existing suspected-file lock finder are reachable'
Write-Host 'OneDrive synthetic diagnostics tests passed. No live OneDrive status calls were made.'
