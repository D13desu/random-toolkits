#requires -Version 7.4
# M365 Toolkit 0.7.3 - LIVE ONLY - investigation and confirmed changes
param([switch]$DeletedMailSession,[ValidateSet('MailRestore','Forwarding','Sessions')][string]$ChangeSession)
$script:ToolkitPath=$PSCommandPath
$script:M365ToolkitVersion='0.7.3'
$ErrorActionPreference = 'Stop'
$script:OutDir = Join-Path $PSScriptRoot 'reports'
# BEGIN M365 MENU ENGINE
# Shared menu foundation. Returns a choice; never invokes an item's action.
function Test-PcMenuKeyboard {
    try{return $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected}catch{return $false}
}
function Clear-PcMenuScreen {
    if(Test-PcMenuKeyboard){try{Clear-Host}catch{}}
}
function ConvertFrom-PcMenuKey($Key) {
    switch([string]$Key.Key){
        'UpArrow'{return 'Up'} 'DownArrow'{return 'Down'}
        'Q'{return 'Back'} 'Enter'{return 'Select'} 'Escape'{return 'Back'} 'Backspace'{return 'Back'}
        'PageUp'{return 'Previous'} 'PageDown'{return 'Next'}
        'Home'{return 'First'} 'End'{return 'Last'}
    }
    return [string]$Key.KeyChar
}
function Read-PcMenuKey { return [Console]::ReadKey($true) }
function Test-PcMenuQuitKey($Key) {
    return ($Key.Key -eq [ConsoleKey]::C -and ($Key.Modifiers -band [ConsoleModifiers]::Control) -ne 0)
}
function Write-PcMenuSelection([string]$Digits) {
    Write-Host ("`rSelection: {0,-10}" -f ($Digits+'_')) -NoNewline -ForegroundColor Cyan
}
function Read-PcMenuInput([bool]$Keyboard) {
    if(-not $Keyboard){$answer=Read-Host 'Number / Enter: select | Q/B/0: back | Ctrl+C: quit';if($answer -match '^(?i:q)$'){return 'Back'};return $answer}
    $digits=''
    Write-PcMenuSelection $digits
    try {
        while($true){
            $key=Read-PcMenuKey
            if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}
            $value=ConvertFrom-PcMenuKey $key
            if($value -match '^\d$'){if($digits.Length -lt 9){$digits+=$value};Write-PcMenuSelection $digits;continue}
            if($value -eq 'Select' -and $digits.Length){return $digits}
            if($value -match '^[A-Za-z]$' -or $value -in @('Up','Down','Select','Back','Previous','Next','First','Last','f','r','b','n','p','a','c','l','e','d','m','x','s','t')){return $value}
        }
    } finally {Write-Host ''}
}
function Format-PcMenuText {
    param([AllowNull()][string]$Text,[int]$Width=100)
    $clean=($Text -replace '[\x00-\x1F\x7F]',' ')
    $Width=[math]::Max(4,$Width)
    if($clean.Length -le $Width){return $clean}
    $length=$Width-3
    if([char]::IsHighSurrogate($clean[$length-1])){$length--}
    return $clean.Substring(0,$length)+'...'
}
function Get-PcMenuHeading {
    param([string]$Title,[string]$Version=$script:PcToolkitVersion)
    if($Title -eq 'Windows'){return "WINDOWS TOOLKIT $Version"}
    if($Title.StartsWith('Windows > ')){$Title=$Title.Substring(10)}
    return "WINDOWS TOOLKIT $Version | $Title"
}
function Get-PcMenuPageSize {
    param([int]$WindowHeight,[ValidateRange(0,3)][int]$DetailLines=1,[ValidateRange(1,100)][int]$Maximum=100,[ValidateRange(0,2147483647)][int]$ExtraRows=0)
    # Header, filter, page/status lines, controls and selection prompt use about six rows.
    # Keep three additional rows for wrapping and terminal variance without wasting a third of the viewport.
    $reservedRows=9
    return [int][math]::Max(1,[math]::Min($Maximum,[math]::Floor(($WindowHeight-$reservedRows-$ExtraRows)/[double]($DetailLines+1))))
}
function Write-PcMenuSegments {
    param([object[]]$Segments,[string]$Prefix='',[int]$Width=100,[string]$FallbackColor='Gray')
    $cleanPrefix=($Prefix -replace '[\x00-\x1F\x7F]',' ')
    $cleanSegments=@(foreach($segment in $Segments){
        [pscustomobject]@{Text=([string]$segment.Text -replace '[\x00-\x1F\x7F]',' ');Color=$(if($segment.Color){[string]$segment.Color}else{$FallbackColor})}
    })
    $bounded=Format-PcMenuText ($cleanPrefix+(($cleanSegments | ForEach-Object Text) -join '')) $Width
    $prefixLength=[math]::Min($cleanPrefix.Length,$bounded.Length)
    if($prefixLength){Write-Host $bounded.Substring(0,$prefixLength) -NoNewline -ForegroundColor $FallbackColor}
    $offset=$prefixLength
    foreach($segment in $cleanSegments){
        if($offset -ge $bounded.Length){break}
        $count=[math]::Min($segment.Text.Length,$bounded.Length-$offset)
        if($count){Write-Host $bounded.Substring($offset,$count) -NoNewline -ForegroundColor $segment.Color;$offset+=$count}
    }
    if($offset -lt $bounded.Length){Write-Host $bounded.Substring($offset) -NoNewline -ForegroundColor $FallbackColor}
    Write-Host ''
}
function Test-PcMenuCursorControl {
    try{return -not [Console]::IsOutputRedirected -and [Console]::CursorTop -ge 0}catch{return $false}
}
function Get-PcMenuCursorTop { return [Console]::CursorTop }
function Set-PcMenuCursorPosition([int]$Left,[int]$Top) { [Console]::SetCursorPosition($Left,$Top) }
function Clear-PcMenuRegion {
    param([int]$Top,[int]$Lines,[int]$Width)
    for($line=0;$line -lt $Lines;$line++){
        Set-PcMenuCursorPosition 0 ($Top+$line)
        Write-Host (' '*$Width) -NoNewline
    }
}
function Write-PcMenuDisplayItem {
    param($Row,[string]$DisplayKey,[bool]$Selected,[int]$Width,[int]$DetailLines,[switch]$ExpandedPreview,[switch]$Compact)
    $marker=if($Selected){'>'}else{' '}
    $kind=if($Row.Kind){' ['+$Row.Kind+']'}else{''}
    $color=if($Row.DisabledReason){'DarkGray'}elseif($Selected){'Cyan'}else{'Gray'}
    if($Row.LabelParts -and -not $Row.DisabledReason){
        $labelParts=@($Row.LabelParts)
        if($kind){$labelParts+=@([pscustomobject]@{Text=$kind;Color=$color})}
        Write-PcMenuSegments $labelParts ('{0} [{1}] ' -f $marker,$DisplayKey) $Width $color
    }else{Write-Host (Format-PcMenuText ('{0} [{1}] {2}{3}' -f $marker,$DisplayKey,$Row.Label,$kind) $Width) -ForegroundColor $color}
    $detail=@()
    if(-not $Compact){$detail=@($Row.Detail | Select-Object -First $DetailLines)}
    if($ExpandedPreview -and $Selected -and $Row.SelectedDetail){$detail=@($Row.SelectedDetail | Select-Object -First 3)}
    if($Row.DisabledReason){$detail=@('UNAVAILABLE: '+$Row.DisabledReason)}
    if(-not $Compact -and -not $detail.Count){$detail=@('')}
    for($detailIndex=0;$detailIndex -lt $detail.Count;$detailIndex++){
        if($detailIndex -eq 0 -and $Row.DetailParts -and -not $Row.DisabledReason -and -not ($ExpandedPreview -and $Selected -and $Row.SelectedDetail)){
            Write-PcMenuSegments @($Row.DetailParts) '    ' $Width $color
        }else{Write-Host (Format-PcMenuText ('    '+$detail[$detailIndex]) $Width) -ForegroundColor $color}
    }
    return 1+$detail.Count
}
function Show-PcMenu {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [object[]]$Items=@(),
        [string]$Version=$script:PcToolkitVersion,
        [string]$Description='',
        [string[]]$HeaderLines=@(),
        [hashtable]$State=@{},
        [switch]$Filterable,
        [switch]$Refreshable,
        [ValidateRange(1,100)][int]$PageSize=100,
        [switch]$Plain,
        [switch]$Compact,
        [string]$EmptyMessage='No matching items.',
        [hashtable]$Commands=@{},
        [ValidateRange(1,3)][int]$DetailLines=1,
        [switch]$ExpandedPreview
    )
    # Item contract: unique nonempty Id, Label; optional Kind, Detail, DisabledReason,
    # LabelParts and DetailParts arrays containing Text/Color objects.
    # Caller retains State and handles Select/Refresh/Back; no scriptblock is executed here.
    $ids=@{};$keys=@{};$displayKeys=@{};$ordinal=0
    foreach($item in $Items){
        if([string]::IsNullOrWhiteSpace([string]$item.Id) -or [string]::IsNullOrWhiteSpace([string]$item.Label)){throw 'Menu items require Id and Label.'}
        if($ids.ContainsKey([string]$item.Id)){throw "Duplicate menu item Id: $($item.Id)"}
        $ids[[string]$item.Id]=$true
        $ordinal++;$key=if($item.Key){[string]$item.Key}else{[string]$ordinal}
        if($key -notmatch '^(?:[1-9][0-9]*|[ACLED])$' -or $keys.ContainsKey($key)){throw "Invalid or duplicate menu key: $key"}
        $keys[$key]=[string]$item.Id;$displayKeys[[string]$item.Id]=$key
    }
    foreach($key in $Commands.Keys){if($key -notmatch '^[ACDEFGHIJKLMOQRSTUVWXYZ]$' -or $keys.ContainsKey($key) -or ($key -eq 'F' -and $Filterable)){throw "Invalid or conflicting menu command: $key"}}
    if(-not $State.ContainsKey('Filter')){$State.Filter=''}
    if(-not $State.ContainsKey('SelectedId')){$State.SelectedId=''}
    $keyboard=(-not $Plain -and (Test-PcMenuKeyboard));$notice=''
    while($true){
        $rows=@($Items | Where-Object {(-not $Filterable) -or (-not $State.Filter) -or (($_.Label+' '+($_.Detail -join ' ')+' '+$_.SearchText).IndexOf([string]$State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0)})
        $selected=0
        for($i=0;$i -lt $rows.Count;$i++){if([string]$rows[$i].Id -eq $State.SelectedId){$selected=$i;break}}
        if($rows.Count){$State.SelectedId=[string]$rows[$selected].Id}
        $size=$PageSize;$width=100;$cursorControl=$false;$menuDetailLines=if($Compact){0}else{$DetailLines}
        # Reserve header/command rows before converting remaining rows to item slots.
        $extraRows=$HeaderLines.Count+$Commands.Count+[int][bool]$Description
        if($keyboard){
            try{$size=Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize $extraRows;$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1)}catch{}
            $cursorControl=Test-PcMenuCursorControl
            Clear-Host
        }
        $page=[int][math]::Floor($selected/[double]$size)
        Write-Host (Format-PcMenuText (Get-PcMenuHeading $Title $Version) $width) -ForegroundColor Cyan
        if($Description){Write-Host (Format-PcMenuText $Description $width)}
        foreach($line in $HeaderLines){Write-Host (Format-PcMenuText $line $width)}
        if($Filterable){Write-Host (Format-PcMenuText ('Filter: '+$State.Filter) $width)}
        if(-not $rows.Count){Write-Host $EmptyMessage}
        $rowTops=@{};$rowHeights=@{}
        for($i=$page*$size;$i -lt [math]::Min($rows.Count,($page+1)*$size);$i++){
            if($cursorControl){$rowTops[$i]=Get-PcMenuCursorTop}
            $rowHeights[$i]=Write-PcMenuDisplayItem $rows[$i] $displayKeys[[string]$rows[$i].Id] ($i -eq $selected) $width $menuDetailLines -ExpandedPreview:$ExpandedPreview -Compact:$Compact
        }
        Write-Host ("Page {0}/{1} | {2} items" -f ($page+1),[math]::Max(1,[math]::Ceiling($rows.Count/[double]$size)),$rows.Count)
        $footer=if($keyboard){'Arrows: select | Enter: open | Esc/Backspace/Q: back'}else{'Number/Enter: open | B/0: back'}
        if($rows.Count -gt $size){$footer+=' | N/P: pages'}
        if($Filterable){$footer+=' | F: filter'}
        if($Refreshable){$footer+=' | R: refresh'}
        Write-Host $footer
        foreach($commandKey in ($Commands.Keys | Sort-Object)){Write-Host (Format-PcMenuText ($commandKey+': '+$Commands[$commandKey]) $width)}
        if($notice){Write-Warning $notice;$notice=''}
        while($true){
            $promptTop=if($cursorControl){Get-PcMenuCursorTop}else{-1}
            $answer=Read-PcMenuInput $keyboard
            if($null -eq $answer){return [pscustomobject]@{Action='Back';Item=$null;State=$State}}
            $choice=$answer.Trim();$open=$false;$navigated=$false;$oldSelected=$selected
            if($Commands.ContainsKey($choice)){return [pscustomobject]@{Action='Command';Command=$choice.ToUpperInvariant();Item=$null;State=$State}}
            switch($choice.ToUpperInvariant()){
                {$_ -in @('BACK','B','Q','0')}{return [pscustomobject]@{Action='Back';Item=$null;State=$State}}
                'UP'{$selected=[math]::Max(0,$selected-1);$navigated=$true}
                'DOWN'{$selected=[math]::Min($rows.Count-1,$selected+1);$navigated=$true}
                'FIRST'{$selected=0;$navigated=$true} 'LAST'{$selected=$rows.Count-1;$navigated=$true}
                {$_ -in @('NEXT','N')}{$selected=[math]::Min($rows.Count-1,$selected+$size);$navigated=$true}
                {$_ -in @('PREVIOUS','P')}{$selected=[math]::Max(0,$selected-$size);$navigated=$true}
                'F'{
                    if($Filterable){$filter=Read-Host 'Filter contains [blank: all; B: cancel]';if($null -ne $filter -and $filter.Trim() -ne 'B'){$State.Filter=$filter}}
                    else{$notice='Filtering is not available in this menu.'}
                }
                'R'{if($Refreshable){return [pscustomobject]@{Action='Refresh';Item=$null;State=$State}}else{$notice='Refresh is not available in this menu.'}}
                {$_ -in @('SELECT','')}{$open=$true}
                default{
                    $match=-1
                    if($keys.ContainsKey($choice)){for($j=0;$j -lt $rows.Count;$j++){if([string]$rows[$j].Id -eq $keys[$choice]){$match=$j;break}}}
                    if($match -ge 0){$selected=$match;$open=$true}else{$notice='Choose a listed item or control.'}
                }
            }
            if($selected -ge 0 -and $selected -lt $rows.Count){
                $State.SelectedId=[string]$rows[$selected].Id
                if($open){
                    if($rows[$selected].DisabledReason){$notice=[string]$rows[$selected].DisabledReason}
                    else{return [pscustomobject]@{Action='Select';Item=$rows[$selected];State=$State}}
                }
            }
            if($navigated -and $rows.Count -and $selected -eq $oldSelected -and $cursorControl){
                try{Clear-PcMenuRegion $promptTop 2 $width;Set-PcMenuCursorPosition 0 $promptTop;continue}catch{$cursorControl=$false;break}
            }
            $newPage=if($rows.Count){[int][math]::Floor($selected/[double]$size)}else{0}
            $layoutMatches=$false
            if($cursorControl -and -not $ExpandedPreview -and $navigated -and $newPage -eq $page){
                try{$layoutMatches=([math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1) -eq $width -and (Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize $extraRows) -eq $size)}catch{}
            }
            if($layoutMatches){
                try{
                    foreach($rowIndex in @($oldSelected,$selected | Select-Object -Unique)){
                        Clear-PcMenuRegion $rowTops[$rowIndex] $rowHeights[$rowIndex] $width
                        Set-PcMenuCursorPosition 0 $rowTops[$rowIndex]
                        $null=Write-PcMenuDisplayItem $rows[$rowIndex] $displayKeys[[string]$rows[$rowIndex].Id] ($rowIndex -eq $selected) $width $menuDetailLines -Compact:$Compact
                    }
                    Clear-PcMenuRegion $promptTop 2 $width;Set-PcMenuCursorPosition 0 $promptTop
                    continue
                }catch{$cursorControl=$false}
            }
            break
        }
    }
}
function Confirm-PcMenuChange {
    param([Parameter(Mandatory=$true)][string]$Description)
    Write-Host $Description
    return ((Read-Host 'Apply this change? [y/N]') -match '^(?i:y|yes)$')
}

