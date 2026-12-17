#requires -Version 7.4
# SentinelOne Toolkit 0.1.0 - read-only management API diagnostics.
[CmdletBinding()]
param([switch]$NoMenu)
$script:S1ToolkitVersion='0.1.0'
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
 [pscustomobject]@{Origin=$origin;Token=$Token.Copy();Client=$client;Connected=$true;Verification='Not yet verified';MaxItems=10000;Cache=@{}}
}
function Disconnect-S1Session($Session) {
 if(-not $Session){return}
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
  $rows=@(foreach($row in $Report.Results){$copy=[ordered]@{};foreach($p in $row.PSObject.Properties){$value=[string]$p.Value;if($value -match '^\s*[=+@-]' -or $value -match '^[\t\r\n]'){$value="'"+$value};$copy[$p.Name]=$value};$copy['Console']=$Report.Console;$copy['CollectedUtc']=$Report.FinishedUtc;$copy['CollectionComplete']=$Report.Complete;[pscustomobject]$copy})
  $content=($rows|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
 }
 $options=[IO.FileStreamOptions]::new();$options.Mode=[IO.FileMode]::CreateNew;$options.Access=[IO.FileAccess]::Write
 if(-not $IsWindows){$options.UnixCreateMode=[IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite}
 $file=[IO.FileStream]::new($full,$options)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes($content);$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
 $full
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
    [pscustomobject]@{Id='Inventory';Label='Endpoint inventory'},[pscustomobject]@{Id='Offline';Label='Offline and outdated agents'},[pscustomobject]@{Id='Threats';Label='Active threat incidents and details'},[pscustomobject]@{Id='Health';Label='Agent health signals'},[pscustomobject]@{Id='Isolation';Label='Network isolation status'})
   $connection=if($connected){$session.Origin+' | '+$session.Verification}else{'Not connected | token held only in memory'}
   $choice=Show-PcMenu -Title 'Main menu | READ ONLY' -Items $items -State $state -Commands @{C='Connect';D='Disconnect';L='Record limit'} -HeaderLines @($connection,'C: connect/change console | D: disconnect/clear cache | L: loaded record limit','No actions/remediation. Back keys stay here; Ctrl+C quits and clears the session.')
   if($choice.Action -eq 'Back'){continue}
   try{
    if($choice.Action -eq 'Command'){
     switch($choice.Command){
      'C'{if($session){Disconnect-S1Session $session};$session=Connect-S1Console}
      'D'{if($session){Disconnect-S1Session $session};$session=$null}
      'L'{if(-not $connected){throw 'Connect first.'};$answer=(Read-Host ('Maximum loaded records per resource, 100-50000 ['+$session.MaxItems+']')).Trim();if($answer){$limit=0;if(-not [int]::TryParse($answer,[ref]$limit) -or $limit -lt 100 -or $limit -gt 50000){throw 'Choose 100-50000.'};$session.MaxItems=$limit;$session.Cache.Clear()}}
     };continue
    }
    if($choice.Action -eq 'Select'){
     if(-not $connected){$session=Connect-S1Console}
     if($session -and $session.Connected){Show-S1Diagnostic $session $choice.Item.Id}
    }
   }catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-S1MenuReturn}
  }
 }catch [OperationCanceledException]{Write-Host 'SentinelOne Toolkit stopped.'}finally{if($session){Disconnect-S1Session $session}}
}
# END S1 MODULES
if(-not $NoMenu){Start-S1Toolkit}
