$ErrorActionPreference='Stop'
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Host "PASS: $Message"}
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1'),[ref]$tokens,[ref]$errors)
Assert (-not $errors.Count) 'Toolkit parses with Changes session'
foreach($name in @('Invoke-M365ConfirmedChange','Restore-M365DeletedItem','Revoke-M365Sessions','Disable-M365ForwardingRule','Connect-M365ChangeGraph','Get-M365RuleWriteBlockReason','Start-M365Changes')){
 $node=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($node.Extent.Text))
}
function Write-Field {} function Raw-Record {} function Read-Host {param($Prompt);return $global:ChangeTest.Confirmation}
$context=[pscustomobject]@{TenantId='tenant';Account='actor@example.test'}
$script:OutDir=Join-Path ([IO.Path]::GetTempPath()) ('m365-change-test-'+[guid]::NewGuid().ToString('N'))
$global:ChangeTest=@{Confirmation='';Writes=0;Reads=0;Stale=$false;Fail=$false;Moved=$false;Revoked=$false;Disabled=$false}
$read={$global:ChangeTest.Reads++;[pscustomobject]@{Enabled= -not ($global:ChangeTest.Stale -and $global:ChangeTest.Reads -gt 1)}}
$apply={$global:ChangeTest.Writes++;if($global:ChangeTest.Fail){throw 'Ambiguous service timeout'};return $true}
$verify={param($response)[pscustomobject]@{Verified=($response -eq $true)}}
try{
 $r=Invoke-M365ConfirmedChange 'Test' 'target' $context 'Plan' $read $apply $verify
 Assert ($r.Status -eq 'Cancelled' -and $global:ChangeTest.Writes -eq 0 -and -not (Test-Path $script:OutDir)) 'No typed confirmation means no write and no audit directory'
 $global:ChangeTest.Confirmation='CHANGE target';$global:ChangeTest.Reads=0;$global:ChangeTest.Stale=$true
 $failed=$false;try{Invoke-M365ConfirmedChange 'Test' 'target' $context 'Plan' $read $apply $verify}catch{$failed=$true}
 Assert ($failed -and $global:ChangeTest.Writes -eq 0) 'Concurrent state change blocks the mutation'
 $global:ChangeTest.Stale=$false
 $r=Invoke-M365ConfirmedChange 'Test' 'target' $context 'Plan' $read $apply $verify
 $audit=Get-Content $r.Audit -Raw|ConvertFrom-Json
 Assert ($r.Status -eq 'Verified' -and $audit.Before.Enabled -and $audit.Context.TenantId -eq 'tenant' -and $audit.CompletedUtc) 'Confirmed mutation is verified and records actor, tenant, before and after'
 $blocked=Join-Path ([IO.Path]::GetTempPath()) ('audit-block-'+[guid]::NewGuid().ToString('N'))
 [IO.File]::WriteAllText($blocked,'file blocks audit directory')
 $normalOut=$script:OutDir;$writes=$global:ChangeTest.Writes
 try{
  $script:OutDir=$blocked;$failed=$false
  try{Invoke-M365ConfirmedChange 'Test' 'target' $context 'Plan' $read $apply $verify}catch{$failed=$true}
  Assert ($failed -and $global:ChangeTest.Writes -eq $writes) 'Unwritable audit destination blocks the service mutation'
 }finally{$script:OutDir=$normalOut;Remove-Item $blocked -Force}
 $global:ChangeTest.Fail=$true
 $r=Invoke-M365ConfirmedChange 'Test' 'target' $context 'Plan' $read $apply $verify
 Assert ($r.Status -eq 'OutcomeUncertain' -and (Get-Content $r.Audit -Raw) -match 'Ambiguous service timeout') 'Mutation failure records uncertain outcome rather than claiming success'
 $global:ChangeTest.Fail=$false
 function Ask-UPN {'user@example.test'}
 function Show-M365RecordMenu {param($Items,$Title,$Label);[pscustomobject]@{Action='Select';Item=$Items[0]}}
 function Get-DeletedMailSnapshot {[pscustomobject]@{Complete=$true;Items=@([pscustomobject]@{id='message';subject='Test'})}}
 function Get-GraphRaw($uri){
  if($uri -match '/me\?'){return '{"id":"user-id","userPrincipalName":"user@example.test"}'}
  if($uri -match '/mailFolders/deleteditems'){return '{"id":"deleted"}'}
  if($uri -match '/mailFolders/inbox'){return '{"id":"inbox"}'}
  if($uri -match '/users/'){
   $time=if($global:ChangeTest.Revoked){'2026-12-08T10:00:00Z'}else{'2026-12-01T10:00:00Z'}
   return (@{id='user-id';userPrincipalName='user@example.test';signInSessionsValidFromDateTime=$time}|ConvertTo-Json)
  }
  $folder=if($global:ChangeTest.Moved){'inbox'}else{'deleted'}
  return (@{id='message';parentFolderId=$folder;subject='Test';changeKey='one'}|ConvertTo-Json)
 }
 function Invoke-MgGraphRequest {
  [CmdletBinding()]param($Method,$Uri,$Body,$ContentType)
  Assert ($Method -eq 'POST') 'Mutation requests use POST'
  if($Uri.EndsWith('/move')){Assert ($Body -eq '{"destinationId":"inbox"}' -and $Uri -match '/me/messages/') 'Restore targets one signed-in-user message and Inbox only';$global:ChangeTest.Moved=$true;return @{id='new-message'}}
  Assert ($Uri.EndsWith('/revokeSignInSessions')) 'Only the session revocation action is called'
  $global:ChangeTest.Revoked=$true;return @{value=$true}
 }
 $global:ChangeTest.Confirmation='CHANGE user@example.test / message'
 Restore-M365DeletedItem $context
 Assert $global:ChangeTest.Moved 'Deleted Items restore executes and verifies Inbox destination'
 $failed=$false;try{Restore-M365DeletedItem $context}catch{$failed=$true}
 Assert $failed 'A message no longer in Deleted Items cannot be moved again'
 $global:ChangeTest.Confirmation='CHANGE user@example.test'
 Revoke-M365Sessions $context
 Assert $global:ChangeTest.Revoked 'Session revocation acknowledgement and timestamp are checked'
 function Get-Mailbox {[CmdletBinding()]param($Identity);[pscustomobject]@{PrimarySmtpAddress='user@example.test'}}
 function Get-InboxRule {
  [CmdletBinding()]param($Mailbox,$Identity,[switch]$IncludeHidden)
  [pscustomobject]@{Identity='rule';Name='Forward';Enabled=(-not $global:ChangeTest.Disabled);ForwardTo=@('external@example.test');RedirectTo=@();ForwardAsAttachmentTo=@();Description='Forward selected mail'}
 }
 function Disable-InboxRule {[CmdletBinding(SupportsShouldProcess)]param($Mailbox,$Identity);Assert ($Mailbox -eq 'user@example.test' -and $Identity -eq 'rule') 'Only selected forwarding rule is disabled';$global:ChangeTest.Disabled=$true}
 $global:ChangeTest.Confirmation='CHANGE user@example.test / rule'
 $blocked=$false
 try{Disable-M365ForwardingRule $context}catch{$blocked=$_.Exception.Message -match 'unrelated client-side Outlook rules'}
 Assert ($blocked -and -not $global:ChangeTest.Disabled) 'Forwarding rule writes are blocked even when invoked directly'
 $disable=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Disable-M365ForwardingRule'},$true)
 Assert ($disable.Extent.Text.Contains('-Confirm:$true') -and -not $disable.Extent.Text.Contains('-Confirm:$false')) 'Retained implementation explicitly preserves native Exchange confirmation'
 $start=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Start-M365Changes'},$true)
 Assert (-not $start.Extent.Text.Contains('EXO-Connect') -and $start.Extent.Text.Contains('UNAVAILABLE')) 'Menu and direct forwarding sessions cannot start an Exchange connection'
 function Head {} function Write-Menu {} function Wait-Key {} function Read-M365MenuChoice {'2'}
 function Get-Process {throw 'Blocked menu must not spawn a write session'}
 $ChangeSession=''
 Start-M365Changes
 Assert (-not $global:ChangeTest.Disabled) 'Selecting unavailable menu action returns without launching a write session'
 $ChangeSession='Forwarding'
 Start-M365Changes
 Assert (-not $global:ChangeTest.Disabled) 'Direct forwarding session stays blocked before Exchange authentication'
 $ChangeSession=''
 function Need($module){}
 function Get-MgContext {[pscustomobject]@{Account='actor@example.test';TenantId='tenant'}}
 function Disconnect-MgGraph {[CmdletBinding()]param()}
 function Connect-MgGraph {[CmdletBinding()]param($Scopes,$ContextScope,[switch]$NoWelcome,[switch]$UseDeviceCode);$global:ChangeTest.Scopes=@($Scopes);Assert ($ContextScope -eq 'Process') 'Write authentication stays process scoped'}
 $global:ChangeTest.Confirmation='2'
 $null=Connect-M365ChangeGraph MailRestore
 Assert (($global:ChangeTest.Scopes -join ',') -eq 'Mail.ReadWrite') 'Restore requests only delegated mailbox write scope'
 $null=Connect-M365ChangeGraph Sessions
 Assert (($global:ChangeTest.Scopes -join ',') -eq 'User.Read.All,User.RevokeSessions.All') 'Revocation requests its specific write scope without mailbox write access'

}finally{Remove-Item $script:OutDir -Recurse -Force -ErrorAction SilentlyContinue;Remove-Variable ChangeTest -Scope Global -ErrorAction SilentlyContinue}
