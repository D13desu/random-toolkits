function Get-PcRipgrepRelease {
 $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
 if($architecture -eq 'ARM64'){throw 'Portable ripgrep download is not offered for ARM64. Use PowerShell or an existing native rg.exe.'}
 if([Environment]::Is64BitOperatingSystem){
  [pscustomobject]@{Version='14.1.1';Target='x86_64-pc-windows-msvc';Archive='d0f534024c42afd6cb4d38907c25cd2b249b79bbe6cc1dbee8e3e37c2b6e25a1';Exe='f162b54de2adfc72d78adb1dbada2dedda111ae0a5e2f6e9500f4f909664c5d2'}
 }else{
  [pscustomobject]@{Version='14.1.1';Target='i686-pc-windows-msvc';Archive='1e5c99e4851c964152db07c79151982c7fa7a549b645b6b47daae07a9c185f8e';Exe='d56d201c26e832050ce5b4340a347edcc203f17e9490c90035af13ef5cec80a7'}
 }
}
function Get-PcRipgrep {
 $existing=Get-Command rg.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if($existing){Write-Host "Using existing installation: $($existing.Source)";return $existing.Source}
 $release=Get-PcRipgrepRelease
 $root=Join-Path $env:LOCALAPPDATA 'Random-Toolkits';$cache=Join-Path $root ('win/cache/ripgrep/'+$release.Version+'/'+$release.Target)
 $exe=Join-Path $cache 'rg.exe'
 Assert-ToolkitCleanupPath $exe $root
 if(Test-Path -LiteralPath $exe){if((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ine $release.Exe){throw 'Cached rg.exe hash mismatch. Use Toolkit cleanup to remove it before downloading again.'};return $exe}
 $package='ripgrep-'+$release.Version+'-'+$release.Target
 $uri='https://github.com/BurntSushi/ripgrep/releases/download/'+$release.Version+'/'+$package+'.zip'
 Write-Host "Optional portable download: $uri`nCache: $exe`nNo installation, admin elevation or PATH changes."
 if((Read-Host 'Download and verify ripgrep? [y/N]') -notmatch '^(?i:y|yes)$'){throw 'Download cancelled. Choose the PowerShell engine to search without a download.'}
 $null=[IO.Directory]::CreateDirectory($cache)
 Assert-ToolkitCleanupPath $exe $root
 $zip=Join-Path $cache ('.download-'+[guid]::NewGuid().ToString('N')+'.zip');$temp=Join-Path $cache ('.extract-'+[guid]::NewGuid().ToString('N'))
 try{
  Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $zip -TimeoutSec 60 -ErrorAction Stop
  if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $release.Archive){throw 'Ripgrep archive SHA-256 mismatch.'}
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try{
   $entry=$archive.GetEntry($package+'/rg.exe');if(-not $entry -or $entry.Length -gt 20MB){throw 'Unexpected ripgrep package entry.'}
   # Extract only the pinned executable; no archive paths are used as filesystem destinations.
   [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$temp,$false)
  }finally{$archive.Dispose()}
  if((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ine $release.Exe){throw 'Extracted rg.exe SHA-256 mismatch.'}
  Assert-ToolkitCleanupPath $exe $root
  [IO.File]::Move($temp,$exe)
  return $exe
 }finally{foreach($path in @($zip,$temp)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue}}}
}
function ConvertTo-PcNativeArgument([string]$Value) {
 # CommandLineToArgvW quoting, including embedded quotes and trailing backslashes.
 '"'+[regex]::Replace(([regex]::Replace($Value,'(\\*)"','$1$1\"')),'(\\+)$','$1$1')+'"'
}
function New-PcSearchSnapshot($Root,$Engine,$Mode,$Pattern) {
 [pscustomobject]@{Root=$Root;Engine=$Engine;Mode=$Mode;Pattern=$Pattern;StartedUtc=[datetime]::UtcNow.ToString('o');Complete=$true;LimitReason='';Files=0;BinarySkipped=0;OversizeSkipped=0;LinksSkipped=0;ErrorCount=0;Errors=[Collections.Generic.List[string]]::new();Results=[Collections.Generic.List[object]]::new();Note='Read-only search, maximum 1,000 loaded results, 100,000 enumerated entries and 120 seconds. Files over 50 MiB are skipped. Errors/skips mean coverage is incomplete. Regex syntax differs between .NET and ripgrep. Received text may be decoded; exports are search evidence, not original file copies.'}
}
function Add-PcSearchError($Snapshot,[string]$Message) {
 $Snapshot.Complete=$false;$Snapshot.ErrorCount++;if($Snapshot.Errors.Count -lt 100){$Snapshot.Errors.Add($Message)}
}
function Write-PcSearchMatch($Match,[int]$Count) {
 # Information/host output leaves the single returned snapshot intact.
 $path=[string]$Match.Path -replace '[\x00-\x1F\x7F]',' '
 Write-Host ("[{0}] {1}{2}" -f $Count,$path,$(if($Match.Line){':'+$Match.Line}else{''})) -ForegroundColor Cyan
 if($Match.Line){Write-Host ('  '+([string]$Match.Text -replace '[\x00-\x1F\x7F]',' '))}
}
function Add-PcSearchMatch($Snapshot,$Match,[switch]$Live) {
 $Snapshot.Results.Add($Match)
 if($Live){Write-PcSearchMatch -Match $Match -Count $Snapshot.Results.Count}
}
function Invoke-PcPowerShellSearch {
 param([string]$Root,[ValidateSet('Names','Contents')][string]$Mode,[string]$Pattern,[string]$FilePattern='*',[switch]$Regex,[switch]$CaseSensitive,[switch]$IncludeHidden,[switch]$IncludeBinary,[switch]$Live)
 $folder=Get-Item -LiteralPath $Root -Force -ErrorAction Stop
 if(-not $folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a real directory, not a file or junction.'}
 if([string]::IsNullOrEmpty($Pattern)){throw 'Enter a search pattern.'}
 $snapshot=New-PcSearchSnapshot $folder.FullName 'PowerShell' $Mode $Pattern
 $regexObject=$null
 if($Regex -and $Mode -eq 'Contents'){$flags=if($CaseSensitive){[Text.RegularExpressions.RegexOptions]::None}else{[Text.RegularExpressions.RegexOptions]::IgnoreCase};$regexObject=[regex]::new($Pattern,$flags,[timespan]::FromSeconds(1))}
 $watch=[Diagnostics.Stopwatch]::StartNew();$pending=[Collections.Generic.Stack[string]]::new();$pending.Push($folder.FullName);$entries=0
 while($pending.Count -and $snapshot.Results.Count -lt 1000){
  if($watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='120-second time limit';break}
  $dir=$pending.Pop()
  try{
   # Enumerate lazily; do not buffer an entire directory or follow reparse points.
   foreach($path in [IO.Directory]::EnumerateFileSystemEntries($dir)){
    $entries++;if($entries -gt 100000 -or $watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='Entry/time limit';$pending.Clear();break}
    try{
     $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
     if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){$snapshot.LinksSkipped++;continue}
     if(-not $IncludeHidden -and ($item.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))){continue}
     if($item.PSIsContainer){$pending.Push($item.FullName);continue}
     if($item.Name -notlike $FilePattern){continue};$snapshot.Files++
     if($Mode -eq 'Names'){
      $match=if($CaseSensitive){$item.Name -clike $Pattern}else{$item.Name -like $Pattern}
      if($match){Add-PcSearchMatch -Snapshot $snapshot -Live:$Live -Match ([pscustomobject]@{Path=$item.FullName;Line=$null;Text='';Bytes=$item.Length})}
     }elseif($item.Length -gt 50MB){$snapshot.OversizeSkipped++}
     else{
      $stream=$null;$reader=$null
      try{
       $stream=[IO.File]::Open($item.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
       $sample=[byte[]]::new(8192);$n=$stream.Read($sample,0,$sample.Length);$stream.Position=0
       $unicode=($n -ge 2 -and (($sample[0] -eq 255 -and $sample[1] -eq 254) -or ($sample[0] -eq 254 -and $sample[1] -eq 255)))
       if($n -gt 0 -and -not $IncludeBinary -and -not $unicode -and ($sample[0..([math]::Max(0,$n-1))] -contains [byte]0)){$snapshot.BinarySkipped++;continue}
       $reader=[IO.StreamReader]::new($stream,[Text.UTF8Encoding]::new($false,(-not $IncludeBinary)),$true,65536)
       $number=0
       while(-not $reader.EndOfStream){
        if($snapshot.Results.Count -ge 1000 -or $watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='Result/time limit';break}
        $line=$reader.ReadLine();$number++
        $match=if($regexObject){$regexObject.IsMatch($line)}else{$line.IndexOf($Pattern,$(if($CaseSensitive){[StringComparison]::Ordinal}else{[StringComparison]::OrdinalIgnoreCase})) -ge 0}
        if($match){Add-PcSearchMatch -Snapshot $snapshot -Live:$Live -Match ([pscustomobject]@{Path=$item.FullName;Line=$number;Text=$line.Substring(0,[math]::Min(4096,$line.Length));Bytes=$item.Length})}
       }
      }finally{if($reader){$reader.Dispose()}elseif($stream){$stream.Dispose()}}
     }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcSearchError $snapshot ($path+': '+$_.Exception.Message)}
    if($snapshot.Results.Count -ge 1000){$snapshot.Complete=$false;$snapshot.LimitReason='1,000-result limit';break}
   }
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcSearchError $snapshot ($dir+': '+$_.Exception.Message)}
 }
 if($snapshot.BinarySkipped -or $snapshot.OversizeSkipped -or $snapshot.LinksSkipped){$snapshot.Complete=$false}
 return $snapshot
}
function Invoke-PcRipgrepSearch {
 param([string]$Root,[ValidateSet('Names','Contents')][string]$Mode,[string]$Pattern,[string]$Executable,[string]$FilePattern='*',[switch]$Regex,[switch]$CaseSensitive,[switch]$IncludeHidden,[switch]$IncludeBinary)
 $folder=Get-Item -LiteralPath $Root -Force -ErrorAction Stop
 if(-not $folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a real directory, not a file or junction.'}
 if([string]::IsNullOrEmpty($Pattern)){throw 'Enter a search pattern.'}
 $snapshot=New-PcSearchSnapshot $folder.FullName 'ripgrep' $Mode $Pattern
 $snapshot.Note='Read-only native traversal: 1,000 loaded results, 120 seconds and 50 MiB content-file cap. Ripgrep globs match relative paths; PowerShell filters match file basenames. Ripgrep skips links by default and ignores ignore-files; binary/oversize skips are not individually counted by its JSON stream. Text previews are capped at 4,096 characters. Native file counts come from ripgrep; the PowerShell 100,000-entry traversal cap does not apply.'
 # A native engine owns traversal. No shell, expression evaluation or config expansion.
 $globOption=if($CaseSensitive){'--glob='}else{'--iglob='}
 $arguments=@('--no-config','--no-ignore','--color','never',($globOption+$FilePattern))
 if($IncludeHidden){$arguments+='--hidden'}
 if($Mode -eq 'Names'){$arguments+='--files'}else{
  $arguments+=@('--json','--stats','--line-number','--max-filesize','50M','--max-count','1000')
  if(-not $CaseSensitive){$arguments+='--ignore-case'}
  if(-not $Regex){$arguments+='--fixed-strings'}
  if($IncludeBinary){$arguments+='--text'}
  $arguments+=('--regexp='+$Pattern)
 }
 $arguments+=@('--',$folder.FullName)
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Executable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
 $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
 $info.Arguments=($arguments|ForEach-Object {ConvertTo-PcNativeArgument $_}) -join ' '
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$watch=[Diagnostics.Stopwatch]::StartNew();$natural=$false;$started=$false
 try{
  $null=$process.Start();$started=$true;$stderr=$process.StandardError.ReadToEndAsync();$read=$process.StandardOutput.ReadLineAsync()
  while($true){
   if($watch.Elapsed.TotalSeconds -ge 120 -or $snapshot.Results.Count -ge 1000){$snapshot.Complete=$false;$snapshot.LimitReason='Result/time limit';break}
   if(-not $read.Wait(100)){continue}
   $line=$read.GetAwaiter().GetResult();if($null -eq $line){$natural=$true;break}
   if($Mode -eq 'Names'){
    $snapshot.Files++
    if($snapshot.Files -gt 100000){$snapshot.Complete=$false;$snapshot.LimitReason='100,000-file limit';break}
    $match=if($CaseSensitive){[IO.Path]::GetFileName($line) -clike $Pattern}else{[IO.Path]::GetFileName($line) -like $Pattern}
    if($match){$snapshot.Results.Add([pscustomobject]@{Path=$line;Line=$null;Text='';Bytes=$null})}
   }else{
    $event=ConvertFrom-Json -InputObject $line -ErrorAction Stop
    if($event.type -eq 'begin'){$snapshot.Files++;if($snapshot.Files -gt 100000){$snapshot.Complete=$false;$snapshot.LimitReason='100,000-event-file limit';break}}
    if($event.type -eq 'match'){
     if(-not $event.data.path.text){throw 'Ripgrep returned a non-text path.'}
     $text=[string]$event.data.lines.text
     $snapshot.Results.Add([pscustomobject]@{Path=$event.data.path.text;Line=$event.data.line_number;Text=$text.Substring(0,[math]::Min(4096,$text.Length)).TrimEnd("`r","`n");Bytes=$null})
    }
    if($event.type -eq 'summary'){$snapshot.Files=$event.data.stats.searches}
   }
   $read=$process.StandardOutput.ReadLineAsync()
  }
  if(-not $natural -and -not $process.HasExited){$process.Kill()}
  if(-not $process.WaitForExit(5000)){throw 'Ripgrep did not exit after cancellation.'}
  $errorText=$stderr.GetAwaiter().GetResult()
  if($errorText){Add-PcSearchError $snapshot $errorText.Substring(0,[math]::Min(16000,$errorText.Length))}
  if($natural -and $process.ExitCode -notin @(0,1)){Add-PcSearchError $snapshot ('Ripgrep exit code '+$process.ExitCode)}
 }finally{if($started -and -not $process.HasExited){$process.Kill()};$process.Dispose()}
 return $snapshot
}
function Export-PcSearchResults($Snapshot) {
 $format=(Read-PcInput 'Export JSON or CSV [default JSON]').Trim()
 if(-not $format){$format='JSON'};if($format -notin @('JSON','CSV')){throw 'Choose JSON or CSV.'}
 $path=Read-PcInput ('Full export filename (.'+$format.ToLowerInvariant()+')')
 if([string]::IsNullOrWhiteSpace($path)){return}
 $full=[IO.Path]::GetFullPath($path)
 if($format -eq 'JSON'){$content=$Snapshot|ConvertTo-Json -Depth 15}
 else{
  $safe=@(foreach($row in $Snapshot.Results){$copy=[ordered]@{};foreach($p in $row.PSObject.Properties){$value=[string]$p.Value;if($value -match '^[=+@\-\t\r]'){$value="'"+$value};$copy[$p.Name]=$value};[pscustomobject]$copy})
  $content=($safe|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
 }
 $file=[IO.File]::Open($full,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes($content);$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
 Write-Host "Saved: $full" -ForegroundColor Green
 if($format -eq 'CSV'){Write-Host 'CSV contains loaded result rows only; use JSON for coverage/errors. Formula-like cells are prefixed with an apostrophe.'}
}
function Show-PcSearchResults($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$r=$Snapshot.Results[$i];[pscustomobject]@{Id=[string]$i;Label=($r.Path+$(if($r.Line){':'+$r.Line}else{''}));Detail=$r.Text;Record=$r}})
  $header=@("Engine: $($Snapshot.Engine) | Files: $($Snapshot.Files) | Loaded results: $($rows.Count)","Complete: $($Snapshot.Complete) | Limit: $($Snapshot.LimitReason) | Errors: $($Snapshot.ErrorCount)","Skipped binary: $($Snapshot.BinarySkipped) | Oversize: $($Snapshot.OversizeSkipped) | Links: $($Snapshot.LinksSkipped)")
  $result=Show-PcMenu -Title 'File and content search' -Items $rows -HeaderLines $header -State $state -Filterable -Commands @{E='Export loaded results';R='Coverage / errors'}
  switch($result.Action){
   'Back'{return}
   'Select'{$r=$result.Item.Record;Write-Host $r.Path;Write-Host ('Line: '+$r.Line);Write-Host (($r.Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' '));Wait-PcMenuReturn}
   'Command'{if($result.Command -eq 'E'){Export-PcSearchResults $Snapshot}else{$Snapshot|Select-Object Root,Engine,Mode,Pattern,StartedUtc,Complete,LimitReason,ErrorCount,Note|Format-List|Out-Host;foreach($errorText in $Snapshot.Errors){Write-Host ($errorText -replace '[\x00-\x1F\x7F]',' ')} };Wait-PcMenuReturn}
  }
 }
}
function Start-PcFileSearch {
 $state=@{}
 while($true){
  $engine=Read-PcCategoryMenu -Title 'Windows > File and content search' -Items @((New-PcMenuItem '1' 'PowerShell (built in)'),(New-PcMenuItem '2' 'ripgrep (existing or verified portable download)')) -State $state
  if($engine -eq 'B'){return}
  try{
   $executable=$null;if($engine -eq '2'){$executable=Get-PcRipgrep}
   $kind=(Read-PcInput '1: Find file names | 2: Search file contents').Trim();if($kind -notin @('1','2')){continue}
   $root=Read-PcInput 'Folder to search recursively'
   $pattern=Read-PcInput $(if($kind -eq '1'){'Filename wildcard (e.g. *invoice* or *.log)'}else{'Text or regex pattern'})
   $filePattern=Read-PcInput 'File filter [default *; e.g. *.log]';if(-not $filePattern){$filePattern='*'}
   $regex=$false;if($kind -eq '2'){$regex=(Read-PcInput 'Use regular expressions? [y/N]') -match '^(?i:y|yes)$'}
   $case=(Read-PcInput 'Case-sensitive? [y/N]') -match '^(?i:y|yes)$'
   $hidden=(Read-PcInput 'Include hidden/system files? [Y/n]') -notmatch '^(?i:n|no)$'
   $binary=$false;if($kind -eq '2'){$binary=(Read-PcInput 'Treat binary as text? [y/N]') -match '^(?i:y|yes)$'}
   $params=@{Root=$root;Mode=$(if($kind -eq '1'){'Names'}else{'Contents'});Pattern=$pattern;FilePattern=$filePattern;Regex=$regex;CaseSensitive=$case;IncludeHidden=$hidden;IncludeBinary=$binary}
   Write-Host 'Searching... Ctrl+C interrupts. Reparse points are skipped; loaded results are bounded.'
   $snapshot=if($engine -eq '2'){Invoke-PcRipgrepSearch @params -Executable $executable}else{Invoke-PcPowerShellSearch @params -Live}
   if($engine -eq '1'){
    Write-Host ("Search finished: {0} matches | {1} files | Errors: {2} | Complete: {3} | {4}" -f $snapshot.Results.Count,$snapshot.Files,$snapshot.ErrorCount,$snapshot.Complete,$snapshot.LimitReason)
    Write-Host 'Live matches remain above. Return to open the result browser and export options.'
    Wait-PcMenuReturn
   }
   Show-PcSearchResults $snapshot
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
