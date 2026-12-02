$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Sysinternals-Launcher.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw $Message};Write-Output "PASS: $Message"}

$catalog=@(Get-PcSysinternalsLiveCatalog)
Assert ($catalog.Count -eq 14) 'Curated Sysinternals Live catalog has fourteen tools'
Assert (@($catalog.Id|Select-Object -Unique).Count -eq $catalog.Count) 'Tool identifiers are unique'
Assert (-not ($catalog.Id -contains 'sysmon') -and -not ($catalog.Id -contains 'sdelete')) 'Service-installing and destructive tools are not one-click launchers'

$savedArchitecture=$env:PROCESSOR_ARCHITECTURE
$savedWow=$env:PROCESSOR_ARCHITEW6432
try{
 $env:PROCESSOR_ARCHITEW6432='';$env:PROCESSOR_ARCHITECTURE='AMD64'
 $x64=Get-PcSysinternalsLivePath procexp
 Assert ($x64.Path -eq '\\live.sysinternals.com\tools\procexp64.exe') 'x64 shortcut uses the official tools share and x64 binary'
 Assert ((Get-PcSysinternalsLivePath accessenum).Path -eq '\\live.sysinternals.com\tools\AccessEnum.exe') 'AccessEnum uses its published x86 executable on x64'
 Assert ((Get-PcSysinternalsLivePath shareenum).Path -eq '\\live.sysinternals.com\tools\ShareEnum64.exe') 'ShareEnum uses the published x64 executable'
 Assert ((Get-PcSysinternalsLivePath handle).Path -eq '\\live.sysinternals.com\tools\handle64.exe') 'Handle uses the x64 executable'
 Assert ((Get-PcSysinternalsLivePath pendmoves).Path -eq '\\live.sysinternals.com\tools\pendmoves64.exe') 'PendMoves uses the published x64 executable'
 $env:PROCESSOR_ARCHITECTURE='ARM64'
 $arm=Get-PcSysinternalsLivePath procmon
 Assert ($arm.Path -eq '\\live.sysinternals.com\tools\ARM64\Procmon64a.exe') 'ARM64 shortcut uses the official ARM64 share folder'
 Assert ((Get-PcSysinternalsLivePath handle).Path -eq '\\live.sysinternals.com\tools\ARM64\handle64a.exe') 'Handle uses the native ARM64 executable'
 Assert ((Get-PcSysinternalsLivePath accessenum).Path -eq '\\live.sysinternals.com\tools\AccessEnum.exe' -and (Get-PcSysinternalsLivePath shareenum).Path -eq '\\live.sysinternals.com\tools\ShareEnum.exe') 'GUI tools use published x86 executables in the root share on ARM64'
 Assert ((Get-PcSysinternalsLivePath pendmoves).Path -eq '\\live.sysinternals.com\tools\ARM64\pendmoves64a.exe') 'PendMoves uses the published ARM64 executable'
 $env:PROCESSOR_ARCHITECTURE='x86'
 $x86=Get-PcSysinternalsLivePath autoruns
 Assert ($x86.Path -eq '\\live.sysinternals.com\tools\Autoruns.exe') 'x86 shortcut uses the x86 executable'
 Assert ((Get-PcSysinternalsLivePath pendmoves).Path -eq '\\live.sysinternals.com\tools\pendmoves.exe') 'PendMoves uses the published x86 executable'
} finally {$env:PROCESSOR_ARCHITECTURE=$savedArchitecture;$env:PROCESSOR_ARCHITEW6432=$savedWow}

