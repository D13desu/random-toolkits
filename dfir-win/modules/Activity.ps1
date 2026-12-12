# Read-only event views. XML and script text are treated as data, never executed.
function Get-DfirActivitySources {
    param([ValidateSet('Logon','PowerShell','All')][string]$Kind='All')
    $sources=@(
        [pscustomobject]@{Kind='Logon';Log='Security';Ids=@(4624,4625,4634,4647,4648,4672,4776,4778,4779)},
        [pscustomobject]@{Kind='Logon';Log='Microsoft-Windows-TerminalServices-LocalSessionManager/Operational';Ids=@(21,22,23,24,25)},
        [pscustomobject]@{Kind='Logon';Log='Microsoft-Windows-TerminalServices-RemoteConnectionManager/Operational';Ids=@(1149)},
        [pscustomobject]@{Kind='PowerShell';Log='Microsoft-Windows-PowerShell/Operational';Ids=@(4103,4104)},
        [pscustomobject]@{Kind='PowerShell';Log='PowerShellCore/Operational';Ids=@(4103,4104)},
        [pscustomobject]@{Kind='PowerShell';Log='Windows PowerShell';Ids=@(400,403,600)}
    )
    @($sources | Where-Object {$Kind -eq 'All' -or $_.Kind -eq $Kind})
}
function ConvertFrom-DfirActivityXml {
    param([string]$Text)
    if($Text.Length -gt 1048576){throw 'Event XML exceeds 1 MiB.'}
    $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=1048576
    $inputReader=[IO.StringReader]::new($Text);$reader=$null
    try{
        $reader=[Xml.XmlReader]::Create($inputReader,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader)
        $data=[ordered]@{};$index=0
        foreach($node in $doc.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"] | /*[local-name()="Event"]/*[local-name()="UserData"]//*[not(*)]')){
            $index++;$name=if($node.HasAttribute('Name')){$node.GetAttribute('Name')}elseif($node.LocalName -ne 'Data'){$node.LocalName}else{'Data'+$index}
            if($data.Contains($name)){$name+='_'+$index};$data[$name]=$node.InnerText
        }
        [pscustomobject]$data
    }finally{if($reader){$reader.Dispose()};$inputReader.Dispose()}
}
function Get-DfirActivitySummary {
    param([string]$Log,[int]$Id,$Data)
    $names=@{4624='Logon success';4625='Logon failure';4634='Logoff';4647='User initiated logoff';4648='Explicit credentials';4672='Special privileges assigned';4776='NTLM credential validation';4778='Session reconnected';4779='Session disconnected';4103='Module logging';4104='Script block fragment';400='Engine started';403='Engine stopped';600='Provider lifecycle'}
    $label=$names[$Id];$reason='Historical context; not proof of malicious activity.';$level='Context'
    if($Log -like '*LocalSessionManager*'){$label=@{21='RDP session logon';22='RDP shell started';23='RDP session logoff';24='RDP disconnected';25='RDP reconnected'}[$Id]}
    if($Id -eq 1149){$label='RDP authentication succeeded';$reason='Authentication event; does not establish a completed desktop session.'}
    if(-not $label){$label='Event '+$Id}
    $user=[string]$Data.TargetUserName;if(-not $user -or $user -eq '-'){$user=[string]$Data.SubjectUserName}
    if(-not $user){$user=[string]$Data.User};if(-not $user){$user=[string]$Data.Param1}
    $domain=[string]$Data.TargetDomainName;if(-not $domain){$domain=[string]$Data.SubjectDomainName};if(-not $domain -and $Id -eq 1149){$domain=[string]$Data.Param2}
    if($domain -and $domain -ne '-' -and $user){$user=$domain+'\'+$user}
    $address=[string]$Data.IpAddress;if(-not $address){$address=[string]$Data.Address};if(-not $address){$address=[string]$Data.Param3}
    $parts=New-Object 'Collections.Generic.List[string]'
    if($user){$parts.Add('Account: '+$user)};if($address){$parts.Add('Remote: '+$address)}
    if($Data.LogonType){
        $types=@{'2'='Interactive';'3'='Network';'4'='Batch';'5'='Service';'7'='Unlock';'8'='Network cleartext';'9'='New credentials';'10'='Remote interactive';'11'='Cached interactive'}
        $parts.Add(('Logon type: '+$Data.LogonType+' '+$types[[string]$Data.LogonType]))
    }
    if($Data.TargetLogonId){$parts.Add('Logon ID: '+$Data.TargetLogonId)}
    if($Data.Status){$parts.Add('Status: '+$Data.Status)};if($Data.SubStatus){$parts.Add('Substatus: '+$Data.SubStatus)}
    if($Id -eq 4104){$parts.Add(('Block: '+$Data.ScriptBlockId+' | part '+$Data.MessageNumber+'/'+$Data.MessageTotal+' | path '+$Data.Path));$reason='Script-block fragment; fragments are not automatically reassembled. Collector activity may appear.'}
    if($Id -in @(4103,4104)){
        $text=([string]$Data.ScriptBlockText)+' '+([string]$Data.Payload)
        if($text -match '(?i)(frombase64string|downloadstring|invoke-webrequest|start-bitstransfer|\s-enc(?:odedcommand)?\b|amsiutils)'){$level='Review';$reason+=' Download/encoding/security-interface text heuristic; legitimate scripts can match.'}
    }
    [pscustomobject]@{Label=$label;Detail=($parts.ToArray() -join ' | ');Reason=$reason;Level=$level}
}
function Get-DfirActivity {
    param([ValidateSet('Logon','PowerShell')][string]$Kind,[datetime]$SinceUtc,[datetime]$UntilUtc=([datetime]::UtcNow),[ValidateRange(1,2000)][int]$MaxEvents=500)
    if($SinceUtc -ge $UntilUtc){throw 'Start must precede end.'}
    $records=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
    foreach($source in @(Get-DfirActivitySources $Kind)){
        try{
            $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
            if(-not $log.IsEnabled){$coverage.Add((New-DfirCoverage $source.Log 'Disabled' 'Channel disabled; no logging is enabled by the collector.'));continue}
            if($log.RecordCount -eq 0){$coverage.Add((New-DfirCoverage $source.Log 'Empty' 'No retained events.'));continue}
            $oldest=@(Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop)
            $oldestUtc=if($oldest.Count){$oldest[0].TimeCreated.ToUniversalTime().ToString('o')}else{''}
            $gap=$oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $SinceUtc
            $errors=@()
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$source.Log;Id=$source.Ids;StartTime=$SinceUtc;EndTime=$UntilUtc} -MaxEvents $MaxEvents -ErrorAction SilentlyContinue -ErrorVariable errors)
            $unexpected=@($errors | Where-Object {$_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound'})
            if($unexpected.Count){throw $unexpected[0]}
            $bytes=0;$bad=0;$limited=$false;$parsed=0
            foreach($event in $events){
                try{
                    $xml=$event.ToXml();$size=[Text.Encoding]::UTF8.GetByteCount($xml)
                    if($bytes+$size -gt 8388608){$limited=$true;break};$bytes+=$size
                    $data=ConvertFrom-DfirActivityXml $xml;$summary=Get-DfirActivitySummary $source.Log $event.Id $data
                    $records.Add([pscustomobject]@{
                        Kind=$Kind;Level=$summary.Level;Label=$summary.Label;Reason=$summary.Reason;Detail=$summary.Detail
                        Source=$source.Log;EventId=$event.Id;RecordId=$event.RecordId;Computer=$event.MachineName
                        TimeUtc=$event.TimeCreated.ToUniversalTime().ToString('o');Data=$data;Evidence=$xml
                    });$parsed++
                }catch{$bad++}
            }
            $status=if($limited -or $gap -or $events.Count -ge $MaxEvents){'Limited'}elseif($bad){'Partial'}elseif(-not $events.Count){'Empty'}else{'Read'}
            $detail="Newest $MaxEvents matches maximum; 8 MiB XML/source maximum. Retention gap: $gap. Malformed/oversized events skipped: $bad. Audit policy, deleted records and unlogged activity remain gaps."
            $c=New-DfirCoverage $source.Log $status $detail $parsed
            $c | Add-Member NoteProperty OldestRetainedUtc $oldestUtc;$coverage.Add($c)
        }catch{$coverage.Add((New-DfirCoverage $source.Log 'Unavailable' $_.Exception.Message))}
    }
    [pscustomobject]@{Records=@($records.ToArray() | Sort-Object TimeUtc -Descending);Coverage=@($coverage.ToArray());Sources=@((Get-DfirActivitySources $Kind).Log)}
}
function New-DfirActivityReport {
    param([ValidateSet('Logon','PowerShell')][string]$Kind,[datetime]$SinceUtc)
    $start=[datetime]::UtcNow;$result=Get-DfirActivity $Kind $SinceUtc $start
    [pscustomobject]@{
        SchemaVersion=1;ToolkitVersion=$script:DfirToolkitVersion;Module=($Kind+' activity');Computer=$env:COMPUTERNAME
        SinceUtc=$SinceUtc.ToUniversalTime().ToString('o');UntilUtc=$start.ToString('o');StartedUtc=$start.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o')
        Findings=$result.Records;Coverage=$result.Coverage;Inventory=$null;References=@();EventChannels=$result.Sources
        Interpretation='Historical context and review heuristics, not a compromise verdict. Missing events do not prove absence. Correlate accounts, logon IDs, timestamps and sources.'
        Exclusions=@('No audit policy changes, transcript-file discovery or log recovery. Script blocks are fragments, not automatically reassembled.','Collector activity may appear in PowerShell logs. Text can contain credentials or personal data. Raw EVTX requires a separate explicit export.')
    }
}
