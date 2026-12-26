$ErrorActionPreference='Stop'

# Load the authoritative version before importing menu functions.
$script:PcToolkitVersion=(Get-Content -LiteralPath (Join-Path $PSScriptRoot '../win/VERSION') -Raw).Trim()
if($script:PcToolkitVersion -notmatch '^\d+\.\d+\.\d+$'){
    throw "Invalid Windows Toolkit version: $script:PcToolkitVersion"
}

. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
function Assert($ok,$message){if(-not $ok){throw $message};Write-Output "PASS: $message"}
$script:Answers=New-Object 'Collections.Generic.Queue[string]'
$script:Output=New-Object 'Collections.Generic.List[string]'
function Write-Host {param($Object,$ForegroundColor,[switch]$NoNewline) $script:Output.Add([string]$Object);if(([string]$Object).StartsWith('    ')){$script:DetailColors.Add([string]$ForegroundColor)}}
$script:DetailColors=New-Object 'Collections.Generic.List[string]'
function Write-Warning {param($Message) $script:Output.Add([string]$Message)}
function Read-Host {param($Prompt) if(-not $script:Answers.Count){throw "Unexpected prompt: $Prompt"};$script:Answers.Dequeue()}
function Feed($Answers){foreach($answer in $Answers){$script:Answers.Enqueue($answer)}}
$items=@(1..25 | ForEach-Object {[pscustomobject]@{Id="item$_";Label="Entry $_";Kind='Check';Detail="Path $_";DisabledReason=$(if($_ -eq 2){'Requires administrator'}else{''})}})
Feed @('2','3');$state=@{};$result=Show-PcMenu -Title Test -Items $items -State $state -Plain
Assert ($result.Action -eq 'Select' -and $result.Item.Id -eq 'item3') 'Unavailable numbered item cannot be selected'
Assert ($script:Output -contains 'Requires administrator') 'Unavailable reason is displayed'
Feed @('');$result=Show-PcMenu -Title Test -Items $items -State $state -Plain
Assert ($result.Item.Id -eq 'item3') 'Returning to menu preserves selection'
Feed @('Last','Previous','Select');$result=Show-PcMenu -Title Test -Items $items -PageSize 10 -Plain
Assert ($result.Item.Id -eq 'item15') 'Last and page navigation use bounded positions'
Feed @('First','Up','Down','Down','Select');$result=Show-PcMenu -Title Test -Items $items -Plain
Assert ($result.Item.Id -eq 'item3') 'Arrow movement clamps and selects correctly'
Feed @('F','Path 24','');$state=@{};$result=Show-PcMenu -Title Test -Items $items -State $state -Filterable -Plain
Assert ($result.Item.Id -eq 'item24' -and $state.Filter -eq 'Path 24') 'Filter matches detail and persists in state'
Feed @('F','B','R');$result=Show-PcMenu -Title Test -Items $items -State $state -Filterable -Refreshable -Plain
Assert ($result.Action -eq 'Refresh' -and $state.Filter -eq 'Path 24' -and $state.SelectedId -eq 'item24') 'Cancelled filtering and refresh preserve state'
Feed @('F','missing','Select','Last','Next','B');$result=Show-PcMenu -Title Test -Items $items -Filterable -Plain
Assert ($result.Action -eq 'Back') 'Empty filtered view handles selection and movement'
Feed @('','0');$result=Show-PcMenu -Title Test -Items @() -Plain
Assert ($result.Action -eq 'Back') 'Empty inventory returns safely'
Feed @('F','R','999','B');$result=Show-PcMenu -Title Test -Items $items -Plain
Assert ($result.Action -eq 'Back') 'Unsupported controls and out-of-range input do not select'
$state=@{SelectedId='removed';Filter=''};Feed @('');$result=Show-PcMenu -Title Test -Items $items -State $state -Plain
Assert ($result.Item.Id -eq 'item1') 'Removed selection falls back to first item'
$blocked=$false;try{Show-PcMenu -Title Test -Items @($items[0],$items[0]) -Plain}catch{$blocked=$true}
Assert $blocked 'Duplicate IDs are rejected'
Feed @('','yes');Assert (-not (Confirm-PcMenuChange 'Fixture')) 'Changes default to No';Assert (Confirm-PcMenuChange 'Fixture') 'Explicit yes confirms'
Assert ((Format-PcMenuText ("a`nb"+[char]27) 20) -eq 'a b ') 'Control characters cannot inject terminal commands'
Assert ((Format-PcMenuText ('x'*80) 20).Length -eq 20) 'Long rows are bounded'
Assert ((Get-PcMenuHeading Windows) -eq "WINDOWS TOOLKIT $script:PcToolkitVersion") 'Root menu uses the toolkit product heading without a redundant breadcrumb'
Assert ((Get-PcMenuHeading 'Windows > Network') -eq "WINDOWS TOOLKIT $script:PcToolkitVersion | Network") 'Submenu headings drop the redundant Windows root segment already covered by the toolkit name'
Assert ((Get-PcMainSummaryColor 'Identity: fixture') -eq 'White' -and (Get-PcMainSummaryColor 'OS: fixture') -eq 'White') 'Identity and OS summary lines use high-contrast white'
Assert ((Get-PcMainSummaryColor 'Device: fixture') -eq 'Cyan' -and (Get-PcMainSummaryColor 'Network: fixture') -eq 'Cyan' -and (Get-PcMainSummaryColor 'Storage: fixture') -eq 'Green' -and (Get-PcMainSummaryColor 'Resources: fixture') -eq 'Yellow' -and (Get-PcMainSummaryColor 'Protection: fixture') -eq 'Magenta') 'Device, network, resource, and protection summary lines use distinct colors'
$script:Output.Clear();Feed @('B')
$null=Read-PcCategoryMenu 'Windows > Concise' @((New-PcMenuItem '1' 'Legacy tool' 'Check' 'PowerShell 5.1+ | descriptive text'),(New-PcMenuItem '2' 'Modern tool' 'Check' 'PowerShell 7.4+ | Administrator'),(New-PcMenuItem '3' 'Cleanup' 'Change' 'Preview and remove files')) @{}
$categoryText=$script:Output -join '|'
Assert ($categoryText -notmatch 'PowerShell 5\.1|descriptive text|Administrator|Preview and remove files') 'Category menus suppress verbose inline descriptions and legacy runtime labels'
Assert ($categoryText -match 'Modern tool - PowerShell 7\.4\+' -and $categoryText -match 'Cleanup \[CHANGES SYSTEM\]') 'Category menus retain PowerShell 7 requirements and essential change badges'
$script:Output.Clear();Feed @('B','0','Back','Q','1')
$rootResult=Read-PcCategoryMenu 'Windows' @((New-PcMenuItem '1' 'Open')) @{} -Root
Assert ($rootResult -eq '1' -and ($script:Output -join '|') -match 'Ctrl\+C: quit') 'Root menu ignores every back control and advertises Ctrl+C as the only quit action'
Feed @('B');Assert ((Read-PcCategoryMenu 'Windows > Child' @((New-PcMenuItem '1' 'Open')) @{}) -eq 'B') 'Submenus continue to return on back controls'
Assert ((Get-PcMenuPageSize 29 1 12) -eq 10) 'A 29-row two-line browser uses ten items'
Assert ((Get-PcMenuPageSize 49 1 100) -eq 20) 'Tall terminals are not artificially capped at twelve items'
Assert ((Get-PcMenuPageSize 29 3 20) -eq 5) 'Expanded previews account for all detail lines'
Assert ((Get-PcMenuPageSize 12 1 12) -eq 1) 'Very short terminals retain at least one item'
Assert ((Get-PcMenuPageSize 40 2 100 8) -eq 7) 'Header and command rows are subtracted before dividing into three-line items'
foreach($case in @(@(30,6),@(40,11),@(50,16))){
 Assert ((Get-PcMenuPageSize $case[0] 1 100 8) -eq $case[1]) 'Compact timeline reserves five header and three command rows'
}
Assert ((Get-PcMenuPageSize 40 1 100 9) -eq 11) 'An optional description also consumes a physical row'
Assert ((Get-PcMenuPageSize 12 1 100 8) -eq 1) 'Extra headers cannot reduce short terminals below one item'
Assert ((Get-PcMenuPageSize 100 1 5 8) -eq 5) 'Explicit page maximum still applies'
$script:Output.Clear()
Write-PcMenuSegments @([pscustomobject]@{Text='binary.exe';Color='Cyan'},[pscustomobject]@{Text=' C:\long\path';Color='Gray'}) '> [1] ' 18 'White'
Assert ((($script:Output -join '').Length -eq 18) -and (($script:Output -join '') -match '\.\.\.$')) 'Segmented coloured rows remain bounded'
foreach($pair in @(@('UpArrow','Up'),@('DownArrow','Down'),@('Enter','Select'),@('Escape','Back'),@('Backspace','Back'),@('PageUp','Previous'),@('PageDown','Next'),@('Home','First'),@('End','Last'))){
 $key=[ConsoleKeyInfo]::new([char]0,[ConsoleKey]$pair[0],$false,$false,$false)
 Assert ((ConvertFrom-PcMenuKey $key) -eq $pair[1]) "Key maps: $($pair[0])"
}
$shortcuts=@(New-PcMenuItem '9' 'Health';New-PcMenuItem '1' 'Network';New-PcMenuItem 'C' 'Custom')
Feed @('1');$result=Show-PcMenu -Title Test -Items $shortcuts -Plain
Assert ($result.Item.Id -eq '1') 'Stable numeric shortcut is independent of row position'
Feed @('c');$result=Show-PcMenu -Title Test -Items $shortcuts -Plain
Assert ($result.Item.Id -eq 'C') 'Letter shortcut is case insensitive'
$blocked=$false;try{Show-PcMenu -Title Test -Items @((New-PcMenuItem '0' 'Reserved')) -Plain}catch{$blocked=$true}
Assert $blocked 'Reserved back key cannot be assigned to an action'
Feed @('C');$state=@{SelectedId='item3';Filter=''};$result=Show-PcMenu -Title Test -Items $items -State $state -Commands @{C='Review toggle'} -Plain
Assert ($result.Action -eq 'Command' -and $result.Command -eq 'C' -and $state.SelectedId -eq 'item3') 'List command returns without losing selection'
$script:Output.Clear();Feed @('B')
$null=Show-PcMenu -Title Test -Items @([pscustomobject]@{Id='event';Label='Event';Detail='short';SelectedDetail=@('first','second','third')}) -ExpandedPreview -Plain
Assert ($script:Output -contains '    third') 'Selected event renders three preview lines'
$script:Output.Clear();Feed @('B')
$null=Show-PcMenu -Title Test -Items @([pscustomobject]@{Id='startup';Label='Startup';Detail=@('command','source')}) -DetailLines 2 -Plain
Assert ($script:Output -contains '    source') 'Startup source stays visible beside command'
$blocked=$false;try{Show-PcMenu -Title Test -Items $items -Filterable -Commands @{F='conflict'} -Plain}catch{$blocked=$true}
Assert $blocked 'Custom command cannot override filter control'
Assert ($script:Answers.Count -eq 0) 'All expected prompts consumed'
$source=Get-Content (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1') -Raw
$embedded=($source -split '# BEGIN MENU ENGINE',2)[1] -split '# END MENU ENGINE',2
$module=Get-Content (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1') -Raw
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $module.Replace("`r`n","`n").Trim()) 'Embedded menu engine matches source'

$script:DetailColors.Clear();Feed @('B')
$null=Show-PcMenu -Title Colors -Items @([pscustomobject]@{Id='one';Label='Selected';Detail=@('path','source')}) -DetailLines 2 -Plain
Assert (($script:DetailColors -join ',') -eq 'Cyan,Cyan') 'Both description lines share the selected highlight'

$script:RawKeys=New-Object 'Collections.Generic.Queue[ConsoleKeyInfo]'
function Read-PcMenuKey {if(-not $script:RawKeys.Count){throw 'Unexpected key read'};$script:RawKeys.Dequeue()}
foreach($pair in @(@('D1','1'),@('D2','2'),@('D0','0'),@('Enter',[char]13))){$script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]$pair[1],[ConsoleKey]$pair[0],$false,$false,$false))}
$script:Output.Clear()
Assert ((Read-PcMenuInput $true) -eq '120') 'Visible input supports multidigit selection'
Assert (($script:Output -join '|') -match 'Selection: 12_' -and ($script:Output -join '|') -match 'Selection: 120_') 'Typed digits are displayed before submission'
foreach($key in @('Backspace','Q')){$script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]0,[ConsoleKey]$key,$false,$false,$false));Assert ((Read-PcMenuInput $true) -eq 'Back') "$key returns to the parent menu"}
$script:RawKeys.Enqueue([ConsoleKeyInfo]::new('3',[ConsoleKey]::D3,$false,$false,$false))
$script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]27,[ConsoleKey]::Escape,$false,$false,$false))
Assert ((Read-PcMenuInput $true) -eq 'Back') 'Escape cancels pending numeric input'
$script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]13,[ConsoleKey]::Enter,$false,$false,$false))
Assert ((Read-PcMenuInput $true) -eq 'Select') 'Pending digits do not leak into subsequent prompts'
$script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]3,[ConsoleKey]::C,$false,$false,$true))
$quitRaised=$false
try{$null=Read-PcMenuInput $true}catch [OperationCanceledException]{$quitRaised=$_.Exception.Message -eq 'Windows Toolkit quit requested.'}
Assert $quitRaised 'Ctrl+C quits immediately when the console supplies it as a key event'

