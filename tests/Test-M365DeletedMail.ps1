$ErrorActionPreference='Stop'
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Host "PASS: $Message"}
$tokens=$null;$errors=$null
$path=Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1'
$ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
Assert (-not $errors.Count) 'M365 toolkit parses with isolated mail-session switch'
foreach($name in @('Get-DeletedMailSnapshot','Export-DeletedMailEml','Connect-DeletedMail')){
 $node=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($node.Extent.Text))
}
$script:Mode='normal';$script:Calls=0
function Get-GraphRaw($uri){
 $script:Calls++
 Assert ($uri.StartsWith('https://graph.microsoft.com/v1.0/users/user%40example.test/mailFolders/deleteditems/messages')) 'Folder requests stay in the selected mailbox'
 if($script:Calls -eq 1){
  $next='https://graph.microsoft.com/v1.0/users/user%40example.test/mailFolders/deleteditems/messages?$skiptoken=next'
  if($script:Mode -eq 'hostile'){$next='https://outside.invalid/steal'}
  return (@{value=@(@{id='one';subject='First'});'@odata.nextLink'=$next}|ConvertTo-Json -Depth 10)
 }
 if($script:Mode -eq 'denied'){throw '403 access denied'}
 return (@{value=@(@{id='one';subject='Duplicate'},@{id='two';subject='Second'})}|ConvertTo-Json -Depth 10)
}
$s=Get-DeletedMailSnapshot -Mailbox 'user@example.test' -Folder deleteditems
Assert ($s.Complete -and $s.Items.Count -eq 2) 'Pagination deduplicates messages and reports complete only on success'
$script:Calls=0;$script:Mode='denied';$s=Get-DeletedMailSnapshot -Mailbox 'user@example.test' -Folder deleteditems
Assert (-not $s.Complete -and $s.Items.Count -eq 1 -and $s.Error -match '403') 'Partial access failure preserves loaded evidence and marks it incomplete'
$script:Calls=0;$script:Mode='hostile';$s=Get-DeletedMailSnapshot -Mailbox 'user@example.test' -Folder deleteditems
Assert (-not $s.Complete -and $script:Calls -eq 1 -and $s.Error -match 'pagination URL') 'Untrusted pagination URL is rejected before a request'
$script:Calls=0;$script:Mode='normal';$s=Get-DeletedMailSnapshot -Mailbox 'user@example.test' -Folder deleteditems -Limit 1
Assert ($s.Truncated -and -not $s.Complete -and $s.Items.Count -eq 1) 'Loaded-result limit is explicit'
$script:Mime=[byte[]](0,1,13,10,128,255,42)
function Invoke-MgGraphRequest {
 [CmdletBinding()]param($Method,$Uri,$OutputType)
 Assert ($Method -eq 'GET' -and $Uri.EndsWith('/messages/id%2Fspecial/$value')) 'MIME export uses GET and encodes message IDs'
 $response=[Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]::OK)
 $response.Content=[Net.Http.ByteArrayContent]::new($script:Mime)
 return $response
}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('deleted-mail-test-'+[guid]::NewGuid().ToString('N'))
try{
 $r=Export-DeletedMailEml -Mailbox 'user@example.test' -Folder deleteditems -Message ([pscustomobject]@{id='id/special';subject='../../unsafe'}) -Directory $temp
 Assert ([Convert]::ToBase64String([IO.File]::ReadAllBytes($r.Eml)) -eq [Convert]::ToBase64String($script:Mime)) 'Export preserves returned MIME bytes without text conversion'
 $m=Get-Content $r.Manifest -Raw|ConvertFrom-Json
 Assert ($m.Mailbox -eq 'user@example.test' -and $m.Folder -eq 'deleteditems' -and $m.SHA256 -eq (Get-FileHash $r.Eml).Hash.ToLowerInvariant()) 'Sidecar records mailbox, folder and matching SHA-256'
 $second=Export-DeletedMailEml -Mailbox 'user@example.test' -Folder deleteditems -Message ([pscustomobject]@{id='id/special'}) -Directory $temp
 Assert ($second.Eml -ne $r.Eml -and (Test-Path $r.Eml)) 'Repeated exports create unique files and preserve existing evidence'
 $script:Mime=[byte[]]@();$failed=$false;try{Export-DeletedMailEml -Mailbox 'user@example.test' -Folder deleteditems -Message ([pscustomobject]@{id='id/special'}) -Directory $temp}catch{$failed=$true}
 Assert ($failed -and @(Get-ChildItem $temp).Count -eq 4) 'Empty MIME export fails without creating a misleading file'
}finally{Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue}
function Need($module){}
function Get-MgContext { [pscustomobject]@{Account='prior@example.test'} }
$script:Disconnected=$false;$script:MailScope=$false
function Disconnect-MgGraph {[CmdletBinding()]param();$script:Disconnected=$true}
function Graph-Connect {param([switch]$MailOnly);$script:MailScope=$MailOnly}
Connect-DeletedMail
Assert ($script:Disconnected -and $script:MailScope) 'Affected-account reconnection requests only mail scopes in its isolated process'
$source=Get-Content $path -Raw
Assert ($source.Contains('-File $script:ToolkitPath -DeletedMailSession') -and $source.Contains("if(`$DeletedMailSession){try{Connect-DeletedMail;Show-DeletedMail}")) 'Mail workflow runs in a separate process instead of replacing admin connections'
