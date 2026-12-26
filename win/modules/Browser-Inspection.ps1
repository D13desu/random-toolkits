# Read-only browser evidence for the current account. Never starts a browser or loads extension code.
function New-PcBrowserSnapshot {
    param([string]$UserRoot)
    [pscustomobject]@{
        Computer=$env:COMPUTERNAME;Account=([Environment]::UserDomainName+'\'+[Environment]::UserName)
        UserRoot=$UserRoot;CapturedUtc=[datetime]::UtcNow.ToString('o');Complete=$true
        Results=[Collections.Generic.List[object]]::new();Coverage=[Collections.Generic.List[object]]::new()
        Watch=[Diagnostics.Stopwatch]::StartNew();Files=0
        Note='Current account only, not all Windows users. Live files are not an atomic snapshot. INFO/REVIEW are observations, not malware verdicts. No cookies, passwords, browsing history or session databases are read. URLs and local paths in exports may be sensitive. Missing data is not proof of a clean browser.'
    }
}
function Add-PcBrowserCoverage($Snapshot,[string]$Source,[string]$Status,[string]$Detail) {
    if($Status -in @('UNKNOWN','LIMIT','SKIPPED')){$Snapshot.Complete=$false}
    $Snapshot.Coverage.Add([pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail})
}
function Test-PcBrowserBudget($Snapshot) {
    if($Snapshot.Watch.Elapsed.TotalSeconds -ge 30 -or $Snapshot.Files -ge 1000 -or $Snapshot.Results.Count -ge 2000){throw 'Browser inspection limit: 30 seconds, 1,000 reads or 2,000 findings. Coverage is partial.'}
}
function Assert-PcBrowserLocalPath([string]$Path,[string]$Root) {
    if(-not [IO.Path]::IsPathRooted($Path) -or $Path.StartsWith('\\')){throw 'Only absolute local paths are inspected.'}
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and $Path -notmatch '^[A-Za-z]:[\\/]'){throw 'Drive-relative and root-relative Windows paths are not inspected.'}
    $full=[IO.Path]::GetFullPath($Path);$boundary=[IO.Path]::GetFullPath($Root).TrimEnd([IO.Path]::DirectorySeparatorChar,[IO.Path]::AltDirectorySeparatorChar)
    if($full -ine $boundary -and -not $full.StartsWith($boundary+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)){throw 'Path is outside the stated inspection root.'}
    # Check every existing ancestor; do not follow junctions/symlinks to other users or network locations.
    $cursor=$full;$chain=[Collections.Generic.List[string]]::new()
    while($cursor){
        $chain.Add($cursor)
        $parent=[IO.Path]::GetDirectoryName($cursor);if($parent -eq $cursor){break};$cursor=$parent
    }
    # Inspect ancestors first so even metadata reads do not traverse a junction below the root.
    for($i=$chain.Count-1;$i -ge 0;$i--){
        $item=Get-Item -LiteralPath $chain[$i] -Force -ErrorAction SilentlyContinue -ErrorVariable pathErrors
        if($pathErrors -and $pathErrors[0].CategoryInfo.Category -ne 'ObjectNotFound'){throw $pathErrors[0]}
        if($item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Reparse-point paths are not inspected.'}
    }
    return $full
}
function Test-PcBrowserSourceExists([string]$Path,[string]$Root) {
    $null=Assert-PcBrowserLocalPath $Path $Root
    Test-Path -LiteralPath $Path -ErrorAction Stop
}
function Read-PcBrowserText($Snapshot,[string]$Path,[string]$Root) {
    Test-PcBrowserBudget $Snapshot
    $full=Assert-PcBrowserLocalPath $Path $Root
    $Snapshot.Files++
    # A bounded streaming read also catches files that grow after the length check.
    $stream=[IO.File]::Open($full,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try{
        if($stream.Length -gt 4MB){throw 'File exceeds the 4 MiB inspection limit.'}
        $reader=[IO.StreamReader]::new($stream,[Text.Encoding]::UTF8,$true)
        try{
            $buffer=New-Object char[] (4MB+1);$length=$reader.ReadBlock($buffer,0,$buffer.Length)
            if($length -gt 4MB){throw 'File exceeds the bounded text-read limit.'}
            $text=[string]::new($buffer,0,$length)
        }finally{$reader.Dispose()}
    }finally{$stream.Dispose()}
    Add-PcBrowserCoverage $Snapshot $full 'READ' ('Read-only snapshot; last write UTC: '+[IO.File]::GetLastWriteTimeUtc($full).ToString('o'))
    return $text
}
function Read-PcBrowserJson($Snapshot,[string]$Path,[string]$Root) {
    $text=Read-PcBrowserText $Snapshot $Path $Root
    $result=ConvertFrom-Json -InputObject $text -ErrorAction Stop
    if($null -eq $result -or $result -is [array] -or $result -is [string] -or $result -is [ValueType]){throw 'Expected a JSON object.'}
    return $result
}
function Get-PcBrowserField($Object,[string]$Path) {
    foreach($part in $Path.Split('.')){if($null -eq $Object){return $null};$property=$Object.PSObject.Properties[$part];if($null -eq $property){return $null};$Object=$property.Value}
    return $Object
}
function Add-PcBrowserFinding($Snapshot,[string]$Browser,[string]$Profile,[string]$Kind,[string]$Name,$Value,[string]$Source,[string]$Status='INFO',[string]$Detail='') {
    Test-PcBrowserBudget $Snapshot
    $text=if($null -eq $Value){''}elseif($Value -is [string]){$Value}else{ConvertTo-Json -InputObject $Value -Depth 6 -Compress}
    if($text.Length -gt 16384){$text=$text.Substring(0,16384)+' [TRUNCATED]';Add-PcBrowserCoverage $Snapshot $Source 'LIMIT' 'Finding text truncated to 16,384 characters.'}
    $Snapshot.Results.Add([pscustomobject]@{Browser=$Browser;Profile=$Profile;Kind=$Kind;Name=$Name;Value=$text;Status=$Status;Source=$Source;Detail=$Detail})
}
function ConvertTo-PcBrowserDisplayText($Value) {
    [regex]::Replace([string]$Value,'[\x00-\x1F\x7F-\x9F]',{param($match) '\u{0:x4}' -f [int][char]$match.Value})
}
function Show-PcBrowserEvidence($Row,[string]$Title) {
    # Keep hostile metadata/paths from sending terminal control sequences. Exports retain source text.
    $safe=[ordered]@{}
    foreach($property in $Row.PSObject.Properties){
        $safe[$property.Name]=ConvertTo-PcBrowserDisplayText $property.Value
    }
    Show-PcListDetails ([pscustomobject]$safe) $Title
}
function Get-PcBrowserChildren($Snapshot,[string]$Path,[string]$Root,[int]$Maximum=200) {
    Test-PcBrowserBudget $Snapshot
    $null=Assert-PcBrowserLocalPath $Path $Root
    $items=@(Get-ChildItem -LiteralPath $Path -Force -ErrorAction Stop | Select-Object -First ($Maximum+1))
    if($items.Count -gt $Maximum){Add-PcBrowserCoverage $Snapshot $Path 'LIMIT' "Only the first $Maximum entries are inspected."}
    foreach($item in @($items|Select-Object -First $Maximum)){
        if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){Add-PcBrowserCoverage $Snapshot $item.FullName 'SKIPPED' 'Reparse point.';continue}
        $item
    }
}
function Read-PcChromiumProfile($Snapshot,[string]$Browser,[string]$Profile,[string]$Root) {
    $profileName=Split-Path $Profile -Leaf;$states=@{}
    foreach($file in @('Preferences','Secure Preferences')){
        $path=Join-Path $Profile $file
        try{
            if(-not (Test-PcBrowserSourceExists $path $Root)){Add-PcBrowserCoverage $Snapshot $path 'NOT FOUND' 'No file at this default profile location.';continue}
            $json=Read-PcBrowserJson $Snapshot $path $Root
            foreach($setting in @('homepage','homepage_is_newtabpage','session.restore_on_startup','session.startup_urls','default_search_provider.name','default_search_provider.search_url','default_search_provider.enabled','default_search_provider_data.template_url_data.short_name','default_search_provider_data.template_url_data.url','profile.default_content_setting_values.notifications')){
                $value=Get-PcBrowserField $json $setting
                if($null -ne $value){Add-PcBrowserFinding $Snapshot $Browser $profileName 'Setting' $setting $value $path 'INFO' 'Stored preference; policy or an extension may override the effective setting.'}
            }
            $notifications=Get-PcBrowserField $json 'profile.content_settings.exceptions.notifications'
            if($notifications){foreach($permission in @($notifications.PSObject.Properties|Select-Object -First 201)){
                Test-PcBrowserBudget $Snapshot
                $setting=$permission.Value.setting
                $label=switch([string]$setting){'1'{'Allow'}'2'{'Block'}'3'{'Ask'}default{'Unknown/default ('+[string]$setting+')'}}
                Add-PcBrowserFinding $Snapshot $Browser $profileName 'Notification' $permission.Name $label $path $(if($setting -eq 1){'REVIEW'}else{'INFO'}) 'Stored site permission; an allowed origin is not proof of abuse.'
            };if(@($notifications.PSObject.Properties).Count -gt 200){Add-PcBrowserCoverage $Snapshot $path 'LIMIT' 'Notification entries capped at 201.'}}
            $extensions=Get-PcBrowserField $json 'extensions.settings'
            if($extensions){foreach($entry in @($extensions.PSObject.Properties|Select-Object -First 201)){
                $states[$entry.Name]=$entry.Value
                $manifest=$entry.Value.manifest
                $value=[ordered]@{Id=$entry.Name;Name=$manifest.name;Version=$manifest.version;State=$entry.Value.state;Location=$entry.Value.location;Path=$entry.Value.path;Permissions=$manifest.permissions;HostPermissions=$manifest.host_permissions;FromWebStore=$entry.Value.from_webstore}
                Add-PcBrowserFinding $Snapshot $Browser $profileName 'Extension preference' $entry.Name $value $path 'INFO' 'Stored metadata, not verified runtime state, signature or safety. Localized __MSG__ names are retained literally.'
            };if(@($extensions.PSObject.Properties).Count -gt 200){Add-PcBrowserCoverage $Snapshot $path 'LIMIT' 'Extension preference entries capped at 201.'}}
        }catch{Add-PcBrowserCoverage $Snapshot $path 'UNKNOWN' $_.Exception.Message}
    }
    $extensionsPath=Join-Path $Profile 'Extensions'
    try{
        if(-not (Test-PcBrowserSourceExists $extensionsPath $Root)){Add-PcBrowserCoverage $Snapshot $extensionsPath 'NOT FOUND' 'No standard extension directory.';return}
        foreach($extension in @(Get-PcBrowserChildren $Snapshot $extensionsPath $Root 200|Where-Object PSIsContainer)){
            foreach($version in @(Get-PcBrowserChildren $Snapshot $extension.FullName $Root 10|Where-Object PSIsContainer)){
                $path=Join-Path $version.FullName 'manifest.json'
                try{
                    $manifest=Read-PcBrowserJson $Snapshot $path $Root
                    Add-PcBrowserFinding $Snapshot $Browser $profileName 'Extension files' $extension.Name ([ordered]@{Name=$manifest.name;Version=$manifest.version;Permissions=$manifest.permissions;HostPermissions=$manifest.host_permissions;UpdateUrl=$manifest.update_url;PreferenceSeen=$states.ContainsKey($extension.Name)}) $path 'INFO' 'Files on disk may belong to disabled or old versions. Existence does not establish that the extension is enabled.'
                }catch{Add-PcBrowserCoverage $Snapshot $path 'UNKNOWN' $_.Exception.Message}
            }
        }
    }catch{Add-PcBrowserCoverage $Snapshot $extensionsPath 'UNKNOWN' $_.Exception.Message}
}
function ConvertFrom-PcFirefoxPreferences([string]$Text) {
    # Parse only allowlisted literal values. Never dot-source or evaluate JavaScript.
    foreach($line in ($Text -split '\r?\n')){
        if($line -match '^\s*user_pref\("(?<key>browser\.startup\.(?:homepage|page)|browser\.newtabpage\.enabled|browser\.search\.(?:defaultenginename|selectedEngine)|permissions\.default\.desktop-notification|dom\.webnotifications\.enabled)",\s*(?<value>.+)\);\s*$'){
            $key=$Matches.key;$literal=$Matches.value
            try{$value=ConvertFrom-Json -InputObject ('{"value":'+$literal+'}') -ErrorAction Stop;[pscustomobject]@{Name=$key;Value=$value.value}}catch{[pscustomobject]@{Name=$key;Value='Unparsed literal; inspect source manually'}}
        }
    }
}
function Read-PcFirefoxProfile($Snapshot,[string]$Profile,[string]$Root) {
    $name=Split-Path $Profile -Leaf
    foreach($filename in @('prefs.js','user.js')){
        $path=Join-Path $Profile $filename
        try{
            if(-not (Test-PcBrowserSourceExists $path $Root)){Add-PcBrowserCoverage $Snapshot $path 'NOT FOUND' 'No preference file.';continue}
            $text=Read-PcBrowserText $Snapshot $path $Root
            foreach($pref in @(ConvertFrom-PcFirefoxPreferences $text)){Add-PcBrowserFinding $Snapshot 'Firefox' $name 'Setting' $pref.Name $pref.Value $path 'INFO' $(if($filename -eq 'user.js'){'Startup override file; effective runtime value is not verified.'}else{'Stored preference; policies or extensions may override it.'})}
        }catch{Add-PcBrowserCoverage $Snapshot $path 'UNKNOWN' $_.Exception.Message}
    }
    $path=Join-Path $Profile 'extensions.json'
    try{
        if(Test-PcBrowserSourceExists $path $Root){
            $json=Read-PcBrowserJson $Snapshot $path $Root
            foreach($addon in @($json.addons|Select-Object -First 201)){
                Add-PcBrowserFinding $Snapshot 'Firefox' $name 'Extension preference' $addon.id ([ordered]@{Name=$addon.defaultLocale.name;Version=$addon.version;Type=$addon.type;Active=$addon.active;UserDisabled=$addon.userDisabled;AppDisabled=$addon.appDisabled;SignedState=$addon.signedState;Path=$addon.path;Permissions=$addon.userPermissions}) $path 'INFO' 'Stored add-on metadata; signedState is reported without certifying signature validity or safety.'
            }
            if(@($json.addons).Count -gt 200){Add-PcBrowserCoverage $Snapshot $path 'LIMIT' 'Firefox add-ons capped at 201.'}
        }else{Add-PcBrowserCoverage $Snapshot $path 'NOT FOUND' 'No stored add-on inventory.'}
    }catch{Add-PcBrowserCoverage $Snapshot $path 'UNKNOWN' $_.Exception.Message}
    Add-PcBrowserCoverage $Snapshot (Join-Path $Profile 'permissions.sqlite') 'UNKNOWN' 'Firefox per-site notification permissions are not parsed; SQLite is not opened.'
    Add-PcBrowserCoverage $Snapshot (Join-Path $Profile 'search.json.mozlz4') 'UNKNOWN' 'Compressed Firefox search configuration is not parsed. Legacy prefs alone do not establish the active search engine.'
}
function Open-PcBrowserPolicyBase($Hive,$View) {
    [Microsoft.Win32.RegistryKey]::OpenBaseKey($Hive,$View)
}
function Get-PcBrowserPolicies($Snapshot) {
    $policyNames=@('HomepageLocation','HomepageIsNewTabPage','RestoreOnStartup','RestoreOnStartupURLs','DefaultSearchProviderEnabled','DefaultSearchProviderName','DefaultSearchProviderSearchURL','ExtensionInstallForcelist','ExtensionInstallAllowlist','ExtensionInstallBlocklist','ExtensionSettings','NotificationsAllowedForUrls','NotificationsBlockedForUrls','DefaultNotificationsSetting','Homepage','SearchEngines','Extensions','Permissions','NewTabPage','DisableWebNotifications')
    foreach($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser,[Microsoft.Win32.RegistryHive]::LocalMachine)){
        foreach($view in @([Microsoft.Win32.RegistryView]::Registry64,[Microsoft.Win32.RegistryView]::Registry32)){
            foreach($browser in @(@('Chrome','Google\Chrome'),@('Edge','Microsoft\Edge'),@('Firefox','Mozilla\Firefox'))){
                $source="$hive/$view/SOFTWARE/Policies/$($browser[1])";$base=$null;$key=$null
                try{
                    Test-PcBrowserBudget $Snapshot
                    $base=Open-PcBrowserPolicyBase $hive $view
                    $key=$base.OpenSubKey(('SOFTWARE\Policies\'+$browser[1]),$false)
                    if(-not $key){Add-PcBrowserCoverage $Snapshot $source 'NOT FOUND' 'No policy key in this hive/view.';continue}
                    foreach($name in $policyNames){
                        if($key.GetValueNames() -contains $name){Add-PcBrowserFinding $Snapshot $browser[0] 'Policy' 'Policy' $name ($key.GetValue($name,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) $source 'REVIEW' 'Configured policy; enterprise management may be legitimate. Effective policy precedence is not resolved.'}
                        $sub=$key.OpenSubKey($name,$false)
                        if($sub){try{
                            foreach($valueName in @($sub.GetValueNames()|Select-Object -First 201)){Add-PcBrowserFinding $Snapshot $browser[0] 'Policy' 'Policy' ($name+'/'+$valueName) ($sub.GetValue($valueName,$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)) $source 'REVIEW' 'List policy; not proof of abuse.'}
                            if($sub.ValueCount -gt 200){Add-PcBrowserCoverage $Snapshot $source 'LIMIT' 'Policy list capped at 201 values.'}
                            if($sub.SubKeyCount){Add-PcBrowserCoverage $Snapshot ($source+'/'+$name) 'UNKNOWN' 'Nested policy subkeys are not expanded.'}
                        }finally{$sub.Dispose()}}
                    }
                    Add-PcBrowserCoverage $Snapshot $source 'READ' 'Allowlisted browser policies only; recommended policy subkeys and resultant policy precedence are not inspected.'
                }catch{Add-PcBrowserCoverage $Snapshot $source 'UNKNOWN' $_.Exception.Message}finally{if($key){$key.Dispose()};if($base){$base.Dispose()}}
            }
        }
    }
    Add-PcBrowserCoverage $Snapshot 'Firefox distribution/policies.json' 'UNKNOWN' 'Installation-specific Firefox policies.json is not inspected; registry policy coverage only.'
}
function Read-PcBrowserShortcut([string]$Path) {
    $shell=$null;$link=$null
    try{
        $shell=New-Object -ComObject WScript.Shell -ErrorAction Stop
        $link=$shell.CreateShortcut($Path)
        [pscustomobject]@{Target=$link.TargetPath;Arguments=$link.Arguments;WorkingDirectory=$link.WorkingDirectory}
    }finally{if($link -and [Runtime.InteropServices.Marshal]::IsComObject($link)){$null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($link)};if($shell -and [Runtime.InteropServices.Marshal]::IsComObject($shell)){$null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell)}}
}
function Get-PcBrowserShortcuts($Snapshot,[string[]]$Roots) {
    foreach($root in $Roots){
        $pending=[Collections.Generic.Queue[object]]::new();$pending.Enqueue([pscustomobject]@{Path=$root;Depth=0});$count=0
        try{
            if(-not (Test-PcBrowserSourceExists $root $root)){Add-PcBrowserCoverage $Snapshot $root 'NOT FOUND' 'Shortcut folder absent.';continue}
            while($pending.Count){
                $folder=$pending.Dequeue()
                foreach($item in @(Get-PcBrowserChildren $Snapshot $folder.Path $root 200)){
                    Test-PcBrowserBudget $Snapshot;$count++
                    if($count -gt 1000){throw 'Shortcut traversal capped at 1,000 entries per root.'}
                    if($item.PSIsContainer){if($folder.Depth -lt 4){$pending.Enqueue([pscustomobject]@{Path=$item.FullName;Depth=($folder.Depth+1)})}else{Add-PcBrowserCoverage $Snapshot $item.FullName 'SKIPPED' 'Shortcut recursion capped at four levels.'};continue}
                    if($item.Extension -ine '.lnk'){continue}
                    try{
                        $null=Assert-PcBrowserLocalPath $item.FullName $root
                        if($item.Length -gt 1MB){throw 'Shortcut exceeds 1 MiB.'}
                        $Snapshot.Files++;$link=Read-PcBrowserShortcut $item.FullName
                        $targetName=[IO.Path]::GetFileName([string]$link.Target)
                        if($targetName -notmatch '^(chrome|msedge|firefox)\.exe$' -and $item.BaseName -notmatch '(?i)chrome|edge|firefox'){continue}
                        $status=if($link.Arguments -or $targetName -notmatch '^(chrome|msedge|firefox)\.exe$'){'REVIEW'}else{'INFO'}
                        Add-PcBrowserFinding $Snapshot 'Shortcut' 'Current/public shell folders' 'Shortcut' $item.Name $link $item.FullName $status 'Review all arguments, URLs and unexpected targets; flags and URLs can be legitimate. No launch, Save or explicit Resolve is invoked; target identity is not verified. Pinned-taskbar shortcuts and other folders are not covered.'
                    }catch{Add-PcBrowserCoverage $Snapshot $item.FullName 'UNKNOWN' $_.Exception.Message}
                }
            }
            Add-PcBrowserCoverage $Snapshot $root 'READ' 'Existing local .lnk files only; no Save or launch operation.'
        }catch{Add-PcBrowserCoverage $Snapshot $root 'UNKNOWN' $_.Exception.Message}
    }
}
function Get-PcBrowserInspection {
    param([string]$UserRoot=$env:USERPROFILE,[string]$LocalRoot=$env:LOCALAPPDATA,[string]$RoamingRoot=$env:APPDATA,[switch]$SkipSystemSources)
    $snapshot=New-PcBrowserSnapshot $UserRoot
    foreach($browser in @(@('Chrome','Google/Chrome/User Data'),@('Edge','Microsoft/Edge/User Data'))){
        $path=Join-Path $LocalRoot $browser[1]
        try{
            if(-not (Test-PcBrowserSourceExists $path $UserRoot)){Add-PcBrowserCoverage $snapshot $path 'NOT FOUND' 'Default browser data directory absent. Portable/custom roots are not searched.';continue}
            foreach($profile in @(Get-PcBrowserChildren $snapshot $path $UserRoot 30|Where-Object {$_.PSIsContainer -and ($_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$')})){
                Read-PcChromiumProfile $snapshot $browser[0] $profile.FullName $UserRoot
            }
        }catch{Add-PcBrowserCoverage $snapshot $path 'UNKNOWN' $_.Exception.Message}
    }
    $firefoxRoot=Join-Path $RoamingRoot 'Mozilla/Firefox';$ini=Join-Path $firefoxRoot 'profiles.ini'
    try{
        if(Test-PcBrowserSourceExists $ini $UserRoot){
            $text=Read-PcBrowserText $snapshot $ini $UserRoot;$profiles=@();$section=@{}
            foreach($line in @(($text -split '\r?\n')+'[END]')){
                if($line -match '^\s*\['){if($section.Path){$profiles+=,$section};$section=@{}}
                elseif($line -match '^(Path|IsRelative)=(.*)$'){$section[$Matches[1]]=$Matches[2]}
            }
            foreach($profile in @($profiles|Select-Object -First 20)){
                $path=if($profile.IsRelative -eq '1'){Join-Path $firefoxRoot $profile.Path}else{$profile.Path}
                try{$full=Assert-PcBrowserLocalPath $path $UserRoot;Read-PcFirefoxProfile $snapshot $full $UserRoot}catch{Add-PcBrowserCoverage $snapshot $path 'UNKNOWN' $_.Exception.Message}
            }
            if($profiles.Count -gt 20){Add-PcBrowserCoverage $snapshot $ini 'LIMIT' 'Firefox profiles capped at 20.'}
        }else{Add-PcBrowserCoverage $snapshot $ini 'NOT FOUND' 'No default Firefox profiles.ini; portable/custom roots are not searched.'}
    }catch{Add-PcBrowserCoverage $snapshot $ini 'UNKNOWN' $_.Exception.Message}
    if(-not $SkipSystemSources){
        Get-PcBrowserPolicies $snapshot
        $roots=@('Desktop','Programs','CommonDesktopDirectory','CommonPrograms'|ForEach-Object {[Environment]::GetFolderPath($_)}|Where-Object {$_}|Select-Object -Unique)
        Get-PcBrowserShortcuts $snapshot $roots
    }else{Add-PcBrowserCoverage $snapshot 'Policies/shortcuts' 'SKIPPED' 'System sources explicitly skipped.'}
    $snapshot.Watch.Stop();$snapshot.PSObject.Properties.Remove('Watch');$snapshot
}
function Start-PcBrowserInspection {
    Write-Host ('Inspecting browser settings for '+[Environment]::UserName+' (read only)...') -ForegroundColor Cyan
    $snapshot=Get-PcBrowserInspection;$state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $snapshot.Results.Count;$i++){
            $row=$snapshot.Results[$i]
            [pscustomobject]@{
                Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($row.Status+' | '+$row.Browser+' | '+$row.Kind+' | '+$row.Name))
                Detail=@((ConvertTo-PcBrowserDisplayText ($row.Profile+' | '+$row.Value)));SearchText=($row.Source+' '+$row.Detail);Data=$row
                LabelParts=@([pscustomobject]@{Text=($row.Status+' | ');Color=$(if($row.Status -eq 'REVIEW'){'Yellow'}else{'Cyan'})},[pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText ($row.Browser+' | '+$row.Kind+' | '+$row.Name));Color='White'})
            }
        })
        $choice=Show-PcMenu -Title 'Windows > Security > Browser inspection' -Items $items -State $state -Filterable -DetailLines 1 -HeaderLines @(("Account: $($snapshot.Account) | Computer: $($snapshot.Computer)"),("Findings: $($items.Count) | Bounded collection complete: $($snapshot.Complete)"),'REVIEW is a review cue, not a malware verdict. Current account; custom roots and runtime overrides may be omitted.') -Commands @{E='Export JSON/CSV';C='Coverage and limitations'}
        switch($choice.Action){
            'Back'{return}
            'Select'{Show-PcBrowserEvidence $choice.Item.Data 'Browser evidence'}
            'Command'{switch($choice.Command){'E'{try{Export-PcSearchResults $snapshot}catch{Write-Warning $_.Exception.Message};Wait-PcMenuReturn}'C'{Show-PcBrowserEvidence ([pscustomobject]@{Note=$snapshot.Note;Coverage=($snapshot.Coverage|ConvertTo-Json -Depth 4)}) 'Browser inspection coverage'}}}
        }
    }
}
