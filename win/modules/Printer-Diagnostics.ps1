# Read-only printer diagnosis. Network checks send TCP handshakes, never print data.
function New-PcPrintFinding($Level,$Title,$Evidence,$NextCheck) {
 [pscustomobject]@{Level=$Level;Title=$Title;Evidence=$Evidence;NextCheck=$NextCheck}
}
function New-PcPrintCoverage($Source,$Status,$Detail,$Count=0) {
 [pscustomobject]@{Source=$Source;Status=$Status;Count=$Count;Detail=$Detail}
}
function Get-PcPrintTransport($Printer,$Port) {
 $name=[string]$Printer.Name;$portName=[string]$Printer.PortName
 if($name -match '^\\\\([^\\]+)\\(.+)$'){
  return [pscustomobject]@{Kind='Print server';Server=$Matches[1];Probes=@();Note='Connected shared queue. Local evidence does not expose server-side jobs, logs or the physical printer port. Investigate on the named print server; no automatic server probes.'}
 }
 if([string]$Printer.Type -eq 'Connection'){return [pscustomobject]@{Kind='Print server';Server='';Probes=@();Note='Connected queue; server endpoint not established. Local logs may omit the failure on the print server.'}}
 if($portName -match '^(?i)WSD-' -or [string]$Port.PortMonitor -match '(?i)WSD') {return [pscustomobject]@{Kind='WSD';Server='';Probes=@();Note='WSD discovery/device status is not a RAW TCP port. No port 9100 assumption; verify discovery and the device panel.'}}
 $uri=$null
 if([uri]::TryCreate($portName,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('ipp','ipps','http','https')){
  if($uri.UserInfo){return [pscustomobject]@{Kind='URI with credentials';Server='';Probes=@();Note='Embedded URI credentials: endpoint probe skipped.'}}
  $number=$uri.Port;if($number -lt 1){$number=if($uri.Scheme -in @('ipp','ipps')){631}elseif($uri.Scheme -eq 'https'){443}else{80}}
  return [pscustomobject]@{Kind=($uri.Scheme.ToUpperInvariant());Server='';Probes=@([pscustomobject]@{Target=$uri.DnsSafeHost;Port=$number});Note='URI TCP endpoint only; IPP, HTTP authentication, TLS and application responses are not tested.'}
 }
 if($Port.PrinterHostAddress){
  $protocol=[string]$Port.Protocol;$number=0
  if($protocol -in @('2','LPR')){$kind='LPR';$number=515}
  elseif($protocol -in @('1','RAW')){$kind='RAW';$null=[int]::TryParse([string]$Port.PortNumber,[ref]$number)}
  else{return [pscustomobject]@{Kind='Unknown TCP protocol';Server='';Probes=@();Note='Host known but protocol is not recognized. No port is guessed.'}}
  $probes=@();if($number -ge 1 -and $number -le 65535){$probes=@([pscustomobject]@{Target=[string]$Port.PrinterHostAddress;Port=$number})}
  return [pscustomobject]@{Kind=$kind;Server='';Probes=$probes;Note='Only the configured RAW port or standard LPR port is checked. A successful handshake does not prove that the printer can render or print a job.'}
 }
 $kind=if($portName -match '^(?i)(USB\d+|LPT\d+:?|COM\d+:?)$'){'Local device'}elseif($portName -match '^(?i)(FILE:|PORTPROMPT:|NUL:)$'){'File / virtual port'}else{'Unknown / pooled port'}
 [pscustomobject]@{Kind=$kind;Server='';Probes=@();Note='No established network endpoint. USB/device connectivity, virtual output and pooled/custom ports require their own investigation.'}
}
function ConvertTo-PcPrintSafePort([string]$Name) {
 $uri=$null
 if([uri]::TryCreate($Name,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('ipp','ipps','http','https')){return ($uri.Scheme+'://'+$uri.DnsSafeHost+$(if($uri.Port -gt 0){':'+$uri.Port}else{''})+'/[path and credentials omitted]')}
 return $Name
}
function Test-PcPrintEndpoint {
 param([string]$Target,[ValidateRange(1,65535)][int]$Port,[ValidateRange(100,10000)][int]$TimeoutMs=2500)
 Test-NetworkTarget $Target
 $client=$null
 try{if([Net.Sockets.Socket]::OSSupportsIPv6){$client=[Net.Sockets.TcpClient]::new([Net.Sockets.AddressFamily]::InterNetworkV6);$client.Client.DualMode=$true}else{$client=[Net.Sockets.TcpClient]::new()}}catch{if($client){$client.Close()};$client=[Net.Sockets.TcpClient]::new()}
 $pending=$null;$watch=[Diagnostics.Stopwatch]::StartNew();$status='Failed';$detail='';$code=''
 try{
  $pending=$client.BeginConnect($Target,$Port,$null,$null)
  if(-not $pending.AsyncWaitHandle.WaitOne($TimeoutMs)){$status='Timed out';$detail='Connection timed out, including name resolution.'}
  else{$client.EndConnect($pending);$status='Connected';$detail='TCP handshake succeeded; printing/application health is not established.'}
 }catch{
  $detail=$_.Exception.Message;$cause=$_.Exception
  while($cause -and -not ($cause -is [Net.Sockets.SocketException])){$cause=$cause.InnerException}
  if($cause){$code=[string]$cause.SocketErrorCode;$status=switch($code){'HostNotFound'{'DNS failure'} 'NoData'{'DNS failure'} 'TryAgain'{'DNS failure'} 'ConnectionRefused'{'Refused'} default{'Failed'}}}
 }finally{if($pending){$pending.AsyncWaitHandle.Close()};$client.Close();$watch.Stop()}
 [pscustomobject]@{Target=$Target;Port=$Port;Status=$status;SocketError=$code;Detail=$detail;Milliseconds=$watch.ElapsedMilliseconds}
}
function ConvertFrom-PcPrintXml([string]$Text) {
 if($Text.Length -gt 1MB){throw 'Event XML exceeds 1 MiB.'}
 $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=1MB
 $inputReader=[IO.StringReader]::new($Text);$reader=$null
 try{
  $reader=[Xml.XmlReader]::Create($inputReader,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader);$data=[ordered]@{};$index=0
  foreach($node in $doc.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"] | /*[local-name()="Event"]/*[local-name()="UserData"]//*[not(*)]')){
   $index++;$key=if($node.HasAttribute('Name')){$node.GetAttribute('Name')}elseif($node.LocalName -ne 'Data'){$node.LocalName}else{'Data'+$index}
   if($data.Contains($key)){$key+='_'+$index};$data[$key]=$node.InnerText
  }
  [pscustomobject]$data
 }finally{if($reader){$reader.Dispose()};$inputReader.Dispose()}
}
function Get-PcPrintErrorDescription([string]$Value,[switch]$HResult) {
 $number=[uint32]0;$text=$Value.Trim()
 try{
  if($text -match '^0x[0-9a-fA-F]{1,8}$'){$number=[Convert]::ToUInt32($text.Substring(2),16)}
  elseif($text -match '^-?\d{1,10}$'){$signed=[long]::Parse($text);if($signed -lt [int]::MinValue -or $signed -gt [uint32]::MaxValue){return $null};$number=if($signed -lt 0){[uint32]($signed+4294967296)}else{[uint32]$signed}}else{return $null}
 }catch{return $null}
 if($number -eq 0){return $null}
 $code=$null
 if($number -le 65535 -and -not $HResult){$code=[int]$number}
 elseif(($number -band [uint32]4294901760) -eq [uint32]2147942400){$code=[int]($number -band 65535)}
 if($null -eq $code){return ('Raw code '+$text+'; not identified as a Win32 code or HRESULT_FROM_WIN32.')}
 $description=([ComponentModel.Win32Exception]::new($code)).Message
 return ($text+' | Win32 '+$code+': '+$description+' (meaning depends on the failing operation)')
}
function Get-PcPrinterEvents {
 param($Printer,$Spooler,[datetime]$StartUtc,[datetime]$EndUtc,[ValidateRange(1,500)][int]$Limit=200,[object[]]$Jobs=@())
 $events=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
 $aliases=@([string]$Printer.Name);if([string]$Printer.Name -match '^\\\\[^\\]+\\(.+)$'){$aliases+=$Matches[1]}
 $sources=@(
  @{Log='Microsoft-Windows-PrintService/Admin';Provider='Microsoft-Windows-PrintService';Ids=@();Kind='Print'},
  @{Log='Microsoft-Windows-PrintService/Operational';Provider='Microsoft-Windows-PrintService';Ids=@();Kind='Print'},
  @{Log='Application';Provider='Application Error','Windows Error Reporting';Ids=@(1000,1001);Kind='Crash'},
  @{Log='System';Provider='Service Control Manager';Ids=@(7000,7023,7031,7034);Kind='Service'}
 )
 foreach($source in $sources){
  try{
   $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
   if(-not $log.IsEnabled){$coverage.Add((New-PcPrintCoverage $source.Log 'Disabled' 'Channel disabled. Past failures cannot be recovered by enabling it now.'));continue}
   if($log.RecordCount -eq 0){$coverage.Add((New-PcPrintCoverage $source.Log 'Empty' 'No retained events.'));continue}
   $oldest=@(Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop)
   $gap=$oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $StartUtc
   $filter=@{LogName=$source.Log;ProviderName=$source.Provider;StartTime=$StartUtc;EndTime=$EndUtc};if($source.Ids.Count){$filter.Id=$source.Ids}
   $errors=@();$raw=@(Get-WinEvent -FilterHashtable $filter -MaxEvents $Limit -ErrorAction SilentlyContinue -ErrorVariable errors)
   $unexpected=@($errors|Where-Object {$_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound'});if($unexpected.Count){throw $unexpected[0]}
   $bad=0;$bytes=0;$limited=$false;$retained=0
   foreach($event in $raw){
    try{
     $xml=$event.ToXml();$bytes+=[Text.Encoding]::UTF8.GetByteCount($xml);if($bytes -gt 4MB){$limited=$true;break}
     $data=ConvertFrom-PcPrintXml $xml;$message='';try{$message=[string]$event.Message}catch{$message='[Rendered message unavailable; inspect XML.]'}
     $match='';$values=@($data.PSObject.Properties|ForEach-Object {[string]$_.Value})
     if($source.Kind -eq 'Print'){
      $printerFields=@($data.PSObject.Properties|Where-Object Name -Match '^(?i)(PrinterName|Printer|QueueName|PrintQueue|DeviceName)$'|ForEach-Object {[string]$_.Value})
      foreach($alias in $aliases){
       if($printerFields -contains $alias){$match='Structured printer-name field';break}
       # An explicit different queue overrides coincidental user/document/message text.
       if($printerFields.Count){continue}
       if($values -contains $alias){$match='Structured value only (possible match)';break}
       if($alias.Length -ge 3 -and $message -match ('(?i)(?<![\p{L}\p{N}_])'+[regex]::Escape($alias)+'(?![\p{L}\p{N}_])')){$match='Message text only (possible match)'}
      }
     }elseif($source.Kind -eq 'Crash'){
      if(($values -join ' ')+' '+$message -match '(?i)(?<![a-z0-9_])(spoolsv|splwow64|PrintIsolationHost)\.exe(?![a-z0-9_])'){$match='Local print-process context (not printer-specific)'}
     }else{
      $names=@('Spooler','Print Spooler');if($Spooler.DisplayName){$names+=[string]$Spooler.DisplayName}
      if(@($values|Where-Object {$_ -in $names}).Count){$match='Local spooler service context (not printer-specific)'}
     }
     if(-not $match){continue}
     $codes=New-Object 'Collections.Generic.List[string]'
     foreach($p in $data.PSObject.Properties){if($p.Name -match '^(?i)(ErrorCode|Win32Error|Win32ErrorCode|HRESULT|HResult|ResultCode)$'){$decoded=Get-PcPrintErrorDescription ([string]$p.Value) -HResult:($p.Name -eq 'HRESULT');if($decoded){$codes.Add($decoded)}}}
     if(-not $codes.Count -and $message -match '(?i)Win32[^:\r\n]*:\s*(0x[0-9a-f]+|-?\d+)'){$decoded=Get-PcPrintErrorDescription $Matches[1];if($decoded){$codes.Add($decoded)}}
     $jobId=$null
     foreach($p in $data.PSObject.Properties){if($p.Name -match '^(?i)(JobId|JobIdentifier|JobNumber)$'){$number=0;if([int]::TryParse([string]$p.Value,[ref]$number)){$jobId=$number;break}}}
     $currentJobMatch=$null -ne $jobId -and @($Jobs|Where-Object ID -EQ $jobId).Count -gt 0
     $events.Add([pscustomobject]@{JobId=$jobId;CurrentJobIdMatch=$currentJobMatch;Log=$source.Log;Id=$event.Id;RecordId=$event.RecordId;TimeUtc=$event.TimeCreated.ToUniversalTime().ToString('o');Level=$event.Level;Kind=$source.Kind;Match=$match;Codes=@($codes.ToArray());Fields=$data;Message=$message;Xml=$xml});$retained++
    }catch{$bad++}
   }
   $status=if($raw.Count -ge $Limit -or $gap -or $limited){'Limited'}elseif($bad){'Partial'}elseif(-not $raw.Count){'Empty'}else{'Read'}
   $coverage.Add((New-PcPrintCoverage $source.Log $status ("Newest $Limit candidates before correlation; matched $retained. Retention gap: $gap. Malformed/oversized events skipped: $bad. 4 MiB XML budget. Only local retained logs; not a complete history.") $raw.Count))
  }catch{$coverage.Add((New-PcPrintCoverage $source.Log 'Unavailable' $_.Exception.Message))}
 }
 [pscustomobject]@{Events=@($events.ToArray()|Sort-Object TimeUtc -Descending);Coverage=@($coverage.ToArray())}
}
function Get-PcPrinterDiagnosis {
 param($Printer,[ValidateRange(1,168)][int]$Hours=24)
 $end=[datetime]::UtcNow;$start=$end.AddHours(-$Hours);$findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
 $cim=$null;$jobs=@();$port=$null;$driver=$null;$spooler=$null;$probes=@()
 try{
  $cim=@(Get-CimInstance -ClassName Win32_Printer -OperationTimeoutSec 10 -ErrorAction Stop|Where-Object Name -EQ $Printer.Name|Select-Object Name,WorkOffline,PrinterStatus,DetectedErrorState,ExtendedDetectedErrorState,ExtendedPrinterStatus,PrintProcessor,PrintJobDataType,DriverName,PortName)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'CIM printer status' $(if($cim){'Read'}else{'Absent'}) 'Combines CIM status with the PrintManagement queue; no silent fallback.' $(if($cim){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'CIM printer status' 'Unavailable' $_.Exception.Message))}
 try{$jobs=@(Get-PrintJob -PrinterName $Printer.Name -ErrorAction Stop|Select-Object -First 101|Select-Object ID,DocumentName,UserName,JobStatus,SubmittedTime,Size,TotalPages,PagesPrinted);$coverage.Add((New-PcPrintCoverage 'Print jobs' $(if($jobs.Count -gt 100){'Limited'}elseif($jobs.Count){'Read'}else{'Empty'}) 'Newest/order as returned by Windows; maximum 100 jobs. Current user may not see other users jobs.' $jobs.Count));$jobs=@($jobs|Select-Object -First 100)}catch{$coverage.Add((New-PcPrintCoverage 'Print jobs' 'Unavailable' $_.Exception.Message))}
 try{
  $port=@(Get-PrinterPort -ErrorAction Stop|Where-Object Name -EQ $Printer.PortName|Select-Object Name,Description,PortMonitor,PrinterHostAddress,PortNumber,Protocol,SNMPEnabled,SNMPIndex,LprQueueName)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'Printer port' $(if($port){'Read'}else{'Absent'}) 'Exact port match only; pooled/custom ports may not resolve. SNMP community values excluded.' $(if($port){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'Printer port' 'Unavailable' $_.Exception.Message))}
 try{
  $driver=@(Get-PrinterDriver -ErrorAction Stop|Where-Object Name -EQ $Printer.DriverName|Select-Object Name,Manufacturer,PrinterEnvironment,MajorVersion,DriverVersion,InfPath,DriverPath,ConfigFile,PrintProcessor)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'Printer driver' $(if($driver){'Read'}else{'Absent'}) 'Local driver inventory only; presence/version alone does not establish a working driver.' $(if($driver){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'Printer driver' 'Unavailable' $_.Exception.Message))}
 try{$spooler=Get-Service Spooler -ErrorAction Stop|Select-Object Name,DisplayName,Status,StartType;$coverage.Add((New-PcPrintCoverage 'Local spooler' 'Read' 'Current service state, not the state at failure.' 1))}catch{$coverage.Add((New-PcPrintCoverage 'Local spooler' 'Unavailable' $_.Exception.Message))}
 $transport=Get-PcPrintTransport $Printer $port
 foreach($endpoint in $transport.Probes){
  try{$probes+=Test-PcPrintEndpoint $endpoint.Target $endpoint.Port;$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Read' 'One bounded TCP handshake; includes name resolution. Does not send a test page.' 1))}catch{$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Unavailable' $_.Exception.Message))}
 }
 if(-not $transport.Probes.Count){$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Not tested' $transport.Note))}
 if($spooler -and [string]$spooler.Status -ne 'Running'){$findings.Add((New-PcPrintFinding 'Observed' 'Local Print Spooler is not running' ([string]$spooler.Status) 'Review service failures below. Use the existing confirmed start/restart action if appropriate.'))}
 $status=[string]$Printer.PrinterStatus
 if($status -match '(?i)(Paused|Error|PaperJam|PaperOut|PaperProblem|Offline|OutputBinFull|NotAvailable|NoToner|UserIntervention|OutOfMemory|DoorOpen|ServerUnknown)'){$findings.Add((New-PcPrintFinding 'Reported' 'Windows reports a printer condition' $status 'Check the printer panel and associated job/event details; device status may be stale.'))}
 if($cim.WorkOffline){$findings.Add((New-PcPrintFinding 'Observed' 'Queue is configured to work offline' 'Win32_Printer.WorkOffline=True' 'Review the queue offline setting and device connectivity.'))}
 $states=@{3='Low paper';4='No paper';5='Low toner';6='No toner';7='Door open';8='Paper jam';9='Offline';10='Service requested';11='Output bin full'}
 if($cim -and $states.ContainsKey([int]$cim.DetectedErrorState)){$findings.Add((New-PcPrintFinding 'Reported' ('Device condition: '+$states[[int]$cim.DetectedErrorState]) ('CIM DetectedErrorState='+$cim.DetectedErrorState) 'Verify on the device panel. Windows/driver status may be stale; low supplies need not stop printing.'))}
 foreach($job in $jobs){
  if([string]$job.JobStatus -match '(?i)(Error|Paused|Offline|Blocked|PaperOut|UserIntervention)'){$findings.Add((New-PcPrintFinding 'Reported' ('Job '+$job.ID+' reports '+$job.JobStatus) ('Submitted: '+$job.SubmittedTime+' | Pages: '+$job.PagesPrinted+'/'+$job.TotalPages) 'Inspect matching event evidence. A failed job flag alone does not identify the cause.'))}
  elseif($job.SubmittedTime -and ([string]$job.JobStatus -notmatch '(?i)(Printed|Deleted|Completed|Retained)') -and $job.SubmittedTime.ToUniversalTime() -lt $end.AddMinutes(-15)){$findings.Add((New-PcPrintFinding 'Context' ('Job '+$job.ID+' has been pending for over 15 minutes') ('Status: '+$job.JobStatus+' | Submitted: '+$job.SubmittedTime) 'Review size, page progress and earlier jobs. Age alone does not prove a blocked queue.'))}
 }
 foreach($probe in $probes){
  $evidence=$probe.Target+':'+$probe.Port+' | '+$probe.Status+' | '+$probe.SocketError+' | '+$probe.Detail
  if($probe.Status -ne 'Connected'){$findings.Add((New-PcPrintFinding 'Likely' 'Configured printing endpoint could not be reached' $evidence 'Verify the configured address, DNS, power and network/firewall path. A timeout does not identify which device is at fault.'))}
  else{$findings.Add((New-PcPrintFinding 'Context' 'Printing endpoint accepts TCP connections' $evidence 'If printing still fails, inspect job, rendering and device errors; an open port does not prove printing works.'))}
 }
 if($port.SNMPEnabled){$findings.Add((New-PcPrintFinding 'Context' 'SNMP status monitoring is enabled' ('Device index: '+$port.SNMPIndex) 'If Windows says offline while the endpoint responds, verify SNMP monitoring against device settings. This is a hypothesis; SNMP was not queried or changed.'))}
 if($transport.Kind -eq 'Print server'){$findings.Add((New-PcPrintFinding 'Context' 'Print-server evidence may be required' ($transport.Server+' | '+$transport.Note) 'Run this diagnostic on the print server for its local queue and logs. A client report cannot establish the server-side cause.'))}
 if(-not $driver -and @($coverage|Where-Object {$_.Source -eq 'Printer driver' -and $_.Status -eq 'Absent'}).Count){$findings.Add((New-PcPrintFinding 'Context' 'Configured driver was not found in local inventory' ([string]$Printer.DriverName) 'Verify the driver on the machine that hosts this queue. This does not prove the driver is missing on a print server.'))}
 $history=Get-PcPrinterEvents $Printer $spooler $start $end -Jobs $jobs;foreach($c in $history.Coverage){$coverage.Add($c)}
 foreach($event in $history.Events){
  if($event.Kind -eq 'Print' -and $event.Level -in @(1,2,3)){
   $level=if($event.Match -eq 'Structured printer-name field'){'Reported'}else{'Context'}
   $findings.Add((New-PcPrintFinding $level ('Print failure/warning event '+$event.Id) ($event.TimeUtc+' | '+$event.Log+'#'+$event.RecordId+' | '+$event.Match+' | '+($event.Codes -join '; ')+' | '+$event.Message) 'Open the event evidence for the original Windows message and XML. Verify job/time; name matching is not definitive job correlation.'))
  }elseif($event.Kind -ne 'Print'){$findings.Add((New-PcPrintFinding 'Context' ('Local '+$event.Kind.ToLowerInvariant()+' event '+$event.Id) ($event.TimeUtc+' | '+$event.Log+'#'+$event.RecordId+' | '+$event.Message) 'Review failing component/module and timing; this event is not attributed to this printer or driver automatically.'))}
 }
 if(-not @($findings|Where-Object Level -in @('Likely','Reported','Observed')).Count){$findings.Add((New-PcPrintFinding 'Unknown' 'No specific cause established from the available evidence' 'Review coverage and source data; a normal status or empty queue is not proof of successful printing.' 'Reproduce one failure, note the exact time/job, and refresh. Check device and print-server evidence where applicable.'))}
 $safePrinter=$Printer|Select-Object Name,Type,PrinterStatus,DriverName,PortName,Shared;$safePrinter.PortName=ConvertTo-PcPrintSafePort $safePrinter.PortName
 if($port){$port.Name=ConvertTo-PcPrintSafePort $port.Name};if($cim){$cim.PortName=ConvertTo-PcPrintSafePort $cim.PortName}
 [pscustomobject]@{PrinterName=$Printer.Name;Hours=$Hours;StartUtc=$start.ToString('o');EndUtc=$end.ToString('o');CapturedUtc=[datetime]::UtcNow.ToString('o');Printer=$safePrinter;CimPrinter=$cim;Jobs=$jobs;Port=$port;Driver=$driver;Spooler=$spooler;Transport=$transport;Probes=$probes;Events=$history.Events;Results=@($findings.ToArray());Coverage=@($coverage.ToArray());Note='Live local evidence and review leads, not a guaranteed root cause. Event names can be ambiguous and historical job IDs reused. Remote server/device-only failures, disabled/rotated logs and driver status gaps may hide the cause. No settings/jobs/logs are changed; no test page is sent. JSON export includes document names, users and event text. URI paths/credentials and SNMP communities are excluded from configuration snapshots; event/job text may still contain sensitive data.'}
}
function Show-PcPrinterDiagnosis($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$f=$Snapshot.Results[$i];$color=switch($f.Level){'Reported'{'Red'} 'Observed'{'Yellow'} 'Likely'{'Yellow'} 'Unknown'{'Magenta'} default{'Gray'}};[pscustomobject]@{Id=[string]$i;Label=('['+$f.Level+'] '+$f.Title);Detail=$f.Evidence;LabelParts=@([pscustomobject]@{Text=('['+$f.Level+'] '+$f.Title);Color=$color});Record=$f}})
  $choice=Show-PcMenu -Title 'Printer diagnosis (read only)' -Items $rows -State $state -Filterable -HeaderLines @(('Printer: '+$Snapshot.PrinterName+' | Connection: '+$Snapshot.Transport.Kind),('UTC: '+$Snapshot.StartUtc+' to '+$Snapshot.EndUtc),'Reported: Windows/device signal | Observed: current state | Likely: inference | Context: check relevance.','R: coverage | D: jobs/config/events | E: export JSON/CSV | T: refresh') -Commands @{R='Coverage';D='Source data';E='Export';T='Refresh'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|Format-List *|Out-String|ForEach-Object {Write-Host ($_ -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Wait-PcMenuReturn;continue}
  switch($choice.Command){
   'R'{$Snapshot.Coverage|Format-Table -Wrap|Out-String|ForEach-Object {Write-Host ($_ -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Write-Host $Snapshot.Note;Wait-PcMenuReturn}
   'D'{($Snapshot|Select-Object Printer,CimPrinter,Jobs,Port,Driver,Spooler,Transport,Probes,Events|ConvertTo-Json -Depth 12)|Out-Host;Wait-PcMenuReturn}
   'E'{Write-Host 'JSON includes job/document/user names, Windows messages and XML; choose an appropriate local destination.';Export-PcSearchResults $Snapshot;Wait-PcMenuReturn}
   'T'{try{$fresh=@(Get-PcPrinters|Where-Object Name -EQ $Snapshot.PrinterName)|Select-Object -First 1;if(-not $fresh){throw 'Selected printer is no longer visible.'};$Snapshot=Get-PcPrinterDiagnosis -Printer $fresh -Hours $Snapshot.Hours}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}}
  }
 }
}
function New-PcPrinterSelection {
 param([object[]]$Printers)
 $default=[pscustomobject]@{Name='';Status='None';Detail='No default printer reported for the current Windows account.'}
 try{
  $matches=@(Get-CimInstance -ClassName Win32_Printer -Filter 'Default = TRUE' -OperationTimeoutSec 10 -ErrorAction Stop|Select-Object -First 2 -Property Name)
  if($matches.Count -eq 1 -and -not [string]::IsNullOrWhiteSpace($matches[0].Name)){$default.Name=[string]$matches[0].Name;$default.Status='Read';$default.Detail='Windows default printer for the current account; queried at selection time.'}
  elseif($matches.Count){$default.Status='Ambiguous';$default.Detail='Default-printer query returned ambiguous data; no queue is assumed default.'}
 }catch{$default.Status='Unavailable';$default.Detail=$_.Exception.Message}
 $state=@{};$found=$false
 $rows=@(for($i=0;$i -lt $Printers.Count;$i++){
  $p=$Printers[$i];$isDefault=$default.Status -eq 'Read' -and [string]::Equals([string]$p.Name,$default.Name,[StringComparison]::OrdinalIgnoreCase)
  if($isDefault -and -not $found){$state.SelectedId=[string]$i;$found=$true}
  [pscustomobject]@{Id=[string]$i;Label=($(if($isDefault){'[Default] '}else{''})+$p.Name);Detail=([string]$p.PrinterStatus+' | '+$p.DriverName);Record=$p}
 })
 $header=switch($default.Status){
  'Read'{'Default printer for current account: '+$default.Name+$(if(-not $found){' (not in the visible list)'}else{''})}
  'None'{'No default printer reported for the current account; choose a queue.'}
  'Ambiguous'{'Default printer is ambiguous; choose a queue.'}
  default{'Default printer could not be determined; choose a queue.'}
 }
 [pscustomobject]@{Items=$rows;State=$state;Default=$default;Header=$header}
}
function Start-PcPrinterDiagnosis {
 try{
  $inventoryError=''
  try{$printers=@(Get-PcPrinters)}catch{
   $inventoryError=$_.Exception.Message
   Write-Warning ('PrintManagement inventory failed; attempting CIM queue names: '+$inventoryError)
   $printers=@(Get-CimInstance -ClassName Win32_Printer -OperationTimeoutSec 10 -ErrorAction Stop|Select-Object Name,PrinterStatus,DriverName,PortName,Shared)
  }
  $selection=New-PcPrinterSelection $printers
  $choice=Show-PcMenu -Title 'Select printer to diagnose' -Items $selection.Items -State $selection.State -Filterable -HeaderLines @($selection.Header,'Printers visible to the current account; elevation may change connected queues. Arrows + Enter: choose.')
  if($choice.Action -ne 'Select'){return}
  $time=Read-PcCategoryMenu -Title 'Printer diagnosis lookback' -Items @((New-PcMenuItem '1' 'Last 24 hours'),(New-PcMenuItem '2' 'Last hour'),(New-PcMenuItem '3' 'Last 7 days')) -State @{}
  $hours=switch($time){'1'{24} '2'{1} '3'{168} default{return}}
  Write-Host 'Reading queue, device status and retained local events; probing only an established configured TCP endpoint...' -ForegroundColor Cyan
  $report=Get-PcPrinterDiagnosis -Printer $choice.Item.Record -Hours $hours
  $report|Add-Member NoteProperty DefaultPrinter $selection.Default
  $report.Coverage+=New-PcPrintCoverage 'Current-account default printer' $selection.Default.Status $selection.Default.Detail $(if($selection.Default.Status -eq 'Read'){1}else{0})
  if($inventoryError){$report.Coverage+=New-PcPrintCoverage 'PrintManagement queue inventory' 'Unavailable' ($inventoryError+' | Queue selected from CIM fallback.')}
  Show-PcPrinterDiagnosis $report
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{
  Write-Warning $_.Exception.Message
  try{$service=Get-Service Spooler -ErrorAction Stop;Write-Host ('Local spooler: '+$service.Status);if([string]$service.Status -ne 'Running'){Write-Warning 'A stopped/paused spooler blocks local printing and can prevent queue enumeration. Review service failures and the existing confirmed start/restart action.'}}catch{Write-Warning ('Spooler state unavailable: '+$_.Exception.Message)}
  Wait-PcMenuReturn
 }
}
