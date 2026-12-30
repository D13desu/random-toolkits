[CmdletBinding()]
param([string]$OutputDirectory=(Join-Path $PSScriptRoot '../win/onedrive/dist'))
$ErrorActionPreference='Stop'
$source=(Resolve-Path (Join-Path $PSScriptRoot '../win/onedrive/OneDriveCollector.cpp')).Path
$OutputDirectory=[IO.Path]::GetFullPath($OutputDirectory);$null=[IO.Directory]::CreateDirectory($OutputDirectory)
$vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$installation=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
if(-not $installation){throw 'CI requires the Visual Studio C++ build tools.'}
$vcvars=Join-Path $installation 'VC/Auxiliary/Build/vcvarsall.bat'
$sdk='10.0.26100.0'
$command='"'+$vcvars+'" x64 '+$sdk+' >nul && set'
$environment=& $env:ComSpec /d /s /c $command
if($LASTEXITCODE -ne 0){throw 'Pinned Windows SDK/toolchain environment is unavailable.'}
foreach($line in $environment){if($line -match '^([^=]+)=(.*)$'){[Environment]::SetEnvironmentVariable($matches[1],$matches[2],'Process')}}
$exe=Join-Path $OutputDirectory 'OneDriveCollector.exe'
Push-Location $OutputDirectory
try{
 & cl.exe /nologo /std:c++17 /EHsc /MT /W4 /WX /guard:cf /sdl /utf-8 /Brepro /DUNICODE /D_UNICODE $source ('/Fe:'+ $exe) /link /DYNAMICBASE /NXCOMPAT /guard:cf /Brepro windowsapp.lib runtimeobject.lib advapi32.lib secur32.lib wtsapi32.lib version.lib ole32.lib
 if($LASTEXITCODE -ne 0){throw 'Native OneDrive collector compilation failed.'}
 $self=& $exe --self-test | ConvertFrom-Json
 if($LASTEXITCODE -ne 0 -or -not $self.SelfTest -or $self.Version -ne '0.1.0'){throw 'Native self-test failed.'}
 # Source pin is the exact checked-out C++ bytes, not a mutable upstream download.
 $manifest=[ordered]@{Schema=1;Version='0.1.0';Architecture='x64';WindowsSdk=$sdk;SourceSha256=(Get-FileHash $source -Algorithm SHA256).Hash;Sha256=(Get-FileHash $exe -Algorithm SHA256).Hash;UpstreamRevision='fd8f3a6beed46509529aba9415762e4ba6778796'}
 [IO.File]::WriteAllText((Join-Path $OutputDirectory 'manifest.json'),($manifest | ConvertTo-Json),[Text.UTF8Encoding]::new($false))
 foreach($name in @('LICENSE-ODSyncUtil.txt','THIRD-PARTY-NOTICES.md')){Copy-Item -LiteralPath (Join-Path $PSScriptRoot ('../win/onedrive/'+$name)) -Destination $OutputDirectory}
 Get-ChildItem -LiteralPath $OutputDirectory -Filter '*.obj' | Remove-Item -Force
 Write-Host ('Built OneDrive collector '+$manifest.Version+' SHA256 '+$manifest.Sha256)
}finally{Pop-Location}
