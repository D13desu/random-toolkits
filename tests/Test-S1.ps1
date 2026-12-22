#requires -Version 7.4
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1') -NoMenu
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;$false}catch{$true}}
foreach($url in @('http://console.test','https://user:pass@console.test','https://console.test/path','https://console.test/?apiToken=x','https://console.test/#x','file:///tmp/x','https://127.0.0.1')){Assert (Throws {ConvertTo-S1Origin $url}) ('Reject non-origin/unsafe console URL: '+$url)}
Assert ((ConvertTo-S1Origin 'https://CONSOLE.example.test/') -eq 'https://console.example.test') 'HTTPS origin normalized'
$secret='SYNTHETIC-S1-TOKEN-DO-NOT-LOG-123456'
$secure=ConvertTo-SecureString $secret -AsPlainText -Force
$session=New-S1Session 'https://console.example.test' $secure;$secure.Dispose()
Assert ($session.Token.Length -eq $secret.Length) 'Session owns its own SecureString copy'
Assert (Throws {New-S1RequestUri $session 'agents/actions/disconnect' @{}}) 'Action/resource paths cannot be supplied'
Assert (Throws {New-S1RequestUri $session 'agents' @{apiToken='x'}}) 'Token/arbitrary query parameters rejected'
$uri=New-S1RequestUri $session 'agents' @{limit=200;cursor='https://evil.test/?a=b&c=d'}
Assert ($uri.Host -eq 'console.example.test' -and $uri.Query -match '%3A%2F%2F' -and $uri.Query -notmatch 'ApiToken') 'Opaque cursor encoded inside original-origin query'
# Actual HttpClient pipeline with a synthetic in-process handler; never contacts a console.
Add-Type -TypeDefinition @'
using System;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
public class S1FixtureHandler : HttpMessageHandler {
 public string Json="{}"; public int Status=200; public int Calls=0; public string Method; public string Uri; public string Auth;
 protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken) {
  Calls++; Method=request.Method.Method; Uri=request.RequestUri.ToString(); Auth=request.Headers.Authorization.ToString();
  var response=new HttpResponseMessage((HttpStatusCode)Status); response.Content=new StringContent(Json);
  if(Status==302) response.Headers.Location=new System.Uri("https://different-origin.example/");
  return Task.FromResult(response);
 }
}
'@
$session.Client.Dispose();$handler=[S1FixtureHandler]::new();$session.Client=[Net.Http.HttpClient]::new($handler)
$handler.Json='{"data":[{"id":"1","computerName":"'+$secret+'","licenseKey":"private-registration-value","nested":{"password":"secret"}}],"pagination":{"nextCursor":null,"totalItems":1}}'
$response=Invoke-S1Request $session 'agents' @{limit=1}
Assert ($response.data -is [array]) 'Wire redaction preserves single-item collection arrays'
Assert ($handler.Method -eq 'GET' -and $handler.Auth -eq ('ApiToken '+$secret)) 'Wire sends only GET with request-local ApiToken authentication'
Assert ($null -eq $session.Client.DefaultRequestHeaders.Authorization -and $handler.Uri -notmatch $secret) 'No token in URL or persistent client headers'
$text=$response|ConvertTo-Json -Depth 20
Assert ($text -notmatch $secret -and $text -notmatch 'private-registration-value' -and $response.data[0].nested.password -eq '[REDACTED]') 'Token echoes, license keys and nested secrets redacted before caching'
$handler.Status=302;$before=$handler.Calls
Assert (Throws {Invoke-S1Request $session 'agents' @{limit=1}}) 'Redirect response refused'
Assert ($handler.Calls -eq $before+1) 'No follow-up redirected request'
$handler.Status=200;$handler.Json='<html>not JSON</html>'
Assert (Throws {Invoke-S1Request $session 'agents' @{limit=1}}) 'Malformed success response rejected'
$handler.Status=403
Assert (Throws {Invoke-S1Request $session 'agents' @{limit=1}}) 'Permission denial surfaced'
Assert ($session.Connected) '403 does not mislabel all token resources invalid'
$handler.Status=401;$session.Cache['agents']='fixture'
Assert (Throws {Invoke-S1Request $session 'agents' @{limit=1}}) 'Unauthorized token surfaced'
Assert (-not $session.Connected -and $null -eq $session.Token -and $session.Cache.Count -eq 0) '401 disposes token/client and clears cached records'

