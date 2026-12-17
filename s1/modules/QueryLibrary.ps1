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
