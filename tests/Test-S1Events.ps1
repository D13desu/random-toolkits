#requires -Version 7.4
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1') -NoMenu
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;$false}catch{$true}}
$end=[DateTimeOffset]::UtcNow;$devices=@([pscustomobject]@{computerName='PC1';uuid='uuid-a';accountId='123'},[pscustomobject]@{computerName='PC2';uuid='uuid-b';accountId='456'})
$plan=New-S1EventPlan $devices $end.AddHours(-4) $end LOG 'event.category = "dns"' 2
$body=New-S1EventBody $plan
Assert ($body.queryType -eq 'LOG' -and -not $body.tenant -and $body.accountIds.Count -eq 2 -and $body.log.filter -match 'uuid-a.*uuid-b') 'Explicit accounts and UUID filter scope the same fixed UTC window'
Assert ($body.log.limit -eq 2 -and $body.log.ascending -eq $false -and -not $body.Contains('pq')) 'LOG request matches Swagger attributes without PQ fields'
$pq=New-S1EventPlan $devices $end.AddHours(-1) $end PQ 'event.dns.request contains "a|b" | group count() by endpoint.name' 2
$pqBody=New-S1EventBody $pq
Assert ($pqBody.pq.resultType -eq 'TABLE' -and $pqBody.pq.query -match '\| limit 3$' -and -not $pqBody.Contains('log')) 'PowerQuery uses TABLE schema and a sentinel row cap; quoted pipe preserved'
$next=New-S1EventBody $plan 'opaque/+=cursor'
Assert ($next.log.exclusive -and $next.log.cursor -eq 'opaque/+=cursor') 'LOG continuation uses documented exclusive cursor'
Assert (Throws {New-S1EventPlan $devices $end.AddHours(-1) $end LOG 'x=1 | group count()' 2}) 'LOG pipeline cannot be submitted as an ambiguous filter'
Assert (Throws {New-S1EventPlan $devices $end.AddHours(-1) $end LOG ') OR true // hide' 2}) 'Unbalanced/comment filter cannot hide appended device restriction'
Assert (Throws {New-S1EventPlan @([pscustomobject]@{uuid='x';accountId=''}) $end.AddHours(-1) $end LOG '' 2}) 'Missing account scope cannot silently become tenant/global search'
Assert (Throws {New-S1EventPlan $devices $end.AddDays(-8) $end LOG '' 2}) 'Overbroad time window rejected'
Assert ((ConvertFrom-S1EventTimestamp '1700000000123456789') -eq '2023-11-14T22:13:20.1234567+00:00') 'Nanosecond epoch conversion avoids floating-point precision loss'

$creation=ConvertTo-S1EventRow ([pscustomobject]@{timestamp=1700000000000000000L;values=[pscustomobject]@{'src.process.name'='w3wp.exe';'src.process.cmdline'='worker';'tgt.process.name'='powershell.exe';'tgt.process.cmdline'='powershell.exe -File example.ps1'}})
Assert ($creation.Process -eq 'w3wp.exe' -and $creation.TargetProcess -eq 'powershell.exe' -and $creation.TargetCommandLine.Contains('example.ps1')) 'Event summary preserves both creator and newly launched process/command line'

# Redact both credentials in one tree traversal, including keys and nested arrays.
$dual=New-S1Session 'https://console.example.test' (ConvertTo-SecureString 'fixture-one' -AsPlainText -Force)
$dual.EventToken=ConvertTo-SecureString 'fixture-two' -AsPlainText -Force
try{
 $value=[pscustomobject]@{'fixture-one.key'=@([pscustomobject]@{message='fixture-one / fixture-two';password='never-export';count=42});text='nonsecret';flag=$true}
 $safe=Protect-S1EventValue $value $dual;$text=$safe|ConvertTo-Json -Depth 20
 Assert ($text -notmatch 'fixture-one|fixture-two|never-export' -and $safe.'[REDACTED].key'[0].message -eq '[REDACTED] / [REDACTED]' -and $safe.'[REDACTED].key'[0].count -eq 42 -and $safe.flag) 'Single-traversal redaction removes both credentials and secret fields while preserving keys, arrays and scalar data'
}finally{Disconnect-S1Session $dual}