# Bounded retry logic: synthetic responses, no actual delay or network.
$session=New-S1Session 'https://console.example.test' (ConvertTo-SecureString $secret -AsPlainText -Force)
$originalWire=${function:Invoke-S1WireRequest};$script:statuses=[Collections.Generic.Queue[int]]::new();$script:waits=@();$script:retryAfter=0
function Wait-S1Retry($Seconds){$script:waits+=([int]$Seconds)}
function Invoke-S1WireRequest($Session,$Uri){[pscustomobject]@{Status=$script:statuses.Dequeue();RetryAfterSeconds=$script:retryAfter;ValidJson=$true;Body=[pscustomobject]@{data=@();pagination=[pscustomobject]@{nextCursor=$null;totalItems=0}}}}
foreach($status in @(429,503,200)){$script:statuses.Enqueue($status)}
$null=Invoke-S1Request $session 'agents' @{limit=1}
Assert (($script:waits -join ',') -eq '2,4') 'Transient GET errors retry only twice with bounded backoff'
$script:statuses.Enqueue(429);$script:retryAfter=120
Assert (Throws {Invoke-S1Request $session 'agents' @{limit=1}}) 'Long Retry-After stops instead of blocking for minutes'
$script:retryAfter=0

# Cursor pagination, partial failures, total changes, duplicate IDs and bounded collection.
$originalRequest=${function:Invoke-S1Request};$script:pages=[Collections.Generic.Queue[object]]::new();$script:queries=@()
function Page($Rows,$Cursor,$Total){[pscustomobject]@{data=@($Rows);pagination=[pscustomobject]@{nextCursor=$Cursor;totalItems=$Total}}}
function Agent($id){[pscustomobject]@{id=[string]$id;computerName=('PC-'+$id);isActive=$true;isUpToDate=$true}}
function Invoke-S1Request($Session,$Resource,$Query){$script:queries+=@([pscustomobject]@{Resource=$Resource;Query=$Query.Clone()});$value=$script:pages.Dequeue();if($value -is [string]){throw $value};$value}
$script:pages.Enqueue((Page @((Agent 1)) 'opaque&cursor' 2));$script:pages.Enqueue((Page @((Agent 2)) $null 2))
$snapshot=Get-S1Collection $session agents 100
Assert ($snapshot.Complete -and $snapshot.Records.Count -eq 2 -and $snapshot.Pages -eq 2) 'All cursor pages collected with verified total'
Assert ($script:queries[1].Query.cursor -eq 'opaque&cursor') 'Opaque cursor passed without reinterpretation'
$script:pages.Enqueue((Page @((Agent 1)) 'more' 2));$script:pages.Enqueue('HTTP 403: fixture permission change')
$partial=Get-S1Collection $session agents 100
Assert (-not $partial.Complete -and $partial.Records.Count -eq 1 -and $partial.Errors.Count -gt 0) 'Partial records and errors preserved when a later page fails'
$script:pages.Enqueue((Page @((Agent 1)) 'same' 3));$script:pages.Enqueue((Page @((Agent 2)) 'same' 3))
$repeat=Get-S1Collection $session agents 100
Assert (-not $repeat.Complete -and ($repeat.Errors -join ' ') -match 'Repeated') 'Repeated cursor cannot create an infinite fetch loop'
$script:pages.Enqueue((Page @((Agent 1),(Agent 2)) 'more' 3))
$cap=Get-S1Collection $session agents 1
Assert (-not $cap.Complete -and $cap.Records.Count -eq 1 -and $cap.HasMore) 'Record cap is explicit partial coverage'
$script:pages.Enqueue((Page @((Agent 1),(Agent 1)) $null 2))
$duplicate=Get-S1Collection $session agents 100
Assert (-not $duplicate.Complete -and $duplicate.Records.Count -eq 1) 'Duplicate IDs deduplicated and invalidate complete coverage'
$script:pages.Enqueue([pscustomobject]@{data=@()})
$bad=Get-S1Collection $session agents 100
Assert (-not $bad.Complete -and $bad.Errors.Count -gt 0) 'Missing pagination never implies an empty healthy console'
$script:pages.Enqueue((Page @() $null 0))
$null=Get-S1Collection $session threats 100
Assert ($script:queries[-1].Query.incidentStatuses -eq 'unresolved,in_progress') 'Active threat request uses explicit incident workflow filter'

