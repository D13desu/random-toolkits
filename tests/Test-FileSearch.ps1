$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/File-Search.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Host "PASS: $Message"}
$root=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-file-search-'+[guid]::NewGuid().ToString('N'))
try{
 $null=[IO.Directory]::CreateDirectory((Join-Path $root 'nested dir'))
 [IO.File]::WriteAllText((Join-Path $root 'one.log'),"first`nNEEDLE here`nneedle again",[Text.UTF8Encoding]::new($false))
 [IO.File]::WriteAllText((Join-Path $root 'nested dir/two.log'),"empty`nNeedle UTF16",[Text.Encoding]::Unicode)
 [IO.File]::WriteAllText((Join-Path $root 'empty.log'),'')
 [IO.File]::WriteAllBytes((Join-Path $root 'binary.log'),[byte[]](0,78,69,69,68,76,69))
 $r=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern needle -FilePattern '*.log' -IncludeHidden
 Assert ($r.Results.Count -eq 3 -and $r.Results[0].Line -in @(2,3)) 'Recursive literal search is case insensitive with line numbers, UTF8 and BOM UTF16'
 Assert ($r.BinarySkipped -eq 1 -and -not $r.Complete) 'Binary skips are counted and coverage is not shown as complete'
 $script:LiveMatches=[Collections.Generic.List[object]]::new()
 $originalWriter=${function:Write-PcSearchMatch}
 function Write-PcSearchMatch {param($Match,[int]$Count);$script:LiveMatches.Add([pscustomobject]@{Count=$Count;Path=$Match.Path;Line=$Match.Line})}
 try{
  $snapshots=@(Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern needle -FilePattern '*.log' -IncludeHidden -Live)
  Assert ($snapshots.Count -eq 1 -and $snapshots[0].Results.Count -eq 3) 'Live display does not contaminate the returned snapshot'
  Assert (($script:LiveMatches.Count -eq 3) -and (($script:LiveMatches|ForEach-Object {$_.Count}) -join ',') -eq '1,2,3') 'Content matches are displayed incrementally as the result count grows'
  $script:LiveMatches.Clear()
  $null=Invoke-PcPowerShellSearch -Root $root -Mode Names -Pattern '*.log' -IncludeHidden -Live
  Assert ($script:LiveMatches.Count -eq 4) 'File-name matches also display live'
  $script:LiveMatches.Clear()
  $null=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern needle -FilePattern '*.log' -IncludeHidden
  Assert ($script:LiveMatches.Count -eq 0) 'Programmatic searches remain quiet without Live'
 }finally{${function:Write-PcSearchMatch}=$originalWriter}
 $display=Write-PcSearchMatch ([pscustomobject]@{Path="path$([char]27)[2J.log";Line=2;Text="text$([char]27)[31m"}) 1 6>&1|Out-String
 Assert (-not $display.Contains([string][char]27) -and $display.Contains(':2')) 'Live output strips terminal controls and retains line numbers'

 $r=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern NEEDLE -CaseSensitive -IncludeHidden
 Assert ($r.Results.Count -eq 1) 'Case-sensitive search is explicit'
 $r=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern 'n.edle' -Regex -IncludeHidden
 Assert ($r.Results.Count -eq 3) '.NET regex search works recursively'
 $r=Invoke-PcPowerShellSearch -Root $root -Mode Names -Pattern '*.log' -IncludeHidden
 Assert ($r.Results.Count -eq 4) 'File-name wildcard search includes nested and empty files'
 $r=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern NEEDLE -IncludeBinary -IncludeHidden
 Assert ($r.Results.Count -eq 4) 'Explicit binary-as-text option includes the binary match'
 $failed=$false;try{Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern '[' -Regex}catch{$failed=$true}
 Assert $failed 'Invalid regex is rejected without scanning'
 [IO.File]::WriteAllText((Join-Path $root 'many.txt'),(('needle'+[Environment]::NewLine)*1100))
 $r=Invoke-PcPowerShellSearch -Root $root -Mode Contents -Pattern needle -FilePattern many.txt -IncludeHidden
 Assert ($r.Results.Count -eq 1000 -and -not $r.Complete -and $r.LimitReason) 'Loaded results are capped and partial status is explicit'
 $script:ExportInputs=[Collections.Generic.Queue[string]]::new()
 function Read-PcInput($Prompt){$script:ExportInputs.Dequeue()}
 $out=Join-Path $root 'results.json';$script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out)
 Export-PcSearchResults $r
 $saved=Get-Content $out -Raw|ConvertFrom-Json
 Assert ($saved.Results.Count -eq 1000 -and -not $saved.Complete) 'JSON export preserves loaded evidence and incomplete coverage'
 $script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out);$failed=$false
 try{Export-PcSearchResults $r}catch{$failed=$true}
 Assert $failed 'Export never overwrites an existing file'
 $sample=New-PcSearchSnapshot $root PowerShell Contents formula
 $sample.Results.Add([pscustomobject]@{Path='=formula';Line=1;Text='@SUM(1)';Bytes=1})
 $csv=Join-Path $root 'results.csv';$script:ExportInputs.Enqueue('CSV');$script:ExportInputs.Enqueue($csv)
 Export-PcSearchResults $sample
 Assert ((Get-Content $csv -Raw).Contains("'=formula") -and (Get-Content $csv -Raw).Contains("'@SUM(1)")) 'CSV formula-like cells are neutralised'

 Assert ((ConvertTo-PcNativeArgument 'a b') -ceq '"a b"') 'Native arguments with spaces are quoted'
 Assert ((ConvertTo-PcNativeArgument 'a"b') -ceq '"a\"b"') 'Embedded native quotes are escaped'
 Assert ((ConvertTo-PcNativeArgument 'C:\path\') -ceq '"C:\path\\"') 'Trailing backslash is doubled before the closing quote'
 $rg=Get-Command rg -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if(-not $rg){$rg=Get-Command rg.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1}
 if($rg){
  $r=Invoke-PcRipgrepSearch -Executable $rg.Source -Root $root -Mode Contents -Pattern needle -FilePattern '*.log' -IncludeHidden
  Assert ($r.Results.Count -eq 3 -and -not $r.ErrorCount) 'Native JSON engine returns UTF8/UTF16 matches with path and line'
  $r=Invoke-PcRipgrepSearch -Executable $rg.Source -Root $root -Mode Names -Pattern '*.log' -IncludeHidden
  Assert ($r.Results.Count -eq 4) 'Native file-name engine handles paths containing spaces'
  $r=Invoke-PcRipgrepSearch -Executable $rg.Source -Root $root -Mode Contents -Pattern '--not-an-option' -IncludeHidden
  Assert ($r.Results.Count -eq 0 -and -not $r.ErrorCount) 'Leading-dash text stays a pattern, never a native flag'
  $r=Invoke-PcRipgrepSearch -Executable $rg.Source -Root $root -Mode Contents -Pattern '[' -Regex -IncludeHidden
  Assert ($r.ErrorCount -gt 0 -and -not $r.Complete) 'Native regex errors are surfaced'
 }else{Write-Host 'Native integration skipped: rg not installed (no test downloads).'}
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}

# Cache/download tests use a synthetic zip and never execute its fixture payload.
$cacheFixture=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-file-search-'+[guid]::NewGuid().ToString('N'))
$previousLocal=$env:LOCALAPPDATA
try{
 $null=[IO.Directory]::CreateDirectory($cacheFixture);$env:LOCALAPPDATA=$cacheFixture
 $payload=Join-Path $cacheFixture 'payload';[IO.File]::WriteAllText($payload,'Synthetic executable bytes; never run')
 Add-Type -AssemblyName System.IO.Compression
 Add-Type -AssemblyName System.IO.Compression.FileSystem
 $package=Join-Path $cacheFixture 'fixture.zip';$archive=[IO.Compression.ZipFile]::Open($package,[IO.Compression.ZipArchiveMode]::Create)
 try{$null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$payload,'ripgrep-test-fixture/rg.exe')}finally{$archive.Dispose()}
 $script:FixtureRelease=[pscustomobject]@{Version='test';Target='fixture';Archive=(Get-FileHash $package -Algorithm SHA256).Hash;Exe=(Get-FileHash $payload -Algorithm SHA256).Hash}
 $script:FixtureZip=$package;$script:DownloadCalls=0;$script:DownloadConsent='no'
 function Get-PcRipgrepRelease {$script:FixtureRelease}
 function Get-Command {param($Name,$CommandType,$ErrorAction);return $null}
 function Assert-ToolkitCleanupPath($Path,$Root){if(-not ([IO.Path]::GetFullPath($Path)).StartsWith([IO.Path]::GetFullPath($Root))){throw 'Outside fixture cache'} }
 function Read-Host {param($Prompt);$script:DownloadConsent}
 function Invoke-WebRequest {[CmdletBinding()]param([switch]$UseBasicParsing,$Uri,$OutFile,$TimeoutSec);$script:DownloadCalls++;Copy-Item $script:FixtureZip $OutFile}
 $failed=$false;try{Get-PcRipgrep}catch{$failed=$true}
 Assert ($failed -and $script:DownloadCalls -eq 0) 'No download occurs without explicit consent'
 $script:DownloadConsent='yes';$exe=Get-PcRipgrep
 Assert ((Get-FileHash $exe -Algorithm SHA256).Hash -eq $script:FixtureRelease.Exe) 'Portable executable is extracted only after pinned archive/hash validation'
 $again=Get-PcRipgrep
 Assert ($again -eq $exe -and $script:DownloadCalls -eq 1) 'Verified cache is reused without another download'
 [IO.File]::WriteAllText($exe,'tampered')
 $failed=$false;try{Get-PcRipgrep}catch{$failed=$true}
 Assert ($failed -and $script:DownloadCalls -eq 1) 'Tampered executable is rejected before use'
 Remove-Item $exe -Force;$script:FixtureRelease.Archive=('0'*64)
 $failed=$false;try{Get-PcRipgrep}catch{$failed=$true}
 Assert ($failed -and -not (Test-Path $exe)) 'Archive hash mismatch cannot publish rg.exe'
 Assert (@(Get-ChildItem (Split-Path $exe -Parent) -Force).Count -eq 0) 'Failed download staging files are cleaned'
}finally{$env:LOCALAPPDATA=$previousLocal;Remove-Item $cacheFixture -Recurse -Force -ErrorAction SilentlyContinue}

$published=Get-Content (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1') -Raw
$embedded=($published -split '# BEGIN FILE SEARCH',2)[1] -split '# END FILE SEARCH',2
$module=Get-Content (Join-Path $PSScriptRoot '../win/modules/File-Search.ps1') -Raw
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $module.Replace("`r`n","`n").Trim()) 'Published search module matches maintained source'
Assert ($published.Contains("'18' { Start-PcFileSearch }")) 'File search is wired into the main menu'
