# Read-only AD replication evidence. Every worker is bounded; native output stays localized.
function Get-PcAdRhDefinitions {
 $names=@('Get-PcAdRhDefinitions','Invoke-PcAdRhTask','Invoke-PcAdRhNative','Get-PcAdRhMachineName','Invoke-PcAdRhRpcWorker','Test-PcRpcTarget','Initialize-PcRpcNative','Get-PcRpcEndpoints','Get-PcRpcEndpointPort')
 (@(foreach($name in $names){$cmd=Get-Command $name -CommandType Function -ErrorAction Stop;'function '+$name+' {'+"`n"+$cmd.Definition+"`n}"}) -join "`n")
}
function Invoke-PcAdRhTask {
 param([scriptblock]$Script,[object[]]$Arguments=@(),[ValidateRange(1,300)][int]$Seconds=45)
 $job=$null;$watch=[Diagnostics.Stopwatch]::StartNew();$data=@();$errors=@();$state='Failed'
 try{
  $definitions=Get-PcAdRhDefinitions
  $job=Start-Job -ScriptBlock {param($Definitions,$Text,$Values);$ErrorActionPreference='Stop';. ([scriptblock]::Create($Definitions));& ([scriptblock]::Create($Text)) @Values} -ArgumentList @($definitions,$Script.ToString(),$Arguments) -ErrorAction Stop
  $null=Wait-Job -Job $job -Timeout $Seconds
  $state=[string]$job.State
  $data=@(Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable errors)
  if($state -ne 'Completed'){$errors+=('Worker '+$state+'; '+$(if($state -eq 'Running'){'time budget '+$Seconds+'s exceeded; partial output retained'}else{[string]$job.ChildJobs[0].JobStateInfo.Reason}))}
 }catch{$errors+=$_.Exception.Message}finally{if($job){if($job.State -eq 'Running'){Stop-Job -Job $job -ErrorAction SilentlyContinue};Remove-Job -Job $job -Force -ErrorAction SilentlyContinue};$watch.Stop()}
 [pscustomobject]@{Complete=($state -eq 'Completed' -and $errors.Count -eq 0);Data=@($data);Errors=@($errors|ForEach-Object {[string]$_});DurationMs=$watch.ElapsedMilliseconds;BudgetSeconds=$Seconds}
}
function Invoke-PcAdRhNative {
 param([ValidateSet('repadmin.exe','dcdiag.exe','w32tm.exe','portqry.exe')][string]$Command,[string[]]$Arguments,[ValidateRange(1,240)][int]$Seconds=60)
 # This allowlist is shared by local and source-DC workers: no arbitrary native commands/switches.
 $valid=$false
 $joined=$Arguments -join ' '
 switch($Command){
  'repadmin.exe'{$valid=$joined -in @('/replsummary','/showrepl *','/showrepl * /csv','/queue *','/showconn *')}
  'dcdiag.exe'{$valid=$joined -in @('/test:Replications /e /v','/test:DNS /e /v /DnsRecordRegistration','/test:Advertising /e')}
  'w32tm.exe'{$valid=$joined -in @('/monitor','/query /status','/query /source');if($Arguments.Count -eq 3 -and $Arguments[0] -eq '/query' -and $Arguments[1] -match '^/computer:([A-Za-z0-9._-]+)$' -and $Arguments[2] -in @('/source','/status','/configuration')){$valid=$true}}
  'portqry.exe'{$valid=$Arguments.Count -eq 6 -and $Arguments[0] -eq '-n' -and $Arguments[1] -match '^[A-Za-z0-9._-]+$' -and ($Arguments[2..5] -join ' ') -eq '-e 135 -p TCP'}
 }
 if(-not $valid){throw 'Diagnostic command/arguments are not allowlisted.'}
 $application=Get-Command $Command -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if(-not $application){return [pscustomobject]@{Command=$Command;Arguments=$Arguments;Available=$false;ExitCode=$null;TimedOut=$false;Output='';Error='Missing executable (RSAT AD DS tools may be required); nothing installed.';Machine=$env:COMPUTERNAME}}
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$application.Source;$info.Arguments=$joined;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 try{$info.StandardOutputEncoding=[Console]::OutputEncoding;$info.StandardErrorEncoding=[Console]::OutputEncoding}catch{}
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$out=$process.StandardOutput.ReadToEndAsync();$err=$process.StandardError.ReadToEndAsync();$timedOut=-not $process.WaitForExit($Seconds*1000)
  if($timedOut){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{}}
  $outputComplete=[Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($out,$err),2000)
  $output='';$errorText='';if($out.IsCompleted){$output=$out.GetAwaiter().GetResult()};if($err.IsCompleted){$errorText=$err.GetAwaiter().GetResult()}
  [pscustomobject]@{Command=$Command;Arguments=$Arguments;Available=$true;OutputComplete=$outputComplete;ExitCode=$(if(-not $timedOut){$process.ExitCode}else{$null});TimedOut=$timedOut;Output=$output;Error=$errorText;Machine=$env:COMPUTERNAME}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Get-PcAdRhMachineName {
 $system=Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop
 if(-not $system.DNSHostName -or -not $system.PartOfDomain -or [int]$system.DomainRole -notin @(4,5)){throw 'Source DC identity/role could not be established.'}
 $name=[string]$system.DNSHostName
 if($name -notlike '*.*'){$suffix=[Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().DomainName;if(-not $suffix){$suffix=[string]$system.Domain};$name+='.'+$suffix}
 $name.TrimEnd('.').ToLowerInvariant()
}
function New-PcAdRhResult {
 param([string]$Name,[string]$Category,[ValidateSet('PASS','WARNING','FAIL','UNKNOWN')][string]$Status,[string]$Summary,$Data=$null,[string]$Source='',[bool]$HealthEvidence=$true)
 [pscustomobject]@{Name=$Name;Category=$Category;Status=$Status;Summary=$Summary;Source=$Source;ObservedUtc=[datetime]::UtcNow.ToString('o');HealthEvidence=$HealthEvidence;Data=$Data}
}
function Get-PcAdRhOverall($Results) {
 $health=@($Results|Where-Object HealthEvidence)
 if(@($health|Where-Object Status -eq 'FAIL').Count){return 'FAIL'}
 if(@($health|Where-Object Status -eq 'WARNING').Count){return 'WARNING'}
 if(-not $health.Count -or @($health|Where-Object Status -eq 'UNKNOWN').Count){return 'UNKNOWN'}
 'PASS'
}
function Get-PcAdRhDiscovery {
 # Domain enumeration errors remain explicit rather than returning a falsely complete forest.
 Invoke-PcAdRhTask -Seconds 60 -Script {
  Import-Module ActiveDirectory -ErrorAction Stop
  $forest=Get-ADForest -ErrorAction Stop;$current=Get-ADDomain -ErrorAction Stop
  $domains=@();$controllers=@();$errors=@();$limited=$false
  foreach($name in @($forest.Domains|Select-Object -First 32)){
   try{
    $domain=Get-ADDomain -Identity $name -Server $name -ErrorAction Stop
    $domains+=[pscustomobject]@{DNSRoot=$domain.DNSRoot;NetBIOSName=$domain.NetBIOSName;PDCEmulator=$domain.PDCEmulator;RIDMaster=$domain.RIDMaster;InfrastructureMaster=$domain.InfrastructureMaster}
    $found=@(Get-ADDomainController -Filter * -Server $name -ErrorAction Stop|Select-Object -First 65)
    foreach($dc in $found){$controllers+=[pscustomobject]@{HostName=$dc.HostName;Domain=$dc.Domain;Forest=$dc.Forest;Site=$dc.Site;IPv4Address=$dc.IPv4Address;IPv6Address=$dc.IPv6Address;IsReadOnly=$dc.IsReadOnly;IsGlobalCatalog=$dc.IsGlobalCatalog;OperatingSystem=$dc.OperatingSystem}}
   }catch{$errors+=($name+': '+$_.Exception.Message)}
  }
  if(@($forest.Domains).Count -gt 32 -or $controllers.Count -gt 64){$limited=$true}
  [pscustomobject]@{Forest=$forest.Name;RootDomain=$forest.RootDomain;Domain=$current.DNSRoot;SchemaMaster=$forest.SchemaMaster;DomainNamingMaster=$forest.DomainNamingMaster;Domains=$domains;Controllers=@($controllers|Sort-Object HostName -Unique|Select-Object -First 64);Errors=$errors;Limited=$limited}
 }
}
function Get-PcAdRhDependencies {
 $names=@('Get-ADForest','Get-ADDomain','Get-ADDomainController','Get-ADReplicationFailure','Get-ADReplicationPartnerMetadata','Get-ADReplicationQueueOperation','Get-ADReplicationConnection','Get-ADReplicationSiteLink','repadmin.exe','dcdiag.exe','w32tm.exe','portqry.exe','Resolve-DnsName','Test-NetConnection','Invoke-Command','Get-WinEvent')
 $module=@(Get-Module -ListAvailable ActiveDirectory -ErrorAction SilentlyContinue).Count -gt 0
 [pscustomobject]@{ActiveDirectoryModule=$module;RSAT=$(if($module){'AD PowerShell available; native AD DS tools checked independently'}else{'AD PowerShell not found; RSAT/AD DS tools required for structured forest inventory'});Tools=@(foreach($name in $names){[pscustomobject]@{Name=$name;Available=[bool](Get-Command $name -ErrorAction SilentlyContinue);Optional=($name -eq 'portqry.exe')}});Note='No dependencies are installed. PortQry availability is checked again on the selected RPC source DC. AD PowerShell can use Windows compatibility import on PowerShell 7 when required by the installed RSAT version.'}
}
function Add-PcAdRhNativeResult($Results,[string]$Category,[string]$Command,[string[]]$Arguments,[int]$Seconds=60) {
 Write-Host ('  Collecting '+$Command+' '+($Arguments -join ' ')) -ForegroundColor DarkGray
 $task=Invoke-PcAdRhTask -Seconds ($Seconds+10) -Script {param($c,$a,$s);Invoke-PcAdRhNative $c $a $s} -Arguments @($Command,$Arguments,$Seconds)
 $native=@($task.Data)|Select-Object -First 1;$status='PASS';$summary='Native command completed. Exit 0 is execution evidence, not proof of AD health; localized output retained.'
 if(-not $task.Complete -or -not $native -or -not $native.Available -or $native.TimedOut -or ($native.PSObject.Properties['OutputComplete'] -and -not $native.OutputComplete)){$status='UNKNOWN';$summary='Unavailable, timed out or failed diagnostic; inspect worker/native errors.'}
 elseif($native.ExitCode -ne 0){$status='WARNING';$summary='Native diagnostic returned exit '+$native.ExitCode+'; inspect its raw output (not parsed as English).'}
 $Results.Add((New-PcAdRhResult ($Command+' '+($Arguments -join ' ')) $Category $status $summary $task $env:COMPUTERNAME $false))
 if($status -ne 'PASS'){$Results.Add((New-PcAdRhResult ('Coverage: '+$Command+' '+($Arguments -join ' ')) 'Coverage' 'UNKNOWN' 'Diagnostic missing/failed/partial; the full report cannot establish complete health.' $null $env:COMPUTERNAME))}
}
function Add-PcAdRhReplication($Results,$Inventory,[bool]$Detailed=$false) {
 $failureTask=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory.Forest) -Script {param($forest);Import-Module ActiveDirectory -ErrorAction Stop;if(-not $forest){$forest=(Get-ADForest -ErrorAction Stop).Name};Get-ADReplicationFailure -Target $forest -Scope Forest -ErrorAction Stop|Select-Object -First 5001 Server,Partner,FailureType,FailureCount,FirstFailureTime,LastError}
 $failures=@($failureTask.Data|Select-Object -First 5000);$status='UNKNOWN';$summary='Replication failure inventory unavailable/partial.'
 if($failures.Count){$status='FAIL';$summary=($failures.Count.ToString()+' replication failure records observed; see LastError and FailureCount.')}
 elseif($failureTask.Complete){$status='PASS';$summary='No replication failure objects returned by the completed forest query.'}
 $Results.Add((New-PcAdRhResult 'Forest replication failures' 'Replication' $status $summary $failureTask $env:COMPUTERNAME))
 $partnerTask=Invoke-PcAdRhTask -Seconds 90 -Arguments @($Inventory.Forest) -Script {param($forest);Import-Module ActiveDirectory -ErrorAction Stop;if(-not $forest){$forest=(Get-ADForest -ErrorAction Stop).Name};Get-ADReplicationPartnerMetadata -Target $forest -Scope Forest -Partition * -ErrorAction Stop|Select-Object -First 5001 Server,Partner,Partition,PartnerType,LastReplicationAttempt,LastReplicationSuccess,LastReplicationResult,ConsecutiveReplicationFailures,UsnFilter,Writable}
 $partners=@($partnerTask.Data|Select-Object -First 5000);$status='PASS';$summary='Partner metadata includes last attempt/success and result codes across hosted partitions.'
 if(-not $partnerTask.Complete -or -not $partners.Count){$status='UNKNOWN';$summary='Partner metadata unavailable, partial or empty; empty does not prove a healthy topology.'}
 if(@($partners|Where-Object {($null -ne $_.LastReplicationResult -and [long]$_.LastReplicationResult -ne 0) -or [long]$_.ConsecutiveReplicationFailures -gt 0}).Count){$status='FAIL';$summary='A replication partner reports a nonzero result or consecutive failures.'}
 elseif($partners.Count){
  $unknown=@($partners|Where-Object {-not $_.LastReplicationSuccess -or [datetime]$_.LastReplicationSuccess -le [datetime]'1900-01-01' -or $null -eq $_.LastReplicationResult}).Count
  $old=@($partners|Where-Object {$_.LastReplicationSuccess -and [datetime]$_.LastReplicationSuccess -lt (Get-Date).AddHours(-24)}).Count
  if($unknown){$status='UNKNOWN';$summary='Some partner last-success/result values are unavailable.'}elseif($old -and $status -eq 'PASS'){$status='WARNING';$summary='Some last successes are older than the 24-hour review threshold; account for site schedules/offline DCs.'}
 }
 $Results.Add((New-PcAdRhResult 'Forest replication partner metadata' 'Replication' $status $summary $partnerTask $env:COMPUTERNAME))
 if(-not $failureTask.Complete -or -not $partnerTask.Complete -or @($failureTask.Data).Count -gt 5000 -or @($partnerTask.Data).Count -gt 5000){$Results.Add((New-PcAdRhResult 'Replication query coverage' 'Coverage' 'UNKNOWN' 'One query failed/returned partial output or reached its 5,000-row cap.' $null $env:COMPUTERNAME))}
 if($Detailed){Add-PcAdRhNativeResult $Results 'Replication' 'repadmin.exe' @('/showrepl','*') 90;Add-PcAdRhNativeResult $Results 'Replication' 'repadmin.exe' @('/showrepl','*','/csv') 90;Add-PcAdRhNativeResult $Results 'Replication' 'dcdiag.exe' @('/test:Replications','/e','/v') 120}
}
function Add-PcAdRhTopology($Results,$Inventory) {
 Add-PcAdRhNativeResult $Results 'Topology' 'repadmin.exe' @('/queue','*') 90
 Add-PcAdRhNativeResult $Results 'Topology' 'repadmin.exe' @('/showconn','*') 90
 if(-not $Inventory.RootDomain){$Results.Add((New-PcAdRhResult 'Topology coverage' 'Topology' 'UNKNOWN' 'Forest root unavailable; structured topology not queried.'));return}
 $task=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory) -Script {param($i);Import-Module ActiveDirectory -ErrorAction Stop
  Get-ADReplicationConnection -Filter * -Server $i.RootDomain -ErrorAction Stop|Select-Object -First 1001 Name,ReplicateFromDirectoryServer,ReplicateToDirectoryServer,EnabledConnection,AutoGenerated,InterSiteTransportProtocol
  Get-ADReplicationSiteLink -Filter * -Server $i.RootDomain -ErrorAction Stop|Select-Object -First 1001 Name,SitesIncluded,Cost,ReplicationFrequencyInMinutes
  foreach($dc in $i.Controllers){Get-ADReplicationQueueOperation -Server $dc.HostName -ErrorAction Stop|Select-Object -First 201 Server,OperationType,Partition,Partner,EnqueueTime,Priority}
 }
 $Results.Add((New-PcAdRhResult 'Connections, site links and pending operations' 'Topology' 'UNKNOWN' 'Point-in-time topology/queue evidence; native output and schedules require review. Limits: 1,001 connections/site links, 201 operations per DC; all returned rows retained, cap equality means coverage may be partial.' $task $env:COMPUTERNAME))
}
function Add-PcAdRhDns($Results,$Inventory) {
 # /DnsAll includes DynamicUpdate. Use only record registration/basic read-only checks.
 Add-PcAdRhNativeResult $Results 'DNS' 'dcdiag.exe' @('/test:DNS','/e','/v','/DnsRecordRegistration') 120
 Add-PcAdRhNativeResult $Results 'DNS' 'dcdiag.exe' @('/test:Advertising','/e') 90
 if(-not @($Inventory.Domains).Count -or -not @($Inventory.Controllers).Count){$Results.Add((New-PcAdRhResult 'DNS coverage' 'DNS' 'UNKNOWN' 'Domain/controller inventory unavailable; structured DNS queries skipped.'));return}
 $task=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory) -Script {param($i)
  $queries=@(foreach($domain in $i.Domains){'_ldap._tcp.dc._msdcs.'+$domain.DNSRoot;'_kerberos._tcp.'+$domain.DNSRoot;'_ldap._tcp.pdc._msdcs.'+$domain.DNSRoot});$queries+='_ldap._tcp.gc._msdcs.'+$i.Forest
  foreach($query in $queries){try{$answers=@(Resolve-DnsName -Name $query -Type SRV -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object Type -eq 'SRV'|Select-Object NameTarget,Port,Priority,Weight);[pscustomobject]@{Query=$query;Kind='SRV';Status=$(if($answers.Count){'PASS'}else{'FAIL'});Answers=$answers;Error=''}}catch{[pscustomobject]@{Query=$query;Kind='SRV';Status='UNKNOWN';Answers=@();Error=$_.Exception.Message}}}
  foreach($dc in $i.Controllers){try{$answers=@(Resolve-DnsName -Name $dc.HostName -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object IPAddress|Select-Object Name,Type,IPAddress);[pscustomobject]@{Query=$dc.HostName;Kind='DC hostname';Status=$(if($answers.Count){'PASS'}else{'FAIL'});Answers=$answers;Error=''}}catch{[pscustomobject]@{Query=$dc.HostName;Kind='DC hostname';Status='UNKNOWN';Answers=@();Error=$_.Exception.Message}}}
 }
 $status='PASS';if(-not $task.Complete -or -not @($task.Data).Count -or @($task.Data|Where-Object Status -eq 'UNKNOWN').Count){$status='UNKNOWN'};if(@($task.Data|Where-Object Status -eq 'FAIL').Count){$status='FAIL'}
 $Results.Add((New-PcAdRhResult 'DC hostnames and AD SRV records' 'DNS' $status 'Queries use this machine DNS client/resolvers; this is not per-DC resolver equivalence or proof of DNS replication. Negative/failed queries retain their errors.' $task $env:COMPUTERNAME))
}
function Add-PcAdRhTime($Results,$Inventory) {
 foreach($timeArgs in @(@('/monitor'),@('/query','/status'),@('/query','/source'))){Add-PcAdRhNativeResult $Results 'Time' 'w32tm.exe' $timeArgs 30}
 foreach($pdc in @($Inventory.Domains|Select-Object -First 8)){
  foreach($kind in @('/source','/status','/configuration')){Add-PcAdRhNativeResult $Results 'Time' 'w32tm.exe' @('/query',('/computer:'+$pdc.PDCEmulator),$kind) 20}
 }
 $Results.Add((New-PcAdRhResult 'Time synchronization assessment' 'Time' 'UNKNOWN' 'PDC Emulator source/status/configuration and local monitor output are preserved without English-label parsing. Native exit success alone cannot establish offset, upstream trust or configured-versus-active source correctness. Review raw evidence; up to 8 domain PDCs queried.' $Inventory.Domains $env:COMPUTERNAME))
}
function Invoke-PcAdRhRpcWorker {
 param([string]$ExpectedSource,[string]$Destination)
 $actual=Get-PcAdRhMachineName
 if($actual -ne $ExpectedSource.TrimEnd('.').ToLowerInvariant()){throw ('Source identity mismatch: requested '+$ExpectedSource+'; actual '+$actual+'. No tests executed.')}
 Test-PcRpcTarget $Destination
 $probe={param($target,$port);$r=Test-NetConnection -ComputerName $target -Port $port -InformationLevel Detailed -WarningAction SilentlyContinue -ErrorAction Stop;[pscustomobject]@{Computer=$env:COMPUTERNAME;Target=$target;Port=$port;RemoteAddress=[string]$r.RemoteAddress;SourceAddress=[string]$r.SourceAddress;TcpTestSucceeded=[bool]$r.TcpTestSucceeded;InterfaceAlias=$r.InterfaceAlias}}
 $mapper=Invoke-PcAdRhTask -Script $probe -Arguments @($Destination,135) -Seconds 15
 $portqry=Invoke-PcAdRhNative 'portqry.exe' @('-n',$Destination,'-e','135','-p','TCP') 20
 $enumeration=$null;$ports=@();$drs=@();$errorText=''
 if($mapper.Complete -and @($mapper.Data).Count -and $mapper.Data[0].TcpTestSucceeded){
  $address=[string]$mapper.Data[0].RemoteAddress
  try{
   $ip=$null;if(-not [Net.IPAddress]::TryParse($address,[ref]$ip)){throw 'Mapper test did not return a usable numeric address; refusing an unpinned endpoint query.'}
   $enumeration=Get-PcRpcEndpoints $address
   $drs=@($enumeration.Endpoints|Where-Object {$_.InterfaceId -eq 'e3514235-4b06-11d1-ab04-00c04fc2dcd2' -and $_.Protocol -eq 'ncacn_ip_tcp'})
   $numbers=@($drs|ForEach-Object {Get-PcRpcEndpointPort $_}|Where-Object {$null -ne $_}|Sort-Object -Unique|Select-Object -First 8)
   foreach($port in $numbers){$ports+=Invoke-PcAdRhTask -Script $probe -Arguments @($address,$port) -Seconds 15}
  }catch{$errorText=$_.Exception.GetBaseException().Message}
 }
 [pscustomobject]@{RequestedSource=$ExpectedSource;ExecutionMachine=$actual;Destination=$Destination;Mapper=$mapper;PortQry=$portqry;Enumeration=$enumeration;DrsEndpoints=$drs;DrsProbes=$ports;Error=$errorText;Note='DRS UUID e3514235-4b06-11d1-ab04-00c04fc2dcd2. Probe only its advertised TCP ports (max 8) pinned to the mapper-tested IP. Native enumeration is capped at 256 entries / 15s loop; absence in a partial list proves nothing. TCP handshake is not an authenticated DRS RPC operation or replication success.'}
}
function Get-PcAdRhRpcAssessment($Task) {
 $status='UNKNOWN';$summary='Selected source DC could not complete its diagnostic; no local substitute was used.'
 $data=@($Task.Data)|Select-Object -First 1
 if($data -and $data.Mapper){
  if($data.Mapper.Complete -and @($data.Mapper.Data).Count -and -not $data.Mapper.Data[0].TcpTestSucceeded){$status='FAIL';$summary='TCP 135 handshake failed from the verified source DC.'}
  elseif(@($data.DrsProbes).Count){
   if(@($data.DrsProbes|Where-Object {$_.Complete -and @($_.Data).Count -and -not $_.Data[0].TcpTestSucceeded}).Count){$status='FAIL';$summary='An advertised DRS TCP port failed from the verified source DC.'}
   elseif(@($data.DrsProbes|Where-Object {-not $_.Complete -or -not @($_.Data).Count}).Count){$summary='Some DRS TCP probes were unavailable or timed out.'}
   else{$summary='Mapper and observed DRS TCP port handshakes succeeded from the verified source DC. Authenticated DRS RPC/service operation health remains UNKNOWN.'}
  }else{$summary='TCP 135 alone cannot establish DRS reachability; no valid DRS TCP endpoint/probe was obtained.'}
 }
 New-PcAdRhResult 'Selected DC-to-DC RPC path' 'RPC' $status $summary $Task $(if($data){$data.ExecutionMachine}else{'Not verified'})
}
function Add-PcAdRhRpc($Results,[string]$Source,[string]$Destination) {
 if(-not $Source -or -not $Destination){$Results.Add((New-PcAdRhResult 'DC-to-DC RPC coverage' 'RPC' 'UNKNOWN' 'No DC pair selected/discovered; no local fallback executed.'));return}
 $local=Invoke-PcAdRhTask -Seconds 12 -Script {Get-PcAdRhMachineName}
 $isLocal=$local.Complete -and @($local.Data).Count -eq 1 -and [string]$local.Data[0] -eq $Source
 $task=Invoke-PcAdRhTask -Seconds 180 -Arguments @($Source,$Destination,$isLocal) -Script {param($s,$d,$local)
  if($local){Invoke-PcAdRhRpcWorker $s $d}else{
   $definitions=Get-PcAdRhDefinitions
   $option=New-PSSessionOption -OpenTimeout 5000 -OperationTimeout 20000
   Invoke-Command -ComputerName $s -SessionOption $option -ScriptBlock {param($defs,$source,$dest);$ErrorActionPreference='Stop';. ([scriptblock]::Create($defs));Invoke-PcAdRhRpcWorker $source $dest} -ArgumentList @($definitions,$s,$d) -ErrorAction Stop
  }
 }
 $Results.Add((Get-PcAdRhRpcAssessment $task))
 $Results.Add((New-PcAdRhResult 'RPC scope' 'Coverage' 'UNKNOWN' 'Only the explicitly selected directed DC pair is tested. This is not forest-wide RPC coverage; reverse direction is a separate test. WinRM/credential failure is not destination RPC failure.'))
}
function Add-PcAdRhEvents($Results,$Inventory) {
 foreach($dc in $Inventory.Controllers){
  $task=Invoke-PcAdRhTask -Seconds 15 -Arguments @($dc.HostName) -Script {param($server)
   $filter=@{LogName='Directory Service';StartTime=(Get-Date).AddHours(-24);Level=@(1,2,3)}
   try{$events=@(Get-WinEvent -ComputerName $server -FilterHashtable $filter -MaxEvents 25 -ErrorAction Stop)}catch{if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){return [pscustomobject]@{Empty=$true;Server=$server}};throw}
   foreach($event in $events){$message='';$xml='';try{$message=[string]$event.Message}catch{$message=$_.Exception.Message};try{$xml=$event.ToXml()}catch{};[pscustomobject]@{Server=$server;Id=$event.Id;Level=$event.Level;Time=$event.TimeCreated;RecordId=$event.RecordId;Provider=$event.ProviderName;Message=$message;Xml=$xml}}
  }
  $status='UNKNOWN';$summary='Directory Service log query incomplete/unavailable.'
  if($task.Complete -and @($task.Data).Count){if($task.Data[0].Empty){$status='PASS';$summary='No warnings/errors returned in retained Directory Service events for the past 24h; not proof of no past failures.'}else{$status='WARNING';$summary='Directory Service warnings/errors observed (latest 25, past 24h); review IDs, full messages and XML; cap may omit older events.'}}
  $Results.Add((New-PcAdRhResult ('Directory Service events: '+$dc.HostName) 'Events' $status $summary $task $env:COMPUTERNAME))
 }
 if(-not @($Inventory.Controllers).Count){$Results.Add((New-PcAdRhResult 'Directory Service event coverage' 'Events' 'UNKNOWN' 'No discovered controllers available for event queries.'))}
}
function New-PcAdRhReport {
 param([ValidateSet('Quick','Detailed','Topology','DNS','Time','RPC','Full')][string]$Mode='Quick',[string]$Source='',[string]$Destination='',$Discovery=$null)
 $start=[datetime]::UtcNow.ToString('o');$results=New-Object 'Collections.Generic.List[object]';$dependencies=Get-PcAdRhDependencies
 if(-not $Discovery){$Discovery=Get-PcAdRhDiscovery}
 $inventory=@($Discovery.Data)|Select-Object -First 1
 $discoveryStatus='PASS';if(-not $Discovery.Complete -or -not $inventory -or @($inventory.Errors).Count -or $inventory.Limited -or -not @($inventory.Controllers).Count){$discoveryStatus='UNKNOWN'}
 $results.Add((New-PcAdRhResult 'Domain, forest, controllers and FSMO inventory' 'Inventory' $discoveryStatus 'Structured forest discovery; domain errors and 32-domain/64-DC caps are explicit. FSMO roles are observed inventory, not availability tests.' $Discovery $env:COMPUTERNAME))
 if(-not $inventory){$inventory=[pscustomobject]@{Domains=@();Controllers=@();Forest='';Domain='';RootDomain='';Errors=@('Structured discovery unavailable');Limited=$true}}
 switch($Mode){
  'Quick'{Add-PcAdRhNativeResult $results 'Replication' 'repadmin.exe' @('/replsummary') 60;Add-PcAdRhReplication $results $inventory}
  'Detailed'{Add-PcAdRhReplication $results $inventory $true}
  'Topology'{Add-PcAdRhTopology $results $inventory}
  'DNS'{Add-PcAdRhDns $results $inventory}
  'Time'{Add-PcAdRhTime $results $inventory}
  'RPC'{Add-PcAdRhRpc $results $Source $Destination}
  'Full'{Add-PcAdRhNativeResult $results 'Replication' 'repadmin.exe' @('/replsummary') 60;Add-PcAdRhReplication $results $inventory $true;Add-PcAdRhTopology $results $inventory;Add-PcAdRhDns $results $inventory;Add-PcAdRhTime $results $inventory;Add-PcAdRhRpc $results $Source $Destination;Add-PcAdRhEvents $results $inventory}
 }
 [pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:PcToolkitVersion;Type='ADReplicationHealth';Mode=$Mode;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Collector=$env:COMPUTERNAME;Domain=$inventory.Domain;Forest=$inventory.Forest;Dependencies=$dependencies;Inventory=$inventory;SourceDC=$Source;DestinationDC=$Destination;Overall=(Get-PcAdRhOverall $results);Results=@($results.ToArray());Note='Diagnostic only. PASS is scoped to the named observation; native exit 0 does not prove replication health. UNKNOWN coverage, raw-only time assessment and untested RPC application operations remain visible. Warning/failure precedence never erases UNKNOWN rows. Forest-wide native checks can be slow; Ctrl+C cancels. No secrets/credentials requested or stored; exports contain sensitive topology/account/event data.'}
}
function Show-PcAdRhReport($Report) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Report.Results.Count;$i++){$r=$Report.Results[$i];$color=switch($r.Status){'PASS'{'Green'} 'WARNING'{'Yellow'} 'FAIL'{'Red'} default{'Magenta'}};[pscustomobject]@{Id=[string]$i;Label=('['+$r.Status+'] '+$r.Name);Detail=$r.Summary;LabelParts=@([pscustomobject]@{Text=('['+$r.Status+'] '+$r.Name);Color=$color});Record=$r}})
  $choice=Show-PcMenu -Title 'AD replication health report' -Items $rows -State $state -Filterable -HeaderLines @(('Overall: '+$Report.Overall+' | Mode: '+$Report.Mode+' | Collector: '+$Report.Collector),('Domain: '+$Report.Domain+' | Forest: '+$Report.Forest),('UTC: '+$Report.StartedUtc+' to '+$Report.FinishedUtc),'E: export JSON/CSV | D: dependencies, coverage and scope | Select: full evidence/raw output') -Commands @{E='Export';D='Coverage'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 14|Out-Host;Wait-PcMenuReturn;continue}
  if($choice.Command -eq 'E'){Write-Host 'Use JSON for the complete timestamped report and raw evidence; CSV contains summary rows only. Existing files are never overwritten.';Export-PcSearchResults $Report}
  else{$Report|Select-Object Collector,SourceDC,DestinationDC,Dependencies,Inventory,Note|ConvertTo-Json -Depth 12|Out-Host}
  Wait-PcMenuReturn
 }
}
function Select-PcAdRhController($Inventory,[string]$Title,[string]$Exclude='') {
 $rows=@(foreach($dc in $Inventory.Controllers){if($dc.HostName -ne $Exclude){[pscustomobject]@{Id=$dc.HostName;Label=$dc.HostName;Detail=($dc.Site+' | '+$dc.Domain);Record=$dc}}})
 $selection=Show-PcMenu -Title $Title -Items $rows -State @{} -Filterable -HeaderLines @('RPC tests run on the chosen source DC, using existing WinRM/current-account permissions when remote. Nothing is enabled or installed.')
 if($selection.Action -eq 'Select'){return [string]$selection.Item.Record.HostName}
 ''
}
function Start-PcAdReplicationHealth {
 $state=@{}
 while($true){
  $choice=Read-PcCategoryMenu -Title 'Windows > Active Directory > Replication Health' -State $state -Description @('Diagnostic only. Forest-wide native checks may take minutes; each worker has a timeout.','Reports preserve raw output and UNKNOWN coverage. Exports follow existing JSON/CSV conventions.') -Items @(
   (New-PcMenuItem '1' 'Quick replication health check'),(New-PcMenuItem '2' 'Detailed replication diagnostics'),(New-PcMenuItem '3' 'Replication queues and topology'),(New-PcMenuItem '4' 'DNS health check'),(New-PcMenuItem '5' 'Time synchronisation check'),(New-PcMenuItem '6' 'RPC connectivity diagnostics'),(New-PcMenuItem '7' 'Full replication health report'),(New-PcMenuItem '8' 'Return to previous menu'))
  if($choice -in @('B','8')){return}
  try{
   $modes=@{'1'='Quick';'2'='Detailed';'3'='Topology';'4'='DNS';'5'='Time';'6'='RPC';'7'='Full'};$mode=$modes[$choice];if(-not $mode){continue}
   if($mode -ne 'Quick' -and (Read-Host 'Run these read-only forest diagnostics now? They can be slow and contact multiple DCs. [y/N]') -notmatch '^(?i:y|yes)$'){continue}
   $source='';$destination='';$discovery=$null
   if($mode -in @('RPC','Full')){
    Write-Host 'Discovering domain controllers...' -ForegroundColor Cyan;$discovery=Get-PcAdRhDiscovery;$inventory=@($discovery.Data)|Select-Object -First 1
    if($inventory -and @($inventory.Controllers).Count -ge 2){$source=Select-PcAdRhController $inventory 'Select source domain controller';if(-not $source){continue};$destination=Select-PcAdRhController $inventory 'Select destination domain controller' $source;if(-not $destination){continue}}
    else{Write-Warning 'Fewer than two DCs discovered. RPC will be UNKNOWN; other full-report evidence can still be collected.'}
   }
   Write-Host ('Collecting '+$mode+' replication health evidence...') -ForegroundColor Cyan
   $report=New-PcAdRhReport -Mode $mode -Source $source -Destination $destination -Discovery $discovery
   Show-PcAdRhReport $report
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
