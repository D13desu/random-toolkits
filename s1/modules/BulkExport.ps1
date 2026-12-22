# Streaming raw LOG export. Never accumulates the event dataset in memory.
function New-S1BulkPlan {
 param($Devices,[DateTimeOffset]$Start,[DateTimeOffset]$End,[string]$Expression='',[ValidateSet('AllData','EDR')][string]$Schema='AllData',[ValidateRange(1,5000)][int]$PageSize=1000)
 $plan=New-S1EventPlan $Devices $Start $End LOG $Expression $PageSize -Bulk
 $plan|Add-Member Schema $Schema
 $plan|Add-Member ExportKind 'StreamingRawJSON'
 $plan
}
function New-S1ExportFile([string]$Path) {
 $options=[IO.FileStreamOptions]::new();$options.Mode=[IO.FileMode]::CreateNew;$options.Access=[IO.FileAccess]::Write
 if(-not $IsWindows){$options.UnixCreateMode=[IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite}
 [IO.FileStream]::new([IO.Path]::GetFullPath($Path),$options)
}
function Write-S1BulkManifest($Stream,$Manifest,$Session) {
 $safe=Protect-S1EventValue $Manifest $Session
 $json=ConvertTo-Json -InputObject $safe -Depth 40
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes($json)
 $Stream.Position=0;$Stream.SetLength(0);$Stream.Write($bytes,0,$bytes.Length);$Stream.Flush($true)
}
function Export-S1RawEvents {
 param($Session,$Plan,[string]$Path,[ValidateRange(1,168)][int]$MaxHours=24,$ResumeContext=$null)
 if($Plan.Mode -ne 'LOG' -or $Plan.ExportKind -ne 'StreamingRawJSON'){throw 'Use a raw bulk export plan.'}
 if($Session.EventQueries.Count){throw 'Resolve unconfirmed query cleanup before exporting.'}
 if(-not $Session.EventToken){throw 'Configure the Event Search service token first.'}
 $full=[IO.Path]::GetFullPath($Path);$manifestPath=$full+'.manifest.json'
 if($ResumeContext){
  if($Session.Origin -cne $ResumeContext.Origin -or $full -cne $ResumeContext.Path -or (Get-S1PlanFingerprint $Session.Origin $Plan) -cne $ResumeContext.Fingerprint){throw 'Resume console, destination or plan differs from the verified checkpoint.'}
  foreach($source in $ResumeContext.Sources){if((Get-S1FileDigest $source.Path) -cne $source.Sha256){throw 'A source file changed after resume validation; no query submitted.'}}
 }
 $data=$null;$meta=$null;$writer=$null;$first=$true;$closed=$false;$cursor='';$previous=@();$boundaries=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $watch=[Diagnostics.Stopwatch]::StartNew();$lastRangeVerified=$true;$equalOrder='Ascending';$cursorTime=$null
 $requestedStart=[decimal]$Plan.StartMs*1000000;$requestedEnd=[decimal]$Plan.EndMs*1000000
 $manifest=[pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneRawEventExport';State='IN_PROGRESS';Complete=$false;CursorExhausted=$false;JsonClosed=$false;StartedUtc=[datetime]::UtcNow.ToString('o');FinishedUtc=$null;Console=$Session.Origin;Query=$Plan;ExportedEvents=0L;Pages=0L;EstimatedMatchCount=$null;ResolvedTimeRange=$null;RangeVerified=$true;Error='';Warnings=@();Notes=@('Raw API LogEvent objects; credential/secret-field redaction and existing nesting limits apply. Not a byte-for-byte forensic image.','Newest-first, fixed anchored time range. No interactive 10000-row or 50-page cap.','Cursor exhaustion concerns only token-visible retained telemetry in selected accounts/devices. Not an atomic snapshot or proof of all historical activity.','EDR means field-name validation only, not product/data-source selection. No metadata-derived source filter is injected. AllData omits schema validation.','Files are never overwritten. Partial data is retained. No automatic resume or ambiguous-launch retry. Runtime/disk/API/permission limits can stop collection.')}
 $manifest|Add-Member CursorRangePages 0L
 $collectionId=if($ResumeContext){$ResumeContext.CollectionId}else{[guid]::NewGuid().ToString('N')}
 $partNumber=if($ResumeContext){$ResumeContext.PartNumber}else{1};$rootName=if($ResumeContext){$ResumeContext.RootDataFile}else{[IO.Path]::GetFileName($full)}
 $priorEvents=if($ResumeContext){[long]$ResumeContext.TotalEvents}else{0L};$priorParts=if($ResumeContext){@($ResumeContext.Parts)}else{@()}
 $manifest.SchemaVersion=2;$manifest|Add-Member CollectionId $collectionId;$manifest|Add-Member PartNumber $partNumber;$manifest|Add-Member RootDataFile $rootName;$manifest|Add-Member Parts @()
 $saved=[pscustomobject]@{Eligible=$false;PlanFingerprint=(Get-S1PlanFingerprint $Session.Origin $Plan);Cursor='';TimestampNs=$null;Order='Ascending';PrefixRangeVerified=$true;DataSha256=$null;DataBytes=0L;PriorEvents=$priorEvents;TotalEvents=$priorEvents;LegacyBaseline=($ResumeContext -and $ResumeContext.Legacy)}
 $manifest|Add-Member Resume $saved
 if($ResumeContext){$cursor=$ResumeContext.Cursor;$cursorTime=[decimal]$ResumeContext.TimestampNs;$equalOrder=$ResumeContext.Order;$previous=@($ResumeContext.PreviousCursors)}
 $performance=[pscustomobject]@{QueryReadSeconds=0.0;HttpSeconds=0.0;DecodeRedactSeconds=0.0;PollWaitSeconds=0.0;CleanupSeconds=0.0;LocalSeconds=0.0;PacingSeconds=0.0;ElapsedSeconds=0.0;EventsPerSecond=0.0;TimedResponses=0}
 $manifest|Add-Member Performance $performance
 $localWatch=$null;$checkpoint=$null
 try{
  # Reserve both paths before any query; never overwrite existing files.
  $meta=New-S1ExportFile $manifestPath
  try{$data=New-S1ExportFile $full}catch{$meta.Dispose();$meta=$null;[IO.File]::Delete($manifestPath);throw}
  $writer=[IO.StreamWriter]::new($data,[Text.UTF8Encoding]::new($false),65536,$true)
  $writer.WriteLine('[');$writer.Flush()
  $checkpoint=[pscustomobject]@{Length=$data.Position;Events=0L;Cursor=$cursor;TimestampNs=$(if($null -ne $cursorTime){$cursorTime.ToString([Globalization.CultureInfo]::InvariantCulture)}else{$null});Order=$equalOrder;RangeVerified=$lastRangeVerified}
  Write-S1BulkManifest $meta $manifest $Session
  while($true){
   if($watch.Elapsed.TotalHours -ge $MaxHours){throw 'Export runtime limit reached; partial output retained.'}
   # Per-page poll budget, rather than the interactive global collection budget.
   $queryWatch=[Diagnostics.Stopwatch]::StartNew()
   $page=Read-S1QueryPage $Session (New-S1EventBody $Plan $cursor) $queryWatch 120
   $queryWatch.Stop()
   $performance.QueryReadSeconds+=$queryWatch.Elapsed.TotalSeconds
   $timing=$page.Diagnostics.Timing
   if($timing){$performance.HttpSeconds+=$timing.HttpMilliseconds/1000;$performance.DecodeRedactSeconds+=$timing.DecodeMilliseconds/1000;$performance.PollWaitSeconds+=$timing.PollWaitMilliseconds/1000;$performance.CleanupSeconds+=$timing.CleanupMilliseconds/1000;$performance.TimedResponses+=$timing.TimedResponses}
   $localWatch=[Diagnostics.Stopwatch]::StartNew()
   $manifest.Pages++
   if(-not $manifest.PSObject.Properties['FirstPageDiagnostics']){$manifest|Add-Member FirstPageDiagnostics $page.Diagnostics}
   if(-not $manifest.PSObject.Properties['LastPageDiagnostics']){$manifest|Add-Member LastPageDiagnostics $page.Diagnostics}else{$manifest.LastPageDiagnostics=$page.Diagnostics}
   if($page.Diagnostics.Readiness -eq 'DataWithoutProgress' -and -not $manifest.Warnings.Contains('API returned data without both progress counters; query completion is uncertain.')){$manifest.Warnings+=@('API returned data without both progress counters; query completion is uncertain.')}
   if($page.Error -or -not $page.Complete){throw ('Query page incomplete: '+$page.Error)}
   if($page.Cleanup -notin @('Deleted','Already absent')){throw 'Owned query cleanup unconfirmed.'}
   $result=$page.Result;$batch=$result.data
   if($null -eq $batch -or $batch.matches -isnot [array]){throw 'Missing/malformed LOG matches array; no empty success assumed.'}
   $range=$result.resolvedTimeRange;$manifest.ResolvedTimeRange=$range
   $rangeMode='Missing';$rangeStart=$null;$rangeEnd=$null
   if($null -eq $range -or $null -eq $range.start -or $null -eq $range.end){$lastRangeVerified=$false}
   else{
    try{$rangeStart=[decimal]$range.start;$rangeEnd=[decimal]$range.end}catch{$lastRangeVerified=$false;throw 'Invalid resolved time range.'}
    $rangeMode='Rejected'
    if($rangeStart -eq $requestedStart -and $rangeEnd -eq $requestedEnd){$rangeMode='Anchored'}
    elseif($cursor -and $null -ne $cursorTime -and $rangeStart -eq $requestedStart -and $rangeEnd -ge $requestedStart -and $rangeEnd -le $requestedEnd -and ($rangeEnd -eq $cursorTime -or $rangeEnd -eq ($cursorTime+1))){
     # Newest-first cursor queries may resolve the effective upper bound to the previous
     # oldest event (or its +1 ns half-open boundary). The requested plan stays anchored.
     $rangeMode='CursorBoundary';$manifest.CursorRangePages++
    }
   }
   $rangeEvidence=[pscustomobject]@{Mode=$rangeMode;ResolvedStartNs=$rangeStart;ResolvedEndNs=$rangeEnd;PreviousOldestTimestampNs=$cursorTime}
   if(-not $manifest.PSObject.Properties['FirstPageRange']){$manifest|Add-Member FirstPageRange $rangeEvidence}
   if(-not $manifest.PSObject.Properties['LastPageRange']){$manifest|Add-Member LastPageRange $rangeEvidence}else{$manifest.LastPageRange=$rangeEvidence}
   if($rangeMode -eq 'Rejected'){$lastRangeVerified=$false;throw 'Server resolved a different time range unrelated to the requested bounds or cursor; refusing to certify full requested coverage.'}
   if($null -eq $manifest.EstimatedMatchCount -and $null -ne $batch.estimatedMatchCount){$estimate=0.0;if(-not [double]::TryParse([string]$batch.estimatedMatchCount,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$estimate) -or [double]::IsNaN($estimate) -or [double]::IsInfinity($estimate) -or $estimate -lt 0){throw 'Malformed estimated match count.'};$manifest.EstimatedMatchCount=$estimate}
   # The live reader propagates only the HTTP boundary's own redaction marker. API data
   # cannot set it. Custom/unmarked page providers retain the defensive redaction pass.
   if($page.RedactedByClient -isnot [bool] -or -not $page.RedactedByClient){$batch=Protect-S1EventValue $batch $Session}
   $ordered=ConvertTo-S1LogPage $batch.matches $equalOrder;$equalOrder=$ordered.TieOrder;$events=$ordered.Events
   $ordering=$ordered|Select-Object WireOrder,TieOrder,Count,OldestTimestampNs,NewestTimestampNs
   if(-not $manifest.PSObject.Properties['FirstPageOrdering']){$manifest|Add-Member FirstPageOrdering $ordering}
   if(-not $manifest.PSObject.Properties['LastPageOrdering']){$manifest|Add-Member LastPageOrdering $ordering}else{$manifest.LastPageOrdering=$ordering}
   if(-not $events.Count){$manifest.CursorExhausted=$true;break}
   if($ordered.OldestTimestampNs -lt $requestedStart -or $ordered.NewestTimestampNs -gt $requestedEnd -or ($null -ne $cursorTime -and $ordered.NewestTimestampNs -gt $cursorTime)){$lastRangeVerified=$false;throw 'LOG page timestamps fall outside the anchored range or move forward past the continuation boundary.'}
   $current=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
   foreach($event in $events){
    $key=[string]$event.cursor
    if(-not $key -or $key.Length -gt 8192 -or $key -match '[\x00-\x1f\x7f]'){throw 'Missing/invalid event cursor; cannot page safely.'}
    if(-not $current.Add($key) -or $previous.Contains($key)){throw 'Repeated event cursor despite exclusive paging; output is partial.'}
   }
   $next=[string]$events[-1].cursor
   $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($next)))
   if($next -eq $cursor -or -not $boundaries.Add($hash)){throw 'Cursor paging made no progress or cycled.'}
   # Serialize the bounded page once, before writing any separator. Strip only the outer
   # array brackets to append its elements to the single exported JSON array.
   $pageJson=ConvertTo-Json -InputObject @($events) -Depth 64 -Compress -WarningAction Stop
   if(-not $first){$writer.WriteLine(',')};$writer.Write($pageJson.Substring(1,$pageJson.Length-2));$first=$false
   $writer.Flush()
   # Publish length/count together only after the whole page is flushed. Cancellation
   # before publication discards that page, including any separator or partial writes.
   $checkpoint=[pscustomobject]@{Length=$data.Position;Events=($checkpoint.Events+$events.Count);Cursor=$next;TimestampNs=$ordered.OldestTimestampNs.ToString([Globalization.CultureInfo]::InvariantCulture);Order=$equalOrder;RangeVerified=$lastRangeVerified}
   $manifest.ExportedEvents=$checkpoint.Events
   $cursor=$next;$previous=$current;$cursorTime=$ordered.OldestTimestampNs
   # Always request the next cursor, including after a short page. Only an empty page exhausts it.
   $localWatch.Stop();$performance.LocalSeconds+=$localWatch.Elapsed.TotalSeconds
   $performance.ElapsedSeconds=$watch.Elapsed.TotalSeconds;$performance.EventsPerSecond=$manifest.ExportedEvents/[math]::Max(0.001,$performance.ElapsedSeconds)
   $manifest.RangeVerified=$lastRangeVerified;Write-S1BulkManifest $meta $manifest $Session
   $phase=if($timing -and $timing.TimedResponses){'requests '+[math]::Round($timing.HttpMilliseconds/1000,1)+'s, decode '+[math]::Round($timing.DecodeMilliseconds/1000,1)+'s, poll wait '+[math]::Round($timing.PollWaitMilliseconds/1000,1)+'s'}else{'query/read '+[math]::Round($queryWatch.Elapsed.TotalSeconds,1)+'s'}
   Write-Host ('Exported '+$manifest.ExportedEvents+' events'+$(if($ResumeContext){' in this part; collection '+($priorEvents+$manifest.ExportedEvents)}else{''})+' | pages '+$manifest.Pages+' | '+[math]::Round($performance.EventsPerSecond,1)+' events/s | page: '+$phase+', local '+[math]::Round($localWatch.Elapsed.TotalSeconds,1)+'s') -ForegroundColor Cyan
   $pause=[Diagnostics.Stopwatch]::StartNew();try{Wait-S1EventPoll}finally{$performance.PacingSeconds+=$pause.Elapsed.TotalSeconds}
  }
  $manifest.State='FINISHED'
 }catch [System.Management.Automation.PipelineStoppedException]{$manifest.State='CANCELLED';$manifest.Error='Cancelled; partial output retained.';throw}
 catch [OperationCanceledException]{$manifest.State='CANCELLED';$manifest.Error='Cancelled; partial output retained.';throw}
 catch{$manifest.State='PARTIAL';$manifest.Error=$_.Exception.Message}
 finally{
  # Engine pipeline stops can bypass catch while still entering finally.
  if($manifest.State -eq 'IN_PROGRESS'){$manifest.State='CANCELLED'}
  if($manifest.State -eq 'CANCELLED'){$manifest.Error='Interrupted after '+$(if($checkpoint){$checkpoint.Events}else{0})+' events; partial output retained.'}
  if($localWatch -and $localWatch.IsRunning){$localWatch.Stop();$performance.LocalSeconds+=$localWatch.Elapsed.TotalSeconds}
  if($writer){
   try{
    if($manifest.State -ne 'FINISHED' -and $checkpoint){
     $writer.Flush();$data.SetLength($checkpoint.Length);$data.Position=$checkpoint.Length
     $manifest.ExportedEvents=$checkpoint.Events
    }
    $writer.WriteLine();$writer.WriteLine(']');$writer.Flush();$data.Flush($true);$closed=($null -ne $checkpoint)
   }catch{$manifest.Error+=' JSON close/flush failed.'}
   $writer.Dispose()
  }
  if($data){$data.Dispose()}
  $performance.ElapsedSeconds=$watch.Elapsed.TotalSeconds;$performance.EventsPerSecond=$manifest.ExportedEvents/[math]::Max(0.001,$performance.ElapsedSeconds)
  $manifest.JsonClosed=$closed;$manifest.RangeVerified=$lastRangeVerified;$manifest.FinishedUtc=[datetime]::UtcNow.ToString('o')
  if(-not $lastRangeVerified){$manifest.Warnings+=@('Resolved-range or event-boundary evidence is missing/invalid; completeness is UNKNOWN.')}
  if($manifest.State -eq 'FINISHED' -and $manifest.ExportedEvents -eq 0){$manifest.Warnings+=@('API returned zero events. Verify the same exact UTC range, account scope and UUID in the console, and confirm service-token Event Search visibility/retention. This does not establish that the device had no activity.')}
  $saved.TotalEvents=$priorEvents+$manifest.ExportedEvents
  if($checkpoint){$saved.Cursor=$checkpoint.Cursor;$saved.TimestampNs=$checkpoint.TimestampNs;$saved.Order=$checkpoint.Order;$saved.PrefixRangeVerified=$checkpoint.RangeVerified}
  $estimate=if($ResumeContext){$ResumeContext.EstimatedTotal}else{$manifest.EstimatedMatchCount}
  if($null -ne $estimate -and [double]$estimate -ne $saved.TotalEvents){$manifest.Warnings+=@('Estimated matches differ from exported events; completeness is uncertain.')}
  if($saved.LegacyBaseline){$manifest.Warnings+=@('Legacy source had no original checksum; earlier integrity cannot be established.')}
  if($closed){
   try{$saved.DataSha256=Get-S1FileDigest $full;$saved.DataBytes=([IO.FileInfo]::new($full)).Length;$saved.Eligible=($saved.Cursor -and -not $manifest.CursorExhausted -and $saved.PrefixRangeVerified)}catch{$manifest.Warnings+=@('Could not establish a data checksum; resume is unavailable.')}
  }
  if($ResumeContext){foreach($source in $ResumeContext.Sources){try{if((Get-S1FileDigest $source.Path) -cne $source.Sha256){$manifest.Warnings+=@('A prior collection file changed during export; collection integrity is uncertain.');$saved.Eligible=$false}}catch{$manifest.Warnings+=@('A prior collection file is unavailable; collection integrity is uncertain.');$saved.Eligible=$false}}}
  $manifest.Parts=@($priorParts)+@([pscustomobject]@{Number=$partNumber;DataFile=[IO.Path]::GetFileName($full);ManifestFile=[IO.Path]::GetFileName($manifestPath);ManifestSha256=$null;DataSha256=$saved.DataSha256;DataBytes=$saved.DataBytes;Events=$manifest.ExportedEvents})
  $manifest.Complete=($manifest.State -eq 'FINISHED' -and $manifest.CursorExhausted -and $closed -and $lastRangeVerified -and -not $manifest.Warnings.Count)
  if($meta){try{Write-S1BulkManifest $meta $manifest $Session}finally{$meta.Dispose()}}
  if($manifest.State -eq 'CANCELLED'){
   # Pipeline output is discarded on Ctrl+C; direct host output is best effort.
   try{$Host.UI.WriteLine(('Export interrupted after '+$manifest.ExportedEvents+' events. Complete: False. JSON closed: '+$closed+'.'));$Host.UI.WriteLine(('Partial output: '+$full+' | Manifest: '+$manifestPath))}catch{}
  }
  $summary=[pscustomobject]@{Path=$full;Manifest=$manifestPath;Events=$manifest.ExportedEvents;CollectionEvents=$saved.TotalEvents;ResumeAvailable=$saved.Eligible;Complete=$manifest.Complete;State=$manifest.State;Warnings=@($manifest.Warnings);Error=(Protect-S1EventValue $manifest.Error $Session)}
  if($manifest.Error -match 'HTTP 401'){if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};$Session.EventQueries.Clear()}
 }
 $summary
}
function Show-S1BulkPreview($Session,$Plan) {
 # Shallow-copy the plan: only the preview row limit changes, never the export plan.
 $preview=$Plan.PSObject.Copy();$preview.Limit=20
 Write-Host 'Preview only: up to 20 events from the exact selected scope/filter/time range. The full export plan is unchanged.' -ForegroundColor Cyan
 $report=Invoke-S1EventSearch $Session $preview
 Show-S1EventResults $report 'Export query preview (up to 20 events)'
}
function Start-S1BulkExport($Session) {
 $devices=Select-S1EventDevices $Session;if(-not $devices.Count){return}
 $expression=Read-Host 'Raw S1QL filter [Enter: all events for selected devices]; B back'
 if($expression -match '^(?i:b|q)$'){return}
 $hoursText=(Read-Host 'Lookback hours [400], 1-8760; C for custom UTC; B back').Trim()
 if($hoursText -match '^(?i:b|q)$'){return}
 $end=[DateTimeOffset]::UtcNow
 if($hoursText -eq 'C'){
  $a=Read-Host 'UTC start, ending Z';$b=Read-Host 'UTC end, ending Z'
  if($a -notmatch 'Z$' -or $b -notmatch 'Z$'){throw 'Use explicit UTC timestamps ending Z.'}
  $start=[DateTimeOffset]::Parse($a,[Globalization.CultureInfo]::InvariantCulture);$end=[DateTimeOffset]::Parse($b,[Globalization.CultureInfo]::InvariantCulture)
 }else{$hours=400;if($hoursText -and (-not [int]::TryParse($hoursText,[ref]$hours) -or $hours -lt 1 -or $hours -gt 8760)){throw 'Choose 1-8760 hours.'};$start=$end.AddHours(-$hours)}
 $mode=(Read-Host '1: All Data [default] | 2: EDR field validation only (not a product filter) | B back').Trim()
 if($mode -match '^(?i:b|q)$'){return};if($mode -notin @('','1','2')){throw 'Choose 1 or 2.'}
 $schema=if($mode -eq '2'){'EDR'}else{'AllData'}
 $sizeText=(Read-Host 'Events per API page, 1-5000 [1000]; larger pages reduce queries; smaller pages help with very large events (8 MiB limit)').Trim();$size=1000
 if($sizeText -and (-not [int]::TryParse($sizeText,[ref]$size) -or $size -lt 1 -or $size -gt 5000)){throw 'Choose 1-5000.'}
 $plan=New-S1BulkPlan $devices $start $end $expression $schema $size
 $path=(Read-Host 'Full .json output filename [Enter: timestamped local reports folder]; B back').Trim()
 if($path -match '^(?i:b|q)$'){return}
 if(-not $path){
  $root=[Environment]::GetFolderPath('LocalApplicationData');if(-not $root){$root=Join-Path $HOME '.local/share'}
  $dir=Join-Path $root 'Random-Toolkits/s1/reports'
  if($IsWindows){$null=[IO.Directory]::CreateDirectory($dir)}else{$null=[IO.Directory]::CreateDirectory($dir,([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute))}
  $path=Join-Path $dir ('s1-raw-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.json')
 }
 if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){return}
 (Protect-S1EventValue $plan $Session)|ConvertTo-Json -Depth 10|Out-Host
 Write-Host ('Output: '+$path+' | manifest: '+$path+'.manifest.json')
 Write-Host 'Streams full redacted raw records until cursor exhaustion. No row cap; 24h collection budget plus in-flight request/cleanup. Retention/permissions/API limits still apply. Ctrl+C retains partial files. No automatic resume.'
 $previewChoice=(Read-Host 'Preview up to 20 events before exporting? [y/N]; B back').Trim()
 if($previewChoice -match '^(?i:b|q)$'){return}
 if($previewChoice -match '^(?i:y|yes)$'){Show-S1BulkPreview $Session $plan}
 elseif($previewChoice -and $previewChoice -notmatch '^(?i:n|no)$'){throw 'Choose Y, N or B.'}
 if((Read-Host 'Start raw export? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 Export-S1RawEvents $Session $plan $path|Format-List|Out-Host
 Wait-S1MenuReturn
}
