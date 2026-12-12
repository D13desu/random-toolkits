function Get-DfirExportChannels {
    @(@((Get-DfirActivitySources 'All').Log)+@('System','Application','Microsoft-Windows-TaskScheduler/Operational','Microsoft-Windows-Sysmon/Operational','Microsoft-Windows-Windows Defender/Operational') | Select-Object -Unique)
}
function ConvertTo-DfirQuotedArgument {
    param([string]$Value)
    # Windows CommandLineToArgvW convention; no shell is used.
    '"'+([regex]::Replace([regex]::Replace($Value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1'))+'"'
}
function New-DfirExportProcess {
    param([Diagnostics.ProcessStartInfo]$Info)
    $process=[Diagnostics.Process]::new();$process.StartInfo=$Info;return $process
}
function Invoke-DfirEvtxExport {
    param([string]$Channel,[string]$Path,[datetime]$SinceUtc,[datetime]$UntilUtc,[ValidateRange(1,300)][int]$TimeoutSeconds=30,[long]$MaxBytes=268435456)
    if($Channel -notin @(Get-DfirExportChannels)){throw 'Channel is not in the export allowlist.'}
    if($SinceUtc -ge $UntilUtc){throw 'Start must precede end.'}
    if(Test-Path -LiteralPath $Path){throw 'EVTX destination already exists.'}
    $exe=Join-Path $env:windir 'System32\wevtutil.exe'
    $query="*[System[TimeCreated[@SystemTime >= '$($SinceUtc.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))' and @SystemTime <= '$($UntilUtc.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'))']]]"
    $arguments=@('epl',$Channel,$Path,('/q:'+$query),'/ow:false')
    $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$exe;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
    $info.Arguments=(@($arguments | ForEach-Object {ConvertTo-DfirQuotedArgument $_}) -join ' ')
    $info.RedirectStandardError=$true;$info.RedirectStandardOutput=$true
    $process=New-DfirExportProcess $info;$failure='';$started=$false
    try{
        $null=$process.Start();$started=$true;$stderr=$process.StandardError.ReadToEndAsync();$stdout=$process.StandardOutput.ReadToEndAsync()
        $deadline=[datetime]::UtcNow.AddSeconds($TimeoutSeconds)
        while(-not $process.WaitForExit(250)){
            if([datetime]::UtcNow -ge $deadline){$failure=([string]$TimeoutSeconds+'-second export budget reached.');break}
            if((Test-Path -LiteralPath $Path) -and (Get-Item -LiteralPath $Path).Length -gt $MaxBytes){$failure='Export size budget reached.';break}
        }
        if($failure){$process.Kill();$null=$process.WaitForExit(2000);throw $failure}
        if($process.ExitCode -ne 0){throw ('wevtutil exit '+$process.ExitCode+': '+$stderr.Result)}
        if(-not (Test-Path -LiteralPath $Path)){throw 'wevtutil did not create an EVTX file.'}
        if((Get-Item -LiteralPath $Path).Length -gt $MaxBytes){throw 'EVTX exceeded the size budget.'}
        [pscustomobject]@{Channel=$Channel;Status='Exported';File=[IO.Path]::GetFileName($Path);Detail='Time-filtered raw channel export; includes all event IDs, not only the report matches.'}
    }catch{
        # Only this newly created destination can be removed; other case evidence is preserved.
        $message=$_.Exception.Message
        if($started -and -not $process.HasExited){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{}}
        if(Test-Path -LiteralPath $Path){try{Remove-Item -LiteralPath $Path -Force -ErrorAction Stop}catch{$message+=' Partial file retained: '+$_.Exception.Message}}
        [pscustomobject]@{Channel=$Channel;Status='Failed';File=[IO.Path]::GetFileName($Path);Detail=$message}
    }finally{
        if($started -and -not $process.HasExited){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{}}
        $process.Dispose()
    }
}
function Export-DfirEventFiles {
    param([string[]]$Channels,[string]$Directory,[datetime]$SinceUtc,[datetime]$UntilUtc)
    $result=New-Object 'Collections.Generic.List[object]';$index=0
    foreach($channel in @($Channels | Select-Object -Unique)){
        $index++;$path=Join-Path $Directory ('events-{0:D2}.evtx' -f $index)
        try{
            $log=Get-WinEvent -ListLog $channel -ErrorAction Stop
            $entry=Invoke-DfirEvtxExport $channel $path $SinceUtc $UntilUtc
            $entry | Add-Member NoteProperty ChannelEnabled ([bool]$log.IsEnabled)
            $entry | Add-Member NoteProperty RetainedRecordCount $log.RecordCount
            try{
                $oldest=@(Get-WinEvent -LogName $channel -Oldest -MaxEvents 1 -ErrorAction Stop)
                $oldestUtc=if($oldest.Count){$oldest[0].TimeCreated.ToUniversalTime().ToString('o')}else{''}
                $entry | Add-Member NoteProperty OldestRetainedUtc $oldestUtc
                $entry | Add-Member NoteProperty RetentionGap ([bool]($oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $SinceUtc))
            }catch{$entry | Add-Member NoteProperty RetentionMetadataError $_.Exception.Message}
            $result.Add($entry)
        }catch{$result.Add([pscustomobject]@{Channel=$channel;Status='Failed';File=[IO.Path]::GetFileName($path);Detail=$_.Exception.Message})}
    }
    [pscustomobject]@{SinceUtc=$SinceUtc.ToUniversalTime().ToString('o');UntilUtc=$UntilUtc.ToUniversalTime().ToString('o');Results=@($result.ToArray());Note='Live channel snapshot; disabled channels may retain historical events. Rotation/deletion/audit gaps remain. Export can include credentials or personal data. Failed files may be partial; consult each status.'}
}