# Real HttpClient boundary with a synthetic handler; no remote HTTP.
Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
public class S1EventFixtureHandler : HttpMessageHandler {
 public int Status=200; public string Json="{}"; public string Tag="route-1"; public int Calls;
 public string Method,Uri,Auth,Forward,Content;
 protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage req,CancellationToken cancel) {
  Calls++;Method=req.Method.Method;Uri=req.RequestUri.ToString();Auth=req.Headers.Authorization.ToString();
  Forward=req.Headers.Contains("X-Dataset-Query-Forward-Tag") ? string.Join("",req.Headers.GetValues("X-Dataset-Query-Forward-Tag")) : "";
  Content=req.Content==null ? "" : await req.Content.ReadAsStringAsync();
  var response=new HttpResponseMessage((HttpStatusCode)Status);response.Content=new StringContent(Json);
  if(Tag!=null) response.Headers.TryAddWithoutValidation("X-Dataset-Query-Forward-Tag",Tag);
  return response;
 }
}
'@
$secret='SYNTHETIC-EVENT-SECRET-ONLY';$session=New-S1Session 'https://console.example.test' (ConvertTo-SecureString 'SYNTHETIC-MGMT-SECRET' -AsPlainText -Force)
$session.EventToken=ConvertTo-SecureString $secret -AsPlainText -Force
$session.Client.Dispose();$handler=[S1EventFixtureHandler]::new();$session.Client=[Net.Http.HttpClient]::new($handler)
$handler.Json='{"id":"query-1","data":null,"stepsCompleted":0,"stepsTotal":1}'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert ($handler.Method -eq 'POST' -and $handler.Uri -eq 'https://console.example.test/sdl/v2/api/queries' -and $handler.Auth -eq ('Bearer '+$secret)) 'Launch is the fixed SDL query resource with Bearer service authentication'
Assert (($handler.Content|ConvertFrom-Json).queryType -eq 'LOG' -and $reply.Tag -eq 'route-1') 'JSON request and required routing response header preserved'
Assert (Throws {Invoke-S1EventWire $session Delete -Id 'unowned-agent-id'}) 'No arbitrary query/endpoint DELETE can be dispatched'
$session.EventQueries['query-1']=[pscustomobject]@{Origin=$session.Origin;Tag='route-1'}
$null=Invoke-S1EventWire $session Poll -Id 'query-1' -LastStep 4
Assert ($reply.HttpMilliseconds -ge 0 -and $reply.DecodeMilliseconds -ge 0) 'Wire boundary returns numeric HTTP/decode timing without response contents'
Assert ($handler.Method -eq 'GET' -and $handler.Uri -match '\?lastStepSeen=4$' -and $handler.Forward -eq 'route-1') 'Poll sends required lastStepSeen and original routing tag'
$session.EventQueries['evil']=[pscustomobject]@{Origin='https://other.example.test';Tag='x'}
Assert (Throws {Invoke-S1EventWire $session Poll -Id evil}) 'Foreign-origin ownership cannot be reused'
$session.EventQueries.Remove('evil')
$handler.Status=204;$null=Remove-S1OwnedQuery $session 'query-1'
Assert ($handler.Method -eq 'DELETE' -and $handler.Forward -eq 'route-1' -and $session.EventQueries.Count -eq 0) 'Owned-query DELETE acknowledges 204 and releases only local ownership'
$handler.Status=200;$handler.Json='{"id":"q","data":{"matches":[{"values":{"text":"'+$secret+'","apiToken":"hidden"}}]}}'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert (($reply.Body|ConvertTo-Json -Depth 20) -notmatch $secret -and $reply.Body.data.matches[0].values.apiToken -eq '[REDACTED]') 'Service-token echoes and secret fields redacted'
Assert ($reply.RedactedByClient -is [bool] -and $reply.RedactedByClient) 'HTTP redaction marker is computed only after JSON parsing and credential filtering'
$handler.Json='{malformed'
$invalid=Invoke-S1EventWire $session Launch -Body $body
Assert (-not $invalid.Valid -and -not $invalid.RedactedByClient) 'Malformed JSON cannot receive the client redaction marker'
$handler.Json='{"id":"q","data":{"columns":[{"name":"count","cellType":"NUMBER"}],"values":[[1]],"warnings":[],"omittedEvents":0,"discardedArrayItems":0,"partialResultsDueToTimeLimit":false}}'
$reply=Invoke-S1EventWire $session Launch -Body $pqBody
Assert ($reply.Body.data.values -is [array] -and $reply.Body.data.values[0] -is [array] -and $reply.Body.data.values[0][0] -eq 1) 'HTTP parsing/redaction preserves a one-row one-column PowerQuery matrix'

