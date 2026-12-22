function ConvertTo-S1Boolean($Value) {
 if($Value -is [bool]){return $Value}
 if($Value -is [string] -and $Value -match '^(?i:true|false)$'){return [bool]::Parse($Value)}
 return $null
}
function Get-S1FlagText($Value,[string]$TrueLabel='Yes',[string]$FalseLabel='No') {
 $flag=ConvertTo-S1Boolean $Value
 if($null -eq $flag){return 'UNKNOWN'}
 if($flag){return $TrueLabel};$FalseLabel
}
function ConvertTo-S1Agent($Agent) {
 $active=ConvertTo-S1Boolean $Agent.isActive;$current=ConvertTo-S1Boolean $Agent.isUpToDate
 $decommissioned=ConvertTo-S1Boolean $Agent.isDecommissioned;$uninstalled=ConvertTo-S1Boolean $Agent.isUninstalled
 $retired=if($decommissioned -eq $true -or $uninstalled -eq $true){$true}elseif($decommissioned -eq $false -and $uninstalled -eq $false){$false}else{$null}
 $quarantine=ConvertTo-S1Boolean $Agent.networkQuarantineEnabled
 $isolation=Get-S1FlagText $Agent.networkQuarantineEnabled 'Enabled (reported)' 'Disabled (reported)'
 if($null -eq $quarantine){$isolation='UNKNOWN (quarantine flag absent/unrecognized)'}
 [pscustomobject]@{Id=[string]$Agent.id;Computer=$(if($Agent.computerName){[string]$Agent.computerName}else{'Unknown endpoint'});Account=[string]$Agent.accountName;Site=[string]$Agent.siteName;Group=[string]$Agent.groupName;OS=[string]$Agent.osName;AgentVersion=[string]$Agent.agentVersion;ManagementActive=(Get-S1FlagText $Agent.isActive);UpToDate=(Get-S1FlagText $Agent.isUpToDate);Retired=$retired;RetirementStatus=(Get-S1FlagText $retired);LastActive=[string]$Agent.lastActiveDate;Infected=(Get-S1FlagText $Agent.infected);ActiveThreats=$(if($null -ne $Agent.activeThreats){[string]$Agent.activeThreats}else{'UNKNOWN'});OperationalState=$(if($Agent.operationalState){[string]$Agent.operationalState}else{'UNKNOWN'});ActionsNeeded=(@($Agent.userActionsNeeded) -join ', ');ScanStatus=[string]$Agent.scanStatus;NetworkStatus=$(if($Agent.networkStatus){[string]$Agent.networkStatus}else{'UNKNOWN'});Isolation=$isolation;OfflineObserved=($null -ne $active -and -not $active);OutdatedObserved=($null -ne $current -and -not $current);Raw=$Agent}
}
function ConvertTo-S1Threat($Threat) {
 $info=$Threat.threatInfo;$realtime=$Threat.agentRealtimeInfo;$detection=$Threat.agentDetectionInfo
 $id=[string]$info.threatId;if(-not $id){$id=[string]$Threat.id}
 $status=[string]$info.incidentStatus
 [pscustomobject]@{Id=$id;Threat=$(if($info.threatName){[string]$info.threatName}else{'Unknown threat'});Computer=$(if($realtime.agentComputerName){[string]$realtime.agentComputerName}else{[string]$detection.agentComputerName});Account=[string]$realtime.accountName;Site=[string]$realtime.siteName;IncidentStatus=$(if($status){$status}else{'UNKNOWN'});MitigationStatus=[string]$info.mitigationStatus;AnalystVerdict=[string]$info.analystVerdict;Classification=[string]$info.classification;Confidence=[string]$info.confidenceLevel;CreatedAt=[string]$info.createdAt;UpdatedAt=[string]$info.updatedAt;FilePath=[string]$info.filePath;SHA1=[string]$info.sha1;SHA256=[string]$info.sha256;StatusKnown=($status -in @('unresolved','in_progress','resolved'));Raw=$Threat}
}
function Get-S1ViewRows($Snapshot,[ValidateSet('Inventory','Offline','Threats','Health','Isolation')][string]$View) {
 if($View -eq 'Threats'){
  return ,@(foreach($record in $Snapshot.Records){$row=ConvertTo-S1Threat $record;if($row.IncidentStatus -ne 'resolved'){$row}})
 }
 $all=@(foreach($record in $Snapshot.Records){ConvertTo-S1Agent $record})
 if($View -eq 'Offline'){return ,@($all|Where-Object {-not $_.Retired -and ($_.OfflineObserved -or $_.OutdatedObserved)})}
 return ,$all
}
function Get-S1UnknownCount($Snapshot,[string]$View) {
 if($View -eq 'Threats'){return @($Snapshot.Records|ForEach-Object {ConvertTo-S1Threat $_}|Where-Object {-not $_.StatusKnown}).Count}
 $all=@($Snapshot.Records|ForEach-Object {ConvertTo-S1Agent $_})
 if($View -eq 'Isolation'){return @($all|Where-Object {$_.Isolation -like 'UNKNOWN*' -or $_.NetworkStatus -eq 'UNKNOWN'}).Count}
 @($all|Where-Object {$_.ManagementActive -eq 'UNKNOWN' -or $_.UpToDate -eq 'UNKNOWN'}).Count
}
function New-S1ExportReport($Snapshot,[string]$View,[object[]]$Rows) {
 [pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneReadOnly';View=$View;Console=$Snapshot.Origin;StartedUtc=$Snapshot.StartedUtc;FinishedUtc=$Snapshot.FinishedUtc;Complete=$Snapshot.Complete;HasMore=$Snapshot.HasMore;LoadedApiRecords=@($Snapshot.Records).Count;DisplayedDiagnosticRows=$Rows.Count;UnknownStatusApiRecords=(Get-S1UnknownCount $Snapshot $View);ReportedTotal=$Snapshot.ReportedTotal;Pages=$Snapshot.Pages;MaxItems=$Snapshot.MaxItems;Scope=$Snapshot.Scope;Errors=@($Snapshot.Errors);Results=@($Rows|Select-Object * -ExcludeProperty Raw);Records=@($Rows|ForEach-Object {$_.Raw});Notes=@('Snapshot export includes the loaded API dataset selected by this workflow; inspect record/page caps and errors for coverage.','Secret-like response fields (including license keys) are redacted; API token/session objects are never exported.','Offline/outdated use reported boolean flags, not guessed versions or last-seen thresholds. Retired agents are excluded only from Offline view.','Isolation flag and network status are separate reported signals; management activity is not network isolation or independent enforcement proof.','Active incidents mean unresolved/in_progress workflow status, not proof of currently running malware; unknown statuses are included for review.')}
}
function Export-S1Report($Report,[string]$Path,[ValidateSet('JSON','CSV')][string]$Format='JSON') {
 $full=[IO.Path]::GetFullPath($Path)
 if($Format -eq 'JSON'){$content=$Report|ConvertTo-Json -Depth 40}
 else{
  $rows=@(foreach($row in $Report.Results){$copy=[ordered]@{};foreach($p in $row.PSObject.Properties){$value=[string]$p.Value;if($value -match '^\s*[=+@-]' -or $value -match '^[\t\r\n]'){$value="'"+$value};$copy[$p.Name]=$value};if($Report.Type -eq 'SentinelOneEventSearch'){foreach($entry in @{Console=$Report.Console;CollectedUtc=$Report.FinishedUtc;CollectionComplete=$Report.Complete}.GetEnumerator()){$key='__s1_'+$entry.Key;while($copy.Contains($key)){$key='_'+$key};$value=[string]$entry.Value;if($value -match '^\s*[=+@-]' -or $value -match '^[\t\r\n]'){$value="'"+$value};$copy[$key]=$value}}else{$copy['Console']=$Report.Console;$copy['CollectedUtc']=$Report.FinishedUtc;$copy['CollectionComplete']=$Report.Complete};[pscustomobject]$copy})
  $content=($rows|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
 }
 $options=[IO.FileStreamOptions]::new();$options.Mode=[IO.FileMode]::CreateNew;$options.Access=[IO.FileAccess]::Write
 if(-not $IsWindows){$options.UnixCreateMode=[IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite}
 $file=[IO.FileStream]::new($full,$options)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes($content);$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
 $full
}
