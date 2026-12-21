# SentinelOne management API v2.1: only two allowlisted GET resources, never redirects/actions.
function ConvertTo-S1Origin([string]$ConsoleUrl) {
 $uri=$null
 if(-not [uri]::TryCreate($ConsoleUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.HostNameType -ne [UriHostNameType]::Dns -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $uri.AbsolutePath -ne '/') {throw 'Enter the HTTPS console origin only (https://your-console.example), without credentials, paths, query or fragment.'}
 $uri.GetLeftPart([UriPartial]::Authority)
}
function New-S1Session([string]$ConsoleUrl,[Security.SecureString]$Token) {
 $origin=ConvertTo-S1Origin $ConsoleUrl
 if(-not $Token -or $Token.Length -lt 1 -or $Token.Length -gt 8192){throw 'Enter a nonempty API token up to 8192 characters.'}
 $handler=[Net.Http.HttpClientHandler]::new();$handler.AllowAutoRedirect=$false;$handler.UseCookies=$false
 $client=[Net.Http.HttpClient]::new($handler);$client.Timeout=[timespan]::FromSeconds(30);$client.MaxResponseContentBufferSize=8MB
 [pscustomobject]@{Origin=$origin;Token=$Token.Copy();Client=$client;Connected=$true;Verification='Not yet verified';MaxItems=10000;Cache=@{};EventToken=$null;EventQueries=@{}}
}
function Disconnect-S1Session($Session) {
 if(-not $Session){return}
 if($Session.EventQueries -and $Session.EventQueries.Count){foreach($id in @($Session.EventQueries.Keys)){try{$null=Remove-S1OwnedQuery $Session $id}catch{Write-Warning 'Owned Event Search query cleanup was not confirmed; server TTL may expire the job.'}}}
 if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};if($Session.EventQueries){$Session.EventQueries.Clear()}
 $Session.Connected=$false;$Session.Cache.Clear()
 if($Session.Token){$Session.Token.Dispose();$Session.Token=$null}
 if($Session.Client){$Session.Client.Dispose();$Session.Client=$null}
}
function New-S1RequestUri($Session,[ValidateSet('agents','threats')][string]$Resource,[hashtable]$Query=@{}) {
 if(-not $Session.Connected -or -not $Session.Token){throw 'Connect to a console first.'}
 $pairs=@(foreach($key in @($Query.Keys|Sort-Object)){
  if($key -notin @('limit','cursor','incidentStatuses')){throw 'Unsupported API query parameter.'}
  $value=[string]$Query[$key]
  if($key -eq 'limit' -and ($value -notmatch '^\d{1,3}$' -or [int]$value -notin 1..200)){throw 'Invalid API page size.'}
  if($key -eq 'incidentStatuses' -and ($Resource -ne 'threats' -or $value -ne 'unresolved,in_progress')){throw 'Unsupported threat filter.'}
  if($key -eq 'cursor' -and ($value.Length -gt 8192 -or $value -match '[\x00-\x1f\x7f]')){throw 'Invalid pagination cursor.'}
  [uri]::EscapeDataString($key)+'='+[uri]::EscapeDataString($value)
 })
 [uri]($Session.Origin+'/web/api/v2.1/'+$Resource+$(if($pairs.Count){'?'+($pairs -join '&')}else{''}))
}
function Protect-S1Value {
 param($Value,[string]$Secret='',[int]$Depth=0,[string[]]$Secrets=@())
 if($Secret){$Secrets=@($Secret)+@($Secrets)}
 if($Depth -gt 32){return '[Nested data beyond display limit]'}
 if($null -eq $Value){return $null}
 if($Value -is [string]){foreach($item in $Secrets){if($item){$Value=$Value.Replace($item,'[REDACTED]')}};return $Value}
 # PowerShell can wrap numeric/boolean scalars as PSObjects. Preserve the underlying
 # value before the PSCustomObject branch, rather than turning a timestamp into {}.
 if($Value -is [ValueType]){return $Value}
 if($Value -is [System.Collections.IDictionary]){$properties=@($Value.Keys|ForEach-Object {[pscustomobject]@{Name=[string]$_;Value=$Value[$_]}})}
 elseif($Value -is [pscustomobject]){$properties=@($Value.PSObject.Properties)}
 elseif($Value -is [System.Collections.IEnumerable]){return ,@(foreach($element in $Value){Protect-S1Value -Value $element -Secrets $Secrets -Depth ($Depth+1)})}
 else{return $Value}
 $copy=[ordered]@{}
 foreach($property in $properties){
  $name=[string]$property.Name
  foreach($item in $Secrets){if($item){$name=$name.Replace($item,'[REDACTED]')}}
  $copy[$name]=if($property.Name -match '(?i)(token|secret|password|passphrase|credential|authorization|license.?key|recovery.?key|private.?key)'){'[REDACTED]'}else{Protect-S1Value -Value $property.Value -Secrets $Secrets -Depth ($Depth+1)}
 }
 [pscustomobject]$copy
}
function Invoke-S1WireRequest($Session,[uri]$Uri) {
 # Authentication is request-local: never place the token in URLs/default headers/verbose output.
 $request=$null;$response=$null;$plain='';$pointer=[IntPtr]::Zero
 try{
  if($Uri.GetLeftPart([UriPartial]::Authority) -ne $Session.Origin -or $Uri.AbsolutePath -notin @('/web/api/v2.1/agents','/web/api/v2.1/threats')){throw 'Request origin/resource mismatch.'}
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Session.Token)
  $plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
  if($plain -match '[^\x21-\x7e]'){throw 'Invalid token characters.'}
  $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get,$Uri)
  $request.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('ApiToken',$plain)
  $request.Headers.Accept.ParseAdd('application/json')
  $response=$Session.Client.SendAsync($request).GetAwaiter().GetResult()
  $status=[int]$response.StatusCode;$retry=0
  if($response.Headers.RetryAfter){if($response.Headers.RetryAfter.Delta){$retry=[math]::Ceiling($response.Headers.RetryAfter.Delta.TotalSeconds)}elseif($response.Headers.RetryAfter.Date){$retry=[math]::Ceiling(($response.Headers.RetryAfter.Date-[DateTimeOffset]::UtcNow).TotalSeconds)}}
  $body=$null;$valid=$true
  if($status -eq 200){
   try{$text=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult();$body=Protect-S1Value -Value ($text|ConvertFrom-Json -Depth 64 -ErrorAction Stop) -Secret $plain}catch{$valid=$false}
  }
  # Error bodies are intentionally not logged: consoles/proxies may echo sensitive request data.
  [pscustomobject]@{Status=$status;RetryAfterSeconds=[math]::Max(0,$retry);Body=$body;ValidJson=$valid}
 }catch{throw 'HTTPS request failed (connection/TLS/timeout/response limit/token format). No request credentials or response body were logged.'}
 finally{if($response){$response.Dispose()};if($request){$request.Headers.Authorization=$null;$request.Dispose()};$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
}
function Wait-S1Retry([int]$Seconds){Start-Sleep -Seconds $Seconds}
function Invoke-S1Request($Session,[ValidateSet('agents','threats')][string]$Resource,[hashtable]$Query=@{}) {
 $uri=New-S1RequestUri $Session $Resource $Query
 for($attempt=0;$attempt -lt 3;$attempt++){
  $response=Invoke-S1WireRequest $Session $uri
  if($response.Status -eq 401){Disconnect-S1Session $Session;throw 'HTTP 401: API token invalid/expired. Session and cached records cleared; reconnect.'}
  if($response.Status -eq 403){throw 'HTTP 403: this token is not authorized for the requested resource/scope.'}
  if($response.Status -ge 300 -and $response.Status -lt 400){throw 'Console returned a redirect. It was not followed; reconnect using the canonical HTTPS console origin.'}
  if($response.Status -in @(429,500,502,503,504)){
   $wait=[math]::Max([math]::Pow(2,$attempt+1),$response.RetryAfterSeconds)
   if($attempt -lt 2 -and $wait -le 15){Wait-S1Retry ([int]$wait);continue}
   throw ('HTTP '+$response.Status+': rate limit/service unavailable. Retry later; no further automatic retries.')
  }
  if($response.Status -ne 200){throw ('HTTP '+$response.Status+': API resource unavailable/unsupported; check console v2.1 API access and permissions.')}
  if(-not $response.ValidJson -or -not $response.Body -or @($response.Body.errors|Where-Object {$null -ne $_}).Count){throw 'API returned invalid JSON or an error envelope; no successful collection assumed.'}
  return $response.Body
 }
}
function Get-S1Collection {
 param($Session,[ValidateSet('agents','threats')][string]$Resource,[ValidateRange(1,50000)][int]$MaxItems=10000)
 $records=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$cursors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);$pages=0;$cursor='';$complete=$false;$hasMore=$false;$total=$null;$duplicates=0;$start=[datetime]::UtcNow.ToString('o')
 while($records.Count -lt $MaxItems -and $pages -lt 250){
  $query=@{limit=[math]::Min(200,$MaxItems-$records.Count)};if($cursor){$query.cursor=$cursor};if($Resource -eq 'threats'){$query.incidentStatuses='unresolved,in_progress'}
  try{
   $body=Invoke-S1Request $Session $Resource $query
   if(-not $body.PSObject.Properties['data'] -or $body.data -isnot [array]){throw 'Unexpected API collection shape; array data required.'}
   $pages++
   foreach($record in $body.data){
    if($null -eq $record -or $record -isnot [pscustomobject]){throw 'Malformed collection record.'}
    $id=[string]$record.id;if(-not $id -and $Resource -eq 'threats'){$id=[string]$record.threatInfo.threatId}
    if($id -and -not $ids.Add($id)){$duplicates++;continue}
    if($records.Count -lt $MaxItems){$records.Add($record)}else{$hasMore=$true}
   }
   $pagination=$body.pagination
   if(-not $pagination -or -not $pagination.PSObject.Properties['nextCursor']){throw 'Pagination metadata missing; completeness cannot be established.'}
   if($null -ne $pagination.totalItems){
    $parsed=[long]0;if(-not [long]::TryParse([string]$pagination.totalItems,[ref]$parsed) -or $parsed -lt 0){throw 'Invalid API total count.'}
    if($null -ne $total -and $total -ne $parsed){$errors.Add('Reported total changed during pagination; collection is not an atomic snapshot.')};$total=$parsed
   }
   $cursor=[string]$pagination.nextCursor
   if(-not $cursor){$complete=-not $hasMore;break}
   $hasMore=$true
   if(-not $cursors.Add($cursor)){throw 'Repeated pagination cursor; collection stopped.'}
   if($cursor.Length -gt 8192 -or $cursor -match '[\x00-\x1f\x7f]'){throw 'Invalid pagination cursor; collection stopped.'}
   $hasMore=$false
  }catch{
   # Only controlled error strings escape the HTTP boundary; never display native exception/request objects.
   $errors.Add($_.Exception.Message);break
  }
 }
 if($cursor){$hasMore=$true}
 if($records.Count -ge $MaxItems -and $hasMore){$errors.Add('Loaded record cap reached; more API records may be available.')}
 if($pages -ge 250 -and $cursor){$errors.Add('Page cap reached.')}
 if($duplicates){$errors.Add('Duplicate IDs observed during pagination: '+$duplicates+'. Coverage may have changed.')}
 if($null -ne $total -and $complete -and $total -ne $records.Count){$errors.Add('Reported total differs from unique loaded records.')}
 [pscustomobject]@{Resource=$Resource;Origin=$Session.Origin;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Records=$records.ToArray();Complete=($complete -and $errors.Count -eq 0);HasMore=$hasMore;Pages=$pages;ReportedTotal=$total;MaxItems=$MaxItems;Errors=$errors.ToArray();Scope='Records visible to this API token (account/site/group permissions), not proof of entire-console coverage. Sequential pages are not atomic.'}
}