$agent=ConvertTo-S1Agent ([pscustomobject]@{id='1';computerName='PC';isActive=$false;isUpToDate='False';networkQuarantineEnabled='True';networkStatus='connected'})
Assert ($agent.OfflineObserved -and $agent.OutdatedObserved -and $agent.Isolation -eq 'Enabled (reported)' -and $agent.NetworkStatus -eq 'connected') 'Reported booleans parsed strictly; management, update and quarantine/network fields remain distinct'
$unknown=ConvertTo-S1Agent ([pscustomobject]@{id='2';isActive='unexpected';agentVersion='999.1'})
Assert (-not $unknown.OfflineObserved -and -not $unknown.OutdatedObserved -and $unknown.UpToDate -eq 'UNKNOWN') 'Absent/unrecognized booleans are unknown, not false; no version guessing'
$fixture=Page @() $null 0
$viewSnapshot=[pscustomobject]@{Records=@([pscustomobject]@{id='retired';isActive=$false;isDecommissioned=$true},[pscustomobject]@{id='offline';isActive=$false},[pscustomobject]@{id='unknown'})}
$offline=Get-S1ViewRows $viewSnapshot Offline
Assert ($offline.Count -eq 1 -and $offline[0].Id -eq 'offline') 'Offline view excludes explicitly retired endpoints and does not invent unknown status'
Assert ((Get-S1UnknownCount $viewSnapshot Offline) -gt 0) 'Unknown flags counted across all API records, even when excluded by diagnostic view'
$viewSnapshot.Records=@([pscustomobject]@{id='resolved';threatInfo=[pscustomobject]@{incidentStatus='resolved'}},[pscustomobject]@{id='unknown';threatInfo=[pscustomobject]@{incidentStatus='new-api-value'}})
$threats=Get-S1ViewRows $viewSnapshot Threats
Assert ($threats.Count -eq 1 -and -not $threats[0].StatusKnown) 'Resolved incidents excluded and unknown incident statuses retained for review'

