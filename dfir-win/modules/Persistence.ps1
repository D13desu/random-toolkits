function Get-DfirAutorunLocations {
    param([string[]]$UserRoots=@('HKCU:'))
    $machine=@('HKLM:\SOFTWARE','HKLM:\SOFTWARE\WOW6432Node')
    foreach($base in @($machine)+@($UserRoots | ForEach-Object {$_+'\Software';$_+'\Software\WOW6432Node'})){
        foreach($key in @('Run','RunOnce','Policies\Explorer\Run')){
            $suffix=if($key -like 'Policies*'){'Microsoft\Windows\CurrentVersion\Policies\Explorer\Run'}else{'Microsoft\Windows\CurrentVersion\'+$key}
            [pscustomobject]@{Path=($base+'\'+$suffix);Names=@();Children=$false;Kind='Autorun registry'}
        }
        [pscustomobject]@{Path=($base+'\Microsoft\Windows NT\CurrentVersion\Winlogon');Names=@('Shell','Userinit','Taskman');Children=$false;Kind='Winlogon'}
    }
    foreach($base in $machine){
        [pscustomobject]@{Path=($base+'\Microsoft\Windows NT\CurrentVersion\Image File Execution Options');Names=@('Debugger','GlobalFlag');Children=$true;Kind='IFEO'}
        [pscustomobject]@{Path=($base+'\Microsoft\Windows NT\CurrentVersion\SilentProcessExit');Names=@('MonitorProcess','ReportingMode');Children=$true;Kind='Silent process exit'}
        [pscustomobject]@{Path=($base+'\Microsoft\Windows NT\CurrentVersion\Windows');Names=@('AppInit_DLLs','LoadAppInit_DLLs','RequireSignedAppInit_DLLs');Children=$false;Kind='AppInit'}
    }
}
function Read-DfirAutorunLocation {
    param($Location,[ValidateRange(1,5000)][int]$MaxEntries=2000)
    $records=New-Object 'Collections.Generic.List[object]';$status='Read';$detail='Current registry values; presence alone is not malicious.';$seen=0
    try{
        if(-not (Test-Path -LiteralPath $Location.Path -ErrorAction Stop)){return [pscustomobject]@{Records=@();Coverage=(New-DfirCoverage $Location.Path 'Absent' 'Registry location not present.')}}
        $paths=@($Location.Path)
        if($Location.Children){
            $keys=@(Get-ChildItem -LiteralPath $Location.Path -ErrorAction Stop | Select-Object -First ($MaxEntries+1))
            if($keys.Count -gt $MaxEntries){$status='Limited';$detail+=' Subkey cap reached.'}
            $paths=@($keys | Select-Object -First $MaxEntries | ForEach-Object PSPath)
        }
        foreach($path in $paths){
            try{
                $item=Get-ItemProperty -LiteralPath $path -ErrorAction Stop
                foreach($p in $item.PSObject.Properties){
                    if($p.Name -match '^PS(Path|ParentPath|ChildName|Drive|Provider)$' -or ($Location.Names.Count -and $p.Name -notin $Location.Names)){continue}
                    if($seen -ge $MaxEntries){$status='Limited';$detail+=' Value cap reached.';break}
                    $seen++;$records.Add([pscustomobject]@{Kind=$Location.Kind;Source=$path;Name=$p.Name;Value=($p.Value -join ' | ')})
                }
            }catch{$status='Partial';$detail+=' '+$path+': '+$_.Exception.Message}
        }
    }catch{$status='Unavailable';$detail=$_.Exception.Message}
    [pscustomobject]@{Records=@($records.ToArray());Coverage=(New-DfirCoverage $Location.Path $status $detail $seen)}
}
function Get-DfirPersistenceSnapshot {
    $records=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]';$userRoots=@('HKCU:')
    try{
        $sids=@(Get-ChildItem -LiteralPath 'Registry::HKEY_USERS' -ErrorAction Stop | Where-Object {$_.PSChildName -match '^S-1-(5-21|12-1)-[\d-]+$'} | Select-Object -First 65)
        $status=if($sids.Count -gt 64){'Limited'}else{'Read'}
        $userRoots+=@($sids | Select-Object -First 64 | ForEach-Object PSPath)
        $coverage.Add((New-DfirCoverage 'Loaded user hives' $status 'Current user and up to 64 loaded user hives; offline hives are not mounted.' $sids.Count))
    }catch{$coverage.Add((New-DfirCoverage 'Loaded user hives' 'Unavailable' $_.Exception.Message))}
    foreach($location in @(Get-DfirAutorunLocations $userRoots)){
        if($records.Count -ge 10000){$coverage.Add((New-DfirCoverage 'Persistence inventory' 'Limited' '10,000 total entries reached; remaining sources not examined.'));break}
        $result=Read-DfirAutorunLocation $location -MaxEntries ([math]::Min(256,10000-$records.Count));foreach($r in $result.Records){$records.Add($r)};$coverage.Add($result.Coverage)
    }
    foreach($class in @('__EventFilter','CommandLineEventConsumer','ActiveScriptEventConsumer','__FilterToConsumerBinding')){
        if($records.Count -ge 10000){$coverage.Add((New-DfirCoverage ('WMI '+$class) 'Limited' 'Global inventory entry cap reached.'));continue}
        try{
            $limit=[math]::Min(2000,10000-$records.Count)
            $rows=@(Get-CimInstance -Namespace root/subscription -ClassName $class -OperationTimeoutSec 10 -ErrorAction Stop | Select-Object -First ($limit+1))
            foreach($row in @($rows | Select-Object -First $limit)){
                # Explicit fields avoid serializing CIM internals or following object references.
                $fields=[ordered]@{}
                foreach($name in @('Name','Query','QueryLanguage','EventNamespace','ExecutablePath','CommandLineTemplate','WorkingDirectory','ScriptingEngine','ScriptText','ScriptFileName','Filter','Consumer','CreatorSID')){
                    if($null -ne $row.$name){$fields[$name]=$row.$name}
                }
                $records.Add([pscustomobject]@{Kind='WMI subscription';Source=('root/subscription:'+ $class);Name=[string]$row.Name;Value=($fields | ConvertTo-Json -Depth 5 -Compress)})
            }
            $status=if($rows.Count -gt $limit){'Limited'}else{'Read'}
            $coverage.Add((New-DfirCoverage ('WMI '+$class) $status 'Up to 2,000 records/class. Filter/consumer references retained for correlation; no WMI objects modified.' $rows.Count))
        }catch{$coverage.Add((New-DfirCoverage ('WMI '+$class) 'Unavailable' $_.Exception.Message))}
    }
    $folders=New-Object 'Collections.Generic.List[string]'
    foreach($base in @($env:ProgramData,$env:APPDATA)){if($base){$folders.Add((Join-Path $base 'Microsoft\Windows\Start Menu\Programs\Startup'))}}
    try{
        $profiles=@(Get-CimInstance -ClassName Win32_UserProfile -OperationTimeoutSec 10 -ErrorAction Stop | Where-Object Loaded | Select-Object -First 65)
        foreach($p in @($profiles | Select-Object -First 64)){if($p.LocalPath){$folders.Add((Join-Path $p.LocalPath 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup'))}}
        $coverage.Add((New-DfirCoverage 'Startup profile discovery' $(if($profiles.Count -gt 64){'Limited'}else{'Read'}) 'Only loaded profiles, current user and common startup folders; offline profiles excluded.' $profiles.Count))
    }catch{$coverage.Add((New-DfirCoverage 'Startup profile discovery' 'Unavailable' $_.Exception.Message))}
    $deadline=[datetime]::UtcNow.AddSeconds(15)
    foreach($folder in @($folders.ToArray() | Select-Object -Unique)){
        if($records.Count -ge 10000){$coverage.Add((New-DfirCoverage $folder 'Limited' 'Global inventory entry cap reached.'));continue}
        $result=Get-DfirBoundedFiles $folder $deadline -MaxEntries ([math]::Min(1000,10000-$records.Count));$coverage.Add($result.Coverage)
        foreach($file in $result.Files){$records.Add([pscustomobject]@{Kind='Startup file';Source=$file.FullName;Name=$file.Name;Value=('Size: '+$file.Length+' | Modified UTC: '+$file.LastWriteTimeUtc.ToString('o')+' | Metadata only; shortcut targets not resolved.')})}
    }
    [pscustomobject]@{Records=@($records.ToArray());Coverage=@($coverage.ToArray())}
}
function New-DfirPersistenceReport {
    $started=[datetime]::UtcNow;$result=Get-DfirPersistenceSnapshot
    $findings=@(foreach($row in $result.Records){[pscustomobject]@{Kind=$row.Kind;Level='Context';Label=$row.Name;Source=$row.Source;TimeUtc='';Reason='Current persistence inventory; not a historical change or compromise verdict.';Detail=$row.Value;Evidence=$row.Value}})
    [pscustomobject]@{
        SchemaVersion=1;ToolkitVersion=$script:DfirToolkitVersion;Module='Expanded persistence';Computer=$env:COMPUTERNAME
        StartedUtc=$started.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o');SinceUtc='Current snapshot'
        Findings=$findings;Coverage=$result.Coverage;Inventory=$null;References=@();EventChannels=@()
        Interpretation='Presence alone is not malicious. Compare with a known baseline. Current values do not establish when persistence was created.'
        Exclusions=@('No offline hive mounting, shortcut target resolution, file-content collection or full Autoruns-equivalent coverage.','Services and scheduled tasks remain in the host snapshot. WMI scripts and registry/task arguments can contain secrets.')
    }
}