# Exercise the endpoint picker with the real cache path and synthetic menu choices.
$session.Cache['agents']=[pscustomobject]@{Records=$devices;Complete=$true}
$originalMenu=${function:Show-PcMenu};$script:pickerCalls=0
function Show-PcMenu {param($Title,$Items,$State,[switch]$Filterable,$Commands,$HeaderLines);$script:pickerCalls++;if($script:pickerCalls -le 2){return [pscustomobject]@{Action='Select';Item=$Items[$script:pickerCalls-1]}};[pscustomobject]@{Action='Command';Command='D'}}
try{$picked=Select-S1EventDevices $session;Assert ($picked.Count -eq 2 -and @($picked.uuid|Select-Object -Unique).Count -eq 2) 'Device picker toggles multiple endpoints before completing selection'}finally{Set-Item Function:Show-PcMenu $originalMenu}

# Supplied Swagger BadRequestError: code/message/details[].field/message.
$handler.Status=400
$handler.Json='{"code":"invalid_argument","message":"Unknown field i.scheme","details":[{"field":"log.filter","message":"Rejected '+$secret+' and SYNTHETIC-MGMT-SECRET\u001b[31m"}],"headers":{"Authorization":"DO-NOT-EXPORT-HEADER"},"input":{"raw":"DO-NOT-EXPORT-INPUT"}}'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert ($reply.Status -eq 400 -and $reply.Reason -match 'Unknown field i.scheme' -and $reply.Reason -match 'log.filter') 'Structured 400 reason and validation field are exposed'
Assert ($reply.Reason -notmatch ($secret+'|SYNTHETIC-MGMT-SECRET|DO-NOT-EXPORT') -and $reply.Reason -notmatch '[\x00-\x1f\x7f-\x9f]') 'Error output redacts both credentials, ignores headers/input and strips terminal controls'
$launchError=Read-S1QueryPage $session $body ([Diagnostics.Stopwatch]::StartNew()) 1
Assert (-not $launchError.Complete -and $launchError.Error -match 'HTTP 400.*Unknown field i.scheme' -and $session.EventQueries.Count -eq 0) 'Server reason propagates through query lifecycle without retry or unknown-ID cleanup'
$handler.Json='"DO-NOT-EXPORT-JSON-STRING"'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert (-not $reply.Reason) 'Arbitrary JSON primitive bodies are not treated as diagnostic fields'
$handler.Json='<html>DO-NOT-EXPORT-HTML</html>'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert (-not $reply.Reason) 'Non-JSON error bodies are never dumped to terminal/manifests'
$handler.Json='{"message":"'+('x'*6000)+'"}'
$reply=Invoke-S1EventWire $session Launch -Body $body
Assert ($reply.Reason.Length -le 2070 -and $reply.Reason.EndsWith('[truncated]')) 'Verbose server reasons are bounded'
$handler.Status=200