function New-PcMenuItem {
    param([string]$Key,[string]$Label,[string]$Kind='Menu',[string]$Detail='', [string]$DisabledReason='')
    [pscustomobject]@{Id=$Key;Key=$Key;Label=$Label;Kind=$Kind;Detail=$Detail;DisabledReason=$DisabledReason}
}
function Get-PcMainSummaryColor([string]$Text) {
    switch -Regex ($Text){
        '^(Device|Network):'{return 'Cyan'}
        '^Storage:'{return 'Green'}
        '^Resources:'{return 'Yellow'}
        '^(Security|Protection):'{return 'Magenta'}
        default{return 'White'}
    }
}
function Get-PcCategoryLayout {
    $size=$Host.UI.RawUI.WindowSize
    [pscustomobject]@{Width=[math]::Max(20,$size.Width-1);Height=$size.Height;Top=[Console]::WindowTop}
}
function Write-PcCategoryItem {
    param($Item,[bool]$Selected,[int]$Width,[switch]$NoNewline)
    $color=if($Selected){'Cyan'}elseif($item.DisabledReason){'DarkGray'}elseif($item.Kind -eq 'Change'){'Yellow'}else{'Gray'}
    $marker=if($Selected){'>'}else{' '}
    $label='{0} [{1}] {2}' -f $marker,$item.Key,$item.Label
    if($item.Kind -eq 'Change'){$label+=' [CHANGES SYSTEM]'}
    if($item.DisabledReason){$label+=' [UNAVAILABLE: '+$item.DisabledReason+']'}
    elseif(([string]($item.Detail -join ' ')) -match '(?i)\bPowerShell\s+(7(?:\.\d+)*)\+'){$label+=' - PowerShell '+$Matches[1]+'+'}
    Write-Host (Format-PcMenuText $label $Width).PadRight($Width) -ForegroundColor $color -NoNewline:$NoNewline
}
function Read-PcCategoryMenu {
    param([string]$Title,[object[]]$Items,[hashtable]$State,[string[]]$Description=@(),[switch]$Root,[string]$GroupBreakBefore='')
    $keyboard=Test-PcMenuKeyboard;$selected=0;$redraw=$true;$cursorControl=$false
    for($i=0;$i -lt $Items.Count;$i++){if($Items[$i].Id -eq $State.SelectedId){$selected=$i;break}}
    while($true){
        if($redraw){
            $width=120;$rowTops=@{};$layout=$null;$pageSize=[math]::Max(1,$Items.Count)
            $cursorControl=$keyboard -and (Test-PcMenuCursorControl)
            if($keyboard){Clear-Host;try{$layout=Get-PcCategoryLayout;$width=$layout.Width}catch{}}
            # The Windows root has a full system summary. Leave space for that
            # header, page status, controls and both prompt rows before drawing.
            if($keyboard -and $layout -and $layout.Height -gt 0){
                $descriptionRows=@($Description | Where-Object {$_}).Count
                $pageSize=[math]::Max(1,[math]::Min($Items.Count,$layout.Height-$descriptionRows-7-([int][bool]$GroupBreakBefore)))
            }
            $page=[int][math]::Floor($selected/[double]$pageSize)
            $pageStart=$page*$pageSize;$pageEnd=[math]::Min($Items.Count,$pageStart+$pageSize)
            Write-Host ("`n"+(Format-PcMenuText (Get-PcMenuHeading $Title) $width)) -ForegroundColor Cyan
            foreach($line in $Description){if($line){$descriptionColor=if($Root){Get-PcMainSummaryColor $line}else{'DarkGray'};Write-Host (Format-PcMenuText $line $width) -ForegroundColor $descriptionColor}}
            for($i=$pageStart;$i -lt $pageEnd;$i++){
                if($GroupBreakBefore -and $i -gt $pageStart -and $Items[$i].Key -eq $GroupBreakBefore){Write-Host ''}
                if($cursorControl){$rowTops[$i]=Get-PcMenuCursorTop}
                Write-PcCategoryItem $Items[$i] ($keyboard -and $i -eq $selected) $width
            }
            if($Items.Count -gt $pageSize){Write-Host (Format-PcMenuText ('Page {0}/{1} | PgUp/PgDn | Home/End' -f ($page+1),[math]::Ceiling($Items.Count/[double]$pageSize)) $width)}
            if($Root){
                if($keyboard){Write-Host (Format-PcMenuText 'Arrows + Enter or number + Enter | Ctrl+C: quit' $width)}
                else{Write-Host (Format-PcMenuText 'Number + Enter | Ctrl+C: quit' $width)}
            }elseif($keyboard){Write-Host (Format-PcMenuText 'Arrows + Enter or number + Enter | Esc/Backspace/Q/B/0: back' $width)}
            else{Write-Host (Format-PcMenuText 'Number + Enter | B / 0: back' $width)}
            $promptTop=if($cursorControl){Get-PcMenuCursorTop}else{-1}
            if($cursorControl){
                $previous=-1
                for($rowIndex=$pageStart;$rowIndex -lt $pageEnd;$rowIndex++){
                    $top=$rowTops[$rowIndex]
                    if($top -le $previous -or $top -lt $layout.Top -or $top -ge $promptTop){$cursorControl=$false};$previous=$top
                }
                if(-not $layout -or $layout.Height -le 0 -or $promptTop+2 -ge $layout.Top+$layout.Height){$cursorControl=$false}
            }
        }
        $redraw=$true
        $answer=Read-PcMenuInput $keyboard
        if($keyboard -and $layout){
            try{$current=Get-PcCategoryLayout;if($current.Width -ne $layout.Width -or $current.Height -ne $layout.Height -or $current.Top -ne $layout.Top){continue}}catch{$cursorControl=$false}
        }
        $oldSelected=$selected
        if($null -eq $answer){return 'B'}
        if($answer.Trim() -in @('Back','B','Q','0')){if($Root){continue};return 'B'}
        $item=$null
        switch($answer.Trim().ToUpperInvariant()){
            'UP'{$selected=[math]::Max(0,$selected-1)}
            'DOWN'{$selected=[math]::Min($Items.Count-1,$selected+1)}
            'FIRST'{$selected=0} 'LAST'{$selected=$Items.Count-1}
            'NEXT'{$selected=[math]::Min($Items.Count-1,$selected+$pageSize)}
            'PREVIOUS'{$selected=[math]::Max(0,$selected-$pageSize)}
            {$_ -in @('SELECT','')}{if($Items.Count){$item=$Items[$selected]}}
            default{$item=$Items | Where-Object Key -EQ $answer.Trim() | Select-Object -First 1;if(-not $item){Write-Warning 'Choose a listed number or shortcut.';Wait-PcMenuReturn}}
        }
        if($selected -ge 0 -and $selected -lt $Items.Count){$State.SelectedId=[string]$Items[$selected].Id}
        if(-not $item){
            if($cursorControl -and [int][math]::Floor($selected/[double]$pageSize) -eq $page -and $answer.Trim().ToUpperInvariant() -in @('UP','DOWN','FIRST','LAST','NEXT','PREVIOUS')){
                try{
                    foreach($index in @($oldSelected,$selected | Select-Object -Unique)){
                        if($index -ge 0 -and $index -lt $Items.Count){
                            Set-PcMenuCursorPosition 0 $rowTops[$index]
                            Write-PcCategoryItem $Items[$index] ($index -eq $selected) $width -NoNewline
                        }
                    }
                    Clear-PcMenuRegion $promptTop 2 $width
                    Set-PcMenuCursorPosition 0 $promptTop
                    $redraw=$false
                }catch{$cursorControl=$false}
            }
            continue
        }
        for($i=0;$i -lt $Items.Count;$i++){if($Items[$i].Id -eq $item.Id){$selected=$i;break}}
        $State.SelectedId=[string]$item.Id
        if($item.DisabledReason){Write-Warning $item.DisabledReason;Wait-PcMenuReturn;continue}
        $State.SelectedId=[string]$item.Id
        return [string]$item.Id
    }
}
function Wait-PcMenuReturn {
    if(Test-PcMenuKeyboard){$null=Read-Host 'Enter to return'}
}

function Show-PcListDetails {
    param($Row,[string]$Title='Details')
    Clear-PcMenuScreen
    Write-Host ("`n"+$Title) -ForegroundColor Cyan
    $Row | Format-List * | Out-Host
    while($true){
        Write-Host 'Enter / Esc / Backspace / B: back'
        $answer=Read-PcMenuInput (Test-PcMenuKeyboard)
        if($null -eq $answer -or $answer.Trim() -in @('','Select','Back','B','0')){return}
    }
}
# M365 adapters for the Windows toolkit menu engine, embedded by Sync-M365.ps1.
$script:M365MenuRows=@()
$script:M365MenuStates=@{}
function Get-PcMenuHeading {
 param([string]$Title,[string]$Version=$script:M365ToolkitVersion)
 return "M365 TOOLKIT $script:M365ToolkitVersion | $Title | $(if($ChangeSession){'CHANGES SYSTEM'}else{'READ-ONLY VIEWS'})"
}
function Reset-M365Menu {$script:M365MenuRows=@()}
function Format-M365MenuText([AllowNull()][string]$Text,[int]$Width=100) {Format-PcMenuText $Text $Width}
function Get-M365MenuState([string]$Title) {
 if(-not $script:M365MenuStates.ContainsKey($Title)){$script:M365MenuStates[$Title]=@{}}
 return $script:M365MenuStates[$Title]
}
function Write-M365MenuOptions([string]$Options) {
 foreach($line in ($Options -split "`n")){
  if($line -match '^\[([^]]+)\]\s*(.*)$'){
   $script:M365MenuRows+=New-PcMenuItem $Matches[1].Trim().ToUpperInvariant() $Matches[2].Trim()
  }elseif(-not [string]::IsNullOrWhiteSpace($line)){Write-Host $line -ForegroundColor Cyan}
 }
}
function Read-M365MenuChoice([string]$Prompt='Select',[switch]$AllowRedraw) {
 try{
  if(-not $script:M365MenuRows.Count){return Read-Host $Prompt}
  $title=[string]$script:M365MenuTitle
  $header=if($title -eq 'Main menu'){@($script:M365ConnectionHeader)}else{@()}
  $breakBefore=if($title -eq 'Main menu'){'D'}else{''}
  $choice=Read-PcCategoryMenu -GroupBreakBefore $breakBefore -Description $header -Title $title -Items $script:M365MenuRows -State (Get-M365MenuState ('category:'+ $title)) -Root:($title -eq 'Main menu')
  if($choice -eq 'B'){return '0'}
  return $choice
 }finally{Reset-M365Menu}
}
function Show-M365RecordMenu {
 param([object[]]$Items,[string]$Title,[scriptblock]$Label,[string]$Commands='[0] Back',[scriptblock]$Header)
 $rows=@(for($i=0;$i -lt $Items.Count;$i++){
  $text=[string](& $Label $Items[$i] $i)
  # Include the label to avoid restoring an ordinal onto a different filtered record.
  [pscustomobject]@{Id=([string]$i+':'+$text);Label=$text;Index=$i;Record=$Items[$i]}
 })
 $actions=@{}
 foreach($line in ($Commands -split "`n")){
  if($line -match '^\[([A-Za-z])\]\s*(.*)$'){$actions[$Matches[1].ToUpperInvariant()]=$Matches[2].Trim()}
 }
 $headerLines=@()
 if($Header){
  $buffer=[Text.StringBuilder]::new()
  $headerLines=@(& $Header 6>&1 | ForEach-Object {
   $null=$buffer.Append([string]$_)
   if(-not ($_ -is [Management.Automation.InformationRecord] -and $_.MessageData.NoNewLine)){$buffer.ToString();$null=$buffer.Clear()}
  })
  if($buffer.Length){$headerLines+=$buffer.ToString()}
 }
 $result=Show-PcMenu -Title $Title -Version $script:M365ToolkitVersion -Items $rows -State (Get-M365MenuState ('records:'+ $Title)) -Commands $actions -HeaderLines $headerLines -Compact -Filterable:(-not $actions.ContainsKey('F'))
 switch($result.Action){
  'Select'{return [pscustomobject]@{Action='Select';Item=$result.Item.Record;Index=$result.Item.Index}}
  'Command'{return [pscustomobject]@{Action=$result.Command;Item=$null;Index=-1}}
  default{return [pscustomobject]@{Action='0';Item=$null;Index=-1}}
 }
}
# END M365 MENU ENGINE
# Shared console theme: labels are muted, values bright; state colors are semantic.
function Write-Field([string]$Label, $Value, [string]$Kind='Normal') {
 $display=if($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)){'—'}else{[string]$Value}
 $color=switch($Kind){
  'Good' {'Green'}
  'Bad' {'Red'}
  'Warning' {'Yellow'}
  'Info' {'Cyan'}
  default {'White'}
 }
 Write-Host ("{0,-22}: " -f $Label) -ForegroundColor Cyan -NoNewline
 Write-Host $display -ForegroundColor $color
}
function Write-Section([string]$Title) {
 Write-Host ''
 Write-Host ("  {0}" -f $Title.ToUpperInvariant()) -ForegroundColor Cyan
 Write-Host ('  ' + ('-' * [math]::Min(46,[math]::Max(12,$Title.Length+8)))) -ForegroundColor DarkGray
}
function Write-Menu([string]$Options,[ConsoleColor]$ForegroundColor=[ConsoleColor]::White) {
 Write-M365MenuOptions $Options
}
function Write-ColorTable([object[]]$Rows,[string[]]$Columns,[int[]]$Widths) {
 if(-not $Rows -or $Rows.Count -eq 0){Write-Host 'No records returned.' -ForegroundColor Yellow;return}
 for($i=0;$i -lt $Columns.Count;$i++){
  Write-Host $Columns[$i].PadRight($Widths[$i]) -ForegroundColor Cyan -NoNewline
  Write-Host '  ' -NoNewline
 }
 Write-Host ''
 foreach($row in $Rows){
  for($i=0;$i -lt $Columns.Count;$i++){
   $v=[string]$row.($Columns[$i]); if($v.Length -gt $Widths[$i]){$v=$v.Substring(0,[math]::Max(1,$Widths[$i]-1))+'…'}
   $color='White'
   if($Columns[$i] -in @('Enabled','MFA','State')) {
    $color=switch -Regex ($v.ToLowerInvariant()) {'^(yes|true|enabled)$' {'Green';break} '^(no|false|disabled)$' {'Red';break} default {'Yellow'}}
   } elseif($Columns[$i] -in @('No','Lic','LastSuccess','Id')) {$color='DarkGray'}
   elseif($Columns[$i] -eq 'UPN'){$color='Cyan'}
   Write-Host $v.PadRight($Widths[$i]) -ForegroundColor $color -NoNewline
   Write-Host '  ' -NoNewline
  }
  Write-Host ''
 }
}
function Wait-Key { [void](Read-Host 'Press Enter to continue') }
function Head([string]$title) { $script:M365MenuTitle=$title; Reset-M365Menu; Clear-Host; Write-Host ('=' * 54) -ForegroundColor Cyan; Write-Host " M365 TOOLKIT $script:M365ToolkitVersion | $title" -ForegroundColor Cyan; Write-Host ('=' * 54) -ForegroundColor Cyan; Write-Host $(if($ChangeSession){' CHANGES SYSTEM'}else{' READ-ONLY VIEWS | W: CONFIRMED CHANGES'}) -ForegroundColor Yellow; Write-Host '' }
function Need([string]$module) {
 if (-not (Get-Module -ListAvailable -Name $module)) {
  throw "Missing $module. Run: Install-Module -Name $module -Scope CurrentUser"
 }
 Import-Module $module -ErrorAction Stop
}
function Graph-Context {
 if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) { return $null }
 Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
 return Get-MgContext
}
function EXO-Connections {
 if (-not (Get-Module -ListAvailable ExchangeOnlineManagement)) { return @() }
 Import-Module ExchangeOnlineManagement -ErrorAction Stop
 return @(Get-ConnectionInformation -ErrorAction SilentlyContinue | Where-Object State -eq 'Connected')
}
function Graph-Connect {
 param([switch]$MailOnly)
 Need 'Microsoft.Graph.Authentication'
 $scopes=@('User.Read.All','Directory.Read.All','AuditLog.Read.All','Reports.Read.All','Policy.Read.All','IdentityRiskyUser.Read.All','IdentityRiskEvent.Read.All','ServiceHealth.Read.All')
 if($MailOnly){$scopes=@('Mail.Read','Mail.Read.Shared')}
 $defaultChoice=if($IsWindows){'1'}else{'2'}
 Write-Section 'Microsoft Graph authentication'
 Write-Menu "[1] Browser authentication`n[2] Device-code authentication"
 $choice=(Read-Host "Select (default $defaultChoice)").Trim()
 if(-not $choice){$choice=$defaultChoice}
 if($choice -notin @('1','2')){throw "Invalid authentication choice: $choice"}
 Write-Field 'Connection' 'Starting...' 'Info'
 Write-Field 'Mode' $(if($choice -eq '2'){'Device code'}else{'Browser'})
 Write-Field 'Requested scopes' ($scopes -join ', ')
 if($choice -eq '2'){Write-Host 'Waiting for device-code instructions...' -ForegroundColor Yellow}
 if($choice -eq '2'){
  Connect-MgGraph -Scopes $scopes -UseDeviceCode -NoWelcome -ContextScope Process -ErrorAction Stop
 }else{
  Connect-MgGraph -Scopes $scopes -NoWelcome -ContextScope Process -ErrorAction Stop
 }
 $ctx=Get-MgContext
 if(-not $ctx){throw 'No Microsoft Graph context after authentication.'}
 Write-Field 'Connected account' $ctx.Account 'Good'
}

function Graph-Ready { Need 'Microsoft.Graph.Authentication'; if (-not (Get-MgContext)) { Graph-Connect }; if (-not (Get-MgContext)) {throw 'Microsoft Graph is not connected'} }
function EXO-Connect {
 Need 'ExchangeOnlineManagement'
 Write-Section 'Exchange Online authentication'
 $defaultChoice=if($IsWindows){'1'}else{'2'}
 Write-Menu "[1] Browser authentication`n[2] Device-code authentication"
 $choice=(Read-Host "Select (default $defaultChoice)").Trim()
 if(-not $choice){$choice=$defaultChoice}
 if($choice -notin @('1','2')){throw "Invalid authentication choice: $choice"}
 $params=@{ShowBanner=$false;ErrorAction='Stop'}
 if($choice -eq '2'){
  $cmd=Get-Command Connect-ExchangeOnline -ErrorAction Stop
  if(-not $cmd.Parameters.ContainsKey('Device')){throw 'Installed ExchangeOnlineManagement does not support -Device. Update the module and retry.'}
  $params.Device=$true
  Write-Field 'Authentication' 'Device code' 'Info'
  Write-Host 'Follow the device-code instructions displayed below.' -ForegroundColor Yellow
 } else {
  Write-Field 'Authentication' 'Interactive browser' 'Info'
 }
 Connect-ExchangeOnline @params
 $connections=@(Get-ConnectionInformation -ErrorAction SilentlyContinue | Where-Object State -eq 'Connected')
 if(-not $connections.Count){throw 'Exchange Online authentication completed without an active connection.'}
 Write-Field 'Connected account' $connections[0].UserPrincipalName 'Good'
}
function EXO-Ready {
 Need 'ExchangeOnlineManagement'
 if(-not @(Get-ConnectionInformation -ErrorAction SilentlyContinue | Where-Object State -eq 'Connected').Count){EXO-Connect}
 if(-not @(Get-ConnectionInformation -ErrorAction SilentlyContinue | Where-Object State -eq 'Connected').Count){throw 'Exchange Online is not connected'}
}

