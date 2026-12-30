# Read-only local OneDrive diagnostics. Native helper is compiled in CI, never here.
function Get-PcOneDrivePackage {
    [pscustomobject]@{Version='0.1.0';Uri='https://tools.d0xd.com/win/onedrive/dist/OneDriveCollector.exe';Sha256='BUILD_IN_CI' # ONEDRIVE_COLLECTOR_PIN
    }
}
function Get-PcOneDriveIdentity {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'OneDrive troubleshooting requires Windows.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{[pscustomobject]@{Sid=$identity.User.Value;User=$identity.Name;SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId;Machine=[Environment]::MachineName}}finally{$identity.Dispose()}
}
function New-PcOneDriveSession {
    $identity=Get-PcOneDriveIdentity;$package=Get-PcOneDrivePackage
    if($package.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'CI-built collector pin is unavailable. Use the published /win launcher; no unverified helper was executed.'}
    $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
    if($architecture -ne 'AMD64'){throw 'The native OneDrive collector currently supports x64 Windows only.'}
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-onedrive-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($directory)
    try{
        # Private invocation directory; executable remains pinned open against writes/deletion while it runs.
        $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new($identity.Sid))
        foreach($sid in @($identity.Sid,'S-1-5-18','S-1-5-32-544')){$rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow');$acl.AddAccessRule($rule)}
        Set-Acl -LiteralPath $directory -AclObject $acl -ErrorAction Stop
        $path=Join-Path $directory 'OneDriveCollector.exe'
        Write-Host 'Downloading the CI-built OneDrive collector; SHA-256 verification is required before execution.'
        Invoke-WebRequest -UseBasicParsing -Uri ($package.Uri+'?sha256='+$package.Sha256) -OutFile $path -TimeoutSec 30 -ErrorAction Stop
        if((Get-Item -LiteralPath $path).Length -gt 4MB -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $package.Sha256){throw 'OneDrive collector checksum/size mismatch; nothing executed.'}
        [pscustomobject]@{Directory=$directory;Path=$path;Sha256=$package.Sha256;Identity=$identity;Version=$package.Version}
    }catch{Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue;throw}
}
function Remove-PcOneDriveSession($Session) {
    if($Session -and [IO.Path]::GetFileName($Session.Directory) -match '^toolkit-onedrive-[a-f0-9]{32}$'){
        $parent=[IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($Session.Directory)).TrimEnd('\','/')
        if($parent -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')){Remove-Item -LiteralPath $Session.Directory -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
function Invoke-PcOneDriveCollector {
    param($Session,[ValidateRange(1,30)][int]$Seconds=20)
    $process=$null;$pin=$null;$started=$false;$status='Failed';$errorText='';$output=[Text.StringBuilder]::new();$errors=[Text.StringBuilder]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$exitCode=$null
    try{
        $pin=[IO.File]::Open($Session.Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($pin)).Replace('-','')}finally{$sha.Dispose()}
        if($actual -ne $Session.Sha256 -or $Session.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Collector hash mismatch immediately before execution.'}
        $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Session.Path;$info.Arguments='--collect';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
        $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false,$true)
        $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$process.Start();if(-not $started){throw 'Collector did not start.'}
        $outBuffer=New-Object char[] 65536;$errBuffer=New-Object char[] 4096
        $outTask=$process.StandardOutput.ReadAsync($outBuffer,0,$outBuffer.Length);$errTask=$process.StandardError.ReadAsync($errBuffer,0,$errBuffer.Length);$outDone=$false;$errDone=$false
        while(-not ($outDone -and $errDone -and $process.HasExited)){
            $progressed=$false
            if($watch.Elapsed.TotalSeconds -ge $Seconds){$status='Timeout';$errorText='Native collector exceeded its total time budget; complete prior JSON records may be retained.';break}
            if(-not $outDone -and $outTask.IsCompleted){$progressed=$true;$n=$outTask.GetAwaiter().GetResult();if($n -eq 0){$outDone=$true}else{
                if($output.Length+$n -gt 4MB){$status='OutputLimit';$errorText='Native output exceeded 4 MiB; collection stopped.';break};$null=$output.Append($outBuffer,0,$n);$outTask=$process.StandardOutput.ReadAsync($outBuffer,0,$outBuffer.Length)
            }}
            if(-not $errDone -and $errTask.IsCompleted){$progressed=$true;$n=$errTask.GetAwaiter().GetResult();if($n -eq 0){$errDone=$true}else{
                if($errors.Length+$n -gt 8192){$status='OutputLimit';$errorText='Native stderr exceeded 8 KiB; collection stopped.';break};$null=$errors.Append($errBuffer,0,$n);$errTask=$process.StandardError.ReadAsync($errBuffer,0,$errBuffer.Length)
            }}
            if(-not $progressed){Start-Sleep -Milliseconds 10}
        }
        if($process.HasExited){$exitCode=$process.ExitCode;if($outDone -and $errDone){$status=if($exitCode -eq 0){'Success'}else{'Crashed'};if($exitCode -ne 0){$errorText='Native collector exited unsuccessfully.'}}}
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message}
    finally{
        if($process){if($started){try{if(-not $process.HasExited){$process.Kill();if(-not $process.WaitForExit(2000)){Write-Warning 'Owned collector termination was not confirmed within two seconds.'}}}catch{Write-Warning 'The owned collector could not be confirmed stopped.'}};$process.Dispose()}
        if($pin){$pin.Dispose()};$watch.Stop()
    }
    [pscustomobject]@{Status=$status;StdOut=$output.ToString();StdErr=$errors.ToString();Error=$errorText;ExitCode=$exitCode;DurationSeconds=$watch.Elapsed.TotalSeconds}
}
function Get-PcOneDriveStateName($Raw) {
    if($null -eq $Raw){return 'Unavailable'}
    $names=@('InSync','Syncing','Paused','Error','Warning','Offline')
    if($Raw -is [bool] -or $Raw -is [string] -or $Raw -isnot [ValueType]){throw 'Native state must be an integer.'}
    $n=[decimal]$Raw;if($n -ne [math]::Truncate($n) -or $n -lt [int]::MinValue -or $n -gt [int]::MaxValue){throw 'Invalid native state.'}
    if($n -ge 0 -and $n -le 5){return $names[[int]$n]};'Unknown ('+[string]$Raw+')'
}
function New-PcOneDriveCoverage([string]$Source,[string]$Status,[string]$Detail) {[pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail}}
function ConvertFrom-PcOneDriveOutput {
    param($Native,$Identity)
    $coverage=[Collections.Generic.List[object]]::new();$inventory=[ordered]@{};$updates=@{};$header=$null;$ended=$false;$invalid=$false
    if($Native.Status -ne 'Success'){$coverage.Add((New-PcOneDriveCoverage 'Native collector' UNKNOWN ($Native.Status+': '+$Native.Error+' '+$Native.StdErr)))}
    if($Native.Status -eq 'Success' -and -not [string]::IsNullOrWhiteSpace($Native.StdErr)){$coverage.Add((New-PcOneDriveCoverage 'Native stderr' UNKNOWN $Native.StdErr))}
    try{
        if($Native.StdOut.Length -gt 4MB){throw 'Native output exceeds limit.'}
        $lines=$Native.StdOut -split "`n";if($lines.Count -gt 132){throw 'Too many native records.'}
        foreach($line in $lines){
            if([string]::IsNullOrWhiteSpace($line)){continue};if($line.Length -gt 131072){throw 'Native record exceeds limit.'}
            $row=$line | ConvertFrom-Json -ErrorAction Stop
            if($ended){throw 'Data follows the terminal record.'}
            if(-not $header){
                if($row.Type -ne 'Header' -or $row.Schema -ne 1 -or $row.Version -ne '0.1.0' -or $row.Sid -cne $Identity.Sid -or $row.SessionId -ne $Identity.SessionId){throw 'Collector schema/version/user/session identity mismatch.'}
                if($row.ContextVerified -isnot [bool] -or $row.InventoryComplete -isnot [bool] -or $row.RootCount -is [string] -or $row.RootCount -is [bool] -or $null -eq $row.RootCount -or $row.RootCount -lt 0 -or $row.RootCount -gt 64 -or [decimal]$row.RootCount -ne [math]::Truncate([decimal]$row.RootCount)){throw 'Malformed native header.'}
                if($row.ClientStatus -notin @('Running','Stopped','Unknown')){throw 'Invalid client status.'};$header=$row;continue
            }
            if($row.Type -eq 'End'){
                if($row.RootCount -ne $header.RootCount -or $inventory.Count -ne $header.RootCount -or $updates.Count -ne $inventory.Count){throw 'Native inventory/query record count mismatch.'}
                $ended=$true;if($row.InitializationError){$coverage.Add((New-PcOneDriveCoverage 'COM initialization' UNKNOWN $row.InitializationError))};continue
            }
            if($row.Type -notin @('Inventory','Root') -or $row.RootId -isnot [string] -or -not $row.RootId.StartsWith(('OneDrive!'+$Identity.Sid+'!'),[StringComparison]::Ordinal)){throw 'Unexpected record or another user sync root.'}
            foreach($field in @('RootId','Account','Library','Service','LocalPath','StatusLabel','Message','ActionLabel','ActionDescription','HResult','Detail','MetadataError','QuotaStatus','QuotaLabel')){if($row.$field -isnot [string] -or $row.$field.Length -gt 4096){throw ('Invalid native field: '+$field)}}
            if($row.QueryStatus -notin @('NotQueried','Success','WrongUserContext','UnsupportedWindows','ClientStopped','ClientUnknown','APIUnavailable','QueryFailed')){throw 'Unknown native query outcome.'}
            $state='Unavailable'
            if($row.QueryStatus -eq 'Success'){
                if($null -eq $row.RawState){throw 'Successful query has no native state.'};$state=Get-PcOneDriveStateName $row.RawState
            }elseif($null -ne $row.RawState){throw 'Failed query cannot supply a success state.'}
            foreach($field in @('QuotaUsed','QuotaTotal')){if($null -ne $row.$field){if($row.$field -is [string] -or $row.$field -is [bool] -or $row.$field -isnot [ValueType] -or [decimal]$row.$field -lt 0 -or [decimal]$row.$field -gt [decimal]'18446744073709551615' -or [decimal]$row.$field -ne [math]::Truncate([decimal]$row.$field)){throw 'Invalid quota value.'}}}
            if($row.QuotaStatus -eq 'Available' -and ($null -eq $row.QuotaUsed -or $null -eq $row.QuotaTotal)){throw 'Available quota has no numeric capacity.'}
            if($null -ne $row.Truncated -and $row.Truncated -isnot [bool]){throw 'Invalid truncation indicator.'}
            $row | Add-Member NoteProperty ParsedState $state
            if($row.Type -eq 'Inventory'){if($inventory.Contains($row.RootId) -or $updates.Count){throw 'Duplicate or late inventory record.'};$inventory[$row.RootId]=$row}
            else{
                if(-not $inventory.Contains($row.RootId) -or $updates.ContainsKey($row.RootId)){throw 'Unknown/duplicate queried root.'}
                if($row.LocalPath -cne $inventory[$row.RootId].LocalPath){throw 'Root path changed between inventory and query.'};$updates[$row.RootId]=$row
            }
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$invalid=$true;$coverage.Add((New-PcOneDriveCoverage 'Native output' UNKNOWN ('Malformed/incomplete output: '+$_.Exception.Message)))}
    if(-not $ended){$coverage.Add((New-PcOneDriveCoverage 'Native completion' UNKNOWN 'No valid final record. Available inventory/complete prior records are partial.'))}
    if($header){
        if(-not $header.ContextVerified -or $Identity.Sid -eq 'S-1-5-18' -or $Identity.SessionId -eq 0){$coverage.Add((New-PcOneDriveCoverage 'User context' UNKNOWN 'SYSTEM, alternate user, noninteractive session or unverified affected user. Current-user inventory only; run in the affected user session.'))}
        if(-not $header.InventoryComplete){$coverage.Add((New-PcOneDriveCoverage 'Root inventory' UNKNOWN $header.InventoryError))}
        if($header.ClientStatus -ne 'Running'){$coverage.Add((New-PcOneDriveCoverage 'OneDrive client' $(if($header.ClientStatus -eq 'Stopped'){'INFO'}else{'UNKNOWN'}) ('Current-user/session client status: '+$header.ClientStatus+'. No client was launched or restarted.')))}
        if($header.ApiGate -eq 'UnsupportedWindows'){$coverage.Add((New-PcOneDriveCoverage 'Windows compatibility' UNKNOWN ('Windows build '+$header.WindowsBuild+' is below the documented status-UI baseline 23504. Registry inventory only.')))}
        if($header.RootCount -eq 0 -and $header.InventoryComplete){$coverage.Add((New-PcOneDriveCoverage 'Root discovery' INFO 'No registered OneDrive/SharePoint sync roots found for this collecting SID. This is not a successful sync result.'))}
    }
    $results=@(foreach($id in $inventory.Keys){
        $row=$inventory[$id];if($updates.ContainsKey($id)){$row=$updates[$id]}
        # Never accept a green status from the wrong user or unsupported/stopped context, even in malformed fixtures.
        $usable=$header -and $header.ContextVerified -and $Identity.Sid -ne 'S-1-5-18' -and $Identity.SessionId -ne 0 -and $header.ClientStatus -eq 'Running' -and $header.ApiGate -eq 'ProbeRequired'
        $state=if($usable){$row.ParsedState}else{'Unavailable'};$raw=if($usable){$row.RawState}else{$null}
        if(-not $usable -or $row.QueryStatus -ne 'Success'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ($row.QueryStatus+' '+$row.HResult+'; sync state unavailable.')))}
        if($row.Truncated){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN 'Native string limit reached; some detail was truncated.'))}
        if($row.MetadataError -or $row.Detail -or $row.QuotaStatus -like 'Failed*'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ($row.MetadataError+' '+$row.Detail+' '+$row.QuotaStatus)))}
        if($state -like 'Unknown*'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ('Unrecognized raw provider state: '+$raw)))}
        [pscustomobject]@{RootId=$id;Account=$row.Account;Library=$row.Library;Service=$row.Service;LocalPath=$row.LocalPath;QueryStatus=$row.QueryStatus;RawState=$raw;State=$state;StatusLabel=$row.StatusLabel;Message=$row.Message;SuggestedAction=$row.ActionLabel;ActionDescription=$row.ActionDescription;QuotaStatus=$row.QuotaStatus;QuotaUsed=$row.QuotaUsed;QuotaTotal=$row.QuotaTotal;QuotaLabel=$row.QuotaLabel;DiskFreeBytes=$null;DiskSizeBytes=$null;ObservedSeconds=0;Transition='';NativeRecord=$row}
    })
    [pscustomobject]@{CollectedUtc=[datetime]::UtcNow.ToString('o');Identity=$Identity;Header=$header;Complete=($ended -and -not $invalid -and @($coverage | Where-Object Status -eq UNKNOWN).Count -eq 0);Coverage=$coverage;Results=$results;Note='Read-only provider observations, not proof of backup completeness or the exact blocked file. Prolonged Syncing is not a confirmed failure. Reports contain sensitive account names and paths.';NativeStatus=$Native.Status;NativeExitCode=$Native.ExitCode;NativeStdErr=$Native.StdErr;DurationSeconds=$Native.DurationSeconds}
}
function Get-PcOneDriveSnapshot($Session) {
    $native=Invoke-PcOneDriveCollector $Session;$snapshot=ConvertFrom-PcOneDriveOutput $native $Session.Identity
    $drives=@{}
    foreach($row in $snapshot.Results){
        if($row.LocalPath -notmatch '^([A-Za-z]):\\'){$snapshot.Coverage.Add((New-PcOneDriveCoverage $row.RootId UNKNOWN 'Local fixed/removable drive mapping unavailable; no path was opened.'));$snapshot.Complete=$false;continue}
        $drive=$matches[1].ToUpperInvariant()+':'
        if(-not $drives.ContainsKey($drive)){
            try{$disk=@(Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='$drive' AND (DriveType=3 OR DriveType=2)") -OperationTimeoutSec 3 -ErrorAction Stop);if($disk.Count -ne 1 -or $null -eq $disk[0].FreeSpace -or $null -eq $disk[0].Size){throw 'Drive capacity unavailable.'};$drives[$drive]=$disk[0]}
            catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$drives[$drive]=$null;$snapshot.Complete=$false;$snapshot.Coverage.Add((New-PcOneDriveCoverage $drive UNKNOWN ('Local capacity unavailable: '+$_.Exception.Message)))}
        }
        if($drives[$drive]){$row.DiskFreeBytes=$drives[$drive].FreeSpace;$row.DiskSizeBytes=$drives[$drive].Size}
    }
    $snapshot
}
function Update-PcOneDriveObservations($Snapshot,$Tracker,[double]$Seconds) {
    $present=@{}
    foreach($row in $Snapshot.Results){
        $present[$row.RootId]=$true;$previous=$Tracker[$row.RootId];$good=$row.QueryStatus -eq 'Success' -and $row.State -notlike 'Unknown*' -and $row.State -ne 'Unavailable'
        $row.Transition='';$row.ObservedSeconds=0
        if(-not $good){$Tracker.Remove($row.RootId);continue}
        if($previous){
            if($previous.State -eq $row.State){$row.ObservedSeconds=[math]::Max(0,[math]::Floor($Seconds-$previous.Since))}
            else{$row.Transition=$previous.State+' -> '+$row.State;$previous=$null}
        }
        if(-not $previous){$Tracker[$row.RootId]=[pscustomobject]@{State=$row.State;Since=$Seconds}}
    }
    foreach($id in @($Tracker.Keys)){if(-not $present.ContainsKey($id)){$Tracker.Remove($id)}}
}
function Get-PcOneDriveStateColor([string]$State) {switch($State){InSync{'Green'}Syncing{'Cyan'}Paused{'Yellow'}Error{'Red'}Warning{'Yellow'}Offline{'DarkYellow'}default{'DarkGray'}}}
function Show-PcOneDriveCoverage($Coverage) {
    $state=@{};$items=@(for($i=0;$i -lt $Coverage.Count;$i++){[pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($Coverage[$i].Status+' | '+$Coverage[$i].Source));Detail=(ConvertTo-PcBrowserDisplayText $Coverage[$i].Detail);Record=$Coverage[$i]}})
    while($true){$answer=Show-PcMenu -Title 'OneDrive > Coverage' -Items $items -State $state -Filterable;if($answer.Action -eq 'Back'){return};if($answer.Action -eq 'Select'){Show-PcBrowserEvidence $answer.Item.Record 'Coverage detail'}}
}
function Show-PcOneDriveReport($Report,$Session=$null) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i]
            $label=if($row.RootId){$row.State+' | '+$row.Account+' | '+$row.Library}else{$row.CapturedUtc+' | '+$row.States}
            $detail=if($row.RootId){$row.StatusLabel+' | '+$row.LocalPath+' | '+$row.QueryStatus+' | cloud quota: '+$(if($row.QuotaLabel){$row.QuotaLabel}else{$row.QuotaStatus})}else{'Sample details include root states, context and coverage.'}
            [pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText $label);Detail=(ConvertTo-PcBrowserDisplayText $detail);LabelParts=@([pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText $label);Color=(Get-PcOneDriveStateColor $row.State)});Record=$row}
        })
        $answer=Show-PcMenu -Title 'OneDrive troubleshooting > Report' -Items $items -State $state -Filterable -Refreshable:([bool]$Session) -HeaderLines @("Complete coverage: $($Report.Complete) | C: coverage | I: context | E: export JSON/CSV",'Provider state does not identify a blocked file. Reports contain sensitive names/paths.') -Commands @{C='Coverage';I='Context';E='Export'} -EmptyMessage 'No sync roots or retained samples returned. This is not a successful sync verdict; open C for coverage.'
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Refresh' -and $Session){$Report=Get-PcOneDriveSnapshot $Session;$script:PcOneDriveLastReport=$Report;continue}
        if($answer.Action -eq 'Select'){
            $row=$answer.Item.Record
            if($row.Data){Show-PcOneDriveReport $row.Data}else{Show-PcBrowserEvidence $row 'Native sync root detail'}
        }
        if($answer.Action -eq 'Command'){
            switch($answer.Command){C{Show-PcOneDriveCoverage @($Report.Coverage)}I{Show-PcBrowserEvidence ($Report | Select-Object * -ExcludeProperty Results,Coverage) 'Collecting user/session and client context';if($Report.Header){Show-PcBrowserEvidence $Report.Header 'Native context / OneDrive processes'}}E{Export-PcSearchResults $Report;Wait-PcMenuReturn}}
        }
    }
}
function Read-PcOneDriveMonitorControl([int]$Milliseconds,[bool]$Keyboard) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.ElapsedMilliseconds -lt $Milliseconds){
        if($Keyboard -and [Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key
            if($value -in @('Back','B','b','0')){return 'Stop'};if($value -in @('P','p','Select')){return 'Pause'};if($value -in @('R','r')){return 'Refresh'}
        };Start-Sleep -Milliseconds 25
    };'Next'
}
function Write-PcOneDriveMonitorFrame($Snapshot,$History) {
    Clear-PcMenuScreen;$width=100;$height=25
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    foreach($line in @('ONEDRIVE LIVE | '+$Snapshot.Identity.User+' | session '+$Snapshot.Identity.SessionId,$Snapshot.CollectedUtc+' | complete coverage: '+$Snapshot.Complete,"5s target refresh | retained $($History.Results.Count)/60 samples (8 MiB data cap)",'Observed state time is since consecutive samples, not proof of continuous activity.')){Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $line) $width) -ForegroundColor Cyan}
    $rows=@($Snapshot.Results | Sort-Object @{Expression={if($_.Transition){0}else{1}}},Account,Library)
    foreach($row in @($rows | Select-Object -First ([math]::Max(1,$height-8)))){
        $text=$row.State+' | '+$row.ObservedSeconds+'s observed | '+$row.Account+' / '+$row.Library
        if($row.Transition){$text+=' | CHANGED '+$row.Transition}
        Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $text) $width) -ForegroundColor $(if($row.Transition){'Magenta'}else{Get-PcOneDriveStateColor $row.State})
    }
    Write-Host 'P/Enter: pause view, details/export | R: refresh now | Esc/Q/B: stop view | Ctrl+C: quit'
    Write-Host 'Pausing this view never pauses OneDrive. All roots and history are available in details.'
}
function Start-PcOneDriveMonitor($Session) {
    $watch=[Diagnostics.Stopwatch]::StartNew();$tracker=@{};$sizes=[Collections.Generic.List[int]]::new();$bytes=0;$keyboard=Test-PcMenuKeyboard
    $history=[pscustomobject]@{StartedUtc=[datetime]::UtcNow.ToString('o');Identity=$Session.Identity;Complete=$true;Coverage=@();Results=[Collections.Generic.List[object]]::new();TotalCaptured=0;Note='Latest 60 samples / 8 MiB serialized sample data retained. Polling, pauses and failures are observation gaps. Long Syncing alone is not failure. JSON includes full observations; CSV contains sample summaries. No OneDrive pause/resume action is invoked.'}
    $script:PcOneDriveLastReport=$history
    try{
        while($true){
            $tick=$watch.Elapsed.TotalSeconds;$snapshot=Get-PcOneDriveSnapshot $Session;Update-PcOneDriveObservations $snapshot $tracker $watch.Elapsed.TotalSeconds
            $sample=[pscustomobject]@{CapturedUtc=$snapshot.CollectedUtc;Complete=$snapshot.Complete;RootCount=$snapshot.Results.Count;States=(@($snapshot.Results|ForEach-Object {$_.State+': '+$_.Library}) -join '; ');Data=$snapshot}
            $size=[Text.Encoding]::UTF8.GetByteCount((ConvertTo-Json -InputObject $sample -Depth 15 -Compress))
            while($history.Results.Count -gt 0 -and ($history.Results.Count -ge 60 -or $bytes+$size -gt 8MB)){$bytes-=$sizes[0];$sizes.RemoveAt(0);$history.Results.RemoveAt(0)}
            if($size -le 8MB){$history.Results.Add($sample);$sizes.Add($size);$bytes+=$size}else{$snapshot.Complete=$false;$snapshot.Coverage.Add((New-PcOneDriveCoverage 'History retention' UNKNOWN 'Sample exceeds the 8 MiB history budget and was omitted.'))}
            $history.TotalCaptured++;$history.Coverage=@($snapshot.Coverage);$history.Complete=($size -le 8MB -and @($history.Results | Where-Object {-not $_.Complete}).Count -eq 0)
            if(-not $keyboard){$history.Coverage+=New-PcOneDriveCoverage 'Monitor controls' INFO 'No interactive keyboard: captured one sample; use overview refresh for further observations.';break}
            Write-PcOneDriveMonitorFrame $snapshot $history
            $action=Read-PcOneDriveMonitorControl ([int][math]::Max(1,5000-1000*($watch.Elapsed.TotalSeconds-$tick))) $keyboard
            if($action -eq 'Stop'){break}
            if($action -eq 'Pause'){Show-PcOneDriveReport $history;$tracker.Clear()}
        }
    }catch [System.Management.Automation.PipelineStoppedException]{$history.Complete=$false;$history.Coverage+=New-PcOneDriveCoverage Monitor UNKNOWN 'Interrupted. Retained observations remain in this session until toolkit exit.';throw}
    catch [OperationCanceledException]{$history.Complete=$false;$history.Coverage+=New-PcOneDriveCoverage Monitor UNKNOWN 'View cancelled; no OneDrive action was taken.';throw}
    finally{$watch.Stop()}
    Show-PcOneDriveReport $history
}
function Start-PcOneDriveTroubleshooting {
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.1';Commands=@('Get-CimInstance','Get-FileHash','Invoke-WebRequest','Set-Acl');Admin=$false})
    if(-not $availability.Available){throw $availability.Reason}
    $session=$null;$state=@{}
    try{
        while($true){
            $choice=Read-PcCategoryMenu 'Windows > OneDrive troubleshooting' @(New-PcMenuItem '1' 'Sync overview and local diagnostics';New-PcMenuItem '2' 'Live monitoring (5s target)';New-PcMenuItem '3' 'Investigate a suspected file with File lock finder';New-PcMenuItem '4' 'Last collected report') $state 'Run as the affected user. Read-only; no reset, unlink, restart or OneDrive pause/resume.'
            if($choice -eq 'B'){return}
            try{
                if($choice -eq '3'){Write-Host 'The provider API does not identify the blocked file. Choose a specific suspected file in the existing lock finder. It requires Administrator; a separate admin identity cannot query your OneDrive state.';Start-PcFileLockFinder;continue}
                if($choice -eq '4'){if($script:PcOneDriveLastReport){Show-PcOneDriveReport $script:PcOneDriveLastReport}else{Write-Host 'No report collected in this toolkit session.';Wait-PcMenuReturn};continue}
                if(-not $session){$session=New-PcOneDriveSession}
                if($choice -eq '1'){$report=Get-PcOneDriveSnapshot $session;$script:PcOneDriveLastReport=$report;Show-PcOneDriveReport $report $session}
                if($choice -eq '2'){Start-PcOneDriveMonitor $session}
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
            catch{Write-Warning (ConvertTo-PcBrowserDisplayText $_.Exception.Message);Wait-PcMenuReturn}
        }
    }finally{if($session){Remove-PcOneDriveSession $session}}
}