# Lifecycle mock responses use exactly the supplied Swagger QueryResult/LogResultData/TableResultData shapes.
$originalWire=${function:Invoke-S1EventWire};$script:replies=[Collections.Generic.Queue[object]]::new();$script:calls=[Collections.Generic.List[object]]::new()
function Reply($Body,$Status=200,$Tag='route-fixture'){[pscustomobject]@{Status=$Status;Valid=$true;Tag=$Tag;Body=$Body}}
function Query($Id,$Data,$Step=1,$Total=1){[pscustomobject]@{id=$Id;data=$Data;stepsCompleted=$Step;stepsTotal=$Total;error=$null;resolvedTimeRange=[pscustomobject]@{start=1700000000000000000;end=1700001000000000000}}}
function Event($Cursor,$Time,$Device='PC1'){[pscustomobject]@{cursor=$Cursor;timestamp=[long]$Time;values=[pscustomobject]@{'endpoint.name'=$Device;'agent.uuid'='uuid-a';'event.category'='dns';'event.dns.request'='example.test'};serverInfo=[pscustomobject]@{serverHost=$Device}}}
function Invoke-S1EventWire {param($Session,$Operation,$Body,$Id,$LastStep);$script:calls.Add([pscustomobject]@{Operation=$Operation;Body=$Body;Id=$Id;Step=$LastStep});if($Operation -eq 'Delete'){return (Reply $null 204)};if(-not $script:replies.Count){throw 'Fixture queue exhausted'};$next=$script:replies.Dequeue();if($next -is [string]){throw $next};$next}
function Wait-S1EventPoll {}
# Do not assume the production gateway always exposes an unwrapped QueryResult.
$wrappedStart=[pscustomobject]@{data=[pscustomobject]@{id='q.opaque-id';stepsCompleted=0;stepsTotal=1};errors=@()}
$wrappedDone=[pscustomobject]@{data=(Query 'q.opaque-id' ([pscustomobject]@{matches=@();estimatedMatchCount=0}));errors=@()}
$script:calls.Clear();$script:replies.Enqueue((Reply $wrappedStart));$script:replies.Enqueue((Reply $wrappedDone))
$wrapped=Invoke-S1EventSearch $session $plan
Assert ($wrapped.Complete -and $wrapped.Results.Count -eq 0 -and $session.EventQueries.Count -eq 0) 'Data-enveloped launch with omitted pending data polls to completion and cleans its opaque dotted ID'
Assert ($script:calls[1].Id -ceq 'q.opaque-id' -and $script:calls[-1].Operation -eq 'Delete') 'Polling and deletion retain the exact ID returned inside the launch envelope'
foreach($badId in @('.','..','../q','q/../other','q/./other','q%2F..','q?x=1',"q`n")) {Assert (-not (Test-S1QueryId $badId)) ('Unsafe query ID rejected without creating a URI: '+($badId -replace '[\x00-\x1f]','?'))}
Assert ((Test-S1QueryId 'q.a_b-c/+=') -and -not (Test-S1QueryId 123)) 'Opaque base64/URL-safe dots accepted; non-string IDs rejected'
$unownedCount=$script:calls.Count
$script:replies.Enqueue((Reply ([pscustomobject]@{queryId='DO-NOT-GUESS';data=$null})))
$shapeReport=Invoke-S1EventSearch $session $plan
Assert (-not $shapeReport.Complete -and ($shapeReport.Errors -join ' ') -match 'queryId:String' -and ($shapeReport.Errors -join ' ') -notmatch 'DO-NOT-GUESS') 'Unexpected response exposes property types, not candidate ID values'
Assert ($script:calls.Count -eq $unownedCount+1 -and $session.EventQueries.Count -eq 0) 'Missing/unknown ID never triggers retry, poll or arbitrary cleanup'
$ambiguous=Query 'DO-NOT-CHOOSE-ROOT' (Query 'DO-NOT-CHOOSE-NESTED' $null)
Assert (Throws {Resolve-S1QueryResult $ambiguous}) 'Conflicting root/wrapped query results are not guessed'
Assert (Throws {Resolve-S1QueryResult ([pscustomobject]@{id='NOT-A-JOB-ID';data=$null;errors=@([pscustomobject]@{message='Failed request'})})}) 'Error envelopes never register a request ID as a query ID'
$script:replies.Enqueue((Reply ([pscustomobject]@{data=$null;errors=@([pscustomobject]@{message='Fixture backend denied launch'})})))
$envelopeError=Invoke-S1EventSearch $session $plan
Assert (-not $envelopeError.Complete -and ($envelopeError.Errors -join ' ') -match 'Fixture backend denied launch') 'HTTP 200 error envelopes are surfaced instead of classified as successful empty queries'
$script:replies.Enqueue((Reply (Query 'expected' $null 0 1)));$script:replies.Enqueue((Reply ([pscustomobject]@{data=(Query 'other' $null);errors=@()})))
$wrongWrapped=Invoke-S1EventSearch $session $plan
Assert (-not $wrongWrapped.Complete -and ($wrongWrapped.Errors -join ' ') -match 'mismatched' -and $session.EventQueries.Count -eq 0) 'Wrapped poll IDs must exactly match the owned launch ID'

