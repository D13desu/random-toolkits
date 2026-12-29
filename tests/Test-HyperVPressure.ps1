$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
. (Join-Path $PSScriptRoot '../win/modules/HyperV-Troubleshooting.ps1')
. (Join-Path $PSScriptRoot '../win/modules/HyperV-Pressure.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function New-RawDisk($Tick){[pscustomobject]@{Name='C:';Frequency_PerfTime=1000L;Timestamp_PerfTime=(1000L+$Tick*1000L);DiskReadBytesPersec=($Tick*1MB);DiskWriteBytesPersec=($Tick*2MB);AvgDisksecPerRead=($Tick*2L);AvgDisksecPerRead_Base=($Tick*2L);AvgDisksecPerWrite=($Tick*4L);AvgDisksecPerWrite_Base=($Tick*4L);CurrentDiskQueueLength=2L}}
$root=Join-Path ([IO.Path]::GetTempPath()) ('hyperv-pressure-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($root)
try{
    $definition=@{AvgDisksecPerRead=$true;AvgDisksecPerWrite=$true;DiskReadBytesPersec=$true;DiskWriteBytesPersec=$true}
    $before=New-RawDisk 0;$after=New-RawDisk 1;$metrics=ConvertFrom-PcHyperVPressureDiskSample $after $before $definition
    Assert ($metrics.ReadRate.Value -eq 1 -and $metrics.WriteRate.Value -eq 2 -and $metrics.ReadLatency.Value -eq 1 -and $metrics.WriteLatency.Value -eq 1) 'Raw performance-clock intervals produce correct MiB/s and millisecond values'
    $after.Timestamp_PerfTime=3000L;$metrics=ConvertFrom-PcHyperVPressureDiskSample $after $before $definition
    Assert ($metrics.ReadRate.Value -eq 0.5 -and $metrics.ReadLatency.Value -eq 1) 'Throughput uses actual provider elapsed time; latency uses completed-operation count'
    $warm=ConvertFrom-PcHyperVPressureDiskSample (New-RawDisk 0) $null $definition
    Assert ($warm.ReadRate.State -eq 'Warmup' -and $null -eq $warm.ReadLatency.Value) 'Initial sample is warm-up rather than measured zero'
    $idle=New-RawDisk 0;$idle.Timestamp_PerfTime=2000L;$metrics=ConvertFrom-PcHyperVPressureDiskSample $idle $before $definition
    Assert ($metrics.ReadRate.Value -eq 0 -and $metrics.ReadRate.State -eq 'Available' -and $metrics.ReadLatency.State -eq 'Idle' -and $null -eq $metrics.ReadLatency.Value) 'Measured zero throughput differs from undefined idle latency'
    $reset=New-RawDisk 1;$reset.AvgDisksecPerRead=-1L;$metrics=ConvertFrom-PcHyperVPressureDiskSample $reset $before $definition
    Assert ($metrics.ReadLatency.State -eq 'Unavailable' -and $metrics.WriteLatency.State -eq 'Available') 'Malformed/reset counter leaves the affected metric unavailable without losing other measurements'
    $metrics=ConvertFrom-PcHyperVPressureDiskSample $before $before $definition
    Assert ($metrics.ReadRate.State -eq 'Unavailable' -and $null -eq $metrics.ReadRate.Value) 'Nonadvancing raw clocks do not produce zero or divide-by-zero'
    $wrong=@{AvgDisksecPerRead=$false;AvgDisksecPerWrite=$true;DiskReadBytesPersec=$true;DiskWriteBytesPersec=$true}
    Assert ((ConvertFrom-PcHyperVPressureDiskSample (New-RawDisk 1) $before $wrong).ReadLatency.State -eq 'Unavailable') 'Unsupported counter definitions never receive guessed latency units'

    $script:VmId=[guid]'11111111-2222-3333-4444-555555555555';$script:Tick=0;$script:Gone=$false;$script:Mounted=$false;$script:ChangedVolume=$false;$script:CounterDenied=$false;$script:MissingCpuClass=$false;$script:VmReads=0;$script:VmChanging=$false
    $script:HostClass='Win32_PerfFormattedData_HvStats_HyperVHypervisorLogicalProcessor';$script:Queried=[Collections.Generic.List[string]]::new()
    function Get-PcHyperVHost {'HV-PRESSURE'}
    function Get-VM {
        [CmdletBinding()]param([guid]$Id,$ComputerName)
        if($script:Gone){throw 'Synthetic VM disappeared/migrated'}
        if($Id -ne $script:VmId -or $ComputerName -ne 'HV-PRESSURE'){throw 'VM lookup must use exact local GUID; no name/remote fallback'}
        $script:VmReads++
        [pscustomobject]@{Id=$Id;Name='Duplicate display name';ComputerName=$ComputerName;State=$(if($script:VmChanging -and $script:VmReads%2 -eq 0){'Saved'}else{'Running'});CPUUsage=45L;MemoryAssigned=2GB;MemoryDemand=3GB;DynamicMemoryEnabled=$true;MemoryStatus='Localized memory status';ProcessorCount=2}
    }
    function New-CounterProperty($Type){[pscustomobject]@{Qualifiers=@{CounterType=[pscustomobject]@{Value=$Type};PerfTimeStamp=[pscustomobject]@{Value='Timestamp_PerfTime'};PerfTimeFreq=[pscustomobject]@{Value='Frequency_PerfTime'}}}}
    function Get-CimClass {
        [CmdletBinding()]param($Namespace,$ClassName,$OperationTimeoutSec)
        if($Namespace -ne 'root/cimv2' -or $OperationTimeoutSec -ne 3){throw 'Unexpected counter metadata request'}
        if($ClassName -like '*HyperVHypervisorLogicalProcessor'){
            if($script:MissingCpuClass){return};[pscustomobject]@{CimClassName=$script:HostClass;CimClassProperties=@{PercentTotalRunTime=[pscustomobject]@{Name='PercentTotalRunTime'}}};return
        }
        [pscustomobject]@{CimClassProperties=@{AvgDisksecPerRead=(New-CounterProperty 805438464);AvgDisksecPerRead_Base=(New-CounterProperty 1073939458);AvgDisksecPerWrite=(New-CounterProperty 805438464);AvgDisksecPerWrite_Base=(New-CounterProperty 1073939458);DiskReadBytesPersec=(New-CounterProperty 272696576);DiskWriteBytesPersec=(New-CounterProperty 272696576)}}
    }
    function Get-CimInstance {
        [CmdletBinding()]param($Namespace,$ClassName,$Property,$Filter,$OperationTimeoutSec)
        if($Namespace -ne 'root/cimv2' -or $OperationTimeoutSec -ne 3){throw 'Unexpected local counter request'}
        $script:Queried.Add($ClassName)
        switch($ClassName){
            $script:HostClass {if($Filter -ne "Name='_Total'"){throw 'Unexpected CPU scope'};[pscustomobject]@{Name='_Total';PercentTotalRunTime=75L;Timestamp_PerfTime=(1000L+$script:Tick*1000L)};break}
            'Win32_PerfFormattedData_PerfOS_Memory' {[pscustomobject]@{AvailableMBytes=4096L;PercentCommittedBytesInUse=42L;Timestamp_PerfTime=(1000L+$script:Tick*1000L)};break}
            'Win32_PerfRawData_PerfDisk_LogicalDisk' {if($script:CounterDenied){throw 'Synthetic counter access denied'};if($Filter -ne "Name='C:'"){throw 'Unexpected volume counter instance'};$raw=New-RawDisk $script:Tick;$raw|Add-Member NoteProperty UnrelatedSecret 'DO-NOT-EXPORT';$raw;break}
            default {throw 'Unexpected counter class'}
        }
    }
    function Get-VMHardDiskDrive {[CmdletBinding()]param($VM);[pscustomobject]@{Path=(Join-Path $root 'one.vhdx')};[pscustomobject]@{Path=(Join-Path $root 'two.vhdx')}}
    function Get-Volume {
        [CmdletBinding()]param($FilePath,$DriveLetter)
        [pscustomobject]@{DriveLetter=$(if($script:Mounted){$null}else{'C'});UniqueId=$(if($DriveLetter -and $script:ChangedVolume){'OTHER-VOLUME'}else{'VOLUME-C'})}
    }
    $context=New-PcHyperVPressureContext
    Assert ($context.HostCpuClass -eq $script:HostClass -and $context.DiskDefinition.AvgDisksecPerRead) 'Runtime schema discovery validates supported counter types and clocks'
    $first=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert ($first.VM.Cpu.Value -eq 45 -and $first.VM.DemandRatio.Value -eq 1.5 -and $first.HypervisorCpu.Value -eq 75 -and $first.RootCommit.Value -eq 42) 'VM gauges and hypervisor/root-partition context remain distinct'
    Assert ($first.Volumes.Count -eq 1 -and $first.Volumes[0].AttachedLeafPaths.Count -eq 2 -and $first.Volumes[0].Metrics.ReadLatency.State -eq 'Warmup') 'Shared backing volume is queried once with both attached leaf paths'
    $script:Tick=1;$second=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert ($second.Volumes[0].Metrics.ReadRate.Value -eq 1 -and $second.Volumes[0].Scope -match 'all workloads') 'Second snapshot yields real intervals with explicit all-workload storage scope'
    Assert (($second|ConvertTo-Json -Depth 10) -notmatch 'DO-NOT-EXPORT|CimSystemProperties') 'Only selected scalar counter properties enter snapshots/exports'
    $stale=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert ($stale.HypervisorCpu.State -eq 'Unavailable' -and -not $stale.Complete) 'Stale formatted data is flagged rather than presented as a fresh live reading'
    $script:Tick=2;$script:ChangedVolume=$true;$remapped=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert (-not $remapped.Complete -and $null -eq $remapped.Volumes[0].Metrics -and $context.PreviousVolumes.Count -eq 0) 'Drive-letter reuse/identity changes discard the baseline and block attribution'
    $script:ChangedVolume=$false;$script:Mounted=$true;$script:Tick=3;$mounted=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert (-not $mounted.Complete -and $mounted.Volumes.Count -eq 0) 'Mount-point/CSV storage is not guessed to be the C: volume'
    $script:Mounted=$false;$script:CounterDenied=$true;$script:Tick=4;$denied=Get-PcHyperVPressureSnapshot $script:VmId $context
    Assert (-not $denied.Complete -and $denied.VM.Cpu.State -eq 'Available') 'Counter access errors preserve VM gauges and explicit source gaps'
    $script:CounterDenied=$false;$script:MissingCpuClass=$true;$noCpu=New-PcHyperVPressureContext;$script:Tick=5;$partial=Get-PcHyperVPressureSnapshot $script:VmId $noCpu
    Assert ($partial.HypervisorCpu.State -eq 'Unavailable' -and $script:Queried -notcontains 'Win32_PerfFormattedData_PerfOS_Processor') 'Root-partition processor usage is never substituted for missing hypervisor CPU data'
    $script:MissingCpuClass=$false
    # PipelineStopped terminates its runspace; isolate it so the remaining fixtures still run.
    $runner=[PowerShell]::Create()
    try{
        $null=$runner.AddScript({
            param($Module,$Id)
            $ErrorActionPreference='Stop';. $Module
            function Get-PcHyperVSelectedVm($Id){[pscustomobject]@{Id=$Id;Name='Fixture';State='Running'}}
            function Get-PcHyperVPressureCim {throw [System.Management.Automation.PipelineStoppedException]::new()}
            $context=[pscustomobject]@{HostCpuClass='Fixture';Issues=@();PreviousVolumes=@{};HostCpuStamp=$null;MemoryStamp=$null;DiskDefinition=@{}}
            Get-PcHyperVPressureSnapshot $Id $context
            'CANCELLATION-WAS-SWALLOWED'
        }).AddArgument((Join-Path $PSScriptRoot '../win/modules/HyperV-Pressure.ps1')).AddArgument($script:VmId)
        $output=@();$cancelled=$false
        try{$output=@($runner.Invoke())}catch{$cancelled=$_.Exception.GetBaseException() -is [System.Management.Automation.PipelineStoppedException]}
        $reason=$runner.InvocationStateInfo.Reason
        if($reason -and $reason.GetBaseException() -is [System.Management.Automation.PipelineStoppedException]){$cancelled=$true}
        Assert ($cancelled -and $output -notcontains 'CANCELLATION-WAS-SWALLOWED') 'Pipeline cancellation propagates out of counter collection instead of becoming a source gap'
    }finally{$runner.Dispose()}
    $script:VmChanging=$true;$script:VmReads=0;$changed=Get-PcHyperVPressureSnapshot $script:VmId (New-PcHyperVPressureContext)
    Assert (-not $changed.Complete -and $changed.VMStateAfter -eq 'Saved' -and @($changed.Coverage|Where-Object Source -eq 'VM state').Count -eq 1) 'VM transitions during collection remain explicit partial snapshots'
    $script:VmChanging=$false
    $vm=Get-PcHyperVSelectedVm $script:VmId;$vm.DynamicMemoryEnabled=$false;$gauges=Get-PcHyperVPressureVmGauges $vm
    Assert ($gauges.DemandRatio.State -eq 'NotApplicable') 'Static-memory VMs receive no fabricated guest demand ratio'
    $vm.State='Saved';Assert ((Get-PcHyperVPressureVmGauges $vm).Cpu.State -eq 'NotApplicable') 'Saved/stopped VM gauges are not treated as live zero activity'
    Assert ((Get-PcHyperVPressureGauge 200 '%' fixture 100).State -eq 'Unavailable') 'Out-of-range percentages are not clamped into a plausible value'
    Assert ((Format-PcHyperVPressureValue (New-PcHyperVPressureMetric Available 0.0001 ms fixture) 1 3) -like '<*') 'Sub-display-resolution latency is not rendered as measured zero'
    Assert ((Format-PcHyperVPressureValue (New-PcHyperVPressureMetric Available 0 ms fixture) 1 3) -notlike '<*') 'A genuine measured zero stays distinct from a tiny nonzero measurement'

    # Drive a bounded simulated live session without sleeping or reading real console keys/counters.
    $realSnapshot=${function:Get-PcHyperVPressureSnapshot};$script:Controls=0;$script:Paused=$null;$script:LastFrame=$null
    function Test-PcMenuKeyboard {$true}
    function Get-PcHyperVPressureSnapshot($Id,$Context){$script:Tick++;& $realSnapshot $Id $Context}
    function Write-PcHyperVPressureFrame($Snapshot,$Report){$script:LastFrame=$Snapshot}
    function Read-PcHyperVPressureControl($Milliseconds,$Keyboard){$script:Controls++;if($script:Controls -eq 32){return 'Details'};if($script:Controls -ge 33){return 'Back'};'Next'}
    function Show-PcHyperVReport($Report){$script:Paused=$Report}
    Start-PcHyperVLivePressure $script:VmId
    Assert ($script:Paused.Results.Count -eq 30 -and $script:Paused.TotalCaptured -eq 33) 'Live session retains only 30 samples while recording total captured count'
    Assert ($script:LastFrame.Volumes[0].Metrics.ReadRate.State -eq 'Warmup') 'Resuming after pause starts a new storage interval rather than averaging across paused time'
    $tokens=$null;$errors=$null;$published=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'));$ast=[Management.Automation.Language.Parser]::ParseInput($published,[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) 'Published toolkit parses with live view included'
    $export=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Export-PcSearchResults'},$true);. ([scriptblock]::Create($export.Extent.Text))
    $script:Inputs=[Collections.Generic.Queue[string]]::new();function Read-PcInput($Prompt){$script:Inputs.Dequeue()}
    $path=Join-Path $root 'pressure.json';$script:Inputs.Enqueue('JSON');$script:Inputs.Enqueue($path);Export-PcSearchResults $script:Paused
    $saved=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    Assert ($saved.Results.Count -eq 30 -and $saved.TotalCaptured -eq 33 -and ($saved.Results[0].Data|ConvertFrom-Json).Volumes[0].Scope -match 'not per-VM') 'Existing JSON exporter preserves retained window, scope, units and coverage'
    function Test-PcMenuKeyboard {$false}
    $script:Controls=0;Start-PcHyperVLivePressure $script:VmId
    Assert ($script:Paused.Results.Count -eq 3) 'Noninteractive mode is bounded to three samples'
    $script:Gone=$true;$failed=$false;try{Start-PcHyperVLivePressure $script:VmId}catch{$failed=$_.Exception.Message -match 'disappeared/migrated'}
    Assert $failed 'A missing/migrated VM fails without a name/other-host substitution'
    $script:Gone=$false
    $script:Choices=[Collections.Generic.Queue[string]]::new();$script:Choices.Enqueue('8');$script:Choices.Enqueue('B');$script:Selected=$false;$script:LiveId=[guid]::Empty
    function Read-PcCategoryMenu($Title,$Items,$State,$Description){$script:Choices.Dequeue()}
    function Select-PcHyperVVm([switch]$SavedOnly){Assert (-not $SavedOnly) 'Live view uses normal arrow-key VM selection';$script:Selected=$true;Get-PcHyperVSelectedVm $script:VmId}
    function Start-PcHyperVLivePressure([guid]$Id){$script:LiveId=$Id}
    Start-PcHyperVMenu
    Assert ($script:Selected -and $script:LiveId -eq $script:VmId) 'Hyper-V option 8 routes the selected immutable GUID to the live view'
    $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/HyperV-Pressure.ps1'))
    $embedded=($published -split '# BEGIN HYPERV PRESSURE',2)[1] -split '# END HYPERV PRESSURE',2
    Assert ($embedded[0].Replace("`r`n","`n").Trim() -ceq $source.Replace("`r`n","`n").Trim()) 'Published live-pressure module matches maintained source'
    Assert ($source -notmatch 'Enable-VMResourceMetering|Reset-VMResourceMetering|Set-VM|Stop-VM|Start-VM|Test-NetConnection|Invoke-CimMethod') 'Live collection contains no metering mutation, VM control or guest IP probes'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'All pressure tests passed; synthetic counters/VMs only, no live APIs or state changes.'