# Keep this cursor-repaint fixture independent of the test host viewport (CI may report height 0).
function Get-PcMenuPageSize {param($WindowHeight,$DetailLines,$Maximum,$ExtraRows) return 10}
$script:IncrementalAnswers=New-Object 'Collections.Generic.Queue[string]'
foreach($answer in @('Down','Up','B')){$script:IncrementalAnswers.Enqueue($answer)}
$script:IncrementalClears=0;$script:IncrementalMoves=0
function Test-PcMenuKeyboard {$true}
function Test-PcMenuCursorControl {$true}
function Get-PcMenuCursorTop {0}
function Set-PcMenuCursorPosition {param($Left,$Top) $script:IncrementalMoves++}
function Clear-Host {$script:IncrementalClears++}
function Read-PcMenuInput {param($Keyboard) if(-not $script:IncrementalAnswers.Count){throw 'Unexpected incremental input'};$script:IncrementalAnswers.Dequeue()}
$incrementalState=@{}
$incrementalResult=Show-PcMenu -Title Incremental -Items @([pscustomobject]@{Id='one';Label='One';Detail='First'},[pscustomobject]@{Id='two';Label='Two';Detail='Second'}) -State $incrementalState
Assert ($incrementalResult.Action -eq 'Back' -and $incrementalState.SelectedId -eq 'one') 'Incremental navigation preserves selection behavior'
Assert ($script:IncrementalClears -eq 1 -and $script:IncrementalMoves -gt 0) 'Same-page arrow navigation repaints rows without clearing the screen'

