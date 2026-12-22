# Local manifest validation and bounded JSON-array inspection; no API requests here.
function Get-S1FileDigest([string]$Path) {
 $file=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
 try{[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($file))}finally{$file.Dispose()}
}
function Get-S1PlanFingerprint([string]$Origin,$Plan) {
 $value=[ordered]@{Console=(ConvertTo-S1Origin $Origin);Query=[string]$Plan.Query;StartMs=[string]$Plan.StartMs;EndMs=[string]$Plan.EndMs;AccountIds=@($Plan.AccountIds);DeviceUuids=@($Plan.DeviceUuids);Schema=[string]$Plan.Schema;Limit=[int]$Plan.Limit}
 [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($value|ConvertTo-Json -Depth 5 -Compress))))
}
function Get-S1PartName([string]$Root,[int]$Number) {
 if(-not $Root -or $Root -in @('.','..') -or $Root -match '[\\/\x00-\x1f\x7f]' -or [IO.Path]::GetFileName($Root) -cne $Root){throw 'Invalid collection filename.'}
 if($Number -eq 1){return $Root}
 [IO.Path]::GetFileNameWithoutExtension($Root)+'.part'+$Number.ToString('D3')+'.json'
}
function Read-S1LocalManifest([string]$Path) {
 $info=[IO.FileInfo]::new($Path)
 if(-not $info.Exists -or $info.Length -gt 2MB){throw 'Manifest missing or larger than the 2 MiB metadata limit.'}
 $m=[IO.File]::ReadAllText($info.FullName)|ConvertFrom-Json -Depth 48 -ErrorAction Stop
 if($m.Type -cne 'SentinelOneRawEventExport' -or $m.SchemaVersion -notin @(1,2)){throw 'Unsupported raw-export manifest.'}
 $m
}
function ConvertTo-S1ResumePlan($Saved) {
 if($Saved.Mode -cne 'LOG' -or $Saved.ExportKind -cne 'StreamingRawJSON' -or $Saved.Schema -notin @('AllData','EDR')){throw 'Manifest is not a supported raw LOG plan.'}
 $uuids=@($Saved.DeviceUuids);$accounts=@($Saved.AccountIds)
 if($uuids.Count -lt 1 -or $uuids.Count -gt 20 -or $accounts.Count -lt 1 -or $accounts.Count -gt $uuids.Count){throw 'Invalid saved device/account scope.'}
 foreach($id in $uuids){if($id -isnot [string] -or $id -notmatch '\A[A-Za-z0-9._:-]{1,256}\z'){throw 'Invalid saved device UUID.'}}
 foreach($id in $accounts){if($id -isnot [string] -or $id -notmatch '\A\d{1,32}\z'){throw 'Invalid saved account ID.'}}
 $scope='('+((@($uuids|ForEach-Object {'agent.uuid = "'+$_+'"'})) -join ' OR ')+')'
 $query=[string]$Saved.Query;$expression=''
 if($query -cne $scope){
  $suffix=' AND '+$scope
  if(-not $query.EndsWith($suffix,[StringComparison]::Ordinal)){throw 'Saved query does not match the saved UUID restriction.'}
  $leading=$query.Substring(0,$query.Length-$suffix.Length)
  if(-not $leading.StartsWith('(') -or -not $leading.EndsWith(')')){throw 'Invalid saved filter structure.'}
  $expression=$leading.Substring(1,$leading.Length-2)
 }
 $start=if($Saved.StartUtc -is [DateTimeOffset]){$Saved.StartUtc}elseif($Saved.StartUtc -is [datetime]){[DateTimeOffset]::new($Saved.StartUtc)}else{[DateTimeOffset]::Parse([string]$Saved.StartUtc,[Globalization.CultureInfo]::InvariantCulture)}
 $end=if($Saved.EndUtc -is [DateTimeOffset]){$Saved.EndUtc}elseif($Saved.EndUtc -is [datetime]){[DateTimeOffset]::new($Saved.EndUtc)}else{[DateTimeOffset]::Parse([string]$Saved.EndUtc,[Globalization.CultureInfo]::InvariantCulture)}
 if($start.ToUnixTimeMilliseconds().ToString() -cne [string]$Saved.StartMs -or $end.ToUnixTimeMilliseconds().ToString() -cne [string]$Saved.EndMs){throw 'Saved UTC and millisecond time bounds disagree.'}
 $devices=@(for($i=0;$i -lt $uuids.Count;$i++){[pscustomobject]@{uuid=$uuids[$i];accountId=$accounts[$i%$accounts.Count];computerName=$uuids[$i]}})
 $plan=New-S1BulkPlan $devices $start $end $expression $Saved.Schema ([int]$Saved.Limit)
 if($plan.Query -cne $query -or ($plan.AccountIds -join ',') -cne ($accounts -join ',') -or ($plan.DeviceUuids -join ',') -cne ($uuids -join ',')){throw 'Saved plan could not be reconstructed exactly.'}
 $plan
}
function Initialize-S1ExportScanner {
 if('S1ExportScanner' -as [type]){return}
 Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text.Json;
using System.Globalization;
using System.Collections.Generic;
using System.Security.Cryptography;
public sealed class S1ExportScanner : IDisposable {
 readonly FileStream file; readonly byte[] buffer=new byte[65536]; int index,length;
 readonly IncrementalHash hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
 readonly Queue<string> tail=new Queue<string>(); readonly HashSet<string> recent=new HashSet<string>(StringComparer.Ordinal);
 readonly long start,end; bool first=true,done; long? last;
 public long Count {get;private set;} public string LastCursor {get;private set;}
 public string LastTimestampNs {get {return last.HasValue?last.Value.ToString(CultureInfo.InvariantCulture):null;}}
 public string NewestTimestampNs {get;private set;} public string Digest {get;private set;}
 public long Bytes {get {return file.Length;}} public string[] Tail {get {return tail.ToArray();}}
 public S1ExportScanner(string path,long from,long to) {file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);start=from;end=to;try{if(White()!=91)throw new InvalidDataException("Export must be a JSON array.");}catch{file.Dispose();hash.Dispose();throw;}}
 int Byte() {if(index==length){length=file.Read(buffer,0,buffer.Length);index=0;if(length==0)return -1;hash.AppendData(buffer,0,length);}return buffer[index++];}
 int White() {int b;do{b=Byte();}while(b==32||b==9||b==10||b==13);return b;}
 void Finish() {if(White()!=-1)throw new InvalidDataException("Trailing data after JSON array.");done=true;Digest=Convert.ToHexString(hash.GetHashAndReset());}
 public bool ReadBatch(int maximum) {
  for(int n=0;n<maximum&&!done;n++){
   int b=White();if(first&&b==93){Finish();break;}if(b!=123)throw new InvalidDataException("Expected event object; unfinished/trailing-comma JSON is not resumable.");
   using(var record=new MemoryStream()){
    record.WriteByte((byte)b);int depth=1;bool quoted=false,escaped=false;
    while(depth>0){b=Byte();if(b<0)throw new InvalidDataException("Unfinished event JSON.");record.WriteByte((byte)b);if(record.Length>8388608)throw new InvalidDataException("Event exceeds the 8 MiB validation limit.");
     if(quoted){if(escaped)escaped=false;else if(b==92)escaped=true;else if(b==34)quoted=false;}
     else {if(b==34)quoted=true;else if(b==123||b==91)depth++;else if(b==125||b==93)depth--;if(depth>64)throw new InvalidDataException("Event nesting exceeds validation limit.");}
    }
    using(var doc=JsonDocument.Parse(record.ToArray(),new JsonDocumentOptions{MaxDepth=64})){
     JsonElement c,t;var root=doc.RootElement;
     if(!root.TryGetProperty("cursor",out c)||c.ValueKind!=JsonValueKind.String||!root.TryGetProperty("timestamp",out t))throw new InvalidDataException("Event lacks cursor/timestamp.");
     var cursor=c.GetString();if(string.IsNullOrEmpty(cursor)||cursor.Length>8192)throw new InvalidDataException("Invalid event cursor.");foreach(char ch in cursor)if(ch<32||ch==127)throw new InvalidDataException("Invalid event cursor.");
     long stamp;if(!long.TryParse(t.ValueKind==JsonValueKind.String?t.GetString():t.GetRawText(),NumberStyles.Integer,CultureInfo.InvariantCulture,out stamp)||stamp<start||stamp>end||(last.HasValue&&stamp>last.Value))throw new InvalidDataException("Event timestamps exceed the fixed range or newest-first order.");
     if(!recent.Add(cursor))throw new InvalidDataException("Repeated event cursor in checkpoint tail.");tail.Enqueue(cursor);if(tail.Count>5000)recent.Remove(tail.Dequeue());
     if(Count==0)NewestTimestampNs=stamp.ToString(CultureInfo.InvariantCulture);Count++;LastCursor=cursor;last=stamp;
    }
   }
   first=false;b=White();if(b==93)Finish();else if(b!=44)throw new InvalidDataException("Invalid event-array separator.");
  }
  return !done;
 }
 public void Dispose(){file.Dispose();hash.Dispose();}
}
'@
}
function Read-S1ResumeContext {
 param([string]$ManifestPath,[switch]$AllowLegacy)
 $path=[IO.Path]::GetFullPath($ManifestPath)
 if(-not $path.EndsWith('.manifest.json',[StringComparison]::OrdinalIgnoreCase)){throw 'Choose the export .manifest.json file.'}
 $dir=[IO.Path]::GetDirectoryName($path);$m=Read-S1LocalManifest $path
 if($m.CursorExhausted -eq $true){throw 'This collection already reached cursor exhaustion; there is nothing to resume.'}
 if($m.JsonClosed -ne $true -or $m.State -notin @('CANCELLED','PARTIAL','IN_PROGRESS')){throw 'Only closed, incomplete exports can be resumed. Unfinished/process-killed files require a new export.'}
 $origin=ConvertTo-S1Origin ([string]$m.Console);$plan=ConvertTo-S1ResumePlan $m.Query;$fingerprint=Get-S1PlanFingerprint $origin $plan
 $dataName=[IO.Path]::GetFileName($path).Substring(0,[IO.Path]::GetFileName($path).Length-14)
 $legacy=($m.SchemaVersion -eq 1)
 if($legacy -and -not $AllowLegacy){throw 'Legacy manifest has no baseline checksum. Explicit legacy acceptance is required.'}
 $number=if($legacy){1}else{[int]$m.PartNumber};$root=if($legacy){$dataName}else{[string]$m.RootDataFile}
 if($number -lt 1 -or $number -ge 1000 -or (Get-S1PartName $root $number) -cne $dataName){throw 'Part filename/number does not match the collection.'}
 $id=if($legacy){Get-S1FileDigest $path}else{[string]$m.CollectionId}
 if($id -notmatch '\A[A-Fa-f0-9]{32,64}\z'){throw 'Invalid collection identity.'}
 if(-not $legacy -and $m.Resume.PlanFingerprint -cne $fingerprint){throw 'Saved query/scope fingerprint has changed.'}
 if(-not $legacy -and $m.Resume.Eligible -ne $true){throw 'This manifest has no eligible verified resume checkpoint.'}
 $refs=@(if(-not $legacy){@($m.Parts|Where-Object {[int]$_.Number -lt $number})})
 if($refs.Count -ne $number-1){throw 'Collection part list is incomplete.'}
 $refs+=@([pscustomobject]@{Number=$number;DataFile=$dataName;ManifestFile=[IO.Path]::GetFileName($path);ManifestSha256=(Get-S1FileDigest $path)})
 Initialize-S1ExportScanner
 $verified=[Collections.Generic.List[object]]::new();$sources=[Collections.Generic.List[object]]::new();$total=0L;$lastCursor='';$lastNs=$null;$tail=@();$order='Ascending';$estimated=$null;$sequence=0
 foreach($ref in $refs){
  $sequence++
  if([int]$ref.Number -ne $sequence -or [string]$ref.DataFile -cne (Get-S1PartName $root $sequence) -or [string]$ref.ManifestFile -cne ([string]$ref.DataFile+'.manifest.json')){throw 'Invalid collection part sequence/path.'}
  $mp=Join-Path $dir $ref.ManifestFile;$dp=Join-Path $dir $ref.DataFile
  $mh=Get-S1FileDigest $mp
  if($ref.ManifestSha256 -isnot [string] -or $ref.ManifestSha256 -notmatch '\A[A-F0-9]{64}\z' -or $mh -cne $ref.ManifestSha256){throw 'A manifest checksum is missing or has changed.'}
  $part=Read-S1LocalManifest $mp;$partPlan=ConvertTo-S1ResumePlan $part.Query
  if((Get-S1PlanFingerprint (ConvertTo-S1Origin ([string]$part.Console)) $partPlan) -cne $fingerprint -or $part.JsonClosed -ne $true){throw 'Part scope/time/console or closure evidence differs.'}
  if($part.SchemaVersion -eq 1){$legacy=$true;if(-not $AllowLegacy){throw 'Collection includes a legacy part without a baseline checksum; explicit acceptance required.'};if($part.RangeVerified -ne $true){throw 'Legacy range evidence is unverified.'}}
  elseif($part.CollectionId -cne $id -or [int]$part.PartNumber -ne $sequence -or $part.Resume.PlanFingerprint -cne $fingerprint -or $part.Resume.PrefixRangeVerified -ne $true){throw 'Part collection/checkpoint evidence differs.'}
  $scan=[S1ExportScanner]::new($dp,([long]([decimal]$plan.StartMs*1000000)),([long]([decimal]$plan.EndMs*1000000)))
  try{
   while($scan.ReadBatch(256)){}
   if($scan.Count -ne [long]$part.ExportedEvents){throw 'Data event count differs from the manifest.'}
   if($lastNs -and $scan.NewestTimestampNs -and [long]$scan.NewestTimestampNs -gt [long]$lastNs){throw 'Parts move forward across a continuation boundary.'}
   if($part.SchemaVersion -eq 2 -and ($scan.Digest -cne [string]$part.Resume.DataSha256 -or $scan.Bytes -ne [long]$part.Resume.DataBytes)){throw 'Export data checksum/length has changed.'}
   if($sequence -lt $number -and ($ref.DataSha256 -cne $scan.Digest -or [long]$ref.DataBytes -ne $scan.Bytes -or [long]$ref.Events -ne $scan.Count)){throw 'Shared part metadata differs from the verified file.'}
   if($scan.Count){$lastCursor=$scan.LastCursor;$lastNs=$scan.LastTimestampNs;$tail=@(@($tail)+@($scan.Tail)|Select-Object -Last 5000)}
   if($part.SchemaVersion -eq 2 -and ($part.Resume.Cursor -cne $lastCursor -or [string]$part.Resume.TimestampNs -cne [string]$lastNs -or [long]$part.Resume.TotalEvents -ne $total+$scan.Count)){throw 'Saved cursor/count does not match the committed data.'}
   if($sequence -eq 1){$estimated=$part.EstimatedMatchCount}
   if($part.SchemaVersion -eq 2 -and $part.Resume.Order -in @('Ascending','Descending')){$order=$part.Resume.Order}elseif($part.LastPageOrdering.TieOrder -in @('Ascending','Descending')){$order=$part.LastPageOrdering.TieOrder}
   $total+=$scan.Count
   $verified.Add([pscustomobject]@{Number=$sequence;DataFile=[string]$ref.DataFile;ManifestFile=[string]$ref.ManifestFile;ManifestSha256=$mh;DataSha256=$scan.Digest;DataBytes=$scan.Bytes;Events=$scan.Count})
   $sources.Add([pscustomobject]@{Path=$mp;Sha256=$mh});$sources.Add([pscustomobject]@{Path=$dp;Sha256=$scan.Digest})
  }finally{$scan.Dispose()}
 }
 if(-not $lastCursor){throw 'No committed event cursor exists; start a new export.'}
 $next=Join-Path $dir (Get-S1PartName $root ($number+1))
 if([IO.File]::Exists($next) -or [IO.File]::Exists($next+'.manifest.json')){throw 'The next part already exists. Select its latest manifest; existing files will not be overwritten.'}
 [pscustomobject]@{Origin=$origin;Plan=$plan;Fingerprint=$fingerprint;CollectionId=$id;RootDataFile=$root;PartNumber=($number+1);Parts=$verified.ToArray();Sources=$sources.ToArray();TotalEvents=$total;Cursor=$lastCursor;TimestampNs=$lastNs;PreviousCursors=$tail;Order=$order;EstimatedTotal=$estimated;Legacy=$legacy;Path=$next}
}
function Start-S1ResumeExport($Session) {
 $newSession=$false;$handedBack=$false
 try{
  $path=(Read-Host 'Export manifest filename (.manifest.json); B back').Trim()
  if($path -match '^(?i:b|q)$'){$handedBack=$true;return $Session}
  Write-Host 'Validating manifest, data files, counts and checksums; no API query is submitted yet.' -ForegroundColor Cyan
  $header=Read-S1LocalManifest ([IO.Path]::GetFullPath($path));$allowLegacy=($header.SchemaVersion -eq 1 -or $header.Resume.LegacyBaseline -eq $true)
  if($allowLegacy){Write-Warning 'Legacy data has no original checksum. Structure/count/cursor can be verified now, but earlier changes cannot be ruled out.';if((Read-Host 'Accept legacy integrity uncertainty? [y/N]') -notmatch '^(?i:y|yes)$'){$handedBack=$true;return $Session}}
  $resume=Read-S1ResumeContext $path -AllowLegacy:$allowLegacy
  Write-Host ('Saved console: '+$resume.Origin+' | verified prior events: '+$resume.TotalEvents+' | next part: '+$resume.Path)
  if(-not $Session -or -not $Session.Connected){Write-Host 'Connect by entering the console origin independently; it must match the saved console.';$Session=Connect-S1Console;$newSession=$true}
  if(-not $Session){$handedBack=$true;return $null}
  if($Session.Origin -cne $resume.Origin){throw 'Connected console differs from the saved console. Reconnect using C; no query was submitted.'}
  if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){$handedBack=$true;return $Session}
  (Protect-S1EventValue $resume.Plan $Session)|ConvertTo-Json -Depth 10|Out-Host
  Write-Host 'Original files remain unchanged. A new read query starts at the saved event cursor. Retention and current token visibility still apply; an expired cursor stops without fallback.'
  if((Read-Host 'Resume into the new part? [y/N]') -match '^(?i:y|yes)$'){Export-S1RawEvents $Session $resume.Plan $resume.Path -ResumeContext $resume|Format-List|Out-Host;Wait-S1MenuReturn}
  $handedBack=$true;return $Session
 }finally{if($newSession -and -not $handedBack -and $Session){Disconnect-S1Session $Session}}
}