function Convert-EvidenceJson($record) {
 # Serialize Graph SDK objects through their JSON representation rather than
 # walking deeply nested .NET object graphs. Preserve the original object for
 # property inspection even if the JSON serializer cannot handle a value.
 try {
  $json = ConvertTo-Json -InputObject $record -Depth 100 -WarningAction Stop -ErrorAction Stop
  return $json
 } catch {
  Write-Warning "Full JSON serialization failed: $($_.Exception.Message)"
  throw
 }
}
function Save-Evidence($items,[string]$label) {
 New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
 $name=($label -replace '[^a-zA-Z0-9_-]','_')
 $path=Join-Path $script:OutDir "$name-$(Get-Date -Format yyyyMMdd-HHmmss).json"
 Convert-EvidenceJson @($items) | Set-Content -Path $path -Encoding utf8
 Write-Host "Saved: $path" -ForegroundColor Green
}
function Raw-Record($record) {
 if($null -eq $record) { Write-Host 'No record'; return }
 if($record.PSObject.Properties.Name -contains 'User' -and $record.PSObject.Properties.Name -contains 'ResolvedObjectId') {
  Write-Host "Resolved object ID: $($record.ResolvedObjectId)" -ForegroundColor Cyan
  Write-Host 'User properties:' -ForegroundColor Cyan
  $record.User | Format-List * -Force | Out-Host
  Write-Host 'Sign-in activity:' -ForegroundColor Cyan
  if($record.SignInActivity) {$record.SignInActivity | Format-List * -Force | Out-Host}
  else { Write-Host "Unavailable: $($record.SignInActivityError)" }
 } else { $record | Format-List * -Force | Out-Host }
 Write-Host 'Nested JSON:' -ForegroundColor Cyan
 try { Convert-EvidenceJson $record | Out-Host }
 catch { Write-Warning 'JSON unavailable; full PowerShell properties are shown above.' }
}
function Value-OrUnknown($value) {
 if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) { return 'Not provided' }
 return [string]$value
}
function Get-MfaSignInSummary($event) {
 $requirement=Value-OrUnknown $event.AuthenticationRequirement
 $methods=@($event.AuthenticationMethodsUsed | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
 $details=@($event.AuthenticationDetails | Where-Object { $null -ne $_ })
 $mfaSteps=@($details | Where-Object { ([string]$_.AuthenticationMethod -match 'authenticator|fido|sms|phone|oath|certificate|passkey|multi.factor|push') -or ([string]$_.AuthenticationStepRequirement -match 'multiFactor') })
 $methodText=if($methods.Count){$methods -join ', '}elseif($mfaSteps.Count){(@($mfaSteps | ForEach-Object {$_.AuthenticationMethod} | Where-Object {$_} | Select-Object -Unique) -join ', ')}else{'Not provided'}
 $stepResult=if($mfaSteps.Count){
  (@($mfaSteps | ForEach-Object { if($_.Succeeded -eq $true){'Succeeded'}elseif($_.Succeeded -eq $false){'Failed'}else{'Unknown'} } | Select-Object -Unique) -join ', ')
 }else{'Not recorded'}
 # Do not infer MFA success from overall sign-in success or requirement alone.
 return [pscustomobject]@{ Requirement=$requirement; Methods=$methodText; MfaStepResult=$stepResult; ConditionalAccess=(Value-OrUnknown $event.ConditionalAccessStatus) }
}
function Get-MfaRegistration([string]$id) {
 $uri="https://graph.microsoft.com/v1.0/reports/authenticationMethods/userRegistrationDetails/$id"
 try {
  $raw=Get-GraphRaw $uri
  return [pscustomobject]@{Data=(ConvertFrom-Json -InputObject $raw -Depth 100);Raw=$raw;Error=$null}
 } catch {
  return [pscustomobject]@{Data=$null;Raw=$null;Error=$_.Exception.Message}
 }
}
function Show-MfaRegistration($registration) {
 Head 'MFA registration details'
 if($registration.Error){Write-Warning "Registration data unavailable: $($registration.Error)"}
 elseif($registration.Data){
  $r=$registration.Data
  Write-Host "MFA registered       : $(Value-OrUnknown $r.isMfaRegistered)"
  Write-Host "MFA capable          : $(Value-OrUnknown $r.isMfaCapable)"
  Write-Host "Passwordless capable : $(Value-OrUnknown $r.isPasswordlessCapable)"
  Write-Host "Methods registered   : $(@($r.methodsRegistered) -join ', ')"
  Write-Host "Preferred method     : $(Value-OrUnknown $r.userPreferredMethodForSecondaryAuthentication)"
  Write-Host "System preferred MFA : $(Value-OrUnknown $r.isSystemPreferredAuthenticationMethodEnabled)"
  Write-Menu "[1] All returned properties`n[2] Original Graph JSON`n[3] Export original Graph JSON`n[0] Back"
  while($true){
   $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
   switch($choice){
    '1' {$r | Format-List * | Out-Host; Wait-Key}
    '2' {$registration.Raw | Out-Host; Wait-Key}
    '3' {
     New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
     $path=Join-Path $script:OutDir "mfa-registration-$(Get-Date -Format yyyyMMdd-HHmmss).json"
     [System.IO.File]::WriteAllText($path,$registration.Raw,[System.Text.UTF8Encoding]::new($false))
     Write-Host "Saved: $path"; Wait-Key
    }
    '0' {return}
   }
  }
 } else {Write-Host 'No registration data returned.'}
 Wait-Key
}
function Browse($items,[string]$title,[string]$kind) {
 $items=@($items)
 while($true){
  $commands="[A] All raw`n[E] Export JSON`n[0] Back"
  if($kind -eq 'sign'){$commands="[I] Investigate an event IP`n"+$commands}
  $result=Show-M365RecordMenu $items $title {
   param($r,$index)
   if($kind -eq 'sign'){
    $status=if($r.Status.ErrorCode -eq 0){'SUCCESS'}else{'FAILURE'}
    return "$($r.CreatedDateTime) | $status | $($r.UserPrincipalName) | $($r.IpAddress) | $($r.AppDisplayName)"
   }
   if($kind -eq 'audit'){
    $ip=try{($r.AuditData|ConvertFrom-Json).ClientIP}catch{'Not recorded'}
    return "$($r.CreationDate) | $($r.Operations) | $($r.UserIds) | $ip"
   }
   return "$($r.Name) | Enabled: $($r.Enabled) | Priority: $($r.Priority)"
  } $commands
  if($result.Action -eq '0'){return}
  if($result.Action -eq 'E'){Save-Evidence $items $title;Wait-Key;continue}
  if($result.Action -eq 'A'){foreach($r in $items){Raw-Record $r;Wait-Key};continue}
  if($result.Action -eq 'I' -and $kind -eq 'sign'){
   $n=0
   if([int]::TryParse((Read-Host 'Event number'),[ref]$n) -and $n -ge 1 -and $n -le $items.Count){Investigate-IP $items[$n-1].IpAddress}
   continue
  }
  if($result.Action -eq 'Select'){Raw-Record $result.Item;Wait-Key}
 }
}
$script:DefaultUPN = $null
$script:SavedTargets = [System.Collections.Generic.List[string]]::new()
function Add-Target([string]$upn) {
 $upn=$upn.Trim()
 if ($upn -notmatch '^[^\s@]+@[^\s@]+\.[^\s@]+$') { throw 'Enter a valid UPN in user@domain format.' }
 if (-not @($script:SavedTargets | Where-Object { $_ -ieq $upn }).Count) { $script:SavedTargets.Add($upn) }
 return $upn
}
function Set-DefaultUPN {
 $value=(Read-Host 'Target UPN (leave blank to cancel)').Trim()
 if (-not $value) { return }
 $script:DefaultUPN=Add-Target $value
 Write-Host "Active target: $script:DefaultUPN" -ForegroundColor Green
}
function Choose-Target {
 if ($script:SavedTargets.Count -eq 0) { Write-Host 'No saved targets in this session.'; return }
 Write-Host 'Saved investigation targets:'
 for($i=0;$i -lt $script:SavedTargets.Count;$i++) {
  $mark=if($script:SavedTargets[$i] -ieq $script:DefaultUPN){' (active)'}else{''}
  Write-Host "[$($i+1)] $($script:SavedTargets[$i])$mark"
 }
 $answer=(Read-Host 'Target number (blank cancels)').Trim()
 if (-not $answer) { return }
 $number=0
 if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $script:SavedTargets.Count) { throw 'Invalid target number.' }
 $script:DefaultUPN=$script:SavedTargets[$number-1]
 Write-Host "Active target: $script:DefaultUPN" -ForegroundColor Green
}
function Remove-Target {
 if ($script:SavedTargets.Count -eq 0) { Write-Host 'No saved targets in this session.'; return }
 for($i=0;$i -lt $script:SavedTargets.Count;$i++){Write-Host "[$($i+1)] $($script:SavedTargets[$i])"}
 $answer=(Read-Host 'Remove target number (blank cancels)').Trim()
 if (-not $answer) { return }
 $number=0
 if (-not [int]::TryParse($answer,[ref]$number) -or $number -lt 1 -or $number -gt $script:SavedTargets.Count) { throw 'Invalid target number.' }
 $removed=$script:SavedTargets[$number-1]
 $script:SavedTargets.RemoveAt($number-1)
 if ($script:DefaultUPN -ieq $removed) { $script:DefaultUPN=if($script:SavedTargets.Count){$script:SavedTargets[0]}else{$null} }
 Write-Host "Removed: $removed"
}
function Ask-UPN {
 if ($script:DefaultUPN) { return $script:DefaultUPN }
 $u=(Read-Host 'User principal name').Trim()
 if(-not $u){throw 'User principal name required'}
 $script:DefaultUPN=Add-Target $u
 return $script:DefaultUPN
}
function Date-Window { $days=Read-Host 'Lookback days (default 7)'; if(-not $days){$days='7'}; $n=0; if(-not [int]::TryParse($days,[ref]$n) -or $n -lt 1 -or $n -gt 180){throw 'Lookback must be 1-180 days (subject to tenant retention)'}; return (Get-Date).ToUniversalTime().AddDays(-$n).ToString('yyyy-MM-ddTHH:mm:ssZ') }
function Resolve-GraphUser([string]$upn) {
 Need 'Microsoft.Graph.Users'
 $escaped=$upn.Replace("'", "''")
 $matches=@(Get-MgUser -Filter "userPrincipalName eq '$escaped'" -Property @('id','displayName','userPrincipalName') -All -ErrorAction Stop)
 if($matches.Count -eq 0) { throw "No user found for UPN: $upn" }
 if($matches.Count -gt 1) { throw "Multiple users matched UPN: $upn" }
 if(-not $matches[0].Id) { throw 'Graph returned a user without an object ID' }
 return $matches[0]
}
function Get-GraphRaw([string]$uri) {
 # The raw HTTP response avoids serializing deeply nested Graph SDK objects.
 $response=Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType HttpResponseMessage -ErrorAction Stop
 if(-not $response.IsSuccessStatusCode){throw "Graph HTTP $([int]$response.StatusCode): $($response.ReasonPhrase)"}
 return $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
}
function Get-GraphPaged([string]$uri) {
 $items=[System.Collections.Generic.List[object]]::new()
 $page=0
 while($uri) {
  $page++
  if($page -gt 100){throw 'Graph pagination exceeded 100 pages; results incomplete.'}
  $json=Get-GraphRaw $uri
  $obj=ConvertFrom-Json -InputObject $json -Depth 100
  foreach($item in @($obj.value)){if($null -ne $item){$items.Add($item)}}
  $uri=$obj.'@odata.nextLink'
 }
 return $items.ToArray()
}
function Get-LicenseInventory([string]$id) {
 $skuById=@{}
 $skuError=$null
 try {
  foreach($sku in @(Get-GraphPaged 'https://graph.microsoft.com/v1.0/subscribedSkus?$select=skuId,skuPartNumber,servicePlans')) {
   $skuById[[string]$sku.skuId]=$sku
  }
 } catch { $skuError=$_.Exception.Message; Write-Warning "Tenant SKU mapping unavailable: $skuError" }
 $details=@()
 $detailError=$null
 try { $details=@(Get-GraphPaged "https://graph.microsoft.com/v1.0/users/$id/licenseDetails") }
 catch { $detailError=$_.Exception.Message; Write-Warning "License details unavailable: $detailError" }
 return [pscustomobject]@{SkuById=$skuById;Details=$details;SkuError=$skuError;DetailError=$detailError}
}
function Show-LicenseDetails($user,$inventory) {
 Head 'Detailed license information'
 $assignments=@($user.licenseAssignmentStates | Where-Object { $null -ne $_ })
 if($assignments.Count -eq 0){Write-Host 'No assignment paths returned.'}
 foreach($state in $assignments){
  $sku=$inventory.SkuById[[string]$state.skuId]
  $product=if($sku){$sku.skuPartNumber}else{[string]$state.skuId}
  $source=if($state.assignedByGroup){"Group: $($state.assignedByGroup)"}else{'Direct'}
  Write-Host "`nProduct: $product | Assignment: $source | State: $($state.state)" -ForegroundColor Cyan
  Write-Host "SKU ID: $($state.skuId)"
  if($state.error){Write-Host "Assignment error: $($state.error)" -ForegroundColor Yellow}
  if($state.disabledPlans){Write-Host "Disabled plan IDs: $($state.disabledPlans -join ', ')"}
 }
 foreach($detail in $inventory.Details){
  $sku=$inventory.SkuById[[string]$detail.skuId]
  $product=if($sku){$sku.skuPartNumber}else{$detail.skuPartNumber}
  Write-Host "`nService plans for $product" -ForegroundColor Cyan
  @($detail.servicePlans) | Select-Object servicePlanName,provisioningStatus,appliesTo,servicePlanId | Format-Table -AutoSize -Wrap | Out-Host
 }
 if($inventory.SkuError){Write-Warning "SKU lookup: $($inventory.SkuError)"}
 if($inventory.DetailError){Write-Warning "Service plan lookup: $($inventory.DetailError)"}
 Wait-Key
}
function User-Overview {
 Graph-Ready
 $upn=Ask-UPN
 $identity=Resolve-GraphUser $upn
 $id=$identity.Id
 # Request only actual API properties, including license assignment paths.
 $select='id,displayName,userPrincipalName,accountEnabled,createdDateTime,assignedLicenses,licenseAssignmentStates'
 $uri="https://graph.microsoft.com/v1.0/users/$id"+'?$select='+$select
 $raw=Get-GraphRaw $uri
 $user=ConvertFrom-Json -InputObject $raw -Depth 100
 $signInError=$null
 try {
  $activityRaw=Get-GraphRaw ("https://graph.microsoft.com/v1.0/users/$id"+'?$select=id,signInActivity')
  $activityResponse=ConvertFrom-Json -InputObject $activityRaw -Depth 100
  $user | Add-Member -NotePropertyName signInActivity -NotePropertyValue $activityResponse.signInActivity -Force
 } catch { $signInError=$_.Exception.Message; Write-Warning "Sign-in activity unavailable: $signInError" }
 $inventory=Get-LicenseInventory $id
 $mfaRegistration=Get-MfaRegistration $id
 $record=[pscustomobject]@{User=$user;LicenseDetails=$inventory.Details;TenantSkuMapping=@($inventory.SkuById.Values);SkuError=$inventory.SkuError;LicenseDetailsError=$inventory.DetailError}
 while($true){
  Head 'User overview'
  Write-Host "Display name       : $($user.displayName)"
  Write-Host "UPN                : $($user.userPrincipalName)"
  Write-Host "Account enabled    : $($user.accountEnabled)"
  Write-Host "Created            : $($user.createdDateTime)"
  Write-Host "Object ID          : $id"
  Write-Section 'Sign-in activity'
  Write-Host "Last interactive   : $($user.signInActivity.lastSignInDateTime)"
  Write-Host "Last noninteractive: $($user.signInActivity.lastNonInteractiveSignInDateTime)"
  Write-Host "Last successful    : $($user.signInActivity.lastSuccessfulSignInDateTime)"
  if($signInError){Write-Warning "Sign-in activity request failed: $signInError"}
  Write-Section 'Multifactor authentication (registration)'
  if($mfaRegistration.Data){
   Write-Field 'Registered' (Value-OrUnknown $mfaRegistration.Data.isMfaRegistered) $(if($mfaRegistration.Data.isMfaRegistered){'Good'}else{'Warning'})
   Write-Field 'MFA capable' (Value-OrUnknown $mfaRegistration.Data.isMfaCapable) $(if($mfaRegistration.Data.isMfaCapable){'Good'}else{'Warning'})
   Write-Field 'Passwordless capable' (Value-OrUnknown $mfaRegistration.Data.isPasswordlessCapable)
   Write-Field 'Registered methods' (@($mfaRegistration.Data.methodsRegistered) -join ', ')
  } else {Write-Host 'Unavailable (permissions, licensing, or API response).'}
  Write-Section 'Assigned licenses'
  $licenses=@($user.assignedLicenses | Where-Object {$null -ne $_})
  if($licenses.Count -eq 0){Write-Host 'No assigned licenses returned.'}
  foreach($license in $licenses){
   $sku=$inventory.SkuById[[string]$license.skuId]
   $name=if($sku){$sku.skuPartNumber}else{"SKU $($license.skuId)"}
   $paths=@($user.licenseAssignmentStates | Where-Object { $_.skuId -eq $license.skuId })
   $sources=@($paths | ForEach-Object {if($_.assignedByGroup){'Group'}else{'Direct'}} | Select-Object -Unique)
   $states=@($paths | ForEach-Object {$_.state} | Select-Object -Unique)
   Write-Host '  • ' -ForegroundColor DarkGray -NoNewline
   Write-Host $name -ForegroundColor White -NoNewline
   Write-Host (" | {0} | {1}" -f $(if($sources){$sources -join ', '}else{'Not returned'}), $(if($states){$states -join ', '}else{'Not returned'})) -ForegroundColor DarkGray
  }
  if($inventory.SkuError){Write-Warning 'Product SKU names could not be resolved; identifiers are displayed.'}
  Write-Menu "[1] All returned user properties`n[2] Detailed licenses and service plans`n[3] Raw Graph JSON`n[4] Export raw Graph JSON`n[5] Investigate sign-ins`n[6] Detailed MFA registration`n[0] Back"
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  switch($choice){
   '1' {$user | Format-List * -Force | Out-Host; Wait-Key}
   '2' {Show-LicenseDetails $user $inventory}
   '3' {Head 'Raw Microsoft Graph JSON'; $raw | Out-Host; Wait-Key}
   '4' {
    New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
    $path=Join-Path $script:OutDir "user-$id-$(Get-Date -Format yyyyMMdd-HHmmss).json"
    [System.IO.File]::WriteAllText($path,$raw,[System.Text.UTF8Encoding]::new($false))
    Write-Host "Saved original Graph response: $path" -ForegroundColor Green
    Wait-Key
   }
   '5' {Signins-ForUser $user.userPrincipalName}
   '6' {Show-MfaRegistration $mfaRegistration}
   '0' {return}
  }
 }
}

function ConditionalAccess-Policies {
 Graph-Ready
 while($true){
  Head 'Conditional Access policies'
  Write-Host 'Retrieving configured Conditional Access policies...'
  try {
   $policies=@(Get-GraphPaged 'https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies?$top=100')
  } catch {
   Write-Host "Unable to retrieve policies: $($_.Exception.Message)" -ForegroundColor Red
   Write-Host 'Verify Policy.Read.All permission and an appropriate Entra role.'
   Wait-Key
   return
  }
  :PolicyList while($true){
   Head 'Conditional Access policies'
   $enabled=@($policies | Where-Object state -eq 'enabled').Count
   $reportOnly=@($policies | Where-Object state -eq 'enabledForReportingButNotEnforced').Count
   $disabled=@($policies | Where-Object state -eq 'disabled').Count
   Write-Host "Total: $($policies.Count) | Enabled: $enabled | Report-only: $reportOnly | Disabled: $disabled"
   Write-Host 'Policy state is tenant-wide, not a per-user applicability result.'
   Write-Host ''
   $rows=@(for($i=0;$i -lt $policies.Count;$i++){
    $policy=$policies[$i]
    [pscustomobject]@{No=$i+1;Name=$policy.displayName;State=$policy.state;Id=$policy.id}
   })
   if($rows.Count){Write-ColorTable $rows @('No','Name','State','Id') @(3,38,15,36)}
   else{Write-Host 'No Conditional Access policies returned.'}
   Write-Menu '[R] Refresh  [E] Export all policy JSON  [0] Back'
   Write-Host 'Select a policy number for its complete returned configuration.'
   $choice=(Read-M365MenuChoice).Trim()
   $number=0
   if([int]::TryParse($choice,[ref]$number) -and $number -ge 1 -and $number -le $policies.Count){
    $policy=$policies[$number-1]
    :PolicyDetail while($true){
     Head "Conditional Access: $($policy.displayName)"
     Write-Field 'Policy state' $policy.state $(if($policy.state -eq 'enabled'){'Good'}elseif($policy.state -eq 'disabled'){'Bad'}else{'Warning'}); Write-Field 'Policy ID' $policy.id
     Write-Menu '[1] Full policy properties (JSON)'
     Write-Menu '[2] Export this policy'
     Write-Menu '[0] Back'
     switch((Read-M365MenuChoice).Trim()){
      '1' {$policy | ConvertTo-Json -Depth 100 | Out-Host;Wait-Key}
      '2' {Save-Evidence $policy 'conditional-access-policy';Wait-Key}
      '0' {break PolicyDetail}
     }
    }
    continue
   }
   switch($choice.ToUpperInvariant()){
    'R' {break PolicyList}
    'E' {Save-Evidence $policies 'conditional-access-policies';Wait-Key}
    '0' {return}
   }
  }
 }
}