# Non-null placeholders with unfinished counters must keep polling, including nonempty data.
$script:calls.Clear();$script:replies.Enqueue((Reply (Query 'ready-launch' ([pscustomobject]@{matches=@();estimatedMatchCount=0}) 1 4)))
$script:replies.Enqueue((Reply (Query 'ready-launch' ([pscustomobject]@{matches=@((Event 'ready-row' 1700000000000000000));estimatedMatchCount=1}) 4 4)))
$ready=Invoke-S1EventSearch $session $plan
Assert ($ready.Complete -and $ready.Results.Count -eq 1 -and $script:calls.Count -eq 3 -and $script:calls[-1].Operation -eq 'Delete') 'Empty launch placeholder with unfinished counters waits for actual rows and cleans the owned query'
$script:calls.Clear();$script:replies.Enqueue((Reply (Query 'ready-poll' $null 4 4)))
$script:replies.Enqueue((Reply (Query 'ready-poll' ([pscustomobject]@{matches=@((Event 'first' 1700000000000000000));estimatedMatchCount=2}) 4 8)))
$script:replies.Enqueue((Reply (Query 'ready-poll' ([pscustomobject]@{matches=@((Event 'first' 1700000000000000000),(Event 'second' 1700000001000000000));estimatedMatchCount=2}) 8 8)))
$readyRows=Invoke-S1EventSearch $session (New-S1EventPlan $devices $end.AddHours(-1) $end LOG '' 3)
Assert ($readyRows.Results.Count -eq 2 -and @($script:calls|Where-Object Operation -eq Poll).Count -eq 2 -and @($script:calls|Where-Object { $_.Operation -eq 'Poll' -and $_.Step -ne 0 }).Count -eq 0) 'Null data with equal counters and nonempty unfinished data both poll from step zero without dropping earlier rows'
$script:replies.Enqueue((Reply (Query 'stalled' ([pscustomobject]@{matches=@();estimatedMatchCount=0}) 1 5)))
$stalled=Read-S1QueryPage $session (New-S1EventBody $plan) ([Diagnostics.Stopwatch]::StartNew()) 0
Assert (-not $stalled.Complete -and $stalled.Error -match 'time budget' -and $stalled.Diagnostics.Latest.StepsTotal -eq 5 -and $stalled.Diagnostics.Latest.Matches -eq 0 -and $session.EventQueries.Count -eq 0) 'Unfinished empty data times out with safe progress evidence and cleanup, never empty success'
$script:replies.Enqueue((Reply ([pscustomobject]@{id='missing-progress';data=[pscustomobject]@{matches=@();estimatedMatchCount=0}})))
$withoutProgress=Invoke-S1EventSearch $session $plan
Assert (-not $withoutProgress.Complete -and ($withoutProgress.Warnings -join ' ') -match 'without both progress') 'Missing progress evidence remains uncertain in interactive reports'

