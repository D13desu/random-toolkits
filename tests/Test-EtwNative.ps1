[CmdletBinding()]
param([string]$HelperPath,[string]$FixturePath)
$ErrorActionPreference='Stop'
if(-not $HelperPath -or -not $FixturePath){Write-Host 'SKIP: ETW real owned-session integration runs only in the dedicated native CI job.';return}
. (Join-Path $PSScriptRoot '../win/modules/Etw-LiveExplorer.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
$HelperPath=(Resolve-Path $HelperPath).Path;$FixturePath=(Resolve-Path $FixturePath).Path
$self=& $HelperPath --self-test | ConvertFrom-Json;Assert ($LASTEXITCODE -eq 0 -and $self.SelfTest) 'Native correlation/epoch/unowned-cleanup model self-test passes'
$helper=[pscustomobject]@{Path=$HelperPath;Sha256=(Get-FileHash $HelperPath).Hash}
$inventory=Invoke-PcEtwHelper $helper '--providers' Providers
Assert ($inventory.Header -and $inventory.Summary -and $inventory.Results.Count -gt 0) 'Real Windows TDH provider enumeration works without starting a tracing session'
$schema=Invoke-PcEtwHelper $helper '--schema {22fb2cd6-0e7b-422b-a0c7-2fad1fd0e716}' Schema
Assert ($schema.Header -and ($schema.Summary -or $schema.Coverage.Count -gt 0)) 'Registered schema results or explicit unavailable metadata are returned'
$before=Invoke-PcEtwHelper $helper '--sessions' Sessions
$root=Join-Path ([IO.Path]::GetTempPath()) ('etw-test-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($root)
$fixture=$null
try{
 $start=[Diagnostics.ProcessStartInfo]::new();$start.FileName=$FixturePath;$start.Arguments='"'+$root+'"';$start.UseShellExecute=$false;$fixture=[Diagnostics.Process]::Start($start);$target=Get-PcEtwTarget $fixture.Id
 $arguments=ConvertTo-PcEtwArguments file $target 3
 $capture=Invoke-PcEtwHelper $helper $arguments Capture $target 3
 if(-not $capture.Started){throw ('Real ETW capture could not start: '+($capture.Coverage | ConvertTo-Json -Compress))}
 Assert ($capture.Summary.SessionStopped) 'Real unique system-logger session is confirmed stopped by its owning guardian'
 Assert ($capture.Results.Count -gt 0) 'Real process/file events are consumed from the fixture process'
 Assert (@($capture.Results | Where-Object {$_.Operation -like '*Create*' -and $_.Path -like '*etw-fixture*'}).Count -gt 0) 'TDH file-create paths are decoded from the owned synthetic workload'
 Assert (@($capture.Results | Where-Object {$_.Opcode -in @(67,68) -and $_.RequestedBytes -eq 64}).Count -gt 0) 'Real file read/write requests preserve native requested-byte counts'
 Assert (@($capture.Results | Where-Object {$_.Correlation -eq 'Matched operation' -and $null -ne $_.Duration100ns}).Count -gt 0) 'Real IRP start/end events correlate without synthesizing durations'
 Assert (@($capture.Results | Where-Object {$_.Pid -ne $target.ProcessId -or $_.CreationFileTime -ne $target.CreationFileTime}).Count -eq 0) 'Real emitted events retain only the selected process identity'
 $after=Invoke-PcEtwHelper $helper '--sessions' Sessions
 Assert (@($after.Results | Where-Object Name -eq $capture.Started.SessionName).Count -eq 0) 'Owned session is absent after capture; existing session inventory was query-only'
 # Keep another owned capture running while terminating a separate consumer.
 $otherStart=[Diagnostics.ProcessStartInfo]::new();$otherStart.FileName=$HelperPath;$otherStart.Arguments=(ConvertTo-PcEtwArguments process $target 10);$otherStart.UseShellExecute=$false;$otherStart.RedirectStandardOutput=$true;$otherStart.RedirectStandardInput=$true
 $otherConsumer=[Diagnostics.Process]::Start($otherStart);$otherName=$null
 for($i=0;$i -lt 5;$i++){$line=$otherConsumer.StandardOutput.ReadLine();if(-not $line){break};$record=$line|ConvertFrom-Json;if($record.Type -eq 'Started'){$otherName=$record.SessionName;break}}
 Assert ([bool]$otherName) 'Independent concurrent process session started without taking over existing tracing'
 # A second simultaneous capture has a different owner; killing it must not stop the first.
 $runner=[Diagnostics.ProcessStartInfo]::new();$runner.FileName=$HelperPath;$runner.Arguments=$arguments;$runner.UseShellExecute=$false;$runner.RedirectStandardOutput=$true;$runner.RedirectStandardInput=$true
 $consumer=[Diagnostics.Process]::Start($runner);$owned=$null
 try{for($i=0;$i -lt 5;$i++){$line=$consumer.StandardOutput.ReadLine();if(-not $line){break};$record=$line|ConvertFrom-Json;if($record.Type -eq 'Started'){$owned=$record.SessionName;break}}
  Assert ([bool]$owned) 'Concurrent-session cleanup fixture received an owned session handshake'
  Assert ($owned -ne $otherName) 'Simultaneous kernel captures have different session identities'
  $consumer.Kill();$null=$consumer.WaitForExit(2000);$cleanupWatch=[Diagnostics.Stopwatch]::StartNew()
  do{Start-Sleep -Milliseconds 250;$remaining=Invoke-PcEtwHelper $helper '--sessions' Sessions}while(@($remaining.Results | Where-Object Name -eq $owned).Count -gt 0 -and $cleanupWatch.Elapsed.TotalSeconds -lt 5)
  Assert (@($remaining.Results | Where-Object Name -eq $owned).Count -eq 0) 'Guardian stops its session after forced consumer termination'
  Assert (@($remaining.Results | Where-Object Name -eq $otherName).Count -eq 1) 'Stopping one owned capture leaves the concurrent session running'
 }finally{if(-not $consumer.HasExited){$consumer.Kill()};$consumer.Dispose()}
 # Busy capture must remain live past the old 2,000-event stop, with incremental frames before EOF.
 $busyStart=[Diagnostics.ProcessStartInfo]::new();$busyStart.FileName=$FixturePath;$busyStart.Arguments='"'+$root+'" --busy';$busyStart.UseShellExecute=$false
 $busy=[Diagnostics.Process]::Start($busyStart)
 $originalFrame=${function:Write-PcEtwLiveFrame};$script:LiveBeforeExit=$false;$script:LiveWithEvents=$false
 function Test-PcMenuKeyboard {$false}
 function Write-PcEtwLiveFrame($Report,$Paused){
  $current=[Diagnostics.Process]::GetProcessById($Report.NativeProcessId)
  try{if(-not $current.HasExited -and -not $Report.Summary){$script:LiveBeforeExit=$true;if($Report.Results.Count -gt 0){$script:LiveWithEvents=$true}}}finally{$current.Dispose()}
 }
 try{
  $busyTarget=Get-PcEtwTarget $busy.Id;$busyArgs=ConvertTo-PcEtwArguments file $busyTarget 8;$timer=[Diagnostics.Stopwatch]::StartNew()
  $rolling=Invoke-PcEtwHelper $helper $busyArgs Capture $busyTarget 8 -Interactive
  Assert ($script:LiveBeforeExit -and $script:LiveWithEvents) 'Real live frames and events arrive before native process exit on this PowerShell version'
  Assert ($rolling.Summary.SessionStopped -and $rolling.Summary.StopReason -eq 'DurationElapsed' -and $timer.Elapsed.TotalSeconds -ge 7) 'Busy tracing runs for its selected duration and confirms owned-session cleanup'
  Assert ($rolling.Summary.EventsSeen -gt 2000) 'High-volume target activity passes the old native event-count boundary without stopping'
  Assert ($rolling.Summary.RateLimitedEvents -gt 0 -and $rolling.Results.Count -le 1000 -and $rolling.BytesRetained -le 8MB) 'Rate limiting and rolling history bound resource use without ending the session'
 }finally{Set-Item Function:Write-PcEtwLiveFrame $originalFrame;if(-not $busy.HasExited){$busy.Kill()};$busy.Dispose()}
}finally{if($otherConsumer){if(-not $otherConsumer.HasExited){try{$otherConsumer.StandardInput.Write('S');$otherConsumer.StandardInput.Flush()}catch{};if(-not $otherConsumer.WaitForExit(5000)){$otherConsumer.Kill()}};$otherConsumer.Dispose()};if($fixture){if(-not $fixture.HasExited){$fixture.Kill()};$fixture.Dispose()};Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Host 'Real Windows ETW smoke tests used only a generated workload and dedicated tool sessions. Synthetic tests cover failure paths; arbitrary Windows/provider versions remain unvalidated.'
