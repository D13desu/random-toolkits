$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'
$source=[IO.File]::ReadAllText($path)
foreach($part in @(@('HYPERV TROUBLESHOOTING','HyperV-Troubleshooting.ps1'),@('HYPERV EMERGENCY','HyperV-Emergency.ps1'),@('HYPERV PRESSURE','HyperV-Pressure.ps1'))){
$start='# BEGIN '+$part[0];$end='# END '+$part[0]
$a=$source.IndexOf($start);$b=$source.IndexOf($end)
if($a -lt 0 -or $b -le $a){throw 'Hyper-V module markers missing'}
$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot ('../win/modules/'+$part[1])))
$source=$source.Substring(0,$a)+$start+"`n"+$module.TrimEnd()+"`n"+$source.Substring($b)
}
[IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($false))
Copy-Item $path (Join-Path $PSScriptRoot '../win/index.html')
