# Windows Update Agent driver visibility only. No download/install/service-policy changes.
function Get-PcDriverUpdateField($Update,[string]$Name) {
    try{$value=$Update.$Name;if($null -ne $value){return $value}}catch{}
    return 'Unavailable'
}
function Test-PcDriverUpdateOffer($Update,[bool]$Hidden) {
    try{
        return ([int]$Update.Type -eq 2 -and $Update.IsInstalled -eq $false -and $Update.IsMandatory -eq $false -and $Update.IsHidden -eq $Hidden)
    }catch{return $false}
}
function ConvertTo-PcDriverUpdateRow($Update) {
    $identity=$null
    try{
        $identity=$Update.Identity
        $title=[string]$Update.Title
        $version='Unavailable';$versionSource='WUA does not expose a separate driver version; inspect the full title.'
        if($title -match '-\s*(\d+(?:\.\d+){1,3})\s*$'){$version=$Matches[1];$versionSource='Version text from the exact update title suffix (not independently validated).'}
        $driverDate=Get-PcDriverUpdateField $Update 'DriverVerDate'
        if($driverDate -is [datetime]){$driverDate=$driverDate.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
        [pscustomobject]@{
            Id=([string]$identity.UpdateID+':'+[string]$identity.RevisionNumber)
            UpdateId=[string]$identity.UpdateID;Revision=[int]$identity.RevisionNumber
            Title=$title;Version=$version;VersionSource=$versionSource;DriverDate=$driverDate
            Model=(Get-PcDriverUpdateField $Update 'DriverModel');Manufacturer=(Get-PcDriverUpdateField $Update 'DriverManufacturer')
            Provider=(Get-PcDriverUpdateField $Update 'DriverProvider');DriverClass=(Get-PcDriverUpdateField $Update 'DriverClass')
            HardwareId=(Get-PcDriverUpdateField $Update 'DriverHardwareID');IsHidden=[bool]$Update.IsHidden
        }
    }finally{Release-PcComObject $identity}
}
function Assert-PcDriverSearchSucceeded($Result) {
    if($null -eq $Result -or [int]$Result.ResultCode -ne 2){throw 'Windows Update search did not complete successfully. Results may be incomplete; no driver action is allowed. Check the configured update service and policies.'}
}
function Get-PcDriverUpdateSnapshot([bool]$Hidden=$false) {
    $session=$null;$searcher=$null;$result=$null;$updates=$null
    $rows=New-Object 'Collections.Generic.List[object]'
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher()
        $criteria="IsInstalled=0 and Type='Driver' and IsHidden="+[int]$Hidden
        $result=$searcher.Search($criteria);Assert-PcDriverSearchSucceeded $result;$updates=$result.Updates
        for($i=0;$i -lt $updates.Count;$i++){
            $update=$null
            try{$update=$updates.Item($i);if(Test-PcDriverUpdateOffer $update $Hidden){$rows.Add((ConvertTo-PcDriverUpdateRow $update))}}
            finally{Release-PcComObject $update}
        }
        [pscustomobject]@{CollectedAt=(Get-Date);Hidden=$Hidden;Rows=$rows.ToArray();Criteria=$criteria;Scope='Configured Windows Update service; currently applicable driver offers only. Superseded/inapplicable hidden offers may not be returned.'}
    }finally{Release-PcComObject $updates;Release-PcComObject $result;Release-PcComObject $searcher;Release-PcComObject $session}
}
function Invoke-PcDriverUpdateVisibility {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param([Parameter(Mandatory=$true)]$Selected,[bool]$Hidden)
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
    if(-not $availability.Available){throw $availability.Reason}
    $guid=[guid]::Empty;$revision=0
    if(-not [guid]::TryParse([string]$Selected.UpdateId,[ref]$guid) -or -not [int]::TryParse([string]$Selected.Revision,[ref]$revision) -or $revision -lt 0){throw 'Invalid update identity. Rescan and select an update from the list.'}
    if($Selected.IsHidden -eq $Hidden){throw 'Selected snapshot already has the requested state. Rescan first.'}
    $action=if($Hidden){'Hide'}else{'Restore'}
    $Selected | Select-Object Title,Version,VersionSource,DriverDate,Manufacturer,Model,Provider,DriverClass,HardwareId,UpdateId,Revision | Format-List | Out-Host
    Write-Host 'Only this driver offer/revision on this machine is changed. No installed driver is uninstalled, no future version is blocked, and no managed update policy is changed.'
    if(-not $PSCmdlet.ShouldProcess(($guid.ToString()+' revision '+$revision),"$action the selected driver offer")){return}
    if((Read-Host "$action this exact driver offer? [y/N]") -notmatch '^(?i:y|yes)$'){Write-Host 'Cancelled.';return}
    $session=$null;$searcher=$null;$result=$null;$updates=$null;$update=$null;$verifyResult=$null;$verifyUpdates=$null;$verified=$null
    $attempted=$false
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher()
        $identityCriteria="IsInstalled=0 and Type='Driver' and UpdateID='"+$guid.ToString()+"' and RevisionNumber="+$revision
        $result=$searcher.Search($identityCriteria+' and IsHidden='+[int](-not $Hidden))
        Assert-PcDriverSearchSucceeded $result;$updates=$result.Updates
        if($updates.Count -ne 1){throw 'Selected driver offer changed or is no longer applicable. No change made; rescan first.'}
        $update=$updates.Item(0)
        if(-not (Test-PcDriverUpdateOffer $update (-not $Hidden))){throw 'Offer is installed, mandatory, not a driver, or changed visibility. No change made.'}
        $fresh=ConvertTo-PcDriverUpdateRow $update
        foreach($field in @('UpdateId','Revision','Title','Version','DriverDate','HardwareId','Model','Manufacturer','Provider','DriverClass')){
            if([string]$fresh.$field -cne [string]$Selected.$field){throw "Offer metadata changed ($field). No change made; rescan and review the new details."}
        }
        $attempted=$true
        $update.IsHidden=$Hidden
        # A separate WUA search verifies the same identity and revision in its new state.
        $verifyResult=$searcher.Search($identityCriteria+' and IsHidden='+[int]$Hidden)
        Assert-PcDriverSearchSucceeded $verifyResult;$verifyUpdates=$verifyResult.Updates
        if($verifyUpdates.Count -ne 1){throw 'The requested state was not verified by a fresh search.'}
        $verified=$verifyUpdates.Item(0)
        if(-not (Test-PcDriverUpdateOffer $verified $Hidden)){throw 'Fresh search did not verify a non-installed, non-mandatory driver in the requested state.'}
        $checked=ConvertTo-PcDriverUpdateRow $verified
        if($checked.UpdateId -ne $guid.ToString() -or $checked.Revision -ne $revision){throw 'Verification returned a different update identity.'}
        Write-Host "$action verified by a fresh Windows Update search." -ForegroundColor Green
        [pscustomobject]@{Status='Verified';Action=$action;UpdateId=$checked.UpdateId;Revision=$checked.Revision;Title=$checked.Title;IsHidden=$Hidden;VerifiedAt=(Get-Date)}
    }catch{
        if($attempted){throw "A visibility change was attempted, but could not be verified: $($_.Exception.Message) Rescan both offered and hidden driver lists before retrying; no automatic rollback was attempted."}
        throw
    }finally{
        Release-PcComObject $verified;Release-PcComObject $verifyUpdates;Release-PcComObject $verifyResult
        Release-PcComObject $update;Release-PcComObject $updates;Release-PcComObject $result;Release-PcComObject $searcher;Release-PcComObject $session
    }
}
function Start-PcDriverUpdateList([bool]$Hidden) {
    if((Read-Host 'Scan the configured update service for driver offers? This may take several minutes. [y/N]') -notmatch '^(?i:y|yes)$'){return}
    Write-Host 'Using the configured update service. Only currently applicable driver offers are returned; superseded/inapplicable hidden offers may be absent.' -ForegroundColor DarkGray
    $snapshot=Get-PcDriverUpdateSnapshot $Hidden;$state=@{}
    $action=if($Hidden){'Restore'}else{'Hide'}
    while($true){
        $items=@(foreach($row in $snapshot.Rows){[pscustomobject]@{Id=$row.Id;Label=$row.Title;Detail=('Version: '+$row.Version+' | '+$row.Model+' | '+$row.DriverDate);SearchText=($row.HardwareId+' '+$row.Manufacturer+' '+$row.Provider);Data=$row}})
        $choice=Show-PcMenu -Title ("Windows > Windows Update > $action a driver update") -Items $items -State $state -Filterable -Refreshable -Description ($snapshot.CollectedAt.ToString('HH:mm:ss')+' | '+$snapshot.Rows.Count+' eligible drivers | Select to inspect and confirm. R rescans; security/cumulative updates are excluded.')
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcDriverUpdateSnapshot $Hidden}
            'Select'{
                try{
                    Invoke-PcDriverUpdateVisibility -Selected $choice.Item.Data -Hidden:(-not $Hidden) | Format-List | Out-Host
                    # Explicitly refresh after every attempt. A failed scan exits rather than showing stale offers.
                    $snapshot=Get-PcDriverUpdateSnapshot $Hidden
                }catch{Write-Warning $_.Exception.Message;return}
                finally{Wait-PcMenuReturn}
            }
        }
    }
}
function Start-PcDriverUpdateMenu {
    $state=@{}
    while($true){
        $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
        $reason=if($availability.Available){''}else{$availability.Reason}
        $menu=@(New-PcMenuItem '1' 'Hide an offered driver update' 'Change' 'Scan, review, confirm, then verify' $reason;New-PcMenuItem '2' 'Restore a hidden driver update' 'Change' 'Scan, review, confirm, then verify' $reason)
        $answer=Read-PcCategoryMenu 'Windows > Windows Update > Hide or restore a driver update' $menu $state 'Driver offers only. Configured service/policies are preserved. Future versions may be offered again.'
        if($null -eq $answer -or $answer -in @('0','B')){return}
        try{
            if(-not $availability.Available){throw $availability.Reason}
            switch($answer){'1'{Start-PcDriverUpdateList $false}'2'{Start-PcDriverUpdateList $true}}
        }catch [OperationCanceledException]{continue}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