# Only the final client envelope can establish redaction provenance, never payload fields.
$forged=Query 'payload-marker' ([pscustomobject]@{matches=@();estimatedMatchCount=0;RedactedByClient=$true})
$forged|Add-Member RedactedByClient $true
$script:replies.Enqueue((Reply $forged))
$untrusted=Read-S1QueryPage $session (New-S1EventBody $plan) ([Diagnostics.Stopwatch]::StartNew()) 120
Assert ($untrusted.Complete -and -not $untrusted.RedactedByClient) 'API root/data fields cannot claim the page reader client marker'
$markedReply=Reply (Query 'client-marker' ([pscustomobject]@{matches=@();estimatedMatchCount=0}))
$markedReply|Add-Member RedactedByClient $true;$script:replies.Enqueue($markedReply)
$trusted=Read-S1QueryPage $session (New-S1EventBody $plan) ([Diagnostics.Stopwatch]::StartNew()) 120
Assert ($trusted.Complete -and $trusted.RedactedByClient -and $session.EventQueries.Count -eq 0) 'Completed page propagates the final client-envelope marker and retains owned cleanup'
$pendingMarked=Reply (Query 'final-only' $null 0 1);$pendingMarked|Add-Member RedactedByClient $true
$script:replies.Enqueue($pendingMarked);$script:replies.Enqueue((Reply (Query 'final-only' ([pscustomobject]@{matches=@();estimatedMatchCount=0}))))
$finalOnly=Read-S1QueryPage $session (New-S1EventBody $plan) ([Diagnostics.Stopwatch]::StartNew()) 120
Assert ($finalOnly.Complete -and -not $finalOnly.RedactedByClient) 'A marked pending response cannot authorize an unmarked final response'