$script:Started=$null
function Start-Process {param($FilePath,$ArgumentList,$ErrorAction);$script:Started=$FilePath;$script:Arguments=$ArgumentList}
$env:PROCESSOR_ARCHITEW6432='';$env:PROCESSOR_ARCHITECTURE='AMD64'
Start-PcSysinternalsLiveTool tcpview
Assert ($script:Started -eq '\\live.sysinternals.com\tools\tcpview64.exe') 'Tool launcher passes the Microsoft UNC path directly to Start-Process'
Start-PcSysinternalsLiveTool accessenum
Assert ($script:Started -eq '\\live.sysinternals.com\tools\AccessEnum.exe') 'AccessEnum menu dispatch opens its GUI'
Start-PcSysinternalsLiveTool shareenum
Assert ($script:Started -eq '\\live.sysinternals.com\tools\ShareEnum64.exe') 'ShareEnum menu dispatch opens its GUI'
$script:AccessExecutable=$null;$script:AccessArguments=@();$script:AccessCalls=0
Assert ((Resolve-PcAccessChkAccount 'alice' 'GIROSYSTEM\kgarcia') -eq 'GIROSYSTEM\alice') 'Bare username inherits the summary identity domain'
Assert ((Resolve-PcAccessChkAccount '' 'GIROSYSTEM\kgarcia') -eq 'GIROSYSTEM\kgarcia') 'Blank account uses the full summary identity'
foreach($account in @('OTHER\alice','alice@example.com','Everyone','BUILTIN\Users','S-1-5-18')){
 Assert ((Resolve-PcAccessChkAccount $account 'GIROSYSTEM\kgarcia') -eq $account) 'Explicit identity or well-known principal is preserved'
}
Assert ((Resolve-PcAccessChkAccount 'alice' 'user@example.com') -eq 'alice') 'UPN summary does not invent a Windows domain'
function Invoke-PcAccessChk {param($Executable,$Arguments);$script:AccessExecutable=$Executable;$script:AccessArguments=$Arguments;$script:AccessCalls++;return 0}
$script:Answers=New-Object 'Collections.Generic.Queue[string]'
function Read-Host {param($Prompt);if(-not $script:Answers.Count){throw "Unexpected prompt: $Prompt"};$script:Answers.Dequeue()}
foreach($answer in @('DOMAIN\Test User','C:\Data & Reports','3','y','')){$script:Answers.Enqueue($answer)}
Start-PcSysinternalsLiveTool accesschk
Assert ($script:AccessExecutable -eq '\\live.sysinternals.com\tools\accesschk64.exe' -and ($script:AccessArguments -join '|') -eq '-v|-w|-s|DOMAIN\Test User|C:\Data & Reports') 'AccessChk receives account, literal spaced path, write filter and recursion as separate arguments'
Assert ($script:Answers.Count -eq 0) 'AccessChk waits for Enter after displaying output'
$script:PcSystemSummary=[pscustomobject]@{Username='GIROSYSTEM\kgarcia'}
foreach($answer in @('alice','C:\Data','1','n','')){$script:Answers.Enqueue($answer)}
Start-PcSysinternalsLiveTool accesschk
Assert ('GIROSYSTEM\alice' -in $script:AccessArguments) 'Interactive account prompt uses the summary domain for a bare username'
foreach($answer in @('','C:\Data','1','n','')){$script:Answers.Enqueue($answer)}
Start-PcSysinternalsLiveTool accesschk
Assert ('GIROSYSTEM\kgarcia' -in $script:AccessArguments) 'Enter checks the current summary identity without retyping it'
$script:PcSystemSummary=$null
$readArgs=@(New-PcAccessChkArguments -Account Everyone -Path 'C:\' -Access Read)
Assert (($readArgs -join '|') -eq '-v|-r|Everyone|C:\.') 'Read filter and drive-root path are preserved safely'
$allArgs=@(New-PcAccessChkArguments -Account 'DOMAIN\user' -Path '\\server\share\Folder Name')
Assert (($allArgs -join '|') -eq '-v|DOMAIN\user|\\server\share\Folder Name') 'Default shows all permissions without read/write filters or recursion'
foreach($bad in @(@('-w','C:\Data'),@('Everyone','relative'),@('Everyone','C:\Data"'),@('Everyone','C:\*'))){
 $caught=$false;try{$null=New-PcAccessChkArguments -Account $bad[0] -Path $bad[1]}catch{$caught=$true}
 Assert $caught 'Invalid account, relative path, quotes or wildcards are rejected before execution'
}
$before=$script:AccessCalls
foreach($answer in @('B')){$script:Answers.Enqueue($answer)}
Start-PcSysinternalsLiveTool accesschk
Assert ($script:AccessCalls -eq $before -and $script:Answers.Count -eq 0) 'Back cancels without launching AccessChk'
function Invoke-PcAccessChk {param($Executable,$Arguments);throw 'Mock native failure'}
foreach($answer in @('Everyone','C:\Data','1','n','')){$script:Answers.Enqueue($answer)}
$caught=$false;try{Start-PcSysinternalsLiveTool accesschk}catch{$caught=$_.Exception.Message -eq 'Mock native failure'}
Assert ($caught -and $script:Answers.Count -eq 0) 'Launch failure still pauses before returning'
$script:HandleCalls=0;$script:HandleArguments=@();$script:HandleExecutable=$null
function Invoke-PcHandle {param($Executable,$Arguments);$script:HandleCalls++;$script:HandleExecutable=$Executable;$script:HandleArguments=$Arguments;return 0}
foreach($answer in @('C:\Data & Reports\report.docx','')){$script:Answers.Enqueue($answer)}
Start-PcSysinternalsLiveTool handle
Assert ($script:HandleExecutable -eq '\\live.sysinternals.com\tools\handle64.exe' -and ($script:HandleArguments -join '|') -eq '-u|C:\Data & Reports\report.docx' -and $script:Answers.Count -eq 0) 'Handle passes a literal spaced path and pauses after inspection'
foreach($bad in @('','-c 123','/c','file"name',"file`nname")){
 $caught=$false;try{$null=New-PcHandleArguments $bad}catch{$caught=$true}
 Assert $caught 'Handle rejects blank searches, option injection, quotes and control characters'
}
$before=$script:HandleCalls;$script:Answers.Enqueue('B')
Start-PcSysinternalsLiveTool handle
Assert ($script:HandleCalls -eq $before -and $script:Answers.Count -eq 0) 'Handle back returns without executing'
function Invoke-PcHandle {param($Executable,$Arguments);throw 'Mock Handle failure'}
foreach($answer in @('report.docx','')){$script:Answers.Enqueue($answer)}
$caught=$false;try{Start-PcSysinternalsLiveTool handle}catch{$caught=$_.Exception.Message -eq 'Mock Handle failure'}
Assert ($caught -and $script:Answers.Count -eq 0) 'Handle launch failure still pauses'
$script:PendMovesExecutable=$null;$script:PendMovesCode=0;$script:PendMovesWarning=''
function Invoke-PcPendMoves {param($Executable);$script:PendMovesExecutable=$Executable;if($args.Count){throw 'PendMoves must not receive operation arguments'};return $script:PendMovesCode}
function Write-Warning {param($Message);$script:PendMovesWarning=$Message}
$script:Answers.Enqueue('')
Start-PcSysinternalsLiveTool pendmoves
Assert ($script:PendMovesExecutable -eq '\\live.sysinternals.com\tools\pendmoves64.exe' -and $script:Answers.Count -eq 0) 'PendMoves dispatch runs the native tool without arguments and waits for Enter'
$script:PendMovesCode=2;$script:Answers.Enqueue('')
Start-PcSysinternalsLiveTool pendmoves
Assert ($script:PendMovesWarning -like '*reported an error*' -and $script:Answers.Count -eq 0) 'Nonzero PendMoves exit is reported and output remains visible'
function Invoke-PcPendMoves {param($Executable);throw 'Mock PendMoves launch failure'}
$script:Answers.Enqueue('');$caught=$false
try{Start-PcSysinternalsLiveTool pendmoves}catch{$caught=$_.Exception.Message -eq 'Mock PendMoves launch failure'}
Assert ($caught -and $script:Answers.Count -eq 0) 'PendMoves launch failure still pauses before returning'
$env:PROCESSOR_ARCHITECTURE=$savedArchitecture;$env:PROCESSOR_ARCHITEW6432=$savedWow

$toolkit=Get-Content (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1') -Raw
$module=Get-Content (Join-Path $PSScriptRoot '../win/modules/Sysinternals-Launcher.ps1') -Raw
$embedded=($toolkit -split '# BEGIN SYSINTERNALS LAUNCHER',2)[1] -split '# END SYSINTERNALS LAUNCHER',2
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $module.Replace("`r`n","`n").Trim()) 'Embedded Sysinternals launcher matches maintained source'
Assert ($toolkit -match "New-PcMenuItem '13' 'Microsoft Sysinternals Live'") 'Windows main menu exposes the Sysinternals Live section'
Assert ($toolkit -match "'13'\s*\{\s*Start-PcSysinternalsMenu\s*\}") 'Windows main menu dispatches to the Sysinternals Live section'