# Existing export convention: explicit local files, JSON details / CSV summaries, never overwrite.
$temp=Join-Path ([IO.Path]::GetTempPath()) ('s1-tests-'+[guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp
try{
 $report=New-S1ExportReport $snapshot Inventory @((ConvertTo-S1Agent ([pscustomobject]@{id='1';computerName='=FORMULA';isActive=$true;isUpToDate=$true})))
 $json=Join-Path $temp 'test.json';$csv=Join-Path $temp 'test.csv'
 $null=Export-S1Report $report $json JSON;$null=Export-S1Report $report $csv CSV
 $read=[IO.File]::ReadAllText($json)|ConvertFrom-Json
 Assert ($read.Console -eq $session.Origin -and $read.Records[0].id -eq '1' -and $read.Complete) 'JSON export retains scope, collection time and diagnostic record details'
 Assert (([IO.File]::ReadAllText($json)) -notmatch $secret) 'Export schema contains no session or API authentication data'
 Assert (([IO.File]::ReadAllText($csv)) -match "'=FORMULA") 'CSV formula-like cells neutralized'
 Assert (Throws {Export-S1Report $report $json JSON}) 'Exports do not overwrite existing files'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
# Snapshot workflows export fresh data directly and retain partial coverage metadata.
$savedCache=${function:Get-S1CachedSnapshot};$savedExport=${function:Show-S1Export};$savedReturn=${function:Wait-S1MenuReturn}
$script:snapshotCalls=[Collections.Generic.List[object]]::new();$script:reports=[Collections.Generic.List[object]]::new()
function Get-S1CachedSnapshot($Session,$Resource,[switch]$Refresh){
 $script:snapshotCalls.Add([pscustomobject]@{Resource=$Resource;Refresh=[bool]$Refresh})
 $raw=if($Resource -eq 'agents'){[pscustomobject]@{id='a';computerName='PC1'}}else{[pscustomobject]@{id='t';threatInfo=[pscustomobject]@{incidentStatus='unresolved';threatName='Fixture'}}}
 [pscustomobject]@{Origin=$Session.Origin;Records=@($raw);Complete=$false;HasMore=$true;StartedUtc='2026-01-01T00:00:00Z';FinishedUtc='2026-01-01T00:01:00Z';ReportedTotal=2;Pages=1;MaxItems=1;Errors=@('Fixture record cap');Scope='Fixture token-visible scope'}
}
function Show-S1Export($Report){$script:reports.Add($Report)}
function Wait-S1MenuReturn {}
try{
 Start-S1SnapshotExport $session Inventory;Start-S1SnapshotExport $session Threats
 Assert ($script:snapshotCalls.Count -eq 2 -and $script:snapshotCalls[0].Resource -eq 'agents' -and $script:snapshotCalls[1].Resource -eq 'threats' -and @($script:snapshotCalls|Where-Object {-not $_.Refresh}).Count -eq 0) 'Inventory and active-threat exports refresh their API snapshots without opening a diagnostic browser'
 Assert ($script:reports.Count -eq 2 -and -not $script:reports[0].Complete -and $script:reports[0].HasMore -and $script:reports[0].Records.Count -eq 1 -and $script:reports[1].View -eq 'Threats' -and $script:reports[1].Results[0].IncidentStatus -eq 'unresolved') 'Direct snapshot exports preserve native records, active-threat scope and partial coverage'
}finally{Set-Item Function:Get-S1CachedSnapshot $savedCache;Set-Item Function:Show-S1Export $savedExport;Set-Item Function:Wait-S1MenuReturn $savedReturn}
Disconnect-S1Session $session

# Root-menu connection replacement/cancellation and Ctrl+C clear session credentials and cached scope.
$first=New-S1Session 'https://first.example.test' (ConvertTo-SecureString $secret -AsPlainText -Force)
$second=New-S1Session 'https://second.example.test' (ConvertTo-SecureString $secret -AsPlainText -Force)
$first.Cache['agents']='first tenant data';$second.Cache['agents']='second tenant data'
$script:connectSessions=[Collections.Generic.Queue[object]]::new();$script:connectSessions.Enqueue($first);$script:connectSessions.Enqueue($second)
$script:rootChoices=[Collections.Generic.Queue[object]]::new()
$script:rootChoices.Enqueue([pscustomobject]@{Action='Select';Item=[pscustomobject]@{Id='ResumeExport'}})
foreach($command in @('C','C')){$script:rootChoices.Enqueue([pscustomobject]@{Action='Command';Command=$command})}
function Connect-S1Console {$script:connectSessions.Dequeue()}
function Show-PcMenu {param($Title,$Items,$State,$Commands,$HeaderLines);$script:rootItems=$Items;$script:rootCommands=$Commands;if($script:rootChoices.Count){return $script:rootChoices.Dequeue()};throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}
$script:routes=[Collections.Generic.List[string]]::new()
foreach($id in @('BulkExport','InventoryExport','ThreatExport')){$script:rootChoices.Enqueue([pscustomobject]@{Action='Select';Item=[pscustomobject]@{Id=$id}})}
$savedBulk=${function:Start-S1BulkExport};$savedSnapshot=${function:Start-S1SnapshotExport};$savedResume=${function:Start-S1ResumeExport}
function Start-S1ResumeExport($Session){if($null -ne $Session){throw 'Resume should receive the disconnected session before automatic connection'};$script:routes.Add('ResumeExport');return $Session}
function Start-S1BulkExport($Session){$script:routes.Add('BulkExport')}
function Start-S1SnapshotExport($Session,$View){$script:routes.Add($View)}
try{Start-S1Toolkit}finally{Set-Item Function:Start-S1BulkExport $savedBulk;Set-Item Function:Start-S1SnapshotExport $savedSnapshot;Set-Item Function:Start-S1ResumeExport $savedResume}
Assert (($script:rootItems.Id -join ',') -eq 'BulkExport,ResumeExport,InventoryExport,ThreatExport' -and ($script:routes -join ',') -eq 'ResumeExport,BulkExport,Inventory,Threats') 'Main menu routes resume before connection and preserves the three existing export workflows'
Assert ($script:rootCommands.ContainsKey('C') -and $script:rootCommands.ContainsKey('D') -and $script:rootCommands.ContainsKey('L') -and $script:rootCommands.ContainsKey('S')) 'Connection, disconnect, snapshot record limit and SDL token controls remain available'
Assert (-not $first.Connected -and -not $second.Connected -and $first.Cache.Count -eq 0 -and $second.Cache.Count -eq 0) 'Console changes and quit dispose credentials and clear tenant caches'
Assert ((Get-PcMenuHeading 'Main menu') -like 'SENTINELONE TOOLKIT*') 'Shared menu uses SentinelOne heading without modifying other toolkits'

# Assembly integrity, launcher hash and no installed SDK dependency.
$root=Join-Path $PSScriptRoot '../s1';$source=[IO.File]::ReadAllText((Join-Path $root 'S1-Toolkit.ps1'));$launcher=[IO.File]::ReadAllText((Join-Path $root 'Launch-S1.ps1'))
Assert ((Get-FileHash (Join-Path $root 'Launch-S1.ps1')).Hash -eq (Get-FileHash (Join-Path $root 'index.html')).Hash) 'Published launcher matches source'
Assert ($launcher.Contains((Get-FileHash (Join-Path $root 'S1-Toolkit.ps1')).Hash)) 'Launcher pins exact toolkit SHA-256'
foreach($module in @('Api','Views','Events','EventMenu','Resume','BulkExport','Menu')){Assert ($source.Contains(([IO.File]::ReadAllText((Join-Path $root ('modules/'+$module+'.ps1')))).TrimEnd())) ('Assembled toolkit embeds '+$module+' source')}
Assert ($source -notmatch 'Install-Module|Set-ExecutionPolicy|SkipCertificateCheck|Method\]::Post') 'Toolkit installs no dependencies or TLS bypass; endpoint actions remain unavailable'
Write-Output 'All SentinelOne tests passed; HTTP uses synthetic handlers/responses, no live console contacted.'
