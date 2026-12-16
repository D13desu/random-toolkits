$ErrorActionPreference='Stop'
$script:PcToolkitVersion=(Get-Content (Join-Path $PSScriptRoot '../win/VERSION') -Raw).Trim()
. (Join-Path $PSScriptRoot '../win/modules/Rpc-Diagnostics.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Ad-ReplicationHealth.ps1')
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;return $false}catch{return $true}}
foreach($command in @(
 @{c='repadmin.exe';a=@('/syncall')},@{c='repadmin.exe';a=@('/replicate','a','b','c')},
 @{c='dcdiag.exe';a=@('/test:DNS','/e','/v')},@{c='dcdiag.exe';a=@('/test:DNS','/DnsAll')},
 @{c='dcdiag.exe';a=@('/test:DNS','/DnsDynamicUpdate')},@{c='dcdiag.exe';a=@('/fix')},
 @{c='w32tm.exe';a=@('/resync')},@{c='w32tm.exe';a=@('/config','/update')},
 @{c='portqry.exe';a=@('-n','dc;bad','-e','135','-p','TCP')},@{c='portqry.exe';a=@('-n','dc','-r','49152:65535')}
)){Assert (Throws {Invoke-PcAdRhNative $command.c $command.a}) ('Disallowed mutation/unsafe diagnostic refused: '+($command.a -join ' '))}
$results=@((New-PcAdRhResult a a PASS a),(New-PcAdRhResult b b UNKNOWN b))
Assert ((Get-PcAdRhOverall $results) -eq 'UNKNOWN') 'Unknown coverage prevents an overall PASS'
Assert ((Get-PcAdRhOverall @($results+(New-PcAdRhResult c c WARNING c))) -eq 'WARNING') 'Warnings retain precedence over unknown without removing unknown rows'
Assert ((Get-PcAdRhOverall @($results+(New-PcAdRhResult c c FAIL c))) -eq 'FAIL') 'Observed failures retain precedence'
Assert ((Get-PcAdRhOverall @((New-PcAdRhResult a Native PASS 'exit 0' $null '' $false))) -eq 'UNKNOWN') 'Native command success alone cannot establish health'
function Task($Data=@(),[bool]$Complete=$true){[pscustomobject]@{Complete=$Complete;Data=@($Data);Errors=@();DurationMs=1;BudgetSeconds=1}}
# Save the real worker for isolated native smoke tests in a separate process.
$script:Requests=New-Object 'Collections.Generic.List[object]'
$script:FailRows=@();$script:PartnerRows=@([pscustomobject]@{Server='dc1.example.test';Partner='dc2';LastReplicationSuccess=(Get-Date);LastReplicationResult=0;ConsecutiveReplicationFailures=0});$script:QueryComplete=$true
function Invoke-PcAdRhTask {
 param($Script,$Arguments,$Seconds)
 $text=$Script.ToString();$script:Requests.Add([pscustomobject]@{Text=$text;Arguments=$Arguments;Seconds=$Seconds})
 if($text -match 'Get-ADReplicationFailure'){return (Task $script:FailRows $script:QueryComplete)}
 if($text -match 'Get-ADReplicationPartnerMetadata'){return (Task $script:PartnerRows $script:QueryComplete)}
 if($text -eq 'Get-PcAdRhMachineName'){return (Task @('workstation.example.test'))}
 if($text -match '^param\(\$c,\$a,\$s\)') {return (Task @([pscustomobject]@{Available=$true;TimedOut=$false;ExitCode=0;Output='Salida localizada';Error='';Command=$Arguments[0];Arguments=$Arguments[1]}))}
 if($text -match 'Invoke-Command'){return (Task @() $false)}
 return (Task @() $false)
}
$inventory=[pscustomobject]@{Forest='example.test';RootDomain='example.test';Domain='example.test';Controllers=@([pscustomobject]@{HostName='dc1.example.test'},[pscustomobject]@{HostName='dc2.example.test'});Domains=@([pscustomobject]@{DNSRoot='example.test';PDCEmulator='dc1.example.test'});Errors=@();Limited=$false}
$list=New-Object 'Collections.Generic.List[object]'
Add-PcAdRhReplication $list $inventory
Assert ($list[0].Status -eq 'PASS' -and $list[1].Status -eq 'PASS') 'Completed empty failure inventory and fresh successful partners are scoped PASS'
Assert (($script:Requests.Text -join ' ') -match 'Get-ADReplicationPartnerMetadata -Target \$forest -Scope Forest -Partition \*') 'Partner query includes all hosted partitions'
Assert (@($script:Requests|Where-Object {$_.Text -match 'Get-ADReplication(Failure|PartnerMetadata)' -and $_.Arguments[0] -eq 'example.test'}).Count -eq 2) 'Structured replication queries explicitly target the discovered forest'
$script:FailRows=@([pscustomobject]@{LastError=1722;FailureCount=1;Server='dc1';Partner='dc2'});$script:QueryComplete=$false
$list.Clear();Add-PcAdRhReplication $list $inventory
Assert ($list[0].Status -eq 'FAIL' -and @($list|Where-Object Status -eq UNKNOWN).Count) 'Observed failure survives partial query and incomplete coverage stays visible'
$script:FailRows=@();$script:QueryComplete=$true;$script:PartnerRows[0].LastReplicationSuccess=(Get-Date).AddDays(-2)
$list.Clear();Add-PcAdRhReplication $list $inventory
Assert ($list[1].Status -eq 'WARNING') 'Stale last success is a schedule-aware review warning'
$script:PartnerRows[0].LastReplicationResult=8453
$list.Clear();Add-PcAdRhReplication $list $inventory
Assert ($list[1].Status -eq 'FAIL') 'Nonzero structured replication result is a failure'
$script:PartnerRows=@();$list.Clear();Add-PcAdRhReplication $list $inventory
Assert ($list[1].Status -eq 'UNKNOWN') 'Empty partner inventory never means healthy topology'
$list.Clear();Add-PcAdRhDns $list $inventory
$nativeRequests=@($script:Requests|Where-Object Text -match '^param\(\$c,\$a,\$s\)')
$dns=@($nativeRequests|Where-Object {$_.Arguments[1] -contains '/test:DNS'})[0]
Assert ($dns.Arguments[1] -contains '/DnsRecordRegistration') 'DCDiag DNS is explicitly read-only rather than default DnsAll'
Assert (@($list|Where-Object {$_.HealthEvidence -and $_.Status -eq 'UNKNOWN'}).Count -gt 0) 'Unavailable DNS evidence cannot become PASS'
$list.Clear();Add-PcAdRhTime $list $inventory
Assert (@($script:Requests|Where-Object {$_.Arguments -and ($_.Arguments[1] -join ' ') -eq '/query /computer:dc1.example.test /configuration'}).Count -gt 0) 'PDC configured source is explicitly queried'
Assert (@($list|Where-Object {$_.HealthEvidence -and $_.Status -eq 'UNKNOWN'}).Count -gt 0) 'Localized time command success cannot assert synchronization health'
# No fake local substitution when source WinRM fails.
$list.Clear();Add-PcAdRhRpc $list 'dc1.example.test' 'dc2.example.test'
$remoteRequest=@($script:Requests|Where-Object Text -match 'Invoke-Command')[-1]
Assert (-not $remoteRequest.Arguments[2] -and $list[0].Status -eq 'UNKNOWN') 'Workstation collector selects remote execution and failed remoting stays UNKNOWN'
Assert ($remoteRequest.Text -match 'Invoke-Command -ComputerName \$s') 'Remote test is explicitly targeted to the selected source DC'
function Get-PcAdRhMachineName {'unexpected.example.test'}
Assert (Throws {Invoke-PcAdRhRpcWorker 'dc1.example.test' 'dc2.example.test'}) 'Source identity mismatch blocks every connectivity/native test'
$mapper=Task @([pscustomobject]@{TcpTestSucceeded=$true;RemoteAddress='192.0.2.2'})
$data=[pscustomobject]@{Mapper=$mapper;DrsProbes=@();ExecutionMachine='dc1.example.test'}
$assessment=Get-PcAdRhRpcAssessment (Task @($data))
Assert ($assessment.Status -eq 'UNKNOWN') 'Port 135 success alone never means RPC healthy'
$data.DrsProbes=@((Task @([pscustomobject]@{TcpTestSucceeded=$true})))
$assessment=Get-PcAdRhRpcAssessment (Task @($data))
Assert ($assessment.Status -eq 'UNKNOWN' -and $assessment.Summary -match 'Authenticated DRS') 'Successful advertised DRS handshake remains distinct from authenticated RPC/replication'
$data.DrsProbes=@((Task @([pscustomobject]@{TcpTestSucceeded=$false})))
Assert ((Get-PcAdRhRpcAssessment (Task @($data))).Status -eq 'FAIL') 'Failed selected-source DRS port handshake is explicit'
# Consolidated report remains usable when individual sections are unavailable.
function Get-PcAdRhDependencies {[pscustomobject]@{ActiveDirectoryModule=$false;Tools=@();Note='fixture'}}
$full=New-PcAdRhReport -Mode Full -Source 'dc1.example.test' -Destination 'dc2.example.test' -Discovery (Task @($inventory))
Assert ($full.Type -eq 'ADReplicationHealth' -and $full.StartedUtc -and $full.FinishedUtc -and $full.Forest -eq 'example.test') 'Full report consolidates timestamped forest/domain metadata'
foreach($category in @('Replication','Topology','DNS','Time','RPC','Events')){Assert (@($full.Results|Where-Object Category -eq $category).Count -gt 0) ('Full report retains section despite partial failures: '+$category)}
Assert ($full.Overall -eq 'UNKNOWN' -and ($full.Results|ConvertTo-Json -Depth 15) -match 'Salida localizada') 'Partial full report preserves raw native evidence and cannot be healthy'
# Exercise actual worker routing with mocked source API/TCP responses.
function Get-PcAdRhMachineName {'dc1.example.test'}
$script:RpcCalls=New-Object 'Collections.Generic.List[object]'
function Invoke-PcAdRhNative {param($Command,$Arguments,$Seconds);[pscustomobject]@{Available=$false;Error='PortQry optional and unavailable'}}
function Invoke-PcAdRhTask {param($Script,$Arguments,$Seconds);$script:RpcCalls.Add(@($Arguments));Task @([pscustomobject]@{TcpTestSucceeded=$true;RemoteAddress='192.0.2.2'})}
function Get-PcRpcEndpoints {param($Address);Assert ($Address -eq '192.0.2.2') 'Endpoint mapper pinned to tested destination IP'|Out-Host;[pscustomobject]@{Complete=$true;Status=1772;Endpoints=@(
 [pscustomobject]@{InterfaceId='e3514235-4b06-11d1-ab04-00c04fc2dcd2';Protocol='ncacn_ip_tcp';Endpoint='50123';Address='203.0.113.99'},
 [pscustomobject]@{InterfaceId='unrelated';Protocol='ncacn_ip_tcp';Endpoint='50124'},
 [pscustomobject]@{InterfaceId='e3514235-4b06-11d1-ab04-00c04fc2dcd2';Protocol='ncacn_np';Endpoint='445'})}}