function Tenant-Users {
 Graph-Ready
 Head 'Tenant user directory'
 Write-Host 'Loading tenant users, MFA registration and Conditional Access policies...'
 $users=@(Get-GraphPaged 'https://graph.microsoft.com/v1.0/users?$select=id,displayName,userPrincipalName,accountEnabled,assignedLicenses,signInActivity&$top=100')
 $registration=@{}; $mfaError=$null
 try {
  foreach($entry in @(Get-GraphPaged 'https://graph.microsoft.com/v1.0/reports/authenticationMethods/userRegistrationDetails?$top=100')) {
   if($entry.id){$registration[[string]$entry.id]=$entry}
  }
 } catch {$mfaError=$_.Exception.Message}
 $policies=@();$caError=$null
 try {$policies=@(Get-GraphPaged 'https://graph.microsoft.com/v1.0/identity/conditionalAccess/policies?$select=id,displayName,state&$top=100')}
 catch {$caError=$_.Exception.Message}
 $filter=''
 while($true){
  $matched=@($users | Where-Object {-not $filter -or $_.displayName -like "*$filter*" -or $_.userPrincipalName -like "*$filter*"})
  $result=Show-M365RecordMenu -Items $matched -Title 'Tenant user directory' -Label {
   param($u,$index)
   $r=$registration[[string]$u.id]
   $mfa=if($null -ne $r -and $null -ne $r.isMfaRegistered){if($r.isMfaRegistered){'MFA: Yes'}else{'MFA: No'}}else{'MFA: ?'}
   $enabled=if($u.accountEnabled){'Enabled'}else{'Disabled'}
   $last=if($u.signInActivity.lastSuccessfulSignInDateTime){try{([datetime]$u.signInActivity.lastSuccessfulSignInDateTime).ToString('yyyy-MM-dd')}catch{'Unknown'}}else{'-'}
   "$($u.userPrincipalName) | $enabled | $mfa | Lic: $(@($u.assignedLicenses).Count) | Last: $last"
  } -Commands "[F] Filter`n[C] View tenant CA policies`n[E] Export summary`n[0] Back" -Header {
   Write-Host "Users: $($users.Count) | Matches: $($matched.Count) | Filter: $filter"
   Write-Host "Conditional Access policies: $($policies.Count) | Enabled: $(@($policies | Where-Object state -eq 'enabled').Count) | Report-only: $(@($policies | Where-Object state -eq 'enabledForReportingButNotEnforced').Count) | Disabled: $(@($policies | Where-Object state -eq 'disabled').Count)"
   if($caError){Write-Warning "Policy inventory unavailable: $caError"}
   if($mfaError){Write-Warning "MFA registration unavailable: $mfaError"}
  }
  if($result.Action -eq 'Select'){
   $script:DefaultUPN=Add-Target ([string]$result.Item.userPrincipalName)
   User-Overview
   continue
  }
  switch($result.Action){
   'F' {$filter=(Read-Host 'Name or UPN contains (blank = all)').Trim()}
   'C' {
    Head 'Tenant Conditional Access policies'
    if($caError){Write-Warning $caError}
    elseif(-not $policies.Count){Write-Host 'No policies returned.'}
    else{$policies | Select-Object displayName,state,id | Format-Table -AutoSize | Out-Host}
    Write-Host 'Policy state is tenant-wide. This does not establish whether a policy applies to a specific user.'
    Wait-Key
   }
   'E' {
    $export=@(foreach($u in $users){
     $r=$registration[[string]$u.id]
     [pscustomobject]@{Id=$u.id;UPN=$u.userPrincipalName;DisplayName=$u.displayName;Enabled=$u.accountEnabled
      LicenseCount=@($u.assignedLicenses).Count;MFARegistered=if($r){$r.isMfaRegistered}else{$null}
      MFACapable=if($r){$r.isMfaCapable}else{$null}
      LastSuccessfulSignIn=$u.signInActivity.lastSuccessfulSignInDateTime

     }
    })
    Save-Evidence ([pscustomobject]@{Users=$export;ConditionalAccessPolicies=$policies;MFAReportError=$mfaError;CAPolicyError=$caError}) 'tenant-directory';Wait-Key
   }
   '0' {return}
  }
 }
}

function Signins-ForUser([string]$u) {
 Graph-Ready; Need 'Microsoft.Graph.Reports'; $since=Date-Window
 $safe=$u.Replace("'","''")
 $data=@(Get-MgAuditLogSignIn -Filter "userPrincipalName eq '$safe' and createdDateTime ge $since" -All -ErrorAction Stop)
 Browse $data 'User sign-ins' 'sign'
}

# Exchange cmdlets return rich .NET objects. Produce a bounded evidence projection
# rather than recursively serializing implementation details of those objects.
function Convert-ExchangeEvidence($inputRecord) {
 $fields=[ordered]@{}
 foreach($prop in $inputRecord.PSObject.Properties) {
  if(-not $prop.IsGettable){continue}
  try {
   $value=$prop.Value
   if($null -eq $value){$fields[$prop.Name]=$null;continue}
   if($value -is [string] -or $value -is [ValueType]){$fields[$prop.Name]=$value;continue}
   if($value -is [System.Collections.IDictionary]) {
    $mapped=[ordered]@{}
    foreach($key in $value.Keys){$mapped[[string]$key]=[string]$value[$key]}
    $fields[$prop.Name]=$mapped;continue
   }
   if($value -is [System.Collections.IEnumerable]) {
    $fields[$prop.Name]=@($value | ForEach-Object {[string]$_});continue
   }
   $fields[$prop.Name]=[string]$value
  } catch { $fields[$prop.Name]="<property unavailable: $($_.Exception.Message)>" }
 }
 return [pscustomobject]$fields
}
function Save-ExchangeEvidence($records,[string]$label) {
 $projection=@($records | ForEach-Object {Convert-ExchangeEvidence $_})
 Save-Evidence $projection $label
}
function Show-ExchangeDetail($record,[string]$title,[string]$label) {
 while($true) {
  Head $title
  Write-Menu '[1] All returned PowerShell properties'
  Write-Menu '[2] Evidence JSON (flattened Exchange properties)'
  Write-Menu '[3] Export evidence JSON'
  Write-Host ''
  Write-Menu '[0] Back'
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  switch($choice){
   '1' {Head "$title - Properties"; $record | Format-List * -Force | Out-Host; Wait-Key}
   '2' {Head "$title - Evidence JSON"; Convert-ExchangeEvidence $record | ConvertTo-Json -Depth 10 | Out-Host; Wait-Key}
   '3' {Save-ExchangeEvidence @($record) $label; Wait-Key}
   '0' {return}
  }
 }
}
function Mailbox {
 EXO-Ready
 $u=Ask-UPN
 $mb=Get-Mailbox -Identity $u -ErrorAction Stop
 while($true) {
  Head 'Mailbox configuration'
  Write-Field 'Identity' $($mb.Identity)
  Write-Field 'Primary SMTP' $($mb.PrimarySmtpAddress)
  Write-Field 'Recipient type' $($mb.RecipientTypeDetails)
  Write-Field 'Display name' $($mb.DisplayName)
  Write-Field 'Exchange GUID' $($mb.ExchangeGuid)
  Write-Field 'Hidden from GAL' $($mb.HiddenFromAddressListsEnabled)
  Write-Field 'Audit enabled' $($mb.AuditEnabled)
  Write-Field 'Forwarding address' $($mb.ForwardingAddress)
  Write-Field 'Forwarding SMTP' $($mb.ForwardingSmtpAddress)
  Write-Field 'Keep local copy' $($mb.DeliverToMailboxAndForward)
  Write-Menu "[1] All returned mailbox properties`n[2] Evidence JSON`n[3] Export evidence JSON`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()) {
   '1' {Head 'Mailbox raw properties'; $mb | Format-List * -Force | Out-Host; Wait-Key}
   '2' {Head 'Mailbox evidence JSON'; Convert-ExchangeEvidence $mb | ConvertTo-Json -Depth 10 | Out-Host; Wait-Key}
   '3' {Save-ExchangeEvidence @($mb) 'mailbox'; Wait-Key}
   '0' {return}
  }
 }
}
function Show-Rules($rules,[string]$upn) {
 while($true) {
  Head 'Inbox rules (including hidden)'
  Write-Field 'Mailbox' $upn 'Info'; Write-Field 'Rules' $rules.Count
  for($i=0;$i -lt $rules.Count;$i++) {
   $r=$rules[$i]
   Write-Host "[$($i+1)] $($r.Name) | Enabled: $($r.Enabled) | Priority: $($r.Priority)"
   if($r.ForwardTo){Write-Host "    ForwardTo: $($r.ForwardTo -join ', ')"}
   if($r.RedirectTo){Write-Host "    RedirectTo: $($r.RedirectTo -join ', ')"}
   if($r.DeleteMessage){Write-Host '    Deletes messages: True'}
  }
  Write-Menu "[A] All rules and properties`n[E] Export all rule evidence`n[0] Back"
  $c=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  if($c -eq '0'){return}
  if($c -eq 'E'){Save-ExchangeEvidence $rules 'inbox-rules';Wait-Key;continue}
  if($c -eq 'A'){foreach($r in $rules){$r | Format-List * -Force | Out-Host;Wait-Key};continue}
  $n=0
  if([int]::TryParse($c,[ref]$n) -and $n -ge 1 -and $n -le $rules.Count){Show-ExchangeDetail $rules[$n-1] 'Inbox rule' 'inbox-rule'}
 }
}
function Rules {
 EXO-Ready
 $u=Ask-UPN
 $mb=Get-Mailbox -Identity $u -ErrorAction Stop
 $rules=@(Get-InboxRule -Mailbox $u -IncludeHidden -ErrorAction Stop)
 while($true) {
  Head 'Forwarding and inbox rules'
  Write-Field 'Mailbox' $($mb.PrimarySmtpAddress)
  Write-Field 'Forwarding address' $($mb.ForwardingAddress)
  Write-Field 'Forwarding SMTP' $($mb.ForwardingSmtpAddress)
  Write-Field 'Keep local copy' $($mb.DeliverToMailboxAndForward)
  Write-Host "Inbox rules        : $($rules.Count) (including hidden)"
  Write-Menu "[1] Browse inbox rules`n[2] Full mailbox forwarding properties`n[3] Export mailbox forwarding and rules`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()) {
   '1' {Show-Rules $rules $u}
   '2' {Head 'Mailbox forwarding properties'; $mb | Format-List Identity,ForwardingAddress,ForwardingSmtpAddress,DeliverToMailboxAndForward | Out-Host;Wait-Key}
   '3' {
    $payload=[pscustomobject]@{
     Mailbox=$u
     ForwardingAddress=[string]$mb.ForwardingAddress
     ForwardingSmtpAddress=[string]$mb.ForwardingSmtpAddress
     DeliverToMailboxAndForward=$mb.DeliverToMailboxAndForward
     Rules=@($rules | ForEach-Object {Convert-ExchangeEvidence $_})
    }
    Save-Evidence $payload 'forwarding-and-rules';Wait-Key
   }
   '0' {return}
  }
 }
}
function Resolve-TenantForwardingTarget($Target,[hashtable]$Cache) {
 $raw=[string]$Target
 if($Target -and $Target.PSObject.Properties['PrimarySmtpAddress'] -and $Target.PrimarySmtpAddress){$candidate=[string]$Target.PrimarySmtpAddress}
 elseif($Target -and $Target.PSObject.Properties['Address'] -and $Target.Address){$candidate=[string]$Target.Address}
 else{$candidate=$raw}
 $candidate=$candidate -replace '^(?i)smtp:',''
 if($candidate -match '(?i)\[SMTP:([^\]]+)\]'){$candidate=$Matches[1]}
 try{$address=[Net.Mail.MailAddress]::new($candidate);if($address.Address -ceq $candidate){return [pscustomobject]@{RawTarget=$raw;SmtpAddress=$candidate;Status='SMTP address supplied (delivery not verified)';Error=''}}}catch{}
 if($Cache.ContainsKey($raw)){return $Cache[$raw]}
 try{
  $recipient=Get-Recipient -Identity $raw -ErrorAction Stop
  if(-not $recipient.PrimarySmtpAddress){throw 'Recipient has no primary SMTP address.'}
  $result=[pscustomobject]@{RawTarget=$raw;SmtpAddress=[string]$recipient.PrimarySmtpAddress;Status='Resolved recipient';Error=''}
 }catch{$result=[pscustomobject]@{RawTarget=$raw;SmtpAddress='';Status='Unresolved';Error=$_.Exception.Message}}
 $Cache[$raw]=$result
 return $result
}
function Get-TenantForwardingReport([switch]$IncludeInboxRules) {
 EXO-Ready
 $started=[datetime]::UtcNow.ToString('o')
 # Fail the entire enumeration on a terminating or nonterminating query error.
 # Never report a partially buffered Get-Mailbox pipeline as a complete tenant.
 $mailboxes=@(Get-Mailbox -ResultSize Unlimited -ErrorAction Stop)
 $rows=[Collections.Generic.List[object]]::new();$rules=[Collections.Generic.List[object]]::new();$cache=@{}
 $index=0
 foreach($mailbox in $mailboxes){
  $index++
  Write-Progress -Activity 'Collecting tenant forwarding' -Status "$index / $($mailboxes.Count): $($mailbox.PrimarySmtpAddress)" -PercentComplete ([int](100*$index/[math]::Max(1,$mailboxes.Count)))
  $primary=[string]$mailbox.PrimarySmtpAddress;$identity=[string]$mailbox.Identity
  $aliases=@($mailbox.EmailAddresses | ForEach-Object {if([string]$_ -match '^(?i)smtp:(.+)$'){$Matches[1]}})
  $internal=[string]$mailbox.ForwardingAddress;$smtp=[string]$mailbox.ForwardingSmtpAddress
  $destination=$null;$mailboxStatus='No mailbox forwarding configured';$errors=[Collections.Generic.List[string]]::new()
  $properties=@($mailbox.PSObject.Properties.Name)
  if('ForwardingAddress' -notin $properties -or 'ForwardingSmtpAddress' -notin $properties){$mailboxStatus='Unknown: forwarding properties missing';$errors.Add($mailboxStatus)}
  elseif($internal -or $smtp){
   $mailboxStatus='Mailbox forwarding configured'
   # Exchange uses ForwardingAddress when both properties are configured.
   $chosen=if($internal){$mailbox.ForwardingAddress}else{$mailbox.ForwardingSmtpAddress}
   $destination=Resolve-TenantForwardingTarget $chosen $cache
   if($destination.Error){$errors.Add('Destination: '+$destination.Error)}
  }
  $ruleStatus='Not checked';$mailboxRules=[Collections.Generic.List[object]]::new()
  if($IncludeInboxRules){
   if(-not $identity){$ruleStatus='Failed: mailbox identity missing';$errors.Add($ruleStatus)}
   else{
    try{
     $inbox=@(Get-InboxRule -Mailbox $identity -IncludeHidden -ErrorAction Stop)
     foreach($rule in $inbox){
      foreach($action in @('ForwardTo','RedirectTo','ForwardAsAttachmentTo')){
       if(-not $rule.$action){continue}
       $targets=@(foreach($target in @($rule.$action)){Resolve-TenantForwardingTarget $target $cache})
       $record=[pscustomobject]@{Mailbox=$primary;RuleName=[string]$rule.Name;Enabled=$rule.Enabled;Priority=$rule.Priority;Action=$action;Targets=$targets;Description=[string]$rule.Description;StopProcessingRules=$rule.StopProcessingRules;IsValid=$rule.IsValid;Conditions='Rule conditions, exceptions and priority are not evaluated. This does not establish that all messages are redirected.'}
       $mailboxRules.Add($record)
       foreach($target in $targets){if($target.Error){$errors.Add('Rule target: '+$target.Error)}}
      }
     }
     $ruleStatus='Checked (including hidden rules)'
     foreach($record in $mailboxRules){$rules.Add($record)}
    }catch{
     # Discard partial rule results for this mailbox if collection fails.
     $mailboxRules.Clear();$ruleStatus='Failed';$errors.Add('Inbox rules: '+$_.Exception.Message)
    }
   }
  }
  $keepCopy=if('DeliverToMailboxAndForward' -in $properties -and $null -ne $mailbox.DeliverToMailboxAndForward){[string][bool]$mailbox.DeliverToMailboxAndForward}else{'Unknown'}
  $active=@($mailboxRules | Where-Object {$_.Enabled -eq $true -and $_.IsValid -ne $false})
  $summary=$mailboxStatus
  if($destination){$label=if($destination.SmtpAddress){$destination.SmtpAddress}else{$destination.RawTarget+' (unresolved)'};$summary="$primary -> $label | Keep local copy: $keepCopy"}
  if($active.Count){
   $ruleLabels=@(foreach($action in $active){foreach($target in $action.Targets){$address=if($target.SmtpAddress){$target.SmtpAddress}else{$target.RawTarget+' (unresolved)'};$action.Action+' -> '+$address}})
   $summary+=' | Enabled rule actions (may be conditional): '+($ruleLabels -join '; ')
  }
  $rows.Add([pscustomobject]@{Id=('mailbox-'+$index);Mailbox=$primary;DisplayName=[string]$mailbox.DisplayName;MailboxType=[string]$mailbox.RecipientTypeDetails;Aliases=$aliases;MailboxForwardingStatus=$mailboxStatus;Destination=$destination;RawForwardingAddress=$internal;RawForwardingSmtpAddress=$smtp;KeepLocalCopy=$keepCopy;InboxRuleStatus=$ruleStatus;ForwardingRules=$mailboxRules.ToArray();EnabledRuleActions=$active.Count;Summary=$summary;Errors=$errors.ToArray()})
 }
 Write-Progress -Activity 'Collecting tenant forwarding' -Completed
 [pscustomobject]@{StartedAtUtc=$started;CompletedAtUtc=[datetime]::UtcNow.ToString('o');IncludeInboxRules=[bool]$IncludeInboxRules;Rows=$rows.ToArray();RuleActions=$rules.ToArray();Scope='Mailboxes visible to the connected Exchange Online account and RBAC scope (including shared/resource mailboxes returned by Get-Mailbox). Aliases use their mailbox forwarding settings; mail contacts, distribution groups and transport rules are not audited. This reports configuration, not actual delivery or all-message rule execution.'}
}
function Convert-TenantForwardingCsv($Report) {
 foreach($row in $Report.Rows){
  [pscustomobject]@{Mailbox=$row.Mailbox;DisplayName=$row.DisplayName;MailboxType=$row.MailboxType;Aliases=($row.Aliases -join '; ');MailboxForwardingStatus=$row.MailboxForwardingStatus;Destination=$row.Destination.SmtpAddress;RawDestination=$row.Destination.RawTarget;DestinationResolution=$row.Destination.Status;RawForwardingAddress=$row.RawForwardingAddress;RawForwardingSmtpAddress=$row.RawForwardingSmtpAddress;KeepLocalCopy=$row.KeepLocalCopy;InboxRuleStatus=$row.InboxRuleStatus;EnabledRuleActions=$row.EnabledRuleActions;RuleForwarding=(@($row.ForwardingRules | ForEach-Object {$_.RuleName+' [Enabled='+$_.Enabled+'] '+$_.Action+' -> '+(@($_.Targets | ForEach-Object {if($_.SmtpAddress){$_.SmtpAddress}else{$_.RawTarget+' (unresolved)'}}) -join ', ')}) -join '; ');Errors=($row.Errors -join '; ');CollectedAtUtc=$Report.CompletedAtUtc}
 }
}
function Show-TenantForwardingReport {
 $choice=(Read-Host 'Include inbox-rule forwarding for every mailbox? This can take time and may require additional permissions. [y/N]').Trim()
 $includeRules=$choice -match '^(?i:y|yes)$'
 $report=Get-TenantForwardingReport -IncludeInboxRules:$includeRules
 $filter='';$forwardOnly=$false
 while($true){
  $visible=@($report.Rows | Where-Object {(-not $forwardOnly -or $_.Destination -or $_.ForwardingRules.Count) -and (-not $filter -or ($_.Mailbox+' '+$_.DisplayName+' '+($_.Aliases -join ' ')+' '+$_.Summary).IndexOf($filter,[StringComparison]::OrdinalIgnoreCase) -ge 0)})
  $result=Show-M365RecordMenu $visible 'Tenant-wide mailbox forwarding' {param($row,$index) "$($row.Mailbox) | $($row.Summary) | Rules: $($row.InboxRuleStatus)"} -Commands "[F] Filter mailbox/address`n[A] Toggle all / configured forwarding only`n[E] Export overview and rule actions CSV`n[J] Export full report JSON`n[R] Refresh`n[0] Back" -Header {
   Write-Host ("Mailboxes: {0} | Rule checks: {1} | Filter: {2}" -f $report.Rows.Count,$report.IncludeInboxRules,$filter)
   Write-Host 'Configured forwarding only. Rule conditions, mail-flow rules and outbound policies may change actual delivery.' -ForegroundColor Yellow
  }
  switch($result.Action){
   '0'{return}
   'Select'{
    Head 'Mailbox forwarding details'
    $result.Item | Select-Object Mailbox,DisplayName,MailboxType,Aliases,MailboxForwardingStatus,RawForwardingAddress,RawForwardingSmtpAddress,KeepLocalCopy,InboxRuleStatus,Errors | Format-List | Out-Host
    if($result.Item.Destination){$result.Item.Destination | Format-List | Out-Host}
    Write-Host 'When both mailbox properties are set, ForwardingAddress takes precedence. KeepLocalCopy applies to mailbox forwarding only.'
    foreach($rule in $result.Item.ForwardingRules){$rule | Select-Object Mailbox,RuleName,Enabled,IsValid,Priority,Action,Description,StopProcessingRules,Conditions | Format-List | Out-Host;$rule.Targets | Format-List | Out-Host}
    Write-Host $report.Scope -ForegroundColor DarkGray
    Wait-Key
   }
   'F'{$filter=(Read-Host 'Literal mailbox, alias, display name or forwarding destination filter (Enter clears)').Trim()}
   'A'{$forwardOnly=-not $forwardOnly}
   'E'{
    Save-MailCsv @(Convert-TenantForwardingCsv $report) 'tenant-mailbox-forwarding'
    if($report.RuleActions.Count){
     $flat=@($report.RuleActions | ForEach-Object {[pscustomobject]@{Mailbox=$_.Mailbox;RuleName=$_.RuleName;Enabled=$_.Enabled;IsValid=$_.IsValid;Priority=$_.Priority;Action=$_.Action;Targets=(@($_.Targets | ForEach-Object {if($_.SmtpAddress){$_.SmtpAddress}else{$_.RawTarget+' (unresolved)'}}) -join '; ');Description=$_.Description;Conditions=$_.Conditions}})
     Save-MailCsv $flat 'tenant-forwarding-rule-actions'
    }
    Wait-Key
   }
   'J'{Save-Evidence $report 'tenant-forwarding-report';Wait-Key}
   'R'{try{$report=Get-TenantForwardingReport -IncludeInboxRules:$includeRules}catch{Write-Warning ('Refresh failed; exiting instead of displaying stale results: '+$_.Exception.Message);Wait-Key;return}}
   default{return}
  }
 }
}

