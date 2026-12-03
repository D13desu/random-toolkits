$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Driver-Updates.ps1')
function Assert($Condition,[string]$Message){if(-not $Condition){throw "FAIL: $Message"};Write-Output "PASS: $Message"}
$script:Allowed=$true;$script:Answer='no';$script:Searches=New-Object 'Collections.Generic.List[string]'
$script:SearchCode=2;$script:VerifyFails=$false;$script:Drift=$false;$script:DriftMandatory=$false;$script:DropOffer=$false
$script:ReleaseCount=0
function Get-NetworkAvailability {param($Entry)[pscustomobject]@{Available=$script:Allowed;Reason='Requires administrator'}}
function Read-Host {param($Prompt)$script:Answer}
function Release-PcComObject($Value){if($null -ne $Value){$script:ReleaseCount++}}
function New-FixtureUpdate([int]$Type=2,[bool]$Mandatory=$false,[bool]$Installed=$false,[bool]$Hidden=$false,[int]$Revision=1){
 [pscustomobject]@{Type=$Type;IsMandatory=$Mandatory;IsInstalled=$Installed;IsHidden=$Hidden;Title='Printer Vendor - Printer - 1.2.3.4';Identity=[pscustomobject]@{UpdateID='11111111-2222-3333-4444-555555555555';RevisionNumber=$Revision};DriverVerDate=[datetime]'2026-01-01';DriverModel='Printer with spaces';DriverManufacturer='Printer Vendor';DriverProvider='Vendor';DriverHardwareID='USB\PRINT\FIXTURE';DriverClass='Printer'}
}
$script:Driver=New-FixtureUpdate
$script:OtherDriver=New-FixtureUpdate -Hidden $true
$script:OtherDriver.Identity.UpdateID='aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee'
$script:Software=New-FixtureUpdate -Type 1
$script:Mandatory=New-FixtureUpdate -Mandatory $true
$script:Installed=New-FixtureUpdate -Installed $true
$script:Searcher=[pscustomobject]@{}
$script:Searcher | Add-Member ScriptMethod Search {
 param($Criteria)
 $script:Searches.Add($Criteria)
 $hidden=$Criteria -match 'IsHidden=1'
 $exact=$Criteria -match "UpdateID='([^']+)'"
 $items=@()
 if($exact){
  $id=$Matches[1]
  if($script:Drift){$script:Driver.Title='Changed driver title'}
  if($script:DriftMandatory){$script:Driver.IsMandatory=$true}
  if(-not $script:DropOffer -and $id -eq $script:Driver.Identity.UpdateID -and $Criteria -match ('RevisionNumber='+$script:Driver.Identity.RevisionNumber+'(?:\D|$)') -and $script:Driver.IsHidden -eq $hidden){$items=@($script:Driver)}
 }else{
  # Include hostile/unexpected results despite query to test independent guards.
  $items=@($script:Driver,$script:OtherDriver,$script:Software,$script:Mandatory,$script:Installed)
 }
 $code=$script:SearchCode
 if($script:VerifyFails -and $exact -and $hidden -eq $script:Driver.IsHidden -and $script:Driver.IsHidden){$code=3}
 $collection=[pscustomobject]@{Count=$items.Count;Entries=$items}
 $collection | Add-Member ScriptMethod Item {param($index)$this.Entries[$index]}
 [pscustomobject]@{ResultCode=$code;Updates=$collection}
}
$script:Session=[pscustomobject]@{Searcher=$script:Searcher}
$script:Session | Add-Member ScriptMethod CreateUpdateSearcher {$this.Searcher}
function New-PcWindowsUpdateSession {$script:Session}
$offered=Get-PcDriverUpdateSnapshot $false
Assert ($script:Searches[0] -eq "IsInstalled=0 and Type='Driver' and IsHidden=0" -and $offered.Rows.Count -eq 1) 'Offered scan limits to driver updates and independently excludes software, mandatory, installed and hidden records'
Assert ($offered.Rows[0].Version -eq '1.2.3.4' -and $offered.Rows[0].VersionSource -like '*title suffix*' -and $offered.Rows[0].HardwareId -eq 'USB\PRINT\FIXTURE') 'Full driver metadata and transparent title-derived version are retained'
$hidden=Get-PcDriverUpdateSnapshot $true
Assert ($hidden.Rows.Count -eq 1 -and $hidden.Rows[0].UpdateId -eq $script:OtherDriver.Identity.UpdateID) 'Hidden list uses the same eligibility guards'
$script:SearchCode=3;$caught=$false
try{Get-PcDriverUpdateSnapshot}catch{$caught=$_.Exception.Message -like '*incomplete*'}
Assert $caught 'Succeeded-with-errors search is not treated as a complete candidate list'
$script:SearchCode=2
$before=$script:Searches.Count
Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true
Assert (-not $script:Driver.IsHidden -and $script:Searches.Count -eq $before) 'Declining confirmation causes no scan or mutation'
$script:Answer='yes'
Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true -WhatIf
Assert (-not $script:Driver.IsHidden -and $script:Searches.Count -eq $before) 'WhatIf performs no scan or mutation'
$script:Allowed=$false;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*administrator*'}
Assert ($caught -and -not $script:Driver.IsHidden) 'Visibility changes require administrator'
$script:Allowed=$true
$result=Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true
Assert ($result.Status -eq 'Verified' -and $script:Driver.IsHidden -and $script:Searches.Count -eq $before+2) 'Hide revalidates one offer then verifies with a fresh search'
Assert ($script:Searches[$before] -like "*UpdateID='11111111-2222-3333-4444-555555555555'*RevisionNumber=1*IsHidden=0") 'Mutation search is pinned to selected ID, revision and prior visibility'
$selected=ConvertTo-PcDriverUpdateRow $script:Driver
$result=Invoke-PcDriverUpdateVisibility $selected -Hidden $false
Assert ($result.Status -eq 'Verified' -and -not $script:Driver.IsHidden) 'Restore reverses the selected offer and verifies its visible state'
$script:Drift=$true;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*metadata changed*'}
Assert ($caught -and -not $script:Driver.IsHidden) 'Changed title/metadata blocks mutation'
$script:Drift=$false;$script:Driver.Title=$offered.Rows[0].Title
$script:DriftMandatory=$true;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*mandatory*'}
Assert ($caught -and -not $script:Driver.IsHidden) 'Offer becoming mandatory after selection is refused'
$script:DriftMandatory=$false;$script:Driver.IsMandatory=$false
$script:DropOffer=$true;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*no longer applicable*'}
Assert ($caught -and -not $script:Driver.IsHidden) 'An offer disappearing after selection is refused'
$script:DropOffer=$false
$script:Driver.Identity.RevisionNumber=2;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*no longer applicable*'}
Assert ($caught -and -not $script:Driver.IsHidden) 'A newer revision is not hidden on behalf of an older selection'
$script:Driver.Identity.RevisionNumber=1
$script:VerifyFails=$true;$caught=$false
try{Invoke-PcDriverUpdateVisibility $offered.Rows[0] -Hidden $true}catch{$caught=$_.Exception.Message -like '*attempted*not be verified*'}
Assert ($caught -and $script:Driver.IsHidden) 'Unverified post-change state is reported without claiming success or silently rolling back'
Assert ($script:OtherDriver.IsHidden -and -not $script:Software.IsHidden -and -not $script:Mandatory.IsHidden -and -not $script:Installed.IsHidden) 'Only the selected driver changed'
Assert ($script:ReleaseCount -gt 0) 'Owned WUA objects are released on completed and failed paths'
$malformed=$offered.Rows[0].PSObject.Copy();$malformed.UpdateId="bad' or Type='Software";$caught=$false
try{Invoke-PcDriverUpdateVisibility $malformed -Hidden $true}catch{$caught=$_.Exception.Message -like '*Invalid update identity*'}
Assert $caught 'Search input rejects malformed/injected identities'
$versionless=New-FixtureUpdate;$versionless.Title='Printer Vendor Printer'
Assert ((ConvertTo-PcDriverUpdateRow $versionless).Version -eq 'Unavailable') 'Version is not invented when the title has no recognized version suffix'
$toolkit=Get-Content (Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1') -Raw
$embedded=($toolkit -split '# BEGIN DRIVER UPDATE VISIBILITY',2)[1] -split '# END DRIVER UPDATE VISIBILITY',2
$module=Get-Content (Join-Path $PSScriptRoot '../win/modules/Driver-Updates.ps1') -Raw
Assert ($embedded[0].Replace("`r`n","`n").Trim() -eq $module.Replace("`r`n","`n").Trim()) 'Embedded driver visibility module matches maintained source'
Assert ($toolkit -match "Id='driver-update-visibility'.*ChangesState=\`$true") 'Windows Update registers the explicitly changing submenu'
Write-Output 'Driver visibility tests passed; all WUA scans and state changes mocked.'
