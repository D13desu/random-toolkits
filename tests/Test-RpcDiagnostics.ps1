$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Rpc-Diagnostics.ps1')
function Assert($Value,$Message){if(-not $Value){throw $Message};Write-Output "PASS: $Message"}
foreach($target in @('localhost','server.example.test','192.0.2.1','::1')){Test-PcRpcTarget $target}
foreach($target in @('','-x','server:135','https://server','a b','server\pipe','$(whoami)')){
 $blocked=$false;try{Test-PcRpcTarget $target}catch{$blocked=$true};Assert $blocked ('Reject invalid target: '+$target)
}
$loopback=Resolve-PcRpcTarget '::1';Assert ($loopback[0] -eq '::1') 'Numeric IPv6 avoids DNS'
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$listener.Start()
try{$port=$listener.LocalEndpoint.Port;$result=Test-PcRpcTcp '127.0.0.1' $port;Assert ($result.Status -eq 'Reachable') 'Loopback handshake succeeds'}finally{$listener.Stop()}
$result=Test-PcRpcTcp '127.0.0.1' $port;Assert ($result.Status -ne 'Reachable') 'Closed port never reported reachable'
Assert ((Get-PcRpcEndpointPort ([pscustomobject]@{Protocol='ncacn_ip_tcp';Endpoint='49152'})) -eq 49152) 'Advertised TCP endpoint accepted'
foreach($row in @(@{Protocol='ncacn_np';Endpoint='445'},@{Protocol='ncalrpc';Endpoint='local'},@{Protocol='ncacn_ip_tcp';Endpoint='65536'},@{Protocol='ncacn_ip_tcp';Endpoint='80;evil'})){
 Assert ($null -eq (Get-PcRpcEndpointPort ([pscustomobject]$row))) 'Non-TCP and malformed endpoints are not probed'
}
# Network calls from here are mocked; no remote host is contacted.
function Resolve-PcRpcTarget($Target){,@('192.0.2.10','192.0.2.11')}
$script:Probes=New-Object 'Collections.Generic.List[string]'
function Test-PcRpcTcp($Address,$Port){$script:Probes.Add($Address+':'+$Port);[pscustomobject]@{Status='Reachable';Detail='TCP fixture'}}
function Get-PcRpcEndpoints($Address){[pscustomobject]@{Complete=$false;Status=5;Limit='RPC error';Endpoints=@()}}
$report=Get-PcRpcDiagnosis 'fixture.test'
Assert ($report.Status -eq 'Enumeration incomplete' -and $report.Detail -match 'Access denied') 'RPC authorization failure remains separate from TCP success'
Assert ($report.Addresses.Count -eq 2 -and $report.Address -eq '192.0.2.10') 'One selected DNS address is explicitly identified'
$script:Answers=[Collections.Generic.Queue[string]]::new();$script:Answers.Enqueue('yes')
$script:Selections=[Collections.Generic.Queue[object]]::new()
$script:Selections.Enqueue([pscustomobject]@{Action='Select';Item=[pscustomobject]@{Record=[pscustomobject]@{Protocol='ncacn_ip_tcp';Endpoint='50123';Address='203.0.113.99'}}})
$script:Selections.Enqueue([pscustomobject]@{Action='Back'})
function Read-PcInput($Prompt){'fixture.test'}
function Read-Host($Prompt){$script:Answers.Dequeue()}
function Show-PcMenu {$script:Selections.Dequeue()}
function Wait-PcMenuReturn {}
Start-PcRpcDiagnostics 6>$null
Assert ($script:Probes -contains '192.0.2.10:50123' -and $script:Probes -notcontains '203.0.113.99:50123') 'Endpoint probes stay pinned to the original target rather than advertised binding addresses'
function Resolve-PcRpcTarget($Target){throw 'DNS denied'}
$report=Get-PcRpcDiagnosis 'fixture.test';Assert ($report.Status -eq 'DNS failed' -and $null -eq $report.Mapper) 'Failed DNS blocks RPC and TCP calls'
Initialize-PcRpcNative
Assert ($null -ne ('D0xd.RpcInspector' -as [type])) 'Native interop compiles without making an RPC call'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'));$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Rpc-Diagnostics.ps1'))
$embedded=[regex]::Match($source,'(?s)# BEGIN RPC DIAGNOSTICS\r?\n(.*?)\r?\n# END RPC DIAGNOSTICS').Groups[1].Value
Assert (($embedded -replace '\r\n',"`n").TrimEnd() -ceq ($module -replace '\r\n',"`n").TrimEnd()) 'Embedded RPC module matches its source'
Write-Output 'RPC diagnostic tests passed.'