$script:IncrementalClears=0
Clear-PcMenuScreen
Assert ($script:IncrementalClears -eq 1) 'Interactive result transitions use the shared screen-clear helper'

# Category navigation must update two rows without scrolling or clearing the frame.
$script:CategoryCursor=0;$script:CategoryClears=0;$script:CategoryReads=0
$script:CategoryResize=$false;$script:CategoryFailure=$false;$script:CategoryHeight=40;$script:CategoryWidth=80
$script:CategoryWrites=[Collections.Generic.List[object]]::new()
function Get-PcCategoryLayout {
 [pscustomobject]@{Width=$script:CategoryWidth;Height=$(if($script:CategoryResize -and $script:CategoryReads -ge 1){35}else{$script:CategoryHeight});Top=0}
}
function Write-Host {
 param($Object,$ForegroundColor,[switch]$NoNewline)
 $script:CategoryWrites.Add([pscustomobject]@{Text=[string]$Object;Top=$script:CategoryCursor;NoNewline=[bool]$NoNewline})
 if(-not $NoNewline){$script:CategoryCursor++}
}
function Clear-Host {$script:CategoryClears++;$script:CategoryCursor=0}
function Get-PcMenuCursorTop {$script:CategoryCursor}
function Set-PcMenuCursorPosition {
 param($Left,$Top)
 if($script:CategoryFailure){throw 'Cursor unavailable'}
 $script:CategoryCursor=[int]$Top
}
function Read-PcMenuInput {
 param($Keyboard)
 $script:CategoryReads++
 if(-not $script:IncrementalAnswers.Count){throw 'Unexpected category input'}
 # The real input reader prints a prompt and a final newline.
 $script:CategoryCursor++
 $script:IncrementalAnswers.Dequeue()
}
$categoryItems=@(New-PcMenuItem '1' 'One';New-PcMenuItem '2' 'Two';New-PcMenuItem '3' 'Three')
foreach($answer in @('Down','Last','Up','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$categoryState=@{}
$choice=Read-PcCategoryMenu -Title Test -Items $categoryItems -State $categoryState
Assert ($choice -eq '2' -and $categoryState.SelectedId -eq '2') 'Category arrows and End preserve selected action'
Assert ($script:CategoryClears -eq 1) 'Category arrows paint one frame without repeated clears'
$repaints=@($script:CategoryWrites | Where-Object {$_.NoNewline -and $_.Text -match '\[\d\]'})
Assert ($repaints.Count -eq 6) 'Each category movement repaints only the old and new selected rows'
Assert (@($repaints | Where-Object {$_.Top -ge 5}).Count -eq 0) 'Repaints remain on the recorded category rows'
$script:CategoryResize=$true;$script:CategoryReads=0;$script:CategoryClears=0
foreach($answer in @('Down','Down','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$choice=Read-PcCategoryMenu -Title Resize -Items $categoryItems -State @{}
Assert ($choice -eq '2' -and $script:CategoryClears -eq 2) 'Resize redraws the frame and discards the key read against stale coordinates'
$script:CategoryResize=$false;$script:CategoryFailure=$true;$script:CategoryClears=0
foreach($answer in @('Down','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$choice=Read-PcCategoryMenu -Title Fallback -Items $categoryItems -State @{}
Assert ($choice -eq '2' -and $script:CategoryClears -eq 2) 'Cursor failure falls back to full rendering without losing the choice'


# Reproduce the Windows root: nine summary lines and eighteen options in 30 rows.
$script:CategoryFailure=$false;$script:CategoryHeight=30;$script:CategoryWidth=40;$script:CategoryReads=0;$script:CategoryClears=0
$script:CategoryWrites.Clear()
$rootItems=@(1..17 | ForEach-Object {New-PcMenuItem ([string]$_) ("Option $_")})+@(New-PcMenuItem '99' 'Toolkit cleanup')
$summary=@(1..9 | ForEach-Object {"Summary $_"})
foreach($answer in @('Down','Down','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$choice=Read-PcCategoryMenu -Title Windows -Items $rootItems -State @{} -Description $summary -Root
Assert ($choice -eq '3' -and $script:CategoryClears -eq 1) 'Windows root arrows repaint in place with the full summary in a 30-row terminal'
Assert (@($script:CategoryWrites | Where-Object {$_.Text.TrimStart([char]10).Length -gt 40}).Count -eq 0) 'Narrow-terminal headings, page status and controls cannot wrap into extra rows'
Assert (@($script:CategoryWrites | Where-Object {$_.Text -match '^Summary '}).Count -eq 9) 'All Windows summary lines remain visible'
Assert (@($script:CategoryWrites | Where-Object {$_.Text -match '\[99\]'}).Count -eq 0) 'Off-page category options are not drawn below the terminal'
Assert (@($script:CategoryWrites | Where-Object {$_.Text -match 'Page 1/2'}).Count -eq 1) 'Short root menu shows page status and controls'
$script:CategoryClears=0
foreach($answer in @('Next','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$choice=Read-PcCategoryMenu -Title Windows -Items $rootItems -State @{} -Description $summary -Root
Assert ($choice -eq '15' -and $script:CategoryClears -eq 2) 'PageDown selects the corresponding option on the next page'
foreach($answer in @('Last','Previous','Select')){$script:IncrementalAnswers.Enqueue($answer)}
$choice=Read-PcCategoryMenu -Title Windows -Items $rootItems -State @{} -Description $summary -Root
Assert ($choice -eq '4') 'End and PageUp keep category selection bounded across pages'
foreach($answer in @('99')){$script:IncrementalAnswers.Enqueue($answer)}
$state=@{}
$choice=Read-PcCategoryMenu -Title Windows -Items $rootItems -State $state -Description $summary -Root
Assert ($choice -eq '99' -and $state.SelectedId -eq '99') 'Numeric shortcuts still open off-page Windows options'
foreach($answer in @('Select')){$script:IncrementalAnswers.Enqueue($answer)}
$script:CategoryClears=0
$choice=Read-PcCategoryMenu -Title Windows -Items $rootItems -State $state -Description $summary -Root
Assert ($choice -eq '99' -and $script:CategoryClears -eq 1) 'Returning to an off-page category retains its selection and page'