function Permissions {
 EXO-Ready
 $u=Ask-UPN
 $mb=Get-Mailbox -Identity $u -ErrorAction Stop
 $full=@(Get-MailboxPermission -Identity $u -ErrorAction Stop)
 $sendAs=@(Get-RecipientPermission -Identity $u -ErrorAction Stop)
 $onBehalf=@($mb.GrantSendOnBehalfTo)
 while($true) {
  Head 'Mailbox permissions'
  Write-Field 'Mailbox' $u 'Info'
  Write-Host "Full access entries: $($full.Count)"
  Write-Field 'Send As entries' $($sendAs.Count)
  Write-Field 'Send on Behalf' $($onBehalf.Count)
  Write-Menu "[1] Full access permissions`n[2] Send As permissions`n[3] Send on Behalf delegates`n[4] All raw returned properties`n[5] Export all permission evidence`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()) {
   '1' {Head 'Full access'; $full | Select-Object Identity,User,AccessRights,Deny,IsInherited | Format-Table -AutoSize -Wrap | Out-Host;Wait-Key}
   '2' {Head 'Send As'; $sendAs | Select-Object Identity,Trustee,AccessRights,IsInherited | Format-Table -AutoSize -Wrap | Out-Host;Wait-Key}
   '3' {Head 'Send on Behalf'; $onBehalf | Format-List * | Out-Host;Wait-Key}
   '4' {Head 'All permissions'; $full | Format-List * -Force | Out-Host; $sendAs | Format-List * -Force | Out-Host; $mb | Format-List GrantSendOnBehalfTo | Out-Host;Wait-Key}
   '5' {
    $payload=[pscustomobject]@{
     Mailbox=$u
     FullAccess=@($full | ForEach-Object {Convert-ExchangeEvidence $_})
     SendAs=@($sendAs | ForEach-Object {Convert-ExchangeEvidence $_})
     SendOnBehalf=@($onBehalf | ForEach-Object {[string]$_})
    }
    Save-Evidence $payload 'mailbox-permissions';Wait-Key
   }
   '0' {return}
  }
 }
}
# Microsoft Entra ID Protection: risk detections are service findings, not proof of compromise.
function Assert-RiskScopes {
 Graph-Ready
 $granted=@((Get-MgContext).Scopes)
 $required=@('IdentityRiskyUser.Read.All','IdentityRiskEvent.Read.All')
 $missing=@($required | Where-Object {$_ -notin $granted})
 if($missing.Count){throw "Missing Graph delegated scopes: $($missing -join ', '). Disconnect Graph and reconnect from Connections to consent to these permissions."}
}
function Get-RiskPaged([string]$uri) {
 $records=[System.Collections.Generic.List[object]]::new()
 while($uri){
  $page=Invoke-MgGraphRequest -Method GET -Uri $uri -ErrorAction Stop
  foreach($item in @($page.value)){if($null -ne $item){$records.Add($item)}}
  $uri=$page.'@odata.nextLink'
 }
 return $records.ToArray()
}
function Get-RiskLocation($location) {
 if(-not $location){return 'Unknown'}
 $parts=@($location.city,$location.state,$location.countryOrRegion) | Where-Object {$_}
 if(-not $parts.Count){return 'Unknown'}
 return ($parts -join ', ')
}
function Show-RiskDetections([string]$upn='') {
 Assert-RiskScopes
 $uri='https://graph.microsoft.com/v1.0/identityProtection/riskDetections?$top=100'
 if($upn){$safe=$upn.Replace("'","''");$uri += "&`$filter=userPrincipalName eq '$safe'"}
 $events=@(Get-RiskPaged $uri)
 while($true){
  Head 'Risk detections / travel anomalies'
  Write-Field 'Target' $(if($upn){$upn}else{'Tenant-wide'}) 'Info'
  Write-Field 'Risk detections' $events.Count 'Info'
  Write-Host 'Travel-related findings are Microsoft Entra detections, not locally inferred impossibility.' -ForegroundColor Yellow
  $travel=@($events | Where-Object {($_.riskEventType -match 'travel|impossible') -or ($_.riskEventType -eq 'unlikelyTravel')})
  Write-Field 'Travel-related findings' $travel.Count 'Warning'
  Write-Menu '[1] All detections'
  Write-Menu '[2] Travel-related detections only'
  Write-Menu '[E] Export detections (JSON)'
  Write-Menu '[0] Back'
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  if($choice -eq '0'){return}
  if($choice -eq 'E'){Save-Evidence $events 'risk-detections';Wait-Key;continue}
  if($choice -notin @('1','2')){continue}
  $selected=if($choice -eq '2'){@($travel)}else{@($events)}
  if(-not $selected.Count){Write-Warning 'No matching detections were returned.';Wait-Key;continue}
  for($i=0;$i -lt $selected.Count;$i++){
   $e=$selected[$i]
   Write-Host "[$($i+1)] " -ForegroundColor Cyan -NoNewline
   Write-Host "$($e.detectedDateTime)  $($e.userPrincipalName)  $($e.riskEventType)  $($e.riskLevel)" -ForegroundColor $(if($e.riskLevel -eq 'high'){'Red'}elseif($e.riskLevel -eq 'medium'){'Yellow'}else{'White'})
  }
  $pick=(Read-Host 'Inspect number (Enter to return)').Trim()
  $n=0
  if([int]::TryParse($pick,[ref]$n) -and $n -ge 1 -and $n -le $selected.Count){
   $e=$selected[$n-1]
   Head 'Risk detection details'
   foreach($field in @('userPrincipalName','riskEventType','riskLevel','riskState','riskDetail','detectedDateTime','activityDateTime','ipAddress','source','detectionTimingType','requestId','correlationId','id')){Write-Field $field $e.$field}
   Write-Field 'Location' (Get-RiskLocation $e.location) 'Info'
   Write-Menu '[R] Raw record'
   if((Read-Host 'Select (Enter to return)').Trim().ToUpperInvariant() -eq 'R'){Raw-Record $e}
   Wait-Key
  }
 }
}
function Show-RiskyUsers {
 Assert-RiskScopes
 $users=@(Get-RiskPaged 'https://graph.microsoft.com/v1.0/identityProtection/riskyUsers?$top=100')
 while($true){
  Head 'Microsoft Entra risky users'
  Write-Field 'Returned risky users' $users.Count 'Info'
  Write-Host 'Requires Entra ID Protection licensing, permissions and available detections.' -ForegroundColor Yellow
  for($i=0;$i -lt $users.Count;$i++){
   $u=$users[$i]
   Write-Host "[$($i+1)] " -ForegroundColor Cyan -NoNewline
   Write-Host "$($u.userPrincipalName)  $($u.riskLevel)  $($u.riskState)  $($u.riskLastUpdatedDateTime)" -ForegroundColor $(if($u.riskLevel -eq 'high'){'Red'}elseif($u.riskLevel -eq 'medium'){'Yellow'}else{'White'})
  }
  Write-Menu '[E] Export risky users (JSON)'
  Write-Menu '[0] Back'
  $pick=(Read-Host 'Inspect number, E or 0').Trim().ToUpperInvariant()
  if($pick -eq '0'){return}
  if($pick -eq 'E'){Save-Evidence $users 'risky-users';Wait-Key;continue}
  $n=0
  if([int]::TryParse($pick,[ref]$n) -and $n -ge 1 -and $n -le $users.Count){
   $u=$users[$n-1]
   Head 'Risky user details'
   foreach($field in @('userPrincipalName','userDisplayName','riskLevel','riskState','riskDetail','riskLastUpdatedDateTime','isDeleted','id')){Write-Field $field $u.$field}
   Write-Menu '[1] View this user risk detections'
   Write-Menu '[R] Raw record'
   $c=(Read-M365MenuChoice).Trim().ToUpperInvariant()
   if($c -eq '1'){Show-RiskDetections $u.userPrincipalName}
   if($c -eq 'R'){Raw-Record $u;Wait-Key}
  }
 }
}
function Risk-Menu {
 while($true){
  Head 'Identity Protection / risky sign-ins'
  Write-Menu '[1] List risky users (tenant-wide)'
  Write-Menu '[2] View risk detections (tenant-wide)'
  Write-Menu '[3] Risk detections for a specific user'
  Write-Menu '[4] Travel / unusual location detections'
  Write-Menu '[0] Back'
  $c=(Read-M365MenuChoice).Trim()
  if($c -eq '0'){return}
  try{switch($c){
   '1'{Show-RiskyUsers}
   '2'{Show-RiskDetections}
   '3'{$upn=Ask-UPN;Show-RiskDetections $upn}
   '4'{Show-RiskDetections}
  }}catch{Write-Host "Risk query failed: $($_.Exception.Message)" -ForegroundColor Red;Wait-Key}
 }
}

function Signins { Graph-Ready; $u=Ask-UPN; Signins-ForUser $u }
function Fetch-Audit([string]$ip,[datetime]$start,[datetime]$end) { EXO-Ready; $all=[System.Collections.Generic.List[object]]::new(); $session=[guid]::NewGuid().ToString(); do { $batch=@(Search-UnifiedAuditLog -StartDate $start -EndDate $end -IPAddresses $ip -SessionId $session -SessionCommand ReturnLargeSet -ResultSize 5000 -ErrorAction Stop); foreach($r in $batch){$all.Add($r)}; if($all.Count -ge 50000){Write-Warning 'Audit query reached the 50,000 record session cap; results may be incomplete.';break} } while($batch.Count -gt 0); return $all.ToArray() }
function Investigate-IP([string]$ip='') { if(-not $ip){$ip=(Read-Host 'IP address').Trim()}; $parsed=$null; if(-not [System.Net.IPAddress]::TryParse($ip,[ref]$parsed)){throw 'Invalid IP address'}; $since=Date-Window; $start=[datetime]::Parse($since).ToUniversalTime(); $end=(Get-Date).ToUniversalTime(); $sign=@();$audit=@();$errors=[System.Collections.Generic.List[string]]::new(); try { Graph-Ready; Need 'Microsoft.Graph.Reports'; $sign=@(Get-MgAuditLogSignIn -Filter "ipAddress eq '$ip' and createdDateTime ge $since" -All -ErrorAction Stop) }catch{ $errors.Add("Graph sign-ins unavailable: $($_.Exception.Message)") }; try { $audit=@(Fetch-Audit $ip $start $end) }catch{ $errors.Add("Unified Audit Log unavailable: $($_.Exception.Message)") }; while($true){ Head 'Tenant-wide IP investigation'; Write-Field 'IP' $ip 'Info'; Write-Host "Sign-ins: $($sign.Count) | Audit events: $($audit.Count)"; Write-Host "Distinct sign-in users: $(@($sign | Select-Object -ExpandProperty UserPrincipalName -Unique).Count)"; foreach($e in $errors){Write-Warning $e}; Write-Menu "[1] All sign-ins`n[2] Successful sign-ins`n[3] Failed sign-ins`n[4] Accounts observed`n[5] Unified Audit Log`n[6] Exchange audit activity`n[7] SharePoint/OneDrive audit activity`n[8] Administrative audit activity`n[R] All raw evidence`n[E] Export combined JSON`n[0] Back"; $c=(Read-M365MenuChoice).Trim().ToUpperInvariant(); switch($c){ '1'{Browse $sign 'IP sign-ins' 'sign'} '2'{Browse @($sign|Where-Object {$_.Status.ErrorCode -eq 0}) 'Successful sign-ins' 'sign'} '3'{Browse @($sign|Where-Object {$_.Status.ErrorCode -ne 0}) 'Failed sign-ins' 'sign'} '4'{Head 'Accounts observed';$sign|Group-Object UserPrincipalName|Select-Object Count,Name|Format-Table -AutoSize|Out-Host;Wait-Key} '5'{Browse $audit 'Unified audit results' 'audit'} '6'{Browse @($audit|Where-Object {$_.AuditData -match '"Workload"\s*:\s*"Exchange"'}) 'Exchange audit' 'audit'} '7'{Browse @($audit|Where-Object {$_.AuditData -match '"Workload"\s*:\s*"(SharePoint|OneDrive)"'}) 'Files audit' 'audit'} '8'{Browse @($audit|Where-Object {$_.AuditData -match '"Workload"\s*:\s*"(AzureActiveDirectory|MicrosoftEntra)"'}) 'Admin audit' 'audit'} 'R'{Raw-Record ([pscustomobject]@{Ip=$ip;SignIns=$sign;Audit=$audit;Errors=$errors.ToArray()});Wait-Key} 'E'{Save-Evidence ([pscustomobject]@{Ip=$ip;From=$since;To=$end;SignIns=$sign;Audit=$audit;Errors=$errors.ToArray()}) 'ip-investigation';Wait-Key} '0'{return} } } }
function Full-UserInvestigation {
 Graph-Ready
 $upn=Ask-UPN
 $days=7
 $from=(Get-Date).ToUniversalTime().AddDays(-$days).ToString('yyyy-MM-ddTHH:mm:ssZ')
 $result=[ordered]@{TargetUPN=$upn;CollectedAtUtc=(Get-Date).ToUniversalTime().ToString('o');LookbackDays=$days;User=$null;MFARegistration=$null;Licenses=$null;SignIns=@();Mailbox=$null;InboxRules=@();FullAccess=@();SendAs=@();SendOnBehalf=@();Errors=[ordered]@{}}
 Write-Host "Collecting read-only investigation for $upn ..."
 try {
  $identity=Resolve-GraphUser $upn
  $id=$identity.Id
  $raw=Get-GraphRaw ("https://graph.microsoft.com/v1.0/users/$id"+'?$select=id,displayName,userPrincipalName,accountEnabled,createdDateTime,assignedLicenses,licenseAssignmentStates,signInActivity')
  $result.User=ConvertFrom-Json -InputObject $raw -Depth 100
 } catch { $result.Errors['Account']=$_.Exception.Message }
 if($result.User){
  try {$reg=Get-MfaRegistration $id; $result.MFARegistration=$reg.Data; if($reg.Error){$result.Errors['MFA']=$reg.Error}} catch {$result.Errors['MFA']=$_.Exception.Message}
  try {
   $inventory=Get-LicenseInventory $id
   $result.Licenses=[pscustomobject]@{Assigned=$result.User.assignedLicenses;AssignmentStates=$result.User.licenseAssignmentStates;Details=$inventory.Details;TenantSkus=@($inventory.SkuById.Values)}
   if($inventory.SkuError){$result.Errors['SKU']=$inventory.SkuError}
   if($inventory.DetailError){$result.Errors['LicenseDetails']=$inventory.DetailError}
  } catch {$result.Errors['Licenses']=$_.Exception.Message}
 }
 try {
  Need 'Microsoft.Graph.Reports'
  $safe=$upn.Replace("'","''")
  $result.SignIns=@(Get-MgAuditLogSignIn -Filter "userPrincipalName eq '$safe' and createdDateTime ge $from" -All -ErrorAction Stop)
 } catch {$result.Errors['SignIns']=$_.Exception.Message}
 try {
  EXO-Ready
  $mb=Get-Mailbox -Identity $upn -ErrorAction Stop
  $result.Mailbox=Convert-ExchangeEvidence $mb
  $result.SendOnBehalf=@($mb.GrantSendOnBehalfTo | ForEach-Object {[string]$_})
  try {$result.InboxRules=@(Get-InboxRule -Mailbox $upn -IncludeHidden -ErrorAction Stop | ForEach-Object {Convert-ExchangeEvidence $_})} catch {$result.Errors['InboxRules']=$_.Exception.Message}
  try {$result.FullAccess=@(Get-MailboxPermission -Identity $upn -ErrorAction Stop | ForEach-Object {Convert-ExchangeEvidence $_})} catch {$result.Errors['FullAccess']=$_.Exception.Message}
  try {$result.SendAs=@(Get-RecipientPermission -Identity $upn -ErrorAction Stop | ForEach-Object {Convert-ExchangeEvidence $_})} catch {$result.Errors['SendAs']=$_.Exception.Message}
 } catch {$result.Errors['Mailbox']=$_.Exception.Message}
 $failed=@($result.SignIns | Where-Object {$_.Status.ErrorCode -ne 0})
 $ips=@($result.SignIns | Where-Object {$_.IpAddress} | Select-Object -ExpandProperty IpAddress -Unique)
 $caFailed=@($result.SignIns | Where-Object {$_.ConditionalAccessStatus -eq 'failure'})
 $forwardRules=@($result.InboxRules | Where-Object {$_.ForwardTo -or $_.RedirectTo -or $_.ForwardAsAttachmentTo})
 while($true){
  Head 'Full user investigation'
  Write-Host "Target: $upn | Sign-in window: $days days | Collected: $($result.CollectedAtUtc)"
  Write-Host "`nACCOUNT" -ForegroundColor Cyan
  if($result.User){
   Write-Host "  Display name       : $($result.User.displayName)"
   Write-Host "  Account enabled    : $($result.User.accountEnabled)"
   Write-Host "  Assigned licenses  : $(@($result.User.assignedLicenses).Count)"
   Write-Host "  MFA registered     : $(if($result.MFARegistration){Value-OrUnknown $result.MFARegistration.isMfaRegistered}else{'Unavailable'})"
   Write-Host "  Last successful    : $($result.User.signInActivity.lastSuccessfulSignInDateTime)"
  }else{Write-Host '  Account details unavailable.'}
  Write-Host "`nSECURITY (OBSERVED SIGN-INS)" -ForegroundColor Cyan
  Write-Host "  Sign-ins retrieved : $($result.SignIns.Count)"
  Write-Host "  Failed sign-ins    : $($failed.Count)"
  Write-Host "  Unique source IPs  : $($ips.Count)"
  Write-Host "  CA failures        : $($caFailed.Count)"
  Write-Host "`nEXCHANGE ONLINE" -ForegroundColor Cyan
  if($result.Mailbox){
   Write-Host "  Forwarding address : $($result.Mailbox.ForwardingAddress)"
   Write-Host "  Forwarding SMTP    : $($result.Mailbox.ForwardingSmtpAddress)"
   Write-Host "  Inbox rules        : $($result.InboxRules.Count)"
   Write-Host "  Forwarding rules   : $($forwardRules.Count)"
   Write-Host "  Permission entries : $($result.FullAccess.Count + $result.SendAs.Count + $result.SendOnBehalf.Count) (includes inherited/system entries)"
  }else{Write-Host '  Mailbox data unavailable.'}
  if($result.Errors.Count){
   Write-Host "`nINCOMPLETE DATA: $($result.Errors.Keys -join ', ')" -ForegroundColor Yellow
   Write-Menu '[8] Show collection errors'
  }
  Write-Menu "[1] Account, licenses and MFA`n[2] Sign-in investigation`n[3] Source IPs (tenant-wide pivot)`n[4] Mailbox configuration`n[5] Forwarding and inbox rules`n[6] Mailbox permissions`n[7] Export collected investigation`n[9] Refresh investigation`n[0] Back"
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  switch($choice){
   '1' {User-Overview}
   '2' {Browse $result.SignIns 'Collected user sign-ins' 'sign'}
   '3' {
    Head 'Observed source IPs'
    for($i=0;$i -lt $ips.Count;$i++){Write-Host "[$($i+1)] $($ips[$i])"}
    $n=0;$pick=(Read-Host 'IP number (0 = Back)').Trim()
    if([int]::TryParse($pick,[ref]$n) -and $n -gt 0 -and $n -le $ips.Count){Investigate-IP $ips[$n-1]}
   }
   '4' {if($result.Mailbox){Show-ExchangeDetail $result.Mailbox 'Collected mailbox evidence' 'investigation-mailbox'}else{Write-Warning 'Mailbox unavailable';Wait-Key}}
   '5' {
    Head 'Collected forwarding and inbox rules'
    Write-Host "Forwarding address: $($result.Mailbox.ForwardingAddress)"
    Write-Host "Forwarding SMTP: $($result.Mailbox.ForwardingSmtpAddress)"
    for($i=0;$i -lt $result.InboxRules.Count;$i++){Write-Host "[$($i+1)] $($result.InboxRules[$i].Name)"}
    $n=0;$pick=(Read-Host 'Rule number (0 = Back)').Trim()
    if([int]::TryParse($pick,[ref]$n) -and $n -gt 0 -and $n -le $result.InboxRules.Count){Show-ExchangeDetail $result.InboxRules[$n-1] 'Collected inbox rule' 'investigation-rule'}
   }
   '6' {Head 'Collected mailbox permissions';$result.FullAccess|Format-List *|Out-Host;$result.SendAs|Format-List *|Out-Host;Write-Host "Send on behalf: $($result.SendOnBehalf -join ', ')";Wait-Key}
   '7' {Save-Evidence ([pscustomobject]$result) 'full-user-investigation';Wait-Key}
   '8' {Head 'Collection errors';$result.Errors.GetEnumerator()|Format-Table -AutoSize -Wrap|Out-Host;Wait-Key}
   '9' {return Full-UserInvestigation}
   '0' {return}
  }
 }
}

