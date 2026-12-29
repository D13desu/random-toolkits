# Live observations only. VM gauges use VM GUIDs; storage rows are explicitly host-volume context.
function New-PcHyperVPressureMetric([string]$State,$Value,[string]$Unit,[string]$Source,[string]$Reason='') {
    [pscustomobject]@{State=$State;Value=$Value;Unit=$Unit;Source=$Source;Reason=$Reason}
}
function ConvertTo-PcHyperVPressureNumber($Value) {
    if($null -eq $Value -or $Value -is [bool] -or $Value -is [string] -or $Value -is [enum] -or $Value -isnot [ValueType]){throw 'Numeric provider value unavailable.'}
    if($Value -is [double] -or $Value -is [single]){if([double]::IsNaN($Value) -or [double]::IsInfinity($Value)){throw 'Non-finite provider value.'}}
    $number=[decimal]$Value;if($number -lt 0){throw 'Negative provider value.'};$number
}
function Get-PcHyperVPressureGauge($Value,[string]$Unit,[string]$Source,[decimal]$Maximum=[decimal]::MaxValue) {
    try{$number=ConvertTo-PcHyperVPressureNumber $Value;if($number -gt $Maximum){throw 'Provider value outside expected range.'};$metric=New-PcHyperVPressureMetric Available $number $Unit $Source}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$metric=New-PcHyperVPressureMetric Unavailable $null $Unit $Source $_.Exception.Message}
    $metric|Add-Member NoteProperty ReportedText ([string]$Value)
    $metric
}
function Get-PcHyperVPressureVmGauges($Vm) {
    $source='Get-VM / '+$Vm.Id;$live=[string]$Vm.State -in @('Running','RunningCritical')
    $cpu=Get-PcHyperVPressureGauge $Vm.CPUUsage '%' ($source+'/CPUUsage') 100
    $assigned=Get-PcHyperVPressureGauge $Vm.MemoryAssigned 'bytes' ($source+'/MemoryAssigned')
    $demand=New-PcHyperVPressureMetric NotApplicable $null bytes ($source+'/MemoryDemand') 'Static-memory guest; no dynamic demand ratio inferred.'
    $ratio=New-PcHyperVPressureMetric NotApplicable $null ratio $source 'Dynamic-memory demand ratio is not applicable.'
    if($Vm.DynamicMemoryEnabled -isnot [bool]){$demand=New-PcHyperVPressureMetric Unavailable $null bytes $source 'Dynamic-memory configuration unavailable.';$ratio=New-PcHyperVPressureMetric Unavailable $null ratio $source 'Dynamic-memory configuration unavailable.'}
    elseif($Vm.DynamicMemoryEnabled){
        $demand=Get-PcHyperVPressureGauge $Vm.MemoryDemand bytes ($source+'/MemoryDemand')
        if($assigned.State -eq 'Available' -and $assigned.Value -gt 0 -and $demand.State -eq 'Available' -and $demand.Value -gt 0){$ratio=New-PcHyperVPressureMetric Available ($demand.Value/$assigned.Value) ratio $source 'Hyper-V estimated demand / assigned memory, not guest RAM utilization.'}
        else{$ratio=New-PcHyperVPressureMetric Unavailable $null ratio $source 'Positive assigned memory and guest demand are required.';if($demand.Value -eq 0){$demand=New-PcHyperVPressureMetric Unavailable $null bytes $source 'No positive guest demand reported; zero is not assumed to be measured demand.'}}
    }
    if(-not $live){$cpu=New-PcHyperVPressureMetric NotApplicable $null '%' $source ('VM state: '+$Vm.State);$assigned=New-PcHyperVPressureMetric NotApplicable $null bytes $source ('VM state: '+$Vm.State);$demand=New-PcHyperVPressureMetric NotApplicable $null bytes $source ('VM state: '+$Vm.State);$ratio=New-PcHyperVPressureMetric NotApplicable $null ratio $source ('VM state: '+$Vm.State)}
    elseif($assigned.State -eq 'Available' -and $assigned.Value -eq 0){$assigned=New-PcHyperVPressureMetric Unavailable $null bytes $source 'Running VM has no positive assigned-memory reading.'}
    [pscustomobject]@{Id=[string]$Vm.Id;Name=[string]$Vm.Name;State=[string]$Vm.State;Cpu=$cpu;Assigned=$assigned;Demand=$demand;DemandRatio=$ratio;MemoryStatus=[string]$Vm.MemoryStatus;DynamicMemoryEnabled=$Vm.DynamicMemoryEnabled;ProcessorCount=$Vm.ProcessorCount}
}
function Get-PcHyperVPressureCounterDefinition($Class,[string]$Name,[long[]]$Types) {
    try{
        $property=$Class.CimClassProperties[$Name]
        $type=[long]$property.Qualifiers['CounterType'].Value
        $clock=[string]$property.Qualifiers['PerfTimeStamp'].Value;$frequency=[string]$property.Qualifiers['PerfTimeFreq'].Value
        return ($type -in $Types -and $clock -eq 'Timestamp_PerfTime' -and $frequency -eq 'Frequency_PerfTime')
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{return $false}
}
function New-PcHyperVPressureContext {
    $context=[pscustomobject]@{HostCpuClass='';DiskDefinition=@{};Issues=[Collections.Generic.List[object]]::new();PreviousVolumes=@{};HostCpuStamp=$null;MemoryStamp=$null}
    try{
        $classes=@(Get-CimClass -Namespace root/cimv2 -ClassName 'Win32_PerfFormattedData_*HyperVHypervisorLogicalProcessor' -OperationTimeoutSec 3 -ErrorAction Stop|Select-Object -First 2)
        if($classes.Count -ne 1 -or $classes[0].CimClassName -notmatch '^Win32_PerfFormattedData_[A-Za-z0-9_]*HyperVHypervisorLogicalProcessor$' -or -not $classes[0].CimClassProperties['PercentTotalRunTime']){throw 'One supported hypervisor logical-processor counter class was not found.'}
        $context.HostCpuClass=[string]$classes[0].CimClassName
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$context.Issues.Add([pscustomobject]@{Source='Hypervisor CPU';Status='UNKNOWN';Detail=$_.Exception.Message})}
    try{
        $class=Get-CimClass -Namespace root/cimv2 -ClassName Win32_PerfRawData_PerfDisk_LogicalDisk -OperationTimeoutSec 3 -ErrorAction Stop
        foreach($direction in @('Read','Write')){
            $timer='AvgDisksecPer'+$direction;$base=$timer+'_Base';$bytes='Disk'+$direction+'BytesPersec'
            $context.DiskDefinition[$timer]=(Get-PcHyperVPressureCounterDefinition $class $timer @(805438464)) -and [long]$class.CimClassProperties[$base].Qualifiers['CounterType'].Value -eq 1073939458
            $context.DiskDefinition[$bytes]=Get-PcHyperVPressureCounterDefinition $class $bytes @(272696320,272696576)
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$context.Issues.Add([pscustomobject]@{Source='Host volume counters';Status='UNKNOWN';Detail=$_.Exception.Message})}
    $context
}
function Get-PcHyperVPressureCim([string]$Class,[string]$Filter,[string[]]$Properties) {
    $parameters=@{Namespace='root/cimv2';ClassName=$Class;Property=$Properties;OperationTimeoutSec=3;ErrorAction='Stop'}
    if($Filter){$parameters.Filter=$Filter}
    $rows=@(Get-CimInstance @parameters|Select-Object -First 2)
    if($rows.Count -ne 1){throw ('Expected one local counter instance: '+$Class)}
    $rows[0]|Select-Object -Property $Properties
}
function Get-PcHyperVPressureVolumeMap($Vm,$Issues) {
    $volumes=@{};$paths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try{
        Assert-PcHyperVCommands @('Get-VMHardDiskDrive','Get-Volume')
        $drives=@(Get-VMHardDiskDrive -VM $Vm -ErrorAction Stop|Select-Object -First 17)
        if($drives.Count -gt 16){$Issues.Add([pscustomobject]@{Source='Attached disks';Status='LIMIT';Detail='Live volume mapping capped at 16 attached leaf disk paths.'})}
        foreach($drive in @($drives|Select-Object -First 16)){
            try{
                $full=Get-PcHyperVDiskPath ([string]$drive.Path)
                if(-not $paths.Add($full)){continue}
                $found=@(Get-Volume -FilePath $full -ErrorAction Stop|Select-Object -First 2)
                if($found.Count -ne 1 -or [string]$found[0].DriveLetter -notmatch '^[A-Za-z]$' -or -not $found[0].UniqueId){throw 'No unambiguous drive-letter volume identity. Mount-point/CSV/SMB/pass-through storage is not guessed.'}
                $letter=([string]$found[0].DriveLetter).ToUpperInvariant();$id=[string]$found[0].UniqueId
                if($volumes.ContainsKey($letter) -and $volumes[$letter].Id -ne $id){throw 'The same drive letter returned conflicting volume identities.'}
                if(-not $volumes.ContainsKey($letter)){
                    if($volumes.Count -ge 8){throw 'Live view is capped at eight backing volumes.'}
                    $volumes[$letter]=[pscustomobject]@{Drive=$letter;Id=$id;Paths=[Collections.Generic.List[string]]::new()}
                }
                $volumes[$letter].Paths.Add($full)
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$Issues.Add([pscustomobject]@{Source=('Attached disk: '+[string]$drive.Path);Status='UNKNOWN';Detail=$_.Exception.Message})}
        }
        if(-not $drives.Count){$Issues.Add([pscustomobject]@{Source='Attached disks';Status='INFO';Detail='No virtual disk attachments returned; no backing-volume activity inferred.'})}
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$Issues.Add([pscustomobject]@{Source='Attached disks/volumes';Status='UNKNOWN';Detail=$_.Exception.Message})}
    @($volumes.Values|Sort-Object Drive)
}
function ConvertFrom-PcHyperVPressureDiskSample($Current,$Previous,$Definition) {
    $source='Win32_PerfRawData_PerfDisk_LogicalDisk('+[string]$Current.Name+')'
    $result=[ordered]@{ReadRate=$null;WriteRate=$null;ReadLatency=$null;WriteLatency=$null;Queue=(Get-PcHyperVPressureGauge $Current.CurrentDiskQueueLength count ($source+'/CurrentDiskQueueLength'));IntervalSeconds=$null}
    $intervalError='';$warmup=($null -eq $Previous)
    try{
        if($warmup){throw 'Two samples are required.'}
        $frequency=ConvertTo-PcHyperVPressureNumber $Current.Frequency_PerfTime
        if($frequency -le 0 -or $frequency -ne (ConvertTo-PcHyperVPressureNumber $Previous.Frequency_PerfTime)){throw 'Counter frequency changed or is invalid.'}
        $ticks=(ConvertTo-PcHyperVPressureNumber $Current.Timestamp_PerfTime)-(ConvertTo-PcHyperVPressureNumber $Previous.Timestamp_PerfTime)
        if($ticks -le 0){throw 'Counter clock did not advance or reset.'}
        $result.IntervalSeconds=$ticks/$frequency
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$intervalError=$_.Exception.Message}
    foreach($direction in @('Read','Write')){
        $bytes='Disk'+$direction+'BytesPersec';$timer='AvgDisksecPer'+$direction;$base=$timer+'_Base'
        foreach($kind in @('Rate','Latency')){
            $key=$direction+$kind;$unit=if($kind -eq 'Rate'){'MiB/s'}else{'ms'};$property=if($kind -eq 'Rate'){$bytes}else{$timer}
            try{
                if(-not $Definition[$property]){throw 'Unsupported/missing counter type or clock metadata; units are not guessed.'}
                if($warmup){$result[$key]=New-PcHyperVPressureMetric Warmup $null $unit ($source+'/'+$property) 'Waiting for a second sample.';continue}
                if($intervalError){throw $intervalError}
                if($kind -eq 'Rate'){
                    $delta=(ConvertTo-PcHyperVPressureNumber $Current.$bytes)-(ConvertTo-PcHyperVPressureNumber $Previous.$bytes)
                    if($delta -lt 0){throw 'Byte counter reset/wrap; interval discarded.'}
                    $value=$delta/$result.IntervalSeconds/1MB
                }else{
                    $operations=(ConvertTo-PcHyperVPressureNumber $Current.$base)-(ConvertTo-PcHyperVPressureNumber $Previous.$base)
                    $duration=(ConvertTo-PcHyperVPressureNumber $Current.$timer)-(ConvertTo-PcHyperVPressureNumber $Previous.$timer)
                    if($operations -lt 0 -or $duration -lt 0){throw 'Latency counter reset/wrap; interval discarded.'}
                    if($operations -eq 0){$result[$key]=New-PcHyperVPressureMetric Idle $null $unit ($source+'/'+$property) 'No completed operations in this interval; latency is undefined, not zero.';continue}
                    $value=$duration/$frequency/$operations*1000
                }
                $result[$key]=New-PcHyperVPressureMetric Available $value $unit ($source+'/'+$property)
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$result[$key]=New-PcHyperVPressureMetric Unavailable $null $unit ($source+'/'+$property) $_.Exception.Message}
        }
    }
    [pscustomobject]$result
}
function Get-PcHyperVPressureSnapshot([guid]$Id,$Context) {
    $started=[datetime]::UtcNow;$vm=Get-PcHyperVSelectedVm $Id;$issues=[Collections.Generic.List[object]]::new()
    foreach($issue in $Context.Issues){$issues.Add($issue)}
    $cpu=New-PcHyperVPressureMetric Unavailable $null '%' 'Hypervisor logical processor _Total' 'Counter class unavailable; root-partition CPU is not substituted.'
    if($Context.HostCpuClass){try{$raw=Get-PcHyperVPressureCim $Context.HostCpuClass "Name='_Total'" @('Name','PercentTotalRunTime','Timestamp_PerfTime');if($raw.Name -ne '_Total'){throw 'Unexpected hypervisor counter instance.'};$stamp=ConvertTo-PcHyperVPressureNumber $raw.Timestamp_PerfTime;$old=$Context.HostCpuStamp;$Context.HostCpuStamp=$stamp;if($stamp -le 0 -or ($null -ne $old -and $stamp -le $old)){throw 'Hypervisor formatted-counter clock did not advance/reset; freshness unavailable.'};$cpu=Get-PcHyperVPressureGauge $raw.PercentTotalRunTime '%' ($Context.HostCpuClass+'/_Total/PercentTotalRunTime') 100}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$cpu=New-PcHyperVPressureMetric Unavailable $null '%' $Context.HostCpuClass $_.Exception.Message}}
    $available=New-PcHyperVPressureMetric Unavailable $null MiB 'Root partition memory' 'Counter unavailable.';$commit=New-PcHyperVPressureMetric Unavailable $null '%' 'Root partition commit' 'Counter unavailable.'
    try{$memory=Get-PcHyperVPressureCim Win32_PerfFormattedData_PerfOS_Memory '' @('AvailableMBytes','PercentCommittedBytesInUse','Timestamp_PerfTime');$stamp=ConvertTo-PcHyperVPressureNumber $memory.Timestamp_PerfTime;$old=$Context.MemoryStamp;$Context.MemoryStamp=$stamp;if($stamp -le 0 -or ($null -ne $old -and $stamp -le $old)){throw 'Root memory formatted-counter clock did not advance/reset; freshness unavailable.'};$available=Get-PcHyperVPressureGauge $memory.AvailableMBytes MiB 'PerfOS_Memory/AvailableMBytes';$commit=Get-PcHyperVPressureGauge $memory.PercentCommittedBytesInUse '%' 'PerfOS_Memory/PercentCommittedBytesInUse' 100}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$issues.Add([pscustomobject]@{Source='Root partition memory';Status='UNKNOWN';Detail=$_.Exception.Message})}
    $volumes=[Collections.Generic.List[object]]::new();$next=@{}
    foreach($volume in @(Get-PcHyperVPressureVolumeMap $vm $issues)){
        $raw=$null;$metrics=$null;$previous=$null
        try{
            $raw=Get-PcHyperVPressureCim Win32_PerfRawData_PerfDisk_LogicalDisk ("Name='$($volume.Drive):'") @('Name','Frequency_PerfTime','Timestamp_PerfTime','DiskReadBytesPersec','DiskWriteBytesPersec','AvgDisksecPerRead','AvgDisksecPerRead_Base','AvgDisksecPerWrite','AvgDisksecPerWrite_Base','CurrentDiskQueueLength')
            if([string]$raw.Name -ine ($volume.Drive+':')){throw 'Unexpected logical-disk instance.'}
            $check=@(Get-Volume -DriveLetter $volume.Drive -ErrorAction Stop|Select-Object -First 2)
            if($check.Count -ne 1 -or [string]$check[0].UniqueId -ne $volume.Id){throw 'Volume identity changed during sampling; drive-letter reuse is not attributed.'}
            if((ConvertTo-PcHyperVPressureNumber $raw.Frequency_PerfTime) -le 0 -or (ConvertTo-PcHyperVPressureNumber $raw.Timestamp_PerfTime) -le 0){throw 'Invalid raw performance clock; baseline discarded.'}
            $previous=$Context.PreviousVolumes[$volume.Id]
            if($previous -and [string]$previous.Name -ine [string]$raw.Name){$previous=$null}
            $metrics=ConvertFrom-PcHyperVPressureDiskSample $raw $previous $Context.DiskDefinition
            $next[$volume.Id]=$raw
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$issues.Add([pscustomobject]@{Source=('Host volume '+$volume.Drive+':');Status='UNKNOWN';Detail=$_.Exception.Message})}
        $volumes.Add([pscustomobject]@{Drive=$volume.Drive;VolumeId=$volume.Id;Scope='Host-volume context: all workloads, not per-VM I/O';AttachedLeafPaths=$volume.Paths.ToArray();Metrics=$metrics;RawCurrent=$raw;RawPrevious=$previous})
    }
    $Context.PreviousVolumes=$next
    $gauges=Get-PcHyperVPressureVmGauges $vm
    $all=@($gauges.Cpu,$gauges.Assigned,$gauges.Demand,$gauges.DemandRatio,$cpu,$available,$commit)
    foreach($volume in $volumes){if($volume.Metrics){$all+=@($volume.Metrics.ReadRate,$volume.Metrics.WriteRate,$volume.Metrics.ReadLatency,$volume.Metrics.WriteLatency,$volume.Metrics.Queue)}}
    foreach($metric in $all){if($metric.State -eq 'Unavailable'){$issues.Add([pscustomobject]@{Source=$metric.Source;Status='UNKNOWN';Detail=$metric.Reason})}}
    # Do not silently continue after a VM disappears/migrates; no other-host substitution.
    $finalVm=Get-PcHyperVSelectedVm $Id
    if([string]$finalVm.State -ne [string]$vm.State){$issues.Add([pscustomobject]@{Source='VM state';Status='UNKNOWN';Detail=('State changed during capture: '+$vm.State+' -> '+$finalVm.State+'. Gauges reflect the initial read, not a simultaneous snapshot.')})}
    [pscustomobject]@{StartedUtc=$started.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=([datetime]::UtcNow-$started).TotalSeconds;VM=$gauges;VMStateAfter=[string]$finalVm.State;HypervisorCpu=$cpu;RootAvailableMemory=$available;RootCommit=$commit;Volumes=$volumes.ToArray();Coverage=$issues.ToArray();Complete=(@($issues|Where-Object Status -in @('UNKNOWN','LIMIT')).Count -eq 0)}
}
function Format-PcHyperVPressureValue($Metric,[decimal]$Divisor=1,[ValidateRange(0,4)][int]$Decimals=1) {
    if($null -eq $Metric -or $Metric.State -ne 'Available'){if($Metric -and $Metric.State -eq 'Warmup'){return 'warming'};if($Metric -and $Metric.State -eq 'Idle'){return 'idle'};return 'N/A'}
    $value=$Metric.Value/$Divisor;$format='{0:N'+$Decimals+'}'
    if($value -gt 0 -and [math]::Round([decimal]$value,$Decimals) -eq 0){return ('<'+($format -f (1/[decimal][math]::Pow(10,$Decimals))))}
    $format -f $value
}
function Write-PcHyperVPressureFrame($Snapshot,$Report) {
    Clear-PcMenuScreen;$width=100;$height=30
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    $state=$Snapshot.VM.State;if($Snapshot.VMStateAfter -ne $state){$state+=' -> '+$Snapshot.VMStateAfter}
    $lines=@("HYPER-V LIVE | $($Report.Host) | $($Snapshot.FinishedUtc)",("VM: "+$Snapshot.VM.Name+' | '+$state+' | '+$Report.VMId),("VM CPU: $(Format-PcHyperVPressureValue $Snapshot.VM.Cpu)% | Assigned: $(Format-PcHyperVPressureValue $Snapshot.VM.Assigned 1MB) MiB"),("Dynamic demand: $(Format-PcHyperVPressureValue $Snapshot.VM.Demand 1MB) MiB | Demand/assigned: $(Format-PcHyperVPressureValue $Snapshot.VM.DemandRatio 1 2)"),("Hypervisor LP total run: $(Format-PcHyperVPressureValue $Snapshot.HypervisorCpu)%"),("Root partition: available $(Format-PcHyperVPressureValue $Snapshot.RootAvailableMemory) MiB | committed $(Format-PcHyperVPressureValue $Snapshot.RootCommit)%"),'Backing host volumes (ALL workloads; not per-VM I/O):')
    foreach($line in $lines){Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $line) $width) -ForegroundColor Cyan}
    $visible=[math]::Max(1,[math]::Min(6,$height-12));$shown=0
    foreach($volume in @($Snapshot.Volumes|Select-Object -First $visible)){$shown++;$m=$volume.Metrics;Write-Host (Format-PcMenuText ("$($volume.Drive): R $(Format-PcHyperVPressureValue $m.ReadRate) MiB/s W $(Format-PcHyperVPressureValue $m.WriteRate) MiB/s | R $(Format-PcHyperVPressureValue $m.ReadLatency 1 3) ms W $(Format-PcHyperVPressureValue $m.WriteLatency 1 3) ms | Q $(Format-PcHyperVPressureValue $m.Queue)") $width)}
    if($Snapshot.Volumes.Count -gt $shown){Write-Host (Format-PcMenuText ('Additional volumes in details: '+($Snapshot.Volumes.Count-$shown)) $width)}
    Write-Host (Format-PcMenuText ("Source gaps: $(@($Snapshot.Coverage|Where-Object Status -in @('UNKNOWN','LIMIT')).Count) | capture $([math]::Round($Snapshot.DurationSeconds,1))s | retained $($Report.Results.Count)/30") $width) -ForegroundColor Yellow
    Write-Host (Format-PcMenuText '2s target refresh; native calls can delay it. N/A/idle/warming are not measured zero.' $width)
    Write-Host (Format-PcMenuText 'Enter/P: pause, details & export | Esc/Backspace/Q/B: back | Ctrl+C: quit' $width)
}
function Read-PcHyperVPressureControl([int]$Milliseconds,[bool]$Keyboard) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.ElapsedMilliseconds -lt $Milliseconds){
        if($Keyboard -and [Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key;if($value -in @('Back','B','b','0')){return 'Back'};if($value -in @('Select','P','p')){return 'Details'}}
        [Threading.Thread]::Sleep(25)
    }
    'Next'
}
function Start-PcHyperVLivePressure([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Live resource pressure';$context=New-PcHyperVPressureContext;$keyboard=Test-PcMenuKeyboard;$count=0
    $report.Note='Read-only live observations, not bottleneck/guest-health verdicts. VM CPU is the GUID-scoped Hyper-V CPUUsage gauge; host CPU is hypervisor LP total-run, never substituted with root-partition CPU. Root available memory and commit are root-partition context, not guest memory. Storage is all-workload activity on drive-letter volumes containing current attached leaf VHD paths, not per-VM I/O; parents, CSV/mount-point/SMB/pass-through storage may be outside scope. Native formatted counters use provider intervals; raw storage deltas use actual performance-clock intervals. No resource metering enabled/reset, VM/service changes or counter repair. Retain the latest 30 samples; each contains its own coverage. Pause clears disk baselines on resume. Native calls may delay controls/cancellation.'
    $report|Add-Member NoteProperty TotalCaptured 0
    while($true){
        try{$snapshot=Get-PcHyperVPressureSnapshot $Id $context}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcHyperVCoverage $report ('VM '+$Id) UNKNOWN $_.Exception.Message;break}
        $count++;$report.TotalCaptured=$count
        if($report.Results.Count -ge 30){$report.Results.RemoveAt(0)}
        Add-PcHyperVEvidence $report 'Pressure sample' $(if($snapshot.Complete){'INFO'}else{'UNKNOWN'}) ($snapshot.FinishedUtc+' | CPU '+(Format-PcHyperVPressureValue $snapshot.VM.Cpu)+'%') ('VM GUID '+$Id+' / local host context') $snapshot 'Retained snapshot. Open Data for values, units, scope, raw disk clocks and source gaps.'
        $report.Coverage.Clear();foreach($issue in $snapshot.Coverage){$report.Coverage.Add($issue)}
        $report.Complete=(@($report.Results|Where-Object Status -eq UNKNOWN).Count -eq 0)
        if(-not $keyboard -and $count -ge 3){break}
        Write-PcHyperVPressureFrame $snapshot $report
        $action=Read-PcHyperVPressureControl ([int][math]::Max(50,2000-$snapshot.DurationSeconds*1000)) $keyboard
        if($action -eq 'Back'){return}
        if($action -eq 'Details'){Show-PcHyperVReport $report;$context.PreviousVolumes=@{}}
    }
    Show-PcHyperVReport $report
}
