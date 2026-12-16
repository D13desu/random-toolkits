# Read-only local endpoint mapper enumeration. Does not invoke any service endpoint operation.
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){Write-Output 'Native RPC smoke test requires Windows; skipped.';return}
. (Join-Path $PSScriptRoot '../win/modules/Rpc-Diagnostics.ps1')
$tcp=Test-PcRpcTcp '127.0.0.1' 135
if($tcp.Status -ne 'Reachable'){throw ('Local endpoint mapper is unavailable on the Windows CI image: '+$tcp.Detail)}
$result=Get-PcRpcEndpoints '127.0.0.1'
Write-Output ('RPC status: '+$result.Status+' | complete: '+$result.Complete+' | rows: '+@($result.Endpoints).Count+' | limit: '+$result.Limit)
if($result.Status -notin @(0,1772)){throw ('Native endpoint enumeration failed: '+$result.Status)}
if(@($result.Endpoints).Count -eq 0){throw 'Native endpoint enumeration returned no entries on the Windows CI image.'}
$result.Endpoints|Select-Object -First 3|Format-List|Out-Host
Write-Output 'Read-only localhost RPC endpoint enumeration passed.'
