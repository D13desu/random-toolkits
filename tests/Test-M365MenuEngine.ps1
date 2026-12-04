$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../m365/Menu-Engine.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw $Message};Write-Output "PASS: $Message"}

$script:Written=[Collections.Generic.List[string]]::new()
$script:Cursor=0;$script:ViewportHeight=50;$script:ViewportWidth=100
function Write-Host {param([Parameter(ValueFromRemainingArguments=$true)]$Object,$ForegroundColor,[switch]$NoNewline);$script:Written.Add([string]($Object -join ' '));if(-not $NoNewline){$script:Cursor++}}
function Test-M365MenuKeyboard {$false}
function Read-Host {param($Prompt) 'm'}
Reset-M365Menu
Write-M365MenuOptions "[1] First`n[M] Mail flow`n[0] Back"
Assert ($script:M365MenuRows.Count -eq 3) 'Option writer registers numbered, letter and back choices'
Assert ((Read-M365MenuChoice) -eq 'm') 'Unsupported consoles retain Read-Host selection'
Assert ($script:M365MenuRows.Count -eq 0) 'Selection clears the pending menu'

$script:Keys=New-Object 'Collections.Generic.Queue[object]'
function Test-M365MenuKeyboard {$true}
function Test-M365MenuCursor {$true}
function Get-M365MenuCursorTop {$script:Cursor}
function Get-M365MenuWindowTop {0}
function Get-M365MenuHeight {$script:ViewportHeight}
function Get-M365MenuWidth {$script:ViewportWidth}
$script:Moves=[Collections.Generic.List[int]]::new()
function Set-M365MenuCursorPosition {param($Left,$Top);$script:Moves.Add([int]$Top);$script:Cursor=[int]$Top}
function Read-M365MenuKey {if(-not $script:Keys.Count){throw 'Unexpected key read'};$script:Keys.Dequeue()}
function Key($Name,[char]$Char=[char]0){[pscustomobject]@{Key=$Name;KeyChar=$Char}}

Reset-M365Menu
$script:Keys.Enqueue((Key 'DownArrow'))
$script:Keys.Enqueue((Key 'Enter' "`r"))
Write-M365MenuOptions "[1] First`n[2] Second`n[0] Back"
Assert ((Read-M365MenuChoice) -eq '2') 'Arrow navigation selects the highlighted item'
Assert ($script:Moves.Count -ge 6) 'Arrow navigation repaints rows through cursor positioning'

Reset-M365Menu
$script:Keys.Enqueue((Key 'D1' '1'))
$script:Keys.Enqueue((Key 'D2' '2'))
$script:Keys.Enqueue((Key 'Backspace' "`b"))
$script:Keys.Enqueue((Key 'Enter' "`r"))
$options=(1..12|ForEach-Object{"[$_] Item $_"}) -join "`n"
Write-M365MenuOptions $options
Assert ((Read-M365MenuChoice) -eq '1') 'Visible numeric input supports multidigit entry and editing'

Reset-M365Menu
$script:Keys.Enqueue((Key 'Escape' ([char]27)))
Write-M365MenuOptions "[1] First`n[0] Back"
Assert ((Read-M365MenuChoice) -eq '0') 'Escape returns to the caller'

function Head {param($Title);Reset-M365Menu;$script:Cursor=0}
Reset-M365Menu
$script:Keys.Enqueue((Key 'DownArrow'))
$script:Keys.Enqueue((Key 'Enter' "`r"))
$records=@([pscustomobject]@{Name='One'},[pscustomobject]@{Name='Two'},[pscustomobject]@{Name='Three'})
$result=Show-M365RecordMenu $records 'Records' {param($row,$index)$row.Name}
Assert ($result.Action -eq 'Select' -and $result.Item.Name -eq 'Two') 'Record browsers use the same arrow-selection engine'