function Connection-Menu {
 while($true) {
  Head 'Connections'
  $ctx=$null
  $exo=@()
  try { $ctx=Graph-Context } catch { Write-Warning "Graph status unavailable: $($_.Exception.Message)" }
  try { $exo=@(EXO-Connections) } catch { Write-Warning "Exchange status unavailable: $($_.Exception.Message)" }
  Write-Section 'Connection status'
  Write-Field 'Graph' $(if($ctx){$ctx.Account}else{'Disconnected'}) $(if($ctx){'Good'}else{'Warning'})
  Write-Field 'Exchange' $(if($exo.Count){'Connected'}else{'Disconnected'}) $(if($exo.Count){'Good'}else{'Warning'})
  Write-Field 'Active target UPN' $(if($script:DefaultUPN){$script:DefaultUPN}else{'Not set'}) 'Info'
  Write-Field 'Saved targets' "$($script:SavedTargets.Count) (session only)"
  Write-Section 'Authentication'
  Write-Menu '[1] Connect Graph (browser or device code)'
  Write-Menu '[2] Connect Exchange Online (browser or device code)'
  Write-Menu '[3] Disconnect Graph'
  Write-Menu '[4] Disconnect Exchange Online'
  Write-Section 'Utilities'
  Write-Menu '[5] Check installed modules'
  Write-Menu '[6] Set/change default target UPN'
  Write-Menu '[7] Clear active target (retain saved targets)'
  Write-Menu '[8] Switch saved investigation target'
  Write-Menu '[9] Remove saved investigation target'
  Write-Menu '[0] Back'
  $choice=(Read-M365MenuChoice).Trim()
  try {
   switch($choice) {
    '1' { if($ctx){Write-Host 'Graph is already connected. Disconnect first to switch accounts.'; Wait-Key}else{Graph-Ready} }
    '2' { if($exo.Count){Write-Host 'Exchange is already connected. Disconnect first to switch accounts.'; Wait-Key}else{EXO-Ready} }
    '3' { if($ctx){Disconnect-MgGraph | Out-Null} }
    '4' { if($exo.Count){Disconnect-ExchangeOnline -Confirm:$false} }
    '5' {
     @('Microsoft.Graph.Authentication','Microsoft.Graph.Users','Microsoft.Graph.Reports','ExchangeOnlineManagement') |
      ForEach-Object {
       $m=Get-Module -ListAvailable -Name $_ | Sort-Object Version -Descending | Select-Object -First 1
       [pscustomobject]@{Module=$_;Installed=[bool]$m;Version=if($m){$m.Version}else{'-'}}
      } | Format-Table -AutoSize | Out-Host
     Wait-Key
    }
    '6' { Set-DefaultUPN }
    '7' { $script:DefaultUPN=$null; Write-Host 'Active target cleared.' }
    '8' { Choose-Target }
    '9' { Remove-Target }
    '0' {return}
   }
  } catch { Write-Host "Connection action failed: $($_.Exception.Message)" -ForegroundColor Red; Wait-Key }
 }
}

function Show-ConnectionSummary {
 $g='Disconnected'; $e='Disconnected'
 try { $ctx=Graph-Context; if($ctx){$g="Connected ($($ctx.Account))"} } catch {$g='Status unavailable'}
 try { $connections=@(EXO-Connections); if($connections.Count -gt 0){$e="Connected ($($connections[0].UserPrincipalName))"} } catch {$e='Status unavailable'}
 $target=if($script:DefaultUPN){$script:DefaultUPN}else{'Not set'}
 # Cache once per main-menu entry; arrow repaint must not query either service.
 $script:M365ConnectionHeader=@("Microsoft Graph: $g","Exchange Online: $e","Target user: $target")
 Write-Field 'Microsoft Graph' $g $(if($g -like 'Connected*'){'Good'}else{'Warning'})
 Write-Field 'Exchange Online' $e $(if($e -like 'Connected*'){'Good'}else{'Warning'})
 Write-Field 'Target user' $(if($script:DefaultUPN){$script:DefaultUPN}else{'Not set'}) 'Info'
 Write-Host ''
}


