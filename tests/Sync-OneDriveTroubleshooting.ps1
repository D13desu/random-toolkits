$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'
$source=[IO.File]::ReadAllText($path)
$start='# BEGIN ONEDRIVE TROUBLESHOOTING';$end='# END ONEDRIVE TROUBLESHOOTING'
$a=$source.IndexOf($start);$b=$source.IndexOf($end)
if($a -lt 0 -or $b -le $a){throw 'OneDrive troubleshooting module markers missing'}
$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1'))
$source=$source.Substring(0,$a)+$start+"`n"+$module.TrimEnd()+"`n"+$source.Substring($b)
[IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($false))
Copy-Item $path (Join-Path $PSScriptRoot '../win/index.html')
