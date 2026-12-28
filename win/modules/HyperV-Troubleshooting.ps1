# Local-host troubleshooting only. The sole write action is explicitly confirmed saved-state removal.
function Assert-PcHyperVCommands([string[]]$Names) {
    $missing=@($Names|Where-Object {-not (Get-Command -Name $_ -ErrorAction SilentlyContinue)})
    if($missing.Count){throw ('Missing Hyper-V/Windows commands: '+($missing -join ', ')+'. Install/enable the appropriate Hyper-V management tools separately. Nothing was installed.')}
}
function Get-PcHyperVHost {
    # Use the runtime identity, not an editable environment variable that could redirect a "local" query.
    [string][Environment]::MachineName
}
function Get-PcHyperVSelectedVm([guid]$Id) {
    Assert-PcHyperVCommands @('Get-VM')
    $hostName=Get-PcHyperVHost
    $rows=@(Get-VM -Id $Id -ComputerName $hostName -ErrorAction Stop)
    if($rows.Count -ne 1 -or [guid]$rows[0].Id -ne $Id){throw 'The selected VM is no longer uniquely available on this host. Select it again.'}
    # Do not let a moved VM or remote object silently change the target of an action.
    if([string]$rows[0].ComputerName -ine $hostName){throw 'The VM object does not identify this local host. Remote/cluster-owner substitution is not supported.'}
    $rows[0]
}
function Select-PcHyperVVm([switch]$SavedOnly) {
    Assert-PcHyperVCommands @('Get-VM')
    $hostName=Get-PcHyperVHost;$state=@{}
    while($true){
        $vms=@(Get-VM -ComputerName $hostName -ErrorAction Stop|Select-Object -First 501)
        if($vms.Count -gt 500){Write-Warning 'VM inventory is capped at 500 entries. Some VMs are not shown.';$vms=@($vms|Select-Object -First 500)}
        $items=@(foreach($vm in @($vms|Where-Object {-not $SavedOnly -or [string]$_.State -in @('Saved','SavedCritical')}|Sort-Object Name,Id)){
            [pscustomobject]@{Id=([guid]$vm.Id).ToString();Label=(ConvertTo-PcBrowserDisplayText ([string]$vm.State+' | '+$vm.Name));Detail=('VM ID: '+$vm.Id+' | Host: '+$vm.ComputerName);Data=$vm
                LabelParts=@([pscustomobject]@{Text=([string]$vm.State+' | ');Color=$(if([string]$vm.State -in @('Saved','SavedCritical')){'Yellow'}else{'Cyan'})},[pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText $vm.Name);Color='White'})}
        })
        $choice=Show-PcMenu -Title 'Windows > Hyper-V > Select VM' -Items $items -State $state -Filterable -Refreshable -HeaderLines @("Local host: $hostName",$(if($SavedOnly){'Saved-state removal: only VMs currently reported as Saved or SavedCritical are shown.'}else{'Read-only inventory. Select a VM by arrows + Enter or its number.'})) -EmptyMessage 'No eligible VMs visible. Check host, state and Hyper-V permissions; R refreshes.'
        switch($choice.Action){'Back'{return $null}'Refresh'{continue}'Select'{return (Get-PcHyperVSelectedVm ([guid]$choice.Item.Id))}}
    }
}
function New-PcHyperVReport($Vm,[string]$Kind) {
    [pscustomobject]@{Kind=$Kind;Host=(Get-PcHyperVHost);VMId=([guid]$Vm.Id).ToString();VMName=[string]$Vm.Name;CapturedUtc=[datetime]::UtcNow.ToString('o');Complete=$true
        Results=[Collections.Generic.List[object]]::new();Coverage=[Collections.Generic.List[object]]::new()
        Note='Local-host evidence, not an atomic snapshot or a definitive root cause. VM migration, state changes, permissions and event retention can affect coverage. No VM start/stop, checkpoint creation/deletion, disk repair, mounting or merging is performed. Saved-state removal is a separate confirmed action.'}
}
function Add-PcHyperVEvidence($Report,[string]$Kind,[string]$Status,[string]$Name,[string]$Source,$Data,[string]$Detail='') {
    $Report.Results.Add([pscustomobject]@{Kind=$Kind;Status=$Status;Name=$Name;Source=$Source;Data=($Data|ConvertTo-Json -Depth 7 -Compress);Detail=$Detail})
}
function Add-PcHyperVCoverage($Report,[string]$Source,[string]$Status,[string]$Detail) {
    if($Status -ne 'READ'){$Report.Complete=$false}
    $Report.Coverage.Add([pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail})
}
function Test-PcHyperVEventIdentity([string]$Xml,[guid]$Id) {
    # Match GUID values from structured event data, never localized message text or a VM-name substring.
    $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($Xml),$settings)
    try{
        $doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader)
        foreach($node in $doc.SelectNodes('//*[local-name()="EventData"]/* | //*[local-name()="UserData"]//*[not(*)] | //*[local-name()="UserData"]//@*')){
            $candidate=[guid]::Empty
            if([guid]::TryParse($node.InnerText.Trim(),[ref]$candidate) -and $candidate -eq $Id){return $true}
        }
    }finally{$reader.Dispose()}
    return $false
}
function Get-PcHyperVFailureReport([guid]$Id,[ValidateRange(1,168)][int]$Hours=24) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'VM failure diagnostics'
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,ComputerName,State,Status,OperationalStatus,PrimaryStatusDescription,SecondaryStatusDescription,Generation,Version,Path,ConfigurationLocation,SnapshotFileLocation,SmartPagingFilePath,MemoryAssigned,ProcessorCount,Uptime) 'Reported state/status and paths; no failure cause is inferred from state alone.'
    try{
        Add-PcHyperVEvidence $report 'Service' 'INFO' 'Virtual Machine Management' 'vmms' (Get-Service -Name vmms -ErrorAction Stop|Select-Object Name,Status,StartType) 'Status only; no service action.'
    }catch{Add-PcHyperVCoverage $report 'vmms' 'UNKNOWN' $_.Exception.Message}
    foreach($log in @('Microsoft-Windows-Hyper-V-VMMS/Admin','Microsoft-Windows-Hyper-V-Worker/Admin')){
        try{
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$log;StartTime=(Get-Date).AddHours(-$Hours)} -MaxEvents 201 -ErrorAction Stop)
            if($events.Count -gt 200){Add-PcHyperVCoverage $report $log 'LIMIT' 'Only the newest 200 events in this host log are inspected. Older VM-specific events may be omitted.'}
            $matched=0;$context=0
            foreach($event in @($events|Select-Object -First 200)){
                try{
                    $xml=$event.ToXml();if($xml.Length -gt 64KB){throw 'Event XML exceeds 64 KiB; not parsed.'}
                    $isVm=Test-PcHyperVEventIdentity $xml $Id
                    if(-not $isVm -and ($event.Level -notin @(1,2,3) -or $context -ge 20)){continue}
                    $scope=if($isVm){$matched++;'VM GUID match'}else{$context++;'HOST CONTEXT - not attributed to selected VM'}
                    $message='';try{$message=[string]$event.Message}catch{Add-PcHyperVCoverage $report $log 'UNKNOWN' ('Message formatting failed for record '+$event.RecordId)}
                    if($message.Length -gt 16KB){$message=$message.Substring(0,16KB)+' [TRUNCATED]';Add-PcHyperVCoverage $report $log 'LIMIT' 'Formatted message truncated at 16 KiB.'}
                    $status=if($event.Level -in @(1,2)){'FAIL'}elseif($event.Level -eq 3){'WARNING'}else{'INFO'}
                    Add-PcHyperVEvidence $report 'Event' $status ($scope+' | Event '+$event.Id) $log ([ordered]@{Scope=$scope;EventId=$event.Id;RecordId=$event.RecordId;TimeUtc=$event.TimeCreated.ToUniversalTime().ToString('o');Provider=$event.ProviderName;Level=$event.Level;Message=$message;Xml=$xml}) 'Event severity is historical evidence, not proof of a current VM failure or a diagnosis.'
                }catch{Add-PcHyperVCoverage $report $log 'UNKNOWN' ('Record '+$event.RecordId+': '+$_.Exception.Message)}
            }
            Add-PcHyperVCoverage $report $log 'READ' ("Last $Hours hours; VM GUID matches: $matched; unassigned host warnings/errors: $context. No matches does not prove absence of VM failures.")
        }catch{
            if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){Add-PcHyperVCoverage $report $log 'READ' "No retained events matched the $Hours-hour query; not proof of no failures."}
            else{Add-PcHyperVCoverage $report $log 'UNKNOWN' $_.Exception.Message}
        }
    }
    $report
}
function Get-PcHyperVDiskPath([string]$Path) {
    if(-not [IO.Path]::IsPathRooted($Path) -or $Path.StartsWith('\\')){throw 'Relative/SMB/device disk paths are outside local disk inspection scope.'}
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and $Path -notmatch '^[A-Za-z]:[\\/]'){throw 'Only fully qualified local drive paths are inspected.'}
    [IO.Path]::GetFullPath($Path)
}
function Read-PcHyperVDiskChain($Report,[string]$Path,[string]$Origin,$Watch) {
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$depth=0
    while($Path){
        if($depth -ge 32 -or $Report.Results.Count -ge 2000 -or $Watch.Elapsed.TotalSeconds -ge 30){Add-PcHyperVCoverage $Report $Origin 'LIMIT' 'Disk collection capped at 32 parents per chain, 2,000 findings and a 30-second budget checked between calls.';return}
        try{$full=Get-PcHyperVDiskPath $Path}catch{Add-PcHyperVCoverage $Report $Path 'UNKNOWN' $_.Exception.Message;return}
        if(-not $seen.Add($full)){Add-PcHyperVEvidence $Report 'Disk chain' 'FAIL' 'Parent cycle' $full $Origin 'A repeated path was observed; no repair attempted.';Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Cycle prevents chain traversal.';return}
        try{
            $item=Get-Item -LiteralPath $full -Force -ErrorAction Stop
            if($item.PSIsContainer){throw 'Disk path is a directory.'}
            $disks=@(Get-VHD -Path $full -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
            if($disks.Count -ne 1){throw 'Expected exactly one virtual disk metadata result.'};$disk=$disks[0]
            Add-PcHyperVEvidence $Report 'Disk chain' 'INFO' ($Origin+' | depth '+$depth) $full ($disk|Select-Object Path,VhdFormat,VhdType,FileSize,Size,ParentPath,DiskIdentifier,Attached) 'Metadata only; chain accessibility is not guest filesystem integrity or proof that a merge is safe.'
            try{
                if(Get-Command Get-Volume -ErrorAction SilentlyContinue){
                    $volume=Get-Volume -FilePath $full -ErrorAction Stop|Select-Object Path,FileSystemLabel,FileSystem,Size,SizeRemaining,HealthStatus
                    Add-PcHyperVEvidence $Report 'Storage' 'INFO' 'Containing volume' $full $volume 'Reported free space is a snapshot, not an estimate of merge/checkpoint requirements.'
                }else{Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Get-Volume unavailable; free space not determined.'}
            }catch{Add-PcHyperVCoverage $Report $full 'UNKNOWN' ('Volume/free space: '+$_.Exception.Message)}
            $parent=[string]$disk.ParentPath
            if([string]$disk.VhdType -eq 'Differencing' -and -not $parent){Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Differencing disk has no reported parent; chain cannot be verified.';return}
            if($parent -and -not [IO.Path]::IsPathRooted($parent)){$parent=Join-Path ([IO.Path]::GetDirectoryName($full)) $parent}
            $Path=$parent;$depth++
        }catch{
            $status=if($_.CategoryInfo.Category -eq 'ObjectNotFound'){'FAIL'}else{'UNKNOWN'}
            Add-PcHyperVEvidence $Report 'Disk chain' $status ('Cannot inspect '+$Origin) $full $null $_.Exception.Message
            Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Could not continue this chain; missing, in-use, permissions and metadata errors require investigation.';return
        }
    }
}
function Test-PcHyperVReadBudget($Report,$Watch,[string]$Source) {
    if($Watch.Elapsed.TotalSeconds -ge 30 -or $Report.Results.Count -ge 2000){Add-PcHyperVCoverage $Report $Source 'LIMIT' '30-second budget or 2,000 findings reached; checked between native calls.';return $false}
    return $true
}
function Read-PcHyperVVhdTests($Report,$Roots) {
    if(-not (Get-Command Test-VHD -ErrorAction SilentlyContinue)){Add-PcHyperVCoverage $Report 'Test-VHD' 'UNKNOWN' 'Test-VHD is unavailable; metadata findings are retained. Nothing was installed.';return}
    $watch=[Diagnostics.Stopwatch]::StartNew();$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try{
        foreach($root in $Roots){
            if(-not (Test-PcHyperVReadBudget $Report $watch 'Test-VHD')){return}
            try{$full=Get-PcHyperVDiskPath $root.Path}catch{Add-PcHyperVCoverage $Report ([string]$root.Path) 'UNKNOWN' $_.Exception.Message;continue}
            if($seen.Contains($full)){continue}
            if($seen.Count -ge 64){Add-PcHyperVCoverage $Report 'Test-VHD' 'LIMIT' 'Usability testing capped at 64 distinct active/checkpoint disk roots.';return}
            $null=$seen.Add($full)
            try{
                # Test leaf roots once; the cmdlet determines usability of their disk chains.
                $result=@(Test-VHD -Path $full -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
                if($result.Count -ne 1 -or $result[0] -isnot [bool]){throw 'Test-VHD did not return one Boolean result; usability is unknown.'}
                $status=if($result[0]){'INFO'}else{'FAIL'}
                Add-PcHyperVEvidence $Report 'Disk usability' $status ('Test-VHD | '+$root.Origin) $full ([ordered]@{NativeResult=$result[0];Host=(Get-PcHyperVHost);Origin=$root.Origin}) $(if($result[0]){'Test-VHD returned true: usable under these test conditions. This does not certify guest filesystem integrity or safe repair/merge.'}else{'Test-VHD returned false: not usable under these test conditions. This does not by itself identify corruption or its cause.'})
                Add-PcHyperVCoverage $Report $full 'READ' 'Native Test-VHD completed; no mounting, repair, persistent-reservation test or VM state change requested.'
            }catch{
                Add-PcHyperVEvidence $Report 'Disk usability' 'UNKNOWN' ('Test-VHD | '+$root.Origin) $full $null $_.Exception.Message
                Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Test-VHD could not complete. In-use, access, availability and metadata errors require investigation; no Boolean result was inferred.'
            }
        }
        if(-not $seen.Count){Add-PcHyperVCoverage $Report 'Test-VHD' 'UNKNOWN' 'No eligible local VHD paths were available for usability testing.'}
    }finally{$watch.Stop()}
}
function Get-PcHyperVDiskReport {
    param([guid]$Id,[switch]$TestUsability)
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Disk and checkpoint inspection';$watch=[Diagnostics.Stopwatch]::StartNew();$roots=[Collections.Generic.List[object]]::new()
    Assert-PcHyperVCommands @('Get-VMHardDiskDrive','Get-VMSnapshot','Get-VHD')
    try{
        $drives=@(Get-VMHardDiskDrive -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($drives.Count -gt 128){Add-PcHyperVCoverage $report 'Active disks' 'LIMIT' 'Active attachments capped at 128.'}
        foreach($drive in @($drives|Select-Object -First 128)){
            Add-PcHyperVEvidence $report 'Attachment' 'INFO' 'Active disk' 'Get-VMHardDiskDrive' ($drive|Select-Object Path,DiskNumber,ControllerType,ControllerNumber,ControllerLocation)
            if($drive.Path){$roots.Add([pscustomobject]@{Path=$drive.Path;Origin='Active disk'})}else{Add-PcHyperVCoverage $report 'Pass-through disk' 'UNKNOWN' 'Attachment has no VHD path. Physical/pass-through disks are not inspected.'}
        }
        Add-PcHyperVCoverage $report 'Active disks' 'READ' ('Loaded attachments: '+$drives.Count)
    }catch{Add-PcHyperVCoverage $report 'Active disks' 'UNKNOWN' $_.Exception.Message}
    try{
        $checkpoints=@(Get-VMSnapshot -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($checkpoints.Count -gt 128){Add-PcHyperVCoverage $report 'Checkpoints' 'LIMIT' 'Checkpoint inventory capped at 128.'}
        foreach($checkpoint in @($checkpoints|Select-Object -First 128)){
            if($watch.Elapsed.TotalSeconds -ge 30){Add-PcHyperVCoverage $report 'Checkpoints' 'LIMIT' '30-second budget reached between calls.';break}
            Add-PcHyperVEvidence $report 'Checkpoint' 'INFO' $checkpoint.Name 'Get-VMSnapshot' ($checkpoint|Select-Object Id,Name,SnapshotType,CreationTime,ParentSnapshotId,ParentSnapshotName)
            try{
                $checkpointDrives=@(Get-VMHardDiskDrive -VMSnapshot $checkpoint -ErrorAction Stop|Select-Object -First 129)
                if($checkpointDrives.Count -gt 128){Add-PcHyperVCoverage $report ([string]$checkpoint.Id) 'LIMIT' 'Checkpoint disk attachments capped at 128.'}
                foreach($drive in @($checkpointDrives|Select-Object -First 128)){
                    if($roots.Count -ge 256){Add-PcHyperVCoverage $report 'Checkpoint disks' 'LIMIT' 'Disk roots capped at 256.';break}
                    if($drive.Path){$roots.Add([pscustomobject]@{Path=$drive.Path;Origin=('Checkpoint '+$checkpoint.Id)})}else{Add-PcHyperVCoverage $report 'Checkpoint disk' 'UNKNOWN' 'Attachment has no VHD path.'}
                }
            }catch{Add-PcHyperVCoverage $report ([string]$checkpoint.Id) 'UNKNOWN' $_.Exception.Message}
        }
        Add-PcHyperVCoverage $report 'Checkpoints' 'READ' ('Loaded checkpoints: '+$checkpoints.Count)
    }catch{Add-PcHyperVCoverage $report 'Checkpoints' 'UNKNOWN' $_.Exception.Message}
    foreach($root in $roots){Read-PcHyperVDiskChain $report $root.Path $root.Origin $watch}
    $watch.Stop()
    if($TestUsability){$report.Kind='Virtual disk usability test';Read-PcHyperVVhdTests $report $roots}
    $report
}
function Get-PcHyperVIntegrationReport([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Guest integration services'
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,State,Status,Generation,Version) 'Guest service readiness depends on VM state and guest support; host-side observations do not establish guest health.'
    try{
        Assert-PcHyperVCommands @('Get-VMIntegrationService')
        $services=@(Get-VMIntegrationService -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($services.Count -gt 128){Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'LIMIT' 'Integration service inventory capped at 128 entries.'}
        foreach($service in @($services|Select-Object -First 128)){
            $status=if([string]$service.SecondaryOperationalStatus -eq 'ProtocolMismatch'){'WARNING'}else{'INFO'}
            Add-PcHyperVEvidence $report 'Integration service' $status $service.Name 'Get-VMIntegrationService' ($service|Select-Object Id,Name,Enabled,@{Name='PrimaryOperationalStatus';Expression={[string]$_.PrimaryOperationalStatus}},@{Name='SecondaryOperationalStatus';Expression={[string]$_.SecondaryOperationalStatus}},PrimaryStatusDescription,SecondaryStatusDescription) ('Reported host-side status only. Disabled services may be intentional. VM state: '+[string]$vm.State+'. A stopped/saved VM may not provide live guest readiness.')
        }
        if(-not $services.Count){Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'UNKNOWN' 'No integration services returned; check guest support, permissions and VM state. No healthy status inferred.'}
        else{Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'READ' ('Loaded services: '+[math]::Min(128,$services.Count)+'. Localized status descriptions are preserved; ProtocolMismatch is an operational enum value, not a message-text match.')}
    }catch{Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'UNKNOWN' $_.Exception.Message}
    $report
}
function Read-PcHyperVAdapterSettings($Report,$Adapter,[ValidateSet('VLAN','ACL')][string]$Kind,$Watch) {
    $source=$Kind+' | Adapter ID: '+[string]$Adapter.Id
    if(-not (Test-PcHyperVReadBudget $Report $Watch $source)){return}
    try{
        if($Kind -eq 'VLAN'){
            Assert-PcHyperVCommands @('Get-VMNetworkAdapterVlan')
            $rows=@(Get-VMNetworkAdapterVlan -VMNetworkAdapter $Adapter -ErrorAction Stop|Select-Object -First 2)
            if($rows.Count -ne 1){throw 'Expected one VLAN configuration for this adapter; configuration is unknown.'}
            Add-PcHyperVEvidence $Report 'VLAN' 'INFO' $Adapter.Name $source ($rows[0]|Select-Object @{Name='OperationMode';Expression={[string]$_.OperationMode}},AccessVlanId,NativeVlanId,AllowedVlanIdList,@{Name='PrivateVlanMode';Expression={[string]$_.PrivateVlanMode}},PrimaryVlanId,SecondaryVlanId,SecondaryVlanIdList) 'Configured host-side VLAN settings; physical switch trunk/access configuration is not verified.'
        }else{
            Assert-PcHyperVCommands @('Get-VMNetworkAdapterAcl')
            $rows=@(Get-VMNetworkAdapterAcl -VMNetworkAdapter $Adapter -ErrorAction Stop|Select-Object -First 129)
            if($rows.Count -gt 128){Add-PcHyperVCoverage $Report $source 'LIMIT' 'Standard adapter ACLs capped at 128 entries.'}
            foreach($row in @($rows|Select-Object -First 128)){
                if(-not (Test-PcHyperVReadBudget $Report $Watch $source)){return}
                Add-PcHyperVEvidence $Report 'Adapter ACL' 'INFO' $Adapter.Name $source ($row|Select-Object @{Name='Direction';Expression={[string]$_.Direction}},@{Name='Action';Expression={[string]$_.Action}},LocalAddress,RemoteAddress,@{Name='AclType';Expression={[string]$_.AclType}}) 'Standard adapter ACL observation only. No effective filtering/allow verdict is inferred.'
            }
            if(-not $rows.Count){Add-PcHyperVEvidence $Report 'Adapter ACL' 'INFO' $Adapter.Name $source ([ordered]@{StandardAclEntries=0}) 'No standard adapter ACL entries returned. Extended ACLs, switch extensions and host/guest/upstream firewalls are outside this query.'}
        }
        Add-PcHyperVCoverage $Report $source 'READ' 'Queried the selected adapter object, not an adapter-name/wildcard lookup.'
    }catch{Add-PcHyperVCoverage $Report $source 'UNKNOWN' $_.Exception.Message}
}
function Get-PcHyperVNetworkReport([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'VM networking';$watch=[Diagnostics.Stopwatch]::StartNew();$switches=[Collections.Generic.HashSet[guid]]::new()
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,State,Status) 'Host-side configuration snapshot. Guest-reported IPs are not actively probed or validated.'
    try{
        Assert-PcHyperVCommands @('Get-VMNetworkAdapter')
        $adapters=@(Get-VMNetworkAdapter -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($adapters.Count -gt 128){Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'LIMIT' 'VM adapter inventory capped at 128 entries.'}
        if(-not $adapters.Count){Add-PcHyperVEvidence $report 'Network adapter' 'INFO' 'No adapters returned' 'Get-VMNetworkAdapter' ([ordered]@{ReturnedAdapters=0}) 'No VM adapters returned by this host query; review intended VM configuration. No guest connectivity verdict is inferred.'}
        foreach($adapter in @($adapters|Select-Object -First 128)){
            if(-not (Test-PcHyperVReadBudget $report $watch 'VM networking')){break}
            $adapterVm=[guid]::Empty
            if(-not [guid]::TryParse([string]$adapter.VMId,[ref]$adapterVm) -or $adapterVm -ne $Id){Add-PcHyperVCoverage $report ([string]$adapter.Id) 'UNKNOWN' 'Adapter VM identity is missing or differs from selected VM; child queries skipped.';continue}
            $source='Adapter ID: '+[string]$adapter.Id
            Add-PcHyperVEvidence $report 'Network adapter' 'INFO' $adapter.Name $source ($adapter|Select-Object Id,VMId,VMName,Name,SwitchId,SwitchName,Connected,Status,MacAddress,DynamicMacAddressEnabled,IPAddresses,IsLegacy,IsManagementOs) 'Reported guest IPs can be stale/unavailable. Adapter status and switch attachment do not prove end-to-end connectivity.'
            Read-PcHyperVAdapterSettings $report $adapter VLAN $watch
            Read-PcHyperVAdapterSettings $report $adapter ACL $watch
            if(-not (Test-PcHyperVReadBudget $report $watch $source)){break}
            $switchId=[guid]::Empty
            if(-not [guid]::TryParse([string]$adapter.SwitchId,[ref]$switchId) -or $switchId -eq [guid]::Empty){
                Add-PcHyperVEvidence $report 'Virtual switch' 'WARNING' $adapter.Name $source ([ordered]@{SwitchId=[string]$adapter.SwitchId;SwitchName=$adapter.SwitchName}) 'No usable switch ID was reported. Adapter may be disconnected or switch information unavailable; detachment may be intentional.';continue
            }
            if(-not $switches.Add($switchId)){continue}
            try{
                Assert-PcHyperVCommands @('Get-VMSwitch')
                $found=@(Get-VMSwitch -Id $switchId -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
                if($found.Count -ne 1 -or [guid]$found[0].Id -ne $switchId){throw 'Expected exactly the attached switch ID on this host.'}
                Add-PcHyperVEvidence $report 'Virtual switch' 'INFO' $found[0].Name ('Switch ID: '+$switchId) ($found[0]|Select-Object Id,Name,@{Name='SwitchType';Expression={[string]$_.SwitchType}},NetAdapterInterfaceDescription,NetAdapterInterfaceDescriptions,NetAdapterInterfaceGuid,IovEnabled,EmbeddedTeamingEnabled) 'Switch metadata only. Physical uplink health, extensions, host/guest firewalls and upstream configuration are not tested.'
            }catch{Add-PcHyperVCoverage $report ('Switch ID: '+$switchId) 'UNKNOWN' $_.Exception.Message}
        }
        Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'READ' ('Loaded VM adapters: '+[math]::Min(128,$adapters.Count)+'. No guest IP probes, scans or configuration changes performed.')
    }catch{Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'UNKNOWN' $_.Exception.Message}finally{$watch.Stop()}
    $report
}
function Invoke-PcHyperVRemoveSavedState {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='Medium')]
    param([Parameter(Mandatory=$true)][guid]$Id)
    Assert-PcHyperVCommands @('Get-VM','Remove-VMSavedState')
    Assert-PcMaintenanceAdmin
    $vm=Get-PcHyperVSelectedVm $Id
    $initialState=[string]$vm.State
    if($initialState -notin @('Saved','SavedCritical')){throw 'Saved-state removal is restricted to VMs currently in Saved or SavedCritical state. Nothing was changed.'}
    $hostName=Get-PcHyperVHost
    $displayName=ConvertTo-PcBrowserDisplayText $vm.Name
    if(-not $PSCmdlet.ShouldProcess(("$hostName | $displayName | $Id"),'Remove saved memory/device state; unsaved guest work will be lost')){return}
    Write-Host ("Host: $hostName`nVM: $displayName`nVM ID: $Id`nState: $($vm.State)`nCommand: Remove-VMSavedState -VM <selected VM object> -Confirm") -ForegroundColor Yellow
    Write-Host 'This discards saved memory/device state and unsaved guest work. It does not roll back virtual disks. No VM will be started automatically.' -ForegroundColor Yellow
    if((Read-Host 'Type the full VM ID to continue; Enter cancels').Trim() -ine $Id.ToString()){return}
    # Re-resolve by immutable identity after confirmation, never by wildcard/name.
    $fresh=Get-PcHyperVSelectedVm $Id
    if([string]$fresh.State -ne $initialState){throw 'VM state changed during confirmation; nothing was changed. Refresh and investigate.'}
    Remove-VMSavedState -VM $fresh -Confirm -ErrorAction Stop
    $result=[ordered]@{Host=$hostName;VMName=$fresh.Name;VMId=$Id.ToString();Operation='Remove-VMSavedState';FinishedUtc=[datetime]::UtcNow.ToString('o');StateBefore=$initialState;StateAfter='UNKNOWN';Status='UNKNOWN';Detail='Native command returned; post-state is not yet verified.'}
    try{$after=Get-PcHyperVSelectedVm $Id;$result.StateAfter=[string]$after.State;$result.Status=if([string]$after.State -in @('Saved','SavedCritical')){'WARNING'}else{'INFO'};$result.Detail='Observed post-command state only; native confirmation may have been declined. This is not a VM health verdict.'}catch{$result.Detail=$_.Exception.Message}
    [pscustomobject]$result
}
function Show-PcHyperVReport($Report) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i];[pscustomobject]@{
                Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($row.Status+' | '+$row.Kind+' | '+$row.Name));Detail=(ConvertTo-PcBrowserDisplayText $row.Source);SearchText=($row.Data+' '+$row.Detail);Data=$row
                LabelParts=@([pscustomobject]@{Text=($row.Status+' | ');Color=$(switch($row.Status){'FAIL'{'Red'}'WARNING'{'Yellow'}'UNKNOWN'{'DarkGray'}default{'Cyan'}})},[pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText ($row.Kind+' | '+$row.Name));Color='White'})
            }
        })
        $choice=Show-PcMenu -Title ('Hyper-V > '+$Report.Kind) -Items $items -State $state -Filterable -HeaderLines @("Host: $($Report.Host) | VM: $($Report.VMName) | ID: $($Report.VMId)","Complete collection: $($Report.Complete) | Findings: $($items.Count)",'Reported status/configuration is not a definitive root cause or proof of guest health.') -Commands @{E='Export JSON/CSV';C='Coverage and limitations'}
        switch($choice.Action){'Back'{return}'Select'{Show-PcBrowserEvidence $choice.Item.Data 'Hyper-V evidence'}'Command'{switch($choice.Command){'E'{try{Export-PcSearchResults $Report}catch{Write-Warning $_.Exception.Message};Wait-PcMenuReturn}'C'{Show-PcBrowserEvidence ([pscustomobject]@{Note=$Report.Note;Coverage=($Report.Coverage|ConvertTo-Json -Depth 4)}) 'Hyper-V coverage'}}}}
    }
}
function Start-PcHyperVMenu {
    $state=@{}
    while($true){
        $menu=@(New-PcMenuItem '1' 'VM failure diagnostics' 'Check' 'VMMS/Worker events and VM status; last 24 hours';New-PcMenuItem '2' 'Disk and checkpoint-chain inspection' 'Check' 'Read-only metadata, parent chains and free space';New-PcMenuItem '3' 'Remove saved state' 'Change' 'Discards unsaved guest work; VM ID and native confirmation required';New-PcMenuItem '4' 'Virtual disk usability test (Test-VHD)' 'Check' 'Read-only native usability checks; not a guest filesystem test';New-PcMenuItem '5' 'Guest integration services' 'Check' 'Reported service, protocol and VM-state context';New-PcMenuItem '6' 'VM networking report' 'Check' 'Adapters, switches, VLANs and standard ACLs; no IP probes')
        $answer=Read-PcCategoryMenu 'Windows > Hyper-V' $menu $state 'Local host only. Diagnostics plus explicitly confirmed saved-state removal; no VM lifecycle or checkpoint controls.'
        if($null -eq $answer -or $answer -in @('B','0')){return}
        try{
            if($answer -notin @('1','2','3','4','5','6')){continue}
            $vm=Select-PcHyperVVm -SavedOnly:($answer -eq '3');if(-not $vm){continue}
            switch($answer){'1'{Show-PcHyperVReport (Get-PcHyperVFailureReport ([guid]$vm.Id))}'2'{Show-PcHyperVReport (Get-PcHyperVDiskReport ([guid]$vm.Id))}'3'{Invoke-PcHyperVRemoveSavedState -Id ([guid]$vm.Id)|Format-List *|Out-Host;Wait-PcMenuReturn}'4'{Show-PcHyperVReport (Get-PcHyperVDiskReport ([guid]$vm.Id) -TestUsability)}'5'{Show-PcHyperVReport (Get-PcHyperVIntegrationReport ([guid]$vm.Id))}'6'{Show-PcHyperVReport (Get-PcHyperVNetworkReport ([guid]$vm.Id))}}
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
