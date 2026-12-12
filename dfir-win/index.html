# DFIR Toolkit: self-contained Windows PowerShell 5.1+ endpoint.
[CmdletBinding()]
param([switch]$NoMenu)
$script:DfirToolkitVersion='0.1.0'
# BEGIN DFIR RULES
$script:DfirRules=@'
{
  "RuleVersion": "2026.12.12.1",
  "RetrievedUtc": "2026-12-12",
  "Advisories": [
    {
      "Cve": "CVE-2026-142748",
      "Source": "https://cveawg.mitre.org/api/cve/CVE-2026-142748",
      "VendorUrl": "https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-142748",
      "UpdatedUtc": "2026-12-11T20:58:04.835Z",
      "Description": "Improper control of generation of code ('code injection') in .NET Framework allows an unauthorized attacker to execute code over a network."
    },
    {
      "Cve": "CVE-2026-105519",
      "Source": "https://cveawg.mitre.org/api/cve/CVE-2026-105519",
      "VendorUrl": "https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-105519",
      "UpdatedUtc": "2026-12-11T20:51:03.427Z",
      "Description": "Improper resolution of path equivalence in Microsoft Internet Information Services allows an unauthorized attacker to execute code over a network."
    }
  ],
  "IisBuildRules": [
    {
      "Product": "Windows 10 Version 1607",
      "Server": false,
      "Build": 14393,
      "FixedVersion": "10.0.14393.9784"
    },
    {
      "Product": "Windows 10 Version 1809",
      "Server": false,
      "Build": 17763,
      "FixedVersion": "10.0.17763.9625"
    },
    {
      "Product": "Windows 10 Version 21H2",
      "Server": false,
      "Build": 19044,
      "FixedVersion": "10.0.19044.7943"
    },
    {
      "Product": "Windows 10 Version 22H2",
      "Server": false,
      "Build": 19045,
      "FixedVersion": "10.0.19045.7943"
    },
    {
      "Product": "Windows 11 Version 24H2",
      "Server": false,
      "Build": 26100,
      "FixedVersion": "10.0.26100.10251"
    },
    {
      "Product": "Windows 11 Version 25H2",
      "Server": false,
      "Build": 26200,
      "FixedVersion": "10.0.26200.10251"
    },
    {
      "Product": "Windows 11 version 26H1",
      "Server": false,
      "Build": 28000,
      "FixedVersion": "10.0.28000.3782"
    },
    {
      "Product": "Windows 11 Version 26H2",
      "Server": false,
      "Build": 26300,
      "FixedVersion": "10.0.26300.10251"
    },
    {
      "Product": "Windows Server 2016",
      "Server": true,
      "Build": 14393,
      "FixedVersion": "10.0.14393.9784"
    },
    {
      "Product": "Windows Server 2019",
      "Server": true,
      "Build": 17763,
      "FixedVersion": "10.0.17763.9625"
    },
    {
      "Product": "Windows Server 2022",
      "Server": true,
      "Build": 20348,
      "FixedVersion": "10.0.20348.6019"
    },
    {
      "Product": "Windows Server 2025",
      "Server": true,
      "Build": 26100,
      "FixedVersion": "10.0.26100.34034"
    }
  ]
}
'@ | ConvertFrom-Json
# END DFIR RULES
# BEGIN DFIR MENU ENGINE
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
# END DFIR MENU ENGINE
# BEGIN DFIR COLLECTORS
# Read-only collectors and pure analysis helpers. No source scripts are executed.
function Get-DfirIisPatchAssessment {
    param([string]$Version,[int]$ProductType,$Rules,[string]$IisPresence='Unknown')
    if($IisPresence -eq 'Absent'){return [pscustomobject]@{Status='Not detected';Detail='IIS service absent; IIS Express and historical installations are not assessed.'}}
    if($IisPresence -ne 'Present'){return [pscustomobject]@{Status='Unknown';Detail='IIS presence could not be established.'}}
    $parsed=$null
    if($ProductType -notin @(1,2,3) -or -not [version]::TryParse($Version,[ref]$parsed)){return [pscustomobject]@{Status='Unknown';Detail='OS version or product type unavailable.'}}
    $rule=@($Rules.IisBuildRules | Where-Object {$_.Build -eq $parsed.Build -and $_.Server -eq ($ProductType -ne 1)})
    if($rule.Count -ne 1){return [pscustomobject]@{Status='Unknown';Detail='No unique vendor mapping for this OS. Check Microsoft guidance, including IIS Express.'}}
    $fixed=[version]$rule[0].FixedVersion
    $status=if($parsed -lt $fixed){'Below fixed OS build'}else{'At/above fixed OS build'}
    [pscustomobject]@{Status=$status;Detail=('CVE-2026-105519 | {0} | fixed {1}. Build comparison only; verify installed update and reboot state. Does not assess prior compromise.' -f $rule[0].Product,$fixed)}
}
function New-DfirFinding {
    param([string]$Kind,[string]$Reason,[string]$Source,[string]$TimeUtc,[string]$Evidence,[string]$Level='Review')
    [pscustomobject]@{Level=$Level;Kind=$Kind;Reason=$Reason;Source=$Source;TimeUtc=$TimeUtc;Evidence=$Evidence}
}
function New-DfirCoverage {
    param([string]$Source,[string]$Status,[string]$Detail,[int]$Read=0)
    [pscustomobject]@{Source=$Source;Status=$Status;Read=$Read;Detail=$Detail}
}
function Get-DfirRequestReasons {
    param([string]$Uri,[string]$Agent)
    $decoded=$Uri
    # Decode twice to catch simple double encoding; no payload execution.
    for($i=0;$i -lt 2;$i++){try{$decoded=[uri]::UnescapeDataString($decoded)}catch{break}}
    if($Agent -match '(?i)nemesiis'){ 'NemesIIS name in user agent (untrusted client-supplied text)' }
    if($decoded -match '(?i)(\.\.[/\\]|/\.\./|%2e|%2f|%5c)'){ 'Traversal or nested path encoding heuristic' }
    if($decoded -match '(?i)(cmd\.exe|powershell(?:\.exe)?|frombase64string|<script|xp_cmdshell|/bin/(?:sh|bash))'){ 'Command or script text in request heuristic' }
}
function Read-DfirBoundedLine {
    param([hashtable]$State)
    $builder=[Text.StringBuilder]::new()
    while($true){
        if($State.Offset -ge $State.Chunk.Length){
            $read=$State.Reader.Read($State.Buffer,0,$State.Buffer.Length)
            if(-not $read){return [pscustomobject]@{HasLine=($builder.Length -gt 0);Overlong=$false;Text=$builder.ToString().TrimEnd([char]13)}}
            $State.Chunk=[string]::new($State.Buffer,0,$read);$State.Offset=0
        }
        $newline=$State.Chunk.IndexOf([char]10,[int]$State.Offset)
        $end=if($newline -ge 0){$newline}else{$State.Chunk.Length}
        $length=$end-$State.Offset
        if($builder.Length+$length -gt 65536){return [pscustomobject]@{HasLine=$true;Overlong=$true;Text=''}}
        $null=$builder.Append($State.Chunk,[int]$State.Offset,[int]$length);$State.Offset=$end
        if($newline -ge 0){$State.Offset++;return [pscustomobject]@{HasLine=$true;Overlong=$false;Text=$builder.ToString().TrimEnd([char]13)}}
    }
}
function Read-DfirIisLog {
    param([string]$Path,[datetime]$SinceUtc,[datetime]$DeadlineUtc,[int]$MaxLines=250000,[int]$MaxFindings=1000,[long]$MaxBytes=52428800)
    $findings=New-Object 'Collections.Generic.List[object]';$reader=$null;$count=0;$checked=0;$fields=@();$malformed=0;$status='Read';$detail='W3C request metadata only; bodies and unlogged headers are unavailable.'
    try {
        $info=Get-Item -LiteralPath $Path -ErrorAction Stop
        if($info.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse-point log skipped.'}
        if($info.Length -gt $MaxBytes){return [pscustomobject]@{Findings=@();Coverage=(New-DfirCoverage $Path 'Skipped' 'File exceeds 50 MiB; narrow/export the log separately.')}}
        $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $reader=[IO.StreamReader]::new($stream)
        $lineState=@{Reader=$reader;Buffer=(New-Object char[] 8192);Chunk='';Offset=0}
        while($true){
            if([datetime]::UtcNow -ge $DeadlineUtc -or $count -ge $MaxLines -or $findings.Count -ge $MaxFindings){$status='Limited';$detail='Time, line or finding cap reached; remaining content not examined.';break}
            # Bound a single line as well as total lines, including a growing live log.
            $next=Read-DfirBoundedLine $lineState
            if(-not $next.HasLine){break}
            if($next.Overlong){$status='Limited';$detail='Line exceeds 64 KiB; remaining content not examined.';break}
            $line=$next.Text;$count++
            if($line.StartsWith('#Fields:')){$fields=@($line.Substring(8).Trim() -split '\s+');continue}
            if(-not $line -or $line.StartsWith('#')){continue}
            $parts=@($line -split '\s+');$row=@{}
            if(-not $fields.Count -or $parts.Count -ne $fields.Count){$malformed++;continue}
            for($i=0;$i -lt $fields.Count;$i++){$row[$fields[$i]]=$parts[$i]}
            if(-not $row.ContainsKey('date') -or -not $row.ContainsKey('time') -or -not $row.ContainsKey('cs-uri-stem')){$malformed++;continue}
            $time=[datetime]::MinValue
            if(-not [datetime]::TryParseExact(($row['date']+' '+$row['time']),'yyyy-MM-dd HH:mm:ss',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal,[ref]$time)){$malformed++;continue}
            if($time -lt $SinceUtc){continue};$checked++
            $uri=$row['cs-uri-stem']+'?'+$row['cs-uri-query']
            $reasons=@(Get-DfirRequestReasons $uri $row['cs(User-Agent)'])
            if($reasons.Count){
                $evidence='line {0} | IP {1} | {2} {3} | status {4} | UA {5}' -f $count,$row['c-ip'],$row['cs-method'],$uri,$row['sc-status'],$row['cs(User-Agent)']
                $findings.Add((New-DfirFinding 'IIS request' ($reasons -join '; ') $Path $time.ToString('o') $evidence))
            }
        }
        if($malformed -gt 0){if($status -eq 'Read'){$status='Partial'};$detail+=" $malformed malformed/unsupported rows skipped."}
        $detail+=" $checked requests within time window. File may still be receiving writes."
    } catch {$status='Unavailable';$detail=$_.Exception.Message} finally {if($reader){$reader.Dispose()}}
    [pscustomobject]@{Findings=@($findings.ToArray());Coverage=(New-DfirCoverage $Path $status $detail $count)}
}
function Get-DfirEventEvidence {
    param([datetime]$SinceUtc,[int]$MaxEvents=500)
    $findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
    $sources=@(
        @{Log='Security';Ids=@(4688);Type='Process'},
        @{Log='Microsoft-Windows-Sysmon/Operational';Ids=@(1);Type='Process'},
        @{Log='Microsoft-Windows-Windows Defender/Operational';Ids=@(1116,1117);Type='Detection'},
        @{Log='System';Ids=@(7045);Type='New service'},
        @{Log='Microsoft-Windows-TaskScheduler/Operational';Ids=@(106,140);Type='Task change'}
    )
    foreach($source in $sources){
        try {
            $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
            if(-not $log.IsEnabled){$coverage.Add((New-DfirCoverage $source.Log 'Disabled' 'Logging was not enabled.'));continue}
            if($log.RecordCount -eq 0){$coverage.Add((New-DfirCoverage $source.Log 'Empty' 'Log has no retained events.'));continue}
            $oldest=@(Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop)
            $gap=$oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $SinceUtc
            $errors=@()
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$source.Log;Id=$source.Ids;StartTime=$SinceUtc} -MaxEvents $MaxEvents -ErrorAction SilentlyContinue -ErrorVariable errors)
            $unexpected=@($errors | Where-Object {$_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound'})
            if($unexpected.Count){throw $unexpected[0]}
            foreach($event in $events){
                $xml=[xml]$event.ToXml();$data=@{}
                foreach($node in $xml.Event.EventData.Data){if($node.Name){$data[[string]$node.Name]=[string]$node.'#text'}}
                $reason=''
                if($source.Type -eq 'Process'){
                    $parent=if($event.Id -eq 4688){$data['ParentProcessName']}else{$data['ParentImage']}
                    if($parent -match '(?i)(^|[\\/])w3wp\.exe$'){$reason='Child process of IIS worker; review parent/child context (legitimate applications may spawn children).'}
                }else{$reason='Context in selected time window; not a campaign attribution.'}
                if($reason){$findings.Add((New-DfirFinding $source.Type $reason ($source.Log+':'+$event.RecordId) $event.TimeCreated.ToUniversalTime().ToString('o') $event.ToXml()))}
            }
            $status=if($events.Count -ge $MaxEvents -or $gap){'Limited'}elseif(-not $events.Count){'Empty'}else{'Read'}
            $detail="Newest $MaxEvents matching events maximum. Retention gap: $gap. Audit/process command-line settings may omit evidence."
            $coverage.Add((New-DfirCoverage $source.Log $status $detail $events.Count))
        }catch{$coverage.Add((New-DfirCoverage $source.Log 'Unavailable' $_.Exception.Message))}
    }
    [pscustomobject]@{Findings=@($findings.ToArray());Coverage=@($coverage.ToArray())}
}
function Get-DfirHostSnapshot {
    $coverage=New-Object 'Collections.Generic.List[object]';$inventory=[ordered]@{}
    $collectors=[ordered]@{
        OS={Get-CimInstance Win32_OperatingSystem -ErrorAction Stop | Select-Object Caption,Version,BuildNumber,ProductType,LastBootUpTime}
        Updates={Get-HotFix -ErrorAction Stop | Select-Object HotFixID,InstalledOn,Description}
        IisService={Get-Service -Name W3SVC -ErrorAction Stop | Select-Object Name,Status,StartType}
        Processes={Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId,ParentProcessId,Name,ExecutablePath}
        Services={Get-CimInstance Win32_Service -ErrorAction Stop | Select-Object Name,State,StartMode,PathName,StartName}
        ScheduledTasks={Get-ScheduledTask -ErrorAction Stop | Select-Object TaskName,TaskPath,State,@{n='Actions';e={@($_.Actions | Select-Object Execute,Arguments,WorkingDirectory)}}}
        LocalUsers={Get-LocalUser -ErrorAction Stop | Select-Object Name,Enabled,LastLogon,PasswordLastSet,SID}
        Connections={Get-NetTCPConnection -ErrorAction Stop | Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,State,OwningProcess}
        RunKeys={foreach($path in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run')){
            if(Test-Path -LiteralPath $path){$item=Get-ItemProperty -LiteralPath $path -ErrorAction Stop;foreach($p in $item.PSObject.Properties){if($p.Name -notmatch '^PS') {[pscustomobject]@{Path=$path;Name=$p.Name;Value=[string]$p.Value}}}}
        }}
        DotNet={foreach($arch in @('Framework','Framework64')){foreach($runtime in @('v2.0.50727','v4.0.30319')){
            $path=Join-Path $env:windir ('Microsoft.NET\'+$arch+'\'+$runtime+'\System.Web.dll')
            if(Test-Path -LiteralPath $path){$item=Get-Item -LiteralPath $path -ErrorAction Stop;[pscustomobject]@{Path=$path;FileVersion=$item.VersionInfo.FileVersion;ProductVersion=$item.VersionInfo.ProductVersion}}
        }}}
    }
    foreach($name in $collectors.Keys){
        try{$rows=@(& $collectors[$name]);$inventory[$name]=$rows;$coverage.Add((New-DfirCoverage $name 'Read' 'Current host context; not a historical baseline.' $rows.Count))}
        catch{
            $inventory[$name]=@();$status='Unavailable'
            if($name -eq 'IisService' -and $_.FullyQualifiedErrorId -match '^NoServiceFoundForGivenName'){$status='Absent'}
            $coverage.Add((New-DfirCoverage $name $status $_.Exception.Message))
        }
    }
    [pscustomobject]@{Inventory=[pscustomobject]$inventory;Coverage=@($coverage.ToArray())}
}
function Get-DfirIisPaths {
    # Read configuration to discover paths, without retaining XML, credentials or bindings.
    $logs=New-Object 'Collections.Generic.List[string]';$roots=New-Object 'Collections.Generic.List[string]';$coverage=New-Object 'Collections.Generic.List[object]'
    $logs.Add((Join-Path $env:SystemDrive 'inetpub\logs\LogFiles'))
    $config=Join-Path $env:windir 'System32\inetsrv\config\applicationHost.config'
    $reader=$null
    try{
        if((Get-Item -LiteralPath $config -ErrorAction Stop).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Reparse-point config skipped.'}
        $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=10485760
        $reader=[Xml.XmlReader]::Create($config,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader)
        foreach($node in $doc.SelectNodes('/configuration/system.applicationHost/sites/siteDefaults/logFile | /configuration/system.applicationHost/sites/site/logFile')){
            if($node.directory){$logs.Add([Environment]::ExpandEnvironmentVariables([string]$node.directory))}
        }
        foreach($node in $doc.SelectNodes('/configuration/system.applicationHost/sites/site/application/virtualDirectory')){
            if($node.physicalPath){$roots.Add([Environment]::ExpandEnvironmentVariables([string]$node.physicalPath))}
        }
        $coverage.Add((New-DfirCoverage 'IIS path discovery' 'Read' 'Resolved local paths only; web.config and configuration content excluded.'))
    }catch{$coverage.Add((New-DfirCoverage 'IIS path discovery' 'Unavailable' $_.Exception.Message))}finally{if($reader){$reader.Dispose()}}
    [pscustomobject]@{LogRoots=@($logs.ToArray() | Select-Object -Unique);WebRoots=@($roots.ToArray() | Select-Object -Unique);Coverage=@($coverage.ToArray())}
}
function Get-DfirBoundedFiles {
    param([string]$Root,[datetime]$DeadlineUtc,[int]$MaxEntries=20000)
    $files=New-Object 'Collections.Generic.List[object]';$pending=New-Object 'Collections.Generic.Stack[string]';$pending.Push($Root);$count=0;$status='Enumerated';$notes=New-Object 'Collections.Generic.List[string]'
    try{
        if($Root -notmatch '^[A-Za-z]:[\\/]' -or $Root -match '%'){throw 'Only resolved local drive paths are scanned; network paths excluded.'}
        # Avoid traversing an ancestor junction as well as discovered reparse points.
        $ancestor=[IO.DirectoryInfo]::new($Root)
        while($ancestor){if($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Root or ancestor is a reparse point.'};$ancestor=$ancestor.Parent}
        while($pending.Count){
            if([datetime]::UtcNow -ge $DeadlineUtc -or $count -ge $MaxEntries){$status='Limited';$notes.Add('Time or entry cap reached.');break}
            $dir=$pending.Pop()
            try{
                foreach($item in ([IO.DirectoryInfo]::new($dir)).EnumerateFileSystemInfos()){
                    $count++
                    if([datetime]::UtcNow -ge $DeadlineUtc -or $count -gt $MaxEntries){$status='Limited';break}
                    if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){$status='Partial';continue}
                    if($item.Attributes -band [IO.FileAttributes]::Directory){$pending.Push($item.FullName)}else{$files.Add($item)}
                }
            }catch{$status='Partial';$notes.Add($dir+': '+$_.Exception.Message)}
        }
    }catch{$status='Unavailable';$notes.Add($_.Exception.Message)}
    [pscustomobject]@{Files=@($files.ToArray());Coverage=(New-DfirCoverage $Root $status (($notes.ToArray() -join ' ')+' Reparse points excluded; discovery is bounded.') $count)}
}
function Invoke-DfirNemesIis {
    param([datetime]$SinceUtc=([datetime]::UtcNow.AddDays(-7)),[string[]]$AdditionalLogRoots=@())
    $started=[datetime]::UtcNow;$findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
    Write-Host 'Collecting host context...' -ForegroundColor Cyan
    $hostData=Get-DfirHostSnapshot;foreach($c in $hostData.Coverage){$coverage.Add($c)}
    $presence=if(@($hostData.Inventory.IisService).Count){'Present'}elseif(@($hostData.Coverage | Where-Object {$_.Source -eq 'IisService' -and $_.Status -eq 'Absent'}).Count){'Absent'}else{'Unknown'}
    $os=@($hostData.Inventory.OS) | Select-Object -First 1
    # UBR is required for a useful build comparison; Win32_OperatingSystem.Version omits it.
    $version=''
    try{$current=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop;$version='10.0.'+$current.CurrentBuildNumber+'.'+$current.UBR;$coverage.Add((New-DfirCoverage 'OS revision' 'Read' $version))}
    catch{$coverage.Add((New-DfirCoverage 'OS revision' 'Unavailable' $_.Exception.Message))}
    $patch=Get-DfirIisPatchAssessment -Version $version -ProductType $os.ProductType -Rules $script:DfirRules -IisPresence $presence
    $paths=Get-DfirIisPaths;foreach($c in $paths.Coverage){$coverage.Add($c)}
    Write-Host 'Scanning IIS logs (up to 60 seconds / 40 files / 50 MiB each)...' -ForegroundColor Cyan
    $deadline=[datetime]::UtcNow.AddSeconds(60);$logCount=0;$requestCount=0
    foreach($root in @(@($paths.LogRoots)+@($AdditionalLogRoots) | Select-Object -Unique)){
        $discovery=Get-DfirBoundedFiles $root $deadline
        $coverage.Add($discovery.Coverage)
        $logs=@($discovery.Files | Where-Object {$_.Extension -eq '.log' -and $_.LastWriteTimeUtc -ge $SinceUtc} | Sort-Object LastWriteTimeUtc -Descending)
        if(-not $logs.Count){$coverage.Add((New-DfirCoverage ($root+' W3C selection') 'Empty' 'No recent .log files selected; logging may be elsewhere, disabled, rotated or deleted.'))}
        foreach($file in $logs){
            if($logCount -ge 40 -or $requestCount -ge 1000 -or [datetime]::UtcNow -ge $deadline){$coverage.Add((New-DfirCoverage $root 'Limited' 'Log file/time/1,000 request-finding cap reached; remaining logs not read.'));break}
            $logCount++;$scan=Read-DfirIisLog $file.FullName $SinceUtc $deadline -MaxFindings (1000-$requestCount)
            foreach($f in $scan.Findings){$findings.Add($f);$requestCount++};$coverage.Add($scan.Coverage)
        }
    }
    Write-Host 'Reviewing recent web files and selected Windows events...' -ForegroundColor Cyan
    $deadline=[datetime]::UtcNow.AddSeconds(30);$recentCount=0
    foreach($root in $paths.WebRoots){
        $discovery=Get-DfirBoundedFiles $root $deadline;$coverage.Add($discovery.Coverage)
        foreach($file in $discovery.Files){
            if($recentCount -ge 1000){$coverage.Add((New-DfirCoverage 'Recent web files' 'Limited' '1,000 metadata records maximum.'));break}
            if($file.LastWriteTimeUtc -ge $SinceUtc -and $file.Extension -match '^(?i)\.(aspx?|ashx|asmx|config|dll|ps1|exe)$'){
                $recentCount++;$findings.Add((New-DfirFinding 'Recent web file' 'Timestamp-based review only; deployment and timestamps can be legitimate or manipulated.' $file.FullName $file.LastWriteTimeUtc.ToString('o') ('Size: '+$file.Length+' bytes; content not collected.')))
            }
        }
    }
    $events=Get-DfirEventEvidence $SinceUtc;foreach($f in $events.Findings){$findings.Add($f)};foreach($c in $events.Coverage){$coverage.Add($c)}
    [pscustomobject]@{
        SchemaVersion=1;ToolkitVersion=$script:DfirToolkitVersion;RuleVersion=$script:DfirRules.RuleVersion;Module='NemesIIS / IIS and ASP.NET';Computer=$env:COMPUTERNAME
        StartedUtc=$started.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o');SinceUtc=$SinceUtc.ToString('o');IisPresence=$presence
        Patch=[pscustomobject]@{Iis=$patch;DotNet=[pscustomobject]@{Status='Manual verification required';Detail='CVE-2026-142748: System.Web versions and hotfixes inventoried. No validated OS/.NET servicing-branch mapping implemented; consult vendor advisory.'}}
        Interpretation='Review leads, not a clean/compromised verdict or definitive campaign attribution. A fixed OS build does not rule out prior compromise. No matches does not prove absence.'
        Findings=@($findings.ToArray());Coverage=@($coverage.ToArray());Inventory=$hostData.Inventory;Paths=$paths;References=$script:DfirRules.Advisories
        Exclusions=@('Raw logs, request bodies, web.config, registry hives, memory and file contents are not collected.','IIS Express, offline hosts, custom providers, unloaded-user Run keys, deleted data and disabled/missing audit history are not assessed.','Collector activity changes volatile host state; this is live triage, not a forensic disk image.')
    }
}
function Export-DfirBundle {
    param($Report,[string]$Directory)
    # User-selected local destination, a unique directory, no overwrite of existing evidence.
    if($Directory -notmatch '^[A-Za-z]:[\\/]' -and $env:OS -eq 'Windows_NT'){throw 'Choose a local drive destination.'}
    $parent=Get-Item -LiteralPath $Directory -ErrorAction Stop
    if(-not $parent.PSIsContainer){throw 'Destination must be an existing directory.'}
    $ancestor=$parent
    while($ancestor){if($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Destination or ancestor is a reparse point.'};$ancestor=$ancestor.Parent}
    $id='DFIR-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)
    $target=Join-Path $parent.FullName $id;$null=New-Item -ItemType Directory -Path $target -ErrorAction Stop
    $utf8=[Text.UTF8Encoding]::new($false)
    try{
        [IO.File]::WriteAllText((Join-Path $target 'report.json'),($Report | ConvertTo-Json -Depth 30),$utf8)
        [IO.File]::WriteAllText((Join-Path $target 'README.txt'),"Local live-triage report; no raw logs or file contents included.`r`nReview leads are not a compromise verdict. See Coverage, Exclusions and References in report.json.`r`nMay contain personal data, paths, command arguments, addresses and request text. Keep access restricted.`r`nSHA256 integrity hashes are not digital signatures or proof of authenticity.",$utf8)
        $manifest=@(Get-ChildItem -LiteralPath $target -File | Sort-Object Name | ForEach-Object {[pscustomobject]@{File=$_.Name;Bytes=$_.Length;SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}})
        [IO.File]::WriteAllText((Join-Path $target 'manifest.json'),(ConvertTo-Json -InputObject $manifest -Depth 5),$utf8)
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip=$target+'.zip';[IO.Compression.ZipFile]::CreateFromDirectory($target,$zip)
        $hash=(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        [IO.File]::WriteAllText(($zip+'.sha256'),($hash+'  '+[IO.Path]::GetFileName($zip)+"`n"),$utf8)
        return [pscustomobject]@{Directory=$target;Zip=$zip;SHA256=$hash}
    }catch{throw "Export incomplete at $target. Preserve or remove partial output manually. $($_.Exception.Message)"}
}
# END DFIR COLLECTORS
function Get-PcMenuHeading {
    param([string]$Title,[string]$Version=$script:DfirToolkitVersion)
    "WINDOWS DFIR $script:DfirToolkitVersion | $Title | READ-ONLY TRIAGE"
}
function Show-DfirReport {
    param($Report)
    $state=@{}
    while($true){
        $rows=@(for($i=0;$i -lt $Report.Findings.Count;$i++){
            $f=$Report.Findings[$i]
            [pscustomobject]@{Id=[string]$i;Label=($f.TimeUtc+' | '+$f.Kind);Detail=($f.Reason+' | '+$f.Source);Record=$f;SearchText=($f | ConvertTo-Json -Compress)}
        })
        $header=@(
            ('Window (UTC): '+$Report.SinceUtc+' | IIS: '+$Report.IisPresence),
            ('IIS patch: '+$Report.Patch.Iis.Status+' | .NET: '+$Report.Patch.DotNet.Status),
            ('Review leads: '+$rows.Count+' | Rule set: '+$Report.RuleVersion),
            'No matches is not a clean verdict. C: coverage | P: patch/context | E: export local report.'
        )
        $choice=Show-PcMenu -Title 'NemesIIS / IIS and ASP.NET' -Version $script:DfirToolkitVersion -Items $rows -State $state -HeaderLines $header -DetailLines 1 -Filterable -Commands @{C='Coverage';P='Patch and host context';E='Export report bundle'}
        if($choice.Action -eq 'Back'){return}
        if($choice.Action -eq 'Select'){
            Clear-PcMenuScreen
            # Untrusted event/request text must not issue terminal control sequences.
            ($choice.Item.Record | Format-List * | Out-String) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ' | Out-Host
            Wait-PcMenuReturn;continue
        }
        switch($choice.Command){
            'C'{
                Clear-PcMenuScreen
                foreach($c in $Report.Coverage){
                    $color=if($c.Status -in @('Read','Enumerated')){'Gray'}else{'Yellow'}
                    Write-Host (Format-PcMenuText ("[$($c.Status)] $($c.Source) | read $($c.Read) | $($c.Detail)") 220) -ForegroundColor $color
                }
                $Report.Exclusions | ForEach-Object {Write-Host $_ -ForegroundColor Yellow};Wait-PcMenuReturn
            }
            'P'{
                Clear-PcMenuScreen
                Write-Host $Report.Interpretation -ForegroundColor Yellow
                $Report.Patch.Iis | Format-List | Out-Host
                $Report.Patch.DotNet | Format-List | Out-Host
                foreach($a in $Report.References){Write-Host ($a.Cve+' '+$a.VendorUrl) -ForegroundColor Cyan}
                Write-Host 'Current inventory (not a historical baseline):' -ForegroundColor Cyan
                ($Report.Inventory | ConvertTo-Json -Depth 10) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ' | Out-Host
                Wait-PcMenuReturn
            }
            'E'{
                Write-Host 'Export includes host inventory, suspicious request/event text, paths, source coverage and references.' -ForegroundColor Yellow
                Write-Host 'It may contain personal data and command arguments. No raw logs, web.config or file contents. Nothing uploaded.'
                $directory=Read-Host 'Existing local destination directory (B: back)'
                if($directory.Trim() -in @('','B','Q','0')){continue}
                try{$bundle=Export-DfirBundle $Report $directory;Write-Host ('Saved '+$bundle.Zip) -ForegroundColor Green;Write-Host ('SHA256: '+$bundle.SHA256)}catch{Write-Warning $_.Exception.Message}
                Wait-PcMenuReturn
            }
        }
    }
}
function Start-DfirToolkit {
    if($env:OS -ne 'Windows_NT'){Write-Warning 'DFIR Toolkit requires Windows and PowerShell 5.1 or later.';return}
    if($PSVersionTable.PSVersion -lt [version]'5.1'){Write-Warning 'PowerShell 5.1 or later is required.';return}
    if(-not [Environment]::Is64BitProcess -and [Environment]::Is64BitOperatingSystem){Write-Warning 'Use 64-bit PowerShell to avoid registry and filesystem redirection.';return}
    $admin=$false
    try{$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)}catch{}
    $main=@{};$campaign=@{};$last=$null
    try{
        while($true){
            $choice=Read-PcCategoryMenu -Root -Title 'Main menu' -State $main -Description @(
                ('Device: '+$env:COMPUTERNAME+' | Identity: '+$env:USERDOMAIN+'\'+$env:USERNAME+' | Admin: '+$admin),
                'Local live triage. No remediation, installation, uploads or logging changes.',
                'Elevated PowerShell recommended; unavailable sources are reported explicitly.'
            ) -Items @(
                (New-PcMenuItem '1' 'Vulnerability / campaign triage'),
                (New-PcMenuItem '2' 'Host and persistence snapshot'),
                (New-PcMenuItem '3' 'Last NemesIIS report' -DisabledReason $(if(-not $last){'Run a triage first'}else{''}))
            )
            switch($choice){
                '1'{
                    while($true){
                        $selected=Read-PcCategoryMenu -Title 'Vulnerability / campaign triage' -State $campaign -Items @((New-PcMenuItem '1' 'NemesIIS / IIS and ASP.NET (CVE-2026-142748, CVE-2026-105519)'))
                        if($selected -eq 'B'){break}
                        Write-Host 'Reviews local IIS W3C logs, recent web file metadata, process/audit events and current host context.' -ForegroundColor Cyan
                        Write-Host 'Defaults: last 7 days, 40 logs, 50 MiB/log, 500 events/source. Findings are review leads.'
                        $days=Read-Host 'Days to review [7], 1-30 (B: back)'
                        if($days.Trim() -in @('B','Q','0')){continue}
                        if([string]::IsNullOrWhiteSpace($days)){$days='7'}
                        if($days -notmatch '^\d+$' -or [int]$days -lt 1 -or [int]$days -gt 30){Write-Warning 'Choose 1-30 days.';Wait-PcMenuReturn;continue}
                        $extra=Read-Host 'Additional local IIS log directory (Enter: discovered/default paths, B: back)'
                        if($extra.Trim() -in @('B','Q','0')){continue}
                        $roots=@();if(-not [string]::IsNullOrWhiteSpace($extra)){$roots=@($extra)}
                        try{$last=Invoke-DfirNemesIis -SinceUtc ([datetime]::UtcNow.AddDays(-[int]$days)) -AdditionalLogRoots $roots;Show-DfirReport $last}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
                    }
                }
                '2'{
                    Write-Host 'Collecting current host, persistence and connection context...' -ForegroundColor Cyan
                    $snapshot=Get-DfirHostSnapshot
                    ($snapshot | ConvertTo-Json -Depth 10) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ' | Out-Host
                    Write-Host 'Current snapshot only; no baseline or compromise verdict.' -ForegroundColor Yellow
                    Wait-PcMenuReturn
                }
                '3'{if($last){Show-DfirReport $last}}
            }
        }
    }catch [OperationCanceledException]{Write-Host 'DFIR Toolkit stopped.'}
}
if(-not $NoMenu){Start-DfirToolkit}