# Mail flow and quarantine investigations. Tenant operations are read-only.
function Ask-MailWindow {
 $daysText=(Read-Host 'Lookback days (1-90, default 7)').Trim()
 if(-not $daysText){$daysText='7'}
 $days=0
 if(-not [int]::TryParse($daysText,[ref]$days) -or $days -lt 1 -or $days -gt 90){throw 'Choose 1-90 days.'}
 return [pscustomobject]@{Start=(Get-Date).ToUniversalTime().AddDays(-$days);End=(Get-Date).ToUniversalTime();Days=$days}
}
function Ask-MailFilter {
 $sender=(Read-Host 'Sender (blank = any)').Trim()
 $recipient=(Read-Host 'Recipient (blank = any)').Trim()
 $subject=(Read-Host 'Subject contains (blank = any; client-side filter)').Trim()
 return [pscustomobject]@{Sender=$sender;Recipient=$recipient;Subject=$subject}
}
function Get-TraceResults($window,$filter) {
 EXO-Ready
 if(-not (Get-Command Get-MessageTraceV2 -ErrorAction SilentlyContinue)){throw 'Get-MessageTraceV2 is unavailable. Update ExchangeOnlineManagement and reconnect.'}
 $results=[System.Collections.Generic.List[object]]::new()
 $cursor=$window.Start
 while($cursor -lt $window.End){
  $end=$cursor.AddDays(10)
  if($end -gt $window.End){$end=$window.End}
  $params=@{StartDate=$cursor;EndDate=$end;ResultSize=5000;ErrorAction='Stop'}
  if($filter.Sender){$params.SenderAddress=$filter.Sender}
  if($filter.Recipient){$params.RecipientAddress=$filter.Recipient}
  $batch=@(Get-MessageTraceV2 @params)
  foreach($item in $batch){
   if(-not $filter.Subject -or [string]$item.Subject -like "*$($filter.Subject)*"){$results.Add($item)}
  }
  if($batch.Count -ge 5000){Write-Warning "Trace interval $cursor - $end returned 5000 results; additional pagination is required for exhaustive results."}
  $cursor=$end
 }
 return $results.ToArray()
}
function Show-MailTrace($filter=$null) {
 if(-not $filter){$filter=Ask-MailFilter}
 $window=Ask-MailWindow
 $records=@(Get-TraceResults $window $filter)
 while($true){
  Head 'Message trace'
  Write-Field 'Period' "$($window.Start.ToString('u')) to $($window.End.ToString('u'))" 'Info'
  Write-Field 'Results' $records.Count 'Info'
  $rows=@(for($i=0;$i -lt $records.Count;$i++){ $r=$records[$i]; [pscustomobject]@{No=$i+1;Received=$r.Received;SenderAddress=$r.SenderAddress;RecipientAddress=$r.RecipientAddress;Status=$r.Status;Subject=$r.Subject} })
  if($rows.Count){$rows|Select-Object -First 60|Format-Table -AutoSize -Wrap|Out-Host}
  if($records.Count -gt 60){Write-Warning 'Showing first 60; export includes all retrieved records.'}
  Write-Menu "[D] Delivery events for selected message`n[R] Raw message details`n[E] Export JSON`n[C] Export CSV`n[0] Back"
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  switch($choice){
   'D' {
    $n=0;$pick=(Read-Host 'Message number').Trim()
    if([int]::TryParse($pick,[ref]$n) -and $n -ge 1 -and $n -le $records.Count){
     $item=$records[$n-1]
     Get-MessageTraceDetailV2 -MessageTraceId $item.MessageTraceId -RecipientAddress $item.RecipientAddress -ErrorAction Stop | Format-List * | Out-Host
     Wait-Key
    }
   }
   'R' {$n=0;$pick=(Read-Host 'Message number').Trim();if([int]::TryParse($pick,[ref]$n) -and $n -ge 1 -and $n -le $records.Count){$records[$n-1]|Format-List *|Out-Host;Wait-Key}}
   'E' {Save-Evidence $records 'message-trace';Wait-Key}
   'C' {Save-MailCsv $records 'message-trace';Wait-Key}
   '0' {return}
  }
 }
}
function Save-MailCsv($items,[string]$label){
 New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
 $path=Join-Path $script:OutDir "$label-$(Get-Date -Format yyyyMMdd-HHmmss).csv"
 @($items) | Export-Csv -Path $path -NoTypeInformation -Encoding utf8
 Write-Field 'Saved' $path 'Good'
}
function Show-MailConfiguration {
 EXO-Ready
 while($true){
  Head 'Mail flow configuration'
  Write-Menu "[1] Transport rules`n[2] Inbound connectors`n[3] Outbound connectors`n[4] Accepted domains`n[5] Remote domains`n[6] Transport configuration`n[7] Outbound spam policies (forwarding)`n[0] Back"
  $c=(Read-M365MenuChoice).Trim()
  if($c -eq '0'){return}
  $items=switch($c){
   '1' {@(Get-TransportRule -ErrorAction Stop)}
   '2' {@(Get-InboundConnector -ErrorAction Stop)}
   '3' {@(Get-OutboundConnector -ErrorAction Stop)}
   '4' {@(Get-AcceptedDomain -ErrorAction Stop)}
   '5' {@(Get-RemoteDomain -ErrorAction Stop)}
   '6' {@(Get-TransportConfig -ErrorAction Stop)}
   '7' {@(Get-HostedOutboundSpamFilterPolicy -ErrorAction Stop)}
   default { @() }
  }
  if($c -in @('1','2','3','4','5','6','7')){
   $items | Format-List * | Out-Host
   if((Read-Host 'Export JSON? (y/N)').Trim() -match '^(y|yes)$'){Save-Evidence $items 'mail-configuration'}
   Wait-Key
  }
 }
}
function Get-QuarantineResults($window,$filter){
 EXO-Ready
 if(-not (Get-Command Get-QuarantineMessage -ErrorAction SilentlyContinue)){throw 'Quarantine cmdlets unavailable for this account/session.'}
 $items=[System.Collections.Generic.List[object]]::new()
 for($page=1;$page -le 20;$page++){
  $params=@{StartReceivedDate=$window.Start;EndReceivedDate=$window.End;Page=$page;PageSize=1000;ErrorAction='Stop'}
  if($filter.Sender){$params.SenderAddress=$filter.Sender}
  if($filter.Recipient){$params.RecipientAddress=$filter.Recipient}
  $batch=@(Get-QuarantineMessage @params)
  foreach($r in $batch){if(-not $filter.Subject -or [string]$r.Subject -like "*$($filter.Subject)*"){$items.Add($r)}}
  if($batch.Count -lt 1000){break}
  if($page -eq 20){Write-Warning 'Quarantine result limit reached (20,000 raw records). Narrow filters to retrieve more.'}
 }
 return $items.ToArray()
}
function Export-QuarantineEml($message){
 if(-not (Get-Command Export-QuarantineMessage -ErrorAction SilentlyContinue)){throw 'Export-QuarantineMessage is unavailable or not permitted.'}
 $answer=(Read-Host 'Export potentially malicious email to local disk? Type EXPORT').Trim()
 if($answer -cne 'EXPORT'){Write-Warning 'Cancelled.';return}
 $result=Export-QuarantineMessage -Identity $message.Identity -ErrorAction Stop
 $payload=$result.Eml
 if($payload -is [array]){$payload=$payload -join ''}
 if(-not $payload){throw 'Export returned no Eml payload; inspect cmdlet output and supported export format.'}
 $bytes=[Convert]::FromBase64String([string]$payload)
 New-Item -ItemType Directory -Force -Path $script:OutDir | Out-Null
 $folder=Join-Path $script:OutDir 'quarantine'
 New-Item -ItemType Directory -Force -Path $folder | Out-Null
 $safe=([string]$message.Identity -replace '[^a-zA-Z0-9_-]','_')
 if($safe.Length -gt 70){$safe=$safe.Substring(0,70)}
 $path=Join-Path $folder "quarantine-$safe-$(Get-Date -Format yyyyMMdd-HHmmssfff).eml"
 [System.IO.File]::WriteAllBytes($path,$bytes)
 Write-Field 'Exported' $path 'Good'
}
function Show-Quarantine($filter=$null){
 if(-not $filter){$filter=Ask-MailFilter}
 $window=Ask-MailWindow
 $records=@(Get-QuarantineResults $window $filter)
 while($true){
  Head 'Security / Quarantine'
  Write-Field 'Results' $records.Count 'Info'
  for($i=0;$i -lt [math]::Min($records.Count,60);$i++){
   $r=$records[$i]
   Write-Host ('[{0}] {1} | {2} -> {3} | {4} | {5}' -f ($i+1),$r.ReceivedTime,$r.SenderAddress,($r.RecipientAddress -join ','),$r.Type,$r.Subject) -ForegroundColor $(if($r.Type -match 'malware|phish'){'Red'}else{'White'})
  }
  if($records.Count -gt 60){Write-Warning 'Showing first 60. Narrow the search to select later records.'}
  Write-Menu "[D] View message details`n[P] Preview (metadata/preview cmdlet)`n[X] Export selected EML`n[B] Batch export first 60 EML files (confirmation per message)`n[E] Export metadata JSON`n[C] Export metadata CSV`n[0] Back"
  $c=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  if($c -eq '0'){return}
  if($c -eq 'E'){Save-Evidence $records 'quarantine';Wait-Key;continue}
  if($c -eq 'C'){Save-MailCsv $records 'quarantine';Wait-Key;continue}
  if($c -eq 'B'){
   foreach($r in ($records | Select-Object -First 60)){try{Export-QuarantineEml $r}catch{Write-Warning $_.Exception.Message}}
   Wait-Key;continue
  }
  if($c -notin @('D','P','X')){continue}
  $n=0;$pick=(Read-Host 'Message number').Trim()
  if(-not [int]::TryParse($pick,[ref]$n) -or $n -lt 1 -or $n -gt [math]::Min($records.Count,60)){continue}
  $item=$records[$n-1]
  switch($c){
   'D' {$item|Format-List *|Out-Host}
   'P' {if(Get-Command Preview-QuarantineMessage -ErrorAction SilentlyContinue){Preview-QuarantineMessage -Identity $item.Identity -ErrorAction Stop | Format-List * | Out-Host}else{Write-Warning 'Preview cmdlet unavailable.'}}
   'X' {Export-QuarantineEml $item}
  }
  Wait-Key
 }
}
function Show-SecurityPolicies {
 EXO-Ready
 while($true){
  Head 'Security policies'
  Write-Menu "[1] Anti-spam policies`n[2] Anti-phishing policies`n[3] Anti-malware policies`n[4] Quarantine policies`n[0] Back"
  $c=(Read-M365MenuChoice).Trim()
  if($c -eq '0'){return}
  $items=switch($c){
   '1' {@(Get-HostedContentFilterPolicy -ErrorAction Stop)}
   '2' {@(Get-AntiPhishPolicy -ErrorAction Stop)}
   '3' {@(Get-MalwareFilterPolicy -ErrorAction Stop)}
   '4' {@(Get-QuarantinePolicy -ErrorAction Stop)}
   default {@()}
  }
  if($c -in @('1','2','3','4')){$items|Format-List *|Out-Host;Wait-Key}
 }
}
function Investigate-Email {
 $filter=Ask-MailFilter
 $window=Ask-MailWindow
 $traces=@();$quarantine=@();$errors=[System.Collections.Generic.List[string]]::new()
 try{$traces=@(Get-TraceResults $window $filter)}catch{$errors.Add("Message trace: $($_.Exception.Message)")}
 try{$quarantine=@(Get-QuarantineResults $window $filter)}catch{$errors.Add("Quarantine: $($_.Exception.Message)")}
 while($true){
  Head 'Unified email investigation'
  Write-Field 'Sender' $filter.Sender 'Info'
  Write-Field 'Recipient' $filter.Recipient 'Info'
  Write-Field 'Subject filter' $filter.Subject 'Info'
  Write-Field 'Trace results' $traces.Count 'Good'
  Write-Field 'Quarantine results' $quarantine.Count 'Warning'
  foreach($err in $errors){Write-Warning $err}
  Write-Menu "[1] Trace results`n[2] Quarantine results`n[3] Export combined JSON`n[0] Back"
  $c=(Read-M365MenuChoice).Trim()
  switch($c){
   '1' {$traces|Select-Object Received,SenderAddress,RecipientAddress,Status,Subject|Format-Table -AutoSize -Wrap|Out-Host;Wait-Key}
   '2' {$quarantine|Select-Object ReceivedTime,SenderAddress,RecipientAddress,Type,Subject|Format-Table -AutoSize -Wrap|Out-Host;Wait-Key}
   '3' {Save-Evidence ([pscustomobject]@{Start=$window.Start;End=$window.End;Filter=$filter;Trace=$traces;Quarantine=$quarantine;Errors=$errors.ToArray()}) 'email-investigation';Wait-Key}
   '0' {return}
  }
 }
}
function Mail-FlowMenu {
 while($true){
  Head 'Mail flow'
  Write-Menu "[1] Search message trace`n[2] Transport rules, connectors and domains`n[3] Unified email investigation`n[0] Back"
  $c=(Read-M365MenuChoice).Trim()
  try{switch($c){'1'{Show-MailTrace} '2'{Show-MailConfiguration} '3'{Investigate-Email} '0'{return}}}catch{Write-Host "Mail flow error: $($_.Exception.Message)" -ForegroundColor Red;Wait-Key}
 }
}
function Connect-DeletedMail {
 Need 'Microsoft.Graph.Authentication'
 if(Get-MgContext){Disconnect-MgGraph -ErrorAction Stop | Out-Null}
 Graph-Connect -MailOnly
}
function Get-DeletedMailSnapshot {
 param([string]$Mailbox,[ValidateSet('deleteditems','recoverableitemsdeletions')][string]$Folder,[ValidateRange(1,2000)][int]$Limit=500)
 if([string]::IsNullOrWhiteSpace($Mailbox)){throw 'Mailbox UPN is required.'}
 $target=[uri]::EscapeDataString($Mailbox)
 $base="https://graph.microsoft.com/v1.0/users/$target/mailFolders/$Folder/messages"
 $uri=$base+'?$top=100&$orderby=lastModifiedDateTime%20desc&$select=id,subject,from,toRecipients,receivedDateTime,lastModifiedDateTime,internetMessageId,hasAttachments,parentFolderId,bodyPreview'
 $items=[Collections.Generic.List[object]]::new();$seen=[Collections.Generic.HashSet[string]]::new();$visited=[Collections.Generic.HashSet[string]]::new();$failure=$null;$truncated=$false
 try{
  while($uri){
   $next=[uri]$uri
   if($next.Scheme -ne 'https' -or $next.Host -ne 'graph.microsoft.com' -or $next.Port -ne 443 -or $next.UserInfo -or $next.Fragment -or $next.AbsolutePath -ne ([uri]$base).AbsolutePath){throw 'Rejected an unexpected Graph pagination URL.'}
   if(-not $visited.Add($uri) -or $visited.Count -gt 100){throw 'Graph pagination repeated or exceeded its limit.'}
   $page=ConvertFrom-Json -InputObject (Get-GraphRaw $uri) -Depth 100
   if($null -eq $page.value){throw 'Graph returned no message collection.'}
   foreach($message in @($page.value)){
    if(-not $message.id){throw 'Graph returned a message without an ID.'}
    if($seen.Add([string]$message.id)){
     if($items.Count -ge $Limit){$truncated=$true;break}
     $items.Add($message)
    }
   }
   $uri=$page.'@odata.nextLink'
   if($truncated -or ($items.Count -ge $Limit -and $uri)){$truncated=$true;break}
  }
 }catch{$failure=$_.Exception.Message}
 [pscustomobject]@{Mailbox=$Mailbox;Folder=$Folder;FetchedAtUtc=[datetime]::UtcNow.ToString('o');Items=$items.ToArray();Complete=([string]::IsNullOrEmpty($failure) -and -not $truncated);Truncated=$truncated;Error=$failure;Note='Only messages directly in this folder are listed. Received/modified times are not deletion times. Absence does not prove a message never existed.'}
}
function Export-DeletedMailEml {
 param([string]$Mailbox,[string]$Folder,$Message,[string]$Directory=$script:OutDir)
 if(-not $Message.id){throw 'Message ID required.'}
 $uri='https://graph.microsoft.com/v1.0/users/'+[uri]::EscapeDataString($Mailbox)+'/messages/'+[uri]::EscapeDataString([string]$Message.id)+'/$value'
 $response=$null;$stream=$null;$memory=$null;$file=$null;$manifest=$null;$fileCreated=$false;$manifestCreated=$false
 try{
  $response=Invoke-MgGraphRequest -Method GET -Uri $uri -OutputType HttpResponseMessage -ErrorAction Stop
  if(-not $response.IsSuccessStatusCode){throw "MIME export HTTP $([int]$response.StatusCode). The message may have moved or access may have changed; refresh the list."}
  $max=50MB
  if($response.Content.Headers.ContentLength -gt $max){throw 'EML exceeds the 50 MiB export limit.'}
  $stream=$response.Content.ReadAsStreamAsync().GetAwaiter().GetResult();$memory=[IO.MemoryStream]::new();$buffer=[byte[]]::new(65536)
  while(($read=$stream.Read($buffer,0,$buffer.Length)) -gt 0){if($memory.Length+$read -gt $max){throw 'EML exceeds the 50 MiB export limit.'};$memory.Write($buffer,0,$read)}
  if(-not $memory.Length){throw 'Graph returned an empty MIME payload.'}
  $bytes=$memory.ToArray();$sha=[Security.Cryptography.SHA256]::Create();try{$hash=([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
  $null=[IO.Directory]::CreateDirectory($Directory);$stem='deleted-mail-'+[guid]::NewGuid().ToString('N');$file=Join-Path $Directory ($stem+'.eml');$manifest=Join-Path $Directory ($stem+'.json')
  $handle=[IO.File]::Open($file,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write);$fileCreated=$true;try{$handle.Write($bytes,0,$bytes.Length)}finally{$handle.Dispose()}
  $evidence=[pscustomobject]@{Mailbox=$Mailbox;Folder=$Folder;ExportedAtUtc=[datetime]::UtcNow.ToString('o');Message=$Message;EmlFile=[IO.Path]::GetFileName($file);Bytes=$bytes.Length;SHA256=$hash;Note='MIME bytes returned by Microsoft Graph; not proof of original delivery bytes or deletion time.'}
  $json=ConvertTo-Json $evidence -Depth 50
  $handle=[IO.File]::Open($manifest,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write);$manifestCreated=$true;try{$data=[Text.UTF8Encoding]::new($false).GetBytes($json);$handle.Write($data,0,$data.Length)}finally{$handle.Dispose()}
  return [pscustomobject]@{Eml=$file;Manifest=$manifest;SHA256=$hash}
 }catch{if($fileCreated){[IO.File]::Delete($file)};if($manifestCreated){[IO.File]::Delete($manifest)};throw}
 finally{if($stream){$stream.Dispose()};if($memory){$memory.Dispose()};if($response){$response.Dispose()}}
}
function Show-DeletedMailFolder {
 param([string]$Mailbox,[string]$Folder)
 $snapshot=Get-DeletedMailSnapshot -Mailbox $Mailbox -Folder $Folder
 while($true){
  Head 'Deleted email results'
  Write-Field 'Mailbox' $Mailbox 'Info';Write-Field 'Folder' $Folder;Write-Host 'Newest modified first (not a deletion-time order). Exported EML can be opened in the browser Email analyser.' -ForegroundColor DarkGray;Write-Field 'Loaded messages' $snapshot.Items.Count
  Write-Field 'Complete enumeration' $snapshot.Complete $(if($snapshot.Complete){'Good'}else{'Warning'})
  Write-Host $snapshot.Note -ForegroundColor DarkGray
  if($snapshot.Error){Write-Warning ('Incomplete/unavailable: '+$snapshot.Error)}
  if($snapshot.Truncated){Write-Warning 'Result cap reached (500). Export covers loaded results only.'}
  Write-Menu "[1] Browse loaded messages`n[E] Export loaded metadata JSON`n[X] Export up to 100 loaded messages as EML`n[R] Refresh`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()){
   '0'{return}
   'R'{$snapshot=Get-DeletedMailSnapshot -Mailbox $Mailbox -Folder $Folder}
   'E'{Save-Evidence $snapshot 'deleted-mail-metadata';Wait-Key}
   'X'{
    $count=[math]::Min(100,$snapshot.Items.Count)
    if(-not $count){Write-Warning 'No loaded messages to export.';Wait-Key;continue}
    if((Read-Host "Export first $count loaded messages to $script:OutDir? Type YES").Trim() -cne 'YES'){continue}
    foreach($message in @($snapshot.Items|Select-Object -First $count)){try{$saved=Export-DeletedMailEml -Mailbox $Mailbox -Folder $Folder -Message $message;Write-Host "Saved: $($saved.Eml)" -ForegroundColor Green}catch{Write-Warning "Export failed for message $($message.id): $($_.Exception.Message)"}}
    Wait-Key
   }
   '1'{
    $result=Show-M365RecordMenu $snapshot.Items 'Deleted email messages' {param($row,$index) "$($row.receivedDateTime) | $($row.from.emailAddress.address) | $($row.subject)"}
    if($result.Action -ne 'Select'){continue}
    $item=$result.Item
    while($true){
     Head 'Deleted email details';Raw-Record $item
     Write-Menu "[E] Export this message as EML + evidence JSON`n[0] Back"
     $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant();if($choice -eq '0'){break}
     if($choice -eq 'E'){try{$saved=Export-DeletedMailEml -Mailbox $Mailbox -Folder $Folder -Message $item;Write-Host "Saved: $($saved.Eml)`nEvidence: $($saved.Manifest)" -ForegroundColor Green}catch{Write-Warning $_.Exception.Message};Wait-Key}
    }
   }
  }
 }
}
function Show-DeletedMail {
 if(-not $DeletedMailSession){
  Write-Host 'Opening an isolated mail session. Existing admin Graph and Exchange sessions stay connected. Return here by selecting Back in the mail session.' -ForegroundColor Cyan
  $pwsh=(Get-Process -Id $PID).Path
  & $pwsh -NoLogo -NoProfile -File $script:ToolkitPath -DeletedMailSession
  return
 }
 Need 'Microsoft.Graph.Authentication'
 while($true){
  Head 'Deleted email browsing and export'
  $ctx=Get-MgContext -ErrorAction SilentlyContinue
  Write-Field 'Connected account' $(if($ctx){$ctx.Account}else{'Not connected'}) 'Info'
  Write-Host 'Sign in as the affected user for their own mailbox. Access to another mailbox requires existing delegated mailbox access; an admin role alone is insufficient.'
  Write-Host 'Read-only: no restore, move, deletion, permission changes or retention changes. Purged/hold-only records need a separate Purview/eDiscovery workflow.' -ForegroundColor DarkGray
  Write-Menu "[C] Sign in / switch account for mail access`n[1] My Deleted Items`n[2] My Recoverable Items - Deletions`n[3] Another accessible mailbox`n[0] Back"
  $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant()
  if($choice -eq '0'){return}
  try{
   if($choice -eq 'C'){Connect-DeletedMail;continue}
   if($choice -notin @('1','2','3')){continue}
   if(-not (Get-MgContext)){Connect-DeletedMail};$ctx=Get-MgContext
   if(-not @($ctx.Scopes|Where-Object {$_ -in @('Mail.Read','Mail.Read.Shared','Mail.ReadWrite','Mail.ReadWrite.Shared')}).Count){throw 'Use C to sign in with mail-read consent. Tenant consent policy may require administrator approval.'}
   $mailbox=$ctx.Account
   if($choice -eq '3'){$mailbox=(Read-Host 'Mailbox UPN (blank cancels)').Trim();if(-not $mailbox){continue};$folderChoice=(Read-Host '1: Deleted Items | 2: Recoverable Deletions (blank cancels)').Trim();if($folderChoice -notin @('1','2')){continue}}
   else{$folderChoice=$choice}
   if(-not $mailbox){throw 'No signed-in account UPN. Sign in as the affected user using C.'}
   $folder=if($folderChoice -eq '2'){'recoverableitemsdeletions'}else{'deleteditems'}
   Show-DeletedMailFolder -Mailbox $mailbox -Folder $folder
  }catch{Write-Warning $_.Exception.Message;Write-Host '403: check mail-read consent and mailbox access. 404: check mailbox/folder availability. Empty or unavailable results do not prove no deleted mail exists.';Wait-Key}
 }
}

function Security-Menu {
 while($true){
  Head 'Security / Quarantine'
  Write-Menu "[1] Quarantine search, details and EML export`n[2] Security policies`n[3] Unified email investigation`n[0] Back"
  $c=(Read-M365MenuChoice).Trim()
  try{switch($c){'1'{Show-Quarantine} '2'{Show-SecurityPolicies} '3'{Investigate-Email} '0'{return}}}catch{Write-Host "Security error: $($_.Exception.Message)" -ForegroundColor Red;Wait-Key}
 }
}

function Convert-M365PublicText([string]$Text) {
 $plain=[Net.WebUtility]::HtmlDecode(($Text -replace '<[^>]+>',' '))
 return ($plain -replace '[\x00-\x1f\x7f-\x9f]',' ' -replace '\s+',' ').Trim()
}
function ConvertFrom-M365PublicFeed([string]$Content) {
 $settings=[Xml.XmlReaderSettings]::new()
 $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
 $settings.XmlResolver=$null
 $settings.MaxCharactersInDocument=2097152
 $inputReader=[IO.StringReader]::new($Content)
 $reader=$null
 try{
  $reader=[Xml.XmlReader]::Create($inputReader,$settings)
  $document=[Xml.XmlDocument]::new()
  $document.XmlResolver=$null
  $document.Load($reader)
  if(-not $document.SelectSingleNode('/rss/channel')){throw 'Unexpected public status feed format (RSS channel missing).'}
  foreach($item in $document.SelectNodes('/rss/channel/item')){
   [pscustomobject]@{
    Title=Convert-M365PublicText ([string]$item.title)
    Status=Convert-M365PublicText ([string]$item.status)
    Published=Convert-M365PublicText ([string]$item.pubDate)
    Description=Convert-M365PublicText ([string]$item.description)
    Link=Convert-M365PublicText ([string]$item.link)
   }
  }
 }finally{
  if($reader){$reader.Dispose()}
  $inputReader.Dispose()
 }
}
function Get-M365PublicHealthSnapshot {
 $source='https://status.cloud.microsoft/api/feed/mac'
 $items=@();$errorText=$null
 try{
  $response=Invoke-WebRequest -Uri $source -TimeoutSec 30 -MaximumRetryCount 0 -ErrorAction Stop
  $items=@(ConvertFrom-M365PublicFeed $response.Content)
 }catch{$errorText="Public status unavailable: $($_.Exception.Message)"}
 [pscustomobject]@{Source=$source;FetchedAtUtc=[datetime]::UtcNow.ToString('o');Items=$items;Error=$errorText}
}
function Show-M365PublicHealthDashboard {
 $refresh=$true;$snapshot=$null
 while($true){
  if($refresh){$snapshot=Get-M365PublicHealthSnapshot;$refresh=$false}
  Head 'Microsoft 365 global/public status'
  Write-Field 'Source' $snapshot.Source 'Info'
  Write-Field 'Fetched UTC' $snapshot.FetchedAtUtc
  Write-Host 'Public Microsoft status feed; no tenant connection or sign-in required.' -ForegroundColor DarkGray
  Write-Host 'Limited to public announcements, including selected widespread/access incidents.' -ForegroundColor Yellow
  Write-Host 'This is not a complete worldwide incident feed. Available/empty does not establish all services are healthy.' -ForegroundColor Yellow
  Write-Host 'Feed entries can include resolved updates or availability notices. Use tenant health for tenant impact.' -ForegroundColor DarkGray
  if($snapshot.Error){Write-Warning $snapshot.Error}
  elseif(-not $snapshot.Items.Count){Write-Host 'No public entries returned. Global health is unknown.' -ForegroundColor Yellow}
  foreach($item in $snapshot.Items){
   Write-Section $item.Title
   Write-Field 'Microsoft status' $item.Status 'Info'
   Write-Field 'Published (source)' $item.Published
   Write-Host $item.Description
   Write-Field 'Details URL' $item.Link
  }
  Write-Menu "[R] Refresh public feed`n[E] Export public snapshot (JSON)`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()){
   'R' {$refresh=$true}
   'E' {Save-Evidence $snapshot 'm365-public-status';Wait-Key}
   '0' {return}
  }
 }
}

function Get-M365HealthState([string]$Status) {
 switch($Status){
  'serviceOperational' {return 'Healthy'}
  'serviceDegradation' {return 'Degraded'}
  'serviceInterruption' {return 'Interrupted'}
  {$_ -in @('investigating','restoringService','verifyingService','extendedRecovery','investigationSuspended')} {return 'Attention'}
  default {return 'Unknown'}
 }
}
function Get-M365HealthSnapshot {
 Graph-Ready
 if('ServiceHealth.Read.All' -notin @((Get-MgContext).Scopes)){
  throw 'Missing ServiceHealth.Read.All. Disconnect Graph and reconnect from Connections to consent to this delegated permission (admin consent required). A supported service-health role is also required.'
 }
 $services=@();$issues=@();$errors=[Collections.Generic.List[string]]::new()
 try{$services=@(Get-GraphPaged 'https://graph.microsoft.com/v1.0/admin/serviceAnnouncement/healthOverviews')}catch{$errors.Add("Service overview unavailable: $($_.Exception.Message)")}
 try{$issues=@(Get-GraphPaged 'https://graph.microsoft.com/v1.0/admin/serviceAnnouncement/issues' | Where-Object {-not $_.isResolved})}catch{$errors.Add("Active incidents unavailable: $($_.Exception.Message)")}
 if(-not $services.Count){$errors.Add('No service health overview returned; overall health cannot be established.')}
 $states=@($services | ForEach-Object {Get-M365HealthState $_.status})
 $overall=if($errors.Count -or 'Unknown' -in $states){'Unknown / incomplete'}elseif('Interrupted' -in $states){'Service interruption'}elseif('Degraded' -in $states){'Service degradation'}elseif('Attention' -in $states -or $issues.Count){'Attention required'}else{'All reported services operational'}
 [pscustomobject]@{TenantId=(Get-MgContext).TenantId;FetchedAtUtc=[datetime]::UtcNow.ToString('o');Overall=$overall;Services=$services;ActiveIssues=$issues;Errors=$errors.ToArray()}
}
function Show-M365HealthIssues($Issues) {
 while($true){
  $result=Show-M365RecordMenu @($Issues) 'Active Microsoft 365 incidents and advisories' {param($row,$index) "$($row.id) | $($row.service) | $($row.classification) | $($row.status) | $($row.title)"}
  if($result.Action -ne 'Select'){return}
  Head 'Incident details'
  foreach($field in @('id','title','service','classification','status','startDateTime','lastModifiedDateTime','impactDescription','feature','featureGroup')){Write-Field $field $result.Item.$field}
  Write-Section 'Microsoft updates (UTC)'
  foreach($post in @($result.Item.posts | Sort-Object createdDateTime)){
   Write-Field 'Posted' $post.createdDateTime
   # Graph posts may contain HTML; display as text, never execute or open it.
   [Net.WebUtility]::HtmlDecode(($post.description.content -replace '<[^>]+>',' ')) | Out-Host
  }
  Write-Section 'Raw evidence'
  Raw-Record $result.Item
  Wait-Key
 }
}
function Show-M365HealthDashboard {
 $snapshot=$null;$refresh=$true
 while($true){
  if($refresh){
   # Replace the entire snapshot on every refresh; never retain a previous green result.
   $snapshot=Get-M365HealthSnapshot
   $refresh=$false
  }
  Head 'Microsoft 365 ecosystem health'
  Write-Field 'Tenant' $snapshot.TenantId 'Info'
  Write-Field 'Snapshot UTC' $snapshot.FetchedAtUtc
  $kind=if($snapshot.Overall -eq 'All reported services operational'){'Good'}else{'Warning'}
  Write-Field 'Overall health' $snapshot.Overall $kind
  Write-Host 'Microsoft-reported tenant service health; not a connectivity probe or a security assessment.' -ForegroundColor DarkGray
  Write-Host 'Snapshot only. Press R to fetch current status. Only services returned for this tenant are shown.' -ForegroundColor DarkGray
  foreach($errorText in $snapshot.Errors){Write-Warning $errorText}
  Write-Section 'Services'
  foreach($service in @($snapshot.Services | Sort-Object service)){
   $state=Get-M365HealthState $service.status
   $color=if($state -eq 'Healthy'){'Good'}elseif($state -eq 'Interrupted'){'Bad'}else{'Warning'}
   Write-Field $service.service "$state ($($service.status))" $color
  }
  Write-Field 'Active issues' $snapshot.ActiveIssues.Count
  Write-Menu "[1] Browse services and associated issues`n[2] Active incidents and advisories`n[G] Global/public Microsoft 365 status`n[R] Refresh health`n[E] Export health snapshot (JSON)`n[0] Back"
  switch((Read-M365MenuChoice).Trim().ToUpperInvariant()){
   '1' {
    $result=Show-M365RecordMenu @($snapshot.Services | Sort-Object service) 'Microsoft 365 services' {param($row,$index) "$($row.service) | $(Get-M365HealthState $row.status) | $($row.status)"}
    if($result.Action -eq 'Select'){
     Head $result.Item.service
     Raw-Record $result.Item
     Wait-Key
     Show-M365HealthIssues @($snapshot.ActiveIssues | Where-Object service -eq $result.Item.service)
    }
   }
   '2' {Show-M365HealthIssues $snapshot.ActiveIssues}
   'G' {Show-M365PublicHealthDashboard}
   'R' {$refresh=$true}
   'E' {Save-Evidence $snapshot 'm365-service-health';Wait-Key}
   '0' {return}
  }
 }
}

function Invoke-M365ConfirmedChange {
 param([string]$Action,[string]$Target,$Context,[string]$Plan,[scriptblock]$Read,[scriptblock]$Apply,[scriptblock]$Verify)
 if(-not $Context.TenantId -or -not $Context.Account){throw 'A connected tenant and actor are required.'}
 $before=& $Read
 $fingerprint=ConvertTo-Json -InputObject $before -Depth 30 -Compress
 Write-Host 'CHANGES SYSTEM' -ForegroundColor Yellow
 Write-Field 'Tenant' $Context.TenantId 'Warning';Write-Field 'Actor' $Context.Account;Write-Field 'Target' $Target 'Warning'
 Write-Host $Plan;Write-Host 'Current state:';Raw-Record $before
 $confirmation='CHANGE '+$Target
 if((Read-Host "Type $confirmation to proceed (anything else cancels)") -cne $confirmation){return [pscustomobject]@{Status='Cancelled';Audit=$null}}
 # Re-read after confirmation: abort rather than apply a stale preview.
 $fresh=& $Read
 if((ConvertTo-Json -InputObject $fresh -Depth 30 -Compress) -cne $fingerprint){throw 'State changed after preview. Refresh and review again.'}
 $null=[IO.Directory]::CreateDirectory($script:OutDir)
 $path=Join-Path $script:OutDir ('change-'+[guid]::NewGuid().ToString('N')+'.json')
 $audit=[ordered]@{Action=$Action;Target=$Target;Context=$Context;Plan=$Plan;Before=$before;StartedUtc=[datetime]::UtcNow.ToString('o');Status='Prepared';After=$null;Error=$null}
 # Persist intent before allowing any mutation. A local write failure blocks it.
 $handle=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Json $audit -Depth 40));$handle.Write($bytes,0,$bytes.Length)}finally{$handle.Dispose()}
 try{
  $audit.Status='Requested'
  [IO.File]::WriteAllText($path,(ConvertTo-Json $audit -Depth 40),[Text.UTF8Encoding]::new($false))
  $response=& $Apply
  $audit.After=& $Verify $response
  if($audit.After.Verified){$audit.Status='Verified'}else{$audit.Status='NotVerified'}
 }catch{$audit.Status='OutcomeUncertain';$audit.Error=$_.Exception.Message}
 $audit.CompletedUtc=[datetime]::UtcNow.ToString('o')
 try{[IO.File]::WriteAllText($path,(ConvertTo-Json $audit -Depth 40),[Text.UTF8Encoding]::new($false))}catch{Write-Warning "Change may have occurred, but final audit update failed: $path. Do not retry blindly.";throw}
 Write-Field 'Result' $audit.Status;Write-Host "Audit: $path"
 if($audit.Error){Write-Warning $audit.Error}
 return [pscustomobject]@{Status=$audit.Status;Audit=$path;After=$audit.After}
}
function Connect-M365ChangeGraph([ValidateSet('MailRestore','Sessions')][string]$Mode) {
 Need 'Microsoft.Graph.Authentication'
 if(Get-MgContext){Disconnect-MgGraph -ErrorAction Stop|Out-Null}
 $scopes=if($Mode -eq 'MailRestore'){@('Mail.ReadWrite')}else{@('User.Read.All','User.RevokeSessions.All')}
 Write-Host ('Write scopes: '+($scopes -join ', ')) -ForegroundColor Yellow
 $device=(Read-Host '1: browser sign-in | 2: device code (default 2)').Trim()
 if($device -notin @('','1','2')){throw 'Invalid authentication option.'}
 $params=@{Scopes=$scopes;NoWelcome=$true;ContextScope='Process';ErrorAction='Stop'}
 if($device -ne '1'){$params.UseDeviceCode=$true}
 Connect-MgGraph @params
 $ctx=Get-MgContext
 if(-not $ctx.Account -or -not $ctx.TenantId){throw 'Delegated Graph account and tenant required.'}
 [pscustomobject]@{Account=$ctx.Account;TenantId=$ctx.TenantId;Service='Microsoft Graph'}
}
function Restore-M365DeletedItem($Context) {
 # /me binds restoration to the signed-in affected account, never the saved admin target.
 $user=ConvertFrom-Json (Get-GraphRaw 'https://graph.microsoft.com/v1.0/me?$select=id,userPrincipalName')
 $mailbox=[string]$user.userPrincipalName
 if(-not $user.id -or -not $mailbox){throw 'Could not resolve the signed-in mailbox.'}
 $snapshot=Get-DeletedMailSnapshot -Mailbox $mailbox -Folder deleteditems
 if(-not $snapshot.Complete){Write-Warning ('Incomplete enumeration: '+$snapshot.Error+'; truncated: '+$snapshot.Truncated)}
 $result=Show-M365RecordMenu $snapshot.Items 'Restore one Deleted Items message' {param($row,$index) "$($row.receivedDateTime) | $($row.from.emailAddress.address) | $($row.subject)"}
 if($result.Action -ne 'Select'){return}
 $item=$result.Item;$id=[uri]::EscapeDataString([string]$item.id)
 $uri='https://graph.microsoft.com/v1.0/me/messages/'+$id
 $deleted=ConvertFrom-Json (Get-GraphRaw 'https://graph.microsoft.com/v1.0/me/mailFolders/deleteditems?$select=id')
 $inbox=ConvertFrom-Json (Get-GraphRaw 'https://graph.microsoft.com/v1.0/me/mailFolders/inbox?$select=id')
 if(-not $deleted.id -or -not $inbox.id){throw 'Could not resolve source/destination folder IDs.'}
 $read={
  $m=ConvertFrom-Json (Get-GraphRaw ($uri+'?$select=id,parentFolderId,subject,internetMessageId,changeKey'))
  if($m.parentFolderId -cne $deleted.id){throw 'The selected message is no longer in Deleted Items.'}
  [pscustomobject]@{Id=$m.id;Subject=$m.subject;InternetMessageId=$m.internetMessageId;ParentFolderId=$m.parentFolderId;ChangeKey=$m.changeKey}
 }
 $apply={Invoke-MgGraphRequest -Method POST -Uri ($uri+'/move') -Body '{"destinationId":"inbox"}' -ContentType 'application/json' -ErrorAction Stop}
 $verify={param($response)
  if(-not $response.id){throw 'Move returned no destination message ID.'}
  $newId=[uri]::EscapeDataString([string]$response.id)
  $after=ConvertFrom-Json (Get-GraphRaw ('https://graph.microsoft.com/v1.0/me/messages/'+$newId+'?$select=id,parentFolderId,subject,internetMessageId'))
  [pscustomobject]@{Verified=($after.parentFolderId -ceq $inbox.id);Message=$after;Note='Message moved to Inbox; original folder is not reconstructed.'}
 }
 Invoke-M365ConfirmedChange -Action 'RestoreDeletedItem' -Target ($mailbox+' / '+$item.id) -Context $Context -Plan 'Move this one message from Deleted Items to Inbox. Recoverable Deletions, Purges and retention-only content are excluded. Export EML first from D if required.' -Read $read -Apply $apply -Verify $verify|Out-Host
}
function Get-M365RuleWriteBlockReason { return 'Unavailable: Disable-InboxRule can remove unrelated client-side Outlook rules. This action is blocked pending a disposable-mailbox test that preserves an unrelated client-only rule. Use Outlook to review rules manually.' }
function Disable-M365ForwardingRule($Context) {
 # Release gate: remove only after documented disposable-mailbox validation. No runtime override.
 throw (Get-M365RuleWriteBlockReason)
 $mailbox=Ask-UPN
 $resolved=Get-Mailbox -Identity $mailbox -ErrorAction Stop
 $mailbox=[string]$resolved.PrimarySmtpAddress
 if(-not $mailbox){throw 'Mailbox identity could not be resolved.'}
 $rules=@(Get-InboxRule -Mailbox $mailbox -IncludeHidden -ErrorAction Stop|Where-Object {$_.Enabled -and (@($_.ForwardTo|Where-Object {$_}).Count -or @($_.RedirectTo|Where-Object {$_}).Count -or @($_.ForwardAsAttachmentTo|Where-Object {$_}).Count)})
 $selected=Show-M365RecordMenu $rules 'Disable one forwarding inbox rule' {param($row,$index) "$($row.Name) | forward: $($row.ForwardTo) | redirect: $($row.RedirectTo) | attachment: $($row.ForwardAsAttachmentTo)"}
 if($selected.Action -ne 'Select'){return}
 $identity=[string]$selected.Item.Identity
 $read={
  $r=Get-InboxRule -Mailbox $mailbox -Identity $identity -IncludeHidden -ErrorAction Stop
  if(@($r).Count -ne 1){throw 'Rule identity is ambiguous.'}
  if(-not $r.Enabled -or -not (@($r.ForwardTo|Where-Object {$_}).Count -or @($r.RedirectTo|Where-Object {$_}).Count -or @($r.ForwardAsAttachmentTo|Where-Object {$_}).Count)){throw 'Rule is no longer an enabled forwarding rule. Refresh first.'}
  [pscustomobject]@{Identity=[string]$r.Identity;Name=$r.Name;Enabled=[bool]$r.Enabled;Description=[string]$r.Description;ForwardTo=@($r.ForwardTo|ForEach-Object {[string]$_});RedirectTo=@($r.RedirectTo|ForEach-Object {[string]$_});ForwardAsAttachmentTo=@($r.ForwardAsAttachmentTo|ForEach-Object {[string]$_})}
 }
 $apply={Disable-InboxRule -Mailbox $mailbox -Identity $identity -Confirm:$true -ErrorAction Stop}
 $verify={param($response)$r=Get-InboxRule -Mailbox $mailbox -Identity $identity -IncludeHidden -ErrorAction Stop;[pscustomobject]@{Verified=(@($r).Count -eq 1 -and $r.Enabled -eq $false);Rule=$r|Select-Object Identity,Name,Enabled;Note='Rule retained but disabled. All actions in this rule stop. Mailbox-level forwarding is unchanged.'}}
 Invoke-M365ConfirmedChange -Action 'DisableForwardingInboxRule' -Target ($mailbox+' / '+$identity) -Context $Context -Plan 'Disable this entire inbox rule, including any non-forwarding actions. Do not delete it. Mailbox-level forwarding is unchanged. Microsoft warns that this operation can remove unrelated client-side Outlook rules. Native Exchange confirmation must remain enabled; cancel if unsure.' -Read $read -Apply $apply -Verify $verify|Out-Host
}
function Revoke-M365Sessions($Context) {
 $upn=Ask-UPN
 $uri='https://graph.microsoft.com/v1.0/users/'+[uri]::EscapeDataString($upn)
 $read={
  $u=ConvertFrom-Json (Get-GraphRaw ($uri+'?$select=id,userPrincipalName,displayName,signInSessionsValidFromDateTime'))
  if(-not $u.id -or -not $u.userPrincipalName){throw 'Could not resolve target user.'}
  [pscustomobject]@{Id=$u.id;UPN=$u.userPrincipalName;DisplayName=$u.displayName;SignInSessionsValidFromDateTime=$u.signInSessionsValidFromDateTime}
 }
 $baseline=& $read
 $actionUri='https://graph.microsoft.com/v1.0/users/'+[uri]::EscapeDataString([string]$baseline.Id)
 $apply={Invoke-MgGraphRequest -Method POST -Uri ($actionUri+'/revokeSignInSessions') -ErrorAction Stop}
 $verify={param($response)
  $u=ConvertFrom-Json (Get-GraphRaw ($uri+'?$select=id,userPrincipalName,signInSessionsValidFromDateTime'))
  [pscustomobject]@{Verified=($response.value -eq $true -and $u.id -ceq $baseline.Id -and $u.signInSessionsValidFromDateTime -and $baseline.SignInSessionsValidFromDateTime -and [datetimeoffset]$u.signInSessionsValidFromDateTime -gt [datetimeoffset]$baseline.SignInSessionsValidFromDateTime);Acknowledged=($response.value -eq $true);User=$u;Note='Verification checks the returned session-validity timestamp advancing; it cannot prove every session has ended. Refresh-token/session revocation may take time; existing access tokens can remain valid until expiry. This does not block sign-in or reset a password.'}
 }
 Invoke-M365ConfirmedChange -Action 'RevokeSignInSessions' -Target $upn -Context $Context -Plan 'Revoke refresh tokens and sign-in sessions for this user. They may need to authenticate again. Existing access tokens can survive until expiry; propagation may take minutes. No immediate session termination is guaranteed.' -Read $read -Apply $apply -Verify $verify|Out-Host
}
function Start-M365Changes {
 if(-not $ChangeSession){
  Head 'Changes [CHANGES SYSTEM]'
  Write-Menu "[1] Restore one Deleted Items email to Inbox`n[2] Forwarding rule changes UNAVAILABLE (Outlook rule removal risk)`n[3] Revoke user sign-in sessions`n[0] Back"
  $choice=(Read-M365MenuChoice).Trim()
  $mode=switch($choice){'1'{'MailRestore'} '2'{Write-Warning (Get-M365RuleWriteBlockReason);Wait-Key;return} '3'{'Sessions'} default{return}}
  $pwsh=(Get-Process -Id $PID).Path
  & $pwsh -NoLogo -NoProfile -File $script:ToolkitPath -ChangeSession $mode
  return
 }
 try{
  if($ChangeSession -eq 'Forwarding'){
   Disable-M365ForwardingRule $null # Gate before Exchange authentication, including direct -ChangeSession Forwarding.
  }else{
   $context=Connect-M365ChangeGraph $ChangeSession
   if($ChangeSession -eq 'MailRestore'){Restore-M365DeletedItem $context}else{Revoke-M365Sessions $context}
  }
 }catch{Write-Warning $_.Exception.Message;Wait-Key}
 finally{
  if(Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue){Disconnect-MgGraph -ErrorAction SilentlyContinue|Out-Null}
  if(Get-Command Disconnect-ExchangeOnline -ErrorAction SilentlyContinue){Disconnect-ExchangeOnline -Confirm:$false -ErrorAction SilentlyContinue}
 }
}

