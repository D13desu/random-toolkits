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
function Start-S1SnapshotExport($Session,[ValidateSet('Inventory','Threats')][string]$View) {
 $resource=if($View -eq 'Threats'){'threats'}else{'agents'}
 $snapshot=Get-S1CachedSnapshot $Session $resource -Refresh
 if(-not $Session.Connected){return}
 $records=Get-S1ViewRows $snapshot $View
 $report=New-S1ExportReport $snapshot $View $records
 $report|Select-Object Console,View,StartedUtc,FinishedUtc,Complete,HasMore,LoadedApiRecords,DisplayedDiagnosticRows,ReportedTotal,MaxItems,Scope,Errors|Format-List|Out-Host
 if($View -eq 'Threats'){Write-Host 'Active incidents only: unresolved/in_progress, plus unknown statuses for review. This is not a full historical threat export.'}
 Write-Host 'JSON preserves redacted native records and coverage. CSV contains summary rows. Record/page limits may leave this snapshot partial.'
 Show-S1Export $report
 Wait-S1MenuReturn
}
function Start-S1Toolkit {
 $session=$null;$state=@{}
 try{
  while($true){
   $connected=$session -and $session.Connected
   $items=@(
    [pscustomobject]@{Id='BulkExport';Label='Export raw EDR events to JSON (optional query preview)'},
    [pscustomobject]@{Id='ResumeExport';Label='Resume raw EDR export from manifest'},
    [pscustomobject]@{Id='InventoryExport';Label='Export endpoint inventory (JSON / CSV)'},
    [pscustomobject]@{Id='ThreatExport';Label='Export active threat data (JSON / CSV)'})
   $connection=if($connected){$session.Origin+' | '+$session.Verification}else{'Not connected | token held only in memory'}
   $choice=Show-PcMenu -Title 'Exports | READ ONLY' -Items $items -State $state -Commands @{C='Connect';D='Disconnect';L='Inventory/threat record limit';S='Event Search token'} -HeaderLines @($connection,'C: connect/change console | D: disconnect | L: inventory/threat limit | S: Event Search token','No actions/remediation. Back keys stay here; Ctrl+C quits and clears the session.')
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
     if($choice.Item.Id -eq 'ResumeExport'){$session=Start-S1ResumeExport $session;continue}
     if(-not $connected){$session=Connect-S1Console}
     if($session -and $session.Connected){switch($choice.Item.Id){'BulkExport'{Start-S1BulkExport $session} 'InventoryExport'{Start-S1SnapshotExport $session Inventory} 'ThreatExport'{Start-S1SnapshotExport $session Threats}}}
    }
   }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
  }
 }catch [OperationCanceledException]{Write-Host 'SentinelOne Toolkit stopped.'}finally{if($session){Disconnect-S1Session $session}}
}
