#requires -Version 7.4
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1') -NoMenu
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;$false}catch{$true}}
# Keep the request window aligned with the fixed synthetic event timestamps below.
# A rolling wall-clock window eventually excludes these fixtures and fails unrelated CI runs.
$end=[DateTimeOffset]::Parse('2026-12-21T12:00:00Z');$devices=@([pscustomobject]@{computerName='PC1';uuid='fa80aac6bf4d42919cd42f5e861f6937';accountId='123'})
$script:plan=New-S1BulkPlan $devices $end.AddHours(-400) $end
Assert (([long]$plan.EndMs-[long]$plan.StartMs) -eq 400L*3600000 -and $plan.Query.Contains('agent.uuid = "fa80aac6bf4d42919cd42f5e861f6937"')) '400-hour export anchors exact device/account/time scope'
$body=New-S1EventBody $plan
Assert (-not $body.Contains('scheme') -and $body.log.limit -eq 1000) 'AllData omits schema restriction and page size is independent of total record count'
$large=New-S1BulkPlan $devices $end.AddHours(-400) $end '' AllData 5000
Assert ((New-S1EventBody $large).log.limit -eq 5000 -and (New-S1EventBody (New-S1EventPlan $devices $end.AddHours(-1) $end LOG '' 1000)).log.limit -eq 500) 'Bulk request may exceed 500 up to the client 5000 limit while interactive requests retain their 500-page cap'
Assert (Throws {New-S1BulkPlan $devices $end.AddHours(-1) $end '' AllData 5001}) 'Bulk page sizes above the bounded 5000 limit are rejected'
$edr=New-S1BulkPlan $devices $end.AddHours(-400) $end '' EDR 50
Assert ((New-S1EventBody $edr).scheme -eq 'edr' -and -not $edr.Query.Contains('i.scheme') -and $edr.Query -eq $plan.Query) 'EDR validates fields without injecting undocumented data-source predicates'
Assert (Throws {New-S1BulkPlan $devices $end.AddHours(-1) $end 'x=1 | group count()'}) 'Bulk export never substitutes aggregated PowerQuery for raw records'
Assert (Throws {New-S1BulkPlan $devices $end.AddDays(-366) $end}) 'Bulk range bounded independently of normal menu range'
$session=New-S1Session 'https://console.example.test' (ConvertTo-SecureString 'fixture-mgmt-secret' -AsPlainText -Force)
$session.EventToken=ConvertTo-SecureString 'fixture-event-secret' -AsPlainText -Force
$originalRead=${function:Read-S1QueryPage};$script:pages=[Collections.Generic.Queue[object]]::new();$script:requests=[Collections.Generic.List[object]]::new()
function Page($Matches,$Estimated=$null){[pscustomobject]@{Complete=$true;Cleanup='Deleted';Error='';Result=[pscustomobject]@{data=[pscustomobject]@{matches=@($Matches);estimatedMatchCount=$Estimated};resolvedTimeRange=[pscustomobject]@{start=([decimal]$script:plan.StartMs*1000000);end=([decimal]$script:plan.EndMs*1000000)}}}}
function Event($Cursor,$Time=1797000000000000000L){[pscustomobject]@{cursor=$Cursor;timestamp=$Time;values=[pscustomobject]@{'agent.uuid'=$devices[0].uuid;'src.process.cmdline'='fixture-event-secret';password='never-export';customField='complete-native-value'};serverInfo=[pscustomobject]@{extra='kept'}}}
function Read-S1QueryPage {param($Session,$Body,$Watch,$BudgetSeconds);$script:requests.Add($Body);if(-not $script:pages.Count){throw 'Fixture queue empty'};$next=$script:pages.Dequeue();if($next -is [string]){throw $next};$next}
function Wait-S1EventPoll {}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('s1-bulk-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($temp)
try{
 # Exercise the actual shared page reader through streaming export, not just completed-page mocks.
 $originalWire=${function:Invoke-S1EventWire};$mockRead=${function:Read-S1QueryPage}
 $script:wirePages=[Collections.Generic.Queue[object]]::new();$script:wireCalls=[Collections.Generic.List[object]]::new()
 function Invoke-S1EventWire {param($Session,$Operation,$Body,$Id,$LastStep)
  $script:wireCalls.Add([pscustomobject]@{Operation=$Operation;Body=$Body;Step=$LastStep})
  if($Operation -eq 'Delete'){return [pscustomobject]@{Status=204}}
  if(-not $script:wirePages.Count){throw 'Wire fixture queue exhausted'}
  [pscustomobject]@{Status=200;Valid=$true;Tag='fixture-route';Body=$script:wirePages.Dequeue();HttpMilliseconds=20.0;DecodeMilliseconds=5.0}
 }
 try{
  Set-Item Function:Read-S1QueryPage $originalRead
  $script:wirePages.Enqueue([pscustomobject]@{id='bulk-ready';data=$null;stepsCompleted=0;stepsTotal=10})
  $wireReady=(Page @((Event 'wire-row')) 1).Result
  $wireReady|Add-Member id 'bulk-ready';$wireReady|Add-Member stepsCompleted 2;$wireReady|Add-Member stepsTotal 10
  $script:wirePages.Enqueue($wireReady)
  $wireFinal=(Page @((Event 'wire-row')) 1).Result
  $wireFinal|Add-Member id 'bulk-ready';$wireFinal|Add-Member stepsCompleted 10;$wireFinal|Add-Member stepsTotal 10
  $script:wirePages.Enqueue($wireFinal)
  $wireEmpty=(Page @() 1).Result
  $wireEmpty|Add-Member id 'bulk-empty';$wireEmpty|Add-Member stepsCompleted 1;$wireEmpty|Add-Member stepsTotal 5
  $script:wirePages.Enqueue($wireEmpty)
  $wireEmptyFinal=(Page @() 1).Result
  $wireEmptyFinal|Add-Member id 'bulk-empty';$wireEmptyFinal|Add-Member stepsCompleted 5;$wireEmptyFinal|Add-Member stepsTotal 5
  $script:wirePages.Enqueue($wireEmptyFinal)
  $integrated=Export-S1RawEvents $session $plan (Join-Path $temp 'wire.json')
  $integratedMeta=Get-Content $integrated.Manifest -Raw|ConvertFrom-Json
  $integratedRows=@(Get-Content $integrated.Path -Raw|ConvertFrom-Json)
  $wireLaunches=@($script:wireCalls|Where-Object Operation -eq Launch)
  Assert ($integrated.Complete -and $integratedRows.Count -eq 1 -and $integratedMeta.CursorExhausted -and $integratedMeta.Pages -eq 2) 'Real page reader waits through unfinished nonempty/empty data and streams final snapshots until cursor exhaustion'
  Assert ($integratedMeta.Performance.TimedResponses -eq 5 -and $integratedMeta.Performance.HttpSeconds -ge 0.1 -and $integratedMeta.Performance.DecodeRedactSeconds -ge 0.025 -and $integratedMeta.Performance.EventsPerSecond -gt 0 -and $integratedMeta.Performance.LocalSeconds -ge 0) 'Bulk manifest aggregates bounded request/decode timings separately from local processing and throughput'
  Assert ($integratedMeta.FirstPageDiagnostics.Polls -eq 2 -and $integratedMeta.FirstPageDiagnostics.Initial.StepsTotal -eq 10 -and $integratedMeta.LastPageDiagnostics.Latest.StepsCompleted -eq 5 -and $integratedMeta.LastPageDiagnostics.Readiness -eq 'DataWithFinishedProgress') 'Manifest preserves bounded first/last page progress evidence'
  Assert ((Get-Content $integrated.Manifest -Raw) -notmatch 'bulk-ready|bulk-empty|fixture-route' -and ($integratedMeta.FirstPageDiagnostics|ConvertTo-Json -Depth 10) -notmatch 'wire-row' -and $integratedMeta.Resume.Cursor -eq 'wire-row') 'Job IDs/routing tags remain absent; the event cursor appears only in the explicit resume checkpoint, not page diagnostics'
  Assert ($wireLaunches.Count -eq 2 -and $wireLaunches[1].Body.log.cursor -eq 'wire-row' -and @($script:wireCalls|Where-Object Operation -eq Delete).Count -eq 2 -and $session.EventQueries.Count -eq 0) 'Integrated export continues with oldest exclusive cursor and cleans both owned jobs'
 }finally{Set-Item Function:Invoke-S1EventWire $originalWire;Set-Item Function:Read-S1QueryPage $mockRead}
 $script:pages.Enqueue((Page @((Event 'old'),(Event 'new')) 3));$script:pages.Enqueue((Page @((Event 'older')) 3));$script:pages.Enqueue((Page @() 3))
 $path=Join-Path $temp 'raw.json';$result=Export-S1RawEvents $session $plan $path
 $events=Get-Content $path -Raw|ConvertFrom-Json;$meta=Get-Content ($path+'.manifest.json') -Raw|ConvertFrom-Json
 Assert ($result.Complete -and $events.Count -eq 3 -and $meta.CursorExhausted -and $meta.JsonClosed) 'Continues after short pages until an explicit empty page, producing valid JSON and complete manifest'
 Assert ($events[0].cursor -eq 'new' -and $events[2].cursor -eq 'older' -and $script:requests[1].log.cursor -eq 'old' -and $script:requests[1].log.exclusive) 'Native ascending wire order is reversed and oldest exclusive cursor continues paging'
 Assert ($events[0].values.customField -eq 'complete-native-value' -and $events[0].serverInfo.extra -eq 'kept') 'Full native event fields are retained instead of just menu summary columns'
 $text=Get-Content $path -Raw
 Assert ($text -notmatch 'fixture-event-secret|never-export' -and $events[0].values.password -eq '[REDACTED]') 'Existing secret/token redaction remains effective in raw export'
 $before=[IO.File]::ReadAllText($path);$count=$script:requests.Count;$collision=Export-S1RawEvents $session $plan $path
 Assert (-not $collision.Complete -and [IO.File]::ReadAllText($path) -ceq $before -and $script:requests.Count -eq $count) 'Existing export/manifest files never overwritten and no query submitted on collision'
 # Descending wire responses must continue from the oldest, never the first/newest cursor.
 $script:requests.Clear()
 $descFirst=@(for($i=401;$i -ge 202;$i--){Event ('desc'+$i) (1797000000000000000L+$i)})
 $descSecond=@(for($i=201;$i -ge 2;$i--){Event ('desc'+$i) (1797000000000000000L+$i)})
 $script:pages.Enqueue((Page $descFirst 401));$script:pages.Enqueue((Page $descSecond 401));$script:pages.Enqueue((Page @((Event 'desc1' 1797000000000000001L)) 401));$script:pages.Enqueue((Page @() 401))
 $descending=Export-S1RawEvents $session $plan (Join-Path $temp 'descending.json')
 $descendingRows=@(Get-Content $descending.Path -Raw|ConvertFrom-Json);$descendingMeta=Get-Content $descending.Manifest -Raw|ConvertFrom-Json
 Assert ($descending.Complete -and $descending.Events -eq 401 -and $script:requests[1].log.cursor -eq 'desc202' -and $script:requests[2].log.cursor -eq 'desc2') 'Descending 200-row pages continue from their oldest cursor and export beyond the first page'
 Assert ($descendingRows[0].cursor -eq 'desc401' -and $descendingRows[-1].cursor -eq 'desc1' -and $descendingMeta.FirstPageOrdering.WireOrder -eq 'Descending') 'Newest-first output and safe manifest evidence reflect actual descending wire timestamps, including one-nanosecond differences'
 $mixed=Page @((Event 'mixed1' 1797000000000000001L),(Event 'mixed3' 1797000000000000003L),(Event 'mixed2' 1797000000000000002L)) 3
 $script:pages.Enqueue($mixed);$mixedResult=Export-S1RawEvents $session $plan (Join-Path $temp 'mixed.json')
 Assert (-not $mixedResult.Complete -and $mixedResult.Events -eq 0 -and $mixedResult.Error -match 'mixed timestamp order') 'Mixed wire order stops without guessing a continuation cursor or streaming an unsafe page'
 # Page-wide serialization must preserve strings that contain JSON syntax and Unicode.
 $special=Event 'escaped';$special.values|Add-Member escaped "comma, bracket ], quote `" backslash \ newline`n雪"
 $script:pages.Enqueue((Page @($special) 1));$script:pages.Enqueue((Page @() 1))
 $escaped=Export-S1RawEvents $session $plan (Join-Path $temp 'escaped.json');$escapedRows=@(Get-Content $escaped.Path -Raw|ConvertFrom-Json)
 Assert ($escaped.Complete -and $escapedRows.Count -eq 1 -and $escapedRows[0].values.escaped -ceq $special.values.escaped) 'Page JSON serialization preserves delimiters, escaping, Unicode and single-event arrays'
 # A larger response must be exported in full, without an implicit 500-record cutoff.
 $wide=@(for($i=0;$i -lt 1000;$i++){Event ('wide'+$i) 1797000000000000000L})
 $script:pages.Enqueue((Page $wide 1000));$script:pages.Enqueue((Page @() 1000));$script:requests.Clear()
 $wideExport=Export-S1RawEvents $session $plan (Join-Path $temp 'wide.json')
 Assert ($wideExport.Complete -and $wideExport.Events -eq 1000 -and $script:requests[0].log.limit -eq 1000 -and @(Get-Content $wideExport.Path -Raw|ConvertFrom-Json).Count -eq 1000) 'A 1000-record bulk response writes every event and continues to explicit cursor exhaustion'
 # Reuse only pages marked by the client reader after HTTP-boundary filtering.
 $safePage=Page @((Event 'already-safe')) 1;$safePage.Result=Protect-S1EventValue $safePage.Result $session;$safePage|Add-Member RedactedByClient $true
 $safeEmpty=Page @() 1;$safeEmpty|Add-Member RedactedByClient $true
 $savedProtect=${function:Protect-S1EventValue};$script:batchRedactions=0
 function Protect-S1EventValue($Value,$Session){if($Value -and $Value.PSObject.Properties['matches']){$script:batchRedactions++};& $savedProtect $Value $Session}
 try{
  $script:pages.Enqueue($safePage);$script:pages.Enqueue($safeEmpty)
  $reused=Export-S1RawEvents $session $plan (Join-Path $temp 'reused.json')
  $reusedText=Get-Content $reused.Path -Raw
  Assert ($reused.Complete -and $script:batchRedactions -eq 0 -and $reusedText -notmatch 'fixture-event-secret|never-export' -and ($reusedText|ConvertFrom-Json)[0].values.password -eq '[REDACTED]') 'Already filtered native records export without a second batch traversal and retain secret redaction'
  $fake=Page @((Event 'payload-only')) 1;$fake.Result|Add-Member RedactedByClient $true;$fake.Result.data|Add-Member RedactedByClient $true;$fake|Add-Member RedactedByClient 'true'
  $script:pages.Enqueue($fake);$script:pages.Enqueue((Page @() 1))
  $fallback=Export-S1RawEvents $session $plan (Join-Path $temp 'fallback.json')
  Assert ($fallback.Complete -and $script:batchRedactions -eq 2 -and (Get-Content $fallback.Path -Raw) -notmatch 'fixture-event-secret|never-export') 'Payload flags and string markers do not suppress fallback filtering for custom/unmarked providers'
 }finally{Set-Item Function:Protect-S1EventValue $savedProtect}
 # Exceed BOTH interactive caps: 10200 events / 51 nonempty pages plus explicit exhaustion.
 for($p=0;$p -lt 51;$p++){$batch=@(for($i=0;$i -lt 200;$i++){[pscustomobject]@{cursor=('p'+$p+'c'+$i);timestamp=1797000000000000000L;values=[pscustomobject]@{value=$i}}});$script:pages.Enqueue((Page $batch 10200))}
 $script:pages.Enqueue((Page @() 10200));$many=Export-S1RawEvents $session $plan (Join-Path $temp 'many.json')
 $manyMeta=Get-Content $many.Manifest -Raw|ConvertFrom-Json
 Assert ($many.Complete -and $many.Events -eq 10200 -and $manyMeta.Pages -eq 52 -and (Get-Content $many.Path -Raw|ConvertFrom-Json).Count -eq 10200) 'Streaming export has no interactive 10000-row or 50-page cutoff'
 # Reproduce cursor-resolved upper bounds across 12 x 500 rows, including the reported +1 ns boundary.
 $script:requests.Clear();$base=1797000000000000000L
 for($p=0;$p -lt 12;$p++){
  $highest=6000-$p*500;$batch=@(for($i=$highest;$i -gt $highest-500;$i--){Event ('range'+$i) ($base+$i)})
  $rangePage=Page $batch 6000
  if($p -gt 0){$rangePage.Result.resolvedTimeRange.end=[decimal]$base+$highest+1+($p%2)}
  $script:pages.Enqueue($rangePage)
 }
 $rangeEmpty=Page @() 6000;$rangeEmpty.Result.resolvedTimeRange.end=[decimal]$base+1;$script:pages.Enqueue($rangeEmpty)
 $cursorRange=Export-S1RawEvents $session $plan (Join-Path $temp 'cursor-range.json');$cursorRangeMeta=Get-Content $cursorRange.Manifest -Raw|ConvertFrom-Json
 Assert ($cursorRange.Complete -and $cursorRange.Events -eq 6000 -and $cursorRangeMeta.Pages -eq 13 -and $cursorRangeMeta.CursorRangePages -eq 12 -and $cursorRangeMeta.LastPageRange.Mode -eq 'CursorBoundary') 'Cursor upper bounds at previous oldest or +1 ns continue beyond 5500 events until explicit empty-page exhaustion'
 Assert (@($script:requests|Where-Object {$_.startTime -ne $plan.StartMs -or $_.endTime -ne $plan.EndMs}).Count -eq 0 -and @(Get-Content $cursorRange.Path -Raw|ConvertFrom-Json).Count -eq 6000) 'All requests retain the original fixed range while validated server cursor bounds produce complete JSON'
 foreach($badRange in @('Gap','Start','Expansion')){
  $script:pages.Enqueue((Page @((Event ('boundary'+$badRange) $base)) 2))
  $badPage=Page @((Event ('bad'+$badRange) ($base-1))) 2
  $badPage.Result.resolvedTimeRange.end=[decimal]$base+1
  if($badRange -eq 'Gap'){$badPage.Result.resolvedTimeRange.end=[decimal]$base-1}
  if($badRange -eq 'Start'){$badPage.Result.resolvedTimeRange.start++}
  if($badRange -eq 'Expansion'){$badPage.Result.resolvedTimeRange.end=[decimal]$plan.EndMs*1000000+1}
  $script:pages.Enqueue($badPage)
  $rejectedRange=Export-S1RawEvents $session $plan (Join-Path $temp ('bad-range-'+$badRange+'.json'))
  $rejectedMeta=Get-Content $rejectedRange.Manifest -Raw|ConvertFrom-Json
  Assert (-not $rejectedRange.Complete -and $rejectedRange.Events -eq 1 -and -not $rejectedMeta.RangeVerified -and $rejectedMeta.LastPageRange.Mode -eq 'Rejected') ('Unrelated cursor range '+$badRange+' remains partial, retains earlier rows and marks range evidence invalid')
 }
 $script:pages.Enqueue((Page @((Event 'forward-boundary' $base)) 2))
 $forward=Page @((Event 'forward' ($base+1))) 2;$forward.Result.resolvedTimeRange.end=[decimal]$base+1;$script:pages.Enqueue($forward)
 $forwardResult=Export-S1RawEvents $session $plan (Join-Path $temp 'forward.json')
 Assert (-not $forwardResult.Complete -and $forwardResult.Events -eq 1 -and $forwardResult.Error -match 'move forward') 'Cursor-bound range cannot certify events newer than its prior oldest boundary'
 # Failure keeps valid earlier JSON records and a partial manifest.
 $script:pages.Enqueue((Page @((Event 'partial'))));$script:pages.Enqueue('Fixture HTTP 429')
 $partial=Export-S1RawEvents $session $plan (Join-Path $temp 'partial.json');$partialMeta=Get-Content $partial.Manifest -Raw|ConvertFrom-Json
 Assert (-not $partial.Complete -and $partialMeta.State -eq 'PARTIAL' -and $partialMeta.JsonClosed -and (Get-Content $partial.Path -Raw|ConvertFrom-Json).Count -eq 1) 'API/rate failures retain earlier raw records with explicit partial coverage'
 $script:pages.Enqueue((Page @((Event 'dup'))));$script:pages.Enqueue((Page @((Event 'dup'),(Event 'new-on-bad-page'))))
 $dup=Export-S1RawEvents $session $plan (Join-Path $temp 'duplicate.json')
 Assert (-not $dup.Complete -and $dup.Events -eq 1 -and $dup.Error -match 'Repeated event cursor') 'Overlap rejects the entire unsafe page before streaming new records and never becomes a successful full export'
 $wrong=Page @((Event 'wrong'));$wrong.Result.resolvedTimeRange.end--;$script:pages.Enqueue($wrong)
 $bad=Export-S1RawEvents $session $plan (Join-Path $temp 'range.json')
 Assert (-not $bad.Complete -and $bad.Error -match 'different time range' -and -not (Get-Content $bad.Manifest -Raw|ConvertFrom-Json).RangeVerified) 'Server range narrowing is not silently accepted as complete'
 $missing=Page @();$missing.Result.resolvedTimeRange=$null;$script:pages.Enqueue($missing)
 $unknown=Export-S1RawEvents $session $plan (Join-Path $temp 'unknown.json')
 Assert (-not $unknown.Complete -and (Get-Content $unknown.Manifest -Raw|ConvertFrom-Json).CursorExhausted) 'Cursor exhaustion without resolved-range evidence stays UNKNOWN'
 $script:pages.Enqueue((Page @() 0));$zero=Export-S1RawEvents $session $plan (Join-Path $temp 'zero.json')
 Assert (-not $zero.Complete -and $zero.State -eq 'FINISHED' -and ($zero.Warnings -join ' ') -match 'zero events') 'A zero-row API response remains explicitly uncertain even with zero estimate and matching range'
 $script:pages.Enqueue((Page @() 10));$estimate=Export-S1RawEvents $session $plan (Join-Path $temp 'estimate.json')
 Assert (-not $estimate.Complete) 'Estimated match discrepancy remains visible rather than falsely certifying completion'
 # Cancellation after one page retains records and does not report completion.
 $savedWait=${function:Wait-S1EventPoll};function Wait-S1EventPoll {throw [OperationCanceledException]::new('fixture cancellation')}
 $script:pages.Enqueue((Page @((Event 'cancelled'))));$cancelPath=Join-Path $temp 'cancelled.json'
 Assert (Throws {Export-S1RawEvents $session $plan $cancelPath}) 'Cancellation propagates to the caller'
 $cancel=Get-Content ($cancelPath+'.manifest.json') -Raw|ConvertFrom-Json
 Assert ($cancel.State -eq 'CANCELLED' -and -not $cancel.Complete -and $cancel.JsonClosed) 'Cancellation retains JSON records and cancelled manifest'
 Set-Item Function:Wait-S1EventPoll $savedWait
 # An actual engine stop can bypass catch, unlike the exception fixture above.
 $stopPath=Join-Path $temp 'engine-stop.json';$readyPath=Join-Path $temp 'engine-stop.ready'
 $child=[powershell]::Create()
 try{
  $source=@'
param($Toolkit,$Path,$Ready)
$ErrorActionPreference='Stop'
. $Toolkit -NoMenu
$s=New-S1Session 'https://console.example.test' (ConvertTo-SecureString 'fixture-secret' -AsPlainText -Force)
$s.EventToken=ConvertTo-SecureString 'fixture-event' -AsPlainText -Force
$end=[DateTimeOffset]::Parse('2026-12-21T12:00:00Z')
$p=New-S1BulkPlan @([pscustomobject]@{computerName='PC1';uuid='fixture';accountId='123'}) $end.AddHours(-400) $end
function Read-S1QueryPage {
 param($Session,$Body,$Watch,$BudgetSeconds)
 [pscustomobject]@{Complete=$true;Cleanup='Deleted';Error='';Result=[pscustomobject]@{data=[pscustomobject]@{matches=@([pscustomobject]@{cursor='committed';timestamp=1797000000000000000L;values=@{message='synthetic'}});estimatedMatchCount=1};resolvedTimeRange=[pscustomobject]@{start=([decimal]$p.StartMs*1000000);end=([decimal]$p.EndMs*1000000)}}}
}
function Wait-S1EventPoll {[IO.File]::WriteAllText($Ready,'ready');Start-Sleep -Seconds 30}
try{Export-S1RawEvents $s $p $Path|Out-Null}finally{Disconnect-S1Session $s}
'@
  $null=$child.AddScript($source).AddArgument((Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1')).AddArgument($stopPath).AddArgument($readyPath)
  $async=$child.BeginInvoke();$timer=[Diagnostics.Stopwatch]::StartNew()
  while(-not [IO.File]::Exists($readyPath) -and $timer.Elapsed.TotalSeconds -lt 15 -and -not $async.IsCompleted){Start-Sleep -Milliseconds 25}
  Assert ([IO.File]::Exists($readyPath)) 'Engine-stop fixture reaches a completed page checkpoint without any live requests'
  $child.Stop();try{$null=$child.EndInvoke($async)}catch{}
  $stopped=Get-Content ($stopPath+'.manifest.json') -Raw|ConvertFrom-Json
  $stoppedRows=@(Get-Content $stopPath -Raw|ConvertFrom-Json -ErrorAction Stop)
  Assert ($stopped.State -eq 'CANCELLED' -and -not $stopped.Complete -and -not $stopped.CursorExhausted -and $stopped.JsonClosed -and $stopped.ExportedEvents -eq 1 -and $stoppedRows.Count -eq 1 -and $stopped.Error -match 'Interrupted after 1 events') 'Actual pipeline stop writes valid partial JSON and a cancelled count instead of leaving IN_PROGRESS'
  $stoppedResume=Read-S1ResumeContext ($stopPath+'.manifest.json')
  Assert ($stopped.Resume.Eligible -and $stopped.Resume.DataSha256 -and $stoppedResume.TotalEvents -eq 1 -and $stoppedResume.Cursor -eq 'committed') 'Actual engine cancellation leaves a checksummed manifest that the resume validator accepts'
 }finally{if($child.InvocationStateInfo.State -eq 'Running'){$child.Stop()};$child.Dispose()}
 # Interrupt a real stream after writing a separator/record prefix, before its page checkpoint.
 if(-not ('S1PartialWriteFixture' -as [type])){
  Add-Type -TypeDefinition @'
using System;
using System.IO;
public class S1PartialWriteFixture : FileStream {
 public bool Armed; public bool Fired;
 public S1PartialWriteFixture(string path) : base(path,FileMode.CreateNew,FileAccess.Write) {}
 public override void Write(byte[] buffer,int offset,int count) { WriteCore(buffer,offset,count); }
 public override void Write(ReadOnlySpan<byte> buffer) { var copy=buffer.ToArray(); WriteCore(copy,0,copy.Length); }
 private void WriteCore(byte[] buffer,int offset,int count) {
  if(Armed && !Fired && count>0) { Fired=true; base.Write(buffer,offset,Math.Min(8,count)); throw new OperationCanceledException("Fixture mid-page interruption"); }
  base.Write(buffer,offset,count);
 }
}
'@
 }
 $faultPath=Join-Path $temp 'mid-page.json';$savedNewFile=${function:New-S1ExportFile};$savedPause=${function:Wait-S1EventPoll};$script:faultStream=$null
 function New-S1ExportFile([string]$Path){if($Path -eq $faultPath){$script:faultStream=[S1PartialWriteFixture]::new($Path);return $script:faultStream};& $savedNewFile $Path}
 function Wait-S1EventPoll {$script:faultStream.Armed=$true}
 try{
  $script:pages.Enqueue((Page @((Event 'saved-page')) 2));$script:pages.Enqueue((Page @((Event 'unfinished-page')) 2))
  Assert (Throws {Export-S1RawEvents $session $plan $faultPath}) 'Mid-page cancellation propagates after a real partial stream write'
  $fault=Get-Content ($faultPath+'.manifest.json') -Raw|ConvertFrom-Json;$faultRows=@(Get-Content $faultPath -Raw|ConvertFrom-Json -ErrorAction Stop)
  Assert ($script:faultStream.Fired -and $fault.State -eq 'CANCELLED' -and $fault.JsonClosed -and -not $fault.Complete -and $fault.ExportedEvents -eq 1 -and $faultRows.Count -eq 1 -and $faultRows[0].cursor -eq 'saved-page') 'Rollback removes the unfinished page and its comma, preserving exactly the committed records as valid JSON'
 }finally{Set-Item Function:New-S1ExportFile $savedNewFile;Set-Item Function:Wait-S1EventPoll $savedPause}
 # Export preview reuses the anchored plan and changes only its own row limit.
 $savedSearch=${function:Invoke-S1EventSearch};$savedResults=${function:Show-S1EventResults}
 function Invoke-S1EventSearch($Session,$Plan){$script:previewPlan=$Plan;[pscustomobject]@{Query=$Plan}}
 function Show-S1EventResults($Report,$Title){$script:previewTitle=$Title}
 try{
  $originalLimit=$plan.Limit;Show-S1BulkPreview $session $plan
  Assert ($plan.Limit -eq $originalLimit -and $script:previewPlan.Limit -eq 20 -and $script:previewPlan.Query -ceq $plan.Query -and $script:previewPlan.StartMs -eq $plan.StartMs -and $script:previewPlan.EndMs -eq $plan.EndMs -and ($script:previewPlan.DeviceUuids -join ',') -eq ($plan.DeviceUuids -join ',') -and $script:previewTitle -match 'preview') 'Preview uses the exact export query/scope and 400-hour anchored range without mutating its full-export limit'
 }finally{Set-Item Function:Invoke-S1EventSearch $savedSearch;Set-Item Function:Show-S1EventResults $savedResults}
 # Declined UI confirmation must not reserve files or submit a search.
 $originalHost=${function:Read-Host};$originalSelect=${function:Select-S1EventDevices}
 $script:answers=[Collections.Generic.Queue[string]]::new()
 $declined=Join-Path $temp 'declined.json'
 foreach($answer in @('','400','','200',$declined,'N','N')){$script:answers.Enqueue($answer)}
 function Read-Host {param($Prompt);if(-not $script:answers.Count){throw 'Unexpected UI prompt'};$script:answers.Dequeue()}
 function Select-S1EventDevices {param($Session);return ,$devices}
 try{$count=$script:requests.Count;Start-S1BulkExport $session;Assert (-not (Test-Path $declined) -and $script:requests.Count -eq $count -and $script:answers.Count -eq 0) 'Bulk preview requires explicit confirmation before reserving files or launching a query'}
 finally{if($originalHost){Set-Item Function:Read-Host $originalHost}else{Remove-Item Function:Read-Host};Set-Item Function:Select-S1EventDevices $originalSelect}
 # Opting into preview still requires a separate final export confirmation.
 $savedHost=${function:Read-Host};$savedSelect=${function:Select-S1EventDevices};$savedPreview=${function:Show-S1BulkPreview}
 $script:answers=[Collections.Generic.Queue[string]]::new();$script:previewCalls=0;$previewDeclined=Join-Path $temp 'preview-declined.json'
 foreach($answer in @('','400','','1000',$previewDeclined,'Y','N')){$script:answers.Enqueue($answer)}
 function Read-Host {param($Prompt);if(-not $script:answers.Count){throw 'Unexpected UI prompt'};$script:answers.Dequeue()}
 function Select-S1EventDevices($Session){return ,$devices}
 function Show-S1BulkPreview($Session,$Plan){$script:previewCalls++;Assert ($Plan.Limit -eq 1000) 'Preview receives the full plan before making its bounded copy'}
 try{
  $count=$script:requests.Count;Start-S1BulkExport $session
  Assert ($script:previewCalls -eq 1 -and $script:answers.Count -eq 0 -and $script:requests.Count -eq $count -and -not (Test-Path $previewDeclined) -and -not (Test-Path ($previewDeclined+'.manifest.json'))) 'Preview opt-in does not authorize full export or reserve its files when final confirmation is declined'
 }finally{if($savedHost){Set-Item Function:Read-Host $savedHost}else{Remove-Item Function:Read-Host};Set-Item Function:Select-S1EventDevices $savedSelect;Set-Item Function:Show-S1BulkPreview $savedPreview}
 $script:pages.Enqueue('HTTP 401 fixture-event-secret')
 $rejected=Export-S1RawEvents $session $plan (Join-Path $temp 'rejected.json')
 $rejectedText=Get-Content $rejected.Manifest -Raw
 Assert (-not $rejected.Complete -and -not $session.EventToken -and $session.Connected -and $session.Token.Length -gt 0) 'Rejected SDL credential is cleared without losing MGMT access'
 Assert ($rejected.Error -notmatch 'fixture-event-secret' -and $rejectedText -notmatch 'fixture-event-secret') '401 export manifest and summary redact the credential before disposal'
 if(-not $IsWindows){$mode=[IO.File]::GetUnixFileMode($path);Assert (($mode -band ([IO.UnixFileMode]::GroupRead -bor [IO.UnixFileMode]::OtherRead)) -eq 0) 'Export files are owner-only on Unix'}
}finally{Set-Item Function:Read-S1QueryPage $originalRead;Disconnect-S1Session $session;Remove-Item $temp -Recurse -Force}
Write-Output 'S1 streaming raw JSON export tests passed; all data synthetic, no customer API requests.'
