# SDL Long Running Query contract from the supplied swagger_2.1.json.
# POST launches a read query; GET polls it; DELETE only releases this client's owned query job.
function Protect-S1EventValue($Value,$Session) {
 $pointers=[Collections.Generic.List[IntPtr]]::new();$secrets=[Collections.Generic.List[string]]::new()
 try{
  foreach($token in @($Session.Token,$Session.EventToken)){
   if(-not $token){continue}
   $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($token);$pointers.Add($pointer)
   $secrets.Add([Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer))
  }
  # Apply both credentials in a single traversal; plaintext remains call-local.
  Protect-S1Value -Value $Value -Secrets $secrets.ToArray()
 }
 finally{foreach($pointer in $pointers){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)};$secrets.Clear();$pointers.Clear()}
}
function New-S1EventPlan {
 param([object[]]$Devices,[DateTimeOffset]$Start,[DateTimeOffset]$End,[ValidateSet('LOG','PQ')][string]$Mode='LOG',[string]$Expression='',[ValidateRange(1,10000)][int]$Limit=1000,[switch]$Bulk)
 if($Devices.Count -lt 1 -or $Devices.Count -gt 20){throw 'Select 1-20 endpoints.'}
 $maxDays=if($Bulk){365}else{7};if($Bulk -and $Mode -ne 'LOG'){throw 'Bulk export supports raw LOG events only.'}
 if($End -le $Start -or ($End-$Start).TotalDays -gt $maxDays -or $End -gt [DateTimeOffset]::UtcNow.AddMinutes(1)){throw ('Choose an increasing time window of at most '+$maxDays+' days, ending no later than now.')}
 if($Expression.Length -gt 16000 -or $Expression -match '[\x00-\x1f\x7f]'){throw 'Use a single-line expression up to 16000 characters without control characters.'}
 $uuid=@();$accounts=@();$names=@()
 foreach($device in $Devices){
  if([string]$device.uuid -notmatch '^[A-Za-z0-9._:-]{1,256}$' -or [string]$device.accountId -notmatch '^\d{1,32}$'){throw 'Each selected endpoint needs its reported UUID and account ID; no name-only or global-scope fallback.'}
  $uuid+=[string]$device.uuid;$accounts+=[string]$device.accountId;$names+=[string]$device.computerName
 }
 $uuid=@($uuid|Select-Object -Unique);$accounts=@($accounts|Select-Object -Unique)
 $scope='('+((@($uuid|ForEach-Object {'agent.uuid = "'+$_+'"'})) -join ' OR ')+')'
 # Locate the first real pipeline separator, respecting quotes/escapes. Reject unbalanced filters/comments.
 $quote=[char]0;$escaped=$false;$depth=0;$split=-1
 for($i=0;$i -lt $Expression.Length;$i++){
  $ch=$Expression[$i]
  if($escaped){$escaped=$false;continue}
  if($quote -ne [char]0){if($ch -eq '\'){$escaped=$true}elseif($ch -eq $quote){$quote=[char]0};continue}
  if($ch -in @([char]34,[char]39)){$quote=$ch;continue}
  if($ch -eq '/' -and $i+1 -lt $Expression.Length -and $Expression[$i+1] -eq '/'){throw 'Single-line query comments are not supported; they can hide the device filter.'}
  if($ch -eq '('){$depth++};if($ch -eq ')'){$depth--;if($depth -lt 0){throw 'Unbalanced filter parentheses.'}}
  if($ch -eq '|'){if($depth -ne 0){throw 'Pipeline inside an unclosed filter is not supported.'};$split=$i;break}
 }
 if($split -lt 0 -and ($depth -ne 0 -or $quote -ne [char]0 -or $escaped)){throw 'Unterminated filter quote/parentheses.'}
 if($Mode -eq 'LOG' -and $split -ge 0){throw 'Use PowerQuery mode for expressions containing pipeline commands.'}
 $leading=if($split -ge 0){$Expression.Substring(0,$split).Trim()}else{$Expression.Trim()}
 $pipeline=if($split -ge 0){$Expression.Substring($split)}else{''}
 $filter=if($leading){'('+ $leading +') AND '+$scope}else{$scope}
 $query=if($Mode -eq 'PQ'){$filter+' '+$pipeline+' | limit '+($Limit+1)}else{$filter}
 [pscustomobject]@{Mode=$Mode;Query=$query.Trim();StartUtc=$Start.ToUniversalTime().ToString('o');EndUtc=$End.ToUniversalTime().ToString('o');StartMs=$Start.ToUnixTimeMilliseconds().ToString([Globalization.CultureInfo]::InvariantCulture);EndMs=$End.ToUnixTimeMilliseconds().ToString([Globalization.CultureInfo]::InvariantCulture);AccountIds=$accounts;DeviceUuids=$uuid;DeviceNames=$names;Limit=$Limit;Scope=$(if($Mode -eq 'PQ'){'Selected account IDs; device UUID restriction in initial filter only. Advanced joins/unions/subqueries can reference other devices in these authorized accounts.'}else{'Selected account IDs and endpoint UUID filter; token/retention/data-source visibility still applies.'})}
}
function New-S1EventBody($Plan,[string]$Cursor='') {
 $body=[ordered]@{queryType=$Plan.Mode;queryPriority='LOW';tenant=$false;accountIds=@($Plan.AccountIds);startTime=$Plan.StartMs;endTime=$Plan.EndMs}
 if($Plan.PSObject.Properties['Schema'] -and $Plan.Schema -eq 'EDR'){$body['scheme']='edr'}
 if($Plan.Mode -eq 'LOG'){
  $pageLimit=if($Plan.PSObject.Properties['ExportKind'] -and $Plan.ExportKind -eq 'StreamingRawJSON'){$Plan.Limit}else{[math]::Min(500,$Plan.Limit)}
  $body['log']=[ordered]@{filter=$Plan.Query;limit=$pageLimit;ascending=$false}
  if($Cursor){$body['log']['cursor']=$Cursor;$body['log']['exclusive']=$true}
 }elseif($Plan.Mode -eq 'PQ'){$body['pq']=[ordered]@{query=$Plan.Query;resultType='TABLE';frequency='LOW'}}else{throw 'Unsupported search mode.'}
 $body
}
function Test-S1QueryId($Id) {
 if($Id -isnot [string] -or -not $Id -or $Id.Length -gt 4096 -or $Id -notmatch '\A[A-Za-z0-9_+=/.-]+\z'){return $false}
 # Dots inside opaque IDs are valid; dot path segments are never valid IDs.
 foreach($segment in $Id.Split('/')){if($segment -in @('.','..')){return $false}}
 $true
}
function Get-S1QueryShape($Value) {
 $describe={param($Object)
  if($null -eq $Object){return 'null'}
  if($Object -isnot [pscustomobject]){return $Object.GetType().Name}
  $items=@(foreach($property in @($Object.PSObject.Properties|Select-Object -First 12)){
   $name=([string]$property.Name -replace '[^A-Za-z0-9_.-]','?');if($name.Length -gt 40){$name=$name.Substring(0,40)}
   $type=if($null -eq $property.Value){'null'}else{$property.Value.GetType().Name}
   $name+':'+$type
  });'{'+($items -join ',')+'}'
 }
 $shape='root '+(& $describe $Value)
 if($Value -is [pscustomobject] -and $Value.PSObject.Properties['data']){$shape+='; data '+(& $describe $Value.data)}
 $shape
}
function Resolve-S1QueryResult($Value) {
 # Support the documented QueryResult and a single MGMT-style data envelope.
 # Do not hunt through event records or infer IDs from unrelated metadata.
 if($Value -is [pscustomobject] -and @($Value.errors|Where-Object {$null -ne $_}).Count){throw ('Query response reported errors: '+(Get-S1QueryErrorText $Value))}
 $root=$Value -is [pscustomobject] -and $Value.PSObject.Properties['id']
 $nested=$Value -is [pscustomobject] -and $Value.data -is [pscustomobject] -and $Value.data.PSObject.Properties['id']
 if($root -and $nested){throw ('Ambiguous query response; refusing to choose an ID. Shape: '+(Get-S1QueryShape $Value))}
 if($root){return $Value}
 if($nested){
  if($Value.error -or @($Value.errors|Where-Object {$null -ne $_}).Count){throw ('Query envelope reported errors: '+(Get-S1QueryErrorText $Value))}
  return $Value.data
 }
 $reason=Get-S1QueryErrorText $Value
 throw ('Unsupported query response; no ID will be guessed. Shape: '+(Get-S1QueryShape $Value)+$(if($reason){'. Server: '+$reason}else{''}))
}

function New-S1EventUri($Session,[ValidateSet('Launch','Poll','Delete')][string]$Operation,[string]$Id='',[int]$LastStep=0) {
 if(-not $Session.EventToken -or -not $Session.Client){throw 'Configure an Event Search service token first.'}
 if($Operation -eq 'Launch'){if(-not $Session.Connected){throw 'Connect to a console first.'};return [uri]($Session.Origin+'/sdl/v2/api/queries')}
 if(-not (Test-S1QueryId $Id) -or -not $Session.EventQueries.ContainsKey($Id)){throw 'Only a query launched and registered by this session can be polled/deleted.'}
 $owned=$Session.EventQueries[$Id]
 if($owned.Origin -ne $Session.Origin -or -not $owned.Tag -or $owned.Tag.Length -gt 8192 -or $owned.Tag -match '[\x00-\x1f\x7f]'){throw 'Owned query origin/routing header unavailable; refusing an unverified request.'}
 $path=$Session.Origin+'/sdl/v2/api/queries/'+[uri]::EscapeDataString($Id)
 if($Operation -eq 'Poll'){if($LastStep -lt 0){throw 'Invalid lastStepSeen.'};$path+='?lastStepSeen='+$LastStep}
 [uri]$path
}
# Error envelopes are untrusted. Select only diagnostic strings; never dump a
# response body, request headers, input values, routing tags or arbitrary objects.
function Get-S1QueryErrorText($Value) {
 if($Value -isnot [pscustomobject]){return ''}
 $parts=[Collections.Generic.List[string]]::new()
 foreach($container in @($Value,$Value.error)){
  if(-not $container){continue}
  if($container -is [string]){$parts.Add($container);continue}
  foreach($name in @('code','message','detail')){if($container.$name -is [string] -and $container.$name){$parts.Add([string]$container.$name)}}
  foreach($entry in @($container.details)+@($container.errors)+@($container.detail)){
   if($parts.Count -ge 12){break}
   if($entry -is [string]){if($entry){$parts.Add($entry)};continue}
   if(-not $entry){continue}
   $label=if($entry.field -is [string]){$entry.field+': '}else{''}
   foreach($name in @('message','msg','detail','title')){if($entry.$name -is [string] -and $entry.$name){$parts.Add($label+[string]$entry.$name)}}
  }
 }
 $text=(@($parts|Select-Object -Unique) -join ' | ') -replace '[\x00-\x1f\x7f-\x9f]',' '
 if($text.Length -gt 2048){$text=$text.Substring(0,2048)+' [truncated]'}
 $text
}
function Format-S1QueryHttpError($Reply,[string]$Operation) {
 $category=switch([int]$Reply.Status){400{'Request/query rejected; check fields, schema mode, time and account parameters.'} 401{'SDL credentials rejected.'} 403{'SDL query permission/scope denied.'} 404{'Query endpoint/job unavailable or expired.'} 429{'SDL rate limit reached.'} default{'SDL service/HTTP error.'}}
 $reason=if($Reply.PSObject.Properties['Reason']){[string]$Reply.Reason}else{''}
 'Event Search '+$Operation+' HTTP '+$Reply.Status+'. '+$category+$(if($reason){' Server: '+$reason}else{' No structured server reason returned.'})
}
function Invoke-S1EventWire {
 param($Session,[ValidateSet('Launch','Poll','Delete')][string]$Operation,$Body=$null,[string]$Id='',[int]$LastStep=0)
 $uri=New-S1EventUri $Session $Operation $Id $LastStep
 $method=switch($Operation){'Launch'{'POST'} 'Poll'{'GET'} 'Delete'{'DELETE'}}
 $request=$null;$response=$null;$pointer=[IntPtr]::Zero;$plain='';$cancel=[Threading.CancellationTokenSource]::new(10000)
 try{
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Session.EventToken);$plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
  if($plain -match '[^\x21-\x7e]'){throw 'Invalid token format.'}
  $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($method),$uri)
  $request.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$plain);$request.Headers.Accept.ParseAdd('application/json')
  if($Operation -eq 'Launch'){$request.Content=[Net.Http.StringContent]::new(($Body|ConvertTo-Json -Depth 10 -Compress),[Text.Encoding]::UTF8,'application/json')}
  else{$null=$request.Headers.TryAddWithoutValidation('X-Dataset-Query-Forward-Tag',$Session.EventQueries[$Id].Tag)}
  $httpWatch=[Diagnostics.Stopwatch]::StartNew()
  $response=$Session.Client.SendAsync($request,$cancel.Token).GetAwaiter().GetResult()
  $raw=if($response.Content){$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()}else{''}
  $httpWatch.Stop();$decodeWatch=[Diagnostics.Stopwatch]::StartNew()
  $tag='';$values=$null;if($response.Headers.TryGetValues('X-Dataset-Query-Forward-Tag',[ref]$values)){$tag=@($values)[0]}
  $status=[int]$response.StatusCode;$data=$null;$valid=$true;$reason=''
  if($status -eq 200){try{$data=Protect-S1EventValue ($raw|ConvertFrom-Json -Depth 64 -ErrorAction Stop) $Session}catch{$valid=$false}}
  elseif($status -ge 400){try{$errorBody=Protect-S1EventValue ($raw|ConvertFrom-Json -Depth 64 -ErrorAction Stop) $Session;$reason=Get-S1QueryErrorText $errorBody}catch{$reason=''}}
  $decodeWatch.Stop()
  # This is client envelope metadata, never a flag read from the API payload.
  [pscustomobject]@{Status=$status;Body=$data;Valid=$valid;Tag=$tag;Reason=$reason;RedactedByClient=($valid -and $status -eq 200);HttpMilliseconds=$httpWatch.Elapsed.TotalMilliseconds;DecodeMilliseconds=$decodeWatch.Elapsed.TotalMilliseconds}
 }catch{throw 'Event Search HTTPS request failed (connection/TLS/timeout/response limit/token format). Launch was not automatically retried; server-side query ownership may be unknown.'}
 finally{if($response){$response.Dispose()};if($request){$request.Headers.Authorization=$null;$request.Dispose()};$cancel.Dispose();$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
}
function Wait-S1EventPoll {Start-Sleep -Seconds 1}
function Add-S1QueryTiming($Timing,$Reply) {
 if($Reply.PSObject.Properties['HttpMilliseconds'] -and $Reply.PSObject.Properties['DecodeMilliseconds']){
  $Timing.HttpMilliseconds+=$Reply.HttpMilliseconds;$Timing.DecodeMilliseconds+=$Reply.DecodeMilliseconds;$Timing.TimedResponses++
 }
}
function Remove-S1OwnedQuery($Session,[string]$Id) {
 $reply=Invoke-S1EventWire $Session Delete -Id $Id
 if($reply.Status -in @(204,404)){$Session.EventQueries.Remove($Id);return $(if($reply.Status -eq 204){'Deleted'}else{'Already absent'})}
 throw ('Query cleanup not confirmed (HTTP '+$reply.Status+'). No arbitrary/endpoint DELETE was attempted.')
}
function Read-S1QueryPage {
 param($Session,$Body,[Diagnostics.Stopwatch]$Watch,[int]$BudgetSeconds)
 $id='';$result=$null;$errorText='';$cleanup='No registered query';$complete=$false;$redacted=$false
 $timing=[pscustomobject]@{HttpMilliseconds=0.0;DecodeMilliseconds=0.0;PollWaitMilliseconds=0.0;CleanupMilliseconds=0.0;TimedResponses=0}
 $diagnostics=[pscustomobject]@{Polls=0;Initial=$null;Latest=$null;Readiness='Pending';Timing=$timing}
 try{
  $reply=Invoke-S1EventWire $Session Launch -Body $Body
  Add-S1QueryTiming $timing $reply
  if($reply.Status -ne 200){throw ((Format-S1QueryHttpError $reply 'launch')+' No launch retry was made.')}
  if(-not $reply.Valid -or -not $reply.Body){throw 'Malformed query launch response; query ownership is unknown.'}
  $result=Resolve-S1QueryResult $reply.Body
  if(-not (Test-S1QueryId $result.id)){$length=if($result.id -is [string]){$result.id.Length}else{0};throw ('Launch query ID has unsupported type/format (string length '+$length+'). Shape: '+(Get-S1QueryShape $reply.Body)+'. No ID value is printed; query ownership is unknown.')}
  $id=[string]$result.id
  $Session.EventQueries[$id]=[pscustomobject]@{Origin=$Session.Origin;Tag=[string]$reply.Tag}
  $null=New-S1EventUri $Session Poll $id 0
  $step=0
  while($true){
   if($result.error){throw ('Query error: '+([string]$result.error.message -replace '[\x00-\x1f\x7f]',' '))}
   $done=$null;$total=$null
   foreach($name in @('stepsCompleted','stepsTotal')){
    if($null -ne $result.$name){$n=0;if(-not [int]::TryParse([string]$result.$name,[ref]$n) -or $n -lt 0){throw 'Invalid query progress counter.'};if($name -eq 'stepsCompleted'){$done=$n}else{$total=$n}}
   }
   # Only bounded numeric/boolean evidence: no IDs, routing tags, cursors or event content.
   $snapshot=[pscustomobject]@{StepsCompleted=$done;StepsTotal=$total;HasData=($null -ne $result.data);Matches=$(if($result.data.matches -is [array]){$result.data.matches.Count}else{$null})}
   if($null -eq $diagnostics.Initial){$diagnostics.Initial=$snapshot};$diagnostics.Latest=$snapshot
   if($null -ne $done){if($done -lt $step){throw 'Invalid/decreasing query progress.'};$step=$done}
   # Non-null data can contradict counters that still show work remaining.
   # Wait for the same owned query rather than failing it or certifying the placeholder empty.
   $unfinished=($null -ne $done -and $null -ne $total -and $done -lt $total)
   if($null -ne $result.data -and -not $unfinished){$complete=$true;$redacted=($reply.RedactedByClient -is [bool] -and $reply.RedactedByClient);$diagnostics.Readiness=$(if($null -ne $done -and $null -ne $total){'DataWithFinishedProgress'}else{'DataWithoutProgress'});break}
   if($Watch.Elapsed.TotalSeconds -ge $BudgetSeconds){throw 'Search time budget reached; completed earlier pages retained.'}
   $pause=[Diagnostics.Stopwatch]::StartNew();try{Wait-S1EventPoll}finally{$timing.PollWaitMilliseconds+=$pause.Elapsed.TotalMilliseconds}
   # Request results from step zero each time. Advancing lastStepSeen could omit earlier
   # result-bearing steps when only the final response is consumed by our page reader.
   $diagnostics.Polls++
   $reply=Invoke-S1EventWire $Session Poll -Id $id -LastStep 0
   Add-S1QueryTiming $timing $reply
   if($reply.Status -ne 200){throw ((Format-S1QueryHttpError $reply 'polling')+' Results are incomplete.')}
   if(-not $reply.Valid -or -not $reply.Body){throw 'Malformed poll response; no other query will be followed.'}
   $polled=Resolve-S1QueryResult $reply.Body
   if($polled.id -isnot [string] -or $polled.id -cne $id){throw 'Malformed/mismatched poll response; no other query will be followed.'}
   $result=$polled
  }
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message}
 finally{
  if($id -and $Session.EventQueries.ContainsKey($id)){
   $cleanupWatch=[Diagnostics.Stopwatch]::StartNew()
   try{$cleanup=Remove-S1OwnedQuery $Session $id}catch{$cleanup='UNKNOWN';$errorText+=' '+$_.Exception.Message}finally{$timing.CleanupMilliseconds=$cleanupWatch.Elapsed.TotalMilliseconds}
  }
 }
 [pscustomobject]@{Complete=$complete;Cleanup=$cleanup;Error=$errorText.Trim();Result=$result;Diagnostics=$diagnostics;RedactedByClient=$redacted}
}
function ConvertFrom-S1EventTimestamp($Value) {
 try{[decimal]$ns=[decimal]::Parse([string]$Value,[Globalization.CultureInfo]::InvariantCulture);$ticks=[long][decimal]::Truncate($ns/100);[DateTimeOffset]::UnixEpoch.AddTicks($ticks).ToString('o')}catch{'UNKNOWN'}
}
function Get-S1EventField($Event,[string]$Name) {
 foreach($container in @($Event.values,$Event.serverInfo)){
  if(-not $container){continue}
  if($container.PSObject.Properties[$Name]){return $container.$Name}
  $node=$container;foreach($part in $Name.Split('.')){if($null -eq $node){break};$node=$node.$part};if($null -ne $node){return $node}
 }
 $null
}
function ConvertTo-S1LogPage {
 param([array]$Matches,[ValidateSet('Ascending','Descending')][string]$EqualOrder='Ascending')
 # The schema says ascending wire order; deployments may honour ascending=false instead.
 # Inspect exact nanosecond values rather than unconditionally reversing the response.
 $up=$false;$down=$false;$previous=$null;$oldest=$null;$newest=$null
 foreach($event in $Matches){
  $stamp=[decimal]0
  $text=if($event.timestamp -is [string]){$event.timestamp}elseif($event.timestamp -is [ValueType] -and $event.timestamp -is [IFormattable]){$event.timestamp.ToString($null,[Globalization.CultureInfo]::InvariantCulture)}else{''}
  if(-not [decimal]::TryParse($text,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture,[ref]$stamp)){throw 'Missing/invalid LOG nanosecond timestamp; cannot select a safe continuation cursor.'}
  if($null -ne $previous){if($stamp -gt $previous){$up=$true};if($stamp -lt $previous){$down=$true}}
  if($null -eq $oldest -or $stamp -lt $oldest){$oldest=$stamp};if($null -eq $newest -or $stamp -gt $newest){$newest=$stamp};$previous=$stamp
 }
 if($up -and $down){throw 'LOG page has mixed timestamp order; cannot select a safe continuation cursor.'}
 $order=if($up){'Ascending'}elseif($down){'Descending'}else{'Equal'}
 $effective=if($order -eq 'Equal'){$EqualOrder}else{$order}
 $events=@($Matches);if($effective -eq 'Ascending'){[array]::Reverse($events)}
 [pscustomobject]@{Events=$events;WireOrder=$order;TieOrder=$effective;Count=$events.Count;OldestTimestampNs=$oldest;NewestTimestampNs=$newest}
}
function ConvertTo-S1EventRow($Event) {
 $device=Get-S1EventField $Event 'endpoint.name';if(-not $device){$identity=Get-S1EventField $Event 'agent.uuid';if($identity){$device='UUID: '+$identity}else{$sourceHost=Get-S1EventField $Event 'serverHost';$device=$(if($sourceHost){'serverHost: '+$sourceHost}else{'UNKNOWN'})}}
 [pscustomobject]@{TimeUtc=(ConvertFrom-S1EventTimestamp $Event.timestamp);TimestampNs=[string]$Event.timestamp;Device=[string]$device;AgentUuid=[string](Get-S1EventField $Event 'agent.uuid');Category=[string](Get-S1EventField $Event 'event.category');Process=[string](Get-S1EventField $Event 'src.process.name');CommandLine=[string](Get-S1EventField $Event 'src.process.cmdline');TargetProcess=[string](Get-S1EventField $Event 'tgt.process.name');TargetCommandLine=[string](Get-S1EventField $Event 'tgt.process.cmdline');User=[string](Get-S1EventField $Event 'src.process.user');DNS=[string](Get-S1EventField $Event 'event.dns.request');DestinationIP=[string](Get-S1EventField $Event 'dst.ip.address');Raw=$Event}
}
function Invoke-S1EventSearch {
 param($Session,$Plan,[ValidateRange(1,600)][int]$BudgetSeconds=120)
 $watch=[Diagnostics.Stopwatch]::StartNew();$start=[datetime]::UtcNow.ToString('o');$rows=[Collections.Generic.List[object]]::new();$raw=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$warnings=[Collections.Generic.List[string]]::new();$cursors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $cursor='';$pages=0;$complete=$false;$more=$false;$estimated=$null;$resolved=$null;$cleanups=@();$columnDefs=@();$diagnostics=@();$equalOrder='Ascending'
 if($Session.EventQueries.Count){throw 'An earlier query cleanup is unconfirmed. Disconnect/reconnect or resolve that query before starting another.'}
 while($pages -lt 50 -and $watch.Elapsed.TotalSeconds -lt $BudgetSeconds){
  $page=Read-S1QueryPage $Session (New-S1EventBody $Plan $cursor) $watch $BudgetSeconds;$pages++;$cleanups+=@($page.Cleanup)
  if($page.Error){$errors.Add($page.Error)}
  if($page.Diagnostics.Readiness -eq 'DataWithoutProgress'){$warnings.Add('API returned data without both progress counters; query completion is uncertain.')}
  $result=$page.Result;if($result){$resolved=$result.resolvedTimeRange;$diagnostics+=@($result|Select-Object stepsCompleted,stepsTotal,cpuUsage,resolvedTimeRange,error)}
  if(-not $page.Complete -or -not $result -or $null -eq $result.data){break}
  $data=$result.data
  try{
   if($Plan.Mode -eq 'LOG'){
    if($data.matches -isnot [array]){throw 'LOG response omitted its matches array; raw shape not treated as an empty search.'}
    if($null -eq $estimated){$estimated=$data.estimatedMatchCount}
    $ordered=ConvertTo-S1LogPage $data.matches $equalOrder;$equalOrder=$ordered.TieOrder;$events=$ordered.Events
    foreach($event in $events){
     $eventCursor=[string]$event.cursor
     if(-not $eventCursor -or $eventCursor.Length -gt 8192 -or $eventCursor -match '[\x00-\x1f\x7f]'){throw 'An event cursor is missing/invalid; paging cannot safely continue.'}
     if(-not $cursors.Add($eventCursor)){if(-not $warnings.Contains('Repeated event cursor skipped; dataset changed or exclusive paging was not honored.')){$warnings.Add('Repeated event cursor skipped; dataset changed or exclusive paging was not honored.')};continue}
     if($rows.Count -ge $Plan.Limit){$more=$true;continue}
     $raw.Add($event);$rows.Add((ConvertTo-S1EventRow $event))
    }
    if($events.Count -lt [math]::Min(500,$Plan.Limit)){$complete=-not $more;if($null -ne $estimated -and [double]$estimated -gt $rows.Count){$warnings.Add('Estimated matches exceed loaded events; estimates are not exact and completeness is uncertain.')};break}
    $next=if($events.Count){[string]$events[-1].cursor}else{''}
    if(-not $next -or $next -eq $cursor){throw 'Event paging made no progress.'}
    $cursor=$next;$more=$true
    if($rows.Count -ge $Plan.Limit){break}
    $more=$false
   }else{
    if($data.columns -isnot [array] -or $data.values -isnot [array]){throw 'PowerQuery TABLE response omitted columns/values arrays.'}
    $columns=@($data.columns);$columnDefs=$columns;$names=@($columns|ForEach-Object {[string]$_.name})
    if(@($names|Where-Object {-not $_}).Count -or @($names|ForEach-Object {$_.ToLowerInvariant()}|Select-Object -Unique).Count -ne $names.Count){throw 'PowerQuery column names are empty/duplicated; inspect raw results instead of mislabelling cells.'}
    foreach($cells in $data.values){
     if(@($cells).Count -ne $columns.Count){throw 'PowerQuery row/column length mismatch.'}
     if($rows.Count -ge $Plan.Limit){$more=$true;break}
     $row=[ordered]@{};for($i=0;$i -lt $columns.Count;$i++){$row[$names[$i]]=$cells[$i]};$record=[pscustomobject]$row;$rows.Add($record);$raw.Add($record)
    }
    foreach($requiredSignal in @('warnings','omittedEvents','discardedArrayItems','partialResultsDueToTimeLimit')){if(-not $data.PSObject.Properties[$requiredSignal]){$warnings.Add('API omitted completeness signal: '+$requiredSignal)}}
    foreach($warning in @($data.warnings)) {if($warning){$warnings.Add([string]$warning)}}
    if($data.partialResultsDueToTimeLimit -eq $true -or [double]$data.omittedEvents -gt 0 -or [long]$data.discardedArrayItems -gt 0){$warnings.Add('API reports partial results, omitted events or discarded array items.')}
    $estimated=$data.matchCount;$complete=-not $more -and $warnings.Count -eq 0;break
   }
  }catch{$errors.Add($_.Exception.Message);break}
  if($page.Cleanup -notin @('Deleted','Already absent')){break}
  Wait-S1EventPoll
 }
 if(-not $complete -and -not $errors.Count -and -not $warnings.Count){$warnings.Add('Result/page/time cap reached; more matching data may exist.')}
 $rejectedCredential=($errors -join ' ') -match 'HTTP 401'
 if($rejectedCredential){$errors.Add('SDL credential rejected and cleared; working MGMT connection was retained. Any unconfirmed job cleanup requires server expiry/console review.')}
 $safePlan=Protect-S1EventValue $Plan $Session
 $report=[pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneEventSearch';View='EventSearch';Console=$Session.Origin;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Query=$safePlan;Complete=($complete -and $errors.Count -eq 0 -and $warnings.Count -eq 0);HasMore=$more;Pages=$pages;EstimatedMatchCount=$estimated;ResolvedTimeRange=$resolved;Cleanup=$cleanups;QueryDiagnostics=$diagnostics;Columns=$columnDefs;Scope=$Plan.Scope;Errors=$errors.ToArray();Warnings=$warnings.ToArray();Results=$(if($Plan.Mode -eq 'LOG'){@($rows.ToArray()|Select-Object * -ExcludeProperty Raw)}else{@($rows.ToArray())});Records=$raw.ToArray();Notes=@('LOG matches are browsed newest first; raw epoch nanoseconds are retained. UTC display has 100ns precision.','Counts may be estimates. Empty results do not prove absence; token scope, retention, data source, query and partial limits apply.','PowerQuery rows are query output, not necessarily individual events; advanced joins/unions can read other devices in selected authorized accounts.','Only owned search jobs are deleted. No endpoint configuration, mitigation, scan or saved-search actions are performed.')}
 $safeReport=Protect-S1EventValue $report $Session
 if($rejectedCredential){if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};$Session.EventQueries.Clear()}
 $safeReport
}
