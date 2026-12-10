function Test-PcHandlePublisher([string]$Path) {
 $signature=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
 if($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Microsoft Corporation(?:,|$)'){throw 'Handle must have a valid Microsoft Authenticode signature.'}
}
function Get-PcHandlePackage {
 $arch=Get-PcSysinternalsArchitecture
 switch($arch){
  'arm64'{$name='handle64a.exe';$hash='21bd4ed38f08015f39f1653a1a4dccf19ce06cd44ee32720488a9096a306080d'}
  'x64'{$name='handle64.exe';$hash='24bafcc570cc9bbb6b6e6652a57a519e0464e3996891aaba6f55299cce20b04f'}
  default{$name='handle.exe';$hash='84c22579ca09f4fd8a8d9f56a6348c4ad2a92d4722c9f1213dd73c2f68a381e3'}
 }
 [pscustomobject]@{Version='5.0';Name=$name;Hash=$hash;ArchiveHash='279aaf8eccb6f79147f4dcc6ba091fb895c4cb8b199a0dd186a4c76bc519d2cd';Uri='https://download.sysinternals.com/files/Handle.zip'}
}
function Get-PcHandleExecutable {
 $package=Get-PcHandlePackage
 foreach($name in @($package.Name,'handle.exe')|Select-Object -Unique){$existing=Get-Command $name -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1;if($existing){Test-PcHandlePublisher $existing.Source;return $existing.Source}}
 $root=Join-Path $env:LOCALAPPDATA 'Random-Toolkits';$cache=Join-Path $root ('win/cache/handle/'+$package.Version);$path=Join-Path $cache $package.Name
 Assert-ToolkitCleanupPath $path $root
 if(Test-Path -LiteralPath $path){if((Get-FileHash $path -Algorithm SHA256).Hash -ine $package.Hash){throw 'Cached Handle hash mismatch. Remove its cache through Toolkit cleanup.'};Test-PcHandlePublisher $path;return $path}
 Write-Host "Microsoft Sysinternals Handle portable package: $($package.Uri)`nCache: $path`nMicrosoft EULA prompts remain enabled. No PATH change."
 if((Read-Host 'Download and verify Handle? [y/N]') -notmatch '^(?i:y|yes)$'){throw 'Handle download cancelled.'}
 $null=[IO.Directory]::CreateDirectory($cache);Assert-ToolkitCleanupPath $path $root
 $zip=Join-Path $cache ('.download-'+[guid]::NewGuid().ToString('N')+'.zip');$temp=Join-Path $cache ('.extract-'+[guid]::NewGuid().ToString('N'))
 try{
  Invoke-WebRequest -UseBasicParsing -Uri $package.Uri -OutFile $zip -TimeoutSec 60 -ErrorAction Stop
  if((Get-FileHash $zip -Algorithm SHA256).Hash -ine $package.ArchiveHash){throw 'Handle archive hash mismatch; the upstream package may have changed. Nothing will run.'}
  Add-Type -AssemblyName System.IO.Compression;Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try{$entry=$archive.GetEntry($package.Name);if(-not $entry -or $entry.Length -gt 20MB){throw 'Unexpected Handle executable entry.'};[IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$temp,$false)}finally{$archive.Dispose()}
  if((Get-FileHash $temp -Algorithm SHA256).Hash -ine $package.Hash){throw 'Extracted Handle executable hash mismatch.'}
  Test-PcHandlePublisher $temp;Assert-ToolkitCleanupPath $path $root;[IO.File]::Move($temp,$path);return $path
 }finally{foreach($file in @($zip,$temp)){if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue}}}
}
function ConvertFrom-PcHandleOutput([string[]]$Lines) {
 $header=-1
 for($i=0;$i -lt $Lines.Count;$i++){if($Lines[$i] -match '^"?Process"?\t"?PID"?\t'){$header=$i;break}}
 if($header -lt 0){
  if(($Lines -join "`n") -match '(?im)^No matching handles found\.?\s*$'){return}
  throw 'Handle output has no recognised tab-separated header. Inspect diagnostic output; no empty-result claim is made.'
 }
 foreach($row in @($Lines[$header..($Lines.Count-1)]|ConvertFrom-Csv -Delimiter "`t")){
  $pidValue=0
  if(-not [int]::TryParse([string]$row.PID,[ref]$pidValue) -or $pidValue -lt 0 -or -not $row.Process -or -not $row.Handle -or -not $row.Name){throw 'Malformed Handle result row.'}
  [pscustomobject]@{Process=[string]$row.Process;PID=$pidValue;Type=[string]$row.Type;Handle=[string]$row.Handle;Path=[string]$row.Name}
 }
}
function New-PcFileLockArguments([string]$Search) {
 $null=New-PcHandleArguments $Search
 @('-nobanner','-vt',$Search.Trim())
}
function Invoke-PcFileLockSearch([string]$Executable,[string]$Search) {
 $arguments=@(New-PcFileLockArguments $Search)
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Executable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $info.Arguments=($arguments|ForEach-Object {ConvertTo-PcNativeArgument $_}) -join ' '
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false;$lines=[Collections.Generic.List[string]]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$reason='';$errorText='';$exitCode=$null;$rows=@()
 try{
  $null=$process.Start();$started=$true;$stderr=$process.StandardError.ReadToEndAsync();$read=$process.StandardOutput.ReadLineAsync();$size=0
  while($true){
   if($watch.Elapsed.TotalSeconds -ge 120){$reason='120-second limit (including any native EULA prompt)';break}
   if(-not $read.Wait(100)){continue};$line=$read.GetAwaiter().GetResult();if($null -eq $line){break}
   $size+=$line.Length;if($size -gt 2MB -or $lines.Count -ge 5001){$reason='Output limit';break};$lines.Add($line);$read=$process.StandardOutput.ReadLineAsync()
  }
  if($reason -and -not $process.HasExited){$process.Kill()}
  if(-not $process.WaitForExit(5000)){throw 'Handle process did not exit.'}
  $exitCode=$process.ExitCode;$errorText=$stderr.GetAwaiter().GetResult()
  if(@($lines|Where-Object {$_ -match '(?i)access.*denied|error opening|unable to|failed to'}).Count){$errorText+=' Handle reported access/inspection errors; inspect raw output.'}
  try{$rows=@(ConvertFrom-PcHandleOutput $lines.ToArray())}catch{$errorText+=(' '+$_.Exception.Message)}
 }finally{if($started -and -not $process.HasExited){$process.Kill()};$process.Dispose()}
 [pscustomobject]@{Search=$Search;CapturedUtc=[datetime]::UtcNow.ToString('o');Executable=$Executable;ExitCode=$exitCode;Complete=([string]::IsNullOrEmpty($reason) -and [string]::IsNullOrEmpty($errorText) -and $exitCode -eq 0);LimitReason=$reason;Error=$errorText;Results=$rows;RawOutput=$lines.ToArray();Note='Case-insensitive path/name fragment matches, not proof of an exclusive lock. Processes and handles may change immediately. Empty results do not prove a file is unlocked. No handles are closed or processes terminated.'}
}
function Show-PcLockResults($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$r=$Snapshot.Results[$i];[pscustomobject]@{Id=[string]$i;Label=($r.Process+' | PID '+$r.PID+' | '+$r.Path);Detail=($r.Type+' | handle '+$r.Handle);Record=$r}})
  $choice=Show-PcMenu -Title 'File lock finder (read only)' -Items $rows -State $state -Filterable -HeaderLines @("Search: $($Snapshot.Search)","Matches: $($rows.Count) | Complete: $($Snapshot.Complete) | Exit: $($Snapshot.ExitCode)",$Snapshot.Note) -Commands @{E='Export JSON/CSV';R='Diagnostics / raw output'}
  switch($choice.Action){
   'Back'{return}
   'Select'{$choice.Item.Record|Format-List|Out-Host;Wait-PcMenuReturn}
   'Command'{if($choice.Command -eq 'E'){Export-PcSearchResults $Snapshot}else{Write-Host (($Snapshot|ConvertTo-Json -Depth 10) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Wait-PcMenuReturn}
  }
 }
}
function Start-PcFileLockFinder {
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
 if(-not $availability.Available){Write-Warning 'Run the toolkit in an Administrator terminal for Handle inspection. No automatic elevation is performed.';Wait-PcMenuReturn;return}
 try{
  Write-Host 'Read-only Handle inspection. No forced handle closing or process termination. Native Microsoft EULA acceptance remains explicit.'
  $search=Read-PcInput 'File/folder path or name fragment (not a wildcard)';$null=New-PcHandleArguments $search
  $executable=Get-PcHandleExecutable
  $snapshot=Invoke-PcFileLockSearch -Executable $executable -Search $search
  Show-PcLockResults $snapshot
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
}
function Get-PcChangeSources {
 @(
  [pscustomobject]@{Category='Software installer';Log='Application';Provider='MsiInstaller';Ids=@(1033,1034,11707,11708,11724)}
  [pscustomobject]@{Category='Windows Update';Log='System';Provider='Microsoft-Windows-WindowsUpdateClient';Ids=@(19,20,21)}
  [pscustomobject]@{Category='Windows Update';Log='Microsoft-Windows-WindowsUpdateClient/Operational';Provider='Microsoft-Windows-WindowsUpdateClient';Ids=@(19,20,21,43,44)}
  [pscustomobject]@{Category='Services (install/start type)';Log='System';Provider='Service Control Manager';Ids=@(7040,7045)}
  [pscustomobject]@{Category='Device configuration';Log='Microsoft-Windows-Kernel-PnP/Configuration';Provider='Microsoft-Windows-Kernel-PnP';Ids=@(400,410,411,420,430,442)}
  [pscustomobject]@{Category='Driver installation';Log='System';Provider='Microsoft-Windows-UserPnp';Ids=@(20001)}
 )
}
function Get-PcChangePresentation($Record) {
 $action='Event recorded';$color='Gray';$badge='EVENT';$badgeColor='Gray';$subject='';$change='';$data=@{}
 try{
  if($Record.Xml -and $Record.Xml.Length -le 1MB){
   $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null
   $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($Record.Xml),$settings)
   try{$document=[Xml.XmlDocument]::new();$document.XmlResolver=$null;$document.Load($reader)}finally{$reader.Dispose()}
   foreach($node in $document.SelectNodes("//*[local-name()='EventData']/*[local-name()='Data']")){
    $name=$node.GetAttribute('Name');if($name -and -not $data.ContainsKey($name)){$data[$name]=$node.InnerText}
   }
  }
 }catch{} # Display enrichment never drops original evidence.
 switch([string]$Record.Provider){
  'MsiInstaller'{
   $badge='SOFTWARE';$badgeColor='Blue'
   switch([int]$Record.EventId){11707{$action='Installed';$color='Green'} 11724{$action='Removed';$color='Magenta'} 11708{$action='Install failed';$color='Red'} 1033{$action='Installation reported';$color='Cyan'} 1034{$action='Removal reported';$color='Magenta'}}
   foreach($key in @('ProductName','param1')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Microsoft-Windows-WindowsUpdateClient'{
   $badge='UPDATE';$badgeColor='Cyan'
   switch([int]$Record.EventId){19{$action='Installed';$color='Green'} 20{$action='Install failed';$color='Red'} 21{$action='Restart required';$color='Yellow'} default{$action='Update activity';$color='Cyan'}}
   foreach($key in @('updateTitle','Title','UpdateName')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Service Control Manager'{
   $badge='SERVICE';$badgeColor='DarkYellow'
   if($Record.EventId -eq 7040){$action='Start type changed';$color='Yellow';$subject=$data['param1'];if($data['param2'] -and $data['param3']){$change=$data['param2']+' -> '+$data['param3']}}
   elseif($Record.EventId -eq 7045){$action='Service installed';$color='Cyan';$subject=$data['ServiceName'];if($data['ImagePath']){$change='Image: '+$data['ImagePath']}}
  }
  'Microsoft-Windows-Kernel-PnP'{
   $badge='DEVICE';$badgeColor='Magenta'
   switch([int]$Record.EventId){400{$action='Device configured';$color='Cyan'} 410{$action='Device started';$color='Cyan'} 411{$action='Device start problem';$color='Red'} 420{$action='Device removed';$color='Magenta'} 442{$action='Migration warning';$color='Yellow'} default{$action='Device activity';$color='Cyan'}}
   foreach($key in @('DeviceInstanceId','DeviceId','DriverName')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Microsoft-Windows-UserPnp'{
   $badge='DRIVER';$badgeColor='DarkCyan';$action='Driver install reported';$color='Cyan'
   foreach($key in @('DriverName','DeviceInstanceId','DeviceId')){if($data[$key]){$subject=$data[$key];break}}
  }
 }
 if(-not $subject){$subject=([string]$Record.Message -split '[\r\n]+')[0];if(-not $subject){$subject='No readable message; inspect event evidence'}}
 $subject=($subject -replace '[\x00-\x1F\x7F]',' ').Trim();$change=($change -replace '[\x00-\x1F\x7F]',' ').Trim()
 [pscustomobject]@{Action=$action;Color=$color;Badge=$badge;BadgeColor=$badgeColor;Subject=$subject;Change=$change}
}
function New-PcChangeMenuRow($Record) {
 $p=Get-PcChangePresentation $Record
 $time=if($Record.TimeUtc){try{([datetimeoffset]$Record.TimeUtc).UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss')+'Z'}catch{[string]$Record.TimeUtc}}else{'Time unavailable'}
 $summary=$p.Subject+$(if($p.Change){' | '+$p.Change}else{''})
 $source=$Record.Provider+' | Event '+$Record.EventId+' | Record '+$Record.RecordId+' | '+$Record.Log
 [pscustomobject]@{Id=($Record.Log+'#'+$Record.RecordId);Label=($time+' ['+$p.Badge+'] '+$p.Action);LabelParts=@([pscustomobject]@{Text=($time+' ');Color='Gray'},[pscustomobject]@{Text=('['+$p.Badge+'] ');Color=$p.BadgeColor},[pscustomobject]@{Text=$p.Action;Color=$p.Color});Detail=@($summary,$source);DetailParts=@([pscustomobject]@{Text=$p.Subject;Color='White'},[pscustomobject]@{Text=$(if($p.Change){' | '+$p.Change}else{''});Color='Yellow'});SearchText=($Record.Category+' '+$Record.Message+' '+$p.Subject+' '+$p.Change);Record=$Record}
}
function ConvertTo-PcChangeRecord($Event,$Source) {
 $message='';$messageError=''
 try{$message=[string]$Event.Message}catch{$messageError=$_.Exception.Message}
 $xml='';try{$xml=[string]$Event.ToXml();if($xml.Length -gt 1MB){$xml=$xml.Substring(0,1MB);$messageError+=' Event XML preview truncated.'}}catch{$messageError+=' XML unavailable: '+$_.Exception.Message}
 [pscustomobject]@{TimeUtc=$(if($Event.TimeCreated){$Event.TimeCreated.ToUniversalTime().ToString('o')}else{$null});Category=$Source.Category;Log=[string]$Event.LogName;Provider=[string]$Event.ProviderName;EventId=$Event.Id;RecordId=$Event.RecordId;Computer=[string]$Event.MachineName;Message=$message;MessageError=$messageError;Xml=$xml}
}
function Get-PcRecentChanges {
 param([ValidateRange(1,2160)][int]$Hours=168,[ValidateRange(1,1000)][int]$PerSource=500)
 $end=[datetime]::UtcNow;$start=$end.AddHours(-$Hours);$rows=[Collections.Generic.List[object]]::new();$coverage=[Collections.Generic.List[object]]::new()
 foreach($source in @(Get-PcChangeSources)){
  $status='Available';$errorText='';$events=@();$truncated=$false;$oldest=$null
  try{
   $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
   if(-not $log.IsEnabled){$status='Disabled'}else{
    try{$first=Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop;$oldest=$first.TimeCreated.ToUniversalTime().ToString('o')}catch{if($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound'){$errorText='Oldest retained event unavailable: '+$_.Exception.Message}}
    $filter=@{LogName=$source.Log;ProviderName=$source.Provider;Id=$source.Ids;StartTime=$start;EndTime=$end}
    try{$events=@(Get-WinEvent -FilterHashtable $filter -MaxEvents ($PerSource+1) -ErrorAction Stop)}catch{if($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound'){throw}}
    if($events.Count -gt $PerSource){$truncated=$true;$status='Capped';$events=@($events|Select-Object -First $PerSource)}
    elseif(-not $events.Count){$status='No matching events'}
    foreach($event in $events){$rows.Add((ConvertTo-PcChangeRecord $event $source))}
   }
  }catch{$status='Unavailable';$errorText=$_.Exception.Message}
  $coverage.Add([pscustomobject]@{Category=$source.Category;Log=$source.Log;Provider=$source.Provider;EventIds=$source.Ids;Status=$status;Loaded=$events.Count;Truncated=$truncated;OldestRetainedUtc=$oldest;RetentionGap=([string]::IsNullOrEmpty($oldest) -or [datetimeoffset]$oldest -gt [datetimeoffset]$start);Error=$errorText})
 }
 $results=@($rows.ToArray()|Sort-Object @{Expression='TimeUtc';Descending=$true},Log,RecordId)
 [pscustomobject]@{StartUtc=$start.ToString('o');EndUtc=$end.ToString('o');CapturedUtc=[datetime]::UtcNow.ToString('o');Results=$results;Coverage=$coverage.ToArray();Complete=(@($coverage|Where-Object {$_.Status -in @('Disabled','Unavailable','Capped') -or $_.RetentionGap -or $_.Error}).Count -eq 0);Note='Selected retained event records only, not a complete change history or proof of causation. Installer events exclude many non-MSI/portable installs. Device/start events do not prove a new driver package. Service configuration coverage is install/start-type events only. Missing logs, disabled logging, retention and clearing can hide changes. Times are UTC; provider messages may be unavailable.'}
}
function Show-PcChangeDetails($Record) {
 $p=Get-PcChangePresentation $Record
 $clean={param($value)([string]$value -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')}
 Write-Host ("`n["+$p.Badge+'] '+$p.Action) -ForegroundColor $p.Color
 Write-Host (& $clean $p.Subject) -ForegroundColor White
 if($p.Change){Write-Host (& $clean $p.Change) -ForegroundColor Yellow}
 Write-Host ('UTC: '+$Record.TimeUtc+' | '+$Record.Computer) -ForegroundColor Cyan
 Write-Host (& $clean ($Record.Log+' | '+$Record.Provider+' | Event '+$Record.EventId+' | Record '+$Record.RecordId)) -ForegroundColor DarkGray
 Write-Host "`nFull source message" -ForegroundColor Cyan
 Write-Host (& $clean $Record.Message)
 if($Record.MessageError){Write-Warning (& $clean $Record.MessageError)}
 Write-Host "`nX: raw XML | Enter / Esc / Backspace / Q: back"
 $choice=Read-PcMenuInput (Test-PcMenuKeyboard)
 if($choice -eq 'X'){Write-Host (& $clean $Record.Xml);Wait-PcMenuReturn}
}
function Show-PcRecentChanges($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(foreach($record in $Snapshot.Results){New-PcChangeMenuRow $record})
  $counts=(@($Snapshot.Results|Group-Object Category|ForEach-Object {$_.Name+': '+$_.Count}) -join ' | ')
  $choice=Show-PcMenu -Title 'Recent changes timeline (read only)' -Items $rows -State $state -Filterable -DetailLines 2 -HeaderLines @("UTC window: $($Snapshot.StartUtc) to $($Snapshot.EndUtc)","Loaded events: $($rows.Count) | Coverage complete: $($Snapshot.Complete)",$counts,'Green: installed | Yellow: change/restart | Red: failure/problem | Magenta: removal. Colors describe events, not security verdicts.','Selected logs only. R: coverage and limits; E: export; T: refresh same lookback.') -Commands @{E='Export JSON/CSV';R='Coverage';T='Refresh'}
  switch($choice.Action){
   'Back'{return}
   'Select'{Show-PcChangeDetails $choice.Item.Record}
   'Command'{switch($choice.Command){'E'{Export-PcSearchResults $Snapshot;Wait-PcMenuReturn} 'R'{$Snapshot.Coverage|Format-Table -AutoSize -Wrap|Out-Host;Write-Host $Snapshot.Note;Wait-PcMenuReturn} 'T'{$hours=[int][math]::Round(([datetime]$Snapshot.EndUtc-[datetime]$Snapshot.StartUtc).TotalHours);$Snapshot=Get-PcRecentChanges -Hours $hours}}}
  }
 }
}
function Start-PcRecentChanges {
 try{
  $choice=Read-PcCategoryMenu -Title 'Windows > Recent changes' -Items @((New-PcMenuItem '1' 'Last 24 hours'),(New-PcMenuItem '2' 'Last 7 days'),(New-PcMenuItem '3' 'Custom lookback (hours, up to 90 days)')) -State @{}
  $hours=switch($choice){'1'{24} '2'{168} '3'{$value=Read-PcInput 'Lookback hours (1-2160)';$number=0;if(-not [int]::TryParse($value,[ref]$number) -or $number -lt 1 -or $number -gt 2160){throw 'Choose 1-2160 hours.'};$number} default{return}}
  Write-Host 'Reading retained Windows event logs...'
  Show-PcRecentChanges (Get-PcRecentChanges -Hours $hours)
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
}
