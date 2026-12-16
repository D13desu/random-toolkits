$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Pktmon.ps1')
function Assert($Value,$Message){if(-not $Value){throw $Message};Write-Output "PASS: $Message"}
$invalid=@('host.example','127.1','0127.0.0.1','1.2.3.4/33','::1/129','-i 10.0.0.1','1.2.3.4;whoami')
foreach($ip in $invalid){$bad=$false;try{$null=New-PcPktmonFilter -Address $ip}catch{$bad=$true};Assert $bad ('Reject invalid filter address '+$ip)}
$f=New-PcPktmonFilter -Address '192.0.2.0/24' -Port '445' -Protocol TCP
Assert ($f.Name -match '^d0xd_[a-f0-9]{12}$' -and ($f.Arguments -join '|') -match '\|-i\|192.0.2.0/24\|-p\|445\|-t\|TCP$') 'One named filter combines address, port and protocol without a shell'
Assert ((New-PcPktmonFilter -Address '2001:db8::/32' -Protocol UDP).Address -eq '2001:db8::/32') 'IPv6 CIDR supported'
foreach($case in @(@{Port='0';Protocol='TCP'},@{Port='65536';Protocol='TCP'},@{Port='53';Protocol='ICMP'},@{Port='53;whoami';Protocol='TCP'},@{Address='::1';Protocol='ICMP'},@{Address='127.0.0.1';Protocol='ICMPv6'},@{})){
 $bad=$false;try{$null=New-PcPktmonFilter @case}catch{$bad=$true};Assert $bad 'Reject invalid/empty port and transport combinations'
}
Assert ((ConvertTo-PcPktmonArgument 'C:\path with spaces\') -eq '"C:\path with spaces\\"') 'Native quoting doubles trailing backslash'
foreach($path in @('\\server\share','relative\path','C:\path"bad')){$bad=$false;try{$null=Test-PcPktmonDirectory $path}catch{$bad=$true};Assert $bad 'Capture location must be a local absolute directory'}
foreach($arguments in @(@('filter','remove'),@('filter','remove','all'),@('filter','remove','other-tool'),@('unload'),@('reset'))){$bad=$false;try{$null=Invoke-PcPktmon $arguments}catch{$bad=$true};Assert $bad 'Unguarded filter clear, driver unload and counter reset cannot be invoked'}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('pktmon-test-'+[guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp
$script:Calls=New-Object 'Collections.Generic.List[string]';$script:StatusFile='';$script:Mode='Success';$script:Locked=$false;$script:Unlocked=0
function Enter-PcPktmonLock {if($script:Locked){throw 'Other wrapper owns the lock'};$script:Locked=$true;return [pscustomobject]@{Fixture=$true}}
function Exit-PcPktmonLock($Mutex){$script:Locked=$false;$script:Unlocked++}
# Only this temporary tree is allowed by the cross-platform filesystem fixture.
function Test-PcPktmonDirectory($Path){$full=[IO.Path]::GetFullPath($Path);if(-not $full.StartsWith($temp,[StringComparison]::OrdinalIgnoreCase)){throw 'Outside fixture'};$full}
function Wait-PcPktmonCapture($Seconds){if($script:Mode -eq 'Cancel'){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}}
function Invoke-PcPktmon {
 param($Arguments,$TimeoutSeconds,[switch]$AllowGlobalFilterClear)
 $script:Calls.Add(($Arguments -join '|'));$output='';$code=0
 if($Arguments[-1] -eq 'help'){
  $output=if($Arguments[0] -eq 'start'){'--capture --comp --type --pkt-size --file-name --file-size --log-mode'}elseif($Arguments[0] -eq 'filter'){'pktmon filter remove <name>'}else{'--out'}
  return [pscustomobject]@{ExitCode=0;Output=$output;Arguments=$Arguments}
 }
 switch($Arguments[0]){
  'help'{$output='Native top-level help'}
  'status'{$output='Localized status: '+$script:StatusFile}
  'filter'{if($Arguments[1] -eq 'remove' -and $Arguments.Count -eq 2 -and -not $AllowGlobalFilterClear){throw 'Missing explicit global-clear guard'};if($Arguments[1] -eq 'list'){$output='Existing filter from another tool'}elseif($script:Mode -eq 'FailFilter'){$code=1;$output='Filter failed'}}
  'start'{
   if($script:Mode -eq 'StartFailure'){$code=5;$output='Already running';$script:StatusFile='unrelated.etl'}
   else{$index=[array]::IndexOf($Arguments,'--file-name');$script:StatusFile=$Arguments[$index+1];[IO.File]::WriteAllText($script:StatusFile,'Synthetic ETL fixture')}
  }
  'stop'{if($script:Mode -eq 'StopFailure'){$code=1;$output='Stop failed'}else{$script:StatusFile='';$output='Stopped'}}
  {$_ -in @('etl2pcap','etl2txt')}{
   if($script:Mode -eq 'ConvertFailure'){$code=1;$output='Conversion failed'}else{$index=[array]::IndexOf($Arguments,'--out');[IO.File]::WriteAllText($Arguments[$index+1],'Synthetic conversion fixture')}
  }
 }
 [pscustomobject]@{ExitCode=$code;Output=$output;Arguments=$Arguments}
}
try{
 $cap=Get-PcPktmonCapabilities
 Assert ($script:Calls[0] -eq 'start|help' -and $script:Calls[3] -eq 'filter|remove|help') 'Capability queries use documented trailing help syntax'
 Assert ($cap.Capture -and $cap.Pcap -and $cap.Text -and $cap.NamedRemove) 'Capabilities use documented option/name tokens, not localized descriptions'
 $plan=New-PcPktmonPlan -Directory $temp
 Assert ($plan.Seconds -eq 30 -and $plan.SizeMB -eq 64 -and $plan.PacketSize -eq 128 -and $plan.Components -eq 'nics') 'Capture defaults are bounded with a unique output path'
 Assert (($plan.Arguments -join '|') -match '--log-mode\|circular' -and $plan.File -match 'pktmon_[a-f0-9]{32}\.etl$') 'Capture uses circular ETL with unique filenames'
 $before=$script:Calls.Count;$result=Invoke-PcPktmonCapture $plan
 Assert ($result.Started -and $result.Stopped -and -not $script:Locked) 'Owned capture starts and stops, releasing its lock'
 $commands=@($script:Calls|Select-Object -Skip $before)
 Assert (@($commands|Where-Object {$_ -like 'filter|remove*' -or $_ -like 'filter|add*'}).Count -eq 0) 'Starting capture never changes existing filters'
 Assert ((Test-Path (Join-Path $plan.Directory 'capture.json')) -and (Test-Path $plan.File)) 'Capture data and metadata retained locally'
 $record=Get-Content (Join-Path $plan.Directory 'capture.json') -Raw|ConvertFrom-Json
 Assert ($record.StopConfirmed -and $record.GlobalFilters.Output -match 'another tool') 'Metadata retains filter scope and stop result'
 $script:Mode='StartFailure';$plan=New-PcPktmonPlan -Directory $temp;$before=$script:Calls.Count;$result=Invoke-PcPktmonCapture $plan
 Assert (-not $result.Started -and @($script:Calls|Select-Object -Skip $before|Where-Object {$_ -eq 'stop'}).Count -eq 0) 'Failed start does not stop another native session'
 $script:Mode='Cancel';$plan=New-PcPktmonPlan -Directory $temp;$bad=$false;try{Invoke-PcPktmonCapture $plan}catch [OperationCanceledException]{$bad=$true}
 Assert ($bad -and -not $script:Locked -and $script:StatusFile -eq '') 'Cancel/Ctrl+C attempts to stop only the owned capture and releases the lock'
 $script:Mode='StopFailure';$plan=New-PcPktmonPlan -Directory $temp;$result=Invoke-PcPktmonCapture $plan
 Assert ($result.Started -and -not $result.Stopped) 'Failed stop is never reported as a successful finalized capture'
 $script:Mode='Success';$script:StatusFile='other-native.etl';$before=$script:Calls.Count;$result=Stop-PcOwnedPktmon $plan
 Assert (-not $result.Stopped -and @($script:Calls|Select-Object -Skip $before|Where-Object {$_ -eq 'stop'}).Count -eq 0) 'Ownership mismatch prevents automatic global stop'
 $script:Locked=$true;$before=$script:Calls.Count;$bad=$false;try{Invoke-PcPktmonCapture (New-PcPktmonPlan -Directory $temp)}catch{$bad=$true};$script:Locked=$false
 Assert ($bad -and $script:Calls.Count -eq $before) 'Another wrapper lock blocks changes before native commands run'
 $f=New-PcPktmonFilter -Protocol TCP -Port 445;$before=$script:Calls.Count;$bad=$false;try{Add-PcPktmonFilter $f}catch{$bad=$true}
 Assert ($bad -and $script:Calls.Count -eq $before) 'Filter changes require an explicit operator confirmation'
 $added=Add-PcPktmonFilter $f -Confirmed;Remove-PcPktmonFilter $added.Name -Confirmed
 Assert ($script:Calls[$script:Calls.Count-1] -eq ('filter|remove|'+$f.Name)) 'Filter removal names exactly one wrapper filter'
 $before=$script:Calls.Count;$bad=$false;try{Clear-PcPktmonFilters -ExpectedFilters 'Existing filter from another tool'}catch{$bad=$true}
 Assert ($bad -and $script:Calls.Count -eq $before) 'Global clearing without operator confirmation is blocked'
 $bad=$false;$before=$script:Calls.Count;try{Clear-PcPktmonFilters -ExpectedFilters 'Changed scope' -Confirmed}catch{$bad=$true}
 Assert ($bad -and @($script:Calls|Select-Object -Skip $before|Where-Object {$_ -eq 'filter|remove'}).Count -eq 0) 'Changed filter scope after preview prevents global clearing'
 Clear-PcPktmonFilters -ExpectedFilters 'Existing filter from another tool' -Confirmed
 Assert ($script:Calls[$script:Calls.Count-1] -eq 'filter|remove' -and -not $script:Locked) 'Explicit global clearing uses native supported scope and releases the lock'
 $script:Mode='FailFilter';$bad=$false;try{Add-PcPktmonFilter $f -Confirmed}catch{$bad=$true}
 Assert ($bad -and -not $script:Locked) 'Native filter failure propagates and releases the lock'
 $script:Mode='Success';$source=Join-Path $temp 'stopped capture.etl';[IO.File]::WriteAllText($source,'Synthetic ETL')
 $converted=Convert-PcPktmonCapture $source pcapng
 Assert ((Test-Path $converted.Path) -and $converted.SHA256 -eq (Get-FileHash $converted.Path).Hash -and (Test-Path $source)) 'Conversion writes a unique output with hash and keeps source ETL'
 $other=Convert-PcPktmonCapture $source drops
 Assert ($other.Path -ne $converted.Path -and $script:Calls[$script:Calls.Count-1] -match '--drop-only$') 'Drop-only export is separate from ordinary PCAPNG'
 $null=Convert-PcPktmonCapture $source stats
 Assert ($script:Calls[$script:Calls.Count-1] -match 'etl2txt\|.*--stats-only$') 'Statistics use native text conversion flags'
 if($env:OS -eq 'Windows_NT'){
  $writer=[IO.File]::Open($source,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite)
  try{$before=$script:Calls.Count;$bad=$false;try{Convert-PcPktmonCapture $source text}catch{$bad=$true};Assert ($bad -and $script:Calls.Count -eq $before) 'Actively written ETL is rejected before native conversion'}finally{$writer.Dispose()}
 }
 $script:Mode='ConvertFailure';$bad=$false;try{Convert-PcPktmonCapture $source text}catch{$bad=$true};Assert $bad 'Conversion failure does not produce a success record'
 # None of these tests execute a native pktmon capture or alter machine-wide filters.
 $scriptText=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'));$module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Pktmon.ps1'))
 # A nested capture's Ctrl+C must pass through the network dispatcher to the toolkit root.
 $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($scriptText,[ref]$tokens,[ref]$errors)
 $definition=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-NetworkCategory'},$true)
 . ([scriptblock]::Create($definition.Extent.Text))
 function Get-NetworkCategories {[pscustomobject]@{Id='connectivity';Name='Connectivity'}}
 function Get-AdContext {[pscustomobject]@{}}
 function Get-NetworkMenuItems {param($Category);[pscustomobject]@{Key='1';Kind='Check';Entry=[pscustomobject]@{Id='pktmon';Name='Pktmon';MinPS='5.0';Admin=$true}}}
 function Get-NetworkItemAvailability {param($Item,$Context);[pscustomobject]@{Available=$true;Reason=''}}
 function New-PcMenuItem {param($Key,$Label,$Kind,$Detail,$DisabledReason);[pscustomobject]@{Key=$Key;Label=$Label}}
 $script:DispatchReads=0
 function Read-PcCategoryMenu {param($Title,$Items,$State,$Description);$script:DispatchReads++;if($script:DispatchReads -gt 1){throw 'Quit was swallowed by network dispatcher'};'1'}
 function Clear-PcMenuScreen {}
 function Invoke-InteractiveCheck {param($Item);throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}
 $quit=$false;try{Start-NetworkCategory 'connectivity'}catch [OperationCanceledException]{$quit=$_.Exception.Message -eq 'Windows Toolkit quit requested.'}
 Assert ($quit -and $script:DispatchReads -eq 1) 'Ctrl+C quit escapes nested pktmon/network menus after cleanup'
 $embedded=[regex]::Match($scriptText,'(?s)# BEGIN PKTMON\r?\n(.*?)\r?\n# END PKTMON').Groups[1].Value
 Assert (($embedded -replace '\r\n',"`n").TrimEnd() -ceq ($module -replace '\r\n',"`n").TrimEnd()) 'Embedded pktmon module matches source'
 Assert ((Get-FileHash (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1')).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../win/index.html')).Hash) 'Published endpoint matches toolkit'
 Write-Output 'Pktmon tests passed; all native commands are mocked and no packets are captured.'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
