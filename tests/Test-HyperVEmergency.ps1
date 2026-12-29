$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../win/modules/HyperV-Troubleshooting.ps1')
. (Join-Path $PSScriptRoot '../win/modules/HyperV-Emergency.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;return $false}catch{return $true}}
$root=Join-Path ([IO.Path]::GetTempPath()) ('hyperv-emergency-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($root)
try{
    # Compilation verifies interop signatures without invoking any Windows native function.
    Initialize-PcHyperVEmergencyNative
    Assert ([bool]('ToolkitHyperVEmergency.WorkerHandle' -as [type])) 'Native process-handle gate compiles; no native calls made'
    $script:VmId=[guid]'11111111-2222-3333-4444-555555555555';$script:OtherId=[guid]'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
    $script:Image=Join-Path $root 'vmwp.exe';$script:Started=[datetime]::SpecifyKind([datetime]'2026-01-02T03:04:05',[DateTimeKind]::Utc)
    function Get-PcHyperVHost {'HV-FIXTURE'}
    function Get-PcHyperVWorkerImage {$script:Image}
    function Reset-Fixture {
        $script:PidValue=424242;$script:ProviderCount=1;$script:ProcessCount=1;$script:ProviderWrongId=$false;$script:ProcessName='vmwp.exe';$script:WrongImage=$false;$script:WrongCommand=$false;$script:BirthMissing=$false
        $script:VmState='Running';$script:VmClustered=$false;$script:NodeState=0;$script:Owner='HV-FIXTURE';$script:OwnerState='Up';$script:GroupState='Online';$script:GroupCount=1
        $script:AdminAllowed=$true;$script:MapReads=0;$script:Prompts=0;$script:Opened=0;$script:Terminations=0;$script:Disposals=0;$script:Alive=$true;$script:ExitObserved=$true;$script:NativeFailure=$false
        $script:Phrase='TERMINATE '+$script:VmId.ToString();$script:ReuseOnConfirm=$false;$script:MoveOnConfirm=$false;$script:RaceFinal=$false;$script:BirthShift=0
    }
    function Assert-PcMaintenanceAdmin {if(-not $script:AdminAllowed){throw 'Synthetic Administrator required'}}
    function Get-VM {
        [CmdletBinding()]param([guid]$Id,$ComputerName)
        if($Id -ne $script:VmId -or $ComputerName -ne 'HV-FIXTURE'){throw 'Unexpected VM/host lookup'}
        [pscustomobject]@{Id=$Id;Name='Fixture VM';ComputerName=$ComputerName;State=$script:VmState;IsClustered=$script:VmClustered}
    }
    function Get-CimInstance {
        [CmdletBinding()]param($Namespace,$ClassName,$Filter,$Property,$OperationTimeoutSec)
        Assert ($OperationTimeoutSec -eq 5) 'CIM queries carry a bounded operation timeout'
        if($ClassName -eq 'Msvm_ComputerSystem'){
            Assert ($Namespace -eq 'root/virtualization/v2' -and $Filter -ceq ("Name='$($script:VmId.ToString())'")) 'VM provider query is scoped to the exact selected GUID'
            $script:MapReads++;if($script:RaceFinal -and $script:MapReads -eq 3){$script:PidValue++}
            for($i=0;$i -lt $script:ProviderCount;$i++){[pscustomobject]@{Name=$(if($script:ProviderWrongId){$script:OtherId.ToString()}else{$script:VmId.ToString()});ProcessID=$script:PidValue}}
        }elseif($ClassName -eq 'Win32_Process'){
            Assert ($Filter -ceq ('ProcessId='+$script:PidValue)) 'Worker query uses only the PID returned by the Hyper-V provider'
            for($i=0;$i -lt $script:ProcessCount;$i++){[pscustomobject]@{ProcessId=$script:PidValue;Name=$script:ProcessName;ExecutablePath=$(if($script:WrongImage){Join-Path $root 'other.exe'}else{$script:Image});CommandLine=('"'+$script:Image+'" "'+$(if($script:WrongCommand){$script:OtherId}else{$script:VmId})+'" 0x0');CreationDate=$(if($script:BirthMissing){$null}else{$script:Started.AddSeconds($script:BirthShift)})}}
        }else{throw 'Unexpected CIM class'}
    }
    function Get-PcHyperVClusterState {$script:NodeState}
    function Get-ClusterGroup {
        [CmdletBinding()]param([guid]$VMId,$Cluster)
        Assert ($VMId -eq $script:VmId -and $Cluster -eq '.') 'Cluster query uses the exact VM ID on the local cluster'
        for($i=0;$i -lt $script:GroupCount;$i++){[pscustomobject]@{Id=$script:OtherId;OwnerNode=[pscustomobject]@{Name=$script:Owner;State=$script:OwnerState};State=$script:GroupState}}
    }
    function Read-Host($Prompt){$script:Prompts++;if($script:ReuseOnConfirm){$script:BirthShift++};if($script:MoveOnConfirm){$script:Owner='REMOTE'};$script:Phrase}
    function Open-PcHyperVWorkerHandle($Identity){
        Assert ($Identity.ProcessId -eq 424242 -and $Identity.Image -eq $script:Image -and $Identity.CreatedUtc -eq $script:Started) 'Only the verified fixture identity is passed to the handle gate'
        $script:Opened++;$handle=[pscustomobject]@{}
        $handle|Add-Member ScriptMethod IsAlive {$script:Alive}
        $handle|Add-Member ScriptMethod TerminateAndWait {$script:Terminations++;if($script:NativeFailure){throw 'Synthetic native failure after possible termination'};$script:VmState='Off';$script:ExitObserved}
        $handle|Add-Member ScriptMethod Dispose {$script:Disposals++}
        $handle
    }
    Reset-Fixture
    foreach($line in @(('"'+$script:Image+'" '+$script:VmId),('vmwp.exe "{'+$script:VmId+'}" 0x0'))){Assert ((Get-PcHyperVWorkerCommandId $line) -eq $script:VmId) 'Worker GUID argument is parsed exactly, including supported quoting/braces'}
    foreach($line in @('vmwp.exe no-guid',('vmwp.exe --unrelated '+$script:VmId),('vmwp.exe '+$script:VmId+'-suffix'))){Assert (Throws {Get-PcHyperVWorkerCommandId $line}) 'GUID substrings or unsupported argument layouts are refused'}
    $identity=Get-PcHyperVWorkerIdentity $script:VmId
    Assert ($identity.ProcessId -eq 424242 -and $identity.VMId -eq $script:VmId -and $identity.CreatedUtc -eq $script:Started) 'Provider, command line, image and creation time establish one worker identity'
    foreach($case in @('ProviderCount','ProcessCount','ProviderWrongId','WrongImage','WrongCommand','BirthMissing','ProcessName','PidValue')){
        Reset-Fixture
        switch($case){'ProviderCount'{$script:ProviderCount=2}'ProcessCount'{$script:ProcessCount=2}'ProviderWrongId'{$script:ProviderWrongId=$true}'WrongImage'{$script:WrongImage=$true}'WrongCommand'{$script:WrongCommand=$true}'BirthMissing'{$script:BirthMissing=$true}'ProcessName'{$script:ProcessName='other.exe'}'PidValue'{$script:PidValue=0}}
        Assert (Throws {Get-PcHyperVWorkerIdentity $script:VmId}) ('Unverified/ambiguous worker metadata is blocked: '+$case)
    }
    Reset-Fixture;$script:AdminAllowed=$false
    Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) 'Administrator check blocks the action before metadata/handle access'
    Assert ($script:MapReads -eq 0 -and $script:Opened -eq 0) 'No emergency work proceeds after a privilege failure'
    Reset-Fixture;$null=Invoke-PcHyperVEmergencyWorker $script:VmId -WhatIf
    Assert ($script:Prompts -eq 0 -and $script:Opened -eq 0 -and $script:Terminations -eq 0) 'WhatIf never requests typed confirmation, opens a terminate handle or terminates a process'
    Reset-Fixture;$script:Phrase='wrong phrase';$null=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert ($script:Opened -eq 0 -and $script:Terminations -eq 0) 'Wrong/cancelled typed phrase performs no action'
    Reset-Fixture;$script:ReuseOnConfirm=$true
    Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) 'Changed creation time/PID reuse after confirmation blocks termination'
    Assert ($script:Opened -eq 0 -and $script:Terminations -eq 0) 'PID reuse cannot reach the native handle gate'
    Reset-Fixture;$script:RaceFinal=$true
    Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) 'Provider PID changes after pinning are blocked by final revalidation'
    Assert ($script:Opened -eq 1 -and $script:Disposals -eq 1 -and $script:Terminations -eq 0) 'Pinned handles are disposed when the final identity check fails'
    foreach($case in @('MissingClusterFlag','StoppedCluster','UnknownCluster','ForeignOwner','PendingRole','OwnerDown','AmbiguousRole','MissingRole','InconsistentRegistration')){
        Reset-Fixture;$script:VmClustered=$true;$script:NodeState=19
        switch($case){'MissingClusterFlag'{$script:VmClustered=$null}'StoppedCluster'{$script:NodeState=3}'UnknownCluster'{$script:NodeState=999}'ForeignOwner'{$script:Owner='REMOTE'}'PendingRole'{$script:GroupState='Pending'}'OwnerDown'{$script:OwnerState='Down'}'AmbiguousRole'{$script:GroupCount=2}'MissingRole'{$script:GroupCount=0}'InconsistentRegistration'{$script:VmClustered=$false}}
        Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) ('Uncertain cluster ownership is blocked: '+$case)
        Assert ($script:Opened -eq 0 -and $script:Terminations -eq 0) 'Cluster uncertainty never reaches a termination handle'
    }
    Reset-Fixture;$script:VmClustered=$true;$script:NodeState=19;$script:MoveOnConfirm=$true
    Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) 'Cluster ownership migration during confirmation is blocked'
    Reset-Fixture;$script:Alive=$false
    Assert (Throws {Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false}) 'An already-exited pinned worker cannot be terminated'
    Assert ($script:Disposals -eq 1 -and $script:Terminations -eq 0) 'Exited-worker handling disposes the handle without a PID fallback'
    Reset-Fixture;$report=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert ($script:Terminations -eq 1 -and $script:Disposals -eq 1 -and $report.Results[0].Data -match '"WorkerExitObserved":true') 'Confirmed standalone action targets one pinned worker and reports observed exit'
    Reset-Fixture;$script:VmClustered=$true;$script:NodeState=19;$report=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert ($script:Terminations -eq 1 -and $report.Results[0].Data -match 'Clustered' -and $report.Note -match 'cluster recovery') 'Locally owned stable cluster roles preserve recovery warnings in the report'
    Reset-Fixture;$script:NodeState=19;$script:GroupCount=0;$report=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert ($script:Terminations -eq 1 -and $report.Results[0].Data -match 'Standalone') 'A positively nonclustered VM with no registered cluster role remains locally targetable'
    Reset-Fixture;$script:ExitObserved=$false;$report=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert (-not $report.Complete -and $script:Terminations -eq 1 -and $report.Results[0].Status -eq 'WARNING') 'Exit timeout stays partial with no automatic retry'
    Reset-Fixture;$script:NativeFailure=$true;$report=Invoke-PcHyperVEmergencyWorker $script:VmId -Confirm:$false
    Assert (-not $report.Complete -and $script:Terminations -eq 1 -and $script:Disposals -eq 1 -and $report.Results[0].Status -eq 'UNKNOWN') 'Native errors preserve uncertain outcome instead of claiming no action/success or retrying'

    $script:Choices=[Collections.Generic.Queue[string]]::new();$script:Chosen=[Collections.Generic.List[guid]]::new();$script:SelectCalls=0;$script:Waits=0
    function Read-PcCategoryMenu($Title,$Items,$State,$Description){$script:Choices.Dequeue()}
    function Select-PcHyperVVm {$script:SelectCalls++;[pscustomobject]@{Id=$script:VmId}}
    function Read-PcInput($Prompt){if($script:Entered -eq '__BACK__'){throw [OperationCanceledException]::new('Back to menu.')};if($script:Entered -eq '__QUIT__'){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$script:Entered}
    function Invoke-PcHyperVEmergencyWorker {param([guid]$Id);$script:Chosen.Add($Id)}
    function Wait-PcMenuReturn {$script:Waits++}
    foreach($value in @('1','2','B')){$script:Choices.Enqueue($value)};$script:Entered=$script:VmId.ToString();Start-PcHyperVEmergencyMenu
    Assert ($script:SelectCalls -eq 1 -and $script:Chosen.Count -eq 2 -and $script:Chosen[0] -eq $script:VmId -and $script:Chosen[1] -eq $script:VmId) 'Arrow selection and explicit GUID input route through the same emergency action'
    $script:Choices.Enqueue('2');$script:Choices.Enqueue('B');$script:Entered='424242';Start-PcHyperVEmergencyMenu
    Assert ($script:Chosen.Count -eq 2 -and $script:Waits -eq 1) 'Arbitrary PID input is rejected rather than dispatched'
    $script:Choices.Enqueue('2');$script:Choices.Enqueue('B');$script:Entered='__BACK__';Start-PcHyperVEmergencyMenu
    Assert ($script:Chosen.Count -eq 2 -and $script:Waits -eq 1) 'Back from the GUID prompt returns to the emergency menu without action or error'
    $script:Choices.Enqueue('2');$script:Entered='__QUIT__'
    Assert (Throws {Start-PcHyperVEmergencyMenu}) 'Ctrl+C quit requests propagate without being converted into Back'
    $source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/HyperV-Emergency.ps1'))
    $published=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
    $embedded=($published -split '# BEGIN HYPERV EMERGENCY',2)[1] -split '# END HYPERV EMERGENCY',2
    Assert ($embedded[0].Replace("`r`n","`n").Trim() -ceq $source.Replace("`r`n","`n").Trim()) 'Published emergency module matches maintained source'
    $tokens=$null;$errors=$null;$null=[Management.Automation.Language.Parser]::ParseInput($published,[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) 'Assembled toolkit syntax is valid'
    $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($published,[ref]$tokens,[ref]$errors)
    $export=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Export-PcSearchResults'},$true)
    . ([scriptblock]::Create($export.Extent.Text))
    $script:Inputs=[Collections.Generic.Queue[string]]::new()
    function Read-PcInput($Prompt){$script:Inputs.Dequeue()}
    $path=Join-Path $root 'emergency.json';$script:Inputs.Enqueue('JSON');$script:Inputs.Enqueue($path);Export-PcSearchResults $report
    $saved=[IO.File]::ReadAllText($path)|ConvertFrom-Json
    Assert (-not $saved.Complete -and $saved.Results[0].Data -match '424242' -and $saved.Results[0].Status -eq 'UNKNOWN') 'Shared export preserves target identity and uncertain emergency outcome'
    Assert ($source -notmatch 'Stop-Process|taskkill|Invoke-CimMethod|\.Terminate\(' -and $source -match 'SafeProcessHandle' -and $source -match 'Ticks/10L') 'No process-name/PID kill fallback; native gate uses a pinned handle and microsecond creation identity'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'All emergency worker tests passed; all VMs/processes/handles mocked, no native process/cluster API invoked.'
