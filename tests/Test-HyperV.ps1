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
    function Get-Command {param($Name,$ErrorAction);$null}
    $failed=$false;try{Assert-PcHyperVCommands @('Get-VM')}catch{$failed=$_.Exception.Message -match 'Nothing was installed'}
    Assert $failed 'Missing Hyper-V dependencies are explained without automatic installation'
}finally{$env:COMPUTERNAME=$oldComputer;Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'All Hyper-V tests passed; mocked VMs only, no hypervisor changes performed.'
