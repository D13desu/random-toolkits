$ErrorActionPreference='Stop'
$path=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
$source=[IO.File]::ReadAllText($path);$start='# BEGIN MENU ENGINE';$end='# END MENU ENGINE'
$a=$source.IndexOf($start);$b=$source.IndexOf($end)
if($a -lt 0 -or $b -le $a){throw 'Menu engine markers missing'}
$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1'))
$source=$source.Substring(0,$a)+$start+"`r`n"+$module.TrimEnd().Replace("`r`n","`n").Replace("`n","`r`n")+"`r`n"+$source.Substring($b)
[IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($false))
Copy-Item -LiteralPath $path -Destination (Join-Path $PSScriptRoot '../win/index.html')

