#requires -Version 7.4
# SentinelOne Toolkit 0.2.0 - read-only management API diagnostics.
[CmdletBinding()]
param([switch]$NoMenu)
$script:S1ToolkitVersion='0.2.0'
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
    param([int]$WindowHeight,[ValidateRange(0,3)][int]$DetailLines=1,[ValidateRange(1,100)][int]$Maximum=100)
    # Header, filter, page/status lines, controls and selection prompt use about six rows.
    # Keep three additional rows for wrapping and terminal variance without wasting a third of the viewport.
    $reservedRows=9
    return [int][math]::Max(1,[math]::Min($Maximum,[math]::Floor(($WindowHeight-$reservedRows)/[double]($DetailLines+1))))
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
        if($keyboard){
            try{$size=Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize;$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$size=[math]::Max(1,$size-$HeaderLines.Count-$Commands.Count)}catch{}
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
                try{$layoutMatches=([math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1) -eq $width -and ([math]::Max(1,(Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize)-$HeaderLines.Count-$Commands.Count)) -eq $size)}catch{}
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
 param($Value,[string]$Secret='',[int]$Depth=0)
 if($Depth -gt 32){return '[Nested data beyond display limit]'}
 if($null -eq $Value){return $null}
 if($Value -is [string]){if($Secret){return $Value.Replace($Secret,'[REDACTED]')};return $Value}
 if($Value -is [System.Collections.IDictionary]){$properties=@($Value.Keys|ForEach-Object {[pscustomobject]@{Name=[string]$_;Value=$Value[$_]}})}
 elseif($Value -is [pscustomobject]){$properties=@($Value.PSObject.Properties)}
 elseif($Value -is [System.Collections.IEnumerable]){return ,@(foreach($element in $Value){Protect-S1Value -Value $element -Secret $Secret -Depth ($Depth+1)})}
 else{return $Value}
 $copy=[ordered]@{}
 foreach($property in $properties){
  $name=[string]$property.Name
  if($Secret){$name=$name.Replace($Secret,'[REDACTED]')}
  $copy[$name]=if($property.Name -match '(?i)(token|secret|password|passphrase|credential|authorization|license.?key|recovery.?key|private.?key)'){'[REDACTED]'}else{Protect-S1Value -Value $property.Value -Secret $Secret -Depth ($Depth+1)}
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
 [pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:S1ToolkitVersion;Type='SentinelOneReadOnly';View=$View;Console=$Snapshot.Origin;StartedUtc=$Snapshot.StartedUtc;FinishedUtc=$Snapshot.FinishedUtc;Complete=$Snapshot.Complete;HasMore=$Snapshot.HasMore;LoadedApiRecords=@($Snapshot.Records).Count;DisplayedDiagnosticRows=$Rows.Count;UnknownStatusApiRecords=(Get-S1UnknownCount $Snapshot $View);ReportedTotal=$Snapshot.ReportedTotal;Pages=$Snapshot.Pages;MaxItems=$Snapshot.MaxItems;Scope=$Snapshot.Scope;Errors=@($Snapshot.Errors);Results=@($Rows|Select-Object * -ExcludeProperty Raw);Records=@($Rows|ForEach-Object {$_.Raw});Notes=@('Export includes the diagnostic dataset, including rows hidden by the screen text filter.','Secret-like response fields (including license keys) are redacted; API token/session objects are never exported.','Offline/outdated use reported boolean flags, not guessed versions or last-seen thresholds. Retired agents are excluded only from Offline view.','Isolation flag and network status are separate reported signals; management activity is not network isolation or independent enforcement proof.','Active incidents mean unresolved/in_progress workflow status, not proof of currently running malware; unknown statuses are included for review.')}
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
 $safe=$Value
 foreach($token in @($Session.Token,$Session.EventToken)){
  if(-not $token){continue};$pointer=[IntPtr]::Zero;$plain=''
  try{$pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($token);$plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer);$safe=Protect-S1Value -Value $safe -Secret $plain}
  finally{$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
 }
 $safe
}
function New-S1EventPlan {
 param([object[]]$Devices,[DateTimeOffset]$Start,[DateTimeOffset]$End,[ValidateSet('LOG','PQ')][string]$Mode='LOG',[string]$Expression='',[ValidateRange(1,10000)][int]$Limit=1000)
 if($Devices.Count -lt 1 -or $Devices.Count -gt 20){throw 'Select 1-20 endpoints.'}
 if($End -le $Start -or ($End-$Start).TotalDays -gt 7 -or $End -gt [DateTimeOffset]::UtcNow.AddMinutes(1)){throw 'Choose an increasing time window of at most 7 days, ending no later than now.'}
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
 if($Plan.Mode -eq 'LOG'){
  $body['log']=[ordered]@{filter=$Plan.Query;limit=[math]::Min(500,$Plan.Limit);ascending=$false}
  if($Cursor){$body['log']['cursor']=$Cursor;$body['log']['exclusive']=$true}
 }elseif($Plan.Mode -eq 'PQ'){$body['pq']=[ordered]@{query=$Plan.Query;resultType='TABLE';frequency='LOW'}}else{throw 'Unsupported search mode.'}
 $body
}
function New-S1EventUri($Session,[ValidateSet('Launch','Poll','Delete')][string]$Operation,[string]$Id='',[int]$LastStep=0) {
 if(-not $Session.EventToken -or -not $Session.Client){throw 'Configure an Event Search service token first.'}
 if($Operation -eq 'Launch'){if(-not $Session.Connected){throw 'Connect to a console first.'};return [uri]($Session.Origin+'/sdl/v2/api/queries')}
 if(-not $Id -or $Id.Length -gt 4096 -or $Id -notmatch '^[A-Za-z0-9_+=/-]+$' -or -not $Session.EventQueries.ContainsKey($Id)){throw 'Only a query launched and registered by this session can be polled/deleted.'}
 $owned=$Session.EventQueries[$Id]
 if($owned.Origin -ne $Session.Origin -or -not $owned.Tag -or $owned.Tag.Length -gt 8192 -or $owned.Tag -match '[\x00-\x1f\x7f]'){throw 'Owned query origin/routing header unavailable; refusing an unverified request.'}
 $path=$Session.Origin+'/sdl/v2/api/queries/'+[uri]::EscapeDataString($Id)
 if($Operation -eq 'Poll'){if($LastStep -lt 0){throw 'Invalid lastStepSeen.'};$path+='?lastStepSeen='+$LastStep}
 [uri]$path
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
  $response=$Session.Client.SendAsync($request,$cancel.Token).GetAwaiter().GetResult()
  $tag='';$values=$null;if($response.Headers.TryGetValues('X-Dataset-Query-Forward-Tag',[ref]$values)){$tag=@($values)[0]}
  $status=[int]$response.StatusCode;$data=$null;$valid=$true
  if($status -eq 200){try{$raw=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult();$data=Protect-S1EventValue ($raw|ConvertFrom-Json -Depth 64 -ErrorAction Stop) $Session}catch{$valid=$false}}
  [pscustomobject]@{Status=$status;Body=$data;Valid=$valid;Tag=$tag}
 }catch{throw 'Event Search HTTPS request failed (connection/TLS/timeout/response limit/token format). Launch was not automatically retried; server-side query ownership may be unknown.'}
 finally{if($response){$response.Dispose()};if($request){$request.Headers.Authorization=$null;$request.Dispose()};$cancel.Dispose();$plain='';if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)}}
}
function Wait-S1EventPoll {Start-Sleep -Seconds 1}
function Remove-S1OwnedQuery($Session,[string]$Id) {
 $reply=Invoke-S1EventWire $Session Delete -Id $Id
 if($reply.Status -in @(204,404)){$Session.EventQueries.Remove($Id);return $(if($reply.Status -eq 204){'Deleted'}else{'Already absent'})}
 throw ('Query cleanup not confirmed (HTTP '+$reply.Status+'). No arbitrary/endpoint DELETE was attempted.')
}
function Read-S1QueryPage {
 param($Session,$Body,[Diagnostics.Stopwatch]$Watch,[int]$BudgetSeconds)
 $id='';$result=$null;$errorText='';$cleanup='No registered query';$complete=$false
 try{
  $reply=Invoke-S1EventWire $Session Launch -Body $Body
  if($reply.Status -ne 200){throw ('Event Search launch HTTP '+$reply.Status+'. Check service-token permission/scope, rate limit and API access. No launch retry was made.')}
  if(-not $reply.Valid -or -not $reply.Body){throw 'Malformed query launch response; query ownership is unknown.'}
  $result=$reply.Body;$id=[string]$result.id
  if(-not $id -or $id.Length -gt 4096 -or $id -notmatch '^[A-Za-z0-9_+=/-]+$'){throw 'Launch did not return a usable query ID; query ownership is unknown.'}
  $Session.EventQueries[$id]=[pscustomobject]@{Origin=$Session.Origin;Tag=[string]$reply.Tag}
  $null=New-S1EventUri $Session Poll $id 0
  $step=0
  while($true){
   if($result.error){throw ('Query error: '+([string]$result.error.message -replace '[\x00-\x1f\x7f]',' '))}
   if(-not $result.PSObject.Properties['data']){throw 'Query response omitted data; no empty result assumed.'}
   if($null -ne $result.data){if($null -ne $result.stepsTotal -and $null -ne $result.stepsCompleted -and [int]$result.stepsCompleted -lt [int]$result.stepsTotal){throw 'Data arrived with incomplete progress counters; refusing to label it final.'};$complete=$true;break}
   if($Watch.Elapsed.TotalSeconds -ge $BudgetSeconds){throw 'Search time budget reached; completed earlier pages retained.'}
   if($null -ne $result.stepsCompleted){$n=0;if(-not [int]::TryParse([string]$result.stepsCompleted,[ref]$n) -or $n -lt $step){throw 'Invalid/decreasing query progress.'};$step=$n}
   Wait-S1EventPoll
   $reply=Invoke-S1EventWire $Session Poll -Id $id -LastStep $step
   if($reply.Status -ne 200){throw ('Event Search polling HTTP '+$reply.Status+'. Results are incomplete; query may have expired or access/rate limits changed.')}
   if(-not $reply.Valid -or -not $reply.Body -or [string]$reply.Body.id -ne $id){throw 'Malformed/mismatched poll response; no other query will be followed.'}
   $result=$reply.Body
  }
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message}
 finally{
  if($id -and $Session.EventQueries.ContainsKey($id)){
   try{$cleanup=Remove-S1OwnedQuery $Session $id}catch{$cleanup='UNKNOWN';$errorText+=' '+$_.Exception.Message}
  }
 }
 [pscustomobject]@{Complete=$complete;Cleanup=$cleanup;Error=$errorText.Trim();Result=$result}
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
function ConvertTo-S1EventRow($Event) {
 $device=Get-S1EventField $Event 'endpoint.name';if(-not $device){$identity=Get-S1EventField $Event 'agent.uuid';if($identity){$device='UUID: '+$identity}else{$sourceHost=Get-S1EventField $Event 'serverHost';$device=$(if($sourceHost){'serverHost: '+$sourceHost}else{'UNKNOWN'})}}
 [pscustomobject]@{TimeUtc=(ConvertFrom-S1EventTimestamp $Event.timestamp);TimestampNs=[string]$Event.timestamp;Device=[string]$device;AgentUuid=[string](Get-S1EventField $Event 'agent.uuid');Category=[string](Get-S1EventField $Event 'event.category');Process=[string](Get-S1EventField $Event 'src.process.name');CommandLine=[string](Get-S1EventField $Event 'src.process.cmdline');TargetProcess=[string](Get-S1EventField $Event 'tgt.process.name');TargetCommandLine=[string](Get-S1EventField $Event 'tgt.process.cmdline');User=[string](Get-S1EventField $Event 'src.process.user');DNS=[string](Get-S1EventField $Event 'event.dns.request');DestinationIP=[string](Get-S1EventField $Event 'dst.ip.address');Raw=$Event}
}
function Invoke-S1EventSearch {
 param($Session,$Plan,[ValidateRange(1,600)][int]$BudgetSeconds=120)
 $watch=[Diagnostics.Stopwatch]::StartNew();$start=[datetime]::UtcNow.ToString('o');$rows=[Collections.Generic.List[object]]::new();$raw=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$warnings=[Collections.Generic.List[string]]::new();$cursors=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
 $cursor='';$pages=0;$complete=$false;$more=$false;$estimated=$null;$resolved=$null;$cleanups=@();$columnDefs=@();$diagnostics=@()
 if($Session.EventQueries.Count){throw 'An earlier query cleanup is unconfirmed. Disconnect/reconnect or resolve that query before starting another.'}
 while($pages -lt 50 -and $watch.Elapsed.TotalSeconds -lt $BudgetSeconds){
  $page=Read-S1QueryPage $Session (New-S1EventBody $Plan $cursor) $watch $BudgetSeconds;$pages++;$cleanups+=@($page.Cleanup)
  if($page.Error){$errors.Add($page.Error)}
  $result=$page.Result;if($result){$resolved=$result.resolvedTimeRange;$diagnostics+=@($result|Select-Object stepsCompleted,stepsTotal,cpuUsage,resolvedTimeRange,error)}
  if(-not $page.Complete -or -not $result -or $null -eq $result.data){break}
  $data=$result.data
  try{
   if($Plan.Mode -eq 'LOG'){
    if($data.matches -isnot [array]){throw 'LOG response omitted its matches array; raw shape not treated as an empty search.'}
    if($null -eq $estimated){$estimated=$data.estimatedMatchCount}
    # API matches always arrive ascending, even for newest-first pagination. The oldest cursor continues backwards.
    $events=@($data.matches);[array]::Reverse($events)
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
function Read-S1EventPlan($Devices,$Preset=$null) {
 if($Preset){$mode=$Preset.Mode;$expression=$Preset.Expression}else{
 $kind=(Read-Host '1: raw events / S1QL filter [default] | 2: PowerQuery TABLE | B: back').Trim()
 if($kind -match '^(?i:b|q)$'){return $null};if(-not $kind){$kind='1'};if($kind -notin @('1','2')){throw 'Choose 1 or 2.'}
 $mode=if($kind -eq '2'){'PQ'}else{'LOG'}
 Write-Host 'Enter the same filter/query text used in Event Search. Selected device UUIDs and account IDs will be added to the initial filter.'
 if($mode -eq 'PQ'){Write-Warning 'Advanced joins/unions/subqueries can reference other devices in the selected authorized accounts. A final output-row limit is appended.'}
 $expression=Read-Host $(if($mode -eq 'LOG'){'Optional S1QL filter (blank: all events for selected devices)'}else{'PowerQuery (for example: event.category = "dns" | group count() by endpoint.name)'})
 }
 if($Preset -and $null -ne $Preset.Start -and $null -ne $Preset.End){$start=$Preset.Start;$end=$Preset.End}else{
 $window=(Read-Host 'Time range: 1=15m | 2=1h | 3=4h [default] | 4=24h | 5=custom UTC | B back').Trim()
 if($window -match '^(?i:b|q)$'){return $null};if(-not $window){$window='3'}
 $end=[DateTimeOffset]::UtcNow
 if($window -eq '5'){
  $startText=Read-Host 'UTC start, e.g. 2026-01-02T10:00:00Z';$endText=Read-Host 'UTC end (must end with Z)'
  if($startText -notmatch 'Z$' -or $endText -notmatch 'Z$'){throw 'Custom timestamps must explicitly end with Z (UTC).'}
  $start=[DateTimeOffset]::Parse($startText,[Globalization.CultureInfo]::InvariantCulture);$end=[DateTimeOffset]::Parse($endText,[Globalization.CultureInfo]::InvariantCulture)
 }else{$minutes=switch($window){'1'{15} '2'{60} '3'{240} '4'{1440} default{throw 'Choose a listed time range.'}};$start=$end.AddMinutes(-$minutes)}
 }
 $text=(Read-Host 'Maximum result rows, 1-10000 [1000]').Trim();$limit=1000;if($text -and (-not [int]::TryParse($text,[ref]$limit) -or $limit -lt 1 -or $limit -gt 10000)){throw 'Choose 1-10000.'}
 $plan=New-S1EventPlan -Devices $Devices -Start $start -End $end -Mode $mode -Expression $expression -Limit $limit
 if($Preset){$plan|Add-Member -NotePropertyName Preset -NotePropertyValue ($Preset|Select-Object Id,Title,View,Fields,Description,Docs)}
 $plan
}
function Show-S1EventResults($Report) {
 $state=@{}
 while($true){
  $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
   $row=$Report.Results[$i]
   if($Report.Query.Mode -eq 'LOG'){$label=$row.TimeUtc+' | '+$row.Device+' | '+$row.Category;$detail=$row.Process+' | '+$row.CommandLine+$(if($row.TargetProcess){' -> '+$row.TargetProcess+' | '+$row.TargetCommandLine}else{''})+' | DNS '+$row.DNS+' | dst '+$row.DestinationIP}
   else{$label=(@($row.PSObject.Properties|Select-Object -First 3|ForEach-Object {$_.Name+'='+[string]$_.Value}) -join ' | ');$detail='PowerQuery result row (may be aggregated)'}
   [pscustomobject]@{Id=[string]$i;Label=$(if($label){$label}else{'Result '+($i+1)});Detail=$detail;Record=$row;Raw=$Report.Records[$i]}
  })
  $choice=Show-PcMenu -Title 'Event Search results' -Items $items -State $state -Filterable -Commands @{D='Scope/errors';E='Export'} -HeaderLines @(
   ($Report.Console+' | '+$Report.Query.Mode+' | complete within query scope: '+$Report.Complete),('Rows: '+$Report.Results.Count+' | pages: '+$Report.Pages+' | estimated matches: '+$Report.EstimatedMatchCount),
   ($Report.Query.StartUtc+' to '+$Report.Query.EndUtc),('Cleanup: '+($Report.Cleanup -join ', ')+' | errors: '+$Report.Errors.Count+' | warnings: '+$Report.Warnings.Count),'Select: full row/event | D: query/scope/errors | E: JSON/CSV (all loaded rows, including text-filtered-out rows)') -EmptyMessage 'No loaded results; inspect query, permissions, retention and coverage before drawing conclusions.'
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){[pscustomobject]@{Summary=$choice.Item.Record;Raw=$choice.Item.Raw}|ConvertTo-Json -Depth 40|Out-Host;Wait-S1MenuReturn;continue}
  try{if($choice.Command -eq 'E'){Show-S1Export $Report}else{$Report|Select-Object Console,StartedUtc,FinishedUtc,Query,Scope,Complete,HasMore,Pages,EstimatedMatchCount,ResolvedTimeRange,Cleanup,Errors,Warnings,Columns,QueryDiagnostics,Notes|ConvertTo-Json -Depth 20|Out-Host};Wait-S1MenuReturn}catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1EventSearch($Session,$Preset=$null) {
 Write-Host 'Event Search uses SDL Long Running Query, Bearer service-token auth and SDL Query API View permission. Existing inventory permissions do not prove search access.'
 $devices=Select-S1EventDevices $Session;if(-not $devices.Count){return}
 $plan=Read-S1EventPlan $devices $Preset;if(-not $plan){return}
 if(-not $Session.EventToken -and -not (Set-S1EventCredential $Session)){return}
 (Protect-S1EventValue $plan $Session)|ConvertTo-Json -Depth 10|Out-Host
 Write-Host 'POST launches the read query; GET polls; DELETE cleans up only this session query job. No endpoint actions or saved-search changes. Runtime/data-source limits and query costs still apply.'
 if((Read-Host 'Run this query? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 Write-Host 'Searching (120s collection budget, plus an in-flight request/cleanup; Ctrl+C cancels)...' -ForegroundColor Cyan
 $report=Invoke-S1EventSearch $Session $plan
 Show-S1EventResults $report
}
# Generated from s1/queries/catalog.json by tests/Sync-S1.ps1. Do not edit.
function Get-S1QueryCatalog {
 @'
[{"Id":"activity","Title":"Event count by device and category","Category":"Everyday summaries","Filter":"event.category = *","SummaryBy":["endpoint.name","event.category"],"Fields":["endpoint.name","event.time","event.category","event.type"],"Description":"Counts visible telemetry, not a certificate of endpoint coverage. Missing categories may reflect agent policy, retention or ingestion.","Docs":"powerqueries-group-command.html","Parameters":[]},{"Id":"dns","Title":"Most frequent DNS requests","Category":"Everyday summaries","Filter":"event.category = \"dns\" AND event.dns.request = *","SummaryBy":["endpoint.name","event.dns.request"],"Fields":["endpoint.name","event.time","event.category","event.type","event.dns.request","src.process.name"],"Description":"DNS requests observed by the agent, including unresolved requests; not proof of a successful connection.","Docs":"dns.html","Parameters":[]},{"Id":"outbound","Title":"Outbound connections by process and destination","Category":"Everyday summaries","Filter":"event.type = \"IP Connect\" AND event.network.direction = \"OUTGOING\"","SummaryBy":["endpoint.name","src.process.name","dst.ip.address","dst.port.number"],"Fields":["endpoint.name","event.time","event.category","event.type","event.network.direction","event.network.connectionStatus","src.process.name","dst.ip.address","dst.port.number"],"Description":"Recorded outgoing connection attempts; status matters. Does not cover every protocol or prove successful data transfer.","Docs":"network-actions.html","Parameters":[]},{"Id":"failed-logins","Title":"Failed logins by user and device","Category":"Everyday summaries","Filter":"event.category = \"logins\" AND event.login.loginIsSuccessful = false","SummaryBy":["endpoint.name","event.login.userName","event.login.failureReason"],"Fields":["endpoint.name","event.time","event.category","event.type","event.login.userName","event.login.loginIsSuccessful","event.login.failureReason"],"Description":"Only explicit failed login events. Login telemetry and available fields vary by OS and collection policy.","Docs":"logins.html","Parameters":[]},{"Id":"scripts","Title":"PowerShell and script interpreter executions","Category":"Everyday summaries","Filter":"event.type = \"Process Creation\" AND tgt.process.name in:anycase (\"powershell.exe\", \"pwsh.exe\", \"cmd.exe\", \"wscript.exe\", \"cscript.exe\", \"mshta.exe\", \"bash\", \"sh\", \"python\", \"python3\")","SummaryBy":["endpoint.name","tgt.process.name","tgt.process.cmdline"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.name","tgt.process.name","tgt.process.cmdline"],"Description":"New process executions, grouped by the launched interpreter and command line. Legitimate administrative activity also matches.","Docs":"process-event-types.html#process-creation","Parameters":[]},{"Id":"temp-execution","Title":"Executions from temporary/download folders","Category":"Everyday summaries","Filter":"event.type = \"Process Creation\" AND tgt.process.image.path contains (\"\\\\Temp\\\\\", \"\\\\Downloads\\\\\", \"/tmp/\", \"/var/tmp/\")","SummaryBy":["endpoint.name","tgt.process.image.path","tgt.process.cmdline"],"Fields":["endpoint.name","event.time","event.category","event.type","tgt.process.image.path","tgt.process.cmdline"],"Description":"Common path fragments only; renamed/localised/custom folders can be missed. Location alone does not establish maliciousness.","Docs":"process-event-types.html#process-creation","Parameters":[]},{"Id":"services-tasks","Title":"Service and scheduled-task activity candidates","Category":"Everyday summaries","Filter":"event.category = \"scheduled_task\" OR (event.type = \"Process Creation\" AND tgt.process.name in:anycase (\"sc.exe\", \"schtasks.exe\")) OR registry.keyPath contains \"\\\\SYSTEM\\\\CurrentControlSet\\\\Services\\\\\"","SummaryBy":["endpoint.name","event.type","src.process.name"],"Fields":["endpoint.name","event.time","event.category","event.type","task.name","registry.keyPath","src.process.name","tgt.process.name"],"Description":"Task events, service-registry activity and service/task command executions. Not a complete audit of service changes; commands may be read-only and attempted changes may fail.","Docs":"scheduled-tasks-event-types.html#task-register","Parameters":[]},{"Id":"iis-children","Title":"IIS worker process child executions","Category":"Everyday summaries","Filter":"event.type = \"Process Creation\" AND src.process.name = \"w3wp.exe\"","SummaryBy":["endpoint.name","tgt.process.name","tgt.process.cmdline"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.name","tgt.process.name","tgt.process.cmdline"],"Description":"Direct process creations attributed to w3wp.exe. Review all children; neither a match nor an empty result proves compromise or safety.","Docs":"process-event-types.html#process-creation","Parameters":[]},{"Id":"domain","Title":"Domain / DNS investigation","Category":"Investigation templates","Filter":"event.category = \"dns\" AND event.dns.request {{DomainMatch}} {{Domain}}","SummaryBy":["endpoint.name","event.dns.request","src.process.name"],"Fields":["endpoint.name","event.time","event.category","event.type","event.dns.request","src.process.name"],"Description":"DNS telemetry only, not URL/proxy history. Contains mode is a substring search and may also match unrelated names.","Docs":"dns.html","Parameters":[{"Name":"Domain","Kind":"Text","Default":""},{"Name":"Match","Kind":"Enum","Default":"Exact","AllowedValues":["Exact","Contains"]}]},{"Id":"ip","Title":"IP address investigation","Category":"Investigation templates","Filter":"{{IpFilter}}","SummaryBy":["endpoint.name","src.process.name","src.ip.address","dst.ip.address","event.network.direction"],"Fields":["endpoint.name","event.time","event.category","event.type","src.ip.address","dst.ip.address","src.process.name","event.network.direction"],"Description":"Exact recorded IP address match. IPv6 text representation can differ; DNS answers and URLs are not searched.","Docs":"network-actions.html","Parameters":[{"Name":"IP","Kind":"IP","Default":""},{"Name":"Direction","Kind":"Enum","Default":"Both","AllowedValues":["Both","Source","Destination"]}]},{"Id":"hash","Title":"File hash investigation","Category":"Investigation templates","Filter":"{{HashFilter}}","SummaryBy":["endpoint.name","event.type","src.process.name","tgt.file.path"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.image.sha256","tgt.process.image.sha256","tgt.file.sha256"],"Description":"MD5/SHA-1/SHA-256 is selected by validated hexadecimal length. Searches source/target process images and target files; missing hashes are not non-matches proving absence.","Docs":"process-event-types.html#process-creation","Parameters":[{"Name":"Hash","Kind":"Hash","Default":""}]},{"Id":"process","Title":"Process name or path investigation","Category":"Investigation templates","Filter":"src.process.name contains {{Process}} OR src.process.image.path contains {{Process}} OR tgt.process.name contains {{Process}} OR tgt.process.image.path contains {{Process}}","SummaryBy":["endpoint.name","event.type","src.process.name","tgt.process.name"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.name","src.process.image.path","tgt.process.name","tgt.process.image.path","src.process.parent.name"],"Description":"Substring match across source/target names and image paths, including associated telemetry. Raw details retain available ancestry; this is not a reconstructed process tree.","Docs":"process-event-types.html#process-creation","Parameters":[{"Name":"Process","Kind":"Text","Default":""}]},{"Id":"command","Title":"Command-line search","Category":"Investigation templates","Filter":"src.process.cmdline contains {{Text}} OR tgt.process.cmdline contains {{Text}}","SummaryBy":["endpoint.name","event.type","src.process.name","tgt.process.name"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.cmdline","tgt.process.cmdline"],"Description":"Literal substring search in recorded source/target command lines. Encoded content is not decoded and truncated/missing command lines can hide activity.","Docs":"process-event-types.html#process-creation","Parameters":[{"Name":"Text","Kind":"Text","Default":""}]},{"Id":"user","Title":"User activity investigation","Category":"Investigation templates","Filter":"event.login.userName = {{User}} OR event.login.tgt.user.name = {{User}} OR src.process.user = {{User}} OR tgt.process.user = {{User}}","SummaryBy":["endpoint.name","event.type","src.process.user","event.login.userName"],"Fields":["endpoint.name","event.time","event.category","event.type","event.login.userName","event.login.tgt.user.name","src.process.user","tgt.process.user"],"Description":"Exact recorded identity string. DOMAIN\\user, UPN and bare usernames are not automatically treated as the same identity; rerun for alternate forms.","Docs":"logins.html","Parameters":[{"Name":"User","Kind":"Text","Default":""}]},{"Id":"path","Title":"File/path activity investigation","Category":"Investigation templates","Filter":"tgt.file.path contains {{Path}} OR src.process.image.path contains {{Path}} OR tgt.process.image.path contains {{Path}}","SummaryBy":["endpoint.name","event.type","tgt.file.path"],"Fields":["endpoint.name","event.time","event.category","event.type","tgt.file.path","src.process.image.path","tgt.process.image.path"],"Description":"Substring search of file events and process image paths, including creation/modification/execution when collected. Paths in arbitrary command-line arguments are not included.","Docs":"files-event-types.html#file-creation","Parameters":[{"Name":"Path","Kind":"Text","Default":""}]},{"Id":"parent-child","Title":"Parent to child process investigation","Category":"Investigation templates","Filter":"event.type = \"Process Creation\" AND src.process.name = {{Parent}} AND tgt.process.name = {{Child}}","SummaryBy":["endpoint.name","src.process.name","tgt.process.name","tgt.process.cmdline"],"Fields":["endpoint.name","event.time","event.category","event.type","src.process.name","tgt.process.name","tgt.process.cmdline"],"Description":"Exact creator and newly launched executable names, e.g. w3wp.exe and powershell.exe. Not a search for arbitrary distant ancestors.","Docs":"process-event-types.html#process-creation","Parameters":[{"Name":"Parent","Kind":"Text","Default":""},{"Name":"Child","Kind":"Text","Default":""}]},{"Id":"incident","Title":"Activity around an incident","Category":"Investigation templates","Filter":"event.category = *","SummaryBy":["endpoint.name","event.category","event.type"],"Fields":["endpoint.name","event.time","event.category","event.type"],"Description":"Uses the supplied UTC timestamp plus/minus the selected minutes as an anchored window. All visible activity for selected devices; correlate records rather than assuming causation.","Docs":"powerqueries-cheat-sheet.html","Parameters":[{"Name":"IncidentUtc","Kind":"Utc","Default":""},{"Name":"Minutes","Kind":"Minutes","Default":"15"}]}]
'@ | ConvertFrom-Json -Depth 20
}
# Curated read-query templates. Catalog is embedded by Sync-S1; parameter text is
# encoded as a string literal, never evaluated as query syntax or PowerShell.
function ConvertTo-S1QueryLiteral([string]$Value) {
 if([string]::IsNullOrWhiteSpace($Value) -or $Value.Length -gt 4096 -or $Value -match '[\x00-\x1f\x7f]'){throw 'Enter 1-4096 characters without control characters.'}
 ConvertTo-Json -InputObject $Value -Compress
}
function ConvertTo-S1QueryParameter($Parameter,[string]$Value) {
 switch($Parameter.Kind){
  'Enum'{$match=@($Parameter.AllowedValues|Where-Object {$_ -eq $Value});if($match.Count -ne 1){throw ($Parameter.Name+': choose '+($Parameter.AllowedValues -join ', '))};return [string]$match[0]}
  'IP'{$ip=$null;if(-not [Net.IPAddress]::TryParse($Value,[ref]$ip) -or $Value -match '[%/\s]' -or ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $Value -notmatch '^\d{1,3}(\.\d{1,3}){3}$')){throw 'Enter a single IPv4/IPv6 address, without scope or prefix.'};return $ip.ToString()}
  'Hash'{if($Value -notmatch '^(?:[a-fA-F0-9]{32}|[a-fA-F0-9]{40}|[a-fA-F0-9]{64})$'){throw 'Enter an MD5, SHA-1 or SHA-256 hexadecimal hash.'};return $Value.ToLowerInvariant()}
  'Utc'{$time=[DateTimeOffset]::MinValue;if($Value -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,7})?Z$' -or -not [DateTimeOffset]::TryParse($Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$time)){throw 'Use an explicit UTC timestamp such as 2026-01-02T10:00:00Z.'};return $time.ToUniversalTime().ToString('o')}
  'Minutes'{$n=0;if($Value -notmatch '^\d+$' -or -not [int]::TryParse($Value,[ref]$n) -or $n -lt 1 -or $n -gt 1440){throw 'Choose 1-1440 minutes on each side.'};return $n.ToString([Globalization.CultureInfo]::InvariantCulture)}
  default{$null=ConvertTo-S1QueryLiteral $Value;return $Value}
 }
}
function New-S1QueryPreset {
 param($Snippet,[hashtable]$Values=@{},[ValidateSet('Events','Summary')][string]$View='Summary')
 $checked=@{};$replace=@{}
 foreach($parameter in @($Snippet.Parameters)){
  $name=[string]$parameter.Name;$value=if($Values.ContainsKey($name)){[string]$Values[$name]}else{[string]$parameter.Default}
  $checked[$name]=ConvertTo-S1QueryParameter $parameter $value
  $replace[$name]=ConvertTo-S1QueryLiteral $checked[$name]
 }
 if($Snippet.Id -eq 'domain'){$replace.DomainMatch=if($checked.Match -eq 'Exact'){'='}else{'contains'}}
 if($Snippet.Id -eq 'ip'){
  $ip=ConvertTo-S1QueryLiteral $checked.IP
  $replace.IpFilter=switch($checked.Direction){'Source'{"src.ip.address = $ip"} 'Destination'{"dst.ip.address = $ip"} default{"(src.ip.address = $ip OR dst.ip.address = $ip)"}}
 }
 $fields=@($Snippet.Fields)
 if($Snippet.Id -eq 'hash'){
  $algorithm=switch($checked.Hash.Length){32{'md5'} 40{'sha1'} 64{'sha256'}};$hash=ConvertTo-S1QueryLiteral $checked.Hash
  $hashFields=@('src.process.image.'+$algorithm;'tgt.process.image.'+$algorithm;'tgt.file.'+$algorithm)
  $replace.HashFilter='('+(@($hashFields|ForEach-Object {$_+' = '+$hash}) -join ' OR ')+')'
  $fields=@($fields|Where-Object {$_ -notmatch '\.sha256$'})+$hashFields
 }
 # Single-pass replacement prevents a value such as {{Child}} from becoming another parameter.
 $filter=[regex]::Replace([string]$Snippet.Filter,'\{\{([A-Za-z][A-Za-z0-9]*)\}\}',[Text.RegularExpressions.MatchEvaluator]{param($m) $name=$m.Groups[1].Value;if(-not $replace.ContainsKey($name)){throw ('Unknown catalog placeholder '+$name)};[string]$replace[$name]})
 $expression=$filter
 if($View -eq 'Summary'){$expression+=' | group events=count(), firstSeen=min(event.time), lastSeen=max(event.time) by '+($Snippet.SummaryBy -join ', ')+' | sort -events'}
 $preset=[pscustomobject]@{Id=$Snippet.Id;Title=$Snippet.Title;Mode=$(if($View -eq 'Summary'){'PQ'}else{'LOG'});Expression=$expression;View=$View;Fields=$fields;Description=$Snippet.Description;Docs=$Snippet.Docs;Start=$null;End=$null}
 if($Snippet.Id -eq 'incident'){$center=[DateTimeOffset]::Parse($checked.IncidentUtc,[Globalization.CultureInfo]::InvariantCulture);$preset.Start=$center.AddMinutes(-[int]$checked.Minutes);$preset.End=$center.AddMinutes([int]$checked.Minutes);if($preset.End -gt [DateTimeOffset]::UtcNow.AddMinutes(1)){throw 'Incident window ends in the future; choose an earlier incident or a smaller window.'}}
 $preset
}
function Read-S1QueryParameters($Snippet,[hashtable]$Values) {
 $updated=@{};foreach($key in $Values.Keys){$updated[$key]=$Values[$key]}
 foreach($parameter in @($Snippet.Parameters)){
  $name=[string]$parameter.Name;$current=if($updated.ContainsKey($name)){[string]$updated[$name]}else{[string]$parameter.Default}
  while($true){
   $hint=if($parameter.Kind -eq 'Enum'){' | '+($parameter.AllowedValues -join '/') }else{''}
   $answer=Read-Host ($name+' ['+$current+']'+$hint+' (Enter keeps value; B cancels)')
   if($null -eq $answer -or $answer -match '^(?i:b|q)$'){return $null}
   $candidate=if($answer -eq ''){$current}else{$answer}
   try{$updated[$name]=ConvertTo-S1QueryParameter $parameter $candidate;break}catch{Write-Warning $_.Exception.Message}
  }
 }
 $updated
}
function Show-S1QuerySnippet($Snippet,[ref]$SessionRef) {
 $values=@{};$view=if(@($Snippet.Parameters).Count){'Events'}else{'Summary'}
 if(@($Snippet.Parameters).Count){$values=Read-S1QueryParameters $Snippet $values;if($null -eq $values){return}}
 while($true){
  Clear-PcMenuScreen
  Write-Host (Get-PcMenuHeading ('Query library > '+$Snippet.Title)) -ForegroundColor Cyan
  Write-Host $Snippet.Description
  Write-Host ('Documentation: '+$Snippet.Docs+' (supplied Operations Center help)') -ForegroundColor DarkGray
  Write-Host 'A match is evidence to review, not a malicious verdict. Empty results do not prove absence.'
  $preset=$null
  try{$preset=New-S1QueryPreset $Snippet $values $view;Write-Host ('View: '+$view+' | '+$preset.Mode);if($preset.Start){Write-Host ('UTC window: '+$preset.Start.ToString('o')+' to '+$preset.End.ToString('o'))};Write-Host '';Write-Host ('Telemetry fields for this query: '+($preset.Fields -join ', ')) -ForegroundColor DarkGray;Write-Host (Protect-S1EventValue $preset.Expression $SessionRef.Value) -ForegroundColor Cyan}catch{Write-Warning $_.Exception.Message}
  Write-Host ''
  Write-Host 'Query above is unscoped for copying to the console. Run adds selected UUIDs/accounts, fixed UTC range and row cap, then asks for confirmation.'
  $choice=Read-Host 'C: copy | P: edit parameters | V: Events/Summary | R: run with Event Search | B: back'
  if($null -eq $choice -or $choice -match '^(?i:b|q|0)$' -or $choice -in @([string][char]27,[string][char]8)){return}
  try{
   switch($choice.Trim().ToUpperInvariant()){
    'P'{if(@($Snippet.Parameters).Count){$edited=Read-S1QueryParameters $Snippet $values;if($null -ne $edited){$values=$edited}}else{Write-Host 'This query needs no additional parameters.';Wait-S1MenuReturn}}
    'V'{$view=if($view -eq 'Events'){'Summary'}else{'Events'}}
    'C'{if(-not $preset){throw 'Correct the parameters before copying.'};$copy=Protect-S1EventValue $preset.Expression $SessionRef.Value;Set-Clipboard -Value $copy;Write-Host 'Unscoped query copied; select accounts/devices and time in the console.';Wait-S1MenuReturn}
    'R'{if(-not $preset){throw 'Correct the parameters before running.'};if(-not $SessionRef.Value -or -not $SessionRef.Value.Connected){$SessionRef.Value=Connect-S1Console};if($SessionRef.Value -and $SessionRef.Value.Connected){Start-S1EventSearch -Session $SessionRef.Value -Preset $preset}}
    default{Write-Warning 'Choose C, P, V, R or B.';Wait-S1MenuReturn}
   }
  }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1QueryLibrary([ref]$SessionRef) {
 $state=@{};$catalog=@(Get-S1QueryCatalog)
 while($true){
  $categories=@($catalog.Category|Select-Object -Unique)
  $items=@(foreach($category in $categories){[pscustomobject]@{Id=$category;Label=$category;Detail=('Queries: '+@($catalog|Where-Object Category -eq $category).Count)}})
  $choice=Show-PcMenu -Title 'Query library' -Items $items -State $state -HeaderLines @('Browse/copy offline. Run uses the same scoped, confirmed Event Search workflow.','Everyday summaries need no query parameters; investigation templates prompt for validated values.')
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -ne 'Select'){continue}
  $category=$choice.Item.Id;$categoryState=@{}
  while($true){
   $entries=@(foreach($snippet in @($catalog|Where-Object Category -eq $category)){[pscustomobject]@{Id=$snippet.Id;Label=$snippet.Title;Detail=$snippet.Description;Record=$snippet}})
   $picked=Show-PcMenu -Title ('Query library > '+$category) -Items $entries -State $categoryState -Filterable -HeaderLines @('Select: preview/copy/edit/run | Events and Summary views available for every query.')
   if($picked.Action -eq 'Back'){break}
   if($picked.Action -eq 'Select'){Show-S1QuerySnippet $picked.Item.Record $SessionRef}
  }
 }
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
function Show-S1Diagnostic($Session,[ValidateSet('Inventory','Offline','Threats','Health','Isolation')][string]$View) {
 $resource=if($View -eq 'Threats'){'threats'}else{'agents'};$snapshot=Get-S1CachedSnapshot $Session $resource;$state=@{}
 while($true){
  $records=Get-S1ViewRows $snapshot $View
  $rows=@(for($i=0;$i -lt $records.Count;$i++){
   $row=$records[$i]
   if($View -eq 'Threats'){$label=$row.Computer+' | '+$row.Threat;$detail=$row.IncidentStatus+' | mitigation '+$row.MitigationStatus+' | '+$row.Classification+' | '+$row.Id}
   else{
    $label=$row.Computer+' | '+$row.Site+' | '+$row.AgentVersion
    $detail=switch($View){'Isolation'{'Quarantine: '+$row.Isolation+' | networkStatus: '+$row.NetworkStatus+' | active: '+$row.ManagementActive} 'Health'{'Active: '+$row.ManagementActive+' | infected: '+$row.Infected+' | threats: '+$row.ActiveThreats+' | state: '+$row.OperationalState+' | actions: '+$row.ActionsNeeded} default{'Active: '+$row.ManagementActive+' | up to date: '+$row.UpToDate+' | last active: '+$row.LastActive+' | retired: '+$row.RetirementStatus}}
   }
   [pscustomobject]@{Id=[string]$i;Label=$label;Detail=$detail;Record=$row}
  })
  $coverage=if($snapshot.Complete){'API cursor exhausted (token-visible scope)'}else{'PARTIAL / UNKNOWN coverage; inspect D'}
  $unknown=Get-S1UnknownCount $snapshot $View
  $choice=Show-PcMenu -Title $View -Items $rows -State $state -Filterable -Commands @{R='Refresh';E='Export';D='Coverage'} -HeaderLines @(
   ($Session.Origin+' | '+$coverage),('API records: '+@($snapshot.Records).Count+' | view rows: '+$rows.Count+' | reported total: '+$snapshot.ReportedTotal+' | unknown fields/status rows: '+$unknown),
   ('Collected UTC: '+$snapshot.FinishedUtc+' | '+@($snapshot.Errors).Count+' coverage/error messages'),
   'R: refresh | D: scope/errors | E: export diagnostic dataset (including text-filtered-out rows).',
   'Reported flags only. Empty/partial results do not prove no threats, offline agents or isolation.') -EmptyMessage 'No matching loaded records. Check coverage, permissions and unknown fields.'
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 40|Out-Host;Wait-S1MenuReturn;continue}
  try{
   switch($choice.Command){
    'R'{$snapshot=Get-S1CachedSnapshot $Session $resource -Refresh;if(-not $Session.Connected){return}}
    'E'{Show-S1Export (New-S1ExportReport $snapshot $View $records);Wait-S1MenuReturn}
    'D'{$report=New-S1ExportReport $snapshot $View $records;$report|Select-Object Console,View,StartedUtc,FinishedUtc,Complete,HasMore,LoadedApiRecords,DisplayedDiagnosticRows,UnknownStatusApiRecords,ReportedTotal,Pages,MaxItems,Scope,Errors,Notes|ConvertTo-Json -Depth 10|Out-Host;Wait-S1MenuReturn}
   }
  }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
 }
}
function Start-S1Toolkit {
 $session=$null;$state=@{}
 try{
  while($true){
   $connected=$session -and $session.Connected
   $items=@(
    [pscustomobject]@{Id='Inventory';Label='Endpoint inventory'},[pscustomobject]@{Id='Offline';Label='Offline and outdated agents'},[pscustomobject]@{Id='Threats';Label='Active threat incidents and details'},[pscustomobject]@{Id='Health';Label='Agent health signals'},[pscustomobject]@{Id='Isolation';Label='Network isolation status'},[pscustomobject]@{Id='EventSearch';Label='Event Search across devices'},[pscustomobject]@{Id='QueryLibrary';Label='Query library (summaries and investigation templates)'})
   $connection=if($connected){$session.Origin+' | '+$session.Verification}else{'Not connected | token held only in memory'}
   $choice=Show-PcMenu -Title 'Main menu | READ ONLY' -Items $items -State $state -Commands @{C='Connect';D='Disconnect';L='Record limit';S='Event Search token'} -HeaderLines @($connection,'C: connect/change console | D: disconnect | L: record limit | S: Event Search token','No actions/remediation. Back keys stay here; Ctrl+C quits and clears the session.')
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
     if($choice.Item.Id -eq 'QueryLibrary'){Start-S1QueryLibrary ([ref]$session);continue}
     if(-not $connected){$session=Connect-S1Console}
     if($session -and $session.Connected){if($choice.Item.Id -eq 'EventSearch'){Start-S1EventSearch $session}else{Show-S1Diagnostic $session $choice.Item.Id}}
    }
   }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
  }
 }catch [OperationCanceledException]{Write-Host 'SentinelOne Toolkit stopped.'}finally{if($session){Disconnect-S1Session $session}}
}
# END S1 MODULES
if(-not $NoMenu){Start-S1Toolkit}
