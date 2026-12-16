$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Printer-Diagnostics.ps1')
$toolkitPath=Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'
$tokens=$null;$parseErrors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($toolkitPath,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count){throw ($parseErrors -join "`n")}
foreach($functionName in @('Get-NetworkCategories','Test-NetworkTarget')){
 $definition=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName},$true)
 . ([scriptblock]::Create($definition.Extent.Text))
}
function Assert($Value,$Message){if(-not $Value){throw $Message};Write-Output "PASS: $Message"}
$printer=[pscustomobject]@{Name='Office';Type='Local';PrinterStatus='Error';DriverName='Vendor Driver';PortName='IP_192.0.2.10';Shared=$false}
$port=[pscustomobject]@{Name=$printer.PortName;PrinterHostAddress='192.0.2.10';Protocol=1;PortNumber=9101;SNMPEnabled=$true;SNMPIndex=1;PortMonitor='TCPMON'}
$r=Get-PcPrintTransport $printer $port
Assert ($r.Kind -eq 'RAW' -and $r.Probes[0].Port -eq 9101) 'RAW checks the configured port, not a hardcoded 9100'
$port.Protocol=2;$r=Get-PcPrintTransport $printer $port
Assert ($r.Kind -eq 'LPR' -and $r.Probes[0].Port -eq 515) 'LPR uses its transport port'
$port.Protocol=999;Assert ((Get-PcPrintTransport $printer $port).Probes.Count -eq 0) 'Unknown protocols are not guessed'
foreach($name in @('USB001','WSD-test','FILE:','PORTPROMPT:','unknown,pool')){
 $p=$printer|Select-Object *;$p.PortName=$name
 Assert ((Get-PcPrintTransport $p $null).Probes.Count -eq 0) ('No RAW probe for '+$name)
}
foreach($case in @(@('ipp://printer.test/queue',631),@('ipps://printer.test/queue',631),@('https://printer.test:8443/queue',8443))){
 $p=$printer|Select-Object *;$p.PortName=$case[0];$r=Get-PcPrintTransport $p $null
 Assert ($r.Probes[0].Port -eq $case[1] -and $r.Probes[0].Target -eq 'printer.test') ('URI endpoint '+$case[0])
}
$p=$printer|Select-Object *;$p.Name='\\PRINT01\Accounts';$r=Get-PcPrintTransport $p $port
Assert ($r.Kind -eq 'Print server' -and $r.Server -eq 'PRINT01' -and $r.Probes.Count -eq 0) 'Shared queues do not probe a guessed physical printer endpoint'
$p=$printer|Select-Object *;$p.PortName='ipp://user:secret@printer.test/queue?token=hidden'
Assert ((Get-PcPrintTransport $p $null).Probes.Count -eq 0) 'Credential-bearing URI not probed'
Assert ((ConvertTo-PcPrintSafePort $p.PortName) -notmatch 'secret|queue|token') 'URI credentials, path and query omitted from configuration snapshots'
Assert ((Get-PcPrintErrorDescription '0x80070005') -match 'Win32 5:') 'Win32 HRESULT decoded without losing raw value'
Assert ((Get-PcPrintErrorDescription '-2147024891') -match 'Win32 5:') 'Signed HRESULT supported'
Assert ((Get-PcPrintErrorDescription '0x80004005') -match 'not identified') 'Other HRESULT families are not truncated into misleading Win32 errors'
Assert ((Get-PcPrintErrorDescription '1' -HResult) -match 'not identified') 'Small HRESULT values are not mistaken for Win32 errors'
Assert ($null -eq (Get-PcPrintErrorDescription '0')) 'Success code is not reported as an error'
$failed=$false;try{$null=ConvertFrom-PcPrintXml '<!DOCTYPE Event [<!ENTITY x SYSTEM "file:///not-read">]><Event>&x;</Event>'}catch{$failed=$true};Assert $failed 'Event XML external entities rejected'
# A loopback-only handshake validates the socket implementation, never an actual printer.
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$listener.Start()
try{
 $localPort=$listener.LocalEndpoint.Port
 $connected=Test-PcPrintEndpoint '127.0.0.1' $localPort -TimeoutMs 1000
 Assert ($connected.Status -eq 'Connected') 'Native endpoint handshake supports IPv4 through a dual-mode socket'
 $accepted=$listener.AcceptTcpClient();$accepted.Close()
}finally{$listener.Stop()}
$refused=Test-PcPrintEndpoint '127.0.0.1' $localPort -TimeoutMs 5000
Assert ($refused.Status -eq 'Refused' -and $refused.SocketError -eq 'ConnectionRefused') ('Native endpoint preserves a typed refusal: '+$refused.Status+' | '+$refused.SocketError+' | '+$refused.Detail)
$script:Mode='Error';$script:ProbeCalls=0
function Get-CimInstance {[CmdletBinding()]param($ClassName,$OperationTimeoutSec);if($script:Mode -eq 'Denied'){throw 'CIM denied'};[pscustomobject]@{Name='Office';WorkOffline=$true;DetectedErrorState=4;PrinterStatus=7;DriverName='Vendor Driver';PortName='IP_192.0.2.10'}}
function Get-PrintJob {[CmdletBinding()]param($PrinterName);if($script:Mode -eq 'Denied'){throw 'Jobs denied'};if($script:Mode -eq 'Quiet'){return};[pscustomobject]@{ID=7;JobStatus='Error';DocumentName='Fixture document';UserName='Fixture';SubmittedTime=[datetime]::UtcNow.AddMinutes(-20);TotalPages=3;PagesPrinted=0};[pscustomobject]@{ID=8;JobStatus='Printed, Retained';SubmittedTime=[datetime]::UtcNow.AddHours(-2)}}
function Get-PrinterPort {[CmdletBinding()]param();if($script:Mode -eq 'Denied'){throw 'Port denied'};[pscustomobject]@{Name='IP_192.0.2.10';PrinterHostAddress='192.0.2.10';Protocol=1;PortNumber=9101;SNMPEnabled=$true;SNMPIndex=1;SNMPCommunity='never export this'}}
function Get-PrinterDriver {[CmdletBinding()]param();if($script:Mode -eq 'Denied'){throw 'Driver denied'};[pscustomobject]@{Name='Vendor Driver';DriverVersion=123;DriverPath='fixture.dll'}}
function Get-Service {[CmdletBinding()]param($Name);if($script:Mode -eq 'Denied'){throw 'Service denied'};[pscustomobject]@{Name='Spooler';DisplayName='Localized Print Spooler';Status='Stopped';StartType='Automatic'}}
function Test-PcPrintEndpoint {param($Target,$Port);$script:ProbeCalls++;[pscustomobject]@{Target=$Target;Port=$Port;Status='Timed out';SocketError='';Detail='Fixture timeout';Milliseconds=2500}}
$script:EventFilters=New-Object 'Collections.Generic.List[object]'
function New-PrintEvent($Id,$Xml,$Message,$Log='Microsoft-Windows-PrintService/Admin'){
 $e=[pscustomobject]@{Id=$Id;Level=2;RecordId=42;TimeCreated=[datetime]::UtcNow.AddMinutes(-2);Message=$Message;LogName=$Log;Xml=$Xml};$e|Add-Member ScriptMethod ToXml {$this.Xml};$e
}
function Get-WinEvent {
 [CmdletBinding()]param($ListLog,$LogName,$FilterHashtable,$MaxEvents,[switch]$Oldest)
 if($script:Mode -eq 'Denied'){throw 'Event access denied'}
 if($ListLog){
  if($ListLog -like '*/Operational'){return [pscustomobject]@{IsEnabled=$false;RecordCount=100}}
  return [pscustomobject]@{IsEnabled=$true;RecordCount=100}
 }
 if($Oldest){return [pscustomobject]@{TimeCreated=[datetime]::UtcNow.AddHours(-2)}}
 $script:EventFilters.Add($FilterHashtable)
 if($script:Mode -eq 'Quiet'){return}
 switch($FilterHashtable.LogName){
  'Microsoft-Windows-PrintService/Admin'{
   New-PrintEvent 372 '<Event><UserData><PrintFailure xmlns="test"><PrinterName>Office</PrinterName><JobId>7</JobId><ErrorCode>0x80070005</ErrorCode></PrintFailure></UserData></Event>' 'Localized failure text'
   New-PrintEvent 372 '<Event><EventData><Data Name="PrinterName">Other queue</Data><Data Name="UserName">Office</Data><Data Name="JobId">7</Data></EventData></Event>' 'Other queue failure'
   New-PrintEvent 372 '<Event><EventData /></Event>' 'Office printer had a failure (possible name match only)'
   New-PrintEvent 372 '<broken>' 'Invalid XML'
  }
  'Application'{New-PrintEvent 1000 '<Event><EventData><Data Name="AppName">PrintIsolationHost.exe</Data><Data Name="ModuleName">fixture.dll</Data></EventData></Event>' 'Print isolation crash' 'Application'}
  'System'{New-PrintEvent 7031 '<Event><EventData><Data Name="param1">Localized Print Spooler</Data></EventData></Event>' 'Service stopped' 'System'}
 }
}
$snapshot=Get-PcPrinterDiagnosis $printer
Assert (@($snapshot.Results|Where-Object Title -match 'Job 8.*pending').Count -eq 0) 'Retained printed jobs are not misreported as pending'
Assert ($script:ProbeCalls -eq 1) 'Only one established configured endpoint tested'
Assert (@($snapshot.Results|Where-Object {$_.Title -match 'not running' -and $_.Level -eq 'Observed'}).Count -eq 1) 'Stopped spooler is an observed current condition'
Assert (@($snapshot.Results|Where-Object Title -eq 'Device condition: No paper').Count -eq 1) 'CIM hardware condition combined with PrintManagement status'
Assert (@($snapshot.Results|Where-Object Level -eq 'Likely').Count -eq 1) 'TCP failure is a likely cause, not a confirmed hardware verdict'
Assert ($snapshot.Events.Count -eq 4) 'Other printer events excluded even when job ID and user/name text overlap; process/service context retained'
Assert (@($snapshot.Events|Where-Object {$_.JobId -eq 7 -and $_.CurrentJobIdMatch}).Count -eq 1) 'Named job ID correlation retained with printer-name evidence'
Assert (@($snapshot.Events|Where-Object Match -like 'Message text*').Count -eq 1) 'Message-only matches are explicitly weaker evidence'
Assert (@($snapshot.Coverage|Where-Object Status -eq 'Disabled').Count -eq 1) 'Disabled operational log is reported, not enabled'
Assert (@($snapshot.Coverage|Where-Object {$_.Source -like '*/Admin' -and $_.Status -eq 'Limited' -and $_.Detail -match 'skipped: 1'}).Count -eq 1) 'Retention and malformed-event gaps are retained'
Assert (($snapshot|ConvertTo-Json -Depth 15) -notmatch 'never export this') 'SNMP community excluded from snapshot and export'
Assert ($script:EventFilters[0].StartTime -and $script:EventFilters[0].EndTime) 'Event queries use fixed time boundaries'
# Every source can fail independently without producing a false clean result.
$script:Mode='Denied';$normal=$printer|Select-Object *;$normal.PrinterStatus='Normal'
$denied=Get-PcPrinterDiagnosis $normal
Assert (@($denied.Results|Where-Object Level -eq 'Unknown').Count -eq 1) 'Unavailable evidence remains unknown'
Assert (@($denied.Coverage|Where-Object Status -eq 'Unavailable').Count -ge 5) 'Per-source access/cmdlet failures preserved'
# Shared queues avoid direct probes and expose the server-side coverage boundary.
$script:Mode='Quiet';$remote=$printer|Select-Object *;$remote.Name='\\PRINT01\Accounts';$before=$script:ProbeCalls
$remoteReport=Get-PcPrinterDiagnosis $remote
Assert ($script:ProbeCalls -eq $before -and @($remoteReport.Results|Where-Object Title -eq 'Print-server evidence may be required').Count -eq 1) 'Client diagnosis does not claim visibility into remote print server'
# Capture report commands to validate refresh uses fresh queue settings, not the saved sanitized snapshot.
$script:MenuChoices=[Collections.Generic.Queue[string]]::new();foreach($value in @('T','Back')){$script:MenuChoices.Enqueue($value)}
function Show-PcMenu {param($Title,$Items,$State,[switch]$Filterable,$HeaderLines,$Commands);$v=$script:MenuChoices.Dequeue();if($v -eq 'Back'){return [pscustomobject]@{Action='Back'}};[pscustomobject]@{Action='Command';Command=$v}}
function Get-PcPrinters {$p=$printer|Select-Object *;$p.PortName='NewPort';$p}
$original=${function:Get-PcPrinterDiagnosis}
function Get-PcPrinterDiagnosis {param($Printer,$Hours);$script:RefreshedPort=$Printer.PortName;$snapshot}
Show-PcPrinterDiagnosis $snapshot
Assert ($script:RefreshedPort -eq 'NewPort') 'Refresh fetches current queue configuration'
Set-Item Function:Get-PcPrinterDiagnosis $original
# Default selection is current-account metadata; it never changes the chosen record or Windows default.
$script:DefaultMode='Read';$script:DefaultName='office'
function Get-CimInstance {
 [CmdletBinding()]param($ClassName,$Filter,$OperationTimeoutSec)
 $script:DefaultFilter=$Filter
 if($script:DefaultMode -eq 'Unavailable'){throw 'Default lookup denied'}
 if($script:DefaultMode -eq 'None'){return}
 if($script:DefaultMode -eq 'Ambiguous'){[pscustomobject]@{Name='Other'}}
 [pscustomobject]@{Name=$script:DefaultName}
}
$queues=@([pscustomobject]@{Name='Virtual PDF';PrinterStatus='Normal';DriverName='PDF'},[pscustomobject]@{Name='Office';PrinterStatus='Normal';DriverName='Vendor'})
$selected=New-PcPrinterSelection $queues
Assert ($script:DefaultFilter -eq 'Default = TRUE') 'Default query uses Windows current-account default metadata'
Assert ($selected.State.SelectedId -eq '1' -and $selected.Items[1].Label -eq '[Default] Office') 'Default printer is marked and initially highlighted with case-insensitive exact matching'
Assert ($selected.Items[0].Label -eq 'Virtual PDF' -and $selected.Items[1].Record.Name -eq 'Office') 'Queue order, original identity and alternative choices remain intact'
$script:DefaultName='Not visible';$selected=New-PcPrinterSelection $queues
Assert (-not $selected.State.ContainsKey('SelectedId') -and $selected.Header -match 'not in the visible list') 'Invisible default is explained without choosing a different queue as default'
foreach($mode in @('None','Ambiguous','Unavailable')){
 $script:DefaultMode=$mode;$selected=New-PcPrinterSelection $queues
 Assert ($selected.Default.Status -eq $mode -and -not $selected.State.ContainsKey('SelectedId') -and @($selected.Items|Where-Object Label -like '[[]Default[]]*').Count -eq 0) ('No guessed default for '+$mode)
}
$script:DefaultMode='Read';$selected=New-PcPrinterSelection @()
Assert ($selected.Items.Count -eq 0 -and -not $selected.State.ContainsKey('SelectedId')) 'An empty visible queue list has no initial selection'
$category=Get-NetworkCategories|Where-Object Id -eq 'printing'
Assert ($category.Checks[0] -eq 'printer-diagnosis') 'Diagnosis is first in Printing'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Printer-Diagnostics.ps1'))
$embedded=[regex]::Match($source,'(?s)# BEGIN PRINTER DIAGNOSTICS\r?\n(.*?)\r?\n# END PRINTER DIAGNOSTICS').Groups[1].Value
$moduleTokens=$null;$moduleErrors=$null
$moduleAst=[Management.Automation.Language.Parser]::ParseInput($module,[ref]$moduleTokens,[ref]$moduleErrors)
$mutators=@($moduleAst.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -match '^(Set-Printer|Remove-PrintJob|Suspend-PrintJob|Resume-PrintJob|Restart-Service|Start-Service|Clear-EventLog|Write-Printer)$'},$true))
Assert ($mutators.Count -eq 0) 'Diagnosis contains no print/job/service mutation commands'
Assert (($embedded -replace '\r\n',"`n").TrimEnd() -ceq ($module -replace '\r\n',"`n").TrimEnd()) 'Embedded printer module matches source'
Assert ((Get-FileHash (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1')).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../win/index.html')).Hash) 'Published endpoint matches toolkit'
Write-Output 'Printer diagnostic tests passed; printer and event queries mocked; endpoint implementation tested only on loopback.'
