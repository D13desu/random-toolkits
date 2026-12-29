# Explicit emergency action only. No process-name/bulk kill, remote targeting or automatic remediation.
function Initialize-PcHyperVEmergencyNative {
    if('ToolkitHyperVEmergency.WorkerHandle' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
namespace ToolkitHyperVEmergency {
    // Own the handle explicitly across .NET Framework and modern PowerShell runtimes.
    public sealed class WorkerSafeProcessHandle : SafeHandleZeroOrMinusOneIsInvalid {
        public WorkerSafeProcessHandle() : base(true) { }
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool CloseHandle(IntPtr value);
        protected override bool ReleaseHandle() { return CloseHandle(handle); }
    }
    public sealed class WorkerHandle : IDisposable {
        [StructLayout(LayoutKind.Sequential)] private struct NativeTime { public uint Low; public uint High; }
        [DllImport("kernel32.dll", SetLastError=true)] private static extern WorkerSafeProcessHandle OpenProcess(uint access, bool inherit, uint id);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool GetProcessTimes(WorkerSafeProcessHandle handle, out NativeTime birth, out NativeTime exit, out NativeTime kernel, out NativeTime user);
        [DllImport("kernel32.dll", EntryPoint="QueryFullProcessImageNameW", ExactSpelling=true, CharSet=CharSet.Unicode, SetLastError=true)] private static extern bool QueryFullProcessImageName(WorkerSafeProcessHandle handle, uint flags, StringBuilder name, ref uint size);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern uint WaitForSingleObject(WorkerSafeProcessHandle handle, uint milliseconds);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool TerminateProcess(WorkerSafeProcessHandle handle, uint exitCode);
        [DllImport("clusapi.dll", ExactSpelling=true, CharSet=CharSet.Unicode)] private static extern uint GetNodeClusterState(string node, out uint state);
        private readonly WorkerSafeProcessHandle handle;
        private WorkerHandle(WorkerSafeProcessHandle value) { handle=value; }
        public static uint ReadClusterState(string node) {
            uint state; uint error=GetNodeClusterState(node,out state);
            if(error!=0) throw new Win32Exception((int)error);
            return state;
        }
        public static WorkerHandle OpenVerified(uint id, string expectedImage, DateTime expectedBirthUtc) {
            if(id==0) throw new InvalidOperationException("PID zero is not a VM worker.");
            WorkerSafeProcessHandle value=OpenProcess(0x00101001,false,id); // query limited information + terminate + synchronize
            if(value.IsInvalid) { int error=Marshal.GetLastWin32Error(); value.Dispose(); throw new Win32Exception(error); }
            try {
                uint length=32768; var name=new StringBuilder((int)length);
                if(!QueryFullProcessImageName(value,0,name,ref length)) throw new Win32Exception(Marshal.GetLastWin32Error());
                if(!String.Equals(Path.GetFullPath(name.ToString()),Path.GetFullPath(expectedImage),StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("Pinned process image differs from the verified system worker path.");
                NativeTime birth,exit,kernel,user;
                if(!GetProcessTimes(value,out birth,out exit,out kernel,out user)) throw new Win32Exception(Marshal.GetLastWin32Error());
                long fileTime=((long)birth.High<<32)|birth.Low;
                // WMI datetime has microsecond precision; compare to the same precision, not a seconds-wide tolerance.
                if(DateTime.FromFileTimeUtc(fileTime).Ticks/10L!=expectedBirthUtc.ToUniversalTime().Ticks/10L) throw new InvalidOperationException("Pinned process creation time differs; possible PID reuse.");
                var result=new WorkerHandle(value);
                if(!result.IsAlive()) throw new InvalidOperationException("The selected worker has already exited.");
                return result;
            } catch { value.Dispose(); throw; }
        }
        public bool IsAlive() {
            uint state=WaitForSingleObject(handle,0);
            if(state==258) return true;
            if(state==0) return false;
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public bool TerminateAndWait() {
            if(!IsAlive()) throw new InvalidOperationException("The verified worker exited before termination.");
            if(!TerminateProcess(handle,1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            uint state=WaitForSingleObject(handle,5000);
            if(state==0) return true;
            if(state==258) return false;
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public void Dispose() { handle.Dispose(); }
    }
}
'@ -ErrorAction Stop
}
function Get-PcHyperVWorkerImage {
    $windows=[Environment]::GetFolderPath('Windows')
    if(-not $windows){throw 'Windows system directory is unavailable.'}
    [IO.Path]::GetFullPath((Join-Path $windows 'System32\vmwp.exe'))
}
function Get-PcHyperVWorkerCommandId([string]$CommandLine) {
    # Supported vmwp layout: executable followed by an exact GUID argument, optionally quoted/braced.
    # Refuse unknown layouts instead of finding a GUID substring anywhere in the command line.
    $pattern='^\s*(?:"[^"]+"|[^\s"]+)\s+(?:"(?<vm>\{?[0-9a-fA-F-]{36,38}\}?)"|(?<vm>\{?[0-9a-fA-F-]{36,38}\}?))(?=\s|$)'
    $match=[regex]::Match($CommandLine,$pattern)
    $id=[guid]::Empty
    if(-not $match.Success -or -not [guid]::TryParse($match.Groups['vm'].Value,[ref]$id)){throw 'Worker command line is unavailable or not in the supported exact-GUID argument format.'}
    $id
}
function Get-PcHyperVWorkerIdentity([guid]$Id) {
    Assert-PcHyperVCommands @('Get-CimInstance')
    $vm=Get-PcHyperVSelectedVm $Id
    $systems=@(Get-CimInstance -Namespace root/virtualization/v2 -ClassName Msvm_ComputerSystem -Filter ("Name='$($Id.ToString())'") -OperationTimeoutSec 5 -ErrorAction Stop)
    if($systems.Count -ne 1 -or [string]$systems[0].Name -ine $Id.ToString()){throw 'Hyper-V provider did not return one exact VM identity.'}
    [uint32]$workerId=0
    if(-not [uint32]::TryParse([string]$systems[0].ProcessID,[ref]$workerId) -or $workerId -eq 0){throw 'Hyper-V reports no live worker PID for this VM. Nothing will be terminated.'}
    $processes=@(Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=$workerId") -Property ProcessId,Name,ExecutablePath,CommandLine,CreationDate -OperationTimeoutSec 5 -ErrorAction Stop)
    if($processes.Count -ne 1){throw 'Worker process lookup was absent or ambiguous.'};$process=$processes[0]
    $image=Get-PcHyperVWorkerImage
    if([uint32]$process.ProcessId -ne $workerId -or [string]$process.Name -ine 'vmwp.exe' -or -not $process.ExecutablePath -or [IO.Path]::GetFullPath([string]$process.ExecutablePath) -ine $image){throw 'The provider PID is not the expected local System32 vmwp.exe process.'}
    if((Get-PcHyperVWorkerCommandId ([string]$process.CommandLine)) -ne $Id){throw 'Worker command-line GUID differs from the selected VM.'}
    if($process.CreationDate -isnot [datetime]){throw 'Worker creation time is unavailable; PID identity cannot be verified.'}
    [pscustomobject]@{Host=(Get-PcHyperVHost);VMId=$Id;VMName=[string]$vm.Name;VMState=[string]$vm.State;VM=$vm;ProcessId=$workerId;Image=$image;CommandLine=[string]$process.CommandLine;CreatedUtc=$process.CreationDate.ToUniversalTime()}
}
function Get-PcHyperVClusterState {
    try{$service=Get-Service -Name ClusSvc -ErrorAction Stop}catch{
        if($_.FullyQualifiedErrorId -like 'NoServiceFoundForGivenName*'){return 0}
        throw
    }
    if(-not $service -or $service.Name -ine 'ClusSvc'){throw 'Cluster service identity is uncertain.'}
    Initialize-PcHyperVEmergencyNative
    [ToolkitHyperVEmergency.WorkerHandle]::ReadClusterState((Get-PcHyperVHost))
}
function Get-PcHyperVWorkerOwnership($Vm) {
    if($Vm.IsClustered -isnot [bool]){throw 'VM clustered-state flag is unavailable; ownership cannot be established.'}
    $state=Get-PcHyperVClusterState
    if($state -in @(0,1)){
        if($Vm.IsClustered){throw 'Clustered VM on a host without verified running cluster ownership.'}
        return [pscustomobject]@{Kind='Standalone';GroupId='';Owner=(Get-PcHyperVHost);State=[string]$state;Recovery='No cluster role identified by these checks.'}
    }
    if($state -ne 19){throw 'Local cluster membership/ownership is unavailable or the configured cluster is not running. Action blocked.'}
    Assert-PcHyperVCommands @('Get-ClusterGroup')
    $groups=@(Get-ClusterGroup -VMId ([guid]$Vm.Id) -Cluster '.' -ErrorAction Stop)
    if(-not $groups.Count -and -not $Vm.IsClustered){return [pscustomobject]@{Kind='Standalone';GroupId='';Owner=(Get-PcHyperVHost);State='NoVMRole';Recovery='No cluster group returned for this nonclustered VM.'}}
    if($groups.Count -ne 1 -or -not $Vm.IsClustered){throw 'Cluster role registration is absent, ambiguous or inconsistent with the VM.'}
    $group=$groups[0];$groupId=[guid]::Empty
    if(-not [guid]::TryParse([string]$group.Id,[ref]$groupId) -or $groupId -eq [guid]::Empty -or [string]$group.OwnerNode.Name -ine (Get-PcHyperVHost) -or [string]$group.OwnerNode.State -ne 'Up' -or [string]$group.State -notin @('Online','Failed','PartialOnline')){throw 'Cluster group identity, local ownership or stable owner state cannot be verified.'}
    [pscustomobject]@{Kind='Clustered';GroupId=$groupId.ToString();Owner=[string]$group.OwnerNode.Name;State=[string]$group.State;Recovery='Cluster recovery policies may restart or fail over this VM. No policies are changed.'}
}
function Assert-PcHyperVWorkerUnchanged($Before,$After,$BeforeOwner,$AfterOwner) {
    if($Before.Host -ine $After.Host -or $Before.VMId -ne $After.VMId -or $Before.ProcessId -ne $After.ProcessId -or $Before.CreatedUtc.Ticks -ne $After.CreatedUtc.Ticks -or $Before.Image -ine $After.Image -or $Before.CommandLine -cne $After.CommandLine -or $Before.VMState -ne $After.VMState){throw 'VM/worker identity or state changed during confirmation. Action blocked; inspect and select again.'}
    if($BeforeOwner.Kind -ne $AfterOwner.Kind -or $BeforeOwner.GroupId -ne $AfterOwner.GroupId -or $BeforeOwner.Owner -ine $AfterOwner.Owner -or $BeforeOwner.State -ne $AfterOwner.State){throw 'Cluster ownership/state changed during confirmation. Action blocked.'}
}
function Open-PcHyperVWorkerHandle($Identity) {
    Initialize-PcHyperVEmergencyNative
    [ToolkitHyperVEmergency.WorkerHandle]::OpenVerified([uint32]$Identity.ProcessId,$Identity.Image,$Identity.CreatedUtc)
}
function Invoke-PcHyperVEmergencyWorker {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
    param([Parameter(Mandatory=$true)][guid]$Id)
    if($Id -eq [guid]::Empty){throw 'A nonempty VM GUID is required.'}
    Assert-PcMaintenanceAdmin
    if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){throw 'Use 64-bit PowerShell for emergency worker and cluster identity checks.'}
    $before=Get-PcHyperVWorkerIdentity $Id;$owner=Get-PcHyperVWorkerOwnership $before.VM
    $displayName=ConvertTo-PcBrowserDisplayText $before.VMName
    Write-Host ("EMERGENCY: terminate ONE VM worker`nHost: $($before.Host)`nVM: $displayName`nVM GUID: $Id`nVM state: $($before.VMState)`nWorker PID: $($before.ProcessId)`nCreated UTC: $($before.CreatedUtc.ToString('o'))`nImage: $($before.Image)`nOwnership: $($owner.Kind) / $($owner.Owner)`n$($owner.Recovery)") -ForegroundColor Yellow
    Write-Host 'Equivalent to abrupt power loss: unsaved guest work is lost and disk/filesystem corruption is possible. No graceful shutdown or recovery is performed.' -ForegroundColor Red
    if(-not $PSCmdlet.ShouldProcess(("$($before.Host) | $displayName | $Id | PID $($before.ProcessId)"),'EMERGENCY terminate the verified VM worker; possible guest data loss/corruption')){return}
    $phrase='TERMINATE '+$Id.ToString()
    if((Read-Host ("Type exactly '$phrase' to proceed; Enter cancels")) -cne $phrase){Write-Host 'Cancelled; no termination requested.';return}
    $fresh=Get-PcHyperVWorkerIdentity $Id;$freshOwner=Get-PcHyperVWorkerOwnership $fresh.VM
    Assert-PcHyperVWorkerUnchanged $before $fresh $owner $freshOwner
    $handle=$null;$report=New-PcHyperVReport $fresh.VM 'Emergency VM worker action'
    $report.Note='Emergency worker termination is abrupt power loss with possible guest data loss/corruption. Only one verified local process handle is targeted. Exit/post-state observations do not prove guest/disk health or prevent cluster recovery/restart. No automatic retry, VM lifecycle command, cluster policy change or recovery is performed.'
    try{
        $handle=Open-PcHyperVWorkerHandle $fresh
        # Pin the original process, then recheck provider identity and ownership immediately before the action.
        $final=Get-PcHyperVWorkerIdentity $Id;$finalOwner=Get-PcHyperVWorkerOwnership $final.VM
        Assert-PcHyperVWorkerUnchanged $fresh $final $freshOwner $finalOwner
        if(-not $handle.IsAlive()){throw 'Pinned worker exited before termination. Nothing will be targeted by PID.'}
        $exited=$false;$failure=''
        try{$exited=$handle.TerminateAndWait()}catch{$failure=$_.Exception.Message}
        if($failure){
            Add-PcHyperVEvidence $report 'Emergency action' 'UNKNOWN' 'Worker termination outcome uncertain' $fresh.Image ([ordered]@{VMId=$Id.ToString();ProcessId=$fresh.ProcessId;CreatedUtc=$fresh.CreatedUtc.ToString('o');Ownership=$finalOwner;Error=$failure}) 'Native termination/exit observation raised an error. Termination may already have occurred. Inspect current VM/worker state before any further action; no automatic retry.'
            Add-PcHyperVCoverage $report 'Termination/exit observation' 'UNKNOWN' $failure
        }else{
            Add-PcHyperVEvidence $report 'Emergency action' $(if($exited){'INFO'}else{'WARNING'}) 'Verified VM worker termination requested' $fresh.Image ([ordered]@{VMId=$Id.ToString();ProcessId=$fresh.ProcessId;CreatedUtc=$fresh.CreatedUtc.ToString('o');WorkerExitObserved=[bool]$exited;Ownership=$finalOwner;FinishedUtc=[datetime]::UtcNow.ToString('o')}) 'Only the pinned worker was targeted. Process exit does not prove a healthy/off VM or intact guest disks. Recovery policies may start another worker.'
            if(-not $exited){Add-PcHyperVCoverage $report 'Worker exit' 'UNKNOWN' 'Worker exit was not observed within five seconds; no retry or fallback kill was attempted.'}
        }
        try{$after=Get-PcHyperVSelectedVm $Id;Add-PcHyperVEvidence $report 'VM' 'INFO' 'Observed post-action state' 'Get-VM' ($after|Select-Object Id,Name,State,Status) 'Observed state only; no VM lifecycle action performed.'}catch{Add-PcHyperVCoverage $report 'Post-action VM query' 'UNKNOWN' $_.Exception.Message}
        $report
    }finally{if($handle){$handle.Dispose()}}
}
function Start-PcHyperVEmergencyMenu {
    $state=@{}
    while($true){
        $choice=Read-PcCategoryMenu 'Hyper-V > Emergency actions' @((New-PcMenuItem '1' 'Terminate worker - select VM' 'Change' 'Abrupt power loss; Administrator and exact typed confirmation'),(New-PcMenuItem '2' 'Terminate worker - enter VM GUID' 'Change' 'Same identity/ownership checks; no arbitrary PID input')) $state 'Last resort for a stuck VM. Unsaved work and disk/filesystem integrity are at risk; cluster recovery may restart/fail over the VM.'
        if($null -eq $choice -or $choice -in @('B','0')){return}
        try{
            $id=[guid]::Empty
            switch($choice){'1'{$vm=Select-PcHyperVVm;if(-not $vm){continue};$id=[guid]$vm.Id}'2'{$text=Read-PcInput 'Local VM GUID';if(-not [guid]::TryParse($text,[ref]$id) -or $id -eq [guid]::Empty){throw 'Enter one valid, nonempty VM GUID.'}}default{continue}}
            $report=Invoke-PcHyperVEmergencyWorker -Id $id
            if($report){Show-PcHyperVReport $report}
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
