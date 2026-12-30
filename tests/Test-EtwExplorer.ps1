$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Etw-LiveExplorer.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function Reject($Action,[string]$Message){$failed=$false;try{& $Action}catch{$failed=$true};Assert $failed $Message}
function Feed($Report,$Value,$Target=$null){Add-PcEtwNativeRecord $Report (ConvertTo-Json -InputObject $Value -Depth 12 -Compress) $Target}
function Begin($Mode){$report=New-PcEtwReport $Mode;Feed $report ([pscustomobject]@{Type='Header';Schema=1;Version='0.1.1';Mode=$Mode});$report}
$report=Begin Providers
Feed $report ([pscustomobject]@{Type='Provider';Guid='{11111111-2222-3333-4444-555555555555}';Name='Synthetic Provider';SchemaSource=0})
Assert ($report.Results.Count -eq 1 -and $report.Results[0].Name -eq 'Synthetic Provider') 'Provider names, GUIDs and raw schema source are retained'
$schema=Begin Schema;Feed $schema ([pscustomobject]@{Type='Metadata';Status='NoRegisteredManifestEvents';Code=1168});Feed $schema ([pscustomobject]@{Type='End'})
Assert ($schema.Results[0].Status -eq 'NoRegisteredManifestEvents' -and $schema.Coverage.Count -eq 0) 'No registered manifest events is distinct from a failed metadata API'
$missing=Begin Schema;Feed $missing ([pscustomobject]@{Type='Coverage';Source='TDH';Status='UNKNOWN';Code=5})
Assert ($missing.Coverage[0].Detail -match '5' -and -not $missing.Summary) 'Access denied/unavailable metadata remains an incomplete query'
$schemaColumns=Begin Schema;Feed $schemaColumns ([pscustomobject]@{Type='SchemaEvent';Id=12;MetadataStatus='Available';Fields=@([pscustomobject]@{Name='FileObject';InputType=21})});Feed $schemaColumns ([pscustomobject]@{Type='Keyword';Name='File';Value='0x20';Description='Native keyword'})
Assert ((($schemaColumns.Results[0].PSObject.Properties.Name) -join ',') -ceq (($schemaColumns.Results[1].PSObject.Properties.Name) -join ',')) 'Mixed schema/event/keyword CSV rows use a stable union of columns'
Assert ($schemaColumns.Results[1].Value -eq '0x20' -and $schemaColumns.Results[0].FieldsJson -match 'FileObject') 'Keyword values and payload-schema metadata survive shared JSON/CSV export preparation'
$partial=Begin Schema;Feed $partial ([pscustomobject]@{Type='SchemaEvent';Id=12;MetadataStatus='Unavailable';MetadataCode=50})
Assert ($partial.Coverage.Count -eq 1 -and $partial.Results[0].Id -eq 12) 'Event metadata failure preserves native event identity'
$sessionReport=Begin Sessions;Feed $sessionReport ([pscustomobject]@{Type='Session';Name='Protected third-party session';EnableFlags='0x0';ProviderVisibility='Unavailable'})
Feed $sessionReport ([pscustomobject]@{Type='Session';Name='Another session';EnableFlags='0x0';ProviderVisibility='Unavailable'})
Assert ($sessionReport.Coverage.Count -eq 1 -and $sessionReport.Results.Count -eq 2) 'Session inspection retains observable data with explicit visibility gaps'
$target=[pscustomobject]@{ProcessId=123;CreationFileTime='133000000000000000';Name='Fixture'}
$started=[pscustomobject]@{Type='Started';SessionName='d0xd-etw-{11111111-2222-3333-4444-555555555555}';TargetPid=123;CreationFileTime=$target.CreationFileTime;GuardianPid=789;Preset='file';DurationSeconds=15}
$event=[pscustomobject]@{Type='Event';Pid=123;CreationFileTime=$target.CreationFileTime;TimeFileTime='133000000010000000';Timestamp='2022-01-01T00:00:01Z';Provider='{90cbdc39-4a3e-11d1-84f4-0000f80464e3}';EventId=0;Opcode=67;Operation='Read / End';Path='C:\Fixture\a';Correlation='Matched operation';Duration100ns=1200;RequestedBytes=64;NativeStatus='0x0';NativeExtraInfo='0x40';UnknownFieldMetadata='Opaque [value withheld, type 14]';DecodedFields=[pscustomobject]@{irp='0x12'}}
$report=Begin Capture;Feed $report $started $target;Feed $report $event $target
Assert ($report.Results[0].Duration100ns -eq 1200 -and $report.Results[0].RequestedBytes -eq 64 -and $report.Results[0].UnknownFieldMetadata -match 'withheld') 'Actual native correlation, requested bytes, status and unknown field metadata are retained'
$unknown=$event | Select-Object *;$unknown.Correlation='Start or standalone; completion not observed';$unknown.Duration100ns=$null;$unknown.NativeStatus=$null;Feed $report $unknown $target
Assert ($null -eq $report.Results[1].Duration100ns -and $null -eq $report.Results[1].NativeStatus) 'Incomplete operations never invent duration or native result'
$wrong=$event | Select-Object *;$wrong.CreationFileTime='133000000000000001';Reject {Feed $report $wrong $target} 'PID reuse with a different process creation epoch is rejected'
$wrong=$event | Select-Object *;$wrong.Pid=124;Reject {Feed $report $wrong $target} 'Another PID is never included in the target history'
$wrong=$event | Select-Object *;$wrong.TimeFileTime='132999999999999999';Reject {Feed $report $wrong $target} 'Events before the selected process lifetime are rejected'
$end=[pscustomobject]@{Type='End';SessionName=$started.SessionName;SessionStopped=$true;StopCode=0;ProcessTraceCode=0;EventsLost=3;BuffersLost=1;QueueLost=2;PausedDiscarded=1;UnresolvedPaths=4;MetadataUnavailable=1;AttributionUnavailable=2;UnmatchedEnds=5;PendingOperations=1;CorrelationEvictions=1;EventLimitReached=$false;StopReason='DurationElapsed';EventsSeen=5000;EmittedEvents=2500;RateLimitedEvents=2500}
Feed $report $end $target
Assert ($report.Coverage.Count -ge 8 -and $report.Summary.SessionStopped -and -not $report.Complete) 'Dropped events, unresolved paths, attribution gaps and incomplete correlations remain visible despite successful cleanup'
Reject {Feed $report $event $target} 'Data after terminal cleanup is rejected'
$bad=Begin Capture;Feed $bad $started $target;$other=$end | Select-Object *;$other.SessionName='SomeoneElse';Reject {Feed $bad $other $target} 'Cleanup records cannot certify another session'
$bounded=Begin Capture;Feed $bounded $started $target;for($i=0;$i -lt 3002;$i++){Feed $bounded $event $target}
Assert ($bounded.Results.Count -eq 1000 -and $bounded.HistoryPruned -eq 2002 -and $bounded.RetentionSizes.Count -eq 1000) 'Live export history is bounded and counts discarded rows'
Assert ($bounded.CaptureState -eq 'Capturing' -and -not $bounded.Summary -and (Get-PcEtwCaptureStateText $bounded) -like 'CAPTURING*') 'More than 2,000 observed rows prune history without ending the capture'
Assert ((Get-PcEtwCaptureStateText $report) -like 'CAPTURE ENDED*duration limit*') 'Finished report is explicitly labeled with its stop reason'
$bounded.CaptureState='Paused';Assert ((Get-PcEtwCaptureStateText $bounded) -like 'CAPTURE PAUSED*') 'Paused history is distinct from running and ended captures'
Assert ((ConvertTo-PcEtwArguments process $target 3) -eq '--capture process 123 133000000000000000 3 -') 'Capture arguments are fixed switches plus validated numeric identity'
Reject {ConvertTo-PcEtwArguments registry $target 3} 'Registry/DNS and arbitrary providers are not enabled before core validation'
Assert ((ConvertTo-PcEtwArguments process $target 600) -like '* 600 -') 'Maximum selectable duration accepts ten minutes'
Reject {ConvertTo-PcEtwArguments process $target 601} 'Duration bounds are enforced before any trace starts'
Reject {ConvertTo-PcEtwArguments file $target 3 '\\server\share'} 'Directory filters cannot trigger network path resolution'
$native=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/etw/EtwExplorer.cpp'))
Assert ($native.Contains('if(!owner.owned)return false') -and $native.Contains('check.name()!=owner.name') -and $native.Contains('!same(check.get()->Wnode.Guid,owner.guid)')) 'Native cleanup checks ownership, exact name and GUID before stopping a session'
Assert ($native.Contains('GetProcessId(parent)!=parentId') -and $native.Contains('created(parent)!=parentTime') -and $native.Contains('WaitForSingleObject(parent,50)')) 'Independent guardian pins consumer identity and cleans after consumer death'
Assert (-not $native.Contains('KERNEL_LOGGER_NAME') -and -not $native.Contains('EVENT_TRACE_CONTROL_UPDATE') -and -not $native.Contains('EnableTraceEx2')) 'No global kernel logger fallback, existing-session mutation or arbitrary provider enabling'
Assert ($native.Contains('withinEpoch') -and $native.Contains('threadEpoch') -and $native.Contains('value withheld')) 'Process/thread lifetime checks and payload allowlisting are explicit'
Write-Host 'ETW synthetic tests passed; actual kernel tracing is validated separately on Windows.'
