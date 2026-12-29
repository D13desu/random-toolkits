# Existing local VSS snapshots only. Source access never requests write/backup privileges.
function Initialize-PcShadowNative {
    if('PcShadowRecovery.Native' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
namespace PcShadowRecovery {
 public sealed class Entry {
  public string Name; public string RelativePath; public uint Attributes; public long Length; public DateTime LastWriteUtc;
  public bool Directory { get {return (Attributes & 16)!=0;} }
 }
 public sealed class Listing {public Entry[] Entries; public bool Truncated;}
 public sealed class Source : IDisposable {
  public FileStream Stream; public long Length; public long LastWriteTicks;
  public void Dispose(){if(Stream!=null)Stream.Dispose();}
 }
 public sealed class Destination : IDisposable {
  internal List<SafeFileHandle> Handles=new List<SafeFileHandle>(); public string Container;
  public void Dispose(){foreach(var h in Handles)h.Dispose();Handles.Clear();}
 }
 public sealed class FindHandle : SafeHandleZeroOrMinusOneIsInvalid {
  public FindHandle():base(true){} protected override bool ReleaseHandle(){return Native.FindClose(handle);}
 }
 public static class Native {
  [StructLayout(LayoutKind.Sequential)] struct FileTime {public uint Low,High; public long Ticks {get{return ((long)High<<32)|Low;}}}
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct FindData {
   public uint Attributes; public FileTime Creation,Access,Write;public uint SizeHigh,SizeLow,Reserved0,Reserved1;
   [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)]public string Name;
   [MarshalAs(UnmanagedType.ByValTStr,SizeConst=14)]public string Alternate;
  }
  [StructLayout(LayoutKind.Sequential)] struct FileInfo {
   public uint Attributes;public FileTime Creation,Access,Write;public uint Serial,SizeHigh,SizeLow,Links,IndexHigh,IndexLow;
  }
  [StructLayout(LayoutKind.Sequential)] struct SecurityAttributes {public int Length;public IntPtr Descriptor;public int Inherit;}
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle h,out FileInfo info);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern FindHandle FindFirstFileW(string pattern,out FindData data);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool FindNextFileW(FindHandle h,out FindData data);
  [DllImport("kernel32.dll",SetLastError=true)] internal static extern bool FindClose(IntPtr h);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder path,uint size,uint flags);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern uint GetDriveTypeW(string path);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool CreateDirectoryW(string path,ref SecurityAttributes security);
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text,uint revision,out IntPtr descriptor,out uint size);
  [DllImport("kernel32.dll")]static extern IntPtr LocalFree(IntPtr p);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool MoveFileW(string from,string to);
  static void Fail(){throw new Win32Exception(Marshal.GetLastWin32Error());}
  public static string Relative(string value) {
   if(value==null)throw new ArgumentException("Missing relative path.");
   if(value.Length==0)return "";
   if(value.Length>32000 || value.StartsWith("\\") || value.Contains("/"))throw new ArgumentException("Use a relative Windows path.");
   foreach(string part in value.Split('\\')) {
    if(part.Length==0 || part.Length>255 || part=="." || part==".." || part.EndsWith(".") || part.EndsWith(" ") ||
       Regex.IsMatch(part,@"[\x00-\x1f\x7f-\x9f<>:""/\\|?*]") || Regex.IsMatch(part,@"^(CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9\u00b9\u00b2\u00b3]|LPT[1-9\u00b9\u00b2\u00b3])(?:\.|$)",RegexOptions.IgnoreCase))
     throw new ArgumentException("Unsafe or unsupported filename component.");
   }
   return value;
  }
  public static string Root(string value) {
   if(value==null || !Regex.IsMatch(value,@"^\\\\\?\\GLOBALROOT\\Device\\HarddiskVolumeShadowCopy[1-9][0-9]*\\?$",RegexOptions.IgnoreCase))
    throw new ArgumentException("Unsupported VSS device path.");
   return value.TrimEnd('\\');
  }
  static FileInfo Info(SafeFileHandle h){FileInfo i;if(!GetFileInformationByHandle(h,out i))Fail();return i;}
  static SafeFileHandle Open(string path,uint access,uint share,uint disposition,uint flags) {
   var h=CreateFileW(path,access,share,IntPtr.Zero,disposition,flags,IntPtr.Zero);
   if(h.IsInvalid){int e=Marshal.GetLastWin32Error();h.Dispose();throw new Win32Exception(e);}return h;
  }
  static void DirectoryInfo(SafeFileHandle h) {
   var i=Info(h);if((i.Attributes & 16)==0 || (i.Attributes & (0x400|0x1000|0x40000|0x400000))!=0)throw new IOException("Not an ordinary directory; reparse points are skipped.");
  }
  static string SourceDirectory(string root,string relative) {
   string path=Root(root)+"\\";relative=Relative(relative);
   using(var h=Open(path,0x80,7,3,0x02200000)){DirectoryInfo(h);}
   if(relative.Length!=0)foreach(var part in relative.Split('\\')) {
    path=path.TrimEnd('\\')+"\\"+part;using(var h=Open(path,0x80,7,3,0x02200000)){DirectoryInfo(h);}
   }
   return path.TrimEnd('\\');
  }
  public static Listing List(string root,string relative,int maximum) {
   if(maximum<1 || maximum>10000)throw new ArgumentException("Invalid listing bound.");
   string path=SourceDirectory(root,relative);var rows=new List<Entry>();bool truncated=false;FindData d;
   using(var h=FindFirstFileW(path+"\\*",out d)) {
    if(h.IsInvalid){int e=Marshal.GetLastWin32Error();if(e==2)return new Listing{Entries=rows.ToArray()};throw new Win32Exception(e);}
    while(true) {
     if(d.Name!="." && d.Name!="..") {
      if(rows.Count>=maximum){truncated=true;break;}
      rows.Add(new Entry{Name=d.Name,RelativePath=relative.Length==0?d.Name:relative+"\\"+d.Name,Attributes=d.Attributes,
       Length=((long)d.SizeHigh<<32)|d.SizeLow,LastWriteUtc=DateTime.FromFileTimeUtc(d.Write.Ticks)});
     }
     if(!FindNextFileW(h,out d)){int e=Marshal.GetLastWin32Error();if(e!=18)throw new Win32Exception(e);break;}
    }
   }
   return new Listing{Entries=rows.ToArray(),Truncated=truncated};
  }
  public static Source Read(string root,string relative,long length,long writeTicks) {
   relative=Relative(relative);if(relative.Length==0)throw new ArgumentException("Select a file.");
   int index=relative.LastIndexOf('\\');SourceDirectory(root,index<0?"":relative.Substring(0,index));
   var h=Open(Root(root)+"\\"+relative,0x80000000,7,3,0x00200000);
   try {
    var i=Info(h);long size=((long)i.SizeHigh<<32)|i.SizeLow;
    if((i.Attributes & (16|0x400|0x1000|0x4000|0x40000|0x400000))!=0)throw new IOException("Directory, reparse, encrypted, offline or recall file is unsupported.");
    if(size!=length || DateTime.FromFileTimeUtc(i.Write.Ticks).Ticks!=writeTicks)throw new IOException("Source metadata changed; select the file again.");
    return new Source{Stream=new FileStream(h,FileAccess.Read,65536,false),Length=size,LastWriteTicks=writeTicks};
   }catch{h.Dispose();throw;}
  }
  public static Destination Prepare(string path,string sid) {
   if(!Regex.IsMatch(path??"",@"^[A-Za-z]:\\") || path.Contains("/") || path.Length>32000)throw new ArgumentException("Choose an existing absolute local drive directory.");
   string drive=path.Substring(0,3);Relative(path.Substring(3).TrimEnd('\\'));
   uint driveType=GetDriveTypeW(drive);if(driveType!=2 && driveType!=3)throw new IOException("Destination must be a local fixed or removable drive.");
   var lease=new Destination();
   try {
    string current="\\\\?\\"+drive;var h=Open(current,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);
    string tail=path.Substring(3).TrimEnd('\\');
    if(tail.Length!=0)foreach(string part in tail.Split('\\')){current=current.TrimEnd('\\')+"\\"+part;h=Open(current,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);}
    var actual=new StringBuilder(32768);uint count=GetFinalPathNameByHandleW(h,actual,(uint)actual.Capacity,2);
    if(count==0 || count>=actual.Capacity)throw new IOException("Cannot verify the physical destination.");
    if(!Regex.IsMatch(actual.ToString(),@"^\\Device\\HarddiskVolume[0-9]+(?:\\|$)",RegexOptions.IgnoreCase))throw new IOException("Destination is not a verified live local volume.");
    if(!Regex.IsMatch(sid??"",@"^S-1-[0-9-]+$"))throw new ArgumentException("Invalid recovery owner SID.");
    string container=path.TrimEnd('\\')+"\\Shadow-Recovery-"+DateTime.UtcNow.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N");
    IntPtr sd;uint size;
    if(!ConvertStringSecurityDescriptorToSecurityDescriptorW("O:"+sid+"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;"+sid+")",1,out sd,out size))Fail();
    try{var sa=new SecurityAttributes{Length=Marshal.SizeOf(typeof(SecurityAttributes)),Descriptor=sd};if(!CreateDirectoryW("\\\\?\\"+container,ref sa))Fail();}finally{LocalFree(sd);}
    lease.Container=container;h=Open("\\\\?\\"+container,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);return lease;
   }catch{lease.Dispose();throw;}
  }
  // Only fresh names inside the private recovery container are writable.
  public static FileStream WriteNew(Destination lease,string name) {
   if(lease==null || lease.Handles.Count==0 || String.IsNullOrEmpty(lease.Container))throw new IOException("Destination lease closed.");
   Relative(name);if(name.Contains("\\"))throw new ArgumentException("Basename required.");
   var h=Open("\\\\?\\"+lease.Container+"\\"+name,0x40000000,0,1,0x00200000);
   try{return new FileStream(h,FileAccess.Write,65536,false);}catch{h.Dispose();throw;}
  }
  public static void Commit(Destination lease,string temporary,string final) {
   Relative(temporary);Relative(final);if(temporary.Contains("\\") || final.Contains("\\") || lease.Handles.Count==0)throw new IOException("Invalid commit.");
   if(!MoveFileW("\\\\?\\"+lease.Container+"\\"+temporary,"\\\\?\\"+lease.Container+"\\"+final))Fail();
  }
 }
}
'@
}

