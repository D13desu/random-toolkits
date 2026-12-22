$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '../s1';$path=Join-Path $root 'S1-Toolkit.ps1'
$version=(Get-Content (Join-Path $root 'VERSION') -Raw).Trim()
if($version -notmatch '^\d+\.\d+\.\d+$'){throw 'Invalid SentinelOne version.'}
$text=[IO.File]::ReadAllText($path).Replace("`r`n","`n")
$text=[regex]::Replace($text,'(?m)^# SentinelOne Toolkit \d+\.\d+\.\d+',"# SentinelOne Toolkit $version")
if([regex]::Matches($text,"(?m)^\`$script:S1ToolkitVersion='[^']+'").Count -ne 1){throw 'Expected one S1 toolkit version declaration.'}
$text=[regex]::Replace($text,"(?m)^\`$script:S1ToolkitVersion='[^']+'",{param($m) "`$script:S1ToolkitVersion='$version'"})
$sections=[ordered]@{'MENU ENGINE'=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')).Replace("`r`n","`n");'MODULES'=((@('Api','Views','Events','EventMenu','Resume','BulkExport','Menu')|ForEach-Object {[IO.File]::ReadAllText((Join-Path $root ('modules/'+$_+'.ps1'))).Replace("`r`n","`n").TrimEnd()}) -join "`n")}
foreach($name in $sections.Keys){
 $pattern='(?s)'+[regex]::Escape('# BEGIN S1 '+$name)+'.*?'+[regex]::Escape('# END S1 '+$name)
 if([regex]::Matches($text,$pattern).Count -ne 1){throw ('Missing/duplicate S1 section '+$name)}
 $replacement='# BEGIN S1 '+$name+"`n"+$sections[$name].TrimEnd()+"`n"+'# END S1 '+$name
 $text=[regex]::Replace($text,$pattern,[Text.RegularExpressions.MatchEvaluator]{param($m)$replacement})
}
$tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors -join "`n")}
[IO.File]::WriteAllText($path,$text,[Text.UTF8Encoding]::new($false))
$hash=(Get-FileHash $path -Algorithm SHA256).Hash
$launcherPath=Join-Path $root 'Launch-S1.ps1';$launcher=[IO.File]::ReadAllText($launcherPath).Replace("`r`n","`n")
$launcher=[regex]::Replace($launcher,"(?m)^ \`$toolkitVersion='[^']+'",{param($m) " `$toolkitVersion='$version'"})
if([regex]::Matches($launcher,"(?m)^ \`$expectedHash='[0-9A-Fa-f]{64}'").Count -ne 1){throw 'Expected one launcher checksum.'}
$launcher=[regex]::Replace($launcher,"(?m)^ \`$expectedHash='[0-9A-Fa-f]{64}'",{param($m) " `$expectedHash='$hash'"})
$null=[Management.Automation.Language.Parser]::ParseInput($launcher,[ref]$tokens,[ref]$errors);if($errors.Count){throw ($errors -join "`n")}
[IO.File]::WriteAllText($launcherPath,$launcher,[Text.UTF8Encoding]::new($false))
Copy-Item $launcherPath (Join-Path $root 'index.html') -Force
$readme=Join-Path $root 'README.md'
if(Test-Path -LiteralPath $readme){$doc=[IO.File]::ReadAllText($readme);$doc=[regex]::Replace($doc,'\A# SentinelOne Toolkit v\d+\.\d+\.\d+',('# SentinelOne Toolkit v'+$version));[IO.File]::WriteAllText($readme,$doc,[Text.UTF8Encoding]::new($false))}
Write-Output ('SentinelOne Toolkit '+$version+' and verified launcher synchronized.')
