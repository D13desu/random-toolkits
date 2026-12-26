$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')
function Assert($Value,[string]$Message){if(-not $Value){throw ('FAIL: '+$Message)};Write-Host ('PASS: '+$Message)}
function Write-Fixture([string]$Path,[string]$Text){$null=[IO.Directory]::CreateDirectory((Split-Path $Path -Parent));[IO.File]::WriteAllText($Path,$Text,[Text.UTF8Encoding]::new($false))}
$root=Join-Path ([IO.Path]::GetTempPath()) ('browser-test-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
try{
    $local=Join-Path $root 'Local';$roaming=Join-Path $root 'Roaming'
    $chrome=Join-Path $local 'Google/Chrome/User Data/Default'
    $edge=Join-Path $local 'Microsoft/Edge/User Data/Profile 1'
    $firefox=Join-Path $roaming 'Mozilla/Firefox/Profiles/test.default'
    $id='abcdefghijklmnopabcdefghijklmnop'
    Write-Fixture (Join-Path $chrome 'Preferences') ('{"homepage":"https://home.example.test/","session":{"restore_on_startup":4,"startup_urls":["https://startup.example.test/"]},"default_search_provider":{"name":"Example","search_url":"https://search.example.test/?q={searchTerms}"},"profile":{"content_settings":{"exceptions":{"notifications":{"https://ads.example.test:443,*":{"setting":1},"https://blocked.example.test:443,*":{"setting":2}}}}},"extensions":{"settings":{"'+$id+'":{"state":0,"path":"Extensions/test","manifest":{"name":"Example extension","version":"1.0","permissions":["tabs"]}}}},"unrelated_secret":"DO-NOT-COLLECT-THIS"}')
    Write-Fixture (Join-Path $chrome 'Secure Preferences') ('{"extensions":{"settings":{"'+$id+'":{"state":1,"manifest":{"name":"Secure metadata","version":"2.0"}}}}}')
    Write-Fixture (Join-Path $chrome ('Extensions/'+$id+'/1.0/manifest.json')) '{"name":"__MSG_name__","version":"1.0","permissions":["tabs"],"host_permissions":["https://*.example.test/*"]}'
    Write-Fixture (Join-Path $chrome ('Extensions/'+$id+'/2.0/manifest.json')) '{"name":"__MSG_name__","version":"2.0"}'
    Write-Fixture (Join-Path $edge 'Preferences') '{broken-json'
    Write-Fixture (Join-Path $roaming 'Mozilla/Firefox/profiles.ini') "[Profile0]`nName=test`nIsRelative=1`nPath=Profiles/test.default`n[Profile1]`nIsRelative=1`nPath=../../../../outside-profile`n"
    Write-Fixture (Join-Path $firefox 'prefs.js') 'user_pref("browser.startup.homepage", "https://firefox.example.test/");'
    Write-Fixture (Join-Path $firefox 'user.js') "user_pref(`"browser.startup.page`", 1);`nuser_pref(`"browser.startup.homepage`", doNotExecute());`nuser_pref(`"unrelated.secret`", `"DO-NOT-COLLECT-THIS`" );"
    Write-Fixture (Join-Path $firefox 'extensions.json') '{"addons":[{"id":"test@example.test","version":"1","active":true,"signedState":2,"defaultLocale":{"name":"Firefox Example"},"userPermissions":{"permissions":["tabs"]}}]}'
    $originalHash=(Get-FileHash -LiteralPath (Join-Path $chrome 'Preferences')).Hash
    $snapshot=Get-PcBrowserInspection -UserRoot $root -LocalRoot $local -RoamingRoot $roaming -SkipSystemSources
    Assert ((Get-FileHash -LiteralPath (Join-Path $chrome 'Preferences')).Hash -eq $originalHash) 'Inspection does not alter source preferences'
    Assert (@($snapshot.Results|Where-Object {$_.Kind -eq 'Setting' -and $_.Name -eq 'homepage' -and $_.Value -eq 'https://home.example.test/'}).Count -eq 1) 'Stored homepage is collected from a synthetic profile'
    Assert (@($snapshot.Results|Where-Object {$_.Kind -eq 'Notification' -and $_.Status -eq 'REVIEW' -and $_.Value -eq 'Allow'}).Count -eq 1) 'Allowed notification origins receive a review cue'
    Assert (@($snapshot.Results|Where-Object {$_.Kind -eq 'Notification' -and $_.Value -eq 'Block'}).Count -eq 1) 'Blocked notification origins stay distinct'
    Assert (@($snapshot.Results|Where-Object Kind -eq 'Extension preference').Count -eq 3) 'Preference metadata from both Chromium files and Firefox is preserved'
    Assert (@($snapshot.Results|Where-Object Kind -eq 'Extension files').Count -eq 2) 'All inspected on-disk extension versions are reported without claiming enabled state'
    Assert (($snapshot.Results|ConvertTo-Json -Depth 8) -notmatch 'DO-NOT-COLLECT-THIS') 'Unrelated preference values are not collected'
    Assert (@($snapshot.Coverage|Where-Object {$_.Source -like '*Profile 1*Preferences' -and $_.Status -eq 'UNKNOWN'}).Count -eq 1) 'Malformed Edge JSON is explicitly unknown while Chrome findings survive'
    Assert (@($snapshot.Results|Where-Object {$_.Browser -eq 'Firefox' -and $_.Value -like '*Unparsed literal*'}).Count -eq 1) 'Firefox JavaScript is never evaluated'
    Assert (@($snapshot.Coverage|Where-Object {$_.Detail -match 'outside the stated'}).Count -eq 1) 'profiles.ini traversal cannot escape the current-account boundary'
    Assert (@($snapshot.Coverage|Where-Object Source -like '*permissions.sqlite').Count -eq 1 -and -not $snapshot.Complete) 'Unsupported Firefox permissions prevent a misleading complete result'
    Assert ($snapshot.Note -match 'not proof of a clean browser' -and $snapshot.Results[0].Source) 'Findings preserve sources and coverage caveats'

    $oversize=Join-Path $root 'oversize.json';Write-Fixture $oversize ('x'*(4MB+1))
    $failed=$false;try{Read-PcBrowserText (New-PcBrowserSnapshot $root) $oversize $root}catch{$failed=$true}
    Assert $failed 'Oversized profile files are refused before JSON parsing'
    $relativeFailed=$false;try{Assert-PcBrowserLocalPath 'relative/path' $root}catch{$relativeFailed=$true};Assert $relativeFailed 'Relative source paths are rejected'
    $uncFailed=$false;try{Assert-PcBrowserLocalPath '\\server\share\prefs' $root}catch{$uncFailed=$true};Assert $uncFailed 'UNC sources are rejected'
    $script:ExistenceProbes=0
    function Test-Path {param($LiteralPath,$ErrorAction);$script:ExistenceProbes++;throw 'Unexpected filesystem probe'}
    $failed=$false;try{Test-PcBrowserSourceExists '\\server\share\prefs' $root}catch{$failed=$true}
    Remove-Item Function:\Test-Path
    Assert ($failed -and $script:ExistenceProbes -eq 0) 'UNC sources are rejected before probing their existence'
    $junction=Join-Path $root 'linked-profile'
    $kind=if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT){'Junction'}else{'SymbolicLink'}
    $null=New-Item -ItemType $kind -Path $junction -Target $chrome -ErrorAction Stop
    $failed=$false;try{Assert-PcBrowserLocalPath (Join-Path $junction 'Preferences') $root}catch{$failed=$true};Assert $failed 'Reparse-point ancestors are rejected before file reads'
    [IO.Directory]::Delete($junction)
    $budget=New-PcBrowserSnapshot $root;$budget.Files=1000
    $failed=$false;try{Read-PcBrowserText $budget (Join-Path $chrome 'Preferences') $root}catch{$failed=$true};Assert $failed 'Read budget is enforced'
    $cap=New-PcBrowserSnapshot $root;Add-PcBrowserFinding $cap Chrome Default Setting Long ('a'*17000) fixture
    Assert (-not $cap.Complete -and $cap.Results[0].Value.EndsWith('[TRUNCATED]')) 'Oversized findings are marked truncated'

    $links=Join-Path $root 'Desktop';Write-Fixture (Join-Path $links 'Chrome.lnk') 'synthetic, never executed'
    Write-Fixture (Join-Path $links 'notes.txt') 'not a shortcut'
    $script:ShortcutReads=0
    function Read-PcBrowserShortcut($Path){$script:ShortcutReads++;[pscustomobject]@{Target='C:\Browser\chrome.exe';Arguments='--load-extension=C:\Test https://ads.example.test/';WorkingDirectory='C:\Browser'}}
    $shortcuts=New-PcBrowserSnapshot $root;Get-PcBrowserShortcuts $shortcuts @($links)
    Assert ($script:ShortcutReads -eq 1 -and $shortcuts.Results[0].Status -eq 'REVIEW' -and $shortcuts.Results[0].Value -match 'load-extension') 'Only .lnk files are inspected and browser arguments remain reviewable'

    # Permission failures and source errors must not be interpreted as clean empty output.
    function Read-PcBrowserShortcut($Path){throw 'Synthetic access denied'}
    $denied=New-PcBrowserSnapshot $root;Get-PcBrowserShortcuts $denied @($links)
    Assert (-not $denied.Complete -and @($denied.Coverage|Where-Object Detail -match 'Synthetic access denied').Count -eq 1) 'Shortcut access failures become incomplete coverage'
    $script:PolicyWrites=0;$script:PolicyDisposals=0
    function Open-PcBrowserPolicyBase($Hive,$View){
        $base=[pscustomobject]@{}
        $base|Add-Member ScriptMethod OpenSubKey {
            param($Path,$Writable)
            if($Writable){$script:PolicyWrites++}
            if($Path -notlike '*Google\Chrome'){return $null}
            $key=[pscustomobject]@{}
            $key|Add-Member ScriptMethod GetValueNames {@('HomepageLocation','UnrelatedSecret')}
            $key|Add-Member ScriptMethod GetValue {param($Name,$Default,$Options);'https://managed.example.test/'}
            $key|Add-Member ScriptMethod OpenSubKey {
                param($Name,$Writable)
                if($Writable){$script:PolicyWrites++}
                if($Name -ne 'ExtensionInstallForcelist'){return $null}
                $sub=[pscustomobject]@{ValueCount=1;SubKeyCount=0}
                $sub|Add-Member ScriptMethod GetValueNames {@('1')}
                $sub|Add-Member ScriptMethod GetValue {param($Name,$Default,$Options);'abcdefghijklmnopabcdefghijklmnop;https://updates.example.test/'}
                $sub|Add-Member ScriptMethod Dispose {$script:PolicyDisposals++}
                $sub
            }
            $key|Add-Member ScriptMethod Dispose {$script:PolicyDisposals++}
            $key
        }
        $base|Add-Member ScriptMethod Dispose {$script:PolicyDisposals++}
        $base
    }
    $policies=New-PcBrowserSnapshot $root;Get-PcBrowserPolicies $policies
    Assert (@($policies.Results|Where-Object Name -eq HomepageLocation).Count -eq 4) 'Both hives and registry views retain observed browser policies'
    Assert (@($policies.Results|Where-Object Name -eq 'ExtensionInstallForcelist/1').Count -eq 4) 'Forced extension list values are preserved as review cues'
    Assert (@($policies.Results|Where-Object Name -eq UnrelatedSecret).Count -eq 0) 'Unrelated registry values are excluded'
    Assert ($script:PolicyWrites -eq 0 -and $script:PolicyDisposals -eq 20) 'Registry handles are opened read-only and disposed'

    $script:MenuReads=0;$script:Details=$null
    function Show-PcMenu {param($Title,$Items,$State,[switch]$Filterable,$DetailLines,$HeaderLines,$Commands);Assert ($HeaderLines.Count -eq 3) 'Inspection headers occupy three physical menu rows';$script:MenuReads++;if($script:MenuReads -eq 1){[pscustomobject]@{Action='Select';Item=$Items[0]}}else{[pscustomobject]@{Action='Back'}}}
    function Get-PcBrowserInspection {$snapshot}
    function Show-PcListDetails($Row,$Title){$script:Details=$Row}
    Start-PcBrowserInspection
    Assert ($script:Details.Source -eq $snapshot.Results[0].Source -and $script:Details.Value -eq $snapshot.Results[0].Value) 'Selecting a finding opens its complete source and value'
    Show-PcBrowserEvidence ([pscustomobject]@{Value=('hostile'+[char]27+'[2J')}) 'Fixture'
    Assert ($script:Details.Value -eq 'hostile\u001b[2J') 'Details escape terminal control characters in untrusted metadata'
    Assert ((ConvertTo-PcBrowserDisplayText ('hostile'+[char]0x9b+'2J')) -eq 'hostile\u009b2J') 'C1 terminal controls are also escaped'

    $published=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/Windows-Toolkit.ps1'))
    $module=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Browser-Inspection.ps1'))
    $embedded=($published -split '# BEGIN BROWSER INSPECTION',2)[1] -split '# END BROWSER INSPECTION',2
    Assert ($embedded[0].Replace("`r`n","`n").Trim() -ceq $module.Replace("`r`n","`n").Trim()) 'Published browser module matches maintained source'
    Assert ($published -match "Id='security-browser'.+Action=\{Start-PcBrowserInspection\}") 'Browser inspection is wired into Windows Security'
    $tokens=$null;$errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseInput($published,[ref]$tokens,[ref]$errors)
    Assert ($errors.Count -eq 0) 'Assembled toolkit syntax is valid'
    $export=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Export-PcSearchResults'},$true)
    . ([scriptblock]::Create($export.Extent.Text))
    $script:ExportInputs=[Collections.Generic.Queue[string]]::new()
    function Read-PcInput($Prompt){$script:ExportInputs.Dequeue()}
    $out=Join-Path $root 'browser-report.json'
    $script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out);Export-PcSearchResults $snapshot
    $saved=[IO.File]::ReadAllText($out)|ConvertFrom-Json
    Assert ($saved.Results.Count -eq $snapshot.Results.Count -and $saved.Coverage.Count -eq $snapshot.Coverage.Count -and -not $saved.Complete) 'Existing JSON exporter preserves browser findings, coverage and incomplete status'
    $script:ExportInputs.Enqueue('JSON');$script:ExportInputs.Enqueue($out);$failed=$false
    try{Export-PcSearchResults $snapshot}catch{$failed=$true};Assert $failed 'Browser report export refuses to overwrite an existing report'
    $csv=Join-Path $root 'browser-report.csv';$cap.Results[0].Name='=formula'
    $script:ExportInputs.Enqueue('CSV');$script:ExportInputs.Enqueue($csv);Export-PcSearchResults $cap
    Assert ([IO.File]::ReadAllText($csv).Contains("'=formula")) 'Existing CSV exporter neutralises formula-like browser metadata'
}finally{Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue}
Write-Output 'All browser inspection tests passed; synthetic profiles only.'
