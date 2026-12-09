$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Locks-Timeline.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Sysinternals-Launcher.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Host "PASS: $Message"}
$lines=@("Process`tPID`tType`tHandle`tName","app.exe`t42`tFile`t1AC`tC:\Folder with spaces\file.txt")
$rows=@(ConvertFrom-PcHandleOutput $lines)
Assert ($rows.Count -eq 1 -and $rows[0].PID -eq 42 -and $rows[0].Path -eq 'C:\Folder with spaces\file.txt') 'Handle TSV preserves PID, handle and paths with spaces'
Assert (@(ConvertFrom-PcHandleOutput @('No matching handles found.')).Count -eq 0) 'Explicit no-matching-handles output is understood without claiming unlocked'
foreach($bad in @(@('Access is denied.'),@("Process`tPID`tType`tHandle`tName","app`tINVALID`tFile`t123`tfile"))){$failed=$false;try{ConvertFrom-PcHandleOutput $bad}catch{$failed=$true};Assert $failed 'Unrecognised or malformed output is not treated as an empty successful scan'}
$argsList=@(New-PcFileLockArguments 'C:\Folder with spaces\')
Assert (($argsList -join '|') -ceq '-nobanner|-vt|C:\Folder with spaces\') 'Native arguments contain only display flags and one literal query'
foreach($bad in @('-c 123','/accepteula',"x$([char]27)y",'x"y')){$failed=$false;try{New-PcFileLockArguments $bad}catch{$failed=$true};Assert $failed 'Unsafe switch/control/quote query is rejected'}
function Get-AuthenticodeSignature {[CmdletBinding()]param($LiteralPath);[pscustomobject]@{Status=$script:SignatureStatus;SignerCertificate=[pscustomobject]@{Subject=$script:SignatureSubject}}}
$script:SignatureStatus='Valid';$script:SignatureSubject='CN=Microsoft Corporation, O=Microsoft Corporation, C=US'
Test-PcHandlePublisher fixture
$script:SignatureSubject='CN=Unrelated, O=Unrelated, C=US';$failed=$false;try{Test-PcHandlePublisher fixture}catch{$failed=$true};Assert $failed 'Non-Microsoft publisher is rejected'
$script:SignatureStatus='NotSigned';$script:SignatureSubject='O=Microsoft Corporation';$failed=$false;try{Test-PcHandlePublisher fixture}catch{$failed=$true};Assert $failed 'Unsigned executable cannot pass on publisher text alone'
function New-TestEvent($time,$id,$log,$provider){
 $e=[pscustomobject]@{TimeCreated=$time;Id=$id;LogName=$log;ProviderName=$provider;RecordId=$id;MachineName='TEST-PC';Message='Synthetic event message'}
 $e|Add-Member -MemberType ScriptMethod -Name ToXml -Value {'<Event><EventData><Data Name="Example">synthetic</Data></EventData></Event>'}
 return $e
}
$script:Unavailable=$false;$script:Queries=[Collections.Generic.List[object]]::new()
function Get-WinEvent {
 [CmdletBinding()]param($ListLog,$LogName,[switch]$Oldest,$MaxEvents,$FilterHashtable)
 if($script:Unavailable){throw 'Source unavailable'}
 if($ListLog){
  if($ListLog -like '*Kernel-PnP*'){throw 'Log missing'}
  return [pscustomobject]@{IsEnabled=($ListLog -notlike '*WindowsUpdateClient/Operational')}
 }
 if($Oldest){return (New-TestEvent ([datetime]::UtcNow.AddDays(-30)) 1 $LogName 'oldest')}
 $script:Queries.Add($FilterHashtable)
 if($FilterHashtable.ProviderName -eq 'Service Control Manager'){throw 'Access denied'}
 if($FilterHashtable.ProviderName -eq 'Microsoft-Windows-UserPnp'){
  $record=[Management.Automation.ErrorRecord]::new([Exception]::new('No events'),'NoMatchingEventsFound',[Management.Automation.ErrorCategory]::ObjectNotFound,$null)
  $PSCmdlet.ThrowTerminatingError($record)
 }
 if($FilterHashtable.ProviderName -eq 'MsiInstaller'){
  return @((New-TestEvent ([datetime]::UtcNow.AddHours(-2)) 11707 'Application' 'MsiInstaller'),(New-TestEvent ([datetime]::UtcNow.AddHours(-1)) 11724 'Application' 'MsiInstaller'))
 }
 return @((New-TestEvent ([datetime]::UtcNow.AddMinutes(-3)) 19 'System' $FilterHashtable.ProviderName),(New-TestEvent ([datetime]::UtcNow.AddMinutes(-4)) 20 'System' $FilterHashtable.ProviderName),(New-TestEvent ([datetime]::UtcNow.AddMinutes(-5)) 21 'System' $FilterHashtable.ProviderName))
}
$snapshot=Get-PcRecentChanges -Hours 24 -PerSource 2
Assert ($snapshot.Results.Count -eq 4 -and -not $snapshot.Complete) 'Timeline combines available sources and never hides coverage gaps'
Assert (@($snapshot.Coverage|Where-Object Status -eq Disabled).Count -eq 1) 'Disabled log is explicitly reported'
Assert (@($snapshot.Coverage|Where-Object Status -eq Unavailable).Count -eq 2) 'Missing and denied logs are explicit coverage failures'
Assert (@($snapshot.Coverage|Where-Object Status -eq Capped).Count -eq 1) 'Per-source cap is explicit'
Assert (@($snapshot.Coverage|Where-Object Status -eq 'No matching events').Count -eq 1) 'Empty provider window is distinguished from query failure'
Assert ($snapshot.Results[0].EventId -eq 19 -and $snapshot.Results[0].TimeUtc.EndsWith('Z')) 'Timeline is sorted newest first with explicit UTC timestamps'
Assert ($snapshot.Results[0].Xml.Contains('synthetic') -and $snapshot.Results[0].RecordId) 'Event evidence retains XML and record identifiers'
Assert (@($script:Queries|Where-Object { -not $_.StartTime -or -not $_.EndTime -or -not $_.ProviderName -or -not $_.Id}).Count -eq 0) 'Queries remain scoped to provider, event IDs and time bounds'
$script:Unavailable=$true;$new=Get-PcRecentChanges
Assert ($new.Results.Count -eq 0 -and -not $new.Complete) 'Refresh failures do not reuse old timeline results'
$source=Get-Content (Join-Path $PSScriptRoot '../win/modules/Locks-Timeline.ps1') -Raw
Assert (-not $source.Contains('-accepteula') -and -not $source.Contains('Stop-Process') -and -not $source.Contains("@('-c'")) 'Feature does not expose EULA suppression, process termination or handle closure'

# Synthetic archive tests exercise the cache without executing a binary or accepting EULA.
$fixture=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-locks-test-'+[guid]::NewGuid().ToString('N'));$oldLocal=$env:LOCALAPPDATA
try{
 $null=[IO.Directory]::CreateDirectory($fixture);$env:LOCALAPPDATA=$fixture
 $payload=Join-Path $fixture 'payload';[IO.File]::WriteAllText($payload,'Synthetic Handle fixture - never executed')
 Add-Type -AssemblyName System.IO.Compression;Add-Type -AssemblyName System.IO.Compression.FileSystem
 $zip=Join-Path $fixture 'test.zip';$archive=[IO.Compression.ZipFile]::Open($zip,[IO.Compression.ZipArchiveMode]::Create)
 try{$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$payload,'handle64.exe')}finally{$archive.Dispose()}
 $script:Package=[pscustomobject]@{Version='test';Name='handle64.exe';Hash=(Get-FileHash $payload -Algorithm SHA256).Hash;ArchiveHash=(Get-FileHash $zip -Algorithm SHA256).Hash;Uri='https://download.sysinternals.com/files/Handle.zip'}
 $script:Zip=$zip;$script:Consent='no';$script:Downloads=0
 function Get-PcHandlePackage {$script:Package}
 function Get-Command {param($Name,$CommandType,$ErrorAction);return $null}
 function Assert-ToolkitCleanupPath($Path,$Root){if(-not ([IO.Path]::GetFullPath($Path)).StartsWith([IO.Path]::GetFullPath($Root))){throw 'Outside fixture'}}
 function Read-Host {param($Prompt);$script:Consent}
 function Invoke-WebRequest {[CmdletBinding()]param([switch]$UseBasicParsing,$Uri,$OutFile,$TimeoutSec);$script:Downloads++;Copy-Item $script:Zip $OutFile}
 $script:SignatureStatus='Valid';$script:SignatureSubject='CN=Microsoft Corporation, O=Microsoft Corporation, C=US'
 $failed=$false;try{Get-PcHandleExecutable}catch{$failed=$true};Assert ($failed -and $script:Downloads -eq 0) 'Handle download requires consent'
 $script:Consent='yes';$exe=Get-PcHandleExecutable
 Assert ((Get-FileHash $exe -Algorithm SHA256).Hash -eq $script:Package.Hash) 'Only the hash-verified signed executable is published'
 $again=Get-PcHandleExecutable;Assert ($again -eq $exe -and $script:Downloads -eq 1) 'Verified Handle cache is reused'
 [IO.File]::WriteAllText($exe,'tampered');$failed=$false;try{Get-PcHandleExecutable}catch{$failed=$true};Assert $failed 'Tampered Handle cache is blocked'
 Copy-Item $payload $exe -Force;$script:SignatureStatus='NotSigned';$failed=$false;try{Get-PcHandleExecutable}catch{$failed=$true};Assert $failed 'Cached executable is also signature-checked before use'
 Remove-Item $exe;$script:SignatureStatus='Valid';$script:Package.ArchiveHash=('0'*64)
 $failed=$false;try{Get-PcHandleExecutable}catch{$failed=$true};Assert ($failed -and -not (Test-Path $exe)) 'Changed upstream archive fails closed'
 Assert (@(Get-ChildItem (Split-Path $exe -Parent) -Force).Count -eq 0) 'Failed Handle staging files are removed'
}finally{$env:LOCALAPPDATA=$oldLocal;Remove-Item $fixture -Recurse -Force -ErrorAction SilentlyContinue}

$published=Get-Content (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1') -Raw
$embedded=($published -split '# BEGIN LOCKS TIMELINE',2)[1] -split '# END LOCKS TIMELINE',2
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $source.Replace("`r`n","`n").Trim()) 'Published locks/timeline module matches maintained source'
Assert ($published.Contains("'19' { Start-PcFileLockFinder }") -and $published.Contains("'20' { Start-PcRecentChanges }")) 'Both features are wired into the main menu'
