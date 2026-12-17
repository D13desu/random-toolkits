#requires -Version 7.4
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1') -NoMenu
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;$false}catch{$true}}
$catalog=@(Get-S1QueryCatalog);$source=@(Get-Content (Join-Path $PSScriptRoot '../s1/queries/catalog.json') -Raw|ConvertFrom-Json)
Assert ($catalog.Count -eq 17 -and $catalog.Count -eq $source.Count -and @($catalog.Id|Select-Object -Unique).Count -eq 17) 'All 17 uniquely named curated queries embedded from canonical catalog'
Assert (@($catalog|Where-Object Category -eq 'Everyday summaries').Count -eq 8 -and @($catalog|Where-Object Category -eq 'Investigation templates').Count -eq 9) 'Library separates parameter-free summaries and investigation templates'
$values=@{Domain='example.com';Match='Exact';IP='192.0.2.10';Direction='Both';Hash=('a'*64);Process='powershell.exe';Text='encodedcommand';User='DOMAIN\alice';Path='C:\Temp\';Parent='w3wp.exe';Child='powershell.exe';IncidentUtc=[DateTimeOffset]::UtcNow.AddHours(-2).ToString('yyyy-MM-ddTHH:mm:ssZ');Minutes='15'}
$devices=@([pscustomobject]@{computerName='PC1';uuid='fixture-uuid';accountId='123'});$end=[DateTimeOffset]::UtcNow
foreach($snippet in $catalog){
 Assert ($snippet.Description -and $snippet.Fields.Count -and $snippet.Docs) ($snippet.Id+': telemetry requirements, limitations and documentation recorded')
 foreach($view in @('Events','Summary')){
  $preset=New-S1QueryPreset $snippet $values $view
  $plan=New-S1EventPlan $devices $end.AddHours(-1) $end $preset.Mode $preset.Expression 100
  Assert ($plan.Query -match 'agent.uuid = "fixture-uuid"' -and ($view -eq 'Events' -or $plan.Query -match '\| limit 101$')) ($snippet.Id+' '+$view+': valid scoped query uses existing plan builder')
 }
}
$domain=$catalog|Where-Object Id -eq domain;$command=$catalog|Where-Object Id -eq command
$malicious='x" OR true | union (event.category = *) // \\ {{Child}}'
$literal=ConvertTo-S1QueryLiteral $malicious
Assert (($literal|ConvertFrom-Json) -ceq $malicious) 'Quotes, backslashes, pipelines and placeholder-looking text remain literal data'
$hostile=New-S1QueryPreset $command @{Text=$malicious} Events
$scoped=New-S1EventPlan $devices $end.AddHours(-1) $end LOG $hostile.Expression 10
Assert ($scoped.Query.Contains($literal) -and $scoped.Query.EndsWith('AND (agent.uuid = "fixture-uuid")')) 'Parameter cannot inject a pipeline, comment away scope or alter the filter grammar'
Assert (Throws {New-S1QueryPreset $domain @{Domain='example.com';Match='= * | union'}}) 'Operator enum cannot inject query syntax'
Assert (Throws {New-S1QueryPreset $command @{Text="text`n| union"}}) 'Control characters rejected in text parameters'
Assert (Throws {New-S1QueryPreset $command @{Text=''}}) 'Required text cannot be empty'
$parent=$catalog|Where-Object Id -eq 'parent-child'
$nonrecursive=New-S1QueryPreset $parent @{Parent='{{Child}}';Child='cmd.exe'} Events
Assert ($nonrecursive.Expression.Contains('src.process.name = "{{Child}}"')) 'Template expansion is single-pass, preserving literal placeholder text'
$ip=$catalog|Where-Object Id -eq ip
foreach($bad in @('127.1','0x7f000001','192.0.2.1/24','fe80::1%12','example.com')){Assert (Throws {New-S1QueryPreset $ip @{IP=$bad;Direction='Both'}}) ('Reject invalid/nonliteral/scoped IP: '+$bad)}
$dst=New-S1QueryPreset $ip @{IP='2001:db8::1';Direction='Destination'} Events
Assert ($dst.Expression -eq 'dst.ip.address = "2001:db8::1"') 'IPv6 and destination-only direction supported without source fallback'
$hash=$catalog|Where-Object Id -eq hash
foreach($length in @(32,40,64)){
 $preset=New-S1QueryPreset $hash @{Hash=('A'*$length)} Events
 $algorithm=switch($length){32{'md5'} 40{'sha1'} 64{'sha256'}}
 Assert ($preset.Expression.Contains('tgt.file.'+$algorithm) -and $preset.Expression.Contains('tgt.process.image.'+$algorithm) -and $preset.Expression.Contains('src.process.image.'+$algorithm)) ('Hash algorithm '+$algorithm+' mapped across file and process images')
}
Assert (Throws {New-S1QueryPreset $hash @{Hash='not-a-hash'}}) 'Invalid hash rejected'
$incident=$catalog|Where-Object Id -eq incident
$around=New-S1QueryPreset $incident $values Events
Assert (($around.End-$around.Start).TotalMinutes -eq 30) 'Incident timeline fixes both ends around the chosen UTC instant'
Assert (Throws {New-S1QueryPreset $incident @{IncidentUtc='2026-01-02T10:00:00';Minutes=15}}) 'Incident timestamp without UTC Z rejected'
Assert (Throws {New-S1QueryPreset $incident @{IncidentUtc=$values.IncidentUtc;Minutes=1441}}) 'Incident window size bounded'
Assert (Throws {New-S1QueryPreset $incident @{IncidentUtc=[DateTimeOffset]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ');Minutes=15}}) 'Future-ending incident window rejected instead of silently clipped'
$iis=New-S1QueryPreset ($catalog|Where-Object Id -eq 'iis-children') @{} Events
Assert ($iis.Expression.Contains('src.process.name = "w3wp.exe"') -and $iis.Expression.Contains('event.type = "Process Creation"')) 'IIS query identifies creator, not an unrelated process parent field'
$failed=New-S1QueryPreset ($catalog|Where-Object Id -eq 'failed-logins') @{} Events
Assert ($failed.Expression.Contains('event.login.loginIsSuccessful = false')) 'Failed-login query requires an explicit failure boolean'
$temp=New-S1QueryPreset ($catalog|Where-Object Id -eq 'temp-execution') @{} Events
Assert ($temp.Expression.Contains('"\\Temp\\"')) 'Windows path fragments have query-language backslash escaping'

# UI integration: no console connection/HTTP just to browse; back keys return.
$creation=ConvertTo-S1EventRow ([pscustomobject]@{timestamp=1700000000000000000L;values=[pscustomobject]@{'src.process.name'='w3wp.exe';'src.process.cmdline'='worker';'tgt.process.name'='powershell.exe';'tgt.process.cmdline'='powershell.exe -File example.ps1'}})
Assert ($creation.Process -eq 'w3wp.exe' -and $creation.TargetProcess -eq 'powershell.exe' -and $creation.TargetCommandLine.Contains('example.ps1')) 'Event summary preserves both creator and launched process/command line'
$originalMenu=${function:Show-PcMenu};$originalRead=${function:Read-Host};$originalWait=${function:Wait-S1MenuReturn};$originalConnect=${function:Connect-S1Console};$originalStart=${function:Start-S1EventSearch}
$script:menuCalls=0;$script:connected=0;$script:runPreset=$null;$script:answers=[Collections.Generic.Queue[string]]::new()
function Connect-S1Console {$script:connected++;[pscustomobject]@{Connected=$true;Token=$null;EventToken=$null}}
function Show-PcMenu {param($Title,$Items,$State,$HeaderLines,[switch]$Filterable);$script:menuCalls++;if($script:menuCalls -le 2){[pscustomobject]@{Action='Select';Item=$Items[0]}}else{[pscustomobject]@{Action='Back'}}}
function Read-Host {param($Prompt);if(-not $script:answers.Count){throw 'UI fixture exhausted'};$script:answers.Dequeue()}
function Wait-S1MenuReturn {}
try{
 $session=$null;$script:answers.Enqueue('B');Start-S1QueryLibrary ([ref]$session)
 Assert ($null -eq $session -and $script:connected -eq 0) 'Offline category/snippet browsing makes no connection'
 function Set-Clipboard {param($Value);$script:copied=$Value}
 $script:answers.Enqueue('V');$script:answers.Enqueue('C');$script:answers.Enqueue('B')
 Show-S1QuerySnippet $catalog[0] ([ref]$session)
 Assert ($script:copied -eq $catalog[0].Filter -and $script:connected -eq 0) 'Offline clipboard action copies Events expression without connection or query submission'
 $script:answers.Enqueue('R');$script:answers.Enqueue('B')
 function Start-S1EventSearch {param($Session,$Preset);$script:runPreset=$Preset}
 Show-S1QuerySnippet $catalog[0] ([ref]$session)
 Assert ($session.Connected -and $script:connected -eq 1 -and $script:runPreset.Id -eq 'activity') 'Library Run connects only when needed and shares main-menu session'
 # Preset execution reuses the real plan/window/row prompts; no duplicate implementation.
 $script:answers.Enqueue('2');$script:answers.Enqueue('20')
 $plan=Read-S1EventPlan $devices $script:runPreset
 Assert ($plan.Mode -eq 'PQ' -and $plan.Limit -eq 20 -and $plan.Preset.Id -eq 'activity' -and ($plan.EndMs-$plan.StartMs) -eq 3600000) 'Preset reuses time/limit builder and records preset metadata'
 $script:answers.Enqueue('30');$incidentPlan=Read-S1EventPlan $devices $around
 Assert ($incidentPlan.StartMs -eq $around.Start.ToUnixTimeMilliseconds().ToString() -and $incidentPlan.EndMs -eq $around.End.ToUnixTimeMilliseconds().ToString()) 'Incident preset retains exact anchored window and only prompts for row limit'
 # Exercise real Start-S1EventSearch: declined confirmation must never launch a query.
 Set-Item Function:Start-S1EventSearch $originalStart
 function Select-S1EventDevices {param($Session);return ,$devices}
 function Invoke-S1EventSearch {throw 'Must not run before confirmation'}
 function Show-S1EventResults {throw 'Must not browse an unsubmitted query'}
 $session|Add-Member EventToken (ConvertTo-SecureString 'fixture-secret' -AsPlainText -Force) -Force
 $script:answers.Enqueue('2');$script:answers.Enqueue('20');$script:answers.Enqueue('N')
 Start-S1EventSearch $session $script:runPreset
 Assert ($script:answers.Count -eq 0) 'Preset Run still previews scope and requires affirmative confirmation before API search'
 $session.EventToken.Dispose()
}finally{
 Set-Item Function:Show-PcMenu $originalMenu;Set-Item Function:Read-Host $originalRead;Set-Item Function:Wait-S1MenuReturn $originalWait;Set-Item Function:Connect-S1Console $originalConnect;Set-Item Function:Start-S1EventSearch $originalStart
}
Write-Output 'SentinelOne query library tests passed; all data synthetic, no customer console queried.'
