# Shared menu renderer is embedded at build time; adapt its heading without changing Windows/M365.
function Get-PcMenuHeading {
 param([string]$Title,[string]$Version=$script:PcToolkitVersion)
 'SENTINELONE TOOLKIT '+$script:S1ToolkitVersion+' | '+$Title
}
function Wait-S1MenuReturn { $null=Read-Host 'Press Enter to return' }
function Connect-S1Console {
 $url=(Read-Host 'SentinelOne HTTPS console origin (B: back)').Trim()
 if(-not $url -or $url -match '^(?i:b|q|0)$'){return $null}
 $origin=ConvertTo-S1Origin $url
 Write-Host ('Console: '+$origin+' | MGMT API v2.1 | GET only') -ForegroundColor Cyan
 Write-Host 'Use a token scoped to the needed accounts/sites and read-only Agents/Threats permissions. The toolkit does not change token permissions.'
 $secure=Read-Host 'API token (masked; retained only for this session)' -AsSecureString
 $session=$null
 try{
  $session=New-S1Session $origin $secure
  try{
   $probe=Invoke-S1Request $session 'agents' @{limit=1}
   if(-not $probe.PSObject.Properties['data'] -or $probe.data -isnot [array]){throw 'Unexpected agents API response; verify the console API version.'}
   $session.Verification='Agents API access verified; permissions define scope'
  }catch{
   if($_.Exception.Message -like 'HTTP 403:*'){$session.Verification='Agents denied (HTTP 403); token authentication/scope not verified here. Threats may have different access.'}
   else{throw}
  }
  return $session
 }catch{if($session){Disconnect-S1Session $session};throw}
 finally{if($secure){$secure.Dispose()}}
}
function Get-S1CachedSnapshot($Session,[string]$Resource,[switch]$Refresh) {
 if(-not $Session.Connected){throw 'Session ended; reconnect.'}
 if($Refresh -or -not $Session.Cache.ContainsKey($Resource)){
  Write-Host ('Loading token-visible '+$Resource+' (up to '+$Session.MaxItems+' records)...') -ForegroundColor Cyan
  $snapshot=Get-S1Collection -Session $Session -Resource $Resource -MaxItems $Session.MaxItems
  if($Session.Connected){$Session.Cache[$Resource]=$snapshot}else{$snapshot.Records=@()}
  return $snapshot
 }
 $Session.Cache[$Resource]
}
function Show-S1Export($Report) {
 $format=(Read-Host 'Export JSON or CSV [JSON]; B: back').Trim().ToUpperInvariant();if($format -eq 'B'){return};if(-not $format){$format='JSON'}
 if($format -notin @('JSON','CSV')){throw 'Choose JSON or CSV.'}
 Write-Host 'JSON contains scope, errors and redacted record details. CSV contains summary rows only. Exports can contain sensitive endpoint/user/threat data.'
 $path=(Read-Host 'Full export filename [Enter: timestamped local reports folder]; B: back').Trim();if($path -eq 'B'){return}
 if(-not $path){
  $root=[Environment]::GetFolderPath('LocalApplicationData');if(-not $root){$root=Join-Path $HOME '.local/share'}
  $directory=Join-Path $root 'Random-Toolkits/s1/reports'
  if($IsWindows){$null=[IO.Directory]::CreateDirectory($directory)}else{$null=[IO.Directory]::CreateDirectory($directory,([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute))}
  $path=Join-Path $directory ('s1-'+$Report.View+'-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.'+$format.ToLowerInvariant())
 }
 Write-Host ('Saved: '+(Export-S1Report $Report $path $format)) -ForegroundColor Green
}
function Show-S1Diagnostic($Session,[ValidateSet('Inventory','Offline','Threats','Health','Isolation')][string]$View) {
 $resource=if($View -eq 'Threats'){'threats'}else{'agents'};$snapshot=Get-S1CachedSnapshot $Session $resource;$state=@{}
 while($true){
  $records=Get-S1ViewRows $snapshot $View
  $rows=@(for($i=0;$i -lt $records.Count;$i++){
   $row=$records[$i]
   if($View -eq 'Threats'){$label=$row.Computer+' | '+$row.Threat;$detail=$row.IncidentStatus+' | mitigation '+$row.MitigationStatus+' | '+$row.Classification+' | '+$row.Id}
   else{
    $label=$row.Computer+' | '+$row.Site+' | '+$row.AgentVersion
    $detail=switch($View){'Isolation'{'Quarantine: '+$row.Isolation+' | networkStatus: '+$row.NetworkStatus+' | active: '+$row.ManagementActive} 'Health'{'Active: '+$row.ManagementActive+' | infected: '+$row.Infected+' | threats: '+$row.ActiveThreats+' | state: '+$row.OperationalState+' | actions: '+$row.ActionsNeeded} default{'Active: '+$row.ManagementActive+' | up to date: '+$row.UpToDate+' | last active: '+$row.LastActive+' | retired: '+$row.RetirementStatus}}
   }
   [pscustomobject]@{Id=[string]$i;Label=$label;Detail=$detail;Record=$row}
  })
  $coverage=if($snapshot.Complete){'API cursor exhausted (token-visible scope)'}else{'PARTIAL / UNKNOWN coverage; inspect D'}
  $unknown=Get-S1UnknownCount $snapshot $View
  $choice=Show-PcMenu -Title $View -Items $rows -State $state -Filterable -Commands @{R='Refresh';E='Export';D='Coverage'} -HeaderLines @(
   ($Session.Origin+' | '+$coverage),('API records: '+@($snapshot.Records).Count+' | view rows: '+$rows.Count+' | reported total: '+$snapshot.ReportedTotal+' | unknown fields/status rows: '+$unknown),
   ('Collected UTC: '+$snapshot.FinishedUtc+' | '+@($snapshot.Errors).Count+' coverage/error messages'),
   'R: refresh | D: scope/errors | E: export diagnostic dataset (including text-filtered-out rows).',
   'Reported flags only. Empty/partial results do not prove no threats, offline agents or isolation.') -EmptyMessage 'No matching loaded records. Check coverage, permissions and unknown fields.'
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 40|Out-Host;Wait-S1MenuReturn;continue}
  try{
   switch($choice.Command){
    'R'{$snapshot=Get-S1CachedSnapshot $Session $resource -Refresh;if(-not $Session.Connected){return}}
    'E'{Show-S1Export (New-S1ExportReport $snapshot $View $records);Wait-S1MenuReturn}
    'D'{$report=New-S1ExportReport $snapshot $View $records;$report|Select-Object Console,View,StartedUtc,FinishedUtc,Complete,HasMore,LoadedApiRecords,DisplayedDiagnosticRows,UnknownStatusApiRecords,ReportedTotal,Pages,MaxItems,Scope,Errors,Notes|ConvertTo-Json -Depth 10|Out-Host;Wait-S1MenuReturn}
   }
  }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1Toolkit {
 $session=$null;$state=@{}
 try{
  while($true){
   $connected=$session -and $session.Connected
   $items=@(
    [pscustomobject]@{Id='Inventory';Label='Endpoint inventory'},[pscustomobject]@{Id='Offline';Label='Offline and outdated agents'},[pscustomobject]@{Id='Threats';Label='Active threat incidents and details'},[pscustomobject]@{Id='Health';Label='Agent health signals'},[pscustomobject]@{Id='Isolation';Label='Network isolation status'},[pscustomobject]@{Id='EventSearch';Label='Event Search across devices'},[pscustomobject]@{Id='QueryLibrary';Label='Query library (summaries and investigation templates)'})
   $connection=if($connected){$session.Origin+' | '+$session.Verification}else{'Not connected | token held only in memory'}
   $choice=Show-PcMenu -Title 'Main menu | READ ONLY' -Items $items -State $state -Commands @{C='Connect';D='Disconnect';L='Record limit';S='Event Search token'} -HeaderLines @($connection,'C: connect/change console | D: disconnect | L: record limit | S: Event Search token','No actions/remediation. Back keys stay here; Ctrl+C quits and clears the session.')
   if($choice.Action -eq 'Back'){continue}
   try{
    if($choice.Action -eq 'Command'){
     switch($choice.Command){
      'C'{if($session){Disconnect-S1Session $session};$session=Connect-S1Console}
      'S'{if(-not $connected){throw 'Connect first.'};$null=Set-S1EventCredential $session}
      'D'{if($session){Disconnect-S1Session $session};$session=$null}
      'L'{if(-not $connected){throw 'Connect first.'};$answer=(Read-Host ('Maximum loaded records per resource, 100-50000 ['+$session.MaxItems+']')).Trim();if($answer){$limit=0;if(-not [int]::TryParse($answer,[ref]$limit) -or $limit -lt 100 -or $limit -gt 50000){throw 'Choose 100-50000.'};$session.MaxItems=$limit;$session.Cache.Clear()}}
     };continue
    }
    if($choice.Action -eq 'Select'){
     if($choice.Item.Id -eq 'QueryLibrary'){Start-S1QueryLibrary ([ref]$session);continue}
     if(-not $connected){$session=Connect-S1Console}
     if($session -and $session.Connected){if($choice.Item.Id -eq 'EventSearch'){Start-S1EventSearch $session}else{Show-S1Diagnostic $session $choice.Item.Id}}
    }
   }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
  }
 }catch [OperationCanceledException]{Write-Host 'SentinelOne Toolkit stopped.'}finally{if($session){Disconnect-S1Session $session}}
}