$worker=Invoke-PcAdRhRpcWorker 'dc1.example.test' 'dc2.example.test'
Assert ($worker.ExecutionMachine -eq 'dc1.example.test' -and $script:RpcCalls.Count -eq 2) 'Only endpoint mapper and one advertised DRS endpoint are probed'
Assert ($script:RpcCalls[1][0] -eq '192.0.2.2' -and $script:RpcCalls[1][1] -eq 50123) 'DRS probe ignores advertised host and unrelated interfaces; no dynamic range scan'
function New-PcMenuItem($Key,$Label){[pscustomobject]@{Key=$Key;Label=$Label}}
$script:Selections=[Collections.Generic.Queue[string]]::new();$script:Selections.Enqueue('8')
function Read-PcCategoryMenu {param($Title,$Items,$State,$Description);Assert ($Items.Count -eq 8) 'Replication module has the eight requested menu choices'|Out-Host;$script:Selections.Dequeue()}
Start-PcAdReplicationHealth
Assert ($script:Selections.Count -eq 0) 'Option 8 returns without running diagnostics'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'));$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Ad-ReplicationHealth.ps1'))
$embedded=[regex]::Match($source,'(?s)# BEGIN AD REPLICATION HEALTH\r?\n(.*?)\r?\n# END AD REPLICATION HEALTH').Groups[1].Value
Assert (($embedded -replace '\r\n',"`n").TrimEnd() -ceq ($module -replace '\r\n',"`n").TrimEnd()) 'Embedded AD replication module matches source'
Assert ($source -match "AdChecks=@\([^\r\n]*'ad-replication-health'" -and $source -match 'Action=\{param\(\$c,\$dc\) Start-PcAdReplicationHealth\}') 'AD category dispatch exposes new module'
Write-Output 'AD replication health unit tests passed (all domain/network/native operations mocked).'
