function Set-S1EventCredential($Session) {
 if($Session.EventQueries.Count){throw 'Resolve pending query cleanup before changing the search token.'}
 $choice=(Read-Host 'Event Search: Enter reuses the connected service-user token; S enters a separate SDL service token; B back').Trim()
 if($choice -match '^(?i:b|q)$'){return $false}
 if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null}
 if($choice -match '^(?i:s)$'){
  $token=Read-Host 'SDL Bearer service token (masked)' -AsSecureString
  try{if(-not $token.Length -or $token.Length -gt 8192){throw 'Invalid token length.'};$Session.EventToken=$token.Copy()}finally{$token.Dispose()}
 }elseif(-not $choice){$Session.EventToken=$Session.Token.Copy()}else{throw 'Choose Enter, S or B.'}
 $true
}
function Select-S1EventDevices($Session) {
 $snapshot=Get-S1CachedSnapshot $Session 'agents';$picked=@{};$state=@{}
 $agents=@($snapshot.Records|Where-Object {$_.uuid -and $_.accountId})
 if(-not $agents.Count){throw 'No loaded endpoints have UUID/account IDs. Check Agents permission and coverage; no name-only/global search fallback.'}
 while($true){
  $items=@(for($i=0;$i -lt $agents.Count;$i++){$a=$agents[$i];[pscustomobject]@{Id=[string]$i;Label=($(if($picked.ContainsKey([string]$i)){'[selected] '}else{''})+$a.computerName+' | '+$a.siteName+' | '+$a.accountName);Detail=('UUID: '+$a.uuid);Record=$a}})
  $choice=Show-PcMenu -Title 'Event Search: select endpoints' -Items $items -State $state -Filterable -Commands @{D='Done'} -HeaderLines @(('Selected '+$picked.Count+'/20 | Select toggles | D: done | Back: cancel'),('Loaded agents: '+$agents.Count+' | inventory complete: '+$snapshot.Complete),'Selections use UUID/account IDs. Same-named endpoints are not silently combined.')
  if($choice.Action -eq 'Back'){return ,@()}
  if($choice.Action -eq 'Select'){$key=$choice.Item.Id;if($picked.ContainsKey($key)){$picked.Remove($key)}elseif($picked.Count -lt 20){$picked[$key]=$choice.Item.Record}else{Write-Warning 'Select at most 20 endpoints.'};continue}
  if($choice.Command -eq 'D' -and $picked.Count){return ,@($picked.Values)}
 }
}
function Read-S1EventPlan($Devices,$Preset=$null) {
 if($Preset){$mode=$Preset.Mode;$expression=$Preset.Expression}else{
 $kind=(Read-Host '1: raw events / S1QL filter [default] | 2: PowerQuery TABLE | B: back').Trim()
 if($kind -match '^(?i:b|q)$'){return $null};if(-not $kind){$kind='1'};if($kind -notin @('1','2')){throw 'Choose 1 or 2.'}
 $mode=if($kind -eq '2'){'PQ'}else{'LOG'}
 Write-Host 'Enter the same filter/query text used in Event Search. Selected device UUIDs and account IDs will be added to the initial filter.'
 if($mode -eq 'PQ'){Write-Warning 'Advanced joins/unions/subqueries can reference other devices in the selected authorized accounts. A final output-row limit is appended.'}
 $expression=Read-Host $(if($mode -eq 'LOG'){'Optional S1QL filter (blank: all events for selected devices)'}else{'PowerQuery (for example: event.category = "dns" | group count() by endpoint.name)'})
 }
 if($Preset -and $null -ne $Preset.Start -and $null -ne $Preset.End){$start=$Preset.Start;$end=$Preset.End}else{
 $window=(Read-Host 'Time range: 1=15m | 2=1h | 3=4h [default] | 4=24h | 5=custom UTC | B back').Trim()
 if($window -match '^(?i:b|q)$'){return $null};if(-not $window){$window='3'}
 $end=[DateTimeOffset]::UtcNow
 if($window -eq '5'){
  $startText=Read-Host 'UTC start, e.g. 2026-01-02T10:00:00Z';$endText=Read-Host 'UTC end (must end with Z)'
  if($startText -notmatch 'Z$' -or $endText -notmatch 'Z$'){throw 'Custom timestamps must explicitly end with Z (UTC).'}
  $start=[DateTimeOffset]::Parse($startText,[Globalization.CultureInfo]::InvariantCulture);$end=[DateTimeOffset]::Parse($endText,[Globalization.CultureInfo]::InvariantCulture)
 }else{$minutes=switch($window){'1'{15} '2'{60} '3'{240} '4'{1440} default{throw 'Choose a listed time range.'}};$start=$end.AddMinutes(-$minutes)}
 }
 $text=(Read-Host 'Maximum result rows, 1-10000 [1000]').Trim();$limit=1000;if($text -and (-not [int]::TryParse($text,[ref]$limit) -or $limit -lt 1 -or $limit -gt 10000)){throw 'Choose 1-10000.'}
 $plan=New-S1EventPlan -Devices $Devices -Start $start -End $end -Mode $mode -Expression $expression -Limit $limit
 if($Preset){$plan|Add-Member -NotePropertyName Preset -NotePropertyValue ($Preset|Select-Object Id,Title,View,Fields,Description,Docs)}
 $plan
}
function Show-S1EventResults($Report) {
 $state=@{}
 while($true){
  $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
   $row=$Report.Results[$i]
   if($Report.Query.Mode -eq 'LOG'){$label=$row.TimeUtc+' | '+$row.Device+' | '+$row.Category;$detail=$row.Process+' | '+$row.CommandLine+$(if($row.TargetProcess){' -> '+$row.TargetProcess+' | '+$row.TargetCommandLine}else{''})+' | DNS '+$row.DNS+' | dst '+$row.DestinationIP}
   else{$label=(@($row.PSObject.Properties|Select-Object -First 3|ForEach-Object {$_.Name+'='+[string]$_.Value}) -join ' | ');$detail='PowerQuery result row (may be aggregated)'}
   [pscustomobject]@{Id=[string]$i;Label=$(if($label){$label}else{'Result '+($i+1)});Detail=$detail;Record=$row;Raw=$Report.Records[$i]}
  })
  $choice=Show-PcMenu -Title 'Event Search results' -Items $items -State $state -Filterable -Commands @{D='Scope/errors';E='Export'} -HeaderLines @(
   ($Report.Console+' | '+$Report.Query.Mode+' | complete within query scope: '+$Report.Complete),('Rows: '+$Report.Results.Count+' | pages: '+$Report.Pages+' | estimated matches: '+$Report.EstimatedMatchCount),
   ($Report.Query.StartUtc+' to '+$Report.Query.EndUtc),('Cleanup: '+($Report.Cleanup -join ', ')+' | errors: '+$Report.Errors.Count+' | warnings: '+$Report.Warnings.Count),'Select: full row/event | D: query/scope/errors | E: JSON/CSV (all loaded rows, including text-filtered-out rows)') -EmptyMessage 'No loaded results; inspect query, permissions, retention and coverage before drawing conclusions.'
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){[pscustomobject]@{Summary=$choice.Item.Record;Raw=$choice.Item.Raw}|ConvertTo-Json -Depth 40|Out-Host;Wait-S1MenuReturn;continue}
  try{if($choice.Command -eq 'E'){Show-S1Export $Report}else{$Report|Select-Object Console,StartedUtc,FinishedUtc,Query,Scope,Complete,HasMore,Pages,EstimatedMatchCount,ResolvedTimeRange,Cleanup,Errors,Warnings,Columns,QueryDiagnostics,Notes|ConvertTo-Json -Depth 20|Out-Host};Wait-S1MenuReturn}catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1EventSearch($Session,$Preset=$null) {
 Write-Host 'Event Search uses SDL Long Running Query, Bearer service-token auth and SDL Query API View permission. Existing inventory permissions do not prove search access.'
 $devices=Select-S1EventDevices $Session;if(-not $devices.Count){return}
 $plan=Read-S1EventPlan $devices $Preset;if(-not $plan){return}
 if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){return}
 (Protect-S1EventValue $plan $Session)|ConvertTo-Json -Depth 10|Out-Host
 Write-Host 'POST launches the read query; GET polls; DELETE cleans up only this session query job. No endpoint actions or saved-search changes. Runtime/data-source limits and query costs still apply.'
 if((Read-Host 'Run this query? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 Write-Host 'Searching (120s collection budget, plus an in-flight request/cleanup; Ctrl+C cancels)...' -ForegroundColor Cyan
 $report=Invoke-S1EventSearch $Session $plan
 Show-S1EventResults $report
}