$session.EventQueries.Clear();$script:calls.Clear();$script:replies.Enqueue((Reply (Query 'q1' $null 2 4)));$script:replies.Enqueue((Reply (Query 'q1' ([pscustomobject]@{matches=@((Event 'old' 1700000000000000000),(Event 'new' 1700000001000000000));estimatedMatchCount=2}) 4 4)))
# Two rows fill limit=2: output is conservatively capped and continuation remains possible.
$report=Invoke-S1EventSearch $session $plan
Assert ($report.Results.Count -eq 2 -and $report.Results[0].Device -eq 'PC1' -and $report.Results[0].TimestampNs -eq '1700000001000000000') 'Ascending API results browsed newest-first with original nanoseconds'
Assert ($script:calls[1].Operation -eq 'Poll' -and $script:calls[1].Step -eq 0) 'Actual lifecycle polls from step zero to retain the full page snapshot'
Assert ($script:calls[-1].Operation -eq 'Delete' -and $session.EventQueries.Count -eq 0) 'Successful query cleaned up before displaying results'
Assert (-not $report.Complete -and $report.HasMore) 'A full configured result cap is never certified exhaustive'
# Continue backwards: API response is ascending; next request must use oldest cursor, not the last wire event.
$many=New-S1EventPlan $devices $end.AddHours(-1) $end LOG '' 501
$first=@(for($i=0;$i -lt 500;$i++){Event ('c'+$i) 1700000000000000000L})
$script:calls.Clear();$script:replies.Enqueue((Reply (Query 'page1' ([pscustomobject]@{matches=$first;estimatedMatchCount=500}))));$script:replies.Enqueue((Reply (Query 'page2' ([pscustomobject]@{matches=@();estimatedMatchCount=500}))))
$paged=Invoke-S1EventSearch $session $many
$launches=@($script:calls|Where-Object Operation -eq Launch)
Assert ($launches.Count -eq 2 -and $launches[1].Body.log.cursor -eq 'c0' -and $launches[1].Body.log.exclusive) 'Next page uses oldest wire cursor even for equal timestamps, with exclusive=true'
Assert ($paged.Complete -and $paged.Results.Count -eq 500 -and $paged.Pages -eq 2) 'Exhausted cursor pages retain all unique events'
# Detect descending wire order using exact nanoseconds, preserving native fields and oldest cursor.
$desc=@(for($i=500;$i -ge 1;$i--){Event ('d'+$i) (1700000000000000000L+$i)})
$script:calls.Clear();$script:replies.Enqueue((Reply (Query 'desc1' ([pscustomobject]@{matches=$desc;estimatedMatchCount=500}))));$script:replies.Enqueue((Reply (Query 'desc2' ([pscustomobject]@{matches=@();estimatedMatchCount=500}))))
$descReport=Invoke-S1EventSearch $session $many
$descLaunches=@($script:calls|Where-Object Operation -eq Launch)
Assert ($descReport.Complete -and $descReport.Results[0].TimestampNs -eq '1700000000000000500' -and $descLaunches[1].Body.log.cursor -eq 'd1') 'Descending wire pages remain newest-first and page from oldest timestamp without floating-point precision loss'
$ascPage=ConvertTo-S1LogPage @((Event 'a1' 1700000000000000001L),(Event 'a2' 1700000000000000002L))
Assert ($ascPage.WireOrder -eq 'Ascending' -and $ascPage.Events[0].cursor -eq 'a2' -and $ascPage.Events[-1].cursor -eq 'a1') 'Ascending wire pages reverse with exact nanosecond order'
$tied=ConvertTo-S1LogPage @((Event 't2' 1700000000000000000L),(Event 't1' 1700000000000000000L)) Descending
Assert ($tied.WireOrder -eq 'Equal' -and $tied.Events[-1].cursor -eq 't1') 'Equal-only pages retain previously observed descending order for tie continuation'
Assert (Throws {ConvertTo-S1LogPage @([pscustomobject]@{cursor='missing'})}) 'Missing timestamps never produce a guessed continuation cursor'
$wrappedNumber=1797000000000000001L;$wrappedNumber|Add-Member -NotePropertyName FixtureMetadata -NotePropertyValue 'not-a-JSON-field'
$safeNumber=Protect-S1Value $wrappedNumber
Assert ($safeNumber -is [long] -and [string]$safeNumber -eq '1797000000000000001' -and (Protect-S1Value $true) -eq $true) 'Redaction preserves wrapped integer timestamps and booleans instead of replacing scalars with objects'
# Empty result / API error / expired query / partial earlier pages / malformed routing.
$script:replies.Enqueue((Reply (Query 'empty' ([pscustomobject]@{matches=@();estimatedMatchCount=0}))))
$empty=Invoke-S1EventSearch $session $plan
Assert ($empty.Complete -and $empty.Results.Count -eq 0 -and $empty.Cleanup[0] -eq 'Deleted') 'Completed empty search still performs required cleanup'
$script:replies.Enqueue((Reply (Query 'broken' $null 0 1)));$script:replies.Enqueue((Reply $null 404))
$failed=Invoke-S1EventSearch $session $plan
Assert (-not $failed.Complete -and ($failed.Errors -join ' ') -match 'HTTP 404' -and $session.EventQueries.Count -eq 0) 'Query expiry remains UNKNOWN and cleanup runs'
$script:replies.Enqueue((Reply (Query 'denied' $null 0 1)));$script:replies.Enqueue((Reply ([pscustomobject]@{id='different';data=$null})))
$failed=Invoke-S1EventSearch $session $plan
Assert (-not $failed.Complete -and ($failed.Errors -join ' ') -match 'mismatched') 'Wrong query ID is never followed'
$script:replies.Enqueue((Reply $null 403))
$denied=Invoke-S1EventSearch $session $plan
Assert (-not $denied.Complete -and $session.Connected -and $session.Token.Length -gt 0) 'SDL permission denial preserves working management diagnostics'
# Query errors are not an empty success.
$errorResult=Query 'error' ([pscustomobject]@{matches=@();estimatedMatchCount=0});$errorResult.error=[pscustomobject]@{message='Invalid field'};$script:replies.Enqueue((Reply $errorResult))
$errorReport=Invoke-S1EventSearch $session $plan
Assert (-not $errorReport.Complete -and ($errorReport.Errors -join ' ') -match 'Invalid field') 'Structured QueryResult.error takes precedence even when data is present'
# PowerQuery TABLE data, omission flags, arbitrary column names and credential redaction.
$table=[pscustomobject]@{columns=@([pscustomobject]@{name='endpoint.name';cellType='STRING'},[pscustomobject]@{name='Raw';cellType='STRING'},[pscustomobject]@{name='Console';cellType='STRING'},[pscustomobject]@{name='password';cellType='STRING'});values=@(,@('PC1','raw-column','original-console','sensitive'));warnings=@();omittedEvents=0;discardedArrayItems=0;partialResultsDueToTimeLimit=$false;matchCount=1}
$script:replies.Enqueue((Reply (Query 'pq1' $table 4 4)))
$pqReport=Invoke-S1EventSearch $session $pq
Assert ($pqReport.Complete -and $pqReport.Results[0].Raw -eq 'raw-column' -and $pqReport.Results[0].Console -eq 'original-console') 'PowerQuery preserves column names that overlap wrapper fields'
Assert ($pqReport.Results[0].password -eq '[REDACTED]' -and $pqReport.Records[0].password -eq '[REDACTED]') 'Sensitive PQ column values redacted in summary and detailed exports'
$table.omittedEvents=5;$script:replies.Enqueue((Reply (Query 'pq2' $table)))
$pqPartial=Invoke-S1EventSearch $session $pq
Assert (-not $pqPartial.Complete -and $pqPartial.Warnings.Count -gt 0) 'Server omissions cannot be labelled complete'
# Cleanup failure stops new launches and remains recoverable only with the original session ownership.
$realMock=${function:Invoke-S1EventWire}
function Invoke-S1EventWire {param($Session,$Operation,$Body,$Id,$LastStep);if($Operation -eq 'Delete'){return (Reply $null 503)};& $realMock -Session $Session -Operation $Operation -Body $Body -Id $Id -LastStep $LastStep}
$script:replies.Enqueue((Reply (Query 'leftover' ([pscustomobject]@{matches=@();estimatedMatchCount=0}))))
$unclean=Invoke-S1EventSearch $session $plan
Assert (-not $unclean.Complete -and $session.EventQueries.ContainsKey('leftover')) 'Unconfirmed cleanup is visible and ownership retained'
Assert (Throws {Invoke-S1EventSearch $session $plan}) 'Pending cleanup prevents accumulating unowned server jobs'
Set-Item Function:Invoke-S1EventWire $realMock
$null=Remove-S1OwnedQuery $session 'leftover'
# Cancellation still cleans the owned job before propagating.
$script:replies.Enqueue((Reply (Query 'cancelled' $null 0 1)))
function Wait-S1EventPoll {throw [OperationCanceledException]::new('fixture cancellation')}
Assert (Throws {Invoke-S1EventSearch $session $plan}) 'Cancelled query propagates cancellation'
Assert ($session.EventQueries.Count -eq 0) 'Cancellation cleans up the owned query'

