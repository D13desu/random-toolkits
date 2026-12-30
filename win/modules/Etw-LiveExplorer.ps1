# Read-only local Etw diagnostics. Native helper is compiled in CI, never here.
function Get-PcEtwPackage {
    [pscustomobject]@{Version='0.1.1';Uri='https://tools.d0xd.com/win/etw/dist/EtwExplorer.exe';Sha256='BUILD_IN_CI' # ETW_COLLECTOR_PIN
    }
}
function Get-PcEtwIdentity {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'ETW Live Explorer requires Windows.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{[pscustomobject]@{Sid=$identity.User.Value;User=$identity.Name;SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId;Machine=[Environment]::MachineName}}finally{$identity.Dispose()}
}
function New-PcEtwSession {
    $identity=Get-PcEtwIdentity;$package=Get-PcEtwPackage
    if($package.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'CI-built collector pin is unavailable. Use the published /win launcher; no unverified helper was executed.'}
    $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
    if($architecture -ne 'AMD64'){throw 'The native Etw collector currently supports x64 Windows only.'}
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-etw-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($directory)
    try{
        # Private invocation directory; executable remains pinned open against writes/deletion while it runs.
        $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new($identity.Sid))
        foreach($sid in @($identity.Sid,'S-1-5-18','S-1-5-32-544')){$rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow');$acl.AddAccessRule($rule)}
        Set-Acl -LiteralPath $directory -AclObject $acl -ErrorAction Stop
        $path=Join-Path $directory 'EtwExplorer.exe'
        Write-Host 'Downloading the CI-built Etw collector; SHA-256 verification is required before execution.'
        Invoke-WebRequest -UseBasicParsing -Uri ($package.Uri+'?sha256='+$package.Sha256) -OutFile $path -TimeoutSec 30 -ErrorAction Stop
        if((Get-Item -LiteralPath $path).Length -gt 4MB -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $package.Sha256){throw 'Etw collector checksum/size mismatch; nothing executed.'}
        [pscustomobject]@{Directory=$directory;Path=$path;Sha256=$package.Sha256;Identity=$identity;Version=$package.Version}
    }catch{Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue;throw}
}
function Remove-PcEtwSession($Session) {
    if($Session -and [IO.Path]::GetFileName($Session.Directory) -match '^toolkit-etw-[a-f0-9]{32}$'){
        $parent=[IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($Session.Directory)).TrimEnd('\','/')
        if($parent -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')){Remove-Item -LiteralPath $Session.Directory -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
function New-PcEtwReport([string]$Mode) {
    [pscustomobject]@{Mode=$Mode;CollectedUtc=[datetime]::UtcNow.ToString('o');Complete=$false;Header=$null;Started=$null;Summary=$null;Results=[Collections.Generic.List[object]]::new();Coverage=[Collections.Generic.List[object]]::new();NativeStatus='Pending';NativeExitCode=$null;NativeProcessId=$null;CaptureState='Starting';ElapsedSeconds=0;TotalOutputBytes=0L;HistoryPruned=0;BytesRetained=0;RetentionSizes=[Collections.Generic.List[int]]::new();Note='Local metadata only. Missing events do not prove absence of activity or telemetry tampering. Kernel sources are system-wide before target filtering. Paths and fields are sensitive. Unknown payload values are withheld; schema names/types are retained. RequestedBytes is an I/O request size, not completed bytes.'}
}
function Add-PcEtwCoverage($Report,[string]$Source,[string]$Status,[string]$Detail) {
    $duplicate=@($Report.Coverage | Where-Object {$_.Source -ceq $Source -and $_.Status -ceq $Status -and $_.Detail -ceq $Detail}).Count -gt 0
    if(-not $duplicate){if($Report.Coverage.Count -ge 128){$Report.Coverage.RemoveAt(0)};$Report.Coverage.Add([pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail})}
    if($Status -in @('UNKNOWN','LIMIT')){$Report.Complete=$false}
}
function Get-PcEtwTarget([int]$ProcessId) {
    if($ProcessId -le 0){throw 'Choose a positive process ID.'}
    $process=[Diagnostics.Process]::GetProcessById($ProcessId)
    try{if($process.HasExited){throw 'Selected process exited.'};[pscustomobject]@{ProcessId=$process.Id;Name=$process.ProcessName;CreationFileTime=$process.StartTime.ToUniversalTime().ToFileTimeUtc().ToString();CreationUtc=$process.StartTime.ToUniversalTime().ToString('o')}}finally{$process.Dispose()}
}
function Select-PcEtwTarget {
    $state=@{}
    while($true){
        $items=@(foreach($process in @(Get-Process | Sort-Object ProcessName,Id | Select-Object -First 512)){
            $reason='';$target=$null
            try{$target=Get-PcEtwTarget $process.Id}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$reason='Process identity/creation time inaccessible or process exited.'}
            [pscustomobject]@{Id=[string]$process.Id;Label=(ConvertTo-PcBrowserDisplayText ($process.ProcessName+' | PID '+$process.Id));Detail=$(if($target){$target.CreationUtc}else{$reason});DisabledReason=$reason;Record=$target}
        })
        $answer=Show-PcMenu -Title 'ETW > Select target process' -Items $items -State $state -Filterable -Refreshable -HeaderLines @('Up to 512 processes; I: enter a PID directly. Identity is revalidated by the helper.') -Commands @{I='PID'}
        if($answer.Action -eq 'Back'){return $null}
        if($answer.Action -eq 'Select'){return $answer.Item.Record}
        if($answer.Action -eq 'Command'){$value=Read-PcInput 'Target PID';$idValue=0;if(-not [int]::TryParse($value,[ref]$idValue)){throw 'Invalid PID.'};return Get-PcEtwTarget $idValue}
    }
}
function ConvertTo-PcEtwArguments([string]$Mode,$Target,[int]$Seconds=15,[string]$Directory='',[guid]$Provider=[guid]::Empty) {
    switch($Mode){Providers{return '--providers'}Sessions{return '--sessions'}Schema{if($Provider -eq [guid]::Empty){throw 'Choose a provider GUID.'};return '--schema '+$Provider.ToString('B')} }
    if($Mode -notin @('process','file') -or -not $Target -or $Target.ProcessId -le 0 -or $Target.CreationFileTime -notmatch '^[1-9][0-9]{0,19}$' -or $Seconds -lt 1 -or $Seconds -gt 600){throw 'Invalid bounded capture selection.'}
    $filter='-'
    if($Directory){
        if($Mode -ne 'file' -or $Directory -notmatch '^[A-Za-z]:\\' -or $Directory -match '[\x00-\x1f"<>|?*]' -or $Directory.Length -gt 2048){throw 'Directory filter must be an absolute local drive path; wildcards are not supported.'}
        $Directory=[IO.Path]::GetFullPath($Directory)
        $filter=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Directory))
    }
    '--capture '+$Mode+' '+$Target.ProcessId+' '+$Target.CreationFileTime+' '+$Seconds+' '+$filter
}
function Add-PcEtwNativeRecord($Report,[string]$Line,$Target=$null) {
    if($Line.Length -gt 65536){throw 'ETW native record exceeds 64 Ki characters.'}
    $row=ConvertFrom-Json -InputObject $Line -ErrorAction Stop
    if($Report.Summary){throw 'Native data follows terminal record.'}
    if(-not $Report.Header){if($row.Type -ne 'Header' -or $row.Schema -ne 1 -or $row.Version -ne '0.1.1' -or $row.Mode -ne $Report.Mode){throw 'ETW helper schema/version/mode mismatch.'};$Report.Header=$row;return}
    if($row.Type -eq 'Coverage'){Add-PcEtwCoverage $Report ([string]$row.Source) UNKNOWN ('Native Win32 code '+$row.Code);return}
    if($row.Type -eq 'Started'){
        if($Report.Mode -ne 'Capture' -or $Report.Started -or $row.SessionName -notmatch '^d0xd-etw-\{[0-9a-fA-F-]{36}\}$' -or -not $Target -or $row.TargetPid -ne $Target.ProcessId -or $row.CreationFileTime -cne $Target.CreationFileTime){throw 'Capture ownership/target handshake mismatch.'}
        $Report.Started=$row;$Report.CaptureState='Capturing';return
    }
    if($row.Type -eq 'Stats'){if($Report.Mode -ne 'Capture'){throw 'Unexpected stats.'};$Report | Add-Member NoteProperty LiveStats $row -Force;return}
    if($row.Type -eq 'End'){
        if($Report.Mode -eq 'Capture'){
            if(-not $Report.Started -or $row.SessionName -cne $Report.Started.SessionName -or $row.SessionStopped -isnot [bool]){throw 'Capture final ownership record mismatch.'}
            foreach($field in @('EventsLost','BuffersLost','QueueLost','PausedDiscarded','UnresolvedPaths','MetadataUnavailable','AttributionUnavailable','UnmatchedEnds','PendingOperations','CorrelationEvictions')){
                if($null -eq $row.$field -or $row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0){throw ('Invalid capture counter: '+$field)}
                if([decimal]$row.$field -gt 0){Add-PcEtwCoverage $Report $field UNKNOWN ([string]$row.$field+'; metadata/correlation coverage is incomplete.')}
            }
            if(-not $row.SessionStopped){Add-PcEtwCoverage $Report 'Owned session cleanup' UNKNOWN ('Stop not confirmed; inspect '+$row.SessionName+'. No other session will be stopped automatically.')}
            if($row.StopReason -notin @('UserStopped','DurationElapsed','TargetExited','GuardianExited','TraceEnded')){throw 'Invalid native stop reason.'}
            foreach($field in @('EventsSeen','EmittedEvents','RateLimitedEvents')){if($null -eq $row.$field -or $row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0){throw ('Invalid capture counter: '+$field)}}
            if($row.RateLimitedEvents -gt 0){Add-PcEtwCoverage $Report 'Rate-limited events' LIMIT ([string]$row.RateLimitedEvents+' events omitted by the 200-events/second UI emission limit; capture continued.')}
            $Report.CaptureState=if($row.SessionStopped){'Ended'}else{'CleanupUnconfirmed'}
            if($row.ProcessTraceCode -notin @(0,1223,6,7007)){Add-PcEtwCoverage $Report ProcessTrace UNKNOWN ('Native code '+$row.ProcessTraceCode)}
        }elseif($row.Truncated){Add-PcEtwCoverage $Report Inventory LIMIT 'Native inventory limit reached.'}
        $Report.Summary=$row;return
    }
    $allowed=@{Providers=@('Provider');Schema=@('SchemaEvent','Keyword','Level','Metadata');Sessions=@('Session');Capture=@('Event')}
    if($row.Type -notin $allowed[$Report.Mode]){throw 'Unexpected ETW record type.'}
    if($row.Type -eq 'Event'){
        if(-not $Report.Started -or $row.Pid -ne $Target.ProcessId -or $row.CreationFileTime -cne $Target.CreationFileTime -or $row.TimeFileTime -notmatch '^[0-9]{1,20}$' -or [decimal]$row.TimeFileTime -lt [decimal]$Target.CreationFileTime){throw 'Event PID/creation-time attribution mismatch.'}
        foreach($field in @('Duration100ns','RequestedBytes')){if($null -ne $row.$field -and ($row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0)){throw ('Invalid event value: '+$field)}}
        if($row.Truncated){Add-PcEtwCoverage $Report 'Event decoding' UNKNOWN 'A native field/metadata limit was reached.'}
    }
    if($row.Type -eq 'Provider'){$guidValue=[guid]$row.Guid;if($guidValue -eq [guid]::Empty){throw 'Invalid provider GUID.'}}
    if($row.Type -eq 'Session'){Add-PcEtwCoverage $Report 'Session visibility' UNKNOWN 'Only queryable sessions and their kernel EnableFlags are visible. User-provider lists/protected session details are unavailable; nothing was attached or changed.'}
    if($row.Type -eq 'SchemaEvent' -and $row.MetadataStatus -ne 'Available'){Add-PcEtwCoverage $Report 'Schema metadata' UNKNOWN ('Event '+$row.Id+' metadata unavailable: '+$row.MetadataCode)}
    if($row.Type -eq 'SchemaEvent' -and $row.FieldsTruncated){Add-PcEtwCoverage $Report 'Payload schema' UNKNOWN 'Only the first 64 top-level property descriptors are retained.'}
    if($Report.Mode -eq 'Schema'){$fieldsJson=if($row.Fields){ConvertTo-Json -InputObject @($row.Fields) -Depth 6 -Compress}else{'[]'};$row=[pscustomobject]@{Type=$row.Type;Id=$row.Id;Version=$row.Version;Opcode=$row.Opcode;Level=$row.Level;Keyword=$row.Keyword;Name=$row.Name;Value=$row.Value;Description=$row.Description;Status=$row.Status;MetadataStatus=$row.MetadataStatus;MetadataCode=$row.MetadataCode;Code=$row.Code;Fields=$row.Fields;FieldsJson=$fieldsJson;FieldsTruncated=$row.FieldsTruncated;NativeRecord=$row}}
    $cost=[Text.Encoding]::UTF8.GetByteCount($Line)
    $maximum=if($Report.Mode -eq 'Capture'){1000}else{4096}
    while($Report.Results.Count -gt 0 -and ($Report.Results.Count -ge $maximum -or $Report.BytesRetained+$cost -gt 8MB)){
        $Report.BytesRetained-=$Report.RetentionSizes[0];$Report.RetentionSizes.RemoveAt(0);$Report.Results.RemoveAt(0);$Report.HistoryPruned++
    }
    $Report.Results.Add($row);$Report.RetentionSizes.Add($cost);$Report.BytesRetained+=$cost
}
function Get-PcEtwCaptureStateText($Report) {
    if($Report.Mode -ne 'Capture'){return 'Local ETW observations'}
    if($Report.Summary){
        if(-not $Report.Summary.SessionStopped){return 'CAPTURE ENDED | cleanup unconfirmed'}
        $reason=switch($Report.Summary.StopReason){DurationElapsed{'duration limit reached'}UserStopped{'stopped by user'}TargetExited{'target process exited'}GuardianExited{'guardian exited'}default{'trace source ended'}}
        return ('CAPTURE ENDED | '+$reason+' | retained rows are a static report')
    }
    if($Report.CaptureState -eq 'Paused'){return 'CAPTURE PAUSED | history browser; wall-clock capture limit still applies'}
    if($Report.CaptureState -eq 'Stopping'){return 'CAPTURE STOPPING | waiting for owned-session cleanup'}
    if($Report.CaptureState -eq 'Failed'){return 'CAPTURE ENDED | failed to start or cleanup unconfirmed'}
    if($Report.Started){return ('CAPTURING | '+$Report.Started.Preset+' | PID '+$Report.Started.TargetPid+' | '+[math]::Floor($Report.ElapsedSeconds)+' / '+$Report.Started.DurationSeconds+'s')}
    'CAPTURE STARTING'
}
function Write-PcEtwLiveFrame($Report,[bool]$Paused) {
    Clear-PcMenuScreen;$width=100;$height=25
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    $stats=$Report.LiveStats
    Write-Host (Format-PcMenuText (Get-PcEtwCaptureStateText $Report) $width) -ForegroundColor Cyan
    Write-Host (Format-PcMenuText ("Latest $($Report.Results.Count)/1000 | pruned $($Report.HistoryPruned) | rate-limited $($stats.RateLimitedEvents) | ETW lost $($stats.EventsLost) | queue lost $($stats.QueueLost) | unresolved paths $($stats.UnresolvedPaths)") $width) -ForegroundColor Yellow
    Write-Host (Format-PcMenuText 'UTC time | PID/process | provider | event/operation | relevant fields' $width)
    foreach($row in @($Report.Results | Select-Object -Last ([math]::Max(1,$height-7)))){
        $providerName=switch($row.Provider.ToLowerInvariant()){'{90cbdc39-4a3e-11d1-84f4-0000f80464e3}'{'FileIo'}'{3d6fa8d0-fe05-11d0-9dda-00c04fd7ba7c}'{'Process'}default{$row.Provider}}
        $clockText=if($row.Timestamp.Length -gt 11){$row.Timestamp.Substring(11)}else{$row.Timestamp}
        $text=$clockText+' | '+(Format-PcMenuText (ConvertTo-PcBrowserDisplayText ($row.Pid.ToString()+' '+$row.Process)) 18)+' | '+$providerName+' | '+$row.EventId+'/'+$row.Operation+' | '+$row.Path
        if($null -ne $row.RequestedBytes){$text+=' | request '+$row.RequestedBytes+'B'};if($null -ne $row.Duration100ns){$text+=' | '+([decimal]$row.Duration100ns/10000)+'ms'};if($row.NativeStatus){$text+=' | '+$row.NativeStatus}
        Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $text) $width)
    }
    Write-Host 'P/Enter: pause & browse/filter/details/export | R: resume | Esc/Q/B: stop capture | Ctrl+C: quit'
    Write-Host 'Only proven target events are retained. Missing events are not evidence of no activity.'
}
function Invoke-PcEtwHelper {
    param($Session,[string]$Arguments,[ValidateSet('Providers','Schema','Sessions','Capture')][string]$Mode,$Target=$null,[int]$Seconds=15,[switch]$Interactive)
    $report=New-PcEtwReport $Mode;$report | Add-Member NoteProperty CollectorIdentity $Session.Identity;$script:PcEtwLastReport=$report;$process=$null;$pin=$null;$started=$false;$malformed=$false;$endOut=$false;$endErr=$false;$pending='';$stderr=[Text.StringBuilder]::new();$clock=[Diagnostics.Stopwatch]::StartNew();$lastFrame=0.0;$paused=$false;$stopping=$false;$status='Failed'
    try{
        if($Arguments -notmatch '^(--providers|--sessions|--schema \{[0-9a-fA-F-]{36}\}|--capture (process|file) [0-9]+ [0-9]+ [0-9]+ ([A-Za-z0-9+/=]+|-))$'){throw 'Non-allowlisted helper arguments.'}
        if($Mode -eq 'Schema'){$report | Add-Member NoteProperty ProviderGuid ([guid]$Arguments.Substring(9))}
        $pin=[IO.File]::Open($Session.Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($pin)).Replace('-','')}finally{$sha.Dispose()}
        if($Session.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or $actual -ne $Session.Sha256){throw 'ETW helper hash mismatch; nothing executed.'}
        $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Session.Path;$info.Arguments=$Arguments;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.RedirectStandardInput=$true;$info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false,$true)
        $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$process.Start();if(-not $started){throw 'ETW helper did not start.'};$report.NativeProcessId=$process.Id
        $buffer=New-Object byte[] 65536;$utf8=[Text.UTF8Encoding]::new($false,$true);$decoder=$utf8.GetDecoder();$characters=New-Object char[] ($utf8.GetMaxCharCount($buffer.Length));$stream=$process.StandardOutput.BaseStream;$errorBuffer=New-Object char[] 4096;$read=$stream.ReadAsync($buffer,0,$buffer.Length);$readError=$process.StandardError.ReadAsync($errorBuffer,0,$errorBuffer.Length)
        $budget=if($Mode -eq 'Capture'){$Seconds+15}else{20};$keyboard=$Interactive -and (Test-PcMenuKeyboard)
        while(-not ($endOut -and $endErr -and $process.HasExited)){
            $progress=$false;$report.ElapsedSeconds=$clock.Elapsed.TotalSeconds
            if(-not $endOut -and $read.IsCompleted){$n=$read.GetAwaiter().GetResult();$progress=$true;if(-not $n){$null=$decoder.GetChars($buffer,0,0,$characters,0,$true);$endOut=$true}else{
                $report.TotalOutputBytes+=$n;if($Mode -ne 'Capture' -and $report.TotalOutputBytes -gt 16MB){throw 'ETW inventory output exceeds 16 MiB.'}
                $decoded=$decoder.GetChars($buffer,0,$n,$characters,0,$false);$pending+=([string]::new($characters,0,$decoded));$parts=$pending -split "`n";$pending=$parts[-1]
                for($i=0;$i -lt $parts.Count-1;$i++){if(-not [string]::IsNullOrWhiteSpace($parts[$i])){try{Add-PcEtwNativeRecord $report $parts[$i] $Target}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$malformed=$true;throw}}}
                if($pending.Length -gt 65536){throw 'ETW pending record exceeds bound.'};$read=$stream.ReadAsync($buffer,0,$buffer.Length)
            }}
            if(-not $endErr -and $readError.IsCompleted){$n=$readError.GetAwaiter().GetResult();$progress=$true;if(-not $n){$endErr=$true}else{if($stderr.Length+$n -gt 8192){throw 'ETW stderr exceeded bound.'};$null=$stderr.Append($errorBuffer,0,$n);$readError=$process.StandardError.ReadAsync($errorBuffer,0,$errorBuffer.Length)}}
            if($keyboard -and [Console]::KeyAvailable){
                $key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key
                if($value -in @('Back','B','b','0')){if(-not $stopping){$process.StandardInput.Write('S');$process.StandardInput.Flush();$stopping=$true;$report.CaptureState='Stopping'}}
                if($value -in @('P','p','Select') -and -not $stopping){$process.StandardInput.Write('P');$process.StandardInput.Flush();$paused=$true;$report.CaptureState='Paused';Show-PcEtwReport $report;if(-not $process.HasExited){$process.StandardInput.Write('R');$process.StandardInput.Flush()};$paused=$false;if(-not $report.Summary){$report.CaptureState='Capturing'}}
                if($value -in @('R','r') -and -not $stopping){$process.StandardInput.Write('R');$process.StandardInput.Flush();$paused=$false;if(-not $report.Summary){$report.CaptureState='Capturing'}}
            }
            if($Interactive -and $report.Started -and -not $report.Summary -and $clock.Elapsed.TotalSeconds-$lastFrame -ge 1){Write-PcEtwLiveFrame $report $paused;$lastFrame=$clock.Elapsed.TotalSeconds}
            if($clock.Elapsed.TotalSeconds -gt $budget -and -not $progress){throw 'Native time budget exceeded; the independent guardian must stop its owned session. Cleanup remains unconfirmed until a terminal record.'}
            if(-not $progress){Start-Sleep -Milliseconds 10}
        }
        if(-not [string]::IsNullOrWhiteSpace($pending)){Add-PcEtwNativeRecord $report $pending $Target}
        $report.NativeExitCode=$process.ExitCode;$status=if($process.ExitCode -eq 0){'Success'}else{'Failed'}
    }catch [System.Management.Automation.PipelineStoppedException]{Add-PcEtwCoverage $report Capture UNKNOWN 'Interrupted; owned-session watchdog remains responsible for cleanup.';throw}
    catch [OperationCanceledException]{Add-PcEtwCoverage $report Capture UNKNOWN 'Cancelled; owned-session watchdog remains responsible for cleanup.';throw}
    catch{Add-PcEtwCoverage $report 'Native helper' UNKNOWN $_.Exception.Message}
    finally{
        if($process){if($started){try{if(-not $process.HasExited){$process.StandardInput.Write('S');$process.StandardInput.Flush();if(-not $process.WaitForExit(2000)){$process.Kill();$null=$process.WaitForExit(2000)}}}catch{Add-PcEtwCoverage $report 'Helper cleanup' UNKNOWN 'Owned consumer exit could not be confirmed; inspect the exact session name.'}};$process.Dispose()}
        if($pin){$pin.Dispose()};$clock.Stop()
        $report.NativeStatus=$status
        if($Mode -eq 'Capture' -and -not $report.Summary){$report.CaptureState='Failed'}
        if(-not $report.Summary){Add-PcEtwCoverage $report 'Native completion' UNKNOWN 'No terminal record. Partial data retained; do not assume session cleanup or complete coverage.'}
        if($stderr.Length){Add-PcEtwCoverage $report 'Native stderr' UNKNOWN $stderr.ToString()}
        if($report.HistoryPruned){Add-PcEtwCoverage $report History LIMIT ([string]$report.HistoryPruned+' earlier rows discarded by history bounds.')}
        $report.Complete=($status -eq 'Success' -and -not $malformed -and $null -ne $report.Summary -and @($report.Coverage | Where-Object Status -in @('UNKNOWN','LIMIT')).Count -eq 0)
    }
    $report
}
function Show-PcEtwCoverage($Coverage) {
    $state=@{};$items=@(for($i=0;$i -lt $Coverage.Count;$i++){[pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($Coverage[$i].Status+' | '+$Coverage[$i].Source));Detail=(ConvertTo-PcBrowserDisplayText $Coverage[$i].Detail);Record=$Coverage[$i]}})
    while($true){$answer=Show-PcMenu -Title 'ETW > Coverage' -Items $items -State $state -Filterable;if($answer.Action -eq 'Back'){return};if($answer.Action -eq 'Select'){Show-PcBrowserEvidence $answer.Item.Record 'Coverage detail'}}
}
function Show-PcEtwReport($Report) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i]
            $label=switch($row.Type){Provider{$row.Name+' | '+$row.Guid}Session{$row.Name+' | mode '+$row.Mode}Event{$row.Timestamp+' | '+$row.Process+'/'+$row.Pid+' | '+$row.Operation}SchemaEvent{'Event '+$row.Id+' v'+$row.Version+' | '+$row.Name}default{$row.Type+' | '+$row.Name+' '+$row.Status}}
            $detail=if($row.Type -eq 'Event'){$row.Provider+' | event '+$row.EventId+' | '+$row.Path+' | '+$row.Correlation}else{(ConvertTo-Json -InputObject $row -Compress -Depth 5)}
            [pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText $label);Detail=(ConvertTo-PcBrowserDisplayText $detail);Record=$row}
        })
        $answer=Show-PcMenu -Title ('ETW Live Explorer > '+$(if($Report.Mode -eq 'Capture' -and $Report.Summary){'Capture ended'}elseif($Report.Mode -eq 'Capture' -and $Report.CaptureState -eq 'Paused'){'Paused capture'}else{$Report.Mode})) -Items $items -State $state -Filterable -HeaderLines @($(if($Report.Mode -eq 'Schema'){'Provider: '+$Report.ProviderGuid}else{Get-PcEtwCaptureStateText $Report}),"Retained $($Report.Results.Count) | complete coverage: $($Report.Complete) | C: coverage | I: context | E: export",'Unknown fields/correlations remain unknown. No absence-of-activity conclusion.') -Commands @{C='Coverage';I='Context';E='Export'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Select'){
            if($answer.Item.Record.Type -eq 'Provider'){
                Show-PcBrowserEvidence $answer.Item.Record 'Provider registration metadata'
                # Schema query is offered by the separate provider explorer to keep this report view read-only.
            }else{Show-PcBrowserEvidence $answer.Item.Record 'ETW record detail'}
        }
        if($answer.Action -eq 'Command'){switch($answer.Command){C{Show-PcEtwCoverage @($Report.Coverage)}I{Show-PcBrowserEvidence ($Report | Select-Object * -ExcludeProperty Results,Coverage,RetentionSizes) 'ETW collection context'}E{Export-PcSearchResults $Report;Wait-PcMenuReturn}}}
    }
}
function Start-PcEtwProviderExplorer($Session) {
    $report=Invoke-PcEtwHelper $Session '--providers' Providers;$state=@{}
    while($true){
        $items=@(foreach($row in $report.Results){[pscustomobject]@{Id=$row.Guid;Label=(ConvertTo-PcBrowserDisplayText $row.Name);Detail=$row.Guid;Record=$row}})
        $answer=Show-PcMenu -Title 'ETW > Provider inventory' -Items $items -State $state -Filterable -Refreshable -HeaderLines @('Select a provider for TDH schema/event/keyword/level metadata. Names/GUIDs searchable.','E: export inventory | C: inventory coverage') -Commands @{E='Export';C='Coverage'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Refresh'){$report=Invoke-PcEtwHelper $Session '--providers' Providers}
        if($answer.Action -eq 'Select'){$arguments=ConvertTo-PcEtwArguments Schema -Provider ([guid]$answer.Item.Record.Guid);$schema=Invoke-PcEtwHelper $Session $arguments Schema;Show-PcEtwReport $schema}
        if($answer.Action -eq 'Command'){if($answer.Command -eq 'E'){Export-PcSearchResults $report;Wait-PcMenuReturn}else{Show-PcEtwCoverage @($report.Coverage)}}
    }
}
function Start-PcEtwLiveExplorer {
    $session=$null;$state=@{}
    try{
        while($true){
            $choice=Read-PcCategoryMenu 'Windows > ETW Live Explorer' @(New-PcMenuItem '1' 'Provider explorer';New-PcMenuItem '2' 'Live process lifecycle (bounded proof of concept)';New-PcMenuItem '3' 'Live file I/O (bounded proof of concept)';New-PcMenuItem '4' 'Active sessions (read-only)';New-PcMenuItem '5' 'Last collected report') $state 'Process/file presets only in v1. Registry/DNS deferred until the core consumer is validated.'
            if($choice -eq 'B'){return}
            try{
                if($choice -eq '5'){if($script:PcEtwLastReport){Show-PcEtwReport $script:PcEtwLastReport};continue}
                if(-not $session){$session=New-PcEtwSession}
                if($choice -eq '1'){Start-PcEtwProviderExplorer $session;continue}
                if($choice -eq '4'){$report=Invoke-PcEtwHelper $session '--sessions' Sessions;Show-PcEtwReport $report;continue}
                $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.1';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
                $mode=if($choice -eq '2'){'process'}else{'file'};$target=Select-PcEtwTarget;if(-not $target){continue}
                $duration=15;$answer=Read-PcInput 'Capture seconds [15, maximum 600 (10 minutes)]';if($answer -and (-not [int]::TryParse($answer,[ref]$duration) -or $duration -lt 1 -or $duration -gt 600)){throw 'Choose 1-600 seconds (maximum 10 minutes).'}
                $directory='';if($mode -eq 'file'){$directory=Read-PcInput 'Optional absolute directory filter [blank: all target paths; unresolved paths omitted when filtering]'}
                $arguments=ConvertTo-PcEtwArguments $mode $target $duration $directory
                Write-Host (ConvertTo-PcBrowserDisplayText ("Target $($target.Name) PID $($target.ProcessId) created $($target.CreationUtc) | $mode | $duration seconds | directory $directory"))
                Write-Host 'Kernel tracing receives system-wide metadata before filtering. Only proven target events are retained. File paths and metadata are sensitive; no file contents or command lines are collected.' -ForegroundColor Yellow
                if((Read-PcInput 'Start a dedicated temporary tracing session? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
                $report=Invoke-PcEtwHelper $session $arguments Capture $target $duration -Interactive;Show-PcEtwReport $report
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
            catch{Write-Warning (ConvertTo-PcBrowserDisplayText $_.Exception.Message);Wait-PcMenuReturn}
        }
    }finally{if($session){Remove-PcEtwSession $session}}
}
