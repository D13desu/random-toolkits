$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../dfir-win/DFIR-Toolkit.ps1') -NoMenu
function Assert($Condition,[string]$Message){if(-not $Condition){throw $Message}}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dfir-activity-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $temp
try{
    $since=[datetime]'2026-12-10T00:00:00Z';$until=[datetime]'2026-12-12T12:00:00Z'
    $data=ConvertFrom-DfirActivityXml '<Event xmlns="http://schemas.microsoft.com/win/2004/08/events/event"><EventData><Data Name="TargetUserName">alice</Data><Data Name="TargetDomainName">CONTOSO</Data><Data Name="LogonType">10</Data><Data Name="IpAddress">192.0.2.1</Data><Data Name="TargetLogonId">0x123</Data></EventData></Event>'
    $summary=Get-DfirActivitySummary Security 4624 $data
    Assert ($summary.Detail -match 'CONTOSO\\alice' -and $summary.Detail -match 'Remote interactive' -and $summary.Detail -match '0x123') 'Logon correlation fields missing'
    $userData=ConvertFrom-DfirActivityXml '<Event><UserData><EventXML xmlns="test"><Param1>bob</Param1><Param2>DOMAIN</Param2><Param3>192.0.2.2</Param3></EventXML></UserData></Event>'
    $summary=Get-DfirActivitySummary 'RemoteConnectionManager' 1149 $userData
    Assert ($summary.Detail -match 'DOMAIN\\bob' -and $summary.Detail -match '192.0.2.2' -and $summary.Reason -match 'does not establish') 'RDP authentication interpretation failed'
    $data=ConvertFrom-DfirActivityXml '<Event><EventData><Data Name="ScriptBlockText">Invoke-WebRequest https://example.invalid</Data><Data Name="ScriptBlockId">abc</Data><Data Name="MessageNumber">2</Data><Data Name="MessageTotal">3</Data></EventData></Event>'
    $summary=Get-DfirActivitySummary 'PowerShell' 4104 $data
    Assert ($summary.Level -eq 'Review' -and $summary.Detail -match '2/3' -and $summary.Reason -match 'not automatically reassembled') 'PowerShell heuristic/fragment context failed'
    $failed=$false;try{$null=ConvertFrom-DfirActivityXml '<!DOCTYPE Event [<!ENTITY x SYSTEM "file:///not-read">]><Event>&x;</Event>'}catch{$failed=$true}
    Assert $failed 'External entities must be rejected'
    $failed=$false;try{$null=ConvertFrom-DfirActivityXml ('x'*1048577)}catch{$failed=$true};Assert $failed 'Event XML size limit not enforced'
    $script:eventCalls=New-Object 'Collections.Generic.List[object]'
    function Get-WinEvent {
        param($ListLog,$LogName,$FilterHashtable,$MaxEvents,[switch]$Oldest)
        if($ListLog){
            if($ListLog -like '*RemoteConnectionManager*'){throw 'Denied'}
            if($ListLog -like '*LocalSessionManager*'){return [pscustomobject]@{IsEnabled=$false;RecordCount=100}}
            if($ListLog -eq 'Windows PowerShell'){return [pscustomobject]@{IsEnabled=$true;RecordCount=0}}
            return [pscustomobject]@{IsEnabled=$true;RecordCount=100}
        }
        if($Oldest){return [pscustomobject]@{TimeCreated=[datetime]'2026-12-11T00:00:00Z'}}
        $script:eventCalls.Add($FilterHashtable)
        $id=if($FilterHashtable.LogName -eq 'Security'){4624}else{4104}
        $xml=if($id -eq 4624){'<Event><EventData><Data Name="TargetUserName">alice</Data><Data Name="LogonType">10</Data></EventData></Event>'}else{'<Event><EventData><Data Name="ScriptBlockText">normal text</Data></EventData></Event>'}
        $event=[pscustomobject]@{Id=$id;RecordId=42;MachineName='TEST-PC';TimeCreated=[datetime]'2026-12-12T01:00:00Z';Xml=$xml}
        $event | Add-Member ScriptMethod ToXml {$this.Xml}
        $event
        $bad=[pscustomobject]@{Id=$id;RecordId=43;TimeCreated=[datetime]'2026-12-12T02:00:00Z'};$bad | Add-Member ScriptMethod ToXml {'<broken>'};$bad
    }
    $result=Get-DfirActivity Logon $since $until -MaxEvents 2
    Assert ($result.Records.Count -eq 1 -and $result.Records[0].RecordId -eq 42 -and $result.Records[0].TimeUtc.EndsWith('Z')) 'Activity record identity/UTC missing'
    Assert (@($result.Coverage | Where-Object Status -eq 'Disabled').Count -eq 1) 'Disabled log coverage missing'
    Assert (@($result.Coverage | Where-Object Status -eq 'Unavailable').Count -eq 1) 'Access denied coverage missing'
    $security=@($result.Coverage | Where-Object Source -eq 'Security')[0]
    Assert ($security.Status -eq 'Limited' -and $security.Detail -match 'skipped: 1' -and $security.OldestRetainedUtc) 'Malformed rows, retention or cap not surfaced'
    Assert ($script:eventCalls[0].StartTime -eq $since -and $script:eventCalls[0].EndTime -eq $until) 'Query must use both time boundaries'
    $ps=Get-DfirActivity PowerShell $since $until
    Assert (@($ps.Coverage | Where-Object Status -eq 'Empty').Count -eq 1) 'Empty classic log not surfaced'
    Assert ($ps.Records.Count -eq 2) 'Both PowerShell channel families must be queried'
    $activityReport=New-DfirActivityReport Logon $since
    Assert ($activityReport.UntilUtc -and $activityReport.Findings.Count -eq 1) 'Report must preserve the fixed query end'
    function Show-PcMenu {
        param($Title,$Version,$Items,$State,$HeaderLines,$DetailLines,[switch]$Filterable,$Commands)
        $script:shownRows=$Items;$script:shownTitle=$Title
        [pscustomobject]@{Action='Back'}
    }
    Show-DfirReport $activityReport
    Assert ($script:shownTitle -eq 'Logon activity' -and $script:shownRows[0].Label -match 'Logon success') 'Activity report must work without campaign patch fields'
    $originalExport=${function:Export-DfirBundle}
    $script:answers=[Collections.Generic.Queue[string]]::new()
    foreach($answer in @('1','1','')){$script:answers.Enqueue($answer)}
    function Read-Host {param($Prompt);if(-not $script:answers.Count){throw 'Unexpected prompt'};$script:answers.Dequeue()}
    function Export-DfirBundle {throw 'Export must not run when confirmation defaults to No'}
    Show-DfirEvtxExport 6>$null
    Assert ($script:answers.Count -eq 0) 'Raw export preview/confirmation flow failed'
    Set-Item Function:Export-DfirBundle $originalExport
    Remove-Item Function:Read-Host
    # Registry fixtures: named value selection, bounded subkeys and permission failure.
    $locations=@(Get-DfirAutorunLocations @('HKCU:','Registry::HKEY_USERS\S-1-5-21-1'))
    Assert (@($locations | Where-Object {$_.Path -like '*WOW6432Node*RunOnce'}).Count -gt 0) '32-bit RunOnce view omitted'
    Assert (@($locations | Where-Object Kind -eq 'IFEO').Count -eq 2) 'IFEO registry views omitted'
    Assert (@($locations | Where-Object {$_.Path -like 'Registry::HKEY_USERS*'}).Count -gt 0) 'Loaded user coverage omitted'
    function Test-Path {param($LiteralPath);if($LiteralPath -eq 'Fixture:Absent'){return $false};return $true}
    function Get-ChildItem {param($LiteralPath);foreach($i in 1..3){[pscustomobject]@{PSPath=('Fixture:Child'+$i);PSChildName=('S-1-5-21-'+$i)}}}
    function Get-ItemProperty {
        param($LiteralPath)
        if($LiteralPath -eq 'Fixture:Denied'){throw 'Access denied'}
        [pscustomobject]@{Debugger='debug.exe';GlobalFlag='0x200';Unrelated='ignore';PSPath=$LiteralPath}
    }
    $r=Read-DfirAutorunLocation ([pscustomobject]@{Path='Fixture:IFEO';Names=@('Debugger');Children=$true;Kind='IFEO'}) -MaxEntries 2
    Assert ($r.Records.Count -eq 2 -and $r.Coverage.Status -eq 'Limited') 'IFEO subkey/value cap failed'
    Assert (@($r.Records | Where-Object Name -eq 'Unrelated').Count -eq 0) 'Unrequested values retained'
    $r=Read-DfirAutorunLocation ([pscustomobject]@{Path='Fixture:Denied';Names=@();Children=$false;Kind='Run'})
    Assert ($r.Coverage.Status -eq 'Partial') 'Registry access error lost'
    $r=Read-DfirAutorunLocation ([pscustomobject]@{Path='Fixture:Absent';Names=@();Children=$false;Kind='Run'})
    Assert ($r.Coverage.Status -eq 'Absent') 'Absent autorun location lost'
    function Get-CimInstance {
        param($Namespace,$ClassName,$OperationTimeoutSec)
        if($ClassName -eq 'Win32_UserProfile'){throw 'Profile access denied'}
        if($ClassName -eq 'ActiveScriptEventConsumer'){throw 'Consumer unavailable'}
        [pscustomobject]@{Name='Fixture';Query='SELECT * FROM Test';Filter='filter-ref';Consumer='consumer-ref';CommandLineTemplate='echo fixture'}
    }
    function Get-DfirBoundedFiles {param($Root,$DeadlineUtc,$MaxEntries);[pscustomobject]@{Files=@();Coverage=(New-DfirCoverage $Root 'Unavailable' 'Synthetic fixture')}}
    $snapshot=Get-DfirPersistenceSnapshot
    Assert (@($snapshot.Records | Where-Object Kind -eq 'WMI subscription').Count -eq 3) 'WMI filter/consumer/binding inventory incomplete'
    Assert (@($snapshot.Coverage | Where-Object {$_.Source -eq 'WMI ActiveScriptEventConsumer' -and $_.Status -eq 'Unavailable'}).Count -eq 1) 'WMI class failure hidden'
    Assert (@($snapshot.Coverage | Where-Object {$_.Source -eq 'Startup profile discovery' -and $_.Status -eq 'Unavailable'}).Count -eq 1) 'Profile discovery failure hidden'
    # Restore filesystem commands before exercising export.
    Remove-Item Function:Test-Path,Function:Get-ChildItem,Function:Get-ItemProperty
    # Fake process exercises native argument construction, timeout/size/start failures without accessing any real event logs.
    $script:nativePath=Join-Path $temp 'synthetic.evtx';$script:mode='Success';$script:processArgs=''
    function New-DfirExportProcess {
        param($Info)
        $script:processArgs=$Info.Arguments
        Assert (-not $Info.UseShellExecute) 'EVTX export must not invoke a shell'
        $stream=[pscustomobject]@{};$stream | Add-Member ScriptMethod ReadToEndAsync {[pscustomobject]@{Result='fixture error'}}
        $p=[pscustomobject]@{HasExited=$false;ExitCode=0;StandardError=$stream;StandardOutput=$stream;Destination=$script:nativePath;Mode=$script:mode;Killed=$false}
        $p | Add-Member ScriptMethod Start {if($this.Mode -eq 'StartFail'){throw 'Start failure'};[IO.File]::WriteAllText($this.Destination,'synthetic EVTX fixture');return $true}
        $p | Add-Member ScriptMethod WaitForExit {param($Milliseconds);if($this.Mode -eq 'Success' -or $this.Mode -eq 'ExitFailure' -or $this.Killed){$this.HasExited=$true;return $true};return $false}
        $p | Add-Member ScriptMethod Kill {$this.Killed=$true;$this.HasExited=$true}
        $p | Add-Member ScriptMethod Dispose {}
        if($script:mode -eq 'ExitFailure'){$p.ExitCode=5}
        $p
    }
    # On Linux windir is not set; a fixture path is enough because the process is mocked.
    $oldWindir=$env:windir;if(-not $env:windir){$env:windir=$temp}
    try{
        $r=Invoke-DfirEvtxExport Security $script:nativePath $since $until
        Assert ($r.Status -eq 'Exported' -and $script:processArgs.Contains('epl') -and $script:processArgs.Contains('/ow:false') -and $script:processArgs.Contains('@SystemTime <=')) 'Native export failed'
        Assert ($script:processArgs.Contains('2026-12-10T00:00:00.000Z') -and $script:processArgs.Contains('2026-12-12T12:00:00.000Z')) 'Native query must use fixed UTC boundaries'
        Remove-Item $script:nativePath
        foreach($mode in @('StartFail','ExitFailure','Timeout','Size')){
            $script:mode=$mode;$r=Invoke-DfirEvtxExport Security $script:nativePath $since $until -TimeoutSeconds 1 -MaxBytes $(if($mode -eq 'Size'){1}else{268435456})
            Assert ($r.Status -eq 'Failed' -and -not (Test-Path $script:nativePath)) ('Native '+$mode+' failure/partial cleanup failed')
        }
        $failed=$false;try{$null=Invoke-DfirEvtxExport 'NotAllowed;cmd' $script:nativePath $since $until}catch{$failed=$true};Assert $failed 'Arbitrary channel accepted'
    }finally{$env:windir=$oldWindir}
    # Bundle integration: one successful and one failed raw export, both retained in status metadata.
    function Invoke-DfirEvtxExport {
        param($Channel,$Path,$SinceUtc,$UntilUtc)
        if($Channel -eq 'Security'){[IO.File]::WriteAllText($Path,'synthetic EVTX fixture');return [pscustomobject]@{Channel=$Channel;Status='Exported';File=[IO.Path]::GetFileName($Path);Detail='Fixture'}}
        throw 'Denied fixture'
    }
    $report=[pscustomobject]@{Module='Fixture';SinceUtc=$since.ToString('o');Findings=@()}
    $bundle=Export-DfirBundle $report $temp -EventChannels @('Security','Application') -SinceUtc $since -UntilUtc $until
    $status=Get-Content (Join-Path $bundle.Directory 'event-export.json') -Raw | ConvertFrom-Json
    Assert ($status.Results.Count -eq 2 -and $status.Results[0].Status -eq 'Exported' -and $status.Results[1].Status -eq 'Failed') 'Partial export coverage lost'
    $manifest=@(Get-Content (Join-Path $bundle.Directory 'manifest.json') -Raw | ConvertFrom-Json)
    Assert ($manifest.Count -eq 4 -and @($manifest | Where-Object File -eq 'events-01.evtx').Count -eq 1) 'EVTX/status absent from hash manifest'
    foreach($entry in $manifest){Assert ((Get-FileHash (Join-Path $bundle.Directory $entry.File)).Hash -eq $entry.SHA256) 'Export manifest hash mismatch'}
    $bundle2=Export-DfirBundle $report $temp
    Assert (-not (Test-Path (Join-Path $bundle2.Directory 'event-export.json'))) 'Default export must not collect EVTX'
    Assert ((Get-FileHash (Join-Path $PSScriptRoot '../dfir-win/index.html')).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../dfir-win/DFIR-Toolkit.ps1')).Hash) 'Endpoint drift'
    Write-Output 'DFIR activity tests passed: logon/RDP fields, PowerShell fragments, XML safety, gaps, persistence, native export failures and bundle integrity.'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