function Test-PcShadowRelative([string]$Path) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Relative($Path)}
function ConvertTo-PcShadowRecord($Row) {
    $id=[guid]$Row.ID
    if($id -eq [guid]::Empty){throw 'Snapshot ID is missing.'}
    if([string]$Row.VolumeName -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$'){throw 'Unsupported snapshot volume identity.'}
    $volume=[guid]([string]$Row.VolumeName).Substring(11,36)
    Initialize-PcShadowNative
    $device=[PcShadowRecovery.Native]::Root([string]$Row.DeviceObject)
    $created=$null;if($Row.InstallDate -is [datetime]){$created=$Row.InstallDate.ToUniversalTime()}
    [pscustomobject]@{Id=$id;VolumeId=$volume;Device=$device;CreatedUtc=$created;State=$Row.State;ClientAccessible=$Row.ClientAccessible}
}
function Get-PcShadowInventory {
    $errors=[Collections.Generic.List[string]]::new();$snapshots=[Collections.Generic.List[object]]::new();$volumes=@();$complete=$true
    try{
        $raw=@(Get-CimInstance Win32_ShadowCopy -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 513)
        if($raw.Count -gt 512){$complete=$false;$errors.Add('Snapshot inventory capped at 512.')}
        foreach($row in @($raw | Select-Object -First 512)){
            try{$snapshots.Add((ConvertTo-PcShadowRecord $row))}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Unsupported snapshot: '+$_.Exception.Message)}
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Snapshot inventory unavailable: '+$_.Exception.Message)}
    try{$volumes=@(Get-CimInstance Win32_Volume -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 257);if($volumes.Count -gt 256){$complete=$false;$errors.Add('Volume inventory capped at 256.');$volumes=@($volumes | Select-Object -First 256)}}
    catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Volume labels unavailable: '+$_.Exception.Message)}
    [pscustomobject]@{CollectedUtc=[datetime]::UtcNow;Complete=$complete;Results=$snapshots.ToArray();Volumes=$volumes;Errors=$errors.ToArray()}
}
function Assert-PcShadowIdentity($Snapshot) {
    $rows=@(Get-CimInstance Win32_ShadowCopy -Filter ("ID='{0}'" -f ([guid]$Snapshot.Id).ToString('B')) -OperationTimeoutSec 5 -ErrorAction Stop)
    if($rows.Count -ne 1){throw 'Selected snapshot disappeared or cannot be identified. No live-file fallback is used.'}
    $now=ConvertTo-PcShadowRecord $rows[0]
    if($now.Id -ne $Snapshot.Id -or $now.VolumeId -ne $Snapshot.VolumeId -or $now.Device -ine $Snapshot.Device){throw 'Snapshot identity/device changed; stop and select again.'}
}
function Get-PcShadowSkipReason($Entry) {
    try{$null=Test-PcShadowRelative ([string]$Entry.RelativePath)}catch{return 'Unsupported filename: '+$_.Exception.Message}
    $attributes=[uint32]$Entry.Attributes
    if(($attributes -band 0x400) -ne 0){return 'Reparse point: not followed or recovered.'}
    if(($attributes -band (0x1000 -bor 0x40000 -bor 0x400000)) -ne 0){return 'Offline/cloud recall file: not hydrated.'}
    if(($attributes -band 0x4000) -ne 0){return 'EFS encrypted file: unsupported.'}
    return ''
}
function Get-PcShadowFolder($Snapshot,[string]$RelativePath,[int]$Maximum=1000) {
    $null=Test-PcShadowRelative $RelativePath;Assert-PcShadowIdentity $Snapshot
    $listing=[PcShadowRecovery.Native]::List($Snapshot.Device,$RelativePath,$Maximum)
    Assert-PcShadowIdentity $Snapshot
    $listing
}
function Find-PcShadowFiles {
    param($Snapshot,[string]$RelativePath,[string]$Pattern,[int]$MaximumResults=1000,[int]$MaximumEntries=100000,[int]$Seconds=120)
    $null=Test-PcShadowRelative $RelativePath
    if([string]::IsNullOrWhiteSpace($Pattern) -or $Pattern.Length -gt 200 -or $Pattern -match '[\\/:\x00-\x1f]'){throw 'Enter a filename wildcard only, for example *.docx or *invoice*.'}
    if($MaximumResults -lt 1 -or $MaximumResults -gt 1000 -or $MaximumEntries -lt 1 -or $MaximumEntries -gt 100000 -or $Seconds -lt 1 -or $Seconds -gt 120){throw 'Invalid search limits.'}
    $wildcard=[Management.Automation.WildcardPattern]::new($Pattern,[Management.Automation.WildcardOptions]::IgnoreCase)
    $queue=[Collections.Generic.Queue[object]]::new();$queue.Enqueue([pscustomobject]@{Path=$RelativePath;Depth=0})
    $results=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$seen=0;$skipped=0;$complete=$true
    while($queue.Count -gt 0){
        if($watch.Elapsed.TotalSeconds -ge $Seconds -or $seen -ge $MaximumEntries -or $results.Count -ge $MaximumResults){$complete=$false;$errors.Add('Search time/entry/result limit reached.');break}
        $folder=$queue.Dequeue()
        try{$listing=Get-PcShadowFolder $Snapshot $folder.Path ([Math]::Min(1000,$MaximumEntries-$seen))}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch{$complete=$false;$errors.Add($folder.Path+': '+$_.Exception.Message);break}
        if($listing.Truncated){$complete=$false;$errors.Add($folder.Path+': folder exceeds listing limit; some entries were omitted.')}
        foreach($entry in $listing.Entries){
            $seen++;$reason=Get-PcShadowSkipReason $entry
            if($reason){$skipped++;continue}
            if($entry.Directory){
                if($folder.Depth -ge 64 -or $queue.Count -ge 10000){$complete=$false;$skipped++;continue}
                $queue.Enqueue([pscustomobject]@{Path=$entry.RelativePath;Depth=$folder.Depth+1})
            }elseif($wildcard.IsMatch($entry.Name)){$results.Add($entry);if($results.Count -ge $MaximumResults){$complete=$false;break}}
        }
        Write-Progress -Activity 'Search snapshot filenames' -Status ("$seen entries; $($results.Count) matches; $skipped skipped")
    }
    Write-Progress -Activity 'Search snapshot filenames' -Completed
    [pscustomobject]@{SnapshotId=$Snapshot.Id;VolumeId=$Snapshot.VolumeId;Folder=$RelativePath;Pattern=$Pattern;Complete=$complete;Skipped=$skipped;Examined=$seen;Errors=$errors.ToArray();Results=$results.ToArray();Note='Filename search only. Skipped/denied entries are not searched; no absence-of-file guarantee.'}
}

# Small native wrappers allow isolated tests without touching real snapshots.
function Open-PcShadowSource($Snapshot,$Entry) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Read($Snapshot.Device,$Entry.RelativePath,$Entry.Length,$Entry.LastWriteUtc.Ticks)}
function New-PcShadowDestination([string]$Path) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Prepare($Path,[Security.Principal.WindowsIdentity]::GetCurrent().User.Value)}
function New-PcShadowOutput($Destination,[string]$Name) {[PcShadowRecovery.Native]::WriteNew($Destination,$Name)}
function Complete-PcShadowOutput($Destination,[string]$Temporary,[string]$Name) {[PcShadowRecovery.Native]::Commit($Destination,$Temporary,$Name)}
function Write-PcShadowRecoveryReport($Destination,$Report,[string]$Name) {
    $stream=$null
    try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Json -InputObject $Report -Depth 8));$stream=New-PcShadowOutput $Destination $Name;$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{if($stream){$stream.Dispose()}}
}
function Copy-PcShadowFile {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='Medium')]
    param($Snapshot,$Entry,[Parameter(Mandatory=$true)][string]$DestinationDirectory)
    Assert-PcMaintenanceAdmin
    if($Entry.Directory){throw 'Select one file; recursive folder recovery is not supported.'}
    $reason=Get-PcShadowSkipReason $Entry;if($reason){throw $reason}
    $null=Test-PcShadowRelative $Entry.Name
    if($Entry.Name.Contains('\') -or ($Entry.RelativePath -split '\\')[-1] -cne $Entry.Name){throw 'Source basename does not match the selected path.'}
    if($DestinationDirectory -notmatch '^[A-Za-z]:\\' -or $DestinationDirectory.Contains('/')){throw 'Choose an existing absolute local drive directory.'}
    $null=Test-PcShadowRelative $DestinationDirectory.Substring(3).TrimEnd('\')
    Assert-PcShadowIdentity $Snapshot
    if(-not $PSCmdlet.ShouldProcess($DestinationDirectory,('Copy one file from snapshot '+$Snapshot.Id+' into a new recovery folder; never overwrite'))){return}
    $source=$null;$destination=$null;$output=$null;$temporary='._partial_'+[guid]::NewGuid().ToString('N')+'.bin';$reportName='._report_'+[guid]::NewGuid().ToString('N')+'.json'
    $report=[pscustomobject]@{StartedUtc=[datetime]::UtcNow;FinishedUtc=$null;SnapshotId=$Snapshot.Id;VolumeId=$Snapshot.VolumeId;SnapshotCreatedUtc=$Snapshot.CreatedUtc;SourceDevice=$Snapshot.Device;SourceRelativePath=$Entry.RelativePath;SourceLength=[long]$Entry.Length;SourceLastWriteUtc=$Entry.LastWriteUtc;DestinationContainer='';FilePath='';PartialPath='';ReportPath='';BytesCopied=0L;Complete=$false;Status='PARTIAL';Error='';Notes=@('Contents of one unnamed data stream only; source ACLs, alternate streams, original timestamps and sparse layout are not restored.','Snapshot application consistency and backup completeness are not certified. No automatic opening/execution. Recovery is not a forensic image. Destination ACLs depend on filesystem support. Partial files are retained.')}
    try{
        $source=Open-PcShadowSource $Snapshot $Entry
        Assert-PcShadowIdentity $Snapshot
        $destination=New-PcShadowDestination $DestinationDirectory
        $report.DestinationContainer=$destination.Container;$report.PartialPath=$destination.Container+'\'+$temporary;$report.ReportPath=$destination.Container+'\'+$reportName
        # Save a PARTIAL receipt before reading bytes, even if a hard stop prevents final reporting.
        Write-PcShadowRecoveryReport $destination $report ('._started_'+[guid]::NewGuid().ToString('N')+'.json')
        $output=New-PcShadowOutput $destination $temporary
        $buffer=New-Object byte[] 1048576
        while(($read=$source.Stream.Read($buffer,0,$buffer.Length)) -gt 0){$output.Write($buffer,0,$read);$report.BytesCopied+=$read;Write-Progress -Activity 'Recover snapshot file' -Status ("$($report.BytesCopied) / $($report.SourceLength) bytes")}
        if($report.BytesCopied -ne $report.SourceLength){throw 'Source length differs from copied bytes; output retained as partial.'}
        $output.Flush($true);$output.Dispose();$output=$null
        Assert-PcShadowIdentity $Snapshot
        Complete-PcShadowOutput $destination $temporary $Entry.Name
        $report.FilePath=$destination.Container+'\'+$Entry.Name;$report.PartialPath='';$report.Complete=$true;$report.Status='COMPLETE'
    }catch [System.Management.Automation.PipelineStoppedException]{$report.Error='Interrupted; retained output may be partial.';throw}
    catch [OperationCanceledException]{$report.Error='Interrupted; retained output may be partial.';throw}
    catch{$report.Error=$_.Exception.Message}
    finally{
        if($output){$output.Dispose()};if($source){$source.Dispose()};$report.FinishedUtc=[datetime]::UtcNow
        if($destination){
            # Direct IO through an already-owned destination; never retry the source copy.
            try{Write-PcShadowRecoveryReport $destination $report $reportName}catch{Write-Warning ('Recovery report could not be finalized: '+$_.Exception.Message)}
            $destination.Dispose()
        }
    }
    Write-Progress -Activity 'Recover snapshot file' -Completed
    $report
}

function ConvertTo-PcShadowDisplay([string]$Text) {ConvertTo-PcBrowserDisplayText $Text}
function Show-PcShadowFile($Snapshot,$Entry) {
    $state=@{}
    while($true){
        $items=@((New-PcMenuItem '1' 'File details'),(New-PcMenuItem '2' 'Copy file to a new recovery folder' 'Change' 'Never overwrites; no in-place restore'))
        $choice=Read-PcCategoryMenu 'Shadow copies > Selected file' $items $state (ConvertTo-PcShadowDisplay $Entry.RelativePath)
        if($choice -eq 'B'){return}
        if($choice -eq '1'){Show-PcBrowserEvidence $Entry 'Snapshot file details';continue}
        try{
            $path=Read-PcInput 'Existing local destination directory (a NEW recovery subfolder will be created)'
            foreach($line in @("Snapshot: $($Snapshot.Id) | $($Snapshot.CreatedUtc) UTC","File: $($Entry.RelativePath) | $($Entry.Length) bytes","Destination parent: $path")){Write-Host (ConvertTo-PcShadowDisplay $line)}
            Write-Host 'Contents only. Partial copies are retained. Nothing is opened automatically.'
            if((Read-PcInput 'Copy this file? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
            $report=Copy-PcShadowFile $Snapshot $Entry $path -Confirm:$false
            Show-PcBrowserEvidence $report 'File recovery result (check ReportPath and any report-write warning)'
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
        catch{Write-Warning (ConvertTo-PcShadowDisplay $_.Exception.Message);Wait-PcMenuReturn}
    }
}
function ConvertTo-PcShadowMenuItems($Entries) {
    foreach($entry in @($Entries | Sort-Object @{Expression='Directory';Descending=$true},Name)){
        $kind=if($entry.Directory){'[DIR]'}else{'[FILE]'}
        [pscustomobject]@{Id=$entry.RelativePath;Label=(ConvertTo-PcShadowDisplay ($kind+' '+$entry.Name));Detail=(ConvertTo-PcShadowDisplay ("$($entry.Length) bytes | $($entry.LastWriteUtc.ToString('u')) | $($entry.RelativePath)"));SearchText=(ConvertTo-PcShadowDisplay $entry.RelativePath);DisabledReason=(Get-PcShadowSkipReason $entry);Record=$entry}
    }
}
function Start-PcShadowSearch($Snapshot,[string]$RelativePath) {
    $pattern=Read-PcInput 'Filename wildcard below this folder [for example *.docx]'
    $report=Find-PcShadowFiles $Snapshot $RelativePath $pattern;$state=@{}
    while($true){
        $answer=Show-PcMenu -Title 'Shadow copies > Filename search' -Items @(ConvertTo-PcShadowMenuItems $report.Results) -State $state -Filterable -HeaderLines @("Complete traversal: $($report.Complete) | examined $($report.Examined) | skipped $($report.Skipped)",'C: coverage and limits | E: export JSON/CSV') -Commands @{C='Coverage';E='Export'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Command'){
            if($answer.Command -eq 'C'){Show-PcBrowserEvidence ($report | Select-Object * -ExcludeProperty Results) 'Search coverage'}
            if($answer.Command -eq 'E'){Export-PcSearchResults $report;Wait-PcMenuReturn}
        }elseif($answer.Action -eq 'Select'){Show-PcShadowFile $Snapshot $answer.Item.Record}
    }
}
function Start-PcShadowBrowser($Snapshot) {
    $relative='';$state=@{}
    while($true){
        try{
            $listing=Get-PcShadowFolder $Snapshot $relative
            $answer=Show-PcMenu -Title 'Shadow copies > Browse' -Items @(ConvertTo-PcShadowMenuItems $listing.Entries) -State $state -Filterable -Refreshable -HeaderLines @((ConvertTo-PcShadowDisplay ("$($Snapshot.CreatedUtc) UTC | $($Snapshot.Id) | \$relative")),"Folder capped at 1,000 entries | truncated: $($listing.Truncated) | S: filename search | I: snapshot details",'Back: parent folder (snapshot list at root) | source is read-only') -Commands @{S='Search';I='Info'}
            if($answer.Action -eq 'Back'){
                if(-not $relative){return};$at=$relative.LastIndexOf('\');$relative=if($at -lt 0){''}else{$relative.Substring(0,$at)};$state=@{};continue
            }
            if($answer.Action -eq 'Command'){
                if($answer.Command -eq 'S'){Start-PcShadowSearch $Snapshot $relative}
                if($answer.Command -eq 'I'){Show-PcBrowserEvidence $Snapshot 'Selected snapshot'}
            }elseif($answer.Action -eq 'Select'){
                $entry=$answer.Item.Record
                if($entry.Directory){$relative=$entry.RelativePath;$state=@{}}else{Show-PcShadowFile $Snapshot $entry}
            }
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
        catch{Write-Warning (ConvertTo-PcShadowDisplay $_.Exception.Message);Wait-PcMenuReturn;return}
    }
}
function Start-PcShadowRecovery {
    Assert-PcMaintenanceAdmin;Initialize-PcShadowNative;$state=@{}
    while($true){
        $inventory=Get-PcShadowInventory
        $ids=@($inventory.Results | ForEach-Object {$_.VolumeId.ToString()} | Sort-Object -Unique)
        $items=@(foreach($id in $ids){
            $volume=@($inventory.Volumes | Where-Object {([string]$_.DeviceID).TrimEnd('\') -ieq ('\\?\Volume{'+$id+'}')}) | Select-Object -First 1
            $count=@($inventory.Results | Where-Object {$_.VolumeId.ToString() -eq $id}).Count
            [pscustomobject]@{Id=$id;Label=(ConvertTo-PcShadowDisplay ("$($volume.DriveLetter) $($volume.Label) | $count snapshots"));Detail=('Volume {'+$id+'}');SearchText=$id;Record=$id}
        })
        $answer=Show-PcMenu -Title 'Storage > Shadow copies / file recovery' -Items $items -State $state -Filterable -Refreshable -HeaderLines @("Local host: $([Environment]::MachineName) | inventory complete: $($inventory.Complete)",'Existing snapshots only; no create/delete/mount or in-place restore.','I: inventory / errors | E: export snapshot inventory') -Commands @{I='Info';E='Export'} -EmptyMessage 'No supported snapshots discovered. Check inventory/errors; absence does not prove no backups exist.'
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Command'){
            if($answer.Command -eq 'I'){Show-PcBrowserEvidence ($inventory | Select-Object * -ExcludeProperty Results,Volumes) 'Snapshot inventory coverage'}
            if($answer.Command -eq 'E'){Export-PcSearchResults $inventory;Wait-PcMenuReturn}
        }elseif($answer.Action -eq 'Select'){
            $volumeId=$answer.Item.Record;$snapshotState=@{}
            while($true){
                $items=@(foreach($snapshot in @($inventory.Results | Where-Object {$_.VolumeId.ToString() -eq $volumeId} | Sort-Object CreatedUtc -Descending)){
                    $date=if($snapshot.CreatedUtc){$snapshot.CreatedUtc.ToString('u')}else{'Unknown creation time'}
                    [pscustomobject]@{Id=$snapshot.Id.ToString();Label=$date;Detail=($snapshot.Id.ToString()+' | '+$snapshot.Device);Record=$snapshot}
                })
                $selection=Show-PcMenu -Title 'Shadow copies > Select snapshot' -Items $items -State $snapshotState -Filterable -HeaderLines @('Dates are UTC. Snapshot IDs are revalidated before reads.')
                if($selection.Action -eq 'Back'){break}
                if($selection.Action -eq 'Select'){Start-PcShadowBrowser $selection.Item.Record}
            }
        }
    }
}