# Reproduce the recording's long header + seven commands in a small viewport.
$script:ViewportHeight=24;$script:ViewportWidth=60
function Head {param($Title);Reset-M365Menu;$script:Cursor=6}
$script:HighestCursor=0
function Write-Host {
 param([Parameter(ValueFromRemainingArguments=$true)]$Object,$ForegroundColor,[switch]$NoNewline)
 $script:Written.Add([string]($Object -join ' '))
 if(-not $NoNewline){$script:Cursor++}
 $script:HighestCursor=[math]::Max($script:HighestCursor,$script:Cursor)
}
$script:Keys.Enqueue((Key 'PageDown'))
$script:Keys.Enqueue((Key 'Enter' "`r"))
$records=@(1..40 | ForEach-Object {[pscustomobject]@{Name="Record $_"}})
$commands="[F] Filter`n[A] All`n[E] CSV`n[J] JSON`n[R] Refresh`n[C] Notes`n[0] Back"
$result=Show-M365RecordMenu $records 'Long report' {param($row,$index)$row.Name} -Commands $commands -Header {Write-Host 'Extra header';Write-Host 'Additional context'}
$expectedSize=Get-M365RecordPageSize 24 8 7
Assert ($result.Item.Name -eq ('Record '+($expectedSize+1))) 'PageDown and Enter select the first displayed record on the next page'
Assert ($script:HighestCursor -lt $script:ViewportHeight) 'Header, navigation, commands, help and prompt fit without scrolling'
# Repainting must never advance a line: bottom-row selection used to scroll.
$script:Cursor=22;$row=[pscustomobject]@{Top=20;Key='1';Label='Example'}
Set-M365MenuRow $row $true 22 60
Assert ($script:Cursor -eq 22 -and $script:HighestCursor -lt 24) 'Incremental repaint writes without newline and restores the prompt'
# Shrinking a viewport requests a clean record redraw before acting on the key.
Reset-M365Menu;$script:Cursor=0
Write-M365MenuOptions "[1] One`n[0] Back"
function Read-M365MenuKey {$script:ViewportHeight=18;Key 'DownArrow'}
Assert ((Read-M365MenuChoice -AllowRedraw) -eq '__REDRAW__') 'Terminal resize requests a fresh layout instead of using stale coordinates'
function Read-M365MenuKey {if(-not $script:Keys.Count){throw 'Unexpected key read'};$script:Keys.Dequeue()}
# Overflow in a non-record menu falls back rather than repainting stale rows.
Reset-M365Menu;$script:M365MenuRows=@([pscustomobject]@{Key='1';Label='One';Top=20},[pscustomobject]@{Key='2';Label='Two';Top=20});$script:Cursor=16
$moveCount=$script:Moves.Count
Assert ((Read-M365MenuChoice) -eq 'm' -and $script:Moves.Count -eq $moveCount) 'Invalid/scrolled row coordinates use the safe typed-input fallback'
$script:ViewportHeight=50;$script:ViewportWidth=100

$toolkit=Get-Content (Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1') -Raw
$module=Get-Content (Join-Path $PSScriptRoot '../m365/Menu-Engine.ps1') -Raw
$embedded=($toolkit -split '# BEGIN M365 MENU ENGINE',2)[1] -split '# END M365 MENU ENGINE',2
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $module.Replace("`r`n","`n").Trim()) 'Embedded M365 menu engine matches maintained source'

$version=(Get-Content (Join-Path $PSScriptRoot '../m365/VERSION') -Raw).Trim()
$launcher=Get-Content (Join-Path $PSScriptRoot '../m365/Launch-M365.ps1') -Raw
Assert ($toolkit.Contains("`$script:M365ToolkitVersion='$version'") -and $launcher.Contains("`$toolkitVersion = '$version'")) 'Toolkit and launcher version declarations follow VERSION'
Assert ($toolkit.Contains('M365 TOOLKIT $script:M365ToolkitVersion') -and $launcher.Contains("m365/'+`$toolkitVersion")) 'Banner and cache path use the generated version variable'

$readme=Get-Content (Join-Path $PSScriptRoot '../m365/README.md') -Raw
Assert ($readme.StartsWith("# M365 Toolkit v$version")) 'README release heading follows VERSION'
