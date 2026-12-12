# Read-only collectors and pure analysis helpers. No source scripts are executed.
function Get-DfirIisPatchAssessment {
    param([string]$Version,[int]$ProductType,$Rules,[string]$IisPresence='Unknown')
    if($IisPresence -eq 'Absent'){return [pscustomobject]@{Status='Not detected';Detail='IIS service absent; IIS Express and historical installations are not assessed.'}}
    if($IisPresence -ne 'Present'){return [pscustomobject]@{Status='Unknown';Detail='IIS presence could not be established.'}}
    $parsed=$null
    if($ProductType -notin @(1,2,3) -or -not [version]::TryParse($Version,[ref]$parsed)){return [pscustomobject]@{Status='Unknown';Detail='OS version or product type unavailable.'}}
    $rule=@($Rules.IisBuildRules | Where-Object {$_.Build -eq $parsed.Build -and $_.Server -eq ($ProductType -ne 1)})
    if($rule.Count -ne 1){return [pscustomobject]@{Status='Unknown';Detail='No unique vendor mapping for this OS. Check Microsoft guidance, including IIS Express.'}}
    $fixed=[version]$rule[0].FixedVersion
    $status=if($parsed -lt $fixed){'Below fixed OS build'}else{'At/above fixed OS build'}
    [pscustomobject]@{Status=$status;Detail=('CVE-2026-105519 | {0} | fixed {1}. Build comparison only; verify installed update and reboot state. Does not assess prior compromise.' -f $rule[0].Product,$fixed)}
}
function New-DfirFinding {
    param([string]$Kind,[string]$Reason,[string]$Source,[string]$TimeUtc,[string]$Evidence,[string]$Level='Review')
    [pscustomobject]@{Level=$Level;Kind=$Kind;Reason=$Reason;Source=$Source;TimeUtc=$TimeUtc;Evidence=$Evidence}
}
function New-DfirCoverage {
    param([string]$Source,[string]$Status,[string]$Detail,[int]$Read=0)
    [pscustomobject]@{Source=$Source;Status=$Status;Read=$Read;Detail=$Detail}
}
function Get-DfirRequestReasons {
    param([string]$Uri,[string]$Agent)
    $decoded=$Uri
    # Decode twice to catch simple double encoding; no payload execution.
    for($i=0;$i -lt 2;$i++){try{$decoded=[uri]::UnescapeDataString($decoded)}catch{break}}
    if($Agent -match '(?i)nemesiis'){ 'NemesIIS name in user agent (untrusted client-supplied text)' }
    if($decoded -match '(?i)(\.\.[/\\]|/\.\./|%2e|%2f|%5c)'){ 'Traversal or nested path encoding heuristic' }
    if($decoded -match '(?i)(cmd\.exe|powershell(?:\.exe)?|frombase64string|<script|xp_cmdshell|/bin/(?:sh|bash))'){ 'Command or script text in request heuristic' }
}
function Read-DfirBoundedLine {
    param([hashtable]$State)
    $builder=[Text.StringBuilder]::new()
    while($true){
        if($State.Offset -ge $State.Chunk.Length){
            $read=$State.Reader.Read($State.Buffer,0,$State.Buffer.Length)
            if(-not $read){return [pscustomobject]@{HasLine=($builder.Length -gt 0);Overlong=$false;Text=$builder.ToString().TrimEnd([char]13)}}
            $State.Chunk=[string]::new($State.Buffer,0,$read);$State.Offset=0
        }
        $newline=$State.Chunk.IndexOf([char]10,[int]$State.Offset)
        $end=if($newline -ge 0){$newline}else{$State.Chunk.Length}
        $length=$end-$State.Offset
        if($builder.Length+$length -gt 65536){return [pscustomobject]@{HasLine=$true;Overlong=$true;Text=''}}
        $null=$builder.Append($State.Chunk,[int]$State.Offset,[int]$length);$State.Offset=$end
        if($newline -ge 0){$State.Offset++;return [pscustomobject]@{HasLine=$true;Overlong=$false;Text=$builder.ToString().TrimEnd([char]13)}}
    }
}
function Read-DfirIisLog {
    param([string]$Path,[datetime]$SinceUtc,[datetime]$DeadlineUtc,[int]$MaxLines=250000,[int]$MaxFindings=1000,[long]$MaxBytes=52428800)
    $findings=New-Object 'Collections.Generic.List[object]';$reader=$null;$count=0;$checked=0;$fields=@();$malformed=0;$status='Read';$detail='W3C request metadata only; bodies and unlogged headers are unavailable.'
    try {
        $info=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($info.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse-point log skipped.'}
        if($info.Length -gt $MaxBytes){return [pscustomobject]@{Findings=@();Coverage=(New-DfirCoverage $Path 'Skipped' 'File exceeds 50 MiB; narrow/export the log separately.')}}
        $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $reader=[IO.StreamReader]::new($stream)
        $lineState=@{Reader=$reader;Buffer=(New-Object char[] 8192);Chunk='';Offset=0}
        while($true){
            if([datetime]::UtcNow -ge $DeadlineUtc -or $count -ge $MaxLines -or $findings.Count -ge $MaxFindings){$status='Limited';$detail='Time, line or finding cap reached; remaining content not examined.';break}
            # Bound a single line as well as total lines, including a growing live log.
            $next=Read-DfirBoundedLine $lineState
            if(-not $next.HasLine){break}
            if($next.Overlong){$status='Limited';$detail='Line exceeds 64 KiB; remaining content not examined.';break}
            $line=$next.Text;$count++
            if($line.StartsWith('#Fields:')){$fields=@($line.Substring(8).Trim() -split '\s+');continue}
            if(-not $line -or $line.StartsWith('#')){continue}
            $parts=@($line -split '\s+');$row=@{}
            if(-not $fields.Count -or $parts.Count -ne $fields.Count){$malformed++;continue}
            for($i=0;$i -lt $fields.Count;$i++){$row[$fields[$i]]=$parts[$i]}
            if(-not $row.ContainsKey('date') -or -not $row.ContainsKey('time') -or -not $row.ContainsKey('cs-uri-stem')){$malformed++;continue}
            $time=[datetime]::MinValue
            if(-not [datetime]::TryParseExact(($row['date']+' '+$row['time']),'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal,[ref]$time)){$malformed++;continue}
            if($time -lt $SinceUtc){continue};$checked++
            $uri=$row['cs-uri-stem']+'?'+$row['cs-uri-query']
            $reasons=@(Get-DfirRequestReasons $uri $row['cs(User-Agent)'])
            if($reasons.Count){
                $evidence='line {0} | IP {1} | {2} {3} | status {4} | UA {5}' -f $count,$row['c-ip'],$row['cs-method'],$uri,$row['sc-status'],$row['cs(User-Agent)']
                $findings.Add((New-DfirFinding 'IIS request' ($reasons -join '; ') $Path $time.ToString('o') $evidence))
            }
        }
        if($malformed -gt 0){if($status -eq 'Read'){$status='Partial'};$detail+=" $malformed malformed/unsupported rows skipped."}
        $detail+=" $checked requests within time window. File may still be receiving writes."
    } catch {$status='Unavailable';$detail=$_.Exception.Message} finally {if($reader){$reader.Dispose()}}
    [pscustomobject]@{Findings=@($findings.ToArray());Coverage=(New-DfirCoverage $Path $status $detail $count)}
}
function Get-DfirEventEvidence {
    param([datetime]$SinceUtc,[int]$MaxEvents=500)
    $findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
    $sources=@(
        @{Log='Security';Ids=@(4688);Type='Process'},
        @{Log='Microsoft-Windows-Sysmon/Operational';Ids=@(1);Type='Process'},
        @{Log='Microsoft-Windows-Windows Defender/Operational';Ids=@(1116,1117);Type='Detection'},
        @{Log='System';Ids=@(7045);Type='New service'},
        @{Log='Microsoft-Windows-TaskScheduler/Operational';Ids=@(106,140);Type='Task change'}
    )
    foreach($source in $sources){
        try {
            $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
            if(-not $log.IsEnabled){$coverage.Add((New-DfirCoverage $source.Log 'Disabled' 'Logging was not enabled.'));continue}
            if($log.RecordCount -eq 0){$coverage.Add((New-DfirCoverage $source.Log 'Empty' 'Log has no retained events.'));continue}
            $oldest=@(Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop)
            $gap=$oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $SinceUtc
            $errors=@()
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$source.Log;Id=$source.Ids;StartTime=$SinceUtc} -MaxEvents $MaxEvents -ErrorAction SilentlyContinue -ErrorVariable errors)
            $unexpected=@($errors | Where-Object {$_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound'})
            if($unexpected.Count){throw $unexpected[0]}
            foreach($event in $events){
                $xml=[xml]$event.ToXml();$data=@{}
                foreach($node in $xml.Event.EventData.Data){if($node.Name){$data[[string]$node.Name]=[string]$node.'#text'}}
                $reason=''
                if($source.Type -eq 'Process'){
                    $parent=if($event.Id -eq 4688){$data['ParentProcessName']}else{$data['ParentImage']}
                    if($parent -match '(?i)(^|[\\/])w3wp\.exe$'){$reason='Child process of IIS worker; review parent/child context (legitimate applications may spawn children).'}
                }else{$reason='Context in selected time window; not a campaign attribution.'}
                if($reason){$findings.Add((New-DfirFinding $source.Type $reason ($source.Log+':'+$event.RecordId) $event.TimeCreated.ToUniversalTime().ToString('o') $event.ToXml()))}
            }
            $status=if($events.Count -ge $MaxEvents -or $gap){'Limited'}elseif(-not $events.Count){'Empty'}else{'Read'}
            $detail="Newest $MaxEvents matching events maximum. Retention gap: $gap. Audit/process command-line settings may omit evidence."
            $coverage.Add((New-DfirCoverage $source.Log $status $detail $events.Count))
        }catch{$coverage.Add((New-DfirCoverage $source.Log 'Unavailable' $_.Exception.Message))}
    }
    [pscustomobject]@{Findings=@($findings.ToArray());Coverage=@($coverage.ToArray())}
}
function Get-DfirHostSnapshot {
    $coverage=New-Object 'Collections.Generic.List[object]';$inventory=[ordered]@{}
    $collectors=[ordered]@{
        OS={Get-CimInstance Win32_OperatingSystem -ErrorAction Stop | Select-Object Caption,Version,BuildNumber,ProductType,LastBootUpTime}
        Updates={Get-HotFix -ErrorAction Stop | Select-Object HotFixID,InstalledOn,Description}
        IisService={Get-Service -Name W3SVC -ErrorAction Stop | Select-Object Name,Status,StartType}
        Processes={Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId,ParentProcessId,Name,ExecutablePath}
        Services={Get-CimInstance Win32_Service -ErrorAction Stop | Select-Object Name,State,StartMode,PathName,StartName}
        ScheduledTasks={Get-ScheduledTask -ErrorAction Stop | Select-Object TaskName,TaskPath,State,@{n='Actions';e={@($_.Actions | Select-Object Execute,Arguments,WorkingDirectory)}}}
        LocalUsers={Get-LocalUser -ErrorAction Stop | Select-Object Name,Enabled,LastLogon,PasswordLastSet,SID}
        Connections={Get-NetTCPConnection -ErrorAction Stop | Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess}
        RunKeys={foreach($path in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run')){
            if(Test-Path -LiteralPath $path){$item=Get-ItemProperty -LiteralPath $path -ErrorAction Stop;foreach($p in $item.PSObject.Properties){if($p.Name -notmatch '^PS') {[pscustomobject]@{Path=$path;Name=$p.Name;Value=[string]$p.Value}}}}
        }}
        DotNet={foreach($arch in @('Framework','Framework64')){foreach($runtime in @('v2.0.50727','v4.0.30319')){
            $path=Join-Path $env:windir ('Microsoft.NET\'+$arch+'\'+$runtime+'\System.Web.dll')
            if(Test-Path -LiteralPath $path){$item=Get-Item -LiteralPath $path -ErrorAction Stop;[pscustomobject]@{Path=$path;FileVersion=$item.VersionInfo.FileVersion;ProductVersion=$item.VersionInfo.ProductVersion}}
        }}}
    }
    foreach($name in $collectors.Keys){
        try{$rows=@(& $collectors[$name]);$inventory[$name]=$rows;$coverage.Add((New-DfirCoverage $name 'Read' 'Current host context; not a historical baseline.' $rows.Count))}
        catch{
            $inventory[$name]=@();$status='Unavailable'
            if($name -eq 'IisService' -and $_.FullyQualifiedErrorId -match '^NoServiceFoundForGivenName'){$status='Absent'}
            $coverage.Add((New-DfirCoverage $name $status $_.Exception.Message))
        }
    }
    [pscustomobject]@{Inventory=[pscustomobject]$inventory;Coverage=@($coverage.ToArray())}
}
function Get-DfirIisPaths {
    # Read configuration to discover paths, without retaining XML, credentials or bindings.
    $logs=New-Object 'Collections.Generic.List[string]';$roots=New-Object 'Collections.Generic.List[string]';$coverage=New-Object 'Collections.Generic.List[object]'
    $logs.Add((Join-Path $env:SystemDrive 'inetpub\logs\LogFiles'))
    $config=Join-Path $env:windir 'System32\inetsrv\config\applicationHost.config'
    $reader=$null
    try{
        if((Get-Item -LiteralPath $config -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse-point config skipped.'}
        $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=10485760
        $reader=[Xml.XmlReader]::Create($config,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader)
        foreach($node in $doc.SelectNodes('/configuration/system.applicationHost/sites/siteDefaults/logFile | /configuration/system.applicationHost/sites/site/logFile')){
            if($node.directory){$logs.Add([Environment]::ExpandEnvironmentVariables([string]$node.directory))}
        }
        foreach($node in $doc.SelectNodes('/configuration/system.applicationHost/sites/site/application/virtualDirectory')){
            if($node.physicalPath){$roots.Add([Environment]::ExpandEnvironmentVariables([string]$node.physicalPath))}
        }
        $coverage.Add((New-DfirCoverage 'IIS path discovery' 'Read' 'Resolved local paths only; web.config and configuration content excluded.'))
    }catch{$coverage.Add((New-DfirCoverage 'IIS path discovery' 'Unavailable' $_.Exception.Message))}finally{if($reader){$reader.Dispose()}}
    [pscustomobject]@{LogRoots=@($logs.ToArray() | Select-Object -Unique);WebRoots=@($roots.ToArray() | Select-Object -Unique);Coverage=@($coverage.ToArray())}
}
function Get-DfirBoundedFiles {
    param([string]$Root,[datetime]$DeadlineUtc,[int]$MaxEntries=20000)
    $files=New-Object 'Collections.Generic.List[object]';$pending=New-Object 'Collections.Generic.Stack[string]';$pending.Push($Root);$count=0;$status='Enumerated';$notes=New-Object 'Collections.Generic.List[string]'
    try{
        if($Root -notmatch '^[A-Za-z]:[\\/]' -or $Root -match '%'){throw 'Only resolved local drive paths are scanned; network paths excluded.'}
        # Avoid traversing an ancestor junction as well as discovered reparse points.
        $ancestor=[IO.DirectoryInfo]::new($Root)
        while($ancestor){if($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Root or ancestor is a reparse point.'};$ancestor=$ancestor.Parent}
        while($pending.Count){
            if([datetime]::UtcNow -ge $DeadlineUtc -or $count -ge $MaxEntries){$status='Limited';$notes.Add('Time or entry cap reached.');break}
            $dir=$pending.Pop()
            try{
                foreach($item in ([IO.DirectoryInfo]::new($dir)).EnumerateFileSystemInfos()){
                    $count++
                    if([datetime]::UtcNow -ge $DeadlineUtc -or $count -gt $MaxEntries){$status='Limited';break}
                    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){$status='Partial';continue}
                    if($item.Attributes -band [IO.FileAttributes]::Directory){$pending.Push($item.FullName)}else{$files.Add($item)}
                }
            }catch{$status='Partial';$notes.Add($dir+': '+$_.Exception.Message)}
        }
    }catch{$status='Unavailable';$notes.Add($_.Exception.Message)}
    [pscustomobject]@{Files=@($files.ToArray());Coverage=(New-DfirCoverage $Root $status (($notes.ToArray() -join ' ')+' Reparse points excluded; discovery is bounded.') $count)}
}
function Invoke-DfirNemesIis {
    param([datetime]$SinceUtc=([datetime]::UtcNow.AddDays(-7)),[string[]]$AdditionalLogRoots=@())
    $started=[datetime]::UtcNow;$findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
    Write-Host 'Collecting host context...' -ForegroundColor Cyan
    $hostData=Get-DfirHostSnapshot;foreach($c in $hostData.Coverage){$coverage.Add($c)}
    $presence=if(@($hostData.Inventory.IisService).Count){'Present'}elseif(@($hostData.Coverage | Where-Object {$_.Source -eq 'IisService' -and $_.Status -eq 'Absent'}).Count){'Absent'}else{'Unknown'}
    $os=@($hostData.Inventory.OS) | Select-Object -First 1
    # UBR is required for a useful build comparison; Win32_OperatingSystem.Version omits it.
    $version=''
    try{$current=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop;$version='10.0.'+$current.CurrentBuildNumber+'.'+$current.UBR;$coverage.Add((New-DfirCoverage 'OS revision' 'Read' $version))}
    catch{$coverage.Add((New-DfirCoverage 'OS revision' 'Unavailable' $_.Exception.Message))}
    $patch=Get-DfirIisPatchAssessment -Version $version -ProductType $os.ProductType -Rules $script:DfirRules -IisPresence $presence
    $paths=Get-DfirIisPaths;foreach($c in $paths.Coverage){$coverage.Add($c)}
    Write-Host 'Scanning IIS logs (up to 60 seconds / 40 files / 50 MiB each)...' -ForegroundColor Cyan
    $deadline=[datetime]::UtcNow.AddSeconds(60);$logCount=0;$requestCount=0
    foreach($root in @(@($paths.LogRoots)+@($AdditionalLogRoots) | Select-Object -Unique)){
        $discovery=Get-DfirBoundedFiles $root $deadline
        $coverage.Add($discovery.Coverage)
        $logs=@($discovery.Files | Where-Object {$_.Extension -eq '.log' -and $_.LastWriteTimeUtc -ge $SinceUtc} | Sort-Object LastWriteTimeUtc -Descending)
        if(-not $logs.Count){$coverage.Add((New-DfirCoverage ($root+' W3C selection') 'Empty' 'No recent .log files selected; logging may be elsewhere, disabled, rotated or deleted.'))}
        foreach($file in $logs){
            if($logCount -ge 40 -or $requestCount -ge 1000 -or [datetime]::UtcNow -ge $deadline){$coverage.Add((New-DfirCoverage $root 'Limited' 'Log file/time/1,000 request-finding cap reached; remaining logs not read.'));break}
            $logCount++;$scan=Read-DfirIisLog $file.FullName $SinceUtc $deadline -MaxFindings (1000-$requestCount)
            foreach($f in $scan.Findings){$findings.Add($f);$requestCount++};$coverage.Add($scan.Coverage)
        }
    }
    Write-Host 'Reviewing recent web files and selected Windows events...' -ForegroundColor Cyan
    $deadline=[datetime]::UtcNow.AddSeconds(30);$recentCount=0
    foreach($root in $paths.WebRoots){
        $discovery=Get-DfirBoundedFiles $root $deadline;$coverage.Add($discovery.Coverage)
        foreach($file in $discovery.Files){
            if($recentCount -ge 1000){$coverage.Add((New-DfirCoverage 'Recent web files' 'Limited' '1,000 metadata records maximum.'));break}
            if($file.LastWriteTimeUtc -ge $SinceUtc -and $file.Extension -match '^(?i)\.(aspx?|ashx|asmx|config|dll|ps1|exe)$'){
                $recentCount++;$findings.Add((New-DfirFinding 'Recent web file' 'Timestamp-based review only; deployment and timestamps can be legitimate or manipulated.' $file.FullName $file.LastWriteTimeUtc.ToString('o') ('Size: '+$file.Length+' bytes; content not collected.')))
            }
        }
    }
    $events=Get-DfirEventEvidence $SinceUtc;foreach($f in $events.Findings){$findings.Add($f)};foreach($c in $events.Coverage){$coverage.Add($c)}
    [pscustomobject]@{
        SchemaVersion=1;ToolkitVersion=$script:DfirToolkitVersion;RuleVersion=$script:DfirRules.RuleVersion;Module='NemesIIS / IIS and ASP.NET';Computer=$env:COMPUTERNAME
        StartedUtc=$started.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o');SinceUtc=$SinceUtc.ToString('o');IisPresence=$presence
        Patch=[pscustomobject]@{Iis=$patch;DotNet=[pscustomobject]@{Status='Manual verification required';Detail='CVE-2026-142748: System.Web versions and hotfixes inventoried. No validated OS/.NET servicing-branch mapping implemented; consult vendor advisory.'}}
        Interpretation='Review leads, not a clean/compromised verdict or definitive campaign attribution. A fixed OS build does not rule out prior compromise. No matches does not prove absence.'
        Findings=@($findings.ToArray());Coverage=@($coverage.ToArray());Inventory=$hostData.Inventory;Paths=$paths;References=$script:DfirRules.Advisories
        Exclusions=@('Raw logs, request bodies, web.config, registry hives, memory and file contents are not collected.','IIS Express, offline hosts, custom providers, unloaded-user Run keys, deleted data and disabled/missing audit history are not assessed.','Collector activity changes volatile host state; this is live triage, not a forensic disk image.')
    }
}
function Export-DfirBundle {
    param($Report,[string]$Directory,[string[]]$EventChannels=@(),[datetime]$SinceUtc=([datetime]::UtcNow.AddDays(-7)),[datetime]$UntilUtc=([datetime]::UtcNow))
    foreach($channel in $EventChannels){if($channel -notin @(Get-DfirExportChannels)){throw 'Invalid export channel.'}}
    if($EventChannels.Count -and $SinceUtc -ge $UntilUtc){throw 'Start must precede end.'}
    # User-selected local destination, a unique directory, no overwrite of existing evidence.
    if($Directory -notmatch '^[A-Za-z]:[\\/]' -and $env:OS -eq 'Windows_NT'){throw 'Choose a local drive destination.'}
    $parent=Get-Item -LiteralPath $Directory -ErrorAction Stop
    if(-not $parent.PSIsContainer){throw 'Destination must be an existing directory.'}
    $ancestor=$parent
    while($ancestor){if($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Destination or ancestor is a reparse point.'};$ancestor=$ancestor.Parent}
    $id='DFIR-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
    $target=Join-Path $parent.FullName $id;$null=New-Item -ItemType Directory -Path $target -ErrorAction Stop
    $utf8=[Text.UTF8Encoding]::new($false)
    try{
        [IO.File]::WriteAllText((Join-Path $target 'report.json'),($Report | ConvertTo-Json -Depth 30),$utf8)
        [IO.File]::WriteAllText((Join-Path $target 'README.txt'),"Local live-triage report. Optional raw EVTX exports, if selected, are described in event-export.json. Other file contents are excluded.`r`nReview leads are not a compromise verdict. See Coverage, Exclusions and References in report.json.`r`nMay contain personal data, paths, command arguments, addresses and request text. Keep access restricted.`r`nSHA256 integrity hashes are not digital signatures or proof of authenticity.",$utf8)
        if($EventChannels.Count){
            $events=Export-DfirEventFiles $EventChannels $target $SinceUtc $UntilUtc
            [IO.File]::WriteAllText((Join-Path $target 'event-export.json'),($events | ConvertTo-Json -Depth 10),$utf8)
            foreach($entry in $events.Results){Write-Host (Format-PcMenuText ("[$($entry.Status)] $($entry.Channel) | $($entry.Detail)") 220) -ForegroundColor $(if($entry.Status -eq 'Exported'){'Green'}else{'Yellow'})}
        }
        $manifest=@(Get-ChildItem -LiteralPath $target -File | Sort-Object Name | ForEach-Object {[pscustomobject]@{File=$_.Name;Bytes=$_.Length;SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}})
        [IO.File]::WriteAllText((Join-Path $target 'manifest.json'),(ConvertTo-Json -InputObject $manifest -Depth 5),$utf8)
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip=$target+'.zip';[IO.Compression.ZipFile]::CreateFromDirectory($target,$zip)
        $hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        [IO.File]::WriteAllText(($zip+'.sha256'),($hash+'  '+[IO.Path]::GetFileName($zip)+"`n"),$utf8)
        return [pscustomobject]@{Directory=$target;Zip=$zip;SHA256=$hash}
    }catch{throw "Export incomplete at $target. Preserve or remove partial output manually. $($_.Exception.Message)"}
}
