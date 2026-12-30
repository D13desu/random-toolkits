[CmdletBinding()]
param([string]$Directory=(Join-Path $PSScriptRoot '../win/onedrive/dist'))
$ErrorActionPreference='Stop'
$manifest=Get-Content -LiteralPath (Join-Path $Directory 'manifest.json') -Raw | ConvertFrom-Json
$source=Join-Path $PSScriptRoot '../win/onedrive/OneDriveCollector.cpp'
if($manifest.Schema -ne 1 -or $manifest.Version -ne '0.1.0' -or $manifest.Architecture -ne 'x64' -or $manifest.WindowsSdk -ne '10.0.26100.0' -or $manifest.UpstreamRevision -ne 'fd8f3a6beed46509529aba9415762e4ba6778796'){throw 'Unexpected native collector manifest.'}
if($manifest.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or (Get-FileHash (Join-Path $Directory 'OneDriveCollector.exe')).Hash -ne $manifest.Sha256 -or (Get-FileHash $source).Hash -ne $manifest.SourceSha256){throw 'Native collector/source checksum mismatch.'}
$module=Join-Path $PSScriptRoot '../win/modules/OneDrive-Troubleshooting.ps1'
$text=[IO.File]::ReadAllText($module)
$pattern="Sha256='(?:BUILD_IN_CI|[A-Fa-f0-9]{64})' # ONEDRIVE_COLLECTOR_PIN"
if([regex]::Matches($text,$pattern).Count -ne 1){throw 'Expected exactly one collector pin.'}
$text=[regex]::Replace($text,$pattern,("Sha256='"+$manifest.Sha256+"' # ONEDRIVE_COLLECTOR_PIN"))
[IO.File]::WriteAllText($module,$text,[Text.UTF8Encoding]::new($false))
# The downloaded helper's hash is embedded in the trusted module/launcher; clients never trust a separately fetched manifest.
& (Join-Path $PSScriptRoot 'Sync-WindowsToolkit.ps1')
