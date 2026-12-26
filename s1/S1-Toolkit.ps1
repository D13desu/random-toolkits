#requires -Version 7.4
# SentinelOne Toolkit 0.5.1 - read-only management API diagnostics.
[CmdletBinding()]
param([switch]$NoMenu)
$script:S1ToolkitVersion='0.5.1'
$script:PcToolkitVersion=$script:S1ToolkitVersion
$ErrorActionPreference='Stop'
# BEGIN S1 MENU ENGINE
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
# END S1 MENU ENGINE
# BEGIN S1 MODULES
# SentinelOne management API v2.1: only two allowlisted GET resources, never redirects/actions.
function ConvertTo-S1Origin([string]$ConsoleUrl) {
 $uri=$null
 if(-not [uri]::TryCreate($ConsoleUrl,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.HostNameType -ne [UriHostNameType]::Dns -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or $uri.AbsolutePath -ne '/') {throw 'Enter the HTTPS console origin only (https://your-console.example), without credentials, paths, query or fragment.'}
 $uri.GetLeftPart([UriPartial]::Authority)
}
function New-S1Session([string]$ConsoleUrl,[Security.SecureString]$Token) {
 $origin=ConvertTo-S1Origin $ConsoleUrl
 if(-not $Token -or $Token.Length -lt 1 -or $Token.Length -gt 8192){throw 'Enter a nonempty API token up to 8192 characters.'}
 $handler=[Net.Http.HttpClientHandler]::new();$handler.AllowAutoRedirect=$false;$handler.UseCookies=$false
 $client=[Net.Http.HttpClient]::new($handler);$client.Timeout=[timespan]::FromSeconds(30);$client.MaxResponseContentBufferSize=8MB
 [pscustomobject]@{Origin=$origin;Token=$Token.Copy();Client=$client;Connected=$true;Verification='Not yet verified';MaxItems=10000;Cache=@{};EventToken=$null;EventQueries=@{}}
}
function Disconnect-S1Session($Session) {
 if(-not $Session){return}
 if($Session.EventQueries -and $Session.EventQueries.Count){foreach($id in @($Session.EventQueries.Keys)){try{$null=Remove-S1OwnedQuery $Session $id}catch{Write-Warning 'Owned Event Search query cleanup was not confirmed; server TTL may expire the job.'}}}
 if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};if($Session.EventQueries){$Session.EventQueries.Clear()}
 $Session.Connected=$false;$Session.Cache.Clear()
 if($Session.Token){$Session.Token.Dispose();$Session.Token=$null}
 if($Session.Client){$Session.Client.Dispose();$Session.Client=$null}
}
function New-S1RequestUri($Session,[ValidateSet('agents','threats')][string]$Resource,[hashtable]$Query=@{}) {
 if(-not $Session.Connected -or -not $Session.Token){throw 'Connect to a console first.'}
 $pairs=@(foreach($key in @($Query.Keys|Sort-Object)){
  if($key -notin @('limit','cursor','incidentStatuses')){throw 'Unsupported API query parameter.'}
  $value=[string]$Query[$key]
  if($key -eq 'limit' -and ($value -notmatch '^\d{1,3}$' -or [int]$value -notin 1..200)){throw 'Invalid API page size.'}
  if($key -eq 'incidentStatuses' -and ($Resource -ne 'threats' -or $value -ne 'unresolved,in_progress')){throw 'Unsupported threat filter.'}
  if($key -eq 'cursor' -and ($value.Length -gt 8192 -or $value -match '[\x00-\x1f\x7f]')){throw 'Invalid pagination cursor.'}
  [uri]::EscapeDataString($key)+'='+[uri]::EscapeDataString($value)
 })
 [uri]($Session.Origin+'/web/api/v2.1/'+$Resource+$(if($pairs.Count){'?'+($pairs -join '&')}else{''}))
}
function Protect-S1Value {
 param($Value,[string]$Secret='',[int]$Depth=0,[string[]]$Secrets=@())
 if($Secret){$Secrets=@($Secret)+@($Secrets)}
 if($Depth -gt 32){return '[Nested data beyond display limit]'}
 if($null -eq $Value){return $null}
 if($Value -is [string]){foreach($item in $Secrets){if($item){$Value=$Value.Replace($item,'[REDACTED]')}};return $Value}
 # PowerShell can wrap numeric/boolean scalars as PSObjects. Preserve the underlying
 # value before the PSCustomObject branch, rather than turning a timestamp into {}.
 if($Value -is [ValueType]){return $Value}
 if($Value -is [System.Collections.IDictionary]){$properties=@($Value.Keys|ForEach-Object {[pscustomobject]@{Name=[string]$_;Value=$Value[$_]}})}
 elseif($Value -is [pscustomobject]){$properties=@($Value.PSObject.Properties)}
 elseif($Value -is [System.Collections.IEnumerable]){return ,@(foreach($element in $Value){Protect-S1Value -Value $element -Secrets $Secrets -Depth ($Depth+1)})}
 else{return $Value}
 $copy=[ordered]@{}
 foreach($property in $properties){
  $name=[string]$property.Name
  foreach($item in $Secrets){if($item){$name=$name.Replace($item,'[REDACTED]')}}
  $copy[$name]=if($property.Name -match '(?i)(token|secret|password|passphrase|credential|authorization|license.?key|recovery.?key|private.?key)'){'[REDACTED]'}else{Protect-S1Value -Value $property.Value -Secrets $Secrets -Depth ($Depth+1)}
 }
 [pscustomobject]$copy
}
function Invoke-S1WireRequest($Session,[uri]$Uri) {
 # Authentication is request-local: never place the token in URLs/default headers/verbose output.
 $request=$null;$response=$null;$plain='';$pointer=[IntPtr]::Zero
 try{
  if($Uri.GetLeftPart([UriPartial]::Authority) -ne $Session.Origin -or $Uri.AbsolutePath -notin @('/web/api/v2.1/agents','/web/api/v2.1/threats')){throw 'Request origin/resource mismatch.'}
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Session.Token)
  $plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
  if($plain -match '[^\x21-\x7e]'){throw 'Invalid token characters.'}
  $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get,$Uri)
  $request.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('ApiToken',$plain)
  $request.Headers.Accept.ParseAdd('application/json')
  $response=$Session.Client.SendAsync($request).GetAwaiter().GetResult()
  $status=[int]$response.StatusCode;$retry=0
  if($response.Headers.RetryAfter){if($response.Headers.RetryAfter.Delta){$retry=[math]::Ceiling($response.Headers.RetryAfter.Delta.TotalSeconds)}elseif($response.Headers.RetryAfter.Date){$retry=[math]::Ceiling(($response.Headers.RetryAfter.Date-[DateTimeOffset]::UtcNow).TotalSeconds)}}
  $body=$null;$valid=$true
  if($status -eq 200){
   try{$text=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult();$body=Protect-S1Value -Value ($text|ConvertFrom-Json -Depth 64 -ErrorAction Stop) -Secret $plain}catch{$valid=$false}
  }
  # Error bodies are intentionally not logged: consoles/proxies may echo sensitive request data.
  [pscustomobject]@{Status=$status;RetryAfterSeconds=[math]::Max(0,$retry);Body=$body;ValidJson=$valid}
 }catch{throw 'HTTPS request failed (connection/TLS/timeout/response limit/token format). No request credentials or response body were logged.'}
 finally{if($response){$response.Dispose()};if($request){$request.Headers.Authorization=$null;$request.Dispose()};$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
}
function Wait-S1Retry([int]$Seconds){Start-Sleep -Seconds $Seconds}
function Invoke-S1Request($Session,[ValidateSet('agents','threats')][string]$Resource,[hashtable]$Query=@{}) {
 $uri=New-S1RequestUri $Session $Resource $Query
 for($attempt=0;$attempt -lt 3;$attempt++){
  $response=Invoke-S1WireRequest $Session $uri
  if($response.Status -eq 401){Disconnect-S1Session $Session;throw 'HTTP 401: API token invalid/expired. Session and cached records cleared; reconnect.'}
  if($response.Status -eq 403){throw 'HTTP 403: this token is not authorized for the requested resource/scope.'}
  if($response.Status -ge 300 -and $response.Status -lt 400){throw 'Console returned a redirect. It was not followed; reconnect using the canonical HTTPS console origin.'}
  if($response.Status -in @(429,500,502,503,504)){
   $wait=[math]::Max([math]::Pow(2,$attempt+1),$response.RetryAfterSeconds)
   if($attempt -lt 2 -and $wait -le 15){Wait-S1Retry ([int]$wait);continue}
   throw ('HTTP '+$response.Status+': rate limit/service unavailable. Retry later; no further automatic retries.')
  }
  if($response.Status -ne 200){throw ('HTTP '+$response.Status+': API resource unavailable/unsupported; check console v2.1 API access and permissions.')}
  if(-not $response.ValidJson -or -not $response.Body -or @($response.Body.errors|Where-Object {$null -ne $_}).Count){throw 'API returned invalid JSON or an error envelope; no successful collection assumed.'}
  return $response.Body
 }
}
function Get-S1Collection {
 param($Session,[ValidateSet('agents','threats')][string]$Resource,[ValidateRange(1,50000)][int]$MaxItems=10000)
 $records=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$cursors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal);$pages=0;$cursor='';$complete=$false;$hasMore=$false;$total=$null;$duplicates=0;$start=[datetime]::UtcNow.ToString('o')
 while($records.Count -lt $MaxItems -and $pages -lt 250){
  $query=@{limit=[math]::Min(200,$MaxItems-$records.Count)};if($cursor){$query.cursor=$cursor};if($Resource -eq 'threats'){$query.incidentStatuses='unresolved,in_progress'}
  try{
   $body=Invoke-S1Request $Session $Resource $query
   if(-not $body.PSObject.Properties['data'] -or $body.data -isnot [array]){throw 'Unexpected API collection shape; array data required.'}
   $pages++
   foreach($record in $body.data){
    if($null -eq $record -or $record -isnot [pscustomobject]){throw 'Malformed collection record.'}
    $id=[string]$record.id;if(-not $id -and $Resource -eq 'threats'){$id=[string]$record.threatInfo.threatId}
    if($id -and -not $ids.Add($id)){$duplicates++;continue}
    if($records.Count -lt $MaxItems){$records.Add($record)}else{$hasMore=$true}
   }
   $pagination=$body.pagination
   if(-not $pagination -or -not $pagination.PSObject.Properties['nextCursor']){throw 'Pagination metadata missing; completeness cannot be established.'}
   if($null -ne $pagination.totalItems){
    $parsed=[long]0;if(-not [long]::TryParse([string]$pagination.totalItems,[ref]$parsed) -or $parsed -lt 0){throw 'Invalid API total count.'}
    if($null -ne $total -and $total -ne $parsed){$errors.Add('Reported total changed during pagination; collection is not an atomic snapshot.')};$total=$parsed
   }
   $cursor=[string]$pagination.nextCursor
   if(-not $cursor){$complete=-not $hasMore;break}
   $hasMore=$true
   if(-not $cursors.Add($cursor)){throw 'Repeated pagination cursor; collection stopped.'}
   if($cursor.Length -gt 8192 -or $cursor -match '[\x00-\x1f\x7f]'){throw 'Invalid pagination cursor; collection stopped.'}
   $hasMore=$false
  }catch{
   # Only controlled error strings escape the HTTP boundary; never display native exception/request objects.
   $errors.Add($_.Exception.Message);break
  }
 }
 if($cursor){$hasMore=$true}
 if($records.Count -ge $MaxItems -and $hasMore){$errors.Add('Loaded record cap reached; more API records may be available.')}
 if($pages -ge 250 -and $cursor){$errors.Add('Page cap reached.')}
 if($duplicates){$errors.Add('Duplicate IDs observed during pagination: '+$duplicates+'. Coverage may have changed.')}
 if($null -ne $total -and $complete -and $total -ne $records.Count){$errors.Add('Reported total differs from unique loaded records.')}
 [pscustomobject]@{Resource=$Resource;Origin=$Session.Origin;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Records=$records.ToArray();Complete=($complete -and $errors.Count -eq 0);HasMore=$hasMore;Pages=$pages;ReportedTotal=$total;MaxItems=$MaxItems;Errors=$errors.ToArray();Scope='Records visible to this API token (account/site/group permissions), not proof of entire-console coverage. Sequential pages are not atomic.'}
}
function ConvertTo-S1Boolean($Value) {
 if($Value -is [bool]){return $Value}
 if($Value -is [string] -and $Value -match '^(?i:true|false)$'){return [bool]::Parse($Value)}
 return $null
}
function Get-S1FlagText($Value,[string]$TrueLabel='Yes',[string]$FalseLabel='No') {
 $flag=ConvertTo-S1Boolean $Value
 if($null -eq $flag){return 'UNKNOWN'}
 if($flag){return $TrueLabel};$FalseLabel
}
function ConvertTo-S1Agent($Agent) {
 $active=ConvertTo-S1Boolean $Agent.isActive;$current=ConvertTo-S1Boolean $Agent.isUpToDate
 $decommissioned=ConvertTo-S1Boolean $Agent.isDecommissioned;$uninstalled=ConvertTo-S1Boolean $Agent.isUninstalled
 $retired=if($decommissioned -eq $true -or $uninstalled -eq $true){$true}elseif($decommissioned -eq $false -and $uninstalled -eq $false){$false}else{$null}
 $quarantine=ConvertTo-S1Boolean $Agent.networkQuarantineEnabled
 $isolation=Get-S1FlagText $Agent.networkQuarantineEnabled 'Enabled (reported)' 'Disabled (reported)'
 if($null -eq $quarantine){$isolation='UNKNOWN (quarantine flag absent/unrecognized)'}
 [pscustomobject]@{Id=[string]$Agent.id;Computer=$(if($Agent.computerName){[string]$Agent.computerName}else{'Unknown endpoint'});Account=[string]$Agent.accountName;Site=[string]$Agent.siteName;Group=[string]$Agent.groupName;OS=[string]$Agent.osName;AgentVersion=[string]$Agent.agentVersion;ManagementActive=(Get-S1FlagText $Agent.isActive);UpToDate=(Get-S1FlagText $Agent.isUpToDate);Retired=$retired;RetirementStatus=(Get-S1FlagText $retired);LastActive=[string]$Agent.lastActiveDate;Infected=(Get-S1FlagText $Agent.infected);ActiveThreats=$(if($null -ne $Agent.activeThreats){[string]$Agent.activeThreats}else{'UNKNOWN'});OperationalState=$(if($Agent.operationalState){[string]$Agent.operationalState}else{'UNKNOWN'});ActionsNeeded=(@($Agent.userActionsNeeded) -join ', ');ScanStatus=[string]$Agent.scanStatus;NetworkStatus=$(if($Agent.networkStatus){[string]$Agent.networkStatus}else{'UNKNOWN'});Isolation=$isolation;OfflineObserved=($null -ne $active -and -not $active);OutdatedObserved=($null -ne $current -and -not $current);Raw=$Agent}
}
function ConvertTo-S1Threat($Threat) {
 $info=$Threat.threatInfo;$realtime=$Threat.agentRealtimeInfo;$detection=$Threat.agentDetectionInfo
 $id=[string]$info.threatId;if(-not $id){$id=[string]$Threat.id}
 $status=[string]$info.incidentStatus
 [pscustomobject]@{Id=$id;Threat=$(if($info.threatName){[string]$info.threatName}else{'Unknown threat'});Computer=$(if($realtime.agentComputerName){[string]$realtime.agentComputerName}else{[string]$detection.agentComputerName});Account=[string]$realtime.accountName;Site=[string]$realtime.siteName;IncidentStatus=$(if($status){$status}else{'UNKNOWN'});MitigationStatus=[string]$info.mitigationStatus;AnalystVerdict=[string]$info.analystVerdict;Classification=[string]$info.classification;Confidence=[string]$info.confidenceLevel;CreatedAt=[string]$info.createdAt;UpdatedAt=[string]$info.updatedAt;FilePath=[string]$info.filePath;SHA1=[string]$info.sha1;SHA256=[string]$info.sha256;StatusKnown=($status -in @('unresolved','in_progress','resolved'));Raw=$Threat}
}
function Get-S1ViewRows($Snapshot,[ValidateSet('Inventory','Offline','Threats','Health','Isolation')][string]$View) {
 if($View -eq 'Threats'){
  return ,@(foreach($record in $Snapshot.Records){$row=ConvertTo-S1Threat $record;if($row.IncidentStatus -ne 'resolved'){$row}})
 }
 $all=@(foreach($record in $Snapshot.Records){ConvertTo-S1Agent $record})
 if($View -eq 'Offline'){return ,@($all|Where-Object {-not $_.Retired -and ($_.OfflineObserved -or $_.OutdatedObserved)})}
 return ,$all
}
function Get-S1UnknownCount($Snapshot,[string]$View) {
 if($View -eq 'Threats'){return @($Snapshot.Records|ForEach-Object {ConvertTo-S1Threat $_}|Where-Object {-not $_.StatusKnown}).Count}
 $all=@($Snapshot.Records|ForEach-Object {ConvertTo-S1Agent $_})
 if($View -eq 'Isolation'){return @($all|Where-Object {$_.Isolation -like 'UNKNOWN*' -or $_.NetworkStatus -eq 'UNKNOWN'}).Count}
 @($all|Where-Object {$_.ManagementActive -eq 'UNKNOWN' -or $_.UpToDate -eq 'UNKNOWN'}).Count
}
function New-S1ExportReport($Snapshot,[string]$View,[object[]]$Rows) {
 [pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneReadOnly';View=$View;Console=$Snapshot.Origin;StartedUtc=$Snapshot.StartedUtc;FinishedUtc=$Snapshot.FinishedUtc;Complete=$Snapshot.Complete;HasMore=$Snapshot.HasMore;LoadedApiRecords=@($Snapshot.Records).Count;DisplayedDiagnosticRows=$Rows.Count;UnknownStatusApiRecords=(Get-S1UnknownCount $Snapshot $View);ReportedTotal=$Snapshot.ReportedTotal;Pages=$Snapshot.Pages;MaxItems=$Snapshot.MaxItems;Scope=$Snapshot.Scope;Errors=@($Snapshot.Errors);Results=@($Rows|Select-Object * -ExcludeProperty Raw);Records=@($Rows|ForEach-Object {$_.Raw});Notes=@('Snapshot export includes the loaded API dataset selected by this workflow; inspect record/page caps and errors for coverage.','Secret-like response fields (including license keys) are redacted; API token/session objects are never exported.','Offline/outdated use reported boolean flags, not guessed versions or last-seen thresholds. Retired agents are excluded only from Offline view.','Isolation flag and network status are separate reported signals; management activity is not network isolation or independent enforcement proof.','Active incidents mean unresolved/in_progress workflow status, not proof of currently running malware; unknown statuses are included for review.')}
}
function Export-S1Report($Report,[string]$Path,[ValidateSet('JSON','CSV')][string]$Format='JSON') {
 $full=[IO.Path]::GetFullPath($Path)
 if($Format -eq 'JSON'){$content=$Report|ConvertTo-Json -Depth 40}
 else{
  $rows=@(foreach($row in $Report.Results){$copy=[ordered]@{};foreach($p in $row.PSObject.Properties){$value=[string]$p.Value;if($value -match '^\s*[=+@-]' -or $value -match '^[\t\r\n]'){$value="'"+$value};$copy[$p.Name]=$value};if($Report.Type -eq 'SentinelOneEventSearch'){foreach($entry in @{Console=$Report.Console;CollectedUtc=$Report.FinishedUtc;CollectionComplete=$Report.Complete}.GetEnumerator()){$key='__s1_'+$entry.Key;while($copy.Contains($key)){$key='_'+$key};$value=[string]$entry.Value;if($value -match '^\s*[=+@-]' -or $value -match '^[\t\r\n]'){$value="'"+$value};$copy[$key]=$value}}else{$copy['Console']=$Report.Console;$copy['CollectedUtc']=$Report.FinishedUtc;$copy['CollectionComplete']=$Report.Complete};[pscustomobject]$copy})
  $content=($rows|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
 }
 $options=[IO.FileStreamOptions]::new();$options.Mode=[IO.FileMode]::CreateNew;$options.Access=[IO.FileAccess]::Write
 if(-not $IsWindows){$options.UnixCreateMode=[IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite}
 $file=[IO.FileStream]::new($full,$options)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes($content);$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
 $full
}
# SDL Long Running Query contract from the supplied swagger_2.1.json.
# POST launches a read query; GET polls it; DELETE only releases this client's owned query job.
function Protect-S1EventValue($Value,$Session) {
 $pointers=[Collections.Generic.List[IntPtr]]::new();$secrets=[Collections.Generic.List[string]]::new()
 try{
  foreach($token in @($Session.Token,$Session.EventToken)){
   if(-not $token){continue}
   $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($token);$pointers.Add($pointer)
   $secrets.Add([Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer))
  }
  # Apply both credentials in a single traversal; plaintext remains call-local.
  Protect-S1Value -Value $Value -Secrets $secrets.ToArray()
 }
 finally{foreach($pointer in $pointers){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)};$secrets.Clear();$pointers.Clear()}
}
function New-S1EventPlan {
 param([object[]]$Devices,[DateTimeOffset]$Start,[DateTimeOffset]$End,[ValidateSet('LOG','PQ')][string]$Mode='LOG',[string]$Expression='',[ValidateRange(1,10000)][int]$Limit=1000,[switch]$Bulk)
 if($Devices.Count -lt 1 -or $Devices.Count -gt 20){throw 'Select 1-20 endpoints.'}
 $maxDays=if($Bulk){365}else{7};if($Bulk -and $Mode -ne 'LOG'){throw 'Bulk export supports raw LOG events only.'}
 if($End -le $Start -or ($End-$Start).TotalDays -gt $maxDays -or $End -gt [DateTimeOffset]::UtcNow.AddMinutes(1)){throw ('Choose an increasing time window of at most '+$maxDays+' days, ending no later than now.')}
 if($Expression.Length -gt 16000 -or $Expression -match '[\x00-\x1f\x7f]'){throw 'Use a single-line expression up to 16000 characters without control characters.'}
 $uuid=@();$accounts=@();$names=@()
 foreach($device in $Devices){
  if([string]$device.uuid -notmatch '^[A-Za-z0-9._:-]{1,256}$' -or [string]$device.accountId -notmatch '^\d{1,32}$'){throw 'Each selected endpoint needs its reported UUID and account ID; no name-only or global-scope fallback.'}
  $uuid+=[string]$device.uuid;$accounts+=[string]$device.accountId;$names+=[string]$device.computerName
 }
 $uuid=@($uuid|Select-Object -Unique);$accounts=@($accounts|Select-Object -Unique)
 $scope='('+((@($uuid|ForEach-Object {'agent.uuid = "'+$_+'"'})) -join ' OR ')+')'
 # Locate the first real pipeline separator, respecting quotes/escapes. Reject unbalanced filters/comments.
 $quote=[char]0;$escaped=$false;$depth=0;$split=-1
 for($i=0;$i -lt $Expression.Length;$i++){
  $ch=$Expression[$i]
  if($escaped){$escaped=$false;continue}
  if($quote -ne [char]0){if($ch -eq '\'){$escaped=$true}elseif($ch -eq $quote){$quote=[char]0};continue}
  if($ch -in @([char]34,[char]39)){$quote=$ch;continue}
  if($ch -eq '/' -and $i+1 -lt $Expression.Length -and $Expression[$i+1] -eq '/'){throw 'Single-line query comments are not supported; they can hide the device filter.'}
  if($ch -eq '('){$depth++};if($ch -eq ')'){$depth--;if($depth -lt 0){throw 'Unbalanced filter parentheses.'}}
  if($ch -eq '|'){if($depth -ne 0){throw 'Pipeline inside an unclosed filter is not supported.'};$split=$i;break}
 }
 if($split -lt 0 -and ($depth -ne 0 -or $quote -ne [char]0 -or $escaped)){throw 'Unterminated filter quote/parentheses.'}
 if($Mode -eq 'LOG' -and $split -ge 0){throw 'Use PowerQuery mode for expressions containing pipeline commands.'}
 $leading=if($split -ge 0){$Expression.Substring(0,$split).Trim()}else{$Expression.Trim()}
 $pipeline=if($split -ge 0){$Expression.Substring($split)}else{''}
 $filter=if($leading){'('+ $leading +') AND '+$scope}else{$scope}
 $query=if($Mode -eq 'PQ'){$filter+' '+$pipeline+' | limit '+($Limit+1)}else{$filter}
 [pscustomobject]@{Mode=$Mode;Query=$query.Trim();StartUtc=$Start.ToUniversalTime().ToString('o');EndUtc=$End.ToUniversalTime().ToString('o');StartMs=$Start.ToUnixTimeMilliseconds().ToString([Globalization.CultureInfo]::InvariantCulture);EndMs=$End.ToUnixTimeMilliseconds().ToString([Globalization.CultureInfo]::InvariantCulture);AccountIds=$accounts;DeviceUuids=$uuid;DeviceNames=$names;Limit=$Limit;Scope=$(if($Mode -eq 'PQ'){'Selected account IDs; device UUID restriction in initial filter only. Advanced joins/unions/subqueries can reference other devices in these authorized accounts.'}else{'Selected account IDs and endpoint UUID filter; token/retention/data-source visibility still applies.'})}
}
function New-S1EventBody($Plan,[string]$Cursor='') {
 $body=[ordered]@{queryType=$Plan.Mode;queryPriority='LOW';tenant=$false;accountIds=@($Plan.AccountIds);startTime=$Plan.StartMs;endTime=$Plan.EndMs}
 if($Plan.PSObject.Properties['Schema'] -and $Plan.Schema -eq 'EDR'){$body['scheme']='edr'}
 if($Plan.Mode -eq 'LOG'){
  $pageLimit=if($Plan.PSObject.Properties['ExportKind'] -and $Plan.ExportKind -eq 'StreamingRawJSON'){$Plan.Limit}else{[math]::Min(500,$Plan.Limit)}
  $body['log']=[ordered]@{filter=$Plan.Query;limit=$pageLimit;ascending=$false}
  if($Cursor){$body['log']['cursor']=$Cursor;$body['log']['exclusive']=$true}
 }elseif($Plan.Mode -eq 'PQ'){$body['pq']=[ordered]@{query=$Plan.Query;resultType='TABLE';frequency='LOW'}}else{throw 'Unsupported search mode.'}
 $body
}
function Test-S1QueryId($Id) {
 if($Id -isnot [string] -or -not $Id -or $Id.Length -gt 4096 -or $Id -notmatch '\A[A-Za-z0-9_+=/.-]+\z'){return $false}
 # Dots inside opaque IDs are valid; dot path segments are never valid IDs.
 foreach($segment in $Id.Split('/')){if($segment -in @('.','..')){return $false}}
 $true
}
function Get-S1QueryShape($Value) {
 $describe={param($Object)
  if($null -eq $Object){return 'null'}
  if($Object -isnot [pscustomobject]){return $Object.GetType().Name}
  $items=@(foreach($property in @($Object.PSObject.Properties|Select-Object -First 12)){
   $name=([string]$property.Name -replace '[^A-Za-z0-9_.-]','?');if($name.Length -gt 40){$name=$name.Substring(0,40)}
   $type=if($null -eq $property.Value){'null'}else{$property.Value.GetType().Name}
   $name+':'+$type
  });'{'+($items -join ',')+'}'
 }
 $shape='root '+(& $describe $Value)
 if($Value -is [pscustomobject] -and $Value.PSObject.Properties['data']){$shape+='; data '+(& $describe $Value.data)}
 $shape
}
function Resolve-S1QueryResult($Value) {
 # Support the documented QueryResult and a single MGMT-style data envelope.
 # Do not hunt through event records or infer IDs from unrelated metadata.
 if($Value -is [pscustomobject] -and @($Value.errors|Where-Object {$null -ne $_}).Count){throw ('Query response reported errors: '+(Get-S1QueryErrorText $Value))}
 $root=$Value -is [pscustomobject] -and $Value.PSObject.Properties['id']
 $nested=$Value -is [pscustomobject] -and $Value.data -is [pscustomobject] -and $Value.data.PSObject.Properties['id']
 if($root -and $nested){throw ('Ambiguous query response; refusing to choose an ID. Shape: '+(Get-S1QueryShape $Value))}
 if($root){return $Value}
 if($nested){
  if($Value.error -or @($Value.errors|Where-Object {$null -ne $_}).Count){throw ('Query envelope reported errors: '+(Get-S1QueryErrorText $Value))}
  return $Value.data
 }
 $reason=Get-S1QueryErrorText $Value
 throw ('Unsupported query response; no ID will be guessed. Shape: '+(Get-S1QueryShape $Value)+$(if($reason){'. Server: '+$reason}else{''}))
}

function New-S1EventUri($Session,[ValidateSet('Launch','Poll','Delete')][string]$Operation,[string]$Id='',[int]$LastStep=0) {
 if(-not $Session.EventToken -or -not $Session.Client){throw 'Configure an Event Search service token first.'}
 if($Operation -eq 'Launch'){if(-not $Session.Connected){throw 'Connect to a console first.'};return [uri]($Session.Origin+'/sdl/v2/api/queries')}
 if(-not (Test-S1QueryId $Id) -or -not $Session.EventQueries.ContainsKey($Id)){throw 'Only a query launched and registered by this session can be polled/deleted.'}
 $owned=$Session.EventQueries[$Id]
 if($owned.Origin -ne $Session.Origin -or -not $owned.Tag -or $owned.Tag.Length -gt 8192 -or $owned.Tag -match '[\x00-\x1f\x7f]'){throw 'Owned query origin/routing header unavailable; refusing an unverified request.'}
 $path=$Session.Origin+'/sdl/v2/api/queries/'+[uri]::EscapeDataString($Id)
 if($Operation -eq 'Poll'){if($LastStep -lt 0){throw 'Invalid lastStepSeen.'};$path+='?lastStepSeen='+$LastStep}
 [uri]$path
}
# Error envelopes are untrusted. Select only diagnostic strings; never dump a
# response body, request headers, input values, routing tags or arbitrary objects.
function Get-S1QueryErrorText($Value) {
 if($Value -isnot [pscustomobject]){return ''}
 $parts=[Collections.Generic.List[string]]::new()
 foreach($container in @($Value,$Value.error)){
  if(-not $container){continue}
  if($container -is [string]){$parts.Add($container);continue}
  foreach($name in @('code','message','detail')){if($container.$name -is [string] -and $container.$name){$parts.Add([string]$container.$name)}}
  foreach($entry in @($container.details)+@($container.errors)+@($container.detail)){
   if($parts.Count -ge 12){break}
   if($entry -is [string]){if($entry){$parts.Add($entry)};continue}
   if(-not $entry){continue}
   $label=if($entry.field -is [string]){$entry.field+': '}else{''}
   foreach($name in @('message','msg','detail','title')){if($entry.$name -is [string] -and $entry.$name){$parts.Add($label+[string]$entry.$name)}}
  }
 }
 $text=(@($parts|Select-Object -Unique) -join ' | ') -replace '[\x00-\x1f\x7f-\x9f]',' '
 if($text.Length -gt 2048){$text=$text.Substring(0,2048)+' [truncated]'}
 $text
}
function Format-S1QueryHttpError($Reply,[string]$Operation) {
 $category=switch([int]$Reply.Status){400{'Request/query rejected; check fields, schema mode, time and account parameters.'} 401{'SDL credentials rejected.'} 403{'SDL query permission/scope denied.'} 404{'Query endpoint/job unavailable or expired.'} 429{'SDL rate limit reached.'} default{'SDL service/HTTP error.'}}
 $reason=if($Reply.PSObject.Properties['Reason']){[string]$Reply.Reason}else{''}
 'Event Search '+$Operation+' HTTP '+$Reply.Status+'. '+$category+$(if($reason){' Server: '+$reason}else{' No structured server reason returned.'})
}
function Invoke-S1EventWire {
 param($Session,[ValidateSet('Launch','Poll','Delete')][string]$Operation,$Body=$null,[string]$Id='',[int]$LastStep=0)
 $uri=New-S1EventUri $Session $Operation $Id $LastStep
 $method=switch($Operation){'Launch'{'POST'} 'Poll'{'GET'} 'Delete'{'DELETE'}}
 $request=$null;$response=$null;$pointer=[IntPtr]::Zero;$plain='';$cancel=[Threading.CancellationTokenSource]::new(10000)
 try{
  $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Session.EventToken);$plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
  if($plain -match '[^\x21-\x7e]'){throw 'Invalid token format.'}
  $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($method),$uri)
  $request.Headers.Authorization=[Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer',$plain);$request.Headers.Accept.ParseAdd('application/json')
  if($Operation -eq 'Launch'){$request.Content=[Net.Http.StringContent]::new(($Body|ConvertTo-Json -Depth 10 -Compress),[Text.Encoding]::UTF8,'application/json')}
  else{$null=$request.Headers.TryAddWithoutValidation('X-Dataset-Query-Forward-Tag',$Session.EventQueries[$Id].Tag)}
  $httpWatch=[Diagnostics.Stopwatch]::StartNew()
  $response=$Session.Client.SendAsync($request,$cancel.Token).GetAwaiter().GetResult()
  $raw=if($response.Content){$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()}else{''}
  $httpWatch.Stop();$decodeWatch=[Diagnostics.Stopwatch]::StartNew()
  $tag='';$values=$null;if($response.Headers.TryGetValues('X-Dataset-Query-Forward-Tag',[ref]$values)){$tag=@($values)[0]}
  $status=[int]$response.StatusCode;$data=$null;$valid=$true;$reason=''
  if($status -eq 200){try{$data=Protect-S1EventValue ($raw|ConvertFrom-Json -Depth 64 -ErrorAction Stop) $Session}catch{$valid=$false}}
  elseif($status -ge 400){try{$errorBody=Protect-S1EventValue ($raw|ConvertFrom-Json -Depth 64 -ErrorAction Stop) $Session;$reason=Get-S1QueryErrorText $errorBody}catch{$reason=''}}
  $decodeWatch.Stop()
  # This is client envelope metadata, never a flag read from the API payload.
  [pscustomobject]@{Status=$status;Body=$data;Valid=$valid;Tag=$tag;Reason=$reason;RedactedByClient=($valid -and $status -eq 200);HttpMilliseconds=$httpWatch.Elapsed.TotalMilliseconds;DecodeMilliseconds=$decodeWatch.Elapsed.TotalMilliseconds}
 }catch{throw 'Event Search HTTPS request failed (connection/TLS/timeout/response limit/token format). Launch was not automatically retried; server-side query ownership may be unknown.'}
 finally{if($response){$response.Dispose()};if($request){$request.Headers.Authorization=$null;$request.Dispose()};$cancel.Dispose();$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
}
function Wait-S1EventPoll {Start-Sleep -Seconds 1}
function Add-S1QueryTiming($Timing,$Reply) {
 if($Reply.PSObject.Properties['HttpMilliseconds'] -and $Reply.PSObject.Properties['DecodeMilliseconds']){
  $Timing.HttpMilliseconds+=$Reply.HttpMilliseconds;$Timing.DecodeMilliseconds+=$Reply.DecodeMilliseconds;$Timing.TimedResponses++
 }
}
function Remove-S1OwnedQuery($Session,[string]$Id) {
 $reply=Invoke-S1EventWire $Session Delete -Id $Id
 if($reply.Status -in @(204,404)){$Session.EventQueries.Remove($Id);return $(if($reply.Status -eq 204){'Deleted'}else{'Already absent'})}
 throw ('Query cleanup not confirmed (HTTP '+$reply.Status+'). No arbitrary/endpoint DELETE was attempted.')
}
function Read-S1QueryPage {
 param($Session,$Body,[Diagnostics.Stopwatch]$Watch,[int]$BudgetSeconds)
 $id='';$result=$null;$errorText='';$cleanup='No registered query';$complete=$false;$redacted=$false
 $timing=[pscustomobject]@{HttpMilliseconds=0.0;DecodeMilliseconds=0.0;PollWaitMilliseconds=0.0;CleanupMilliseconds=0.0;TimedResponses=0}
 $diagnostics=[pscustomobject]@{Polls=0;Initial=$null;Latest=$null;Readiness='Pending';Timing=$timing}
 try{
  $reply=Invoke-S1EventWire $Session Launch -Body $Body
  Add-S1QueryTiming $timing $reply
  if($reply.Status -ne 200){throw ((Format-S1QueryHttpError $reply 'launch')+' No launch retry was made.')}
  if(-not $reply.Valid -or -not $reply.Body){throw 'Malformed query launch response; query ownership is unknown.'}
  $result=Resolve-S1QueryResult $reply.Body
  if(-not (Test-S1QueryId $result.id)){$length=if($result.id -is [string]){$result.id.Length}else{0};throw ('Launch query ID has unsupported type/format (string length '+$length+'). Shape: '+(Get-S1QueryShape $reply.Body)+'. No ID value is printed; query ownership is unknown.')}
  $id=[string]$result.id
  $Session.EventQueries[$id]=[pscustomobject]@{Origin=$Session.Origin;Tag=[string]$reply.Tag}
  $null=New-S1EventUri $Session Poll $id 0
  $step=0
  while($true){
   if($result.error){throw ('Query error: '+([string]$result.error.message -replace '[\x00-\x1f\x7f]',' '))}
   $done=$null;$total=$null
   foreach($name in @('stepsCompleted','stepsTotal')){
    if($null -ne $result.$name){$n=0;if(-not [int]::TryParse([string]$result.$name,[ref]$n) -or $n -lt 0){throw 'Invalid query progress counter.'};if($name -eq 'stepsCompleted'){$done=$n}else{$total=$n}}
   }
   # Only bounded numeric/boolean evidence: no IDs, routing tags, cursors or event content.
   $snapshot=[pscustomobject]@{StepsCompleted=$done;StepsTotal=$total;HasData=($null -ne $result.data);Matches=$(if($result.data.matches -is [array]){$result.data.matches.Count}else{$null})}
   if($null -eq $diagnostics.Initial){$diagnostics.Initial=$snapshot};$diagnostics.Latest=$snapshot
   if($null -ne $done){if($done -lt $step){throw 'Invalid/decreasing query progress.'};$step=$done}
   # Non-null data can contradict counters that still show work remaining.
   # Wait for the same owned query rather than failing it or certifying the placeholder empty.
   $unfinished=($null -ne $done -and $null -ne $total -and $done -lt $total)
   if($null -ne $result.data -and -not $unfinished){$complete=$true;$redacted=($reply.RedactedByClient -is [bool] -and $reply.RedactedByClient);$diagnostics.Readiness=$(if($null -ne $done -and $null -ne $total){'DataWithFinishedProgress'}else{'DataWithoutProgress'});break}
   if($Watch.Elapsed.TotalSeconds -ge $BudgetSeconds){throw 'Search time budget reached; completed earlier pages retained.'}
   $pause=[Diagnostics.Stopwatch]::StartNew();try{Wait-S1EventPoll}finally{$timing.PollWaitMilliseconds+=$pause.Elapsed.TotalMilliseconds}
   # Request results from step zero each time. Advancing lastStepSeen could omit earlier
   # result-bearing steps when only the final response is consumed by our page reader.
   $diagnostics.Polls++
   $reply=Invoke-S1EventWire $Session Poll -Id $id -LastStep 0
   Add-S1QueryTiming $timing $reply
   if($reply.Status -ne 200){throw ((Format-S1QueryHttpError $reply 'polling')+' Results are incomplete.')}
   if(-not $reply.Valid -or -not $reply.Body){throw 'Malformed poll response; no other query will be followed.'}
   $polled=Resolve-S1QueryResult $reply.Body
   if($polled.id -isnot [string] -or $polled.id -cne $id){throw 'Malformed/mismatched poll response; no other query will be followed.'}
   $result=$polled
  }
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message}
 finally{
  if($id -and $Session.EventQueries.ContainsKey($id)){
   $cleanupWatch=[Diagnostics.Stopwatch]::StartNew()
   try{$cleanup=Remove-S1OwnedQuery $Session $id}catch{$cleanup='UNKNOWN';$errorText+=' '+$_.Exception.Message}finally{$timing.CleanupMilliseconds=$cleanupWatch.Elapsed.TotalMilliseconds}
  }
 }
 [pscustomobject]@{Complete=$complete;Cleanup=$cleanup;Error=$errorText.Trim();Result=$result;Diagnostics=$diagnostics;RedactedByClient=$redacted}
}
function ConvertFrom-S1EventTimestamp($Value) {
 try{[decimal]$ns=[decimal]::Parse([string]$Value,[Globalization.CultureInfo]::InvariantCulture);$ticks=[long][decimal]::Truncate($ns/100);[DateTimeOffset]::UnixEpoch.AddTicks($ticks).ToString('o')}catch{'UNKNOWN'}
}
function Get-S1EventField($Event,[string]$Name) {
 foreach($container in @($Event.values,$Event.serverInfo)){
  if(-not $container){continue}
  if($container.PSObject.Properties[$Name]){return $container.$Name}
  $node=$container;foreach($part in $Name.Split('.')){if($null -eq $node){break};$node=$node.$part};if($null -ne $node){return $node}
 }
 $null
}
function ConvertTo-S1LogPage {
 param([array]$Matches,[ValidateSet('Ascending','Descending')][string]$EqualOrder='Ascending')
 # The schema says ascending wire order; deployments may honour ascending=false instead.
 # Inspect exact nanosecond values rather than unconditionally reversing the response.
 $up=$false;$down=$false;$previous=$null;$oldest=$null;$newest=$null
 foreach($event in $Matches){
  $stamp=[decimal]0
  $text=if($event.timestamp -is [string]){$event.timestamp}elseif($event.timestamp -is [ValueType] -and $event.timestamp -is [IFormattable]){$event.timestamp.ToString($null,[Globalization.CultureInfo]::InvariantCulture)}else{''}
  if(-not [decimal]::TryParse($text,[Globalization.NumberStyles]::Integer,[Globalization.CultureInfo]::InvariantCulture,[ref]$stamp)){throw 'Missing/invalid LOG nanosecond timestamp; cannot select a safe continuation cursor.'}
  if($null -ne $previous){if($stamp -gt $previous){$up=$true};if($stamp -lt $previous){$down=$true}}
  if($null -eq $oldest -or $stamp -lt $oldest){$oldest=$stamp};if($null -eq $newest -or $stamp -gt $newest){$newest=$stamp};$previous=$stamp
 }
 if($up -and $down){throw 'LOG page has mixed timestamp order; cannot select a safe continuation cursor.'}
 $order=if($up){'Ascending'}elseif($down){'Descending'}else{'Equal'}
 $effective=if($order -eq 'Equal'){$EqualOrder}else{$order}
 $events=@($Matches);if($effective -eq 'Ascending'){[array]::Reverse($events)}
 [pscustomobject]@{Events=$events;WireOrder=$order;TieOrder=$effective;Count=$events.Count;OldestTimestampNs=$oldest;NewestTimestampNs=$newest}
}
function ConvertTo-S1EventRow($Event) {
 $device=Get-S1EventField $Event 'endpoint.name';if(-not $device){$identity=Get-S1EventField $Event 'agent.uuid';if($identity){$device='UUID: '+$identity}else{$sourceHost=Get-S1EventField $Event 'serverHost';$device=$(if($sourceHost){'serverHost: '+$sourceHost}else{'UNKNOWN'})}}
 [pscustomobject]@{TimeUtc=(ConvertFrom-S1EventTimestamp $Event.timestamp);TimestampNs=[string]$Event.timestamp;Device=[string]$device;AgentUuid=[string](Get-S1EventField $Event 'agent.uuid');Category=[string](Get-S1EventField $Event 'event.category');Process=[string](Get-S1EventField $Event 'src.process.name');CommandLine=[string](Get-S1EventField $Event 'src.process.cmdline');TargetProcess=[string](Get-S1EventField $Event 'tgt.process.name');TargetCommandLine=[string](Get-S1EventField $Event 'tgt.process.cmdline');User=[string](Get-S1EventField $Event 'src.process.user');DNS=[string](Get-S1EventField $Event 'event.dns.request');DestinationIP=[string](Get-S1EventField $Event 'dst.ip.address');Raw=$Event}
}
function Invoke-S1EventSearch {
 param($Session,$Plan,[ValidateRange(1,600)][int]$BudgetSeconds=120)
 $watch=[Diagnostics.Stopwatch]::StartNew();$start=[datetime]::UtcNow.ToString('o');$rows=[Collections.Generic.List[object]]::new();$raw=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$warnings=[Collections.Generic.List[string]]::new();$cursors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $cursor='';$pages=0;$complete=$false;$more=$false;$estimated=$null;$resolved=$null;$cleanups=@();$columnDefs=@();$diagnostics=@();$equalOrder='Ascending'
 if($Session.EventQueries.Count){throw 'An earlier query cleanup is unconfirmed. Disconnect/reconnect or resolve that query before starting another.'}
 while($pages -lt 50 -and $watch.Elapsed.TotalSeconds -lt $BudgetSeconds){
  $page=Read-S1QueryPage $Session (New-S1EventBody $Plan $cursor) $watch $BudgetSeconds;$pages++;$cleanups+=@($page.Cleanup)
  if($page.Error){$errors.Add($page.Error)}
  if($page.Diagnostics.Readiness -eq 'DataWithoutProgress'){$warnings.Add('API returned data without both progress counters; query completion is uncertain.')}
  $result=$page.Result;if($result){$resolved=$result.resolvedTimeRange;$diagnostics+=@($result|Select-Object stepsCompleted,stepsTotal,cpuUsage,resolvedTimeRange,error)}
  if(-not $page.Complete -or -not $result -or $null -eq $result.data){break}
  $data=$result.data
  try{
   if($Plan.Mode -eq 'LOG'){
    if($data.matches -isnot [array]){throw 'LOG response omitted its matches array; raw shape not treated as an empty search.'}
    if($null -eq $estimated){$estimated=$data.estimatedMatchCount}
    $ordered=ConvertTo-S1LogPage $data.matches $equalOrder;$equalOrder=$ordered.TieOrder;$events=$ordered.Events
    foreach($event in $events){
     $eventCursor=[string]$event.cursor
     if(-not $eventCursor -or $eventCursor.Length -gt 8192 -or $eventCursor -match '[\x00-\x1f\x7f]'){throw 'An event cursor is missing/invalid; paging cannot safely continue.'}
     if(-not $cursors.Add($eventCursor)){if(-not $warnings.Contains('Repeated event cursor skipped; dataset changed or exclusive paging was not honored.')){$warnings.Add('Repeated event cursor skipped; dataset changed or exclusive paging was not honored.')};continue}
     if($rows.Count -ge $Plan.Limit){$more=$true;continue}
     $raw.Add($event);$rows.Add((ConvertTo-S1EventRow $event))
    }
    if($events.Count -lt [math]::Min(500,$Plan.Limit)){$complete=-not $more;if($null -ne $estimated -and [double]$estimated -gt $rows.Count){$warnings.Add('Estimated matches exceed loaded events; estimates are not exact and completeness is uncertain.')};break}
    $next=if($events.Count){[string]$events[-1].cursor}else{''}
    if(-not $next -or $next -eq $cursor){throw 'Event paging made no progress.'}
    $cursor=$next;$more=$true
    if($rows.Count -ge $Plan.Limit){break}
    $more=$false
   }else{
    if($data.columns -isnot [array] -or $data.values -isnot [array]){throw 'PowerQuery TABLE response omitted columns/values arrays.'}
    $columns=@($data.columns);$columnDefs=$columns;$names=@($columns|ForEach-Object {[string]$_.name})
    if(@($names|Where-Object {-not $_}).Count -or @($names|ForEach-Object {$_.ToLowerInvariant()}|Select-Object -Unique).Count -ne $names.Count){throw 'PowerQuery column names are empty/duplicated; inspect raw results instead of mislabelling cells.'}
    foreach($cells in $data.values){
     if(@($cells).Count -ne $columns.Count){throw 'PowerQuery row/column length mismatch.'}
     if($rows.Count -ge $Plan.Limit){$more=$true;break}
     $row=[ordered]@{};for($i=0;$i -lt $columns.Count;$i++){$row[$names[$i]]=$cells[$i]};$record=[pscustomobject]$row;$rows.Add($record);$raw.Add($record)
    }
    foreach($requiredSignal in @('warnings','omittedEvents','discardedArrayItems','partialResultsDueToTimeLimit')){if(-not $data.PSObject.Properties[$requiredSignal]){$warnings.Add('API omitted completeness signal: '+$requiredSignal)}}
    foreach($warning in @($data.warnings)) {if($warning){$warnings.Add([string]$warning)}}
    if($data.partialResultsDueToTimeLimit -eq $true -or [double]$data.omittedEvents -gt 0 -or [long]$data.discardedArrayItems -gt 0){$warnings.Add('API reports partial results, omitted events or discarded array items.')}
    $estimated=$data.matchCount;$complete=-not $more -and $warnings.Count -eq 0;break
   }
  }catch{$errors.Add($_.Exception.Message);break}
  if($page.Cleanup -notin @('Deleted','Already absent')){break}
  Wait-S1EventPoll
 }
 if(-not $complete -and -not $errors.Count -and -not $warnings.Count){$warnings.Add('Result/page/time cap reached; more matching data may exist.')}
 $rejectedCredential=($errors -join ' ') -match 'HTTP 401'
 if($rejectedCredential){$errors.Add('SDL credential rejected and cleared; working MGMT connection was retained. Any unconfirmed job cleanup requires server expiry/console review.')}
 $safePlan=Protect-S1EventValue $Plan $Session
 $report=[pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneEventSearch';View='EventSearch';Console=$Session.Origin;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Query=$safePlan;Complete=($complete -and $errors.Count -eq 0 -and $warnings.Count -eq 0);HasMore=$more;Pages=$pages;EstimatedMatchCount=$estimated;ResolvedTimeRange=$resolved;Cleanup=$cleanups;QueryDiagnostics=$diagnostics;Columns=$columnDefs;Scope=$Plan.Scope;Errors=$errors.ToArray();Warnings=$warnings.ToArray();Results=$(if($Plan.Mode -eq 'LOG'){@($rows.ToArray()|Select-Object * -ExcludeProperty Raw)}else{@($rows.ToArray())});Records=$raw.ToArray();Notes=@('LOG matches are browsed newest first; raw epoch nanoseconds are retained. UTC display has 100ns precision.','Counts may be estimates. Empty results do not prove absence; token scope, retention, data source, query and partial limits apply.','PowerQuery rows are query output, not necessarily individual events; advanced joins/unions can read other devices in selected authorized accounts.','Only owned search jobs are deleted. No endpoint configuration, mitigation, scan or saved-search actions are performed.')}
 $safeReport=Protect-S1EventValue $report $Session
 if($rejectedCredential){if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};$Session.EventQueries.Clear()}
 $safeReport
}
function Set-S1EventCredential($Session) {
 if($Session.EventQueries.Count){throw 'Resolve pending query cleanup before changing the search token.'}
 $choice=(Read-Host 'Event Search: Enter reuses the connected service-user token; S enters a separate SDL service token; B back').Trim()
 if($choice -match '^(?i:b|q)$'){return $false}
 if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null}
 if($choice -match '^(?i:s)$'){
  $token=Read-Host 'SDL Bearer service token (masked)' -AsSecureString
  try{if(-not $token.Length -or $token.Length -gt 8192){throw 'Invalid token length.'};$Session.EventToken=$token.Copy()}finally{$token.Dispose()}
 }elseif(-not $choice){$Session.EventToken=$Session.Token.Copy()}else{throw 'Choose Enter, S or B.'}
 $true
}
function Select-S1EventDevices($Session) {
 $snapshot=Get-S1CachedSnapshot $Session 'agents';$picked=@{};$state=@{}
 $agents=@($snapshot.Records|Where-Object {$_.uuid -and $_.accountId})
 if(-not $agents.Count){throw 'No loaded endpoints have UUID/account IDs. Check Agents permission and coverage; no name-only/global search fallback.'}
 while($true){
  $items=@(for($i=0;$i -lt $agents.Count;$i++){$a=$agents[$i];[pscustomobject]@{Id=[string]$i;Label=($(if($picked.ContainsKey([string]$i)){'[selected] '}else{''})+$a.computerName+' | '+$a.siteName+' | '+$a.accountName);Detail=('UUID: '+$a.uuid);Record=$a}})
  $choice=Show-PcMenu -Title 'Event Search: select endpoints' -Items $items -State $state -Filterable -Commands @{D='Done'} -HeaderLines @(('Selected '+$picked.Count+'/20 | Select toggles | D: done | Back: cancel'),('Loaded agents: '+$agents.Count+' | inventory complete: '+$snapshot.Complete),'Selections use UUID/account IDs. Same-named endpoints are not silently combined.')
  if($choice.Action -eq 'Back'){return ,@()}
  if($choice.Action -eq 'Select'){$key=$choice.Item.Id;if($picked.ContainsKey($key)){$picked.Remove($key)}elseif($picked.Count -lt 20){$picked[$key]=$choice.Item.Record}else{Write-Warning 'Select at most 20 endpoints.'};continue}
  if($choice.Command -eq 'D' -and $picked.Count){return ,@($picked.Values)}
 }
}
function Read-S1EventPlan($Devices) {
 $kind=(Read-Host '1: raw events / S1QL filter [default] | 2: PowerQuery TABLE | B: back').Trim()
 if($kind -match '^(?i:b|q)$'){return $null};if(-not $kind){$kind='1'};if($kind -notin @('1','2')){throw 'Choose 1 or 2.'}
 $mode=if($kind -eq '2'){'PQ'}else{'LOG'}
 Write-Host 'Enter the same filter/query text used in Event Search. Selected device UUIDs and account IDs will be added to the initial filter.'
 if($mode -eq 'PQ'){Write-Warning 'Advanced joins/unions/subqueries can reference other devices in the selected authorized accounts. A final output-row limit is appended.'}
 $expression=Read-Host $(if($mode -eq 'LOG'){'Optional S1QL filter (blank: all events for selected devices)'}else{'PowerQuery (for example: event.category = "dns" | group count() by endpoint.name)'})
 $window=(Read-Host 'Time range: 1=15m | 2=1h | 3=4h [default] | 4=24h | 5=custom UTC | B back').Trim()
 if($window -match '^(?i:b|q)$'){return $null};if(-not $window){$window='3'}
 $end=[DateTimeOffset]::UtcNow
 if($window -eq '5'){
  $startText=Read-Host 'UTC start, e.g. 2026-01-02T10:00:00Z';$endText=Read-Host 'UTC end (must end with Z)'
  if($startText -notmatch 'Z$' -or $endText -notmatch 'Z$'){throw 'Custom timestamps must explicitly end with Z (UTC).'}
  $start=[DateTimeOffset]::Parse($startText,[Globalization.CultureInfo]::InvariantCulture);$end=[DateTimeOffset]::Parse($endText,[Globalization.CultureInfo]::InvariantCulture)
 }else{$minutes=switch($window){'1'{15} '2'{60} '3'{240} '4'{1440} default{throw 'Choose a listed time range.'}};$start=$end.AddMinutes(-$minutes)}
 $text=(Read-Host 'Maximum result rows, 1-10000 [1000]').Trim();$limit=1000;if($text -and (-not [int]::TryParse($text,[ref]$limit) -or $limit -lt 1 -or $limit -gt 10000)){throw 'Choose 1-10000.'}
 New-S1EventPlan -Devices $Devices -Start $start -End $end -Mode $mode -Expression $expression -Limit $limit
}
function Show-S1EventResults($Report,[string]$Title='Event Search results') {
 $state=@{}
 while($true){
  $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
   $row=$Report.Results[$i]
   if($Report.Query.Mode -eq 'LOG'){$label=$row.TimeUtc+' | '+$row.Device+' | '+$row.Category;$detail=$row.Process+' | '+$row.CommandLine+$(if($row.TargetProcess){' -> '+$row.TargetProcess+' | '+$row.TargetCommandLine}else{''})+' | DNS '+$row.DNS+' | dst '+$row.DestinationIP}
   else{$label=(@($row.PSObject.Properties|Select-Object -First 3|ForEach-Object {$_.Name+'='+[string]$_.Value}) -join ' | ');$detail='PowerQuery result row (may be aggregated)'}
   [pscustomobject]@{Id=[string]$i;Label=$(if($label){$label}else{'Result '+($i+1)});Detail=$detail;Record=$row;Raw=$Report.Records[$i]}
  })
  $choice=Show-PcMenu -Title $Title -Items $items -State $state -Filterable -Commands @{D='Scope/errors';E='Export'} -HeaderLines @(
   ($Report.Console+' | '+$Report.Query.Mode+' | complete within query scope: '+$Report.Complete),('Rows: '+$Report.Results.Count+' | pages: '+$Report.Pages+' | estimated matches: '+$Report.EstimatedMatchCount),
   ($Report.Query.StartUtc+' to '+$Report.Query.EndUtc),('Cleanup: '+($Report.Cleanup -join ', ')+' | errors: '+$Report.Errors.Count+' | warnings: '+$Report.Warnings.Count),'Select: full row/event | D: query/scope/errors | E: JSON/CSV (all loaded rows, including text-filtered-out rows)') -EmptyMessage 'No loaded results; inspect query, permissions, retention and coverage before drawing conclusions.'
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){[pscustomobject]@{Summary=$choice.Item.Record;Raw=$choice.Item.Raw}|ConvertTo-Json -Depth 40|Out-Host;Wait-S1MenuReturn;continue}
  try{if($choice.Command -eq 'E'){Show-S1Export $Report}else{$Report|Select-Object Console,StartedUtc,FinishedUtc,Query,Scope,Complete,HasMore,Pages,EstimatedMatchCount,ResolvedTimeRange,Cleanup,Errors,Warnings,Columns,QueryDiagnostics,Notes|ConvertTo-Json -Depth 20|Out-Host};Wait-S1MenuReturn}catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1EventSearch($Session) {
 Write-Host 'Event Search uses SDL Long Running Query, Bearer service-token auth and SDL Query API View permission. Existing inventory permissions do not prove search access.'
 $devices=Select-S1EventDevices $Session;if(-not $devices.Count){return}
 $plan=Read-S1EventPlan $devices;if(-not $plan){return}
 if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){return}
 (Protect-S1EventValue $plan $Session)|ConvertTo-Json -Depth 10|Out-Host
 Write-Host 'POST launches the read query; GET polls; DELETE cleans up only this session query job. No endpoint actions or saved-search changes. Runtime/data-source limits and query costs still apply.'
 if((Read-Host 'Run this query? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 Write-Host 'Searching (120s collection budget, plus an in-flight request/cleanup; Ctrl+C cancels)...' -ForegroundColor Cyan
 $report=Invoke-S1EventSearch $Session $plan
 Show-S1EventResults $report
}
# Local manifest validation and bounded JSON-array inspection; no API requests here.
function Get-S1FileDigest([string]$Path) {
 $file=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
 try{[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($file))}finally{$file.Dispose()}
}
function Get-S1PlanFingerprint([string]$Origin,$Plan) {
 $value=[ordered]@{Console=(ConvertTo-S1Origin $Origin);Query=[string]$Plan.Query;StartMs=[string]$Plan.StartMs;EndMs=[string]$Plan.EndMs;AccountIds=@($Plan.AccountIds);DeviceUuids=@($Plan.DeviceUuids);Schema=[string]$Plan.Schema;Limit=[int]$Plan.Limit}
 [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($value|ConvertTo-Json -Depth 5 -Compress))))
}
function Get-S1PartName([string]$Root,[int]$Number) {
 if(-not $Root -or $Root -in @('.','..') -or $Root -match '[\\/\x00-\x1f\x7f]' -or [IO.Path]::GetFileName($Root) -cne $Root){throw 'Invalid collection filename.'}
 if($Number -eq 1){return $Root}
 [IO.Path]::GetFileNameWithoutExtension($Root)+'.part'+$Number.ToString('D3')+'.json'
}
function Read-S1LocalManifest([string]$Path) {
 $info=[IO.FileInfo]::new($Path)
 if(-not $info.Exists -or $info.Length -gt 2MB){throw 'Manifest missing or larger than the 2 MiB metadata limit.'}
 $m=[IO.File]::ReadAllText($info.FullName)|ConvertFrom-Json -Depth 48 -ErrorAction Stop
 if($m.Type -cne 'SentinelOneRawEventExport' -or $m.SchemaVersion -notin @(1,2)){throw 'Unsupported raw-export manifest.'}
 $m
}
function ConvertTo-S1ResumePlan($Saved) {
 if($Saved.Mode -cne 'LOG' -or $Saved.ExportKind -cne 'StreamingRawJSON' -or $Saved.Schema -notin @('AllData','EDR')){throw 'Manifest is not a supported raw LOG plan.'}
 $uuids=@($Saved.DeviceUuids);$accounts=@($Saved.AccountIds)
 if($uuids.Count -lt 1 -or $uuids.Count -gt 20 -or $accounts.Count -lt 1 -or $accounts.Count -gt $uuids.Count){throw 'Invalid saved device/account scope.'}
 foreach($id in $uuids){if($id -isnot [string] -or $id -notmatch '\A[A-Za-z0-9._:-]{1,256}\z'){throw 'Invalid saved device UUID.'}}
 foreach($id in $accounts){if($id -isnot [string] -or $id -notmatch '\A\d{1,32}\z'){throw 'Invalid saved account ID.'}}
 $scope='('+((@($uuids|ForEach-Object {'agent.uuid = "'+$_+'"'})) -join ' OR ')+')'
 $query=[string]$Saved.Query;$expression=''
 if($query -cne $scope){
  $suffix=' AND '+$scope
  if(-not $query.EndsWith($suffix,[StringComparison]::Ordinal)){throw 'Saved query does not match the saved UUID restriction.'}
  $leading=$query.Substring(0,$query.Length-$suffix.Length)
  if(-not $leading.StartsWith('(') -or -not $leading.EndsWith(')')){throw 'Invalid saved filter structure.'}
  $expression=$leading.Substring(1,$leading.Length-2)
 }
 $start=if($Saved.StartUtc -is [DateTimeOffset]){$Saved.StartUtc}elseif($Saved.StartUtc -is [datetime]){[DateTimeOffset]::new($Saved.StartUtc)}else{[DateTimeOffset]::Parse([string]$Saved.StartUtc,[Globalization.CultureInfo]::InvariantCulture)}
 $end=if($Saved.EndUtc -is [DateTimeOffset]){$Saved.EndUtc}elseif($Saved.EndUtc -is [datetime]){[DateTimeOffset]::new($Saved.EndUtc)}else{[DateTimeOffset]::Parse([string]$Saved.EndUtc,[Globalization.CultureInfo]::InvariantCulture)}
 if($start.ToUnixTimeMilliseconds().ToString() -cne [string]$Saved.StartMs -or $end.ToUnixTimeMilliseconds().ToString() -cne [string]$Saved.EndMs){throw 'Saved UTC and millisecond time bounds disagree.'}
 $devices=@(for($i=0;$i -lt $uuids.Count;$i++){[pscustomobject]@{uuid=$uuids[$i];accountId=$accounts[$i%$accounts.Count];computerName=$uuids[$i]}})
 $plan=New-S1BulkPlan $devices $start $end $expression $Saved.Schema ([int]$Saved.Limit)
 if($plan.Query -cne $query -or ($plan.AccountIds -join ',') -cne ($accounts -join ',') -or ($plan.DeviceUuids -join ',') -cne ($uuids -join ',')){throw 'Saved plan could not be reconstructed exactly.'}
 $plan
}
function Initialize-S1ExportScanner {
 if('S1ExportScanner' -as [type]){return}
 Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text.Json;
using System.Globalization;
using System.Collections.Generic;
using System.Security.Cryptography;
public sealed class S1ExportScanner : IDisposable {
 readonly FileStream file; readonly byte[] buffer=new byte[65536]; int index,length;
 readonly IncrementalHash hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
 readonly Queue<string> tail=new Queue<string>(); readonly HashSet<string> recent=new HashSet<string>(StringComparer.Ordinal);
 readonly long start,end; bool first=true,done; long? last;
 public long Count {get;private set;} public string LastCursor {get;private set;}
 public string LastTimestampNs {get {return last.HasValue?last.Value.ToString(CultureInfo.InvariantCulture):null;}}
 public string NewestTimestampNs {get;private set;} public string Digest {get;private set;}
 public long Bytes {get {return file.Length;}} public string[] Tail {get {return tail.ToArray();}}
 public S1ExportScanner(string path,long from,long to) {file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);start=from;end=to;try{if(White()!=91)throw new InvalidDataException("Export must be a JSON array.");}catch{file.Dispose();hash.Dispose();throw;}}
 int Byte() {if(index==length){length=file.Read(buffer,0,buffer.Length);index=0;if(length==0)return -1;hash.AppendData(buffer,0,length);}return buffer[index++];}
 int White() {int b;do{b=Byte();}while(b==32||b==9||b==10||b==13);return b;}
 void Finish() {if(White()!=-1)throw new InvalidDataException("Trailing data after JSON array.");done=true;Digest=Convert.ToHexString(hash.GetHashAndReset());}
 public bool ReadBatch(int maximum) {
  for(int n=0;n<maximum&&!done;n++){
   int b=White();if(first&&b==93){Finish();break;}if(b!=123)throw new InvalidDataException("Expected event object; unfinished/trailing-comma JSON is not resumable.");
   using(var record=new MemoryStream()){
    record.WriteByte((byte)b);int depth=1;bool quoted=false,escaped=false;
    while(depth>0){b=Byte();if(b<0)throw new InvalidDataException("Unfinished event JSON.");record.WriteByte((byte)b);if(record.Length>8388608)throw new InvalidDataException("Event exceeds the 8 MiB validation limit.");
     if(quoted){if(escaped)escaped=false;else if(b==92)escaped=true;else if(b==34)quoted=false;}
     else {if(b==34)quoted=true;else if(b==123||b==91)depth++;else if(b==125||b==93)depth--;if(depth>64)throw new InvalidDataException("Event nesting exceeds validation limit.");}
    }
    using(var doc=JsonDocument.Parse(record.ToArray(),new JsonDocumentOptions{MaxDepth=64})){
     JsonElement c,t;var root=doc.RootElement;
     if(!root.TryGetProperty("cursor",out c)||c.ValueKind!=JsonValueKind.String||!root.TryGetProperty("timestamp",out t))throw new InvalidDataException("Event lacks cursor/timestamp.");
     var cursor=c.GetString();if(string.IsNullOrEmpty(cursor)||cursor.Length>8192)throw new InvalidDataException("Invalid event cursor.");foreach(char ch in cursor)if(ch<32||ch==127)throw new InvalidDataException("Invalid event cursor.");
     long stamp;if(!long.TryParse(t.ValueKind==JsonValueKind.String?t.GetString():t.GetRawText(),NumberStyles.Integer,CultureInfo.InvariantCulture,out stamp)||stamp<start||stamp>end||(last.HasValue&&stamp>last.Value))throw new InvalidDataException("Event timestamps exceed the fixed range or newest-first order.");
     if(!recent.Add(cursor))throw new InvalidDataException("Repeated event cursor in checkpoint tail.");tail.Enqueue(cursor);if(tail.Count>5000)recent.Remove(tail.Dequeue());
     if(Count==0)NewestTimestampNs=stamp.ToString(CultureInfo.InvariantCulture);Count++;LastCursor=cursor;last=stamp;
    }
   }
   first=false;b=White();if(b==93)Finish();else if(b!=44)throw new InvalidDataException("Invalid event-array separator.");
  }
  return !done;
 }
 public void Dispose(){file.Dispose();hash.Dispose();}
}
'@
}
function Read-S1ResumeContext {
 param([string]$ManifestPath,[switch]$AllowLegacy)
 $path=[IO.Path]::GetFullPath($ManifestPath)
 if(-not $path.EndsWith('.manifest.json',[StringComparison]::OrdinalIgnoreCase)){throw 'Choose the export .manifest.json file.'}
 $dir=[IO.Path]::GetDirectoryName($path);$m=Read-S1LocalManifest $path
 if($m.CursorExhausted -eq $true){throw 'This collection already reached cursor exhaustion; there is nothing to resume.'}
 if($m.JsonClosed -ne $true -or $m.State -notin @('CANCELLED','PARTIAL','IN_PROGRESS')){throw 'Only closed, incomplete exports can be resumed. Unfinished/process-killed files require a new export.'}
 $origin=ConvertTo-S1Origin ([string]$m.Console);$plan=ConvertTo-S1ResumePlan $m.Query;$fingerprint=Get-S1PlanFingerprint $origin $plan
 $dataName=[IO.Path]::GetFileName($path).Substring(0,[IO.Path]::GetFileName($path).Length-14)
 $legacy=($m.SchemaVersion -eq 1)
 if($legacy -and -not $AllowLegacy){throw 'Legacy manifest has no baseline checksum. Explicit legacy acceptance is required.'}
 $number=if($legacy){1}else{[int]$m.PartNumber};$root=if($legacy){$dataName}else{[string]$m.RootDataFile}
 if($number -lt 1 -or $number -ge 1000 -or (Get-S1PartName $root $number) -cne $dataName){throw 'Part filename/number does not match the collection.'}
 $id=if($legacy){Get-S1FileDigest $path}else{[string]$m.CollectionId}
 if($id -notmatch '\A[A-Fa-f0-9]{32,64}\z'){throw 'Invalid collection identity.'}
 if(-not $legacy -and $m.Resume.PlanFingerprint -cne $fingerprint){throw 'Saved query/scope fingerprint has changed.'}
 if(-not $legacy -and $m.Resume.Eligible -ne $true){throw 'This manifest has no eligible verified resume checkpoint.'}
 $refs=@(if(-not $legacy){@($m.Parts|Where-Object {[int]$_.Number -lt $number})})
 if($refs.Count -ne $number-1){throw 'Collection part list is incomplete.'}
 $refs+=@([pscustomobject]@{Number=$number;DataFile=$dataName;ManifestFile=[IO.Path]::GetFileName($path);ManifestSha256=(Get-S1FileDigest $path)})
 Initialize-S1ExportScanner
 $verified=[Collections.Generic.List[object]]::new();$sources=[Collections.Generic.List[object]]::new();$total=0L;$lastCursor='';$lastNs=$null;$tail=@();$order='Ascending';$estimated=$null;$sequence=0
 foreach($ref in $refs){
  $sequence++
  if([int]$ref.Number -ne $sequence -or [string]$ref.DataFile -cne (Get-S1PartName $root $sequence) -or [string]$ref.ManifestFile -cne ([string]$ref.DataFile+'.manifest.json')){throw 'Invalid collection part sequence/path.'}
  $mp=Join-Path $dir $ref.ManifestFile;$dp=Join-Path $dir $ref.DataFile
  $mh=Get-S1FileDigest $mp
  if($ref.ManifestSha256 -isnot [string] -or $ref.ManifestSha256 -notmatch '\A[A-F0-9]{64}\z' -or $mh -cne $ref.ManifestSha256){throw 'A manifest checksum is missing or has changed.'}
  $part=Read-S1LocalManifest $mp;$partPlan=ConvertTo-S1ResumePlan $part.Query
  if((Get-S1PlanFingerprint (ConvertTo-S1Origin ([string]$part.Console)) $partPlan) -cne $fingerprint -or $part.JsonClosed -ne $true){throw 'Part scope/time/console or closure evidence differs.'}
  if($part.SchemaVersion -eq 1){$legacy=$true;if(-not $AllowLegacy){throw 'Collection includes a legacy part without a baseline checksum; explicit acceptance required.'};if($part.RangeVerified -ne $true){throw 'Legacy range evidence is unverified.'}}
  elseif($part.CollectionId -cne $id -or [int]$part.PartNumber -ne $sequence -or $part.Resume.PlanFingerprint -cne $fingerprint -or $part.Resume.PrefixRangeVerified -ne $true){throw 'Part collection/checkpoint evidence differs.'}
  $scan=[S1ExportScanner]::new($dp,([long]([decimal]$plan.StartMs*1000000)),([long]([decimal]$plan.EndMs*1000000)))
  try{
   while($scan.ReadBatch(256)){}
   if($scan.Count -ne [long]$part.ExportedEvents){throw 'Data event count differs from the manifest.'}
   if($lastNs -and $scan.NewestTimestampNs -and [long]$scan.NewestTimestampNs -gt [long]$lastNs){throw 'Parts move forward across a continuation boundary.'}
   if($part.SchemaVersion -eq 2 -and ($scan.Digest -cne [string]$part.Resume.DataSha256 -or $scan.Bytes -ne [long]$part.Resume.DataBytes)){throw 'Export data checksum/length has changed.'}
   if($sequence -lt $number -and ($ref.DataSha256 -cne $scan.Digest -or [long]$ref.DataBytes -ne $scan.Bytes -or [long]$ref.Events -ne $scan.Count)){throw 'Shared part metadata differs from the verified file.'}
   if($scan.Count){$lastCursor=$scan.LastCursor;$lastNs=$scan.LastTimestampNs;$tail=@(@($tail)+@($scan.Tail)|Select-Object -Last 5000)}
   if($part.SchemaVersion -eq 2 -and ($part.Resume.Cursor -cne $lastCursor -or [string]$part.Resume.TimestampNs -cne [string]$lastNs -or [long]$part.Resume.TotalEvents -ne $total+$scan.Count)){throw 'Saved cursor/count does not match the committed data.'}
   if($sequence -eq 1){$estimated=$part.EstimatedMatchCount}
   if($part.SchemaVersion -eq 2 -and $part.Resume.Order -in @('Ascending','Descending')){$order=$part.Resume.Order}elseif($part.LastPageOrdering.TieOrder -in @('Ascending','Descending')){$order=$part.LastPageOrdering.TieOrder}
   $total+=$scan.Count
   $verified.Add([pscustomobject]@{Number=$sequence;DataFile=[string]$ref.DataFile;ManifestFile=[string]$ref.ManifestFile;ManifestSha256=$mh;DataSha256=$scan.Digest;DataBytes=$scan.Bytes;Events=$scan.Count})
   $sources.Add([pscustomobject]@{Path=$mp;Sha256=$mh});$sources.Add([pscustomobject]@{Path=$dp;Sha256=$scan.Digest})
  }finally{$scan.Dispose()}
 }
 if(-not $lastCursor){throw 'No committed event cursor exists; start a new export.'}
 $next=Join-Path $dir (Get-S1PartName $root ($number+1))
 if([IO.File]::Exists($next) -or [IO.File]::Exists($next+'.manifest.json')){throw 'The next part already exists. Select its latest manifest; existing files will not be overwritten.'}
 [pscustomobject]@{Origin=$origin;Plan=$plan;Fingerprint=$fingerprint;CollectionId=$id;RootDataFile=$root;PartNumber=($number+1);Parts=$verified.ToArray();Sources=$sources.ToArray();TotalEvents=$total;Cursor=$lastCursor;TimestampNs=$lastNs;PreviousCursors=$tail;Order=$order;EstimatedTotal=$estimated;Legacy=$legacy;Path=$next}
}
function Start-S1ResumeExport($Session) {
 $newSession=$false;$handedBack=$false
 try{
  $path=(Read-Host 'Export manifest filename (.manifest.json); B back').Trim()
  if($path -match '^(?i:b|q)$'){$handedBack=$true;return $Session}
  Write-Host 'Validating manifest, data files, counts and checksums; no API query is submitted yet.' -ForegroundColor Cyan
  $header=Read-S1LocalManifest ([IO.Path]::GetFullPath($path));$allowLegacy=($header.SchemaVersion -eq 1 -or $header.Resume.LegacyBaseline -eq $true)
  if($allowLegacy){Write-Warning 'Legacy data has no original checksum. Structure/count/cursor can be verified now, but earlier changes cannot be ruled out.';if((Read-Host 'Accept legacy integrity uncertainty? [y/N]') -notmatch '^(?i:y|yes)$'){$handedBack=$true;return $Session}}
  $resume=Read-S1ResumeContext $path -AllowLegacy:$allowLegacy
  Write-Host ('Saved console: '+$resume.Origin+' | verified prior events: '+$resume.TotalEvents+' | next part: '+$resume.Path)
  if(-not $Session -or -not $Session.Connected){Write-Host 'Connect by entering the console origin independently; it must match the saved console.';$Session=Connect-S1Console;$newSession=$true}
  if(-not $Session){$handedBack=$true;return $null}
  if($Session.Origin -cne $resume.Origin){throw 'Connected console differs from the saved console. Reconnect using C; no query was submitted.'}
  if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){$handedBack=$true;return $Session}
  (Protect-S1EventValue $resume.Plan $Session)|ConvertTo-Json -Depth 10|Out-Host
  Write-Host 'Original files remain unchanged. A new read query starts at the saved event cursor. Retention and current token visibility still apply; an expired cursor stops without fallback.'
  if((Read-Host 'Resume into the new part? [y/N]') -match '^(?i:y|yes)$'){Export-S1RawEvents $Session $resume.Plan $resume.Path -ResumeContext $resume|Format-List|Out-Host;Wait-S1MenuReturn}
  $handedBack=$true;return $Session
 }finally{if($newSession -and -not $handedBack -and $Session){Disconnect-S1Session $Session}}
}
# Streaming raw LOG export. Never accumulates the event dataset in memory.
function New-S1BulkPlan {
 param($Devices,[DateTimeOffset]$Start,[DateTimeOffset]$End,[string]$Expression='',[ValidateSet('AllData','EDR')][string]$Schema='AllData',[ValidateRange(1,5000)][int]$PageSize=1000)
 $plan=New-S1EventPlan $Devices $Start $End LOG $Expression $PageSize -Bulk
 $plan|Add-Member Schema $Schema
 $plan|Add-Member ExportKind 'StreamingRawJSON'
 $plan
}
function New-S1ExportFile([string]$Path) {
 $options=[IO.FileStreamOptions]::new();$options.Mode=[IO.FileMode]::CreateNew;$options.Access=[IO.FileAccess]::Write
 if(-not $IsWindows){$options.UnixCreateMode=[IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite}
 [IO.FileStream]::new([IO.Path]::GetFullPath($Path),$options)
}
function Write-S1BulkManifest($Stream,$Manifest,$Session) {
 $safe=Protect-S1EventValue $Manifest $Session
 $json=ConvertTo-Json -InputObject $safe -Depth 40
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes($json)
 $Stream.Position=0;$Stream.SetLength(0);$Stream.Write($bytes,0,$bytes.Length);$Stream.Flush($true)
}
function Export-S1RawEvents {
 param($Session,$Plan,[string]$Path,[ValidateRange(1,168)][int]$MaxHours=24,$ResumeContext=$null)
 if($Plan.Mode -ne 'LOG' -or $Plan.ExportKind -ne 'StreamingRawJSON'){throw 'Use a raw bulk export plan.'}
 if($Session.EventQueries.Count){throw 'Resolve unconfirmed query cleanup before exporting.'}
 if(-not $Session.EventToken){throw 'Configure the Event Search service token first.'}
 $full=[IO.Path]::GetFullPath($Path);$manifestPath=$full+'.manifest.json'
 if($ResumeContext){
  if($Session.Origin -cne $ResumeContext.Origin -or $full -cne $ResumeContext.Path -or (Get-S1PlanFingerprint $Session.Origin $Plan) -cne $ResumeContext.Fingerprint){throw 'Resume console, destination or plan differs from the verified checkpoint.'}
  foreach($source in $ResumeContext.Sources){if((Get-S1FileDigest $source.Path) -cne $source.Sha256){throw 'A source file changed after resume validation; no query submitted.'}}
 }
 $data=$null;$meta=$null;$writer=$null;$first=$true;$closed=$false;$cursor='';$previous=@();$boundaries=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $watch=[Diagnostics.Stopwatch]::StartNew();$lastRangeVerified=$true;$equalOrder='Ascending';$cursorTime=$null
 $requestedStart=[decimal]$Plan.StartMs*1000000;$requestedEnd=[decimal]$Plan.EndMs*1000000
 $manifest=[pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneRawEventExport';State='IN_PROGRESS';Complete=$false;CursorExhausted=$false;JsonClosed=$false;StartedUtc=[datetime]::UtcNow.ToString('o');FinishedUtc=$null;Console=$Session.Origin;Query=$Plan;ExportedEvents=0L;Pages=0L;EstimatedMatchCount=$null;ResolvedTimeRange=$null;RangeVerified=$true;Error='';Warnings=@();Notes=@('Raw API LogEvent objects; credential/secret-field redaction and existing nesting limits apply. Not a byte-for-byte forensic image.','Newest-first, fixed anchored time range. No interactive 10000-row or 50-page cap.','Cursor exhaustion concerns only token-visible retained telemetry in selected accounts/devices. Not an atomic snapshot or proof of all historical activity.','EDR means field-name validation only, not product/data-source selection. No metadata-derived source filter is injected. AllData omits schema validation.','Files are never overwritten. Partial data is retained. No automatic resume or ambiguous-launch retry. Runtime/disk/API/permission limits can stop collection.')}
 $manifest|Add-Member CursorRangePages 0L
 $collectionId=if($ResumeContext){$ResumeContext.CollectionId}else{[guid]::NewGuid().ToString('N')}
 $partNumber=if($ResumeContext){$ResumeContext.PartNumber}else{1};$rootName=if($ResumeContext){$ResumeContext.RootDataFile}else{[IO.Path]::GetFileName($full)}
 $priorEvents=if($ResumeContext){[long]$ResumeContext.TotalEvents}else{0L};$priorParts=if($ResumeContext){@($ResumeContext.Parts)}else{@()}
 $manifest.SchemaVersion=2;$manifest|Add-Member CollectionId $collectionId;$manifest|Add-Member PartNumber $partNumber;$manifest|Add-Member RootDataFile $rootName;$manifest|Add-Member Parts @()
 $saved=[pscustomobject]@{Eligible=$false;PlanFingerprint=(Get-S1PlanFingerprint $Session.Origin $Plan);Cursor='';TimestampNs=$null;Order='Ascending';PrefixRangeVerified=$true;DataSha256=$null;DataBytes=0L;PriorEvents=$priorEvents;TotalEvents=$priorEvents;LegacyBaseline=($ResumeContext -and $ResumeContext.Legacy)}
 $manifest|Add-Member Resume $saved
 if($ResumeContext){$cursor=$ResumeContext.Cursor;$cursorTime=[decimal]$ResumeContext.TimestampNs;$equalOrder=$ResumeContext.Order;$previous=@($ResumeContext.PreviousCursors)}
 $performance=[pscustomobject]@{QueryReadSeconds=0.0;HttpSeconds=0.0;DecodeRedactSeconds=0.0;PollWaitSeconds=0.0;CleanupSeconds=0.0;LocalSeconds=0.0;PacingSeconds=0.0;ElapsedSeconds=0.0;EventsPerSecond=0.0;TimedResponses=0}
 $manifest|Add-Member Performance $performance
 $localWatch=$null;$checkpoint=$null
 try{
  # Reserve both paths before any query; never overwrite existing files.
  $meta=New-S1ExportFile $manifestPath
  try{$data=New-S1ExportFile $full}catch{$meta.Dispose();$meta=$null;[IO.File]::Delete($manifestPath);throw}
  $writer=[IO.StreamWriter]::new($data,[Text.UTF8Encoding]::new($false),65536,$true)
  $writer.WriteLine('[');$writer.Flush()
  $checkpoint=[pscustomobject]@{Length=$data.Position;Events=0L;Cursor=$cursor;TimestampNs=$(if($null -ne $cursorTime){$cursorTime.ToString([Globalization.CultureInfo]::InvariantCulture)}else{$null});Order=$equalOrder;RangeVerified=$lastRangeVerified}
  Write-S1BulkManifest $meta $manifest $Session
  while($true){
   if($watch.Elapsed.TotalHours -ge $MaxHours){throw 'Export runtime limit reached; partial output retained.'}
   # Per-page poll budget, rather than the interactive global collection budget.
   $queryWatch=[Diagnostics.Stopwatch]::StartNew()
   $page=Read-S1QueryPage $Session (New-S1EventBody $Plan $cursor) $queryWatch 120
   $queryWatch.Stop()
   $performance.QueryReadSeconds+=$queryWatch.Elapsed.TotalSeconds
   $timing=$page.Diagnostics.Timing
   if($timing){$performance.HttpSeconds+=$timing.HttpMilliseconds/1000;$performance.DecodeRedactSeconds+=$timing.DecodeMilliseconds/1000;$performance.PollWaitSeconds+=$timing.PollWaitMilliseconds/1000;$performance.CleanupSeconds+=$timing.CleanupMilliseconds/1000;$performance.TimedResponses+=$timing.TimedResponses}
   $localWatch=[Diagnostics.Stopwatch]::StartNew()
   $manifest.Pages++
   if(-not $manifest.PSObject.Properties['FirstPageDiagnostics']){$manifest|Add-Member FirstPageDiagnostics $page.Diagnostics}
   if(-not $manifest.PSObject.Properties['LastPageDiagnostics']){$manifest|Add-Member LastPageDiagnostics $page.Diagnostics}else{$manifest.LastPageDiagnostics=$page.Diagnostics}
   if($page.Diagnostics.Readiness -eq 'DataWithoutProgress' -and -not $manifest.Warnings.Contains('API returned data without both progress counters; query completion is uncertain.')){$manifest.Warnings+=@('API returned data without both progress counters; query completion is uncertain.')}
   if($page.Error -or -not $page.Complete){throw ('Query page incomplete: '+$page.Error)}
   if($page.Cleanup -notin @('Deleted','Already absent')){throw 'Owned query cleanup unconfirmed.'}
   $result=$page.Result;$batch=$result.data
   if($null -eq $batch -or $batch.matches -isnot [array]){throw 'Missing/malformed LOG matches array; no empty success assumed.'}
   $range=$result.resolvedTimeRange;$manifest.ResolvedTimeRange=$range
   $rangeMode='Missing';$rangeStart=$null;$rangeEnd=$null
   if($null -eq $range -or $null -eq $range.start -or $null -eq $range.end){$lastRangeVerified=$false}
   else{
    try{$rangeStart=[decimal]$range.start;$rangeEnd=[decimal]$range.end}catch{$lastRangeVerified=$false;throw 'Invalid resolved time range.'}
    $rangeMode='Rejected'
    if($rangeStart -eq $requestedStart -and $rangeEnd -eq $requestedEnd){$rangeMode='Anchored'}
    elseif($cursor -and $null -ne $cursorTime -and $rangeStart -eq $requestedStart -and $rangeEnd -ge $requestedStart -and $rangeEnd -le $requestedEnd -and ($rangeEnd -eq $cursorTime -or $rangeEnd -eq ($cursorTime+1))){
     # Newest-first cursor queries may resolve the effective upper bound to the previous
     # oldest event (or its +1 ns half-open boundary). The requested plan stays anchored.
     $rangeMode='CursorBoundary';$manifest.CursorRangePages++
    }
   }
   $rangeEvidence=[pscustomobject]@{Mode=$rangeMode;ResolvedStartNs=$rangeStart;ResolvedEndNs=$rangeEnd;PreviousOldestTimestampNs=$cursorTime}
   if(-not $manifest.PSObject.Properties['FirstPageRange']){$manifest|Add-Member FirstPageRange $rangeEvidence}
   if(-not $manifest.PSObject.Properties['LastPageRange']){$manifest|Add-Member LastPageRange $rangeEvidence}else{$manifest.LastPageRange=$rangeEvidence}
   if($rangeMode -eq 'Rejected'){$lastRangeVerified=$false;throw 'Server resolved a different time range unrelated to the requested bounds or cursor; refusing to certify full requested coverage.'}
   if($null -eq $manifest.EstimatedMatchCount -and $null -ne $batch.estimatedMatchCount){$estimate=0.0;if(-not [double]::TryParse([string]$batch.estimatedMatchCount,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$estimate) -or [double]::IsNaN($estimate) -or [double]::IsInfinity($estimate) -or $estimate -lt 0){throw 'Malformed estimated match count.'};$manifest.EstimatedMatchCount=$estimate}
   # The live reader propagates only the HTTP boundary's own redaction marker. API data
   # cannot set it. Custom/unmarked page providers retain the defensive redaction pass.
   if($page.RedactedByClient -isnot [bool] -or -not $page.RedactedByClient){$batch=Protect-S1EventValue $batch $Session}
   $ordered=ConvertTo-S1LogPage $batch.matches $equalOrder;$equalOrder=$ordered.TieOrder;$events=$ordered.Events
   $ordering=$ordered|Select-Object WireOrder,TieOrder,Count,OldestTimestampNs,NewestTimestampNs
   if(-not $manifest.PSObject.Properties['FirstPageOrdering']){$manifest|Add-Member FirstPageOrdering $ordering}
   if(-not $manifest.PSObject.Properties['LastPageOrdering']){$manifest|Add-Member LastPageOrdering $ordering}else{$manifest.LastPageOrdering=$ordering}
   if(-not $events.Count){$manifest.CursorExhausted=$true;break}
   if($ordered.OldestTimestampNs -lt $requestedStart -or $ordered.NewestTimestampNs -gt $requestedEnd -or ($null -ne $cursorTime -and $ordered.NewestTimestampNs -gt $cursorTime)){$lastRangeVerified=$false;throw 'LOG page timestamps fall outside the anchored range or move forward past the continuation boundary.'}
   $current=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
   foreach($event in $events){
    $key=[string]$event.cursor
    if(-not $key -or $key.Length -gt 8192 -or $key -match '[\x00-\x1f\x7f]'){throw 'Missing/invalid event cursor; cannot page safely.'}
    if(-not $current.Add($key) -or $previous.Contains($key)){throw 'Repeated event cursor despite exclusive paging; output is partial.'}
   }
   $next=[string]$events[-1].cursor
   $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($next)))
   if($next -eq $cursor -or -not $boundaries.Add($hash)){throw 'Cursor paging made no progress or cycled.'}
   # Serialize the bounded page once, before writing any separator. Strip only the outer
   # array brackets to append its elements to the single exported JSON array.
   $pageJson=ConvertTo-Json -InputObject @($events) -Depth 64 -Compress -WarningAction Stop
   if(-not $first){$writer.WriteLine(',')};$writer.Write($pageJson.Substring(1,$pageJson.Length-2));$first=$false
   $writer.Flush()
   # Publish length/count together only after the whole page is flushed. Cancellation
   # before publication discards that page, including any separator or partial writes.
   $checkpoint=[pscustomobject]@{Length=$data.Position;Events=($checkpoint.Events+$events.Count);Cursor=$next;TimestampNs=$ordered.OldestTimestampNs.ToString([Globalization.CultureInfo]::InvariantCulture);Order=$equalOrder;RangeVerified=$lastRangeVerified}
   $manifest.ExportedEvents=$checkpoint.Events
   $cursor=$next;$previous=$current;$cursorTime=$ordered.OldestTimestampNs
   # Always request the next cursor, including after a short page. Only an empty page exhausts it.
   $localWatch.Stop();$performance.LocalSeconds+=$localWatch.Elapsed.TotalSeconds
   $performance.ElapsedSeconds=$watch.Elapsed.TotalSeconds;$performance.EventsPerSecond=$manifest.ExportedEvents/[math]::Max(0.001,$performance.ElapsedSeconds)
   $manifest.RangeVerified=$lastRangeVerified;Write-S1BulkManifest $meta $manifest $Session
   $phase=if($timing -and $timing.TimedResponses){'requests '+[math]::Round($timing.HttpMilliseconds/1000,1)+'s, decode '+[math]::Round($timing.DecodeMilliseconds/1000,1)+'s, poll wait '+[math]::Round($timing.PollWaitMilliseconds/1000,1)+'s'}else{'query/read '+[math]::Round($queryWatch.Elapsed.TotalSeconds,1)+'s'}
   Write-Host ('Exported '+$manifest.ExportedEvents+' events'+$(if($ResumeContext){' in this part; collection '+($priorEvents+$manifest.ExportedEvents)}else{''})+' | pages '+$manifest.Pages+' | '+[math]::Round($performance.EventsPerSecond,1)+' events/s | page: '+$phase+', local '+[math]::Round($localWatch.Elapsed.TotalSeconds,1)+'s') -ForegroundColor Cyan
   $pause=[Diagnostics.Stopwatch]::StartNew();try{Wait-S1EventPoll}finally{$performance.PacingSeconds+=$pause.Elapsed.TotalSeconds}
  }
  $manifest.State='FINISHED'
 }catch [System.Management.Automation.PipelineStoppedException]{$manifest.State='CANCELLED';$manifest.Error='Cancelled; partial output retained.';throw}
 catch [OperationCanceledException]{$manifest.State='CANCELLED';$manifest.Error='Cancelled; partial output retained.';throw}
 catch{$manifest.State='PARTIAL';$manifest.Error=$_.Exception.Message}
 finally{
  # Engine pipeline stops can bypass catch while still entering finally.
  if($manifest.State -eq 'IN_PROGRESS'){$manifest.State='CANCELLED'}
  if($manifest.State -eq 'CANCELLED'){$manifest.Error='Interrupted after '+$(if($checkpoint){$checkpoint.Events}else{0})+' events; partial output retained.'}
  if($localWatch -and $localWatch.IsRunning){$localWatch.Stop();$performance.LocalSeconds+=$localWatch.Elapsed.TotalSeconds}
  if($writer){
   try{
    if($manifest.State -ne 'FINISHED' -and $checkpoint){
     $writer.Flush();$data.SetLength($checkpoint.Length);$data.Position=$checkpoint.Length
     $manifest.ExportedEvents=$checkpoint.Events
    }
    $writer.WriteLine();$writer.WriteLine(']');$writer.Flush();$data.Flush($true);$closed=($null -ne $checkpoint)
   }catch{$manifest.Error+=' JSON close/flush failed.'}
   $writer.Dispose()
  }
  if($data){$data.Dispose()}
  $performance.ElapsedSeconds=$watch.Elapsed.TotalSeconds;$performance.EventsPerSecond=$manifest.ExportedEvents/[math]::Max(0.001,$performance.ElapsedSeconds)
  $manifest.JsonClosed=$closed;$manifest.RangeVerified=$lastRangeVerified;$manifest.FinishedUtc=[datetime]::UtcNow.ToString('o')
  if(-not $lastRangeVerified){$manifest.Warnings+=@('Resolved-range or event-boundary evidence is missing/invalid; completeness is UNKNOWN.')}
  $saved.TotalEvents=$priorEvents+$manifest.ExportedEvents
  if($manifest.State -eq 'FINISHED' -and $saved.TotalEvents -eq 0){$manifest.Warnings+=@('API returned zero events. Verify the same exact UTC range, account scope and UUID in the console, and confirm service-token Event Search visibility/retention. This does not establish that the device had no activity.')}
  if($checkpoint){$saved.Cursor=$checkpoint.Cursor;$saved.TimestampNs=$checkpoint.TimestampNs;$saved.Order=$checkpoint.Order;$saved.PrefixRangeVerified=$checkpoint.RangeVerified}
  $estimate=if($ResumeContext){$ResumeContext.EstimatedTotal}else{$manifest.EstimatedMatchCount}
  if($null -ne $estimate -and [double]$estimate -ne $saved.TotalEvents){$manifest.Warnings+=@('Estimated matches differ from exported events; completeness is uncertain.')}
  if($saved.LegacyBaseline){$manifest.Warnings+=@('Legacy source had no original checksum; earlier integrity cannot be established.')}
  if($closed){
   try{$saved.DataSha256=Get-S1FileDigest $full;$saved.DataBytes=([IO.FileInfo]::new($full)).Length;$saved.Eligible=($saved.Cursor -and -not $manifest.CursorExhausted -and $saved.PrefixRangeVerified)}catch{$manifest.Warnings+=@('Could not establish a data checksum; resume is unavailable.')}
  }
  if($ResumeContext){foreach($source in $ResumeContext.Sources){try{if((Get-S1FileDigest $source.Path) -cne $source.Sha256){$manifest.Warnings+=@('A prior collection file changed during export; collection integrity is uncertain.');$saved.Eligible=$false}}catch{$manifest.Warnings+=@('A prior collection file is unavailable; collection integrity is uncertain.');$saved.Eligible=$false}}}
  $manifest.Parts=@($priorParts)+@([pscustomobject]@{Number=$partNumber;DataFile=[IO.Path]::GetFileName($full);ManifestFile=[IO.Path]::GetFileName($manifestPath);ManifestSha256=$null;DataSha256=$saved.DataSha256;DataBytes=$saved.DataBytes;Events=$manifest.ExportedEvents})
  $manifest.Complete=($manifest.State -eq 'FINISHED' -and $manifest.CursorExhausted -and $closed -and $lastRangeVerified -and -not $manifest.Warnings.Count)
  if($meta){try{Write-S1BulkManifest $meta $manifest $Session}finally{$meta.Dispose()}}
  if($manifest.State -eq 'CANCELLED'){
   # Pipeline output is discarded on Ctrl+C; direct host output is best effort.
   try{$Host.UI.WriteLine(('Export interrupted after '+$manifest.ExportedEvents+' events. Complete: False. JSON closed: '+$closed+'.'));$Host.UI.WriteLine(('Partial output: '+$full+' | Manifest: '+$manifestPath))}catch{}
  }
  $summary=[pscustomobject]@{Path=$full;Manifest=$manifestPath;Events=$manifest.ExportedEvents;CollectionEvents=$saved.TotalEvents;ResumeAvailable=$saved.Eligible;Complete=$manifest.Complete;State=$manifest.State;Warnings=@($manifest.Warnings);Error=(Protect-S1EventValue $manifest.Error $Session)}
  if($manifest.Error -match 'HTTP 401'){if($Session.EventToken){$Session.EventToken.Dispose();$Session.EventToken=$null};$Session.EventQueries.Clear()}
 }
 $summary
}
function Show-S1BulkPreview($Session,$Plan) {
 # Shallow-copy the plan: only the preview row limit changes, never the export plan.
 $preview=$Plan.PSObject.Copy();$preview.Limit=20
 Write-Host 'Preview only: up to 20 events from the exact selected scope/filter/time range. The full export plan is unchanged.' -ForegroundColor Cyan
 $report=Invoke-S1EventSearch $Session $preview
 Show-S1EventResults $report 'Export query preview (up to 20 events)'
}
function Start-S1BulkExport($Session) {
 $devices=Select-S1EventDevices $Session;if(-not $devices.Count){return}
 $expression=Read-Host 'Raw S1QL filter [Enter: all events for selected devices]; B back'
 if($expression -match '^(?i:b|q)$'){return}
 $hoursText=(Read-Host 'Lookback hours [400], 1-8760; C for custom UTC; B back').Trim()
 if($hoursText -match '^(?i:b|q)$'){return}
 $end=[DateTimeOffset]::UtcNow
 if($hoursText -eq 'C'){
  $a=Read-Host 'UTC start, ending Z';$b=Read-Host 'UTC end, ending Z'
  if($a -notmatch 'Z$' -or $b -notmatch 'Z$'){throw 'Use explicit UTC timestamps ending Z.'}
  $start=[DateTimeOffset]::Parse($a,[Globalization.CultureInfo]::InvariantCulture);$end=[DateTimeOffset]::Parse($b,[Globalization.CultureInfo]::InvariantCulture)
 }else{$hours=400;if($hoursText -and (-not [int]::TryParse($hoursText,[ref]$hours) -or $hours -lt 1 -or $hours -gt 8760)){throw 'Choose 1-8760 hours.'};$start=$end.AddHours(-$hours)}
 $mode=(Read-Host '1: All Data [default] | 2: EDR field validation only (not a product filter) | B back').Trim()
 if($mode -match '^(?i:b|q)$'){return};if($mode -notin @('','1','2')){throw 'Choose 1 or 2.'}
 $schema=if($mode -eq '2'){'EDR'}else{'AllData'}
 $sizeText=(Read-Host 'Events per API page, 1-5000 [1000]; larger pages reduce queries; smaller pages help with very large events (8 MiB limit)').Trim();$size=1000
 if($sizeText -and (-not [int]::TryParse($sizeText,[ref]$size) -or $size -lt 1 -or $size -gt 5000)){throw 'Choose 1-5000.'}
 $plan=New-S1BulkPlan $devices $start $end $expression $schema $size
 $path=(Read-Host 'Full .json output filename [Enter: timestamped local reports folder]; B back').Trim()
 if($path -match '^(?i:b|q)$'){return}
 if(-not $path){
  $root=[Environment]::GetFolderPath('LocalApplicationData');if(-not $root){$root=Join-Path $HOME '.local/share'}
  $dir=Join-Path $root 'Random-Toolkits/s1/reports'
  if($IsWindows){$null=[IO.Directory]::CreateDirectory($dir)}else{$null=[IO.Directory]::CreateDirectory($dir,([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute))}
  $path=Join-Path $dir ('s1-raw-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.json')
 }
 if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){return}
 (Protect-S1EventValue $plan $Session)|ConvertTo-Json -Depth 10|Out-Host
 Write-Host ('Output: '+$path+' | manifest: '+$path+'.manifest.json')
 Write-Host 'Streams full redacted raw records until cursor exhaustion. No row cap; 24h collection budget plus in-flight request/cleanup. Retention/permissions/API limits still apply. Ctrl+C retains partial files. No automatic resume.'
 $previewChoice=(Read-Host 'Preview up to 20 events before exporting? [y/N]; B back').Trim()
 if($previewChoice -match '^(?i:b|q)$'){return}
 if($previewChoice -match '^(?i:y|yes)$'){Show-S1BulkPreview $Session $plan}
 elseif($previewChoice -and $previewChoice -notmatch '^(?i:n|no)$'){throw 'Choose Y, N or B.'}
 if((Read-Host 'Start raw export? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 Export-S1RawEvents $Session $plan $path|Format-List|Out-Host
 Wait-S1MenuReturn
}
# Shared menu renderer is embedded at build time; adapt its heading without changing Windows/M365.
function Get-PcMenuHeading {
 param([string]$Title,[string]$Version=$script:PcToolkitVersion)
 'SENTINELONE TOOLKIT '+$script:S1ToolkitVersion+' | '+$Title
}
function Wait-S1MenuReturn { $null=Read-Host 'Press Enter to return' }
function Connect-S1Console {
 $url=(Read-Host 'SentinelOne HTTPS console origin (B: back)').Trim()
 if(-not $url -or $url -match '^(?i:b|q|0)$'){return $null}
 $origin=ConvertTo-S1Origin $url
 Write-Host ('Console: '+$origin+' | MGMT API v2.1 | GET only') -ForegroundColor Cyan
 Write-Host 'Use a token scoped to the needed accounts/sites and read-only Agents/Threats permissions. The toolkit does not change token permissions.'
 $secure=Read-Host 'API token (masked; retained only for this session)' -AsSecureString
 $session=$null
 try{
  $session=New-S1Session $origin $secure
  try{
   $probe=Invoke-S1Request $session 'agents' @{limit=1}
   if(-not $probe.PSObject.Properties['data'] -or $probe.data -isnot [array]){throw 'Unexpected agents API response; verify the console API version.'}
   $session.Verification='Agents API access verified; permissions define scope'
  }catch{
   if($_.Exception.Message -like 'HTTP 403:*'){$session.Verification='Agents denied (HTTP 403); token authentication/scope not verified here. Threats may have different access.'}
   else{throw}
  }
  return $session
 }catch{if($session){Disconnect-S1Session $session};throw}
 finally{if($secure){$secure.Dispose()}}
}
function Get-S1CachedSnapshot($Session,[string]$Resource,[switch]$Refresh) {
 if(-not $Session.Connected){throw 'Session ended; reconnect.'}
 if($Refresh -or -not $Session.Cache.ContainsKey($Resource)){
  Write-Host ('Loading token-visible '+$Resource+' (up to '+$Session.MaxItems+' records)...') -ForegroundColor Cyan
  $snapshot=Get-S1Collection -Session $Session -Resource $Resource -MaxItems $Session.MaxItems
  if($Session.Connected){$Session.Cache[$Resource]=$snapshot}else{$snapshot.Records=@()}
  return $snapshot
 }
 $Session.Cache[$Resource]
}
function Show-S1Export($Report) {
 $format=(Read-Host 'Export JSON or CSV [JSON]; B: back').Trim().ToUpperInvariant();if($format -eq 'B'){return};if(-not $format){$format='JSON'}
 if($format -notin @('JSON','CSV')){throw 'Choose JSON or CSV.'}
 Write-Host 'JSON contains scope, errors and redacted record details. CSV contains summary rows only. Exports can contain sensitive endpoint/user/threat data.'
 $path=(Read-Host 'Full export filename [Enter: timestamped local reports folder]; B: back').Trim();if($path -eq 'B'){return}
 if(-not $path){
  $root=[Environment]::GetFolderPath('LocalApplicationData');if(-not $root){$root=Join-Path $HOME '.local/share'}
  $directory=Join-Path $root 'Random-Toolkits/s1/reports'
  if($IsWindows){$null=[IO.Directory]::CreateDirectory($directory)}else{$null=[IO.Directory]::CreateDirectory($directory,([IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute))}
  $path=Join-Path $directory ('s1-'+$Report.View+'-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.'+$format.ToLowerInvariant())
 }
 Write-Host ('Saved: '+(Export-S1Report $Report $path $format)) -ForegroundColor Green
}
function Start-S1SnapshotExport($Session,[ValidateSet('Inventory','Threats')][string]$View) {
 $resource=if($View -eq 'Threats'){'threats'}else{'agents'}
 $snapshot=Get-S1CachedSnapshot $Session $resource -Refresh
 if(-not $Session.Connected){return}
 $records=Get-S1ViewRows $snapshot $View
 $report=New-S1ExportReport $snapshot $View $records
 $report|Select-Object Console,View,StartedUtc,FinishedUtc,Complete,HasMore,LoadedApiRecords,DisplayedDiagnosticRows,ReportedTotal,MaxItems,Scope,Errors|Format-List|Out-Host
 if($View -eq 'Threats'){Write-Host 'Active incidents only: unresolved/in_progress, plus unknown statuses for review. This is not a full historical threat export.'}
 Write-Host 'JSON preserves redacted native records and coverage. CSV contains summary rows. Record/page limits may leave this snapshot partial.'
 Show-S1Export $report
 Wait-S1MenuReturn
}
function Start-S1Toolkit {
 $session=$null;$state=@{}
 try{
  while($true){
   $connected=$session -and $session.Connected
   $items=@(
    [pscustomobject]@{Id='BulkExport';Label='Export raw EDR events to JSON (optional query preview)'},
    [pscustomobject]@{Id='ResumeExport';Label='Resume raw EDR export from manifest'},
    [pscustomobject]@{Id='InventoryExport';Label='Export endpoint inventory (JSON / CSV)'},
    [pscustomobject]@{Id='ThreatExport';Label='Export active threat data (JSON / CSV)'})
   $connection=if($connected){$session.Origin+' | '+$session.Verification}else{'Not connected | token held only in memory'}
   $choice=Show-PcMenu -Title 'Exports | READ ONLY' -Items $items -State $state -Commands @{C='Connect';D='Disconnect';L='Inventory/threat record limit';S='Event Search token'} -HeaderLines @($connection,'C: connect/change console | D: disconnect | L: inventory/threat limit | S: Event Search token','No actions/remediation. Back keys stay here; Ctrl+C quits and clears the session.')
   if($choice.Action -eq 'Back'){continue}
   try{
    if($choice.Action -eq 'Command'){
     switch($choice.Command){
      'C'{if($session){Disconnect-S1Session $session};$session=Connect-S1Console}
      'S'{if(-not $connected){throw 'Connect first.'};$null=Set-S1EventCredential $session}
      'D'{if($session){Disconnect-S1Session $session};$session=$null}
      'L'{if(-not $connected){throw 'Connect first.'};$answer=(Read-Host ('Maximum loaded records per resource, 100-50000 ['+$session.MaxItems+']')).Trim();if($answer){$limit=0;if(-not [int]::TryParse($answer,[ref]$limit) -or $limit -lt 100 -or $limit -gt 50000){throw 'Choose 100-50000.'};$session.MaxItems=$limit;$session.Cache.Clear()}}
     };continue
    }
    if($choice.Action -eq 'Select'){
     if($choice.Item.Id -eq 'ResumeExport'){$session=Start-S1ResumeExport $session;continue}
     if(-not $connected){$session=Connect-S1Console}
     if($session -and $session.Connected){switch($choice.Item.Id){'BulkExport'{Start-S1BulkExport $session} 'InventoryExport'{Start-S1SnapshotExport $session Inventory} 'ThreatExport'{Start-S1SnapshotExport $session Threats}}}
    }
   }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
  }
 }catch [OperationCanceledException]{Write-Host 'SentinelOne Toolkit stopped.'}finally{if($session){Disconnect-S1Session $session}}
}
# END S1 MODULES
if(-not $NoMenu){Start-S1Toolkit}
