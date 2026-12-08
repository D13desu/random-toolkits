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