if($ChangeSession){Start-M365Changes;return}

if($DeletedMailSession){try{Connect-DeletedMail;Show-DeletedMail}finally{if(Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue){Disconnect-MgGraph -ErrorAction SilentlyContinue | Out-Null}};return}

while($true){Head 'Main menu'; Show-ConnectionSummary; Write-Menu "[1] List all tenant users`n[2] User overview`n[3] Full user investigation`n[4] Mailbox configuration`n[5] Forwarding and inbox rules`n[6] Sign-in activity`n[7] Mailbox permissions`n[8] Conditional Access policies`n`n[D] Deleted email browsing and EML export`n[F] Tenant-wide mailbox forwarding report`n[M] Mail flow`n[S] Security and quarantine`n[I] Tenant-wide IP investigation`n[R] Risky users / unusual travel`n[W] Changes [CHANGES SYSTEM]`n[C] Connection management`n`n[0] Back (Ctrl+C to quit)"; $choice=(Read-M365MenuChoice).Trim().ToUpperInvariant(); if($choice -eq '0'){continue}; try { switch($choice){ '1'{Tenant-Users} '2'{User-Overview} '3'{Full-UserInvestigation} '4'{Mailbox} '5'{Rules} '6'{Signins} '7'{Permissions} '8'{ConditionalAccess-Policies} 'I'{Investigate-IP} 'R'{Risk-Menu} 'F'{Show-TenantForwardingReport} 'M'{Mail-FlowMenu} 'S'{Security-Menu} 'D'{Show-DeletedMail} 'C'{Connection-Menu} 'W'{Start-M365Changes} default{Write-Host 'Unknown option';Wait-Key} } }catch{Write-Host "Operation failed: $($_.Exception.Message)" -ForegroundColor Red;Wait-Key} }
