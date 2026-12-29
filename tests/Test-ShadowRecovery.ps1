$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Shadow-Recovery.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function Reject($Action,[string]$Message){$failed=$false;try{& $Action}catch{$failed=$true};Assert $failed $Message}
$root=Join-Path ([IO.Path]::GetTempPath()) ('shadow-test-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($root)
try{
    Initialize-PcShadowNative
    Assert ($null -ne ('PcShadowRecovery.Native' -as [type])) 'Native interop compiles without accessing a snapshot or invoking Windows APIs'
    Assert ((Test-PcShadowRelative 'Users\Technician\invoice.txt') -eq 'Users\Technician\invoice.txt') 'Literal relative source paths are retained'
    foreach($bad in @('..\file','a\..\file','\rooted','C:\live','file:stream','CON.txt','a.\b','dir\\file','a/b','a*','LPT1',('COM'+[char]0xB9+'.txt'),('bad'+[char]27+'name'))){Reject {Test-PcShadowRelative $bad} ('Reject unsafe source: '+(ConvertTo-PcShadowDisplay $bad))}
    Assert ([PcShadowRecovery.Native]::Root('\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy12\') -eq '\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy12') 'Only canonical supported VSS roots are accepted'
    foreach($bad in @('C:\Windows','\\server\share','\\?\GLOBALROOT\Device\HarddiskVolume1','\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy12\live','\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy0')){Reject {[PcShadowRecovery.Native]::Root($bad)} 'Reject arbitrary device/root paths'}
    $script:Raw=[pscustomobject]@{ID='{11111111-2222-3333-4444-555555555555}';VolumeName='\\?\Volume{aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee}\';DeviceObject='\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy12';InstallDate=[datetime]::UtcNow;State=12;ClientAccessible=$true}
    $script:Missing=$false;$script:Denied=$false;$script:Filter=''
    function Get-CimInstance {
        [CmdletBinding()]param([string]$ClassName,[string]$Filter,[int]$OperationTimeoutSec)
        Assert ($OperationTimeoutSec -eq 5) 'CIM snapshot inventory requests a bounded operation timeout'
        if($script:Denied){throw 'Access denied fixture'}
        if($ClassName -eq 'Win32_Volume'){return [pscustomobject]@{DeviceID=$script:Raw.VolumeName;DriveLetter='C:';Label='Fixture'}}
        $script:Filter=$Filter;if(-not $script:Missing){$script:Raw}
    }
    $inventory=Get-PcShadowInventory;$snapshot=$inventory.Results[0]
    Assert ($inventory.Complete -and $snapshot.VolumeId -eq [guid]'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee') 'Inventory maps snapshots by stable volume GUID'
    Assert-PcShadowIdentity $snapshot
    Assert ($script:Filter -eq "ID='{11111111-2222-3333-4444-555555555555}'") 'Revalidation targets the exact snapshot GUID, never a device-number-only lookup'
    $script:Raw.DeviceObject='\\?\GLOBALROOT\Device\HarddiskVolumeShadowCopy99';Reject {Assert-PcShadowIdentity $snapshot} 'Changed device mapping stops access';$script:Raw.DeviceObject=$snapshot.Device
    $script:Missing=$true;Reject {Assert-PcShadowIdentity $snapshot} 'Deleted snapshots never fall back to live files';$script:Missing=$false
    $script:Denied=$true;$failedInventory=Get-PcShadowInventory
    Assert (-not $failedInventory.Complete -and $failedInventory.Errors.Count -gt 0) 'Denied inventory remains incomplete instead of claiming no backups exist';$script:Denied=$false
    function New-Entry([string]$Path,[uint32]$Attributes=0,[long]$Length=12){[pscustomobject]@{Name=($Path -split '\\')[-1];RelativePath=$Path;Attributes=$Attributes;Length=$Length;LastWriteUtc=[datetime]'2026-01-01Z';Directory=(($Attributes -band 16) -ne 0)}}
    foreach($attribute in @(0x400,0x1000,0x4000,0x40000,0x400000)){Assert ([bool](Get-PcShadowSkipReason (New-Entry link $attribute))) 'Reparse/EFS/offline/recall entries are explicitly unsupported'}
    $script:Visited=[Collections.Generic.List[string]]::new()
    function Get-PcShadowFolder($Snapshot,[string]$RelativePath,[int]$Maximum=1000){
        $script:Visited.Add($RelativePath)
        $entries=if($RelativePath -eq ''){@((New-Entry docs 16),(New-Entry junction (16 -bor 0x400)),(New-Entry root.txt))}elseif($RelativePath -eq 'docs'){@((New-Entry 'docs\invoice.txt'),(New-Entry 'docs\cloud.txt' 0x400000))}else{throw 'Unexpected traversal'}
        [pscustomobject]@{Entries=@($entries | Select-Object -First $Maximum);Truncated=($entries.Count -gt $Maximum)}
    }
    $search=Find-PcShadowFiles $snapshot '' '*.txt'
    Assert ($search.Results.Count -eq 2 -and $search.Examined -eq 5 -and $search.Skipped -eq 2 -and $script:Visited -notcontains 'junction') 'Search finds files without traversing reparse directories or hydrating cloud files'
    Assert ($search.Complete -and $search.Note -match 'Skipped') 'Traversal completion stays distinct from complete filesystem coverage'
    $limited=Find-PcShadowFiles $snapshot '' '*' -MaximumResults 1
    Assert (-not $limited.Complete -and $limited.Results.Count -eq 1) 'Result bound reports incomplete traversal'
    $limited=Find-PcShadowFiles $snapshot '' '*' -MaximumEntries 1
    Assert (-not $limited.Complete -and $limited.Examined -le 1) 'Entry/listing bounds are enforced'
    function Get-PcShadowFolder {throw 'Snapshot disappeared fixture'}
    $gone=Find-PcShadowFiles $snapshot '' '*'
    Assert (-not $gone.Complete -and $gone.Errors.Count -eq 1) 'Search failure preserves partial coverage'
    $entry=New-Entry 'docs\invoice.txt'
    $script:DestinationCount=0;$script:CopyMode='Success';$script:Containers=[Collections.Generic.List[string]]::new();$script:IdentityChecks=0
    function Assert-PcMaintenanceAdmin {}
    function Assert-PcShadowIdentity {
        $script:IdentityChecks++
        if($script:CopyMode -eq 'Vanished' -and $script:IdentityChecks -eq 3){throw 'Snapshot deleted before commit fixture'}
    }
    Add-Type -TypeDefinition @'
using System;using System.IO;
public sealed class PcShadowFaultStream : MemoryStream {
 public bool Cancel;public PcShadowFaultStream(bool cancel):base(new byte[12]){Cancel=cancel;}
 public override int Read(byte[] b,int o,int c){if(Position>0){if(Cancel)throw new OperationCanceledException("Fixture interruption");throw new IOException("Fixture read failure");}return base.Read(b,o,4);}
}
'@
    function Open-PcShadowSource {
        $stream=if($script:CopyMode -eq 'ReadFailure'){[PcShadowFaultStream]::new($false)}elseif($script:CopyMode -eq 'Cancel'){[PcShadowFaultStream]::new($true)}else{[IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('hello shadow'))}
        $source=[pscustomobject]@{Stream=$stream};$source | Add-Member ScriptMethod Dispose {$this.Stream.Dispose()};$source
    }
    function New-PcShadowDestination {
        $script:DestinationCount++;$container=Join-Path $root ([guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($container);$script:Containers.Add($container)
        if($script:CopyMode -eq 'Collision'){[IO.File]::WriteAllText((Join-Path $container 'invoice.txt'),'existing')}
        $destination=[pscustomobject]@{Container=$container};$destination | Add-Member ScriptMethod Dispose {};$destination
    }
    function New-PcShadowOutput($Destination,[string]$Name){[IO.File]::Open((Join-Path $Destination.Container $Name),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)}
    function Complete-PcShadowOutput($Destination,[string]$Temporary,[string]$Name){[IO.File]::Move((Join-Path $Destination.Container $Temporary),(Join-Path $Destination.Container $Name))}
    $null=Copy-PcShadowFile $snapshot $entry 'C:\Recovery' -WhatIf
    Assert ($script:DestinationCount -eq 0) 'WhatIf never creates a folder, report or file'
    foreach($path in @('relative','\\server\share','\\?\C:\device','C:\..\live')){Reject {Copy-PcShadowFile $snapshot $entry $path -Confirm:$false} 'Unsafe destination fails before any output is created'}
    $script:IdentityChecks=0;$copy=Copy-PcShadowFile $snapshot $entry 'C:\Recovery' -Confirm:$false
    $container=$script:Containers[$script:Containers.Count-1];$actualFile=Join-Path $container 'invoice.txt'
    Assert ($copy.Complete -and $copy.BytesCopied -eq 12 -and $copy.Status -eq 'COMPLETE' -and [IO.File]::ReadAllText($actualFile) -eq 'hello shadow') 'One complete unnamed data stream is committed under its selected basename'
    Assert ($script:IdentityChecks -eq 3 -and -not $copy.PartialPath) 'Identity is revalidated after copying and before final rename'
    $reportPath=@([IO.Directory]::GetFiles($container,'._report_*.json'))[0];$saved=Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    Assert ($saved.Complete -and $saved.SnapshotId -eq $snapshot.Id.ToString() -and $saved.SourceRelativePath -eq $entry.RelativePath) 'Saved report preserves snapshot identity, original path and completed bytes'
    Assert (@([IO.Directory]::GetFiles($container,'._started_*.json')).Count -eq 1) 'A PARTIAL receipt is saved before streaming starts'
    foreach($mode in @('ReadFailure','Vanished','Collision')){
        $script:CopyMode=$mode;$script:IdentityChecks=0;$copy=Copy-PcShadowFile $snapshot $entry 'C:\Recovery' -Confirm:$false;$container=$script:Containers[$script:Containers.Count-1]
        Assert (-not $copy.Complete -and $copy.Status -eq 'PARTIAL' -and $copy.Error) ($mode+': failure is never reported as a successful recovery')
        Assert (@([IO.Directory]::GetFiles($container,'._partial_*.bin')).Count -eq 1) ($mode+': staging output is retained with an explicit partial name')
        if($mode -eq 'Collision'){Assert ([IO.File]::ReadAllText((Join-Path $container 'invoice.txt')) -eq 'existing') 'An existing destination file is never overwritten'}
        else{Assert (-not [IO.File]::Exists((Join-Path $container 'invoice.txt'))) 'Failed copies never receive the final source basename'}
    }
    $script:CopyMode='Cancel';$script:IdentityChecks=0;Reject {Copy-PcShadowFile $snapshot $entry 'C:\Recovery' -Confirm:$false} 'Interruption propagates instead of returning success'
    $container=$script:Containers[$script:Containers.Count-1];$saved=Get-Content -LiteralPath @([IO.Directory]::GetFiles($container,'._report_*.json'))[0] -Raw | ConvertFrom-Json
    Assert (-not $saved.Complete -and $saved.BytesCopied -eq 4 -and $saved.Error -match 'Interrupted') 'Interrupted copy retains a partial report and committed byte count'
    $script:Choice='2';$script:Prompts=0;$script:Shown=$null
    function Read-PcCategoryMenu {param($Title,$Items,$State,$Description)if($script:Choice -eq 'B'){return 'B'};$script:Choice='B';'2'}
    function Read-PcInput {param($Prompt)$script:Prompts++;if($script:Prompts -eq 1){'C:\Recovery'}else{'n'}}
    function Show-PcBrowserEvidence($Row,$Title){$script:Shown=$Row}
    $before=$script:DestinationCount;Show-PcShadowFile $snapshot $entry
    Assert ($script:DestinationCount -eq $before) 'Declining exact file preview performs no recovery'
    $items=@(ConvertTo-PcShadowMenuItems @((New-Entry ('evil'+[char]27+'name')),(New-Entry safe.txt)))
    Assert ($items[0].Label -notmatch [string][char]27 -and $items[0].DisabledReason) 'Hostile filenames cannot inject terminal controls and remain disabled'
    # Safe native destination-only checks use a newly owned synthetic temp folder; no VSS APIs are called.
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT){
        $lease=$null;$stream=$null
        try{
            $lease=[PcShadowRecovery.Native]::Prepare($root,[Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
            $stream=[PcShadowRecovery.Native]::WriteNew($lease,'fixture.bin');$stream.WriteByte(42);$stream.Dispose();$stream=$null
            Reject {[PcShadowRecovery.Native]::WriteNew($lease,'fixture.bin')} 'Native CREATE_NEW rejects existing files'
            $stream=[PcShadowRecovery.Native]::WriteNew($lease,'partial.bin');$stream.WriteByte(24);$stream.Dispose();$stream=$null
            Reject {[PcShadowRecovery.Native]::Commit($lease,'partial.bin','fixture.bin')} 'Native final rename never replaces an existing file'
            [PcShadowRecovery.Native]::Commit($lease,'partial.bin','final.bin')
            Assert ([IO.File]::ReadAllBytes((Join-Path $lease.Container 'final.bin'))[0] -eq 24) 'Native destination handles and non-overwriting commit work on a synthetic fixture'
        }finally{if($stream){$stream.Dispose()};if($lease){$lease.Dispose()}}
    }else{Write-Host 'SKIP: Windows native directory/ACL/copy-out calls require Windows; covered by Windows CI.'}
    $scriptText=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
    Assert ($scriptText -match "Checks=@\('disk-helper','disk','shadow-recovery'\)" -and $scriptText -match 'Start-PcShadowRecovery') 'Storage menu integrates one recovery entry without duplicating disk tools'
    Assert ($scriptText -notmatch 'Invoke-CimMethod[^\r\n]*ShadowCopy') 'No shadow-copy create/delete provider methods are introduced'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'Shadow recovery synthetic tests passed.'
