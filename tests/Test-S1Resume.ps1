#requires -Version 7.4
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../s1/S1-Toolkit.ps1') -NoMenu
function Assert($Value,$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Output ('PASS: '+$Message)}
function Throws([scriptblock]$Action){try{& $Action|Out-Null;$false}catch{$true}}
$end=[DateTimeOffset]::UtcNow.AddMinutes(-1);$devices=@([pscustomobject]@{computerName='Fixture';uuid='fixture-uuid';accountId='123'})
$script:plan=New-S1BulkPlan $devices $end.AddHours(-4) $end 'event.category = "dns"' AllData 1000
$script:stamp=[long]($end.AddHours(-1).ToUnixTimeMilliseconds()*1000000L)
$session=New-S1Session 'https://console.example.test' (ConvertTo-SecureString 'fixture-secret' -AsPlainText -Force)
$session.EventToken=ConvertTo-SecureString 'fixture-event-secret' -AsPlainText -Force
$script:pages=[Collections.Generic.Queue[object]]::new();$script:calls=[Collections.Generic.List[object]]::new()
function Row([string]$Cursor,[long]$Offset){[pscustomobject]@{cursor=$Cursor;timestamp=($script:stamp+$Offset);values=[pscustomobject]@{'agent.uuid'='fixture-uuid';password='never-export';message='fixture-event-secret'}}}
function Page($Rows){[pscustomobject]@{Complete=$true;Cleanup='Deleted';Error='';Result=[pscustomobject]@{data=[pscustomobject]@{matches=@($Rows);estimatedMatchCount=3};resolvedTimeRange=[pscustomobject]@{start=([decimal]$script:plan.StartMs*1000000);end=([decimal]$script:plan.EndMs*1000000)}}}}
function Read-S1QueryPage {param($Session,$Body,$Watch,$BudgetSeconds);$script:calls.Add($Body);if(-not $script:pages.Count){throw 'Fixture queue empty'};$next=$script:pages.Dequeue();if($next -is [string]){throw $next};$next}
function Wait-S1EventPoll {}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('s1-resume-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($temp)
function Source([string]$Name){$script:pages.Enqueue((Page @((Row ($Name+'3') 3),(Row ($Name+'2') 2))));$script:pages.Enqueue('Fixture HTTP 429');Export-S1RawEvents $session $script:plan (Join-Path $temp ($Name+'.json'))}
try{
 $first=Source 'collection';$original=[IO.File]::ReadAllBytes($first.Path);$originalMeta=Get-S1FileDigest $first.Manifest
 $m=Read-S1LocalManifest $first.Manifest
 Assert ($first.State -eq 'PARTIAL' -and $first.ResumeAvailable -and $m.SchemaVersion -eq 2 -and $m.Resume.Cursor -eq 'collection2' -and $m.Resume.DataSha256 -eq (Get-S1FileDigest $first.Path)) 'New incomplete exports save a file checksum and committed cursor/count checkpoint'
 $ctx=Read-S1ResumeContext $first.Manifest
 Assert ($ctx.TotalEvents -eq 2 -and $ctx.PartNumber -eq 2 -and $ctx.Cursor -eq 'collection2' -and $ctx.Path.EndsWith('collection.part002.json') -and $ctx.Plan.Query -ceq $plan.Query -and $ctx.Plan.StartMs -ceq $plan.StartMs -and $ctx.PreviousCursors.Count -eq 2) 'Manifest validation reconstructs exact query/time/scope and selects the next numbered part'
 $script:calls.Clear();$next=Page @((Row 'collection1' 1));$next.Result.resolvedTimeRange.end=[decimal]$stamp+3
 $script:pages.Enqueue($next);$script:pages.Enqueue((Page @()))
 $second=Export-S1RawEvents $session $ctx.Plan $ctx.Path -ResumeContext $ctx
 $m2=Read-S1LocalManifest $second.Manifest
 Assert ($second.Complete -and $second.Events -eq 1 -and $second.CollectionEvents -eq 3 -and $m2.Parts.Count -eq 2 -and $script:calls[0].log.cursor -eq 'collection2' -and $script:calls[0].log.exclusive) 'Resume launches from the event cursor with exclusive paging and reaches collection exhaustion across both parts'
 Assert ((Get-S1FileDigest $first.Manifest) -eq $originalMeta -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($first.Path)) -ceq [Convert]::ToBase64String($original)) 'Resume leaves original data and manifest bytes untouched'
 Assert (([IO.File]::ReadAllText($second.Path)) -notmatch 'fixture-event-secret|never-export' -and @([IO.File]::ReadAllText($second.Path)|ConvertFrom-Json).Count -eq 1) 'Resumed parts retain native JSON structure and credential/secret filtering'
 Assert (Throws {Read-S1ResumeContext $second.Manifest}) 'Cursor-exhausted collections cannot be resumed even if another completeness flag is uncertain'
 Assert (Throws {Read-S1ResumeContext $first.Manifest}) 'Selecting an older manifest refuses an existing next part instead of overwriting or branching silently'

 # Stop after the last nonempty page, then resume solely to establish exhaustion.
 $lastPagePath=Join-Path $temp 'last-data-page.json';$savedPause=${function:Wait-S1EventPoll}
 function Wait-S1EventPoll {throw [OperationCanceledException]::new('Fixture stop after final data page')}
 try{$script:pages.Enqueue((Page @((Row 'last3' 3),(Row 'last2' 2),(Row 'last1' 1))));Assert (Throws {Export-S1RawEvents $session $plan $lastPagePath}) 'Final-data-page cancellation leaves three committed events for an exhaustion-only resume'}
 finally{Set-Item Function:Wait-S1EventPoll $savedPause}
 $lastCtx=Read-S1ResumeContext ($lastPagePath+'.manifest.json');$emptyFinal=Page @();$emptyFinal.Result.data.estimatedMatchCount=0;$script:pages.Enqueue($emptyFinal)
 $exhausted=Export-S1RawEvents $session $lastCtx.Plan $lastCtx.Path -ResumeContext $lastCtx
 $exhaustedManifest=Read-S1LocalManifest $exhausted.Manifest
 Assert ($exhausted.Events -eq 0 -and $exhausted.CollectionEvents -eq 3 -and $exhausted.Complete -and $exhaustedManifest.CursorExhausted -and $exhaustedManifest.JsonClosed -and $exhausted.Warnings.Count -eq 0) 'Empty final resume completes a verified three-event collection without a false zero-results warning'

 $retry=Source 'retry';$retryCtx=Read-S1ResumeContext $retry.Manifest
 $script:pages.Enqueue('Fixture HTTP 400 expired cursor')
 $failed=Export-S1RawEvents $session $retryCtx.Plan $retryCtx.Path -ResumeContext $retryCtx
 Assert (-not $failed.Complete -and $failed.Events -eq 0 -and $failed.ResumeAvailable -and $failed.Error -match 'expired cursor') 'Cursor rejection preserves a closed empty new part and never broadens or restarts the query'
 $thirdCtx=Read-S1ResumeContext $failed.Manifest
 Assert ($thirdCtx.PartNumber -eq 3 -and $thirdCtx.TotalEvents -eq 2 -and $thirdCtx.Cursor -eq 'retry2') 'A zero-record failed part retains the previous committed continuation point'
 $script:pages.Enqueue((Page @((Row 'retry1' 1))));$script:pages.Enqueue((Page @()))
 $third=Export-S1RawEvents $session $thirdCtx.Plan $thirdCtx.Path -ResumeContext $thirdCtx
 Assert ($third.Complete -and $third.CollectionEvents -eq 3 -and (Read-S1LocalManifest $third.Manifest).Parts.Count -eq 3) 'Repeated resumes maintain one collection manifest spanning all prior parts'

 $tamper=Source 'tamper';$bytes=[IO.File]::ReadAllBytes($tamper.Path)
 [IO.File]::AppendAllText($tamper.Path,' ')
 Assert (Throws {Read-S1ResumeContext $tamper.Manifest}) 'Even structurally valid data changes fail the saved checksum check'
 [IO.File]::WriteAllBytes($tamper.Path,$bytes)
 $stale=Read-S1ResumeContext $tamper.Manifest;$before=$script:calls.Count
 [IO.File]::AppendAllText($tamper.Manifest,' ')
 Assert ((Throws {Export-S1RawEvents $session $stale.Plan $stale.Path -ResumeContext $stale}) -and $script:calls.Count -eq $before -and -not [IO.File]::Exists($stale.Path)) 'Files changed after validation stop before reserving output or submitting any query'
 $bad=Read-S1LocalManifest $tamper.Manifest;$bad.Query.Query='true'
 [IO.File]::WriteAllText($tamper.Manifest,($bad|ConvertTo-Json -Depth 40))
 Assert (Throws {Read-S1ResumeContext $tamper.Manifest}) 'A changed query cannot discard the stored device restriction'

 $legacy=Source 'legacy';$lm=Read-S1LocalManifest $legacy.Manifest
 foreach($name in @('Resume','Parts','CollectionId','PartNumber','RootDataFile')){$lm.PSObject.Properties.Remove($name)};$lm.SchemaVersion=1
 [IO.File]::WriteAllText($legacy.Manifest,($lm|ConvertTo-Json -Depth 40))
 Assert (Throws {Read-S1ResumeContext $legacy.Manifest}) 'Legacy exports require explicit acceptance of missing baseline integrity'
 $lc=Read-S1ResumeContext $legacy.Manifest -AllowLegacy
 $script:pages.Enqueue((Page @((Row 'legacy1' 1))));$script:pages.Enqueue((Page @()))
 $legacyNext=Export-S1RawEvents $session $lc.Plan $lc.Path -ResumeContext $lc
 Assert ($lc.Legacy -and $legacyNext.Events -eq 1 -and -not $legacyNext.Complete -and ($legacyNext.Warnings -join ' ') -match 'Legacy source') 'Legacy continuation works without silently claiming earlier contents were unchanged'

 $overlap=Source 'overlap';$oc=Read-S1ResumeContext $overlap.Manifest
 $script:pages.Enqueue((Page @((Row 'overlap2' 2))))
 $dup=Export-S1RawEvents $session $oc.Plan $oc.Path -ResumeContext $oc
 Assert (-not $dup.Complete -and $dup.Events -eq 0 -and $dup.Error -match 'Repeated event cursor') 'Resume checks the prior tail and rejects boundary overlap before writing data'
 $broken=Read-S1LocalManifest $dup.Manifest;$broken.Parts[0].DataFile='../other.json'
 [IO.File]::WriteAllText($dup.Manifest,($broken|ConvertTo-Json -Depth 40))
 Assert (Throws {Read-S1ResumeContext $dup.Manifest}) 'Manifest part references cannot escape the collection directory'

 $cancelSource=Source 'cancel-resume';$cancelCtx=Read-S1ResumeContext $cancelSource.Manifest
 $pause=${function:Wait-S1EventPoll};function Wait-S1EventPoll {throw [OperationCanceledException]::new('Fixture resumed cancellation')}
 try{$script:pages.Enqueue((Page @((Row 'cancel-resume1' 1))));Assert (Throws {Export-S1RawEvents $session $cancelCtx.Plan $cancelCtx.Path -ResumeContext $cancelCtx}) 'Cancellation during a resumed part propagates after checkpointing'}finally{Set-Item Function:Wait-S1EventPoll $pause}
 $cancelMeta=Read-S1LocalManifest ($cancelCtx.Path+'.manifest.json');$cancelAgain=Read-S1ResumeContext ($cancelCtx.Path+'.manifest.json')
 Assert ($cancelMeta.State -eq 'CANCELLED' -and $cancelMeta.ExportedEvents -eq 1 -and $cancelMeta.Resume.TotalEvents -eq 3 -and $cancelAgain.Cursor -eq 'cancel-resume1' -and $cancelAgain.PartNumber -eq 3) 'Cancelled resumed parts retain their own last cursor and cumulative count for the next attempt'
 $missing=Source 'missing';[IO.File]::Delete($missing.Path)
 Assert (Throws {Read-S1ResumeContext $missing.Manifest}) 'Missing source data blocks resume before API access'
 $scope=Source 'scope';$scopeCtx=Read-S1ResumeContext $scope.Manifest;$other=New-S1Session 'https://other.example.test' (ConvertTo-SecureString 'fixture-secret' -AsPlainText -Force);$other.EventToken=ConvertTo-SecureString 'fixture-event-secret' -AsPlainText -Force
 try{$before=$script:calls.Count;Assert ((Throws {Export-S1RawEvents $other $scopeCtx.Plan $scopeCtx.Path -ResumeContext $scopeCtx}) -and $script:calls.Count -eq $before) 'A different connected console cannot use the saved cursor or submit a query'}finally{Disconnect-S1Session $other}
 $incomplete=Source 'unfinished';[IO.File]::WriteAllText($incomplete.Path,'[{"cursor":"x"},]')
 Assert (Throws {Read-S1ResumeContext $incomplete.Manifest}) 'Strict streamed validation rejects trailing-comma or incomplete event files'
 $ui=Source 'ui';$savedHost=${function:Read-Host};$script:answers=[Collections.Generic.Queue[string]]::new();$script:answers.Enqueue($ui.Manifest);$script:answers.Enqueue('N')
 function Read-Host {param($Prompt);if(-not $script:answers.Count){throw 'Unexpected UI prompt'};$script:answers.Dequeue()}
 try{$before=$script:calls.Count;$returned=Start-S1ResumeExport $session;Assert ([object]::ReferenceEquals($returned,$session) -and $script:calls.Count -eq $before -and -not [IO.File]::Exists((Join-Path $temp 'ui.part002.json')) -and $script:answers.Count -eq 0) 'Declined resume keeps the connected session and creates no files/jobs'}
 finally{if($savedHost){Set-Item Function:Read-Host $savedHost}else{Remove-Item Function:Read-Host}}
}finally{Disconnect-S1Session $session;Remove-Item $temp -Recurse -Force}
Write-Output 'S1 resume tests passed; all data synthetic, no customer API requests.'
