$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../win/modules/HyperV-Troubleshooting.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
$oldComputer=$env:COMPUTERNAME;$env:COMPUTERNAME='HV-FIXTURE'
$root=Join-Path ([IO.Path]::GetTempPath()) ('hyperv-test-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($root)
try{
    Assert ((Get-PcHyperVHost) -eq [Environment]::MachineName) 'Local host identity cannot be redirected by COMPUTERNAME environment edits'
    function Get-PcHyperVHost {'HV-FIXTURE'}
    $script:VmId=[guid]'11111111-2222-3333-4444-555555555555';$script:OtherId=[guid]'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    $script:VmState='Saved';$script:WrongId=$false;$script:WrongHost=$false;$script:Removed=0;$script:NativeDecline=$false;$script:Prompt='';$script:Race=$false;$script:AdminAllowed=$true
    function Assert-PcMaintenanceAdmin {if(-not $script:AdminAllowed){throw 'Administrator required'}}
    function Get-VM {
        [CmdletBinding()]param([guid]$Id,[string]$ComputerName)
        if($ComputerName -ne 'HV-FIXTURE'){throw 'Unexpected remote host'}
        $vm=[pscustomobject]@{Id=$(if($script:WrongId){$script:OtherId}else{$script:VmId});Name='VM [literal]';ComputerName=$(if($script:WrongHost){'OTHER-HOST'}else{'HV-FIXTURE'});State=$script:VmState;Status='Reported status';Generation=2;Version='12.0';Path=$root}
        if($Id -eq [guid]::Empty){$vm;[pscustomobject]@{Id=$script:OtherId;Name='Running VM';ComputerName='HV-FIXTURE';State='Running'}}else{$vm}
    }
    function Remove-VMSavedState {
        [CmdletBinding()]param($VM,[switch]$Confirm)
        Assert ($VM.Id -eq $script:VmId -and $VM.ComputerName -eq 'HV-FIXTURE') 'Mutation targets one re-resolved local VM object by immutable ID'
        Assert $Confirm 'Native confirmation remains explicitly enabled'
        $script:Removed++;if(-not $script:NativeDecline){$script:VmState='Off'}
    }
    $script:PromptCalls=0
    function Read-Host($Prompt){$script:PromptCalls++;if($script:Race){$script:VmState='Running'};$script:Prompt}
    function Show-PcMenu {
        param($Title,$Items,$State,[switch]$Filterable,[switch]$Refreshable,$HeaderLines,$EmptyMessage)
        Assert ($Filterable -and $Refreshable -and $Items.Count -eq 1 -and $Items[0].Label -match 'Saved') 'Saved-state selector is filterable, refreshable and excludes running VMs'
        if($script:SelectorBack){return [pscustomobject]@{Action='Back'}}
        [pscustomobject]@{Action='Select';Item=$Items[0]}
    }
    $selected=Select-PcHyperVVm -SavedOnly
    Assert ($selected.Id -eq $script:VmId) 'Shared arrow-menu selection resolves the exact VM ID'
    $script:Prompt='';$null=Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false
    Assert ($script:Removed -eq 0) 'Cancelling typed identity causes no mutation'
    $script:Prompt=$script:VmId.ToString();$script:PromptCalls=0;$null=Invoke-PcHyperVRemoveSavedState $script:VmId -WhatIf
    Assert ($script:Removed -eq 0 -and $script:PromptCalls -eq 0) 'WhatIf never prompts or calls saved-state removal'
    $script:Race=$true;$failed=$false;try{Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false}catch{$failed=$true}
    Assert ($failed -and $script:Removed -eq 0) 'A VM state change during confirmation blocks mutation'
    $script:Race=$false;$script:VmState='Running';$failed=$false;try{Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false}catch{$failed=$true}
    Assert ($failed -and $script:Removed -eq 0) 'Running VMs cannot have state removed through this wrapper'
    $script:VmState='Saved';$script:AdminAllowed=$false;$failed=$false;try{Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false}catch{$failed=$true}
    Assert ($failed -and $script:Removed -eq 0) 'Existing privilege gate blocks unauthorised changes'
    $script:AdminAllowed=$true;$script:WrongHost=$true;$failed=$false;try{Get-PcHyperVSelectedVm $script:VmId}catch{$failed=$true};Assert $failed 'A different returned host is not silently accepted'
    $script:WrongHost=$false;$script:WrongId=$true;$failed=$false;try{Get-PcHyperVSelectedVm $script:VmId}catch{$failed=$true};Assert $failed 'A different returned VM ID is rejected'
    $script:WrongId=$false
    $result=Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false
    Assert ($script:Removed -eq 1 -and $result.StateBefore -eq 'Saved' -and $result.StateAfter -eq 'Off') 'Saved-state command reports before/after state without starting the VM'
    $script:VmState='SavedCritical';$script:NativeDecline=$true
    $result=Invoke-PcHyperVRemoveSavedState $script:VmId -Confirm:$false
    Assert ($result.Status -eq 'WARNING' -and $result.StateAfter -eq 'SavedCritical') 'A declined native prompt cannot be reported as successful removal'
    $script:NativeDecline=$false
    $script:SelectorBack=$true;$before=$script:Removed
    $script:Choices=[Collections.Generic.Queue[string]]::new();$script:Choices.Enqueue('3');$script:Choices.Enqueue('B')
    function Read-PcCategoryMenu($Title,$Items,$State,$Description){$script:Choices.Dequeue()}
    Start-PcHyperVMenu
    Assert ($script:Removed -eq $before) 'Back from the VM selector returns to the Hyper-V menu without action'
    $script:SelectorBack=$false

    $xml='<Event><EventData><Data Name="VmId">{'+$script:VmId+'}</Data></EventData></Event>'
    Assert (Test-PcHyperVEventIdentity $xml $script:VmId) 'Structured braced GUID values correlate VM events'
    Assert (-not (Test-PcHyperVEventIdentity ('<Event><EventData><Data>'+ $script:OtherId +'</Data></EventData></Event>') $script:VmId)) 'Other VM IDs do not match a selected VM'
    $failed=$false;try{Test-PcHyperVEventIdentity '<!DOCTYPE x [<!ENTITY x SYSTEM "file:///does-not-read">]><Event>&x;</Event>' $script:VmId}catch{$failed=$true};Assert $failed 'Event XML prohibits external entities'
    function New-TestHvEvent($VmGuid,$Level){
        $event=[pscustomobject]@{Id=42;RecordId=100;TimeCreated=(Get-Date);ProviderName='Synthetic Hyper-V';Level=$Level;Message=('localized text, name and GUID '+$script:VmId);Xml=('<Event><EventData><Data Name="VmId">'+$VmGuid+'</Data></EventData></Event>')}
        $event|Add-Member ScriptMethod ToXml {$this.Xml};$event
    }
    $script:DeniedEvents=$false
    function Get-WinEvent {
        [CmdletBinding()]param($FilterHashtable,$MaxEvents)
        if($script:DeniedEvents -and $FilterHashtable.LogName -like '*Worker*'){throw 'Synthetic access denied'}
        New-TestHvEvent $script:VmId 2;New-TestHvEvent $script:OtherId 3
    }
    function Get-Service {[CmdletBinding()]param($Name);[pscustomobject]@{Name=$Name;Status='Running';StartType='Automatic'}}
    $report=Get-PcHyperVFailureReport $script:VmId
    Assert (@($report.Results|Where-Object Name -like 'VM GUID match*').Count -eq 2) 'VM-specific failures are attributed by structured IDs from both logs'
    Assert (@($report.Results|Where-Object Name -like 'HOST CONTEXT*').Count -eq 2) 'Other VM events remain unassigned host context even when their message mentions the selected GUID'
    $script:DeniedEvents=$true;$report=Get-PcHyperVFailureReport $script:VmId
    Assert (-not $report.Complete -and @($report.Coverage|Where-Object Detail -match 'access denied').Count -eq 1) 'Unavailable logs produce partial reports while other diagnostics survive'

    $active=Join-Path $root 'active.avhdx';$base=Join-Path $root 'base.vhdx';$checkpoint=Join-Path $root 'checkpoint.avhdx'
    foreach($path in @($active,$base,$checkpoint)){[IO.File]::WriteAllText($path,'synthetic metadata fixture; never a virtual disk')}
    $script:DiskMap=@{}
    $script:DiskMap[$active]=[pscustomobject]@{Path=$active;VhdType='Differencing';VhdFormat='VHDX';ParentPath=$base;FileSize=10;Size=100}
    $script:DiskMap[$checkpoint]=[pscustomobject]@{Path=$checkpoint;VhdType='Differencing';VhdFormat='VHDX';ParentPath=$base;FileSize=20;Size=100}
    $script:DiskMap[$base]=[pscustomobject]@{Path=$base;VhdType='Dynamic';VhdFormat='VHDX';ParentPath='';FileSize=30;Size=100}
    $script:CheckpointDisk=$checkpoint
    function Get-VMSnapshot {[CmdletBinding()]param($VM);[pscustomobject]@{Id=$script:OtherId;Name='Checkpoint';SnapshotType='Standard';CreationTime=(Get-Date)}}
    function Get-VMHardDiskDrive {[CmdletBinding()]param($VM,$VMSnapshot);[pscustomobject]@{Path=$(if($VMSnapshot){$script:CheckpointDisk}else{$active});ControllerType='SCSI';ControllerNumber=0;ControllerLocation=0}}
    $script:VhdDenied=$false
    function Get-VHD {[CmdletBinding()]param($Path,$ComputerName);if($script:VhdDenied){throw 'Synthetic metadata access denied'};$script:DiskMap[$Path]}
    function Get-Volume {[CmdletBinding()]param($FilePath);[pscustomobject]@{Path=$FilePath;Size=10000;SizeRemaining=5000;HealthStatus='Healthy'}}
    $disks=Get-PcHyperVDiskReport $script:VmId
    Assert (@($disks.Results|Where-Object Kind -eq 'Disk chain').Count -eq 4 -and @($disks.Results|Where-Object Kind -eq Checkpoint).Count -eq 1) 'Active and checkpoint disk chains both include their parent metadata'
    Assert (@($disks.Results|Where-Object Kind -eq Storage).Count -eq 4) 'Containing volume free space is retained as observations'
    $script:DiskMap[$base].ParentPath=$active
    $cyclic=Get-PcHyperVDiskReport $script:VmId
    Assert (-not $cyclic.Complete -and @($cyclic.Results|Where-Object Name -eq 'Parent cycle').Count -ge 1) 'Cyclic parent paths are detected without repair'
    $script:DiskMap[$base].ParentPath='';$script:DiskMap[$active].ParentPath=Join-Path $root 'missing.vhdx'
    $missing=Get-PcHyperVDiskReport $script:VmId
    Assert (-not $missing.Complete -and @($missing.Results|Where-Object Status -eq FAIL).Count -ge 1) 'A missing parent path is explicit failure evidence with incomplete coverage'
    $script:VhdDenied=$true;$denied=Get-PcHyperVDiskReport $script:VmId
    Assert (-not $denied.Complete -and @($denied.Results|Where-Object {$_.Status -eq 'UNKNOWN' -and $_.Detail -match 'access denied'}).Count -ge 1) 'Metadata permission failures are unknown rather than a missing-disk verdict'
    $script:VhdDenied=$false
    $limit=New-PcHyperVReport (Get-PcHyperVSelectedVm $script:VmId) Fixture
    $oldWatch=[pscustomobject]@{Elapsed=[pscustomobject]@{TotalSeconds=31}}
    Read-PcHyperVDiskChain $limit $active Active $oldWatch
    Assert (-not $limit.Complete -and $limit.Coverage[0].Status -eq 'LIMIT') 'Expired collection budget prevents further disk metadata reads'
    $unknown=New-PcHyperVReport (Get-PcHyperVSelectedVm $script:VmId) Fixture
    Read-PcHyperVDiskChain $unknown '\\server\share\disk.vhdx' Active ([Diagnostics.Stopwatch]::StartNew())
    Assert (-not $unknown.Complete -and @($unknown.Coverage|Where-Object Status -eq UNKNOWN).Count -eq 1) 'SMB disk paths are reported unknown rather than incorrectly missing'

    $script:DiskMap[$active].ParentPath=$base;$script:VhdTestMode='Mixed';$script:VhdTestPaths=[Collections.Generic.List[string]]::new()
    function Test-VHD {
        [CmdletBinding()]param($Path,$ComputerName)
        Assert ($ComputerName -eq 'HV-FIXTURE') 'Test-VHD explicitly targets the selected local host'
        $script:VhdTestPaths.Add($Path)
        if($script:VhdTestMode -eq 'InUse'){throw 'Synthetic in-use/access error'}
        if($script:VhdTestMode -eq 'Malformed'){return 'False'}
        return ($Path -eq $active)
    }
    $usability=Get-PcHyperVDiskReport $script:VmId -TestUsability
    $checks=@($usability.Results|Where-Object Kind -eq 'Disk usability')
    Assert ($checks.Count -eq 2 -and @($checks|Where-Object Status -eq FAIL).Count -eq 1 -and ($checks|Where-Object Status -eq INFO).Data -match '"NativeResult":true') 'Native true/false usability results are distinct and retain the actual Boolean value'
    Assert ($script:VhdTestPaths.Count -eq 2 -and $usability.Kind -eq 'Virtual disk usability test') 'Dedicated usability option tests only the active/checkpoint leaf roots'
    $duplicate=New-PcHyperVReport (Get-PcHyperVSelectedVm $script:VmId) Fixture
    $script:VhdTestPaths.Clear();Read-PcHyperVVhdTests $duplicate @([pscustomobject]@{Path=$active;Origin='Active'},[pscustomobject]@{Path=$active;Origin='Checkpoint'})
    Assert ($script:VhdTestPaths.Count -eq 1) 'The same disk root is tested only once even when referenced more than once'
    $manyRoots=@(for($i=0;$i -lt 65;$i++){[pscustomobject]@{Path=(Join-Path $root ('test-root-'+$i+'.vhdx'));Origin='Fixture'}})
    $boundedTests=New-PcHyperVReport (Get-PcHyperVSelectedVm $script:VmId) Fixture;$script:VhdTestPaths.Clear()
    Read-PcHyperVVhdTests $boundedTests $manyRoots
    Assert ($script:VhdTestPaths.Count -eq 64 -and -not $boundedTests.Complete -and $boundedTests.Coverage[-1].Status -eq 'LIMIT') 'Native usability calls stop at the distinct-root cap with explicit partial coverage'
    $script:VhdTestMode='InUse';$inUse=Get-PcHyperVDiskReport $script:VmId -TestUsability
    Assert (-not $inUse.Complete -and @($inUse.Results|Where-Object {$_.Kind -eq 'Disk usability' -and $_.Status -eq 'UNKNOWN'}).Count -eq 2) 'In-use/access exceptions remain unknown rather than fabricated false results'
    $script:VhdTestMode='Malformed';$malformed=Get-PcHyperVDiskReport $script:VmId -TestUsability
    Assert (-not $malformed.Complete -and @($malformed.Results|Where-Object {$_.Kind -eq 'Disk usability' -and $_.Status -eq 'UNKNOWN'}).Count -eq 2) 'A string False cannot be coerced into a successful native Boolean test'
    $script:VhdTestMode='Mixed'

    Add-Type -TypeDefinition 'namespace ToolkitHyperVFixture { public enum ServiceStatus { Ok=2, ProtocolMismatch=32775, NoContact=32769, None=0 } public enum VlanMode { Access=1, Trunk=2 } public enum AclAction { Allow=1, Deny=2 } public enum AclDirection { Inbound=1, Outbound=2 } public enum SwitchType { External=2, Internal=1, Private=0 } }'
    function New-TestIntegrationStatus($Enabled,$Primary,$Secondary){[pscustomobject]@{Enabled=$Enabled;PrimaryOperationalStatus=$Primary;SecondaryOperationalStatus=$Secondary;PrimaryStatusDescription='Localized description, not a status token';SecondaryStatusDescription='Localized secondary description'}}
    $healthy=New-TestIntegrationStatus $true ([ToolkitHyperVFixture.ServiceStatus]::Ok) ([ToolkitHyperVFixture.ServiceStatus]::None)
    $parsed=Get-PcHyperVIntegrationInterpretation $healthy Running
    Assert ($parsed.Status -eq 'PASS' -and $parsed.Summary -eq 'Reported OK' -and $parsed.NextCheck -match 'symptoms persist') 'Enabled host-reported OK on a running VM has a scoped interpretation and follow-up'
    foreach($vmState in @('Off','Saved','SavedCritical','Paused','PausedCritical')){
        $parsed=Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 'NoContact' 'None') $vmState
        Assert ($parsed.Status -eq 'INFO' -and -not $parsed.Assessed -and $parsed.Summary -match 'Not assessed') 'Stopped/saved/paused VM contact is not mislabelled as guest failure'
    }
    Assert ((Get-PcHyperVIntegrationInterpretation $healthy Starting).Summary -match 'transitioning') 'VM transitions receive a wait-and-recheck explanation'
    Assert ((Get-PcHyperVIntegrationInterpretation $healthy RunningCritical).Status -eq 'WARNING') 'Critical VM state never receives a healthy-service verdict'
    Assert ((Get-PcHyperVIntegrationInterpretation $healthy 'UnrecognizedVmState').Status -eq 'UNKNOWN') 'Unrecognized VM states are not guessed'
    $parsed=Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus 'False' 'Error' 'None') Running
    Assert ($parsed.Status -eq 'INFO' -and $parsed.Summary -eq 'Disabled in host configuration') 'String False is parsed as configured disabled rather than a truthy enabled flag'
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $null 'Ok' 'None') Running).Status -eq 'UNKNOWN') 'Missing enabled state cannot be labelled OK'
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 'Ok' 'ProtocolMismatch') Running).Summary -eq 'Host/guest protocol mismatch') 'Protocol mismatch explains host/guest integration compatibility'
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true @('Ok','LostCommunication') 'None') Running).Status -eq 'WARNING') 'Multi-valued operational status cannot hide lost communication behind OK'
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 'Error' 'ProtocolMismatch') Running).Status -eq 'FAIL') 'An explicit service error takes precedence over a protocol warning'
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 'Degraded' 'None') Running).Status -eq 'WARNING') 'Degraded operation receives a review explanation'
    foreach($unknownStatus in @('UnknownVendorStatus','32775')){
        Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 'Ok' $unknownStatus) Running).Status -eq 'UNKNOWN') 'Unrecognized secondary names/codes block a green OK result'
    }
    Assert ((Get-PcHyperVIntegrationInterpretation (New-TestIntegrationStatus $true 2 0) Running).Status -eq 'UNKNOWN') 'Bare numeric status values are preserved rather than mapped using undocumented vendor codes'
    $onlyDescription=New-TestIntegrationStatus $true $null $null;$onlyDescription.PrimaryStatusDescription='OK'
    Assert ((Get-PcHyperVIntegrationInterpretation $onlyDescription Running).Status -eq 'UNKNOWN') 'English OK description text is never used as a substitute for missing operational values'
    $script:VmState='Running'
    $script:IntegrationEmpty=$false;$script:IntegrationDenied=$false
    function Get-VMIntegrationService {
        [CmdletBinding()]param($VM)
        Assert ($VM.Id -eq $script:VmId) 'Integration services are queried using the selected VM object'
        if($script:IntegrationDenied){throw 'Synthetic integration access denied'}
        if($script:IntegrationEmpty){return}
        [pscustomobject]@{Id='heartbeat';Name='Localized heartbeat name';Enabled=$true;PrimaryOperationalStatus=[ToolkitHyperVFixture.ServiceStatus]::Ok;PrimaryStatusDescription='Localized status';SecondaryOperationalStatus=[ToolkitHyperVFixture.ServiceStatus]::ProtocolMismatch;SecondaryStatusDescription='Localized protocol mismatch'}
        [pscustomobject]@{Id='guest-service';Name='Guest service';Enabled=$false;PrimaryOperationalStatus='NoContact';PrimaryStatusDescription='Localized no contact';SecondaryOperationalStatus='None'}
    }
    $integration=Get-PcHyperVIntegrationReport $script:VmId
    Assert (@($integration.Results|Where-Object {$_.Kind -eq 'Integration service' -and $_.Status -eq 'WARNING'}).Count -eq 1) 'Integration protocol mismatch is a reviewable operational enum, independent of localized descriptions'
    Assert (($integration.Results|Where-Object Status -eq 'WARNING').Data -match '"SecondaryOperationalStatus":"ProtocolMismatch"') 'Operational enum names remain readable in JSON evidence'
    Assert (@($integration.Results|Where-Object {$_.Kind -eq 'Integration service' -and $_.Status -eq 'INFO' -and $_.Data -match '"Enabled":false'}).Count -eq 1) 'Disabled service configuration is preserved without assuming a guest failure'
    Assert (($integration.Results|Where-Object Kind -eq 'Integration service')[0].Detail -match 'Running') 'Integration evidence includes the current VM state'
    Assert ($integration.IntegrationSummary.Reported -eq 2 -and $integration.IntegrationSummary.Warning -eq 1 -and $integration.IntegrationSummary.Disabled -eq 1) 'Structured summary distinguishes protocol warnings from intentionally disabled services'
    $finding=($integration.Results|Where-Object Kind -eq 'Integration service')[0]
    Assert ($finding.Summary -eq 'Host/guest protocol mismatch' -and $finding.NextCheck -match 'servicing' -and $finding.Data -match 'Localized protocol mismatch' -and $finding.Data -match 'NativeSecondaryOperationalStatus') 'Readable summary and next check preserve original descriptions and native status values'
    $script:IntegrationEmpty=$true;$emptyIntegration=Get-PcHyperVIntegrationReport $script:VmId
    Assert (-not $emptyIntegration.Complete) 'An empty integration inventory is unknown rather than healthy'
    $script:IntegrationEmpty=$false;$script:IntegrationDenied=$true;$deniedIntegration=Get-PcHyperVIntegrationReport $script:VmId
    Assert (-not $deniedIntegration.Complete -and $deniedIntegration.Coverage[0].Detail -match 'access denied') 'Integration access failure retains VM context with partial coverage'
    Assert ($deniedIntegration.IntegrationSummary.Reported -eq 0 -and $deniedIntegration.IntegrationSummary.UnknownSources -eq 1) 'A failed source cannot become an all-OK zero-service summary'
    $script:IntegrationDenied=$false

    $script:SwitchId=[guid]'22222222-3333-4444-5555-666666666666';$script:SwitchCalls=0;$script:ForeignAdapter=$false;$script:AclDenied=$false;$script:AclMany=$false;$script:WrongSwitch=$false
    $script:AdapterQueries=[Collections.Generic.List[string]]::new()
    function Get-VMNetworkAdapter {
        [CmdletBinding()]param($VM)
        Assert ($VM.Id -eq $script:VmId) 'Network inventory is scoped to the selected VM object'
        foreach($nic in @('nic-one','nic-two','nic-detached')){[pscustomobject]@{Id=$nic;VMId=$(if($script:ForeignAdapter -and $nic -eq 'nic-one'){$script:OtherId}else{$script:VmId});VMName='VM [literal]';Name='Duplicate adapter name';SwitchId=$(if($nic -eq 'nic-detached'){[guid]::Empty}else{$script:SwitchId});SwitchName='Switch [literal]';Status='Reported status';MacAddress='001122334455';IPAddresses=@('192.0.2.10')}}
    }
    function Get-VMNetworkAdapterVlan {
        [CmdletBinding()]param($VMNetworkAdapter)
        $script:AdapterQueries.Add('VLAN:'+ $VMNetworkAdapter.Id)
        [pscustomobject]@{OperationMode=[ToolkitHyperVFixture.VlanMode]::Trunk;NativeVlanId=20;AllowedVlanIdList='20,30';AccessVlanId=0}
    }
    function Get-VMNetworkAdapterAcl {
        [CmdletBinding()]param($VMNetworkAdapter)
        $script:AdapterQueries.Add('ACL:'+ $VMNetworkAdapter.Id)
        if($script:AclDenied -and $VMNetworkAdapter.Id -eq 'nic-two'){throw 'Synthetic ACL access denied'}
        if($VMNetworkAdapter.Id -eq 'nic-detached'){return}
        if($script:AclMany){foreach($i in 1..129){[pscustomobject]@{Direction='Inbound';Action='Allow';RemoteAddress=('192.0.2.'+$i);AclType='IPv4'}};return}
        [pscustomobject]@{Direction=[ToolkitHyperVFixture.AclDirection]::Inbound;Action=[ToolkitHyperVFixture.AclAction]::Deny;LocalAddress='Any';RemoteAddress='192.0.2.0/24';AclType='IPv4'}
    }
    function Get-VMSwitch {
        [CmdletBinding()]param([guid]$Id,$ComputerName)
        Assert ($Id -eq $script:SwitchId -and $ComputerName -eq 'HV-FIXTURE') 'Switch lookup uses its exact ID on the selected local host'
        $script:SwitchCalls++;[pscustomobject]@{Id=$(if($script:WrongSwitch){$script:OtherId}else{$Id});Name='Switch [literal]';SwitchType=[ToolkitHyperVFixture.SwitchType]::External;NetAdapterInterfaceDescription='Synthetic uplink';EmbeddedTeamingEnabled=$true}
    }
    $network=Get-PcHyperVNetworkReport $script:VmId
    Assert (@($network.Results|Where-Object Kind -eq 'Network adapter').Count -eq 3 -and @($network.Results|Where-Object Kind -eq VLAN).Count -eq 3) 'Networking report retains each adapter and VLAN configuration even with duplicate adapter names'
    Assert ($script:AdapterQueries -contains 'VLAN:nic-one' -and $script:AdapterQueries -contains 'VLAN:nic-two' -and $script:AdapterQueries -contains 'ACL:nic-detached') 'VLAN/ACL queries use individual adapter objects rather than ambiguous names'
    Assert ($script:SwitchCalls -eq 1 -and @($network.Results|Where-Object {$_.Kind -eq 'Virtual switch' -and $_.Status -eq 'WARNING'}).Count -eq 1) 'Shared switches are read once and disconnected adapters remain explicit observations'
    Assert (@($network.Results|Where-Object {$_.Kind -eq 'Adapter ACL' -and $_.Data -match 'StandardAclEntries'}).Count -eq 1) 'Zero standard ACL entries are preserved without claiming that all filtering is absent'
    Assert (@($network.Results|Where-Object {$_.Kind -eq 'Adapter ACL' -and $_.Data -match '"Action":"Deny"' -and $_.Data -match '"Direction":"Inbound"'}).Count -eq 2 -and @($network.Results|Where-Object {$_.Kind -eq 'VLAN' -and $_.Data -match '"OperationMode":"Trunk"'}).Count -eq 3) 'ACL actions/directions and VLAN modes retain readable enum names'
    $script:AclDenied=$true;$partialNetwork=Get-PcHyperVNetworkReport $script:VmId
    Assert (-not $partialNetwork.Complete -and @($partialNetwork.Results|Where-Object Kind -eq VLAN).Count -eq 3) 'Per-adapter ACL denial does not discard other network evidence'
    $script:AclDenied=$false;$script:ForeignAdapter=$true;$script:AdapterQueries.Clear();$foreign=Get-PcHyperVNetworkReport $script:VmId
    Assert (-not $foreign.Complete -and $script:AdapterQueries -notcontains 'VLAN:nic-one' -and $script:AdapterQueries -notcontains 'ACL:nic-one') 'An adapter attributed to another VM cannot trigger child queries'
    $script:ForeignAdapter=$false
    $script:WrongSwitch=$true;$wrongSwitch=Get-PcHyperVNetworkReport $script:VmId
    Assert (-not $wrongSwitch.Complete -and @($wrongSwitch.Results|Where-Object {$_.Kind -eq 'Virtual switch' -and $_.Status -eq 'INFO'}).Count -eq 0) 'A switch lookup returning a different ID is never accepted as attached-switch evidence'
    $script:WrongSwitch=$false;$script:AclMany=$true;$aclCap=Get-PcHyperVNetworkReport $script:VmId
    Assert (-not $aclCap.Complete -and @($aclCap.Results|Where-Object Kind -eq 'Adapter ACL').Count -eq 257) 'ACL caps retain 128 rules per connected adapter plus the explicit empty ACL observation'
    $script:AclMany=$false
    $expiredNetwork=New-PcHyperVReport (Get-PcHyperVSelectedVm $script:VmId) Fixture;$script:AdapterQueries.Clear()
    Read-PcHyperVAdapterSettings $expiredNetwork ([pscustomobject]@{Id='nic-one';Name='Fixture'}) VLAN ([pscustomobject]@{Elapsed=[pscustomobject]@{TotalSeconds=31}})
    Assert (-not $expiredNetwork.Complete -and $script:AdapterQueries.Count -eq 0) 'Expired network budget prevents further adapter queries'

    # Exercise routing for all new menu entries, sharing the normal read-only selector.
    $script:Choices.Clear();foreach($value in @('4','5','6','B')){$script:Choices.Enqueue($value)}
    $script:SavedOnlyFlags=[Collections.Generic.List[bool]]::new();$script:ReportKinds=[Collections.Generic.List[string]]::new()
    function Select-PcHyperVVm([switch]$SavedOnly){$script:SavedOnlyFlags.Add([bool]$SavedOnly);Get-PcHyperVSelectedVm $script:VmId}
    $originalReportViewer=${function:Show-PcHyperVReport}
    function Show-PcHyperVReport($Report){$script:ReportKinds.Add($Report.Kind)}
    $before=$script:Removed;Start-PcHyperVMenu
    Assert (($script:ReportKinds -join '|') -eq 'Virtual disk usability test|Guest integration services|VM networking' -and $script:SavedOnlyFlags -notcontains $true -and $script:Removed -eq $before) 'Options 4–6 route to the read-only reports with normal VM selection and no saved-state action'
    Set-Item Function:Show-PcHyperVReport $originalReportViewer
    $script:ViewCalls=0;$script:ViewedRow=$null
    function Show-PcMenu {
        param($Title,$Items,$State,[switch]$Filterable,$HeaderLines,$Commands)
        Assert ($HeaderLines.Count -eq 5 -and ($HeaderLines -join '|') -match 'Warning: 1') 'Integration view shows interpreted service counts in its header'
        $item=@($Items|Where-Object {$_.Data.Kind -eq 'Integration service' -and $_.Data.Status -eq 'WARNING'})[0]
        Assert ($item.Detail -match 'Host/guest protocol mismatch' -and $item.Detail -match 'servicing') 'Menu rows show interpretation and next check without opening raw JSON'
        $script:ViewCalls++;if($script:ViewCalls -eq 1){[pscustomobject]@{Action='Select';Item=$item}}else{[pscustomobject]@{Action='Back'}}
    }
    function Show-PcBrowserEvidence($Row,$Title){$script:ViewedRow=$Row}
    Show-PcHyperVReport $integration
    Assert (($script:ViewedRow.Data|ConvertFrom-Json).PrimaryStatusDescription -eq 'Localized status' -and $script:ViewedRow.NextCheck) 'Selecting parsed evidence retains the original report values and next check'

    $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/HyperV-Troubleshooting.ps1'))
    $published=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
    $embedded=($published -split '# BEGIN HYPERV TROUBLESHOOTING',2)[1] -split '# END HYPERV TROUBLESHOOTING',2
    Assert ($embedded[0].Replace("`r`n","`n").Trim() -ceq $source.Replace("`r`n","`n").Trim()) 'Published Hyper-V module matches maintained source'
    Assert ($published.Contains("'20' { Start-PcHyperVMenu }")) 'Hyper-V troubleshooting is wired into main menu 20'
    $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) 'Hyper-V source parses'
    $commands=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object {$_.GetCommandName()})
    Assert (@($commands|Where-Object {$_ -match '^(Start|Stop|Resume|Suspend|Restart|Checkpoint|Mount|Merge|Repair|Resize|Set)-VM|^(Remove-VMSnapshot|Remove-Item|Mount-VHD|Merge-VHD|Set-VHD|Resize-VHD)$'}).Count -eq 0) 'Module contains no lifecycle, checkpoint deletion or disk mutation commands'
    $tokens=$null;$errors=$null;$publishedAst=[Management.Automation.Language.Parser]::ParseInput($published,[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) 'Assembled toolkit syntax is valid'
    $export=$publishedAst.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Export-PcSearchResults'},$true)
    . ([scriptblock]::Create($export.Extent.Text))
    $script:ExportInputs=[Collections.Generic.Queue[string]]::new()
    function Read-PcInput($Prompt){$script:ExportInputs.Dequeue()}
    $out=Join-Path $root 'report.json';$script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out);Export-PcSearchResults $missing
    $saved=[IO.File]::ReadAllText($out)|ConvertFrom-Json
    Assert ($saved.VMId -eq $script:VmId.ToString() -and -not $saved.Complete -and $saved.Results.Count -eq $missing.Results.Count -and $saved.Coverage.Count -eq $missing.Coverage.Count) 'Shared JSON export preserves target identity, diagnostic evidence and partial coverage'
    $out=Join-Path $root 'integration.json';$script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out);Export-PcSearchResults $integration
    $saved=[IO.File]::ReadAllText($out)|ConvertFrom-Json
    Assert ($saved.IntegrationSummary.Warning -eq 1 -and @($saved.Results|Where-Object Summary -eq 'Host/guest protocol mismatch').Count -eq 1) 'JSON export preserves structured counts, parsed explanations and native evidence'
    $out=Join-Path $root 'integration.csv';$script:ExportInputs.Enqueue('CSV');$script:ExportInputs.Enqueue($out);Export-PcSearchResults $integration
    $saved=@(Import-Csv -LiteralPath $out)
    Assert (@($saved|Where-Object Kind -eq 'Integration summary').Count -eq 1) 'CSV retains a summary row even though top-level report metadata is JSON-only'
    Assert (@($saved|Where-Object {$_.Summary -eq 'Host/guest protocol mismatch' -and $_.NextCheck -match 'servicing'}).Count -eq 1) 'CSV exports parsed summary/next-check columns even when its first row is VM context'
    function Get-Command {param($Name,$ErrorAction);$null}
    $missingTest=New-PcHyperVReport ([pscustomobject]@{Id=$script:VmId;Name='Fixture'}) Fixture
    Read-PcHyperVVhdTests $missingTest @([pscustomobject]@{Path=$active;Origin='Active'})
    Assert (-not $missingTest.Complete -and $missingTest.Coverage[0].Detail -match 'unavailable') 'An unavailable Test-VHD remains explicit unknown coverage without installing anything'
    $failed=$false;try{Assert-PcHyperVCommands @('Get-VM')}catch{$failed=$_.Exception.Message -match 'Nothing was installed'}
    Assert $failed 'Missing Hyper-V dependencies are explained without automatic installation'
}finally{$env:COMPUTERNAME=$oldComputer;Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'All Hyper-V tests passed; mocked VMs only, no hypervisor changes performed.'
