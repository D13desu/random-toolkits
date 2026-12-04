$ErrorActionPreference='Stop'
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Output "PASS: $Message"}
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1'),[ref]$tokens,[ref]$errors)
Assert (-not $errors.Count) 'M365 toolkit parses'
foreach($name in @('Resolve-TenantForwardingTarget','Get-TenantForwardingReport','Convert-TenantForwardingCsv')){
 $node=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
 . ([scriptblock]::Create($node.Extent.Text))
}
function EXO-Ready {}
$script:RecipientCalls=0;$script:RuleQueries=0;$script:EnumerationFails=$false;$script:RulesFail=$true
function Get-Mailbox {
 [CmdletBinding()]param($ResultSize)
 if($ResultSize -ne 'Unlimited'){throw 'Enumeration must request all visible mailboxes'}
 [pscustomobject]@{Identity='user1';PrimarySmtpAddress='user1@example.test';DisplayName='User One';RecipientTypeDetails='UserMailbox';EmailAddresses=@('SMTP:user1@example.test','smtp:alias1@example.test','X500:/o=example');ForwardingAddress='internal-user2';ForwardingSmtpAddress='smtp:ignored@example.test';DeliverToMailboxAndForward=$false}
 if($script:EnumerationFails){throw 'Enumeration interrupted'}
 [pscustomobject]@{Identity='shared';PrimarySmtpAddress='shared@example.test';DisplayName='Shared';RecipientTypeDetails='SharedMailbox';EmailAddresses=@('SMTP:shared@example.test');ForwardingAddress='internal-user2';ForwardingSmtpAddress=$null;DeliverToMailboxAndForward=$true}
 [pscustomobject]@{Identity='user2';PrimarySmtpAddress='user2@example.test';DisplayName='User Two';RecipientTypeDetails='UserMailbox';EmailAddresses=@('SMTP:user2@example.test');ForwardingAddress=$null;ForwardingSmtpAddress=$null;DeliverToMailboxAndForward=$false}
 [pscustomobject]@{Identity='failed';PrimarySmtpAddress='failed@example.test';DisplayName='Failed rules';RecipientTypeDetails='UserMailbox';ForwardingAddress=$null;ForwardingSmtpAddress='smtp:external@outside.test';DeliverToMailboxAndForward=$false}
 [pscustomobject]@{Identity='missing';PrimarySmtpAddress='missing@example.test';DisplayName='Missing fields';RecipientTypeDetails='UserMailbox'}
 [pscustomobject]@{Identity='unresolved';PrimarySmtpAddress='unresolved@example.test';DisplayName='Unresolved';RecipientTypeDetails='UserMailbox';ForwardingAddress='cannot-resolve';ForwardingSmtpAddress=$null;DeliverToMailboxAndForward=$false}
}
function Get-Recipient {
 [CmdletBinding()]param($Identity)
 $script:RecipientCalls++
 if($Identity -eq 'internal-user2'){[pscustomobject]@{PrimarySmtpAddress='user2@example.test'}}else{throw 'Recipient unavailable'}
}
function Get-InboxRule {
 [CmdletBinding()]param($Mailbox,[switch]$IncludeHidden)
 $script:RuleQueries++
 if(-not $IncludeHidden){throw 'Hidden rules must be included'}
 if($Mailbox -eq 'failed' -and $script:RulesFail){throw 'Rules access denied'}
 if($Mailbox -eq 'user2'){
  [pscustomobject]@{Name='Conditional redirect';Enabled=$true;Priority=1;RedirectTo=@('Display User [SMTP:target@example.test]');ForwardTo=@();ForwardAsAttachmentTo=@();Description='If subject contains invoices, except internal senders, redirect.';StopProcessingRules=$true;IsValid=$true}
  [pscustomobject]@{Name='Disabled rule';Enabled=$false;Priority=2;ForwardTo=@('smtp:disabled@example.test');RedirectTo=@();ForwardAsAttachmentTo=@();Description='Disabled';IsValid=$true}
  [pscustomobject]@{Name='Attachment';Enabled=$true;Priority=3;ForwardAsAttachmentTo=@([pscustomobject]@{Address='attachment@example.test'});ForwardTo=@();RedirectTo=@();Description='Forward as attachment';IsValid=$true}
 }
}
$fast=Get-TenantForwardingReport
Assert ($fast.Rows.Count -eq 6 -and $script:RuleQueries -eq 0) 'All visible mailbox types included; fast scan does not query rules'
$user1=$fast.Rows | Where-Object Mailbox -EQ 'user1@example.test'
Assert ($user1.Destination.SmtpAddress -eq 'user2@example.test' -and $user1.KeepLocalCopy -eq 'False') 'user1 redirects to user2 without a local copy'
Assert ($user1.RawForwardingSmtpAddress -eq 'smtp:ignored@example.test' -and $user1.Destination.RawTarget -eq 'internal-user2') 'Internal forwarding takes precedence while both raw settings remain visible'
Assert ($user1.Aliases.Count -eq 2 -and 'alias1@example.test' -in $user1.Aliases) 'SMTP aliases are retained without X500 addresses'
Assert (($fast.Rows | Where-Object MailboxType -EQ SharedMailbox).KeepLocalCopy -eq 'True') 'Shared mailbox forwarding retains the configured local-copy flag'
Assert ($script:RecipientCalls -eq 2) 'Recipient lookups are cached across mailboxes'
Assert (($fast.Rows | Where-Object Mailbox -EQ 'missing@example.test').MailboxForwardingStatus -like 'Unknown*') 'Missing forwarding properties are unknown rather than no forwarding'
Assert (($fast.Rows | Where-Object Mailbox -EQ 'unresolved@example.test').Destination.Status -eq 'Unresolved') 'Unresolved recipient keeps its configured destination instead of reporting no forwarding'
Assert (($fast.Rows | Where-Object Mailbox -EQ 'user2@example.test').InboxRuleStatus -eq 'Not checked') 'Fast report labels inbox rules as not checked'
$full=Get-TenantForwardingReport -IncludeInboxRules
$row=$full.Rows | Where-Object Mailbox -EQ 'user2@example.test'
Assert ($script:RuleQueries -eq 6 -and $row.ForwardingRules.Count -eq 3 -and $row.EnabledRuleActions -eq 2) 'Full report includes redirect/forward/attachment actions and preserves disabled rules separately'
Assert ($row.Summary -like '*target@example.test*may be conditional*' -or ($row.Summary -like '*target@example.test*' -and $row.Summary -like '*may be conditional*')) 'Mailbox list shows rule destinations with conditional scope'
Assert ($row.ForwardingRules[0].Description -like '*except internal senders*' -and $row.ForwardingRules[0].Targets[0].SmtpAddress -eq 'target@example.test') 'Rule conditions/exceptions and native SMTP target strings are retained'
Assert (($full.Rows | Where-Object Mailbox -EQ 'failed@example.test').InboxRuleStatus -eq 'Failed' -and ($full.Rows | Where-Object Mailbox -EQ 'failed@example.test').Destination.SmtpAddress -eq 'external@outside.test') 'Failed rule query does not hide successfully collected mailbox forwarding'
Assert ($full.Scope -like '*RBAC*' -and $full.Scope -like '*transport rules are not audited*') 'Report states tenant visibility and mail-flow limitations'
$csv=@(Convert-TenantForwardingCsv $full)
Assert ($csv.Count -eq 6 -and ($csv | Where-Object Mailbox -EQ 'user2@example.test').RuleForwarding -like '*Enabled=False*disabled@example.test*') 'CSV flattens rule targets and disabled state without losing mailboxes'
$script:EnumerationFails=$true;$caught=$false
try{Get-TenantForwardingReport}catch{$caught=$_.Exception.Message -like '*Enumeration interrupted*'}
Assert $caught 'Failed mailbox enumeration aborts rather than returning a partial tenant report'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../m365/M365-Toolkit.ps1'))
Assert ($source -match "'F'\{Show-TenantForwardingReport\}") 'Forwarding report is reachable from main menu F'
Write-Output 'Tenant forwarding tests passed; all Exchange calls mocked.'
