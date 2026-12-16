# Packet Monitor is machine-wide. No eval/shell execution or implicit global filter clear/stop.
function Get-PcPktmonExecutable {
 $system=if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){'Sysnative'}else{'System32'}
 $path=Join-Path $env:windir ($system+'\pktmon.exe')
 if(-not [IO.File]::Exists($path)){throw 'Built-in pktmon.exe was not found. Packet Monitor requires a supported Windows 10/11 or Windows Server build.'}
 $path
}
function ConvertTo-PcPktmonArgument([string]$Value) {
 '"'+([regex]::Replace([regex]::Replace($Value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1'))+'"'
}
function Invoke-PcPktmon {
 param([string[]]$Arguments,[ValidateRange(1,300)][int]$TimeoutSeconds=20,[switch]$AllowGlobalFilterClear)
 $allowed=@('help','status','list','counters','filter','start','stop','etl2pcap','etl2txt')
 if(-not $Arguments.Count -or $Arguments[0] -notin $allowed){throw 'Unsupported pktmon command.'}
 if($Arguments[0] -eq 'filter' -and ($Arguments.Count -lt 2 -or $Arguments[1] -notin @('list','add','remove'))){throw 'Unsupported filter command.'}
 if($Arguments[0] -eq 'filter' -and $Arguments[1] -eq 'remove'){
  $clear=$Arguments.Count -eq 2 -and $AllowGlobalFilterClear
  $named=$Arguments.Count -eq 3 -and ($Arguments[2] -eq 'help' -or $Arguments[2] -match '^d0xd_[a-f0-9]{12}$')
  if(-not $clear -and -not $named){throw 'Filter removal requires a named wrapper filter or an explicitly confirmed global-clear operation.'}
 }
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=Get-PcPktmonExecutable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
 $info.Arguments=(@($Arguments|ForEach-Object {ConvertTo-PcPktmonArgument $_}) -join ' ');$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit($TimeoutSeconds*1000)){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{};throw 'pktmon command timed out. Capture state may be uncertain; inspect pktmon status.'}
  [pscustomobject]@{Arguments=$Arguments;ExitCode=$process.ExitCode;Output=($stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()).Trim()}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Write-PcPktmonResult($Result) {
 Write-Host ($Result.Output -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')
 if($Result.ExitCode -ne 0){Write-Warning ('pktmon exit code: '+$Result.ExitCode)}
}
function Assert-PcPktmonResult($Result) {
 if($Result.ExitCode -ne 0){throw ('pktmon exit '+$Result.ExitCode+': '+$Result.Output)}
}
function Get-PcPktmonCapabilities {
 $start=Invoke-PcPktmon @('start','help');$pcap=Invoke-PcPktmon @('etl2pcap','help');$text=Invoke-PcPktmon @('etl2txt','help');$remove=Invoke-PcPktmon @('filter','remove','help')
 $capture=$start.ExitCode -eq 0
 foreach($token in @('--capture','--comp','--pkt-size','--file-name','--file-size','--log-mode','--type')){if($start.Output.IndexOf($token,[StringComparison]::OrdinalIgnoreCase) -lt 0){$capture=$false}}
 [pscustomobject]@{Capture=$capture;Pcap=($pcap.ExitCode -eq 0 -and $pcap.Output -match '--out');Text=($text.ExitCode -eq 0 -and $text.Output -match '--out');NamedRemove=($remove.ExitCode -eq 0 -and $remove.Output -match '(?i)[<\[]name[>\]]');StartHelp=$start.Output;RemoveHelp=$remove.Output}
}
function Enter-PcPktmonLock {
 $mutex=[Threading.Mutex]::new($false,'Global\d0xd-Pktmon-Wrapper')
 try{try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Another toolkit pktmon operation is active. Use its console to stop the capture.'};return $mutex}catch{$mutex.Dispose();throw}
}
function Exit-PcPktmonLock($Mutex) {if($Mutex){try{$Mutex.ReleaseMutex()}finally{$Mutex.Dispose()}}}
function Test-PcPktmonDirectory([string]$Path) {
 if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.IndexOfAny([char[]]@([char]13,[char]10,[char]0,[char]34)) -ge 0){throw 'Choose a local absolute directory path; UNC paths are not supported.'}
 $full=[IO.Path]::GetFullPath($Path);$node=[IO.DirectoryInfo]::new($full)
 while($node){
  if([IO.File]::Exists($node.FullName)){throw 'Capture directory or ancestor is a file.'}
  if($node.Exists -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Capture directory and ancestors must not be reparse points.'}
  $node=$node.Parent
 }
 $full
}
function New-PcPktmonPlan {
 param([string]$Directory,[ValidateRange(5,600)][int]$Seconds=30,[ValidateSet(0,128,256,512)][int]$PacketSize=128,[ValidateSet('nics','all')][string]$Components='nics',[ValidateSet('all','drop')][string]$PacketType='all',[ValidateRange(16,512)][int]$SizeMB=64)
 $base=Test-PcPktmonDirectory $Directory;$id=[guid]::NewGuid().ToString('N');$folder=Join-Path $base ('Pktmon-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+$id.Substring(0,8));$file=Join-Path $folder ('pktmon_'+$id+'.etl')
 [pscustomobject]@{Directory=$folder;File=$file;Seconds=$Seconds;PacketSize=$PacketSize;Components=$Components;PacketType=$PacketType;SizeMB=$SizeMB;Arguments=@('start','--capture','--comp',$Components,'--type',$PacketType,'--pkt-size',[string]$PacketSize,'--file-name',$file,'--file-size',[string]$SizeMB,'--log-mode','circular')}
}
function Stop-PcOwnedPktmon($Plan) {
 $status=Invoke-PcPktmon @('status')
 # Unique ASCII ETL basename works with localized output and Unicode parent paths.
 $name=[IO.Path]::GetFileName($Plan.File)
 if($status.ExitCode -ne 0 -or -not $name -or $status.Output.IndexOf($name,[StringComparison]::OrdinalIgnoreCase) -lt 0){return [pscustomobject]@{Stopped=$false;Detail='Native status did not confirm this capture filename. Automatic stop skipped; inspect status and use the explicitly confirmed global stop if necessary.'}}
 $stop=Invoke-PcPktmon @('stop');Write-PcPktmonResult $stop
 [pscustomobject]@{Stopped=($stop.ExitCode -eq 0);Detail=$stop.Output}
}
function Wait-PcPktmonCapture([int]$Seconds) {
 $clock=[Diagnostics.Stopwatch]::StartNew();$last=-1
 while($clock.Elapsed.TotalSeconds -lt $Seconds){
  $remaining=[int][math]::Ceiling($Seconds-$clock.Elapsed.TotalSeconds)
  if($remaining -ne $last){Write-Progress -Activity 'Packet capture (local ETL)' -Status ($remaining.ToString()+' seconds remaining | Enter/S/Q/Esc/Backspace: stop') -PercentComplete ([int][math]::Min(100,100*$clock.Elapsed.TotalSeconds/$Seconds));$last=$remaining}
  if(Test-PcMenuKeyboard){if([Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};if($key.Key -in @([ConsoleKey]::Enter,[ConsoleKey]::S,[ConsoleKey]::Q,[ConsoleKey]::Escape,[ConsoleKey]::Backspace)){break}}}
  Start-Sleep -Milliseconds 100
 }
 Write-Progress -Activity 'Packet capture (local ETL)' -Completed
}
function Invoke-PcPktmonCapture($Plan) {
 $mutex=Enter-PcPktmonLock;$attempted=$false;$started=$false;$stop=$null;$errorText='';$startUtc=[datetime]::UtcNow.ToString('o');$filters=$null
 try{
  $filters=Invoke-PcPktmon @('filter','list');Assert-PcPktmonResult $filters
  $null=Test-PcPktmonDirectory $Plan.Directory
  if(Test-Path -LiteralPath $Plan.Directory){throw 'Capture directory already exists; choose a fresh capture.'}
  $null=New-Item -ItemType Directory -Path (Split-Path -Parent $Plan.Directory) -Force -ErrorAction Stop
  $null=New-Item -ItemType Directory -Path $Plan.Directory -ErrorAction Stop
  $attempted=$true;$result=Invoke-PcPktmon $Plan.Arguments;Write-PcPktmonResult $result;Assert-PcPktmonResult $result;$started=$true
  Write-Host ('Capturing to '+$Plan.File) -ForegroundColor Cyan
  Wait-PcPktmonCapture $Plan.Seconds
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message;Write-Warning $errorText}
 finally{
  try{
   try{Write-Progress -Activity 'Packet capture (local ETL)' -Completed}catch{}
   if($attempted){try{$stop=Stop-PcOwnedPktmon $Plan;if(-not $stop.Stopped){Write-Warning $stop.Detail}}catch{Write-Warning ('Automatic stop failed: '+$_.Exception.Message)}}
   if([IO.Directory]::Exists($Plan.Directory)){
    $record=[pscustomobject]@{StartedUtc=$startUtc;FinishedUtc=[datetime]::UtcNow.ToString('o');File=$Plan.File;StartSucceeded=$started;StopConfirmed=($null -ne $stop -and $stop.Stopped);Error=$errorText;Seconds=$Plan.Seconds;PacketSize=$Plan.PacketSize;Components=$Plan.Components;PacketType=$Plan.PacketType;SizeMB=$Plan.SizeMB;GlobalFilters=$filters;Note='Circular ETL may overwrite older packets. Existing filters are OR-ed and remain unchanged. Packet bytes can contain sensitive data. Pktmon is global; concurrent native use can race with filename-based ownership checks. Forced termination can leave capture active. Keep original ETL for drop/component metadata.'}
    try{$record|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $Plan.Directory 'capture.json') -Encoding UTF8}catch{Write-Warning ('Capture metadata could not be saved: '+$_.Exception.Message)}
   }
  }finally{Exit-PcPktmonLock $mutex}
 }
 [pscustomobject]@{File=$Plan.File;Started=$started;Stopped=($null -ne $stop -and $stop.Stopped);Error=$errorText}
}
function New-PcPktmonFilter {
 param([string]$Address='',[string]$Port='',[ValidateSet('Any','TCP','UDP','ICMP','ICMPv6')][string]$Protocol='Any')
 $arguments=@('filter','add',('d0xd_'+[guid]::NewGuid().ToString('N').Substring(0,12)));$addressText=$Address.Trim();$portText=$Port.Trim()
 if($addressText){
  $parts=$addressText.Split('/');$ip=$null
  if($parts.Count -gt 2 -or $parts[0] -match '[%\s]' -or -not [Net.IPAddress]::TryParse($parts[0],[ref]$ip)){throw 'Filter address must be an IPv4/IPv6 literal, optionally with CIDR prefix.'}
  if($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $parts[0] -notmatch '^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$'){throw 'Use four decimal IPv4 octets without leading zeros.'}
  if(($Protocol -eq 'ICMP' -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) -or ($Protocol -eq 'ICMPv6' -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetworkV6)){throw 'ICMP requires IPv4 and ICMPv6 requires IPv6.'}
  if($parts.Count -eq 2){$prefix=0;$max=if($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork){32}else{128};if($parts[1] -notmatch '^\d{1,3}$' -or -not [int]::TryParse($parts[1],[ref]$prefix) -or $prefix -gt $max){throw 'Invalid address prefix.'}}
  $arguments+=@('-i',$addressText)
 }
 if($portText){$number=0;if($portText -notmatch '^\d{1,5}$' -or -not [int]::TryParse($portText,[ref]$number) -or $number -lt 1 -or $number -gt 65535){throw 'Choose a port from 1 to 65535.'};if($Protocol -notin @('TCP','UDP')){throw 'Choose TCP or UDP when specifying a port.'};$arguments+=@('-p',[string]$number)}
 if($Protocol -ne 'Any'){$arguments+=@('-t',$Protocol)}
 if(-not $addressText -and -not $portText -and $Protocol -eq 'Any'){throw 'Specify an address, port/protocol or transport filter; an empty filter is not added.'}
 [pscustomobject]@{Name=$arguments[2];Arguments=$arguments;Address=$addressText;Port=$portText;Protocol=$Protocol}
}
function Add-PcPktmonFilter($Filter,[switch]$Confirmed) {
 if(-not $Confirmed){throw 'Global filter changes require explicit confirmation.'}
 if($Filter.Name -notmatch '^d0xd_[a-f0-9]{12}$' -or $Filter.Arguments[2] -ne $Filter.Name){throw 'Invalid wrapper filter name.'}
 $mutex=Enter-PcPktmonLock
 try{$result=Invoke-PcPktmon $Filter.Arguments;Write-PcPktmonResult $result;Assert-PcPktmonResult $result;return $Filter}finally{Exit-PcPktmonLock $mutex}
}
function Remove-PcPktmonFilter([string]$Name,[switch]$Confirmed) {
 if(-not $Confirmed -or $Name -notmatch '^d0xd_[a-f0-9]{12}$'){throw 'Select and confirm one wrapper filter.'}
 $mutex=Enter-PcPktmonLock
 try{$result=Invoke-PcPktmon @('filter','remove',$Name);Write-PcPktmonResult $result;Assert-PcPktmonResult $result}finally{Exit-PcPktmonLock $mutex}
}
function Clear-PcPktmonFilters {
 param([string]$ExpectedFilters,[switch]$Confirmed)
 if(-not $Confirmed){throw 'Clearing all global filters requires explicit confirmation.'}
 $mutex=Enter-PcPktmonLock
 try{
  $current=Invoke-PcPktmon @('filter','list');Assert-PcPktmonResult $current
  if($current.Output -cne $ExpectedFilters){throw 'Filters changed after preview; review the new list before clearing.'}
  $result=Invoke-PcPktmon @('filter','remove') -AllowGlobalFilterClear;Write-PcPktmonResult $result;Assert-PcPktmonResult $result
 }finally{Exit-PcPktmonLock $mutex}
}
function Convert-PcPktmonCapture {
 param([string]$Path,[ValidateSet('pcapng','drops','text','stats')][string]$Format)
 $full=[IO.Path]::GetFullPath($Path);$null=Test-PcPktmonDirectory ([IO.Path]::GetDirectoryName($full))
 $file=Get-Item -LiteralPath $full -ErrorAction Stop
 if($file.PSIsContainer -or $file.Extension -ne '.etl' -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose an existing, stopped local ETL file (not a link).'}
 $directory=Test-PcPktmonDirectory $file.DirectoryName
 $suffix=[guid]::NewGuid().ToString('N').Substring(0,8);$extension=if($Format -in @('pcapng','drops')){'.pcapng'}else{'.txt'}
 $output=Join-Path $directory ($file.BaseName+'-'+$Format+'-'+$suffix+$extension)
 if(Test-Path -LiteralPath $output){throw 'Output already exists.'}
 $command=if($Format -in @('pcapng','drops')){'etl2pcap'}else{'etl2txt'}
 $arguments=@($command,$file.FullName,'--out',$output);if($Format -eq 'drops'){$arguments+='--drop-only'};if($Format -eq 'stats'){$arguments+='--stats-only'}
 $sourceStream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
 try{$result=Invoke-PcPktmon $arguments -TimeoutSeconds 120;Write-PcPktmonResult $result;Assert-PcPktmonResult $result}finally{$sourceStream.Dispose()}
 if(-not (Test-Path -LiteralPath $output)){throw 'Conversion did not create an output file.'}
 [pscustomobject]@{Path=$output;SHA256=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash;Note='Keep the source ETL. PCAPNG loses drop reasons/component traversal and normal export omits drops; use drop-only and text/stats outputs as needed.'}
}
function Start-PcPktmon {
 $allowed=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
 if(-not $allowed.Available){throw $allowed.Reason}
 $null=Get-PcPktmonExecutable
 $capabilities=Get-PcPktmonCapabilities;$state=@{};$filters=New-Object 'Collections.Generic.List[object]';$last=''
 while($true){
  $choice=Read-PcCategoryMenu -Title 'Windows > Network > Packet Monitor (pktmon)' -State $state -Description @('Machine-wide capture and filters; coordinate with other operators. Files stay local.','Capture defaults: 30 seconds, NICs, 128 bytes/packet, 64 MB circular ETL. Even headers can contain payload.') -Items @(
   (New-PcMenuItem '1' 'Status and current filters'),(New-PcMenuItem '2' 'Packet-processing components'),(New-PcMenuItem '3' 'Packet counters'),
   (New-PcMenuItem '4' 'Start bounded capture' 'Change' -DisabledReason $(if(-not $capabilities.Capture){'Modern pktmon capture syntax is unavailable'}else{''})),
   (New-PcMenuItem '5' 'Add named IP / port / transport filter' 'Change'),
   (New-PcMenuItem '6' $(if($capabilities.NamedRemove){'Remove a filter added in this wrapper'}else{'Clear ALL machine-wide filters (native removal scope)'}) 'Change'),
   (New-PcMenuItem '7' 'Convert a stopped ETL (PCAPNG / text / stats)'),
   (New-PcMenuItem '8' 'Stop current machine-wide capture' 'Change'),(New-PcMenuItem '9' 'Native command help')
  )
  if($choice -eq 'B'){if($filters.Count){Write-Host ('Filters left configured: '+(($filters|ForEach-Object Name) -join ', ')) -ForegroundColor Yellow};return}
  try{
   switch($choice){
    '1'{Write-PcPktmonResult (Invoke-PcPktmon @('status'));Write-PcPktmonResult (Invoke-PcPktmon @('filter','list'));if($last){Write-Host ('Last capture: '+$last)}}
    '2'{Write-PcPktmonResult (Invoke-PcPktmon @('list'))}
    '3'{Write-PcPktmonResult (Invoke-PcPktmon @('counters'))}
    '4'{
     $default=Join-Path $env:LOCALAPPDATA 'Random-Toolkits\win\captures';$directory=Read-PcInput ('Local capture parent directory ['+$default+']');if(-not $directory){$directory=$default}
     $seconds=Read-PcInput 'Capture seconds [30], 5-600';if(-not $seconds){$seconds='30'};if($seconds -notmatch '^\d{1,3}$'){throw 'Choose 5-600 seconds.'}
     $size=Read-PcInput 'Bytes per packet [128]: 0 (full), 128, 256 or 512';if(-not $size){$size='128'};if($size -notin @('0','128','256','512')){throw 'Choose 0, 128, 256 or 512.'}
     $component=Read-PcCategoryMenu -Title 'Capture scope' -State @{} -Items @((New-PcMenuItem '1' 'NICs only (recommended)'),(New-PcMenuItem '2' 'All stack components (can contain duplicate observations)'));if($component -eq 'B'){continue}
     $type=Read-PcCategoryMenu -Title 'Packets to capture' -State @{} -Items @((New-PcMenuItem '1' 'All packets matching current filters'),(New-PcMenuItem '2' 'Dropped packets only'));if($type -eq 'B'){continue}
     $plan=New-PcPktmonPlan -Directory $directory -Seconds ([int]$seconds) -PacketSize ([int]$size) -Components $(if($component -eq '2'){'all'}else{'nics'}) -PacketType $(if($type -eq '2'){'drop'}else{'all'})
     Write-PcPktmonResult (Invoke-PcPktmon @('status'));$current=Invoke-PcPktmon @('filter','list');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
     Write-Host ('ETL: '+$plan.File+' | '+$plan.Seconds+' seconds | '+$plan.PacketSize+' bytes/packet | 64 MB circular') -ForegroundColor Cyan
     Write-Host 'Current global filters are OR-ed. With no filters, all traffic in scope is eligible. Packet data can contain credentials and personal information. No data is uploaded.' -ForegroundColor Yellow
     if((Read-Host 'Start this capture? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
     $result=Invoke-PcPktmonCapture $plan;$last=$result.File;Write-Host ('ETL: '+$last+' | Start succeeded: '+$result.Started+' | Stop confirmed: '+$result.Stopped)
    }
    '5'{
     $protocol=Read-PcInput 'Transport [Any]: Any, TCP, UDP, ICMP or ICMPv6';if(-not $protocol){$protocol='Any'}
     $address=Read-PcInput 'IP address or CIDR [optional]';$port=Read-PcInput 'Port [optional; TCP/UDP only]';$filter=New-PcPktmonFilter -Address $address -Port $port -Protocol $protocol
     Write-PcPktmonResult (Invoke-PcPktmon @('status'));Write-PcPktmonResult (Invoke-PcPktmon @('filter','list'))
     Write-Host ('New filter: '+($filter.Arguments -join ' '));Write-Host 'This changes machine-wide filtering, including any active native capture. Existing filters remain; separate filters are OR-ed.' -ForegroundColor Yellow
     if((Read-Host 'Add this global filter? [y/N]') -match '^(?i:y|yes)$'){$filters.Add((Add-PcPktmonFilter $filter -Confirmed))}
    }
    '6'{
     if(-not $capabilities.NamedRemove){
      Write-PcPktmonResult (Invoke-PcPktmon @('status'));$current=Invoke-PcPktmon @('filter','list');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
      Write-Host 'This Windows build only removes ALL pktmon filters. This includes filters added by other tools and changes any active capture. With no filters, all traffic in scope is eligible.' -ForegroundColor Yellow
      if((Read-Host 'Type CLEAR to remove ALL displayed filters, or Enter to return') -ceq 'CLEAR'){Clear-PcPktmonFilters -ExpectedFilters $current.Output -Confirmed;$filters.Clear()}
      break
     }
     if(-not $filters.Count){Write-Host 'No filters added in this wrapper session.';break}
     $items=@(for($i=0;$i -lt $filters.Count;$i++){New-PcMenuItem ([string]($i+1)) ($filters[$i].Name+' '+$filters[$i].Address+' '+$filters[$i].Port+' '+$filters[$i].Protocol)})
     $selected=Read-PcCategoryMenu -Title 'Remove one wrapper filter' -State @{} -Items $items;if($selected -eq 'B'){continue};$filter=$filters[[int]$selected-1]
     Write-Host ('Remove only '+$filter.Name+'; this affects global filtering, including active captures.') -ForegroundColor Yellow
     if((Read-Host 'Remove this filter? [y/N]') -match '^(?i:y|yes)$'){Remove-PcPktmonFilter $filter.Name -Confirmed;$null=$filters.Remove($filter)}
    }
    '7'{
     $file=Read-PcInput ('Stopped ETL path'+$(if($last){' ['+$last+']'}else{''}));if(-not $file){$file=$last};if(-not $file){continue}
     $format=Read-PcCategoryMenu -Title 'Convert stopped ETL' -State @{} -Items @((New-PcMenuItem '1' 'PCAPNG (normal packet export, omits drops)'),(New-PcMenuItem '2' 'PCAPNG (dropped packets only)'),(New-PcMenuItem '3' 'Text with packet/drop details'),(New-PcMenuItem '4' 'Text statistics only'));if($format -eq 'B'){continue}
     $kind=@{'1'='pcapng';'2'='drops';'3'='text';'4'='stats'}[$format]
     if($kind -in @('pcapng','drops') -and -not $capabilities.Pcap){throw 'etl2pcap conversion is unavailable on this Windows build.'}
     if($kind -in @('text','stats') -and -not $capabilities.Text){throw 'etl2txt conversion is unavailable on this Windows build.'}
     Write-Host 'Source must be stopped/finalized. PCAPNG loses drop-reason/component metadata; retain ETL.' -ForegroundColor Yellow
     Convert-PcPktmonCapture $file $kind|Format-List|Out-Host
    }
    '8'{
     $current=Invoke-PcPktmon @('status');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
     Write-Host 'This stops machine-wide pktmon collection, including sessions started outside the toolkit.' -ForegroundColor Yellow
     if((Read-Host 'Stop the current global capture? [y/N]') -match '^(?i:y|yes)$'){$mutex=Enter-PcPktmonLock;try{Write-PcPktmonResult (Invoke-PcPktmon @('stop'))}finally{Exit-PcPktmonLock $mutex}}
    }
    '9'{Write-PcPktmonResult (Invoke-PcPktmon @('help'));Write-Host $capabilities.StartHelp;Write-Host $capabilities.RemoveHelp}
   }
   Wait-PcMenuReturn
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
