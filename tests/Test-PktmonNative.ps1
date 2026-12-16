# Read-only Windows CLI smoke test. Never starts/stops pktmon or changes filters.
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){Write-Output 'Native pktmon smoke test requires Windows; skipped.';return}
. (Join-Path $PSScriptRoot '../win/modules/Pktmon.ps1')
$path=Get-PcPktmonExecutable
$cap=Get-PcPktmonCapabilities
Write-Output ('pktmon file version: '+(Get-Item $path).VersionInfo.FileVersion)
Write-Output ('Modern capture syntax: '+$cap.Capture+' | PCAP: '+$cap.Pcap+' | Text: '+$cap.Text+' | Named filter removal: '+$cap.NamedRemove)
Write-Output $cap.RemoveHelp
if(-not $cap.Capture -or -not $cap.Pcap -or -not $cap.Text){throw 'Native command help does not support the expected modern pktmon syntax.'}
foreach($command in @(@('status'),@('filter','list'),@('help'))){$result=Invoke-PcPktmon $command;Write-Output ($command -join ' ');Write-Output ('Exit: '+$result.ExitCode);Write-Output $result.Output}
Write-Output 'Native pktmon help/status/filter-list smoke test passed; no collection started or filter changed.'
