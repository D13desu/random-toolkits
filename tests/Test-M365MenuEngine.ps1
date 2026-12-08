$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
. (Join-Path $PSScriptRoot '../m365/Menu-Engine.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw $Message};Write-Output "PASS: $Message"}
function Test-PcMenuKeyboard {$false}
function Write-Host {param($Object,$ForegroundColor,[switch]$NoNewline)}
$script:Answers=[Collections.Generic.Queue[string]]::new()
$script:OriginalInput=${function:Read-PcMenuInput}
function Read-PcMenuInput {param($Keyboard);if(-not $script:Answers.Count){throw 'Unexpected input'};$script:Answers.Dequeue()}
function Feed($Values){foreach($value in $Values){$script:Answers.Enqueue($value)}}
$script:M365ToolkitVersion='0.6.0'
$script:M365MenuTitle='Main'
Write-M365MenuOptions "[1] Users`n[H] Health`n[G] Groups`n[S] Security`n[I] Identity`n[0] Exit"
Feed @('Down','Select')
Assert ((Read-M365MenuChoice) -eq 'H') 'Category arrows open the highlighted M365 action'
Write-M365MenuOptions "[1] Users`n[H] Health`n[G] Groups`n[S] Security`n[I] Identity`n[0] Exit"
Feed @('Select')
Assert ((Read-M365MenuChoice) -eq 'H') 'Returning to a category remembers the previous selection'
foreach($key in @('G','S','I','0')){
 Write-M365MenuOptions "[1] Users`n[G] Groups`n[S] Security`n[I] Identity`n[0] Exit"
 Feed @($key)
 Assert ((Read-M365MenuChoice) -eq $key) "Existing shortcut $key remains available"
}
$records=@(1..140 | ForEach-Object {[pscustomobject]@{Name="Record $_"}})
Feed @('Next','Down','Select')
$result=Show-M365RecordMenu $records 'Records' {param($row,$index)$row.Name}
Assert ($result.Index -eq 101 -and $result.Item.Name -eq 'Record 102') 'List navigation crosses pages and returns the original record and index'
Feed @('Select')
$result=Show-M365RecordMenu $records 'Records' {param($row,$index)$row.Name}
Assert ($result.Index -eq 101) 'Returning from details preserves record selection'
foreach($key in @('F','A','E','J','R')){
 Feed @($key)
 $result=Show-M365RecordMenu $records 'Forwarding' {param($row,$index)$row.Name} -Commands "[F] Filter`n[A] All`n[E] CSV`n[J] JSON`n[R] Refresh`n[0] Back"
 Assert ($result.Action -eq $key) "Report command $key preserves the existing caller contract"
}
Feed @('Back')
Assert ((Show-M365RecordMenu @() 'Empty' {param($row)$row}).Action -eq '0') 'Empty reports can return safely'
Assert ((Get-PcMenuHeading 'Users') -eq 'M365 TOOLKIT 0.6.0 | Users | READ-ONLY VIEWS') 'Shared menu retains M365 branding and read-only banner'
Assert ((Get-PcMenuPageSize 24 0 100) -eq 15) 'Compact lists use the viewport page budget'
# Exercise the real key reader for shortcuts previously absent from its whitelist.
${function:Read-PcMenuInput}=$script:OriginalInput
$script:RawKeys=[Collections.Generic.Queue[ConsoleKeyInfo]]::new()
function Read-PcMenuKey {$script:RawKeys.Dequeue()}
foreach($key in @('G','H','I','J','S')){
 $script:RawKeys.Enqueue([ConsoleKeyInfo]::new([char]$key,[ConsoleKey]$key,$false,$false,$false))
 Assert ((Read-PcMenuInput $true) -eq $key) "Raw keyboard accepts M365 shortcut $key"
}
$toolkit=Get-Content (Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1') -Raw
$shared=Get-Content (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1') -Raw
$adapter=Get-Content (Join-Path $PSScriptRoot '../m365/Menu-Engine.ps1') -Raw
$embedded=($toolkit -split '# BEGIN M365 MENU ENGINE',2)[1] -split '# END M365 MENU ENGINE',2
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq ($shared.TrimEnd()+"`n"+$adapter.TrimEnd()).Replace("`r`n","`n")) 'M365 embeds the same maintained Windows menu engine plus its adapter'
$version=(Get-Content (Join-Path $PSScriptRoot '../m365/VERSION') -Raw).Trim()
$launcher=Get-Content (Join-Path $PSScriptRoot '../m365/Launch-M365.ps1') -Raw
Assert ($toolkit.Contains("`$script:M365ToolkitVersion='$version'") -and $launcher.Contains("`$toolkitVersion = '$version'")) 'Toolkit and launcher version declarations follow VERSION'
Assert ((Get-FileHash (Join-Path $PSScriptRoot '../m365/Launch-M365.ps1')).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../m365/index.html')).Hash) 'Published launcher matches its source'
Assert ($script:Answers.Count -eq 0) 'All expected input consumed'

# Root back keys must not escape to the launcher.
function Read-PcMenuInput {$script:Answers.Dequeue()}
$script:M365MenuTitle='Main menu'
Write-M365MenuOptions "[1] Users`n[S] Security and quarantine`n[0] Back"
Feed @('Back','Q','0','S')
Assert ((Read-M365MenuChoice) -eq 'S') 'M365 root ignores back keys and retains the remapped security shortcut'

$script:M365ConnectionHeader=@('Microsoft Graph: Connected (admin@example.test)','Exchange Online: Connected (user@example.test)','Target user: target@example.test')
$script:M365MenuTitle='Main menu'
$script:Output=[Collections.Generic.List[string]]::new()
function Write-Host {param($Object,$ForegroundColor,[switch]$NoNewline);$script:Output.Add([string]$Object)}
Write-M365MenuOptions "[1] Users`n[0] Back"
Feed @('Down','Up','1')
$null=Read-M365MenuChoice
$text=$script:Output -join '|'
Assert ($text.Contains('Microsoft Graph: Connected (admin@example.test)') -and $text.Contains('Exchange Online: Connected (user@example.test)') -and $text.Contains('Target user: target@example.test')) 'Main-menu redraw retains both connection accounts and target user'

$script:M365MenuTitle='Main menu';$script:Output.Clear()
Write-M365MenuOptions "[8] Policies`n`n[D] Deleted email`n[F] Forwarding`n[0] Back"
Feed @('D')
Assert ((Read-M365MenuChoice) -eq 'D') 'Grouping does not change letter shortcuts'
$lines=$script:Output.ToArray();$idx=-1
for($i=0;$i -lt $lines.Count;$i++){if($lines[$i] -match '\[D\]'){$idx=$i;break}}
Assert ($idx -gt 0 -and $lines[$idx-1] -eq '') 'A nonselectable blank line separates numeric and letter entries'
$main=$toolkit.Substring($toolkit.LastIndexOf("while(`$true){Head 'Main menu';"))
Assert (-not $main.Contains('[H] Microsoft 365 tenant health dashboard') -and -not $main.Contains('[G] Microsoft 365 global/public status')) 'Main menu no longer advertises H/G health entries'
