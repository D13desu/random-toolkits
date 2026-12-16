$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Nps-Audit.ps1')
function Assert($Value,$Message){if(-not $Value){throw $Message};Write-Output "PASS: $Message"}
function New-AuditCsv([int]$Value,[string]$Guid=(Get-PcNpsAuditGuid)){
 'Equipo,Destino,Subcategoría,GUID,Inclusión,Exclusión'+"`n"+'TEST,System,"Servidor, NPS",'+$Guid+',"Éxito y error",'
}
foreach($mask in 0..3){$r=ConvertFrom-PcNpsAuditReport (New-AuditCsv $mask) $mask;Assert ($r.Value -eq $mask -and $r.Success -eq [bool]($mask -band 1) -and $r.Failure -eq [bool]($mask -band 2)) ('Numeric mask '+$mask+' parsed without English labels')}
foreach($bad in @('Not CSV',(New-AuditCsv 3 '{00000000-0000-0000-0000-000000000000}'),((New-AuditCsv 3)+"`n"+('TEST,System,NPS,'+(Get-PcNpsAuditGuid)+',Success,')))){
 $blocked=$false;try{$null=ConvertFrom-PcNpsAuditReport $bad 3}catch{$blocked=$true};Assert $blocked 'Unknown, malformed or ambiguous audit report is rejected'
}
foreach($badFlag in @(-1,4,8)){$blocked=$false;try{$null=ConvertFrom-PcNpsAuditReport (New-AuditCsv 3) $badFlag}catch{$blocked=$true};Assert $blocked 'Unknown or absent normalized native flags are rejected'}
function Get-PcNpsAuditFlags {$script:Current}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('nps-audit-'+[guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp
$script:NativeCalls=New-Object 'Collections.Generic.List[string]';$script:Current=1;$script:Mode='Normal';$script:Admin=$true;$script:Machine='TEST';$script:MachineGuid='11111111-2222-3333-4444-555555555555';$script:Locked=$false
function Get-NetworkAvailability {param($Entry);[pscustomobject]@{Available=$script:Admin;Reason='Administrator required'}}
function Enter-PcNpsAuditLock {if($script:Locked){throw 'Locked by another change'};$script:Locked=$true;[pscustomobject]@{}}
function Exit-PcNpsAuditLock($Mutex){$script:Locked=$false}
function Get-PcNpsMachineIdentity {[pscustomobject]@{Computer=$script:Machine;MachineGuid=$script:MachineGuid}}
function Get-PcNpsAuditDirectory {$temp}
function Test-PcNpsAuditDirectory($Path){$full=[IO.Path]::GetFullPath($Path);if(-not $full.StartsWith($temp,[StringComparison]::OrdinalIgnoreCase)){throw 'Outside fixture'};$full}
function Invoke-PcNpsAuditPol {
 param($Operation,$Value)
 $script:NativeCalls.Add(($Operation+'|'+$Value))
 if($Operation -eq 'Get'){
  if($script:Mode -eq 'QueryFailure'){return [pscustomobject]@{ExitCode=5;Output='Denied'}}
  if($script:Mode -eq 'VerifyFailure' -and @($script:NativeCalls|Where-Object {$_ -like 'Set|*'}).Count){throw 'Read-back denied'}
  return [pscustomobject]@{ExitCode=0;Output=(New-AuditCsv $script:Current)}
 }
 $backups=@(Get-ChildItem -LiteralPath $temp -Filter '*.before.json')
 Assert ($backups.Count -gt 0) 'Native write happens only after a before snapshot exists'
 if($script:Mode -eq 'NativeFailure'){return [pscustomobject]@{ExitCode=5;Output='Native error'}}
 if($script:Mode -ne 'Mismatch'){$script:Current=$Value}
 [pscustomobject]@{ExitCode=0;Output='Localized success'}
}
try{
 $blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 1}catch{$blocked=$true}
 Assert ($blocked -and $script:NativeCalls.Count -eq 0) 'No native action without explicit confirmation'
 $script:Admin=$false;$blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 1 -Confirmed}catch{$blocked=$true};$script:Admin=$true
 Assert ($blocked -and $script:NativeCalls.Count -eq 0) 'Elevation is required before policy access/mutation'
 $blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 0 -Confirmed}catch{$blocked=$true}
 Assert ($blocked -and @($script:NativeCalls|Where-Object {$_ -like 'Set|*'}).Count -eq 0 -and -not $script:Locked) 'Stale preview blocks mutation and releases lock'
 $originalWriter=${function:Write-PcNpsAuditRecord}
 function Write-PcNpsAuditRecord($Record,$Path){throw 'Snapshot disk denied'}
 $blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 1 -Confirmed}catch{$blocked=$true}
 Assert ($blocked -and @($script:NativeCalls|Where-Object {$_ -like 'Set|*'}).Count -eq 0) 'Snapshot write failure blocks the policy write'
 Set-Item Function:Write-PcNpsAuditRecord $originalWriter
 $changed=Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 1 -Confirmed
 Assert ($changed.Status -eq 'Verified' -and $changed.After.Success -and $changed.After.Failure -and (Test-Path $changed.Snapshot)) 'Enabling both flags is read back and saved'
 $saved=Read-PcNpsAuditSnapshot $changed.Snapshot
 Assert ($saved.Value -eq 1 -and $saved.Record.SubcategoryGuid -eq (Get-PcNpsAuditGuid)) 'Before snapshot stores exact NPS flags, not a whole policy backup'
 $restored=Set-PcNpsAuditPolicy -Value $saved.Value -ExpectedValue 3 -RestorePath $changed.Snapshot -Confirmed
 Assert ($restored.Status -eq 'Verified' -and $script:Current -eq 1 -and $restored.Snapshot -ne $changed.Snapshot) 'Restore targets prior NPS flags and first snapshots the current state'
 $beforeCalls=$script:NativeCalls.Count;$noop=Set-PcNpsAuditPolicy -Value 1 -ExpectedValue 1 -Confirmed
 Assert ($noop.Status -eq 'Unchanged' -and @($script:NativeCalls|Select-Object -Skip $beforeCalls|Where-Object {$_ -like 'Set|*'}).Count -eq 0) 'Matching settings do not cause unnecessary native writes'
 $script:Machine='OTHER';$blocked=$false;try{Read-PcNpsAuditSnapshot $changed.Snapshot}catch{$blocked=$true};$script:Machine='TEST'
 Assert $blocked 'Cross-machine snapshots cannot be restored'
 $tampered=Join-Path $temp 'tampered.json';$data=Get-Content $changed.Snapshot -Raw|ConvertFrom-Json;$data.Before.Value=3
 $data|ConvertTo-Json -Depth 10|Set-Content -LiteralPath $tampered
 $blocked=$false;try{Read-PcNpsAuditSnapshot $tampered}catch{$blocked=$true};Assert $blocked 'Inconsistent saved flags are rejected'
 $data=Get-Content $changed.Snapshot -Raw|ConvertFrom-Json;$data.SubcategoryGuid='{00000000-0000-0000-0000-000000000000}';$data|ConvertTo-Json -Depth 10|Set-Content -LiteralPath $tampered
 $blocked=$false;try{Read-PcNpsAuditSnapshot $tampered}catch{$blocked=$true};Assert $blocked 'Other audit subcategories cannot be restored'
 $script:Mode='Mismatch';$script:Current=1;$mismatch=Set-PcNpsAuditPolicy -Value 2 -ExpectedValue 1 -Confirmed
 Assert ($mismatch.Status -eq 'Verification mismatch' -and $mismatch.After.Value -eq 1) 'Policy/GPO read-back mismatch is not called success'
 $script:Mode='NativeFailure';$failed=Set-PcNpsAuditPolicy -Value 0 -ExpectedValue 1 -Confirmed
 Assert ($failed.Status -eq 'Native change failed' -and (Test-Path $failed.Snapshot)) 'Native failures retain the restore snapshot and queried state'
 $script:NativeCalls.Clear();$script:Mode='VerifyFailure';$failed=Set-PcNpsAuditPolicy -Value 2 -ExpectedValue 1 -Confirmed
 Assert ($failed.Status -eq 'Verification failed') 'Read-back errors remain unverified'
 $script:NativeCalls.Clear();$script:Mode='QueryFailure';$blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 2 -Confirmed}catch{$blocked=$true}
 Assert ($blocked -and @($script:NativeCalls|Where-Object {$_ -like 'Set|*'}).Count -eq 0) 'Unavailable preflight audit state blocks mutation'
 $script:Mode='Normal';$script:NativeCalls.Clear();$script:Locked=$true;$blocked=$false;try{Set-PcNpsAuditPolicy -Value 3 -ExpectedValue 2 -Confirmed}catch{$blocked=$true};$script:Locked=$false
 Assert ($blocked -and $script:NativeCalls.Count -eq 0) 'A concurrent toolkit audit change blocks all native calls'
 # Declining the concrete preview never invokes the policy mutation function.
 $script:Answers=[Collections.Generic.Queue[string]]::new();$script:Answers.Enqueue('no')
 function Read-Host {param($Prompt);$script:Answers.Dequeue()}
 $originalSetter=${function:Set-PcNpsAuditPolicy}
 function Set-PcNpsAuditPolicy {throw 'Cancelled action reached policy writer'}
 Start-PcNpsAuditChange -Value 0 3>$null 6>$null
 Assert ($script:Answers.Count -eq 0) 'Default-No confirmation cancels before snapshot or mutation'
 Set-Item Function:Set-PcNpsAuditPolicy $originalSetter
 # Structured NPS evidence distinguishes a RADIUS client from an end-user device.
 function Get-PcEventRecords {
  param($LogName,$Hours,$Ids,$Provider,$Limit)
  $script:EventRequest=[pscustomobject]@{Log=$LogName;Ids=$Ids;Provider=$Provider;Limit=$Limit}
  [pscustomobject]@{Id=6273;RecordId=42;Time=[datetime]::UtcNow;Message='Localized denial reason';Xml='<Event><EventData><Data Name="SubjectUserName">alice</Data><Data Name="SubjectDomainName">CONTOSO</Data><Data Name="ClientIPAddress">192.0.2.10</Data><Data Name="CallingStationID">AA-BB-CC-DD-EE-FF</Data><Data Name="ReasonCode">16</Data><Data Name="Reason">Fixture reason</Data><Data Name="NetworkPolicyName">VPN policy</Data></EventData></Event>'}
 }
 $events=Get-PcNpsAuditEvents
 Assert ($events.Records[0].Decision -eq 'Denied' -and $events.Records[0].ReasonCode -eq '16' -and $events.Records[0].User -eq 'CONTOSO\alice') 'NPS access decision keeps reason and account context'
 Assert ($events.Records[0].RadiusClient -eq '192.0.2.10' -and $events.Records[0].CallingStation -eq 'AA-BB-CC-DD-EE-FF') 'RADIUS client and calling station remain separate fields'
 Assert ($script:EventRequest.Log -eq 'Security' -and ($script:EventRequest.Ids -join ',') -eq '6272,6273,6274') 'Event queries target only NPS Security decisions'
 $blocked=$false;try{Read-PcNpsEventFields '<!DOCTYPE Event [<!ENTITY x SYSTEM "file:///not-read">]><Event>&x;</Event>'}catch{$blocked=$true};Assert $blocked 'Event XML external entities rejected'
 $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'));$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Nps-Audit.ps1'))
 $embedded=[regex]::Match($source,'(?s)# BEGIN NPS AUDIT\r?\n(.*?)\r?\n# END NPS AUDIT').Groups[1].Value
 Assert (($embedded -replace '\r\n',"`n").TrimEnd() -ceq ($module -replace '\r\n',"`n").TrimEnd()) 'Embedded NPS module matches source'
 Assert ((Get-FileHash (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1')).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../win/index.html')).Hash) 'Published endpoint matches toolkit'
 Write-Output 'NPS audit tests passed; all native audit queries/changes and event reads are mocked.'

}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
