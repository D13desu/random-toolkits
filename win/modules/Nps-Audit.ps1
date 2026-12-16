# System NPS audit subcategory only; no category-wide backup/restore or NPS accounting changes.
function Get-PcNpsAuditGuid { '{0CCE9243-69AE-11D9-BED3-505054503030}' }
function Get-PcNpsAuditExecutable {
 $system=if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){'Sysnative'}else{'System32'}
 $path=Join-Path $env:windir ($system+'\auditpol.exe')
 if(-not [IO.File]::Exists($path)){throw 'Built-in auditpol.exe was not found.'}
 $path
}
function Invoke-PcNpsAuditPol {
 param([ValidateSet('Get','Set')][string]$Operation,[ValidateRange(0,3)][int]$Value=0)
 $subcategory='/subcategory:'+(Get-PcNpsAuditGuid)
 $arguments=if($Operation -eq 'Get'){@('/get',$subcategory,'/r')}else{@('/set',$subcategory,('/success:'+$(if($Value -band 1){'enable'}else{'disable'})),('/failure:'+$(if($Value -band 2){'enable'}else{'disable'})))}
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=Get-PcNpsAuditExecutable;$info.Arguments=$arguments -join ' ';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 try{$info.StandardOutputEncoding=[Console]::OutputEncoding;$info.StandardErrorEncoding=[Console]::OutputEncoding}catch{}
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit(20000)){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{};throw 'auditpol timed out. Policy state may be uncertain; query it again before taking further action.'}
  [pscustomobject]@{ExitCode=$process.ExitCode;Arguments=$arguments;Output=($stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()).Trim()}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Get-PcNpsAuditFlags {
 if(-not ('D0xd.NpsAuditNative' -as [type])){
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace D0xd {
 public static class NpsAuditNative {
  [StructLayout(LayoutKind.Sequential)] struct Policy { public Guid Subcategory; public uint Flags; public Guid Category; }
  [DllImport("advapi32.dll", SetLastError=true)] [return:MarshalAs(UnmanagedType.U1)]
  static extern bool AuditQuerySystemPolicy(ref Guid subcategory, uint count, out IntPtr policy);
  [DllImport("advapi32.dll")] static extern void AuditFree(IntPtr buffer);
  public static int Query(Guid subcategory) {
   IntPtr buffer;
   if(!AuditQuerySystemPolicy(ref subcategory, 1, out buffer)) throw new Win32Exception(Marshal.GetLastWin32Error());
   try {
    Policy value=(Policy)Marshal.PtrToStructure(buffer, typeof(Policy));
    if(value.Subcategory!=subcategory) throw new InvalidOperationException("Unexpected audit subcategory returned.");
    // POLICY_AUDIT_EVENT_NONE is 4; 0 also has no enabled flags. Reject undefined combinations.
    if(value.Flags>4) throw new InvalidOperationException("Unexpected native audit flags.");
    return value.Flags==4 ? 0 : (int)value.Flags;
   } finally { AuditFree(buffer); }
  }
 }
}
'@
 }
 [D0xd.NpsAuditNative]::Query([guid](Get-PcNpsAuditGuid))
}
function ConvertFrom-PcNpsAuditReport([string]$Text,[int]$Flags=-1) {
 if($Flags -notin @(0,1,2,3)){throw 'Exact native NPS audit flags are required.'}
 # /get /r has six CSV columns with translated labels, not numeric flags.
 # Use its fixed GUID for identity/name and AuditQuerySystemPolicy for exact flags.
 $clean=$Text.Replace([string][char]0,'').Trim([char[]]@([char]0xFEFF,[char]0xFFFD,[char]32,[char]13,[char]10))
 $rows=@($clean|ConvertFrom-Csv -ErrorAction Stop);$matching=New-Object 'Collections.Generic.List[object]';$wanted=[guid](Get-PcNpsAuditGuid)
 foreach($row in $rows){
  $values=@($row.PSObject.Properties|ForEach-Object {[string]$_.Value});$hasGuid=$false
  foreach($cell in $values){$id=[guid]::Empty;if([guid]::TryParse($cell.Trim(),[ref]$id) -and $id -eq $wanted){$hasGuid=$true;break}}
  if(-not $hasGuid){continue}
  if($values.Count -ne 6 -or $values[3].Trim() -ne (Get-PcNpsAuditGuid)){throw 'Unexpected auditpol report format; no audit setting will be guessed.'}
  $number=$Flags
  $matching.Add([pscustomobject]@{Guid=(Get-PcNpsAuditGuid);Value=$number;Success=([bool]($number -band 1));Failure=([bool]($number -band 2));NativeName=$values[2];QueriedUtc=[datetime]::UtcNow.ToString('o')})
 }
 if($matching.Count -ne 1){throw 'Expected exactly one NPS system-policy row; query was unavailable or ambiguous.'}
 $matching[0]
}
function Get-PcNpsAuditPolicy {
 $result=Invoke-PcNpsAuditPol Get
 if($result.ExitCode -ne 0){throw ('auditpol query failed ('+$result.ExitCode+'): '+$result.Output)}
 $flags=Get-PcNpsAuditFlags
 $policy=ConvertFrom-PcNpsAuditReport $result.Output $flags
 $policy|Add-Member NoteProperty NativeOutput $result.Output
 $policy
}
function Get-PcNpsMachineIdentity {
 $guid=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid -ErrorAction Stop).MachineGuid
 if([string]::IsNullOrWhiteSpace($guid)){throw 'Machine identity unavailable; no policy change will be made.'}
 [pscustomobject]@{Computer=[Environment]::MachineName;MachineGuid=$guid}
}
function Test-PcNpsAuditDirectory([string]$Path) {
 if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.IndexOfAny([char[]]@([char]13,[char]10,[char]0,[char]34)) -ge 0){throw 'Audit snapshots require a local absolute directory.'}
 $full=[IO.Path]::GetFullPath($Path);$node=[IO.DirectoryInfo]::new($full)
 while($node){if([IO.File]::Exists($node.FullName)){throw 'Snapshot directory or ancestor is a file.'};if($node.Exists -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Snapshot directories and ancestors must not be reparse points.'};$node=$node.Parent}
 $full
}
function Get-PcNpsAuditDirectory { Test-PcNpsAuditDirectory (Join-Path $env:LOCALAPPDATA 'Random-Toolkits\win\audit-policy\nps') }
function Write-PcNpsAuditRecord($Record,[string]$Path) {
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes(($Record|ConvertTo-Json -Depth 10))
 $file=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
 try{$file.Write($bytes,0,$bytes.Length);$file.Flush($true)}finally{$file.Dispose()}
}
function Read-PcNpsAuditSnapshot([string]$Path) {
 $full=[IO.Path]::GetFullPath($Path);$null=Test-PcNpsAuditDirectory ([IO.Path]::GetDirectoryName($full));$item=Get-Item -LiteralPath $full -ErrorAction Stop
 if($item.PSIsContainer -or $item.Length -gt 65536 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a regular NPS snapshot up to 64 KiB.'}
 $saved=[IO.File]::ReadAllText($full)|ConvertFrom-Json -ErrorAction Stop;$identity=Get-PcNpsMachineIdentity
 if($saved.SchemaVersion -ne 1 -or $saved.Kind -ne 'NpsAuditBefore' -or $saved.SubcategoryGuid -ne (Get-PcNpsAuditGuid) -or $saved.Machine.Computer -ne $identity.Computer -or $saved.Machine.MachineGuid -ne $identity.MachineGuid){throw 'Snapshot does not belong to this machine and NPS audit subcategory.'}
 if(($saved.Before.Value -isnot [int] -and $saved.Before.Value -isnot [long]) -or $saved.Before.Value -notin @(0,1,2,3) -or $saved.Before.Success -isnot [bool] -or $saved.Before.Failure -isnot [bool] -or [int]$saved.Before.Value -ne ([int]$saved.Before.Success+2*[int]$saved.Before.Failure)){throw 'Snapshot contains inconsistent success/failure flags.'}
 [pscustomobject]@{Path=$full;Record=$saved;Value=[int]$saved.Before.Value}
}
function Enter-PcNpsAuditLock {
 $mutex=[Threading.Mutex]::new($false,'Global\d0xd-Nps-Audit-Policy')
 try{try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Another toolkit NPS audit change is active.'};$mutex}catch{$mutex.Dispose();throw}
}
function Exit-PcNpsAuditLock($Mutex){if($Mutex){try{$Mutex.ReleaseMutex()}finally{$Mutex.Dispose()}}}
function Set-PcNpsAuditPolicy {
 param([ValidateRange(0,3)][int]$Value,[ValidateRange(0,3)][int]$ExpectedValue,[string]$RestorePath='',[switch]$Confirmed)
 if(-not $Confirmed){throw 'NPS audit changes require explicit confirmation.'}
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
 $mutex=Enter-PcNpsAuditLock
 try{
  if($RestorePath){$saved=Read-PcNpsAuditSnapshot $RestorePath;if($saved.Value -ne $Value){throw 'Restore target changed after preview; reopen the snapshot.'}}
  $before=Get-PcNpsAuditPolicy
  if($before.Value -ne $ExpectedValue){throw 'NPS audit settings changed after preview. Review the current policy before applying.'}
  if($before.Value -eq $Value){return [pscustomobject]@{Status='Unchanged';Before=$before;Desired=$Value;After=$before;Snapshot='';ResultFile='';Detail='Requested success/failure settings already apply.'}}
  $identity=Get-PcNpsMachineIdentity;$directory=Get-PcNpsAuditDirectory;$null=New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop
  $id='nps-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N');$path=Join-Path $directory ($id+'.before.json');$resultFile=Join-Path $directory ($id+'.result.json')
  $record=[pscustomobject]@{SchemaVersion=1;Kind='NpsAuditBefore';SubcategoryGuid=(Get-PcNpsAuditGuid);Machine=$identity;CapturedUtc=[datetime]::UtcNow.ToString('o');Before=[pscustomobject]@{Value=$before.Value;Success=$before.Success;Failure=$before.Failure};Desired=$Value;RestoredFrom=$RestorePath}
  # A durable, non-overwriting snapshot is a prerequisite for the native write.
  Write-PcNpsAuditRecord $record $path
  $native=$null;$after=$null;$errorText='';$status='Verification failed'
  try{$native=Invoke-PcNpsAuditPol Set $Value}catch{$errorText=$_.Exception.Message}
  try{$after=Get-PcNpsAuditPolicy}catch{$errorText+=' Read-back failed: '+$_.Exception.Message}
  if($null -eq $native -or $native.ExitCode -ne 0){$status='Native change failed';if($native){$errorText+=' auditpol exit '+$native.ExitCode+': '+$native.Output}}
  elseif($null -eq $after){$status='Verification failed'}
  elseif($after.Value -ne $Value){$status='Verification mismatch';$errorText+=' Read-back differs from the requested state. Policy/GPO or another operator may have overridden it.'}
  else{$status='Verified'}
  $result=[pscustomobject]@{Status=$status;Before=$before;Desired=$Value;After=$after;Snapshot=$path;ResultFile=$resultFile;Native=$native;FinishedUtc=[datetime]::UtcNow.ToString('o');Detail=($errorText+' Current system policy only; GPO or other policy tools may later override it. No unrelated policy was restored or changed by this command.')}
  try{Write-PcNpsAuditRecord $result $resultFile}catch{Write-Warning ('Result record could not be saved: '+$_.Exception.Message+' | Before snapshot remains at '+$path)}
  $result
 }finally{Exit-PcNpsAuditLock $mutex}
}
function Get-PcNpsAuditContext {
 $role='NPS service not detected';try{$service=Get-Service IAS -ErrorAction Stop;$role='NPS service: '+$service.Status}catch{$role+=' / unavailable: '+$_.Exception.Message}
 $legacy='Unknown';try{$value=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name SCENoApplyLegacyAuditPolicy -ErrorAction Stop;$legacy=if($value.SCENoApplyLegacyAuditPolicy -eq 1){'Advanced subcategory override enabled'}else{'Legacy category policy may override subcategories'}}catch{$legacy='Legacy override not determined; category policy/GPO may override subcategories'}
 [pscustomobject]@{Role=$role;PolicyContext=$legacy;Note='These controls affect system NPS events in the Windows Security log, not NPS text-file/SQL accounting. No service is started and no GPO/legacy override or accounting setting is changed.'}
}
function Read-PcNpsEventFields([string]$Xml) {
 if($Xml.Length -gt 1MB){throw 'Event XML exceeds 1 MiB.'}
 $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=1MB
 $source=[IO.StringReader]::new($Xml);$reader=$null
 try{$reader=[Xml.XmlReader]::Create($source,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader);$data=[ordered]@{};$index=0
  foreach($node in $doc.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"]')){$index++;$name=$node.GetAttribute('Name');if(-not $name){$name='Data'+$index};if($data.Contains($name)){$name+='_'+$index};$data[$name]=$node.InnerText}
  [pscustomobject]$data
 }finally{if($reader){$reader.Dispose()};$source.Dispose()}
}
function Get-PcNpsAuditEvents {
 param([ValidateRange(1,168)][int]$Hours=24,[ValidateRange(1,1000)][int]$Limit=200)
 $events=@(Get-PcEventRecords -LogName Security -Hours $Hours -Ids @(6272,6273,6274) -Provider 'Microsoft-Windows-Security-Auditing' -Limit $Limit)
 $records=@(foreach($event in $events){
  $fields=$null;$parseError='';try{$fields=Read-PcNpsEventFields $event.Xml}catch{$parseError=$_.Exception.Message}
  $decision=switch($event.Id){6272{'Granted'} 6273{'Denied'} 6274{'Discarded'} default{'Other'}}
  $user=[string]$fields.SubjectUserName;if($fields.SubjectDomainName -and $user -and $user -notmatch '\\'){$user=$fields.SubjectDomainName+'\'+$user}
  [pscustomobject]@{Id=$event.Id;Decision=$decision;User=$user;RadiusClient=[string]$fields.ClientIPAddress;CallingStation=[string]$fields.CallingStationID;ReasonCode=[string]$fields.ReasonCode;Reason=[string]$fields.Reason;NetworkPolicy=[string]$fields.NetworkPolicyName;Fields=$fields;Source=$event;ParseError=$parseError}
 })
 [pscustomobject]@{Records=$records;Hours=$Hours;Limit=$Limit;Capped=($events.Count -ge $Limit);Note='Security events 6272-6274 only; current account permissions, audit settings, retention/deletion and the candidate cap can hide events. Empty results do not prove that no requests failed. RADIUS client is the NAS/AP/server, not necessarily the end-user device. Calling station identifiers are preserved without inferring an IP address. Audit changes do not recover past events.'}
}
function Show-PcNpsAuditEvents {
 $snapshot=Get-PcNpsAuditEvents;$state=@{}
 while($true){
  $rows=@(foreach($record in $snapshot.Records){[pscustomobject]@{Id=([string]$record.Source.RecordId);Label=($record.Source.Time+' | '+$record.Decision+' | '+$record.User);Detail=('RADIUS client: '+$record.RadiusClient+' | Reason '+$record.ReasonCode+' '+$record.Reason+' | '+$record.NetworkPolicy);Record=$record}})
  $choice=Show-PcMenu -Title 'NPS Security events (6272 / 6273 / 6274)' -Items $rows -State $state -Filterable -HeaderLines @(('Last '+$snapshot.Hours+' hours | Candidates: '+$snapshot.Limit+' | Cap reached: '+$snapshot.Capped),'C: coverage/limits | R: refresh. Granted/denied/discarded are Windows decisions, not a diagnosis of the cause.') -Commands @{C='Coverage';R='Refresh'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 12|Out-Host;Wait-PcMenuReturn;continue}
  switch($choice.Command){'C'{Write-Host $snapshot.Note;Wait-PcMenuReturn} 'R'{$snapshot=Get-PcNpsAuditEvents}}
 }
}
function Start-PcNpsAuditChange([ValidateRange(0,3)][int]$Value,[string]$RestorePath='') {
 if($RestorePath){$saved=Read-PcNpsAuditSnapshot $RestorePath;$Value=$saved.Value}
 $before=Get-PcNpsAuditPolicy
 Write-Host ('NPS system audit policy | success '+$before.Success+' -> '+[bool]($Value -band 1)+' | failure '+$before.Failure+' -> '+[bool]($Value -band 2)) -ForegroundColor Cyan
 Write-Host ('Subcategory GUID: '+(Get-PcNpsAuditGuid));if($RestorePath){Write-Host ('Restore source: '+$RestorePath)}
 Write-Host 'Only this machine NPS success/failure flags change. A before snapshot is required; domain GPO can override local settings.'
 if(($before.Value -band 1) -and -not ($Value -band 1)){Write-Warning 'Successful NPS access events will no longer be audited by this system subcategory.'}
 if(($before.Value -band 2) -and -not ($Value -band 2)){Write-Warning 'Failed NPS access events will no longer be audited by this system subcategory.'}
 if((Read-Host 'Apply this NPS audit change? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 $result=Set-PcNpsAuditPolicy -Value $Value -ExpectedValue $before.Value -RestorePath $RestorePath -Confirmed
 $result|Select-Object Status,Desired,Snapshot,ResultFile,Detail|Format-List|Out-Host
 if($result.After){Write-Host ('Read-back: success '+$result.After.Success+' | failure '+$result.After.Failure)}
}
function Start-PcNpsAuditMenu {
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
 $state=@{}
 while($true){
  $summary='NPS audit state unavailable';try{$policy=Get-PcNpsAuditPolicy;$summary='NPS system auditing | Success: '+$policy.Success+' | Failure: '+$policy.Failure}catch{$summary+=': '+$_.Exception.Message}
  $context=Get-PcNpsAuditContext
  $choice=Read-PcCategoryMenu -Title 'Windows > Security > Audit policy > NPS' -State $state -Description @($summary,$context.Role,$context.PolicyContext,'Security audit events only; NPS text/SQL accounting is separate. GPO can override local settings.') -Items @(
   (New-PcMenuItem '1' 'Show NPS policy and context'),(New-PcMenuItem '2' 'Enable success and failure auditing' 'Change'),(New-PcMenuItem '3' 'Enable failures only' 'Change'),(New-PcMenuItem '4' 'Disable NPS success and failure auditing' 'Change'),(New-PcMenuItem '5' 'Restore saved NPS settings' 'Change'),(New-PcMenuItem '6' 'Browse recent NPS access decisions'),(New-PcMenuItem '7' 'View all current system audit policy (read only)')
  )
  if($choice -eq 'B'){return}
  try{
   switch($choice){
    '1'{Get-PcNpsAuditPolicy|Format-List|Out-Host;$context|Format-List|Out-Host}
    '2'{Start-PcNpsAuditChange -Value 3}
    '3'{Start-PcNpsAuditChange -Value 2}
    '4'{Start-PcNpsAuditChange -Value 0}
    '5'{
     $directory=Get-PcNpsAuditDirectory;$files=@();if(Test-Path -LiteralPath $directory){$files=@(Get-ChildItem -LiteralPath $directory -Filter 'nps-*.before.json' -File -ErrorAction Stop|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 100)}
     $rows=@(foreach($file in $files){[pscustomobject]@{Id=$file.FullName;Label=$file.Name;Detail=$file.LastWriteTimeUtc.ToString('o');Record=$file}})
     $selected=Show-PcMenu -Title 'Restore NPS success/failure settings' -Items $rows -State @{} -Filterable -HeaderLines @('Up to 100 newest local before snapshots. Only this machine and the NPS subcategory are accepted.')
     if($selected.Action -eq 'Select'){Start-PcNpsAuditChange -RestorePath $selected.Item.Record.FullName}
    }
    '6'{Show-PcNpsAuditEvents;continue}
    '7'{Get-PcAuditPolicy|Format-List|Out-Host}
   }
   Wait-PcMenuReturn
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