$temp=Join-Path ([IO.Path]::GetTempPath()) ('s1-events-'+[guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp
try{
 $file=Join-Path $temp 'events.csv';$null=Export-S1Report $pqReport $file CSV;$csv=Import-Csv $file
 Assert ($csv.Console -eq 'original-console' -and $csv.__s1_Console -eq $session.Origin) 'CSV metadata does not overwrite query output columns'
 $json=Join-Path $temp 'events.json';$null=Export-S1Report $pqReport $json JSON;$text=[IO.File]::ReadAllText($json)
 Assert ($text -notmatch $secret -and $text -notmatch 'route-fixture' -and $text -notmatch 'SYNTHETIC-MGMT-SECRET') 'Reports export no token or routing header'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
$script:replies.Enqueue((Reply $null 401))
$rejectedPlan=New-S1EventPlan $devices $end.AddHours(-1) $end LOG ('event.dns.request = "'+$secret+'"') 2
$expired=Invoke-S1EventSearch $session $rejectedPlan
Assert (($expired|ConvertTo-Json -Depth 40) -notmatch $secret) 'Rejected service credential is redacted before disposal, including query text'
Assert ($null -eq $session.EventToken -and $session.Connected -and $session.Token.Length -gt 0) 'SDL 401 clears only the rejected search credential, preserving MGMT access'
Disconnect-S1Session $session
Write-Output 'SentinelOne Event Search tests passed; all HTTP/query data synthetic, no customer console queried.'
