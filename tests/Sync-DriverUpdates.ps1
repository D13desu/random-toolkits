$ErrorActionPreference='Stop'
$path=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
$modulePath=Join-Path $PSScriptRoot '../win/modules/Driver-Updates.ps1'
$source=[IO.File]::ReadAllText($path);$start='# BEGIN DRIVER UPDATE VISIBILITY';$end='# END DRIVER UPDATE VISIBILITY'
$a=$source.IndexOf($start);$b=$source.IndexOf($end)
if($a -lt 0 -or $b -le $a){throw 'Driver update visibility markers missing'}
$tokens=$null;$errors=$null
$null=[Management.Automation.Language.Parser]::ParseFile($modulePath,[ref]$tokens,[ref]$errors)
if($errors.Count){throw "Driver update module parse errors: $errors"}
$module=[IO.File]::ReadAllText($modulePath).TrimEnd()
$source=$source.Substring(0,$a)+$start+"`r`n"+$module+"`r`n"+$source.Substring($b)
$null=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
if($errors.Count){throw "Generated toolkit parse errors: $errors"}
[IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($false))
Copy-Item -LiteralPath $path -Destination (Join-Path $PSScriptRoot '../win/index.html') -Force
