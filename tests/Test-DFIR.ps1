$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../dfir-win/DFIR-Toolkit.ps1') -NoMenu
function Assert($Condition,[string]$Message){if(-not $Condition){throw $Message}}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dfir-test-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $temp
try{
    $rules=$script:DfirRules
    $p=Get-DfirIisPatchAssessment '10.0.26100.10251' 1 $rules 'Present'
    Assert ($p.Status -eq 'At/above fixed OS build') 'Client build mapping failed'
    $p=Get-DfirIisPatchAssessment '10.0.26100.10251' 3 $rules 'Present'
    Assert ($p.Status -eq 'Below fixed OS build') 'Server 2025 must use its own build threshold'
    $p=Get-DfirIisPatchAssessment '10.0.26100.34034' 3 $rules 'Present'
    Assert ($p.Status -eq 'At/above fixed OS build') 'Server fixed build boundary failed'
    foreach($case in @(@('10.0.99999.0',1),@('invalid',1),@('10.0.26100.34034',0))){
        Assert ((Get-DfirIisPatchAssessment $case[0] $case[1] $rules 'Present').Status -eq 'Unknown') 'Unsupported build/product must remain unknown'
    }
    Assert ((Get-DfirIisPatchAssessment '' 0 $rules 'Absent').Status -eq 'Not detected') 'Missing IIS is not a clean verdict'
    Assert (@(Get-DfirRequestReasons '/normal/page?x=hello' 'Browser').Count -eq 0) 'Normal request flagged'
    Assert (@(Get-DfirRequestReasons '/%252e%252e%252fweb.config' '').Count -eq 1) 'Double encoding traversal missed'
    Assert (@(Get-DfirRequestReasons '/?x=cmd.exe' 'NemesIIS-test').Count -eq 2) 'Request markers missed'
    # Lines spanning buffer boundaries, CRLF and final lines without a newline.
    $text=('a'*8191)+"`r`n"+('b'*9000)+"`nlast"
    $reader=[IO.StringReader]::new($text)
    try{
        $state=@{Reader=$reader;Buffer=(New-Object char[] 8192);Chunk='';Offset=0}
        Assert ((Read-DfirBoundedLine $state).Text.Length -eq 8191) 'Split CRLF line failed'
        Assert ((Read-DfirBoundedLine $state).Text.Length -eq 9000) 'Multi-buffer line failed'
        Assert ((Read-DfirBoundedLine $state).Text -eq 'last') 'Final unterminated line lost'
        Assert (-not (Read-DfirBoundedLine $state).HasLine) 'EOF handling failed'
    }finally{$reader.Dispose()}
    $log=Join-Path $temp 'u_ex.log'
    @'
#Software: Microsoft Internet Information Services
#Fields: date time c-ip cs-method cs-uri-stem cs-uri-query sc-status cs(User-Agent)
2026-12-01 01:00:00 192.0.2.1 GET /cmd.exe - 404 Browser
2026-12-12 01:00:00 192.0.2.1 GET /normal - 200 Browser
2026-12-12 01:01:00 192.0.2.2 GET /%252e%252e%252fweb.config - 404 NemesIIS-test
#Fields: date time cs-uri-stem c-ip cs-method sc-status
2026-12-12 01:02:00 /cmd.exe 192.0.2.3 POST 500
bad row
'@ | Set-Content -LiteralPath $log -Encoding UTF8
    $since=[datetime]'2026-12-10T00:00:00Z';$deadline=[datetime]::UtcNow.AddMinutes(2)
    $scan=Read-DfirIisLog $log $since $deadline
    Assert ($scan.Findings.Count -eq 2) 'Time filtering / W3C field reorder failed'
    Assert ($scan.Coverage.Status -eq 'Partial') 'Malformed input must reduce coverage'
    Assert ($scan.Findings[1].Evidence -match '192.0.2.3') 'W3C column mapping failed'
    Assert ($scan.Findings[0].TimeUtc.EndsWith('Z')) 'UTC timestamps required'
    $scan=Read-DfirIisLog $log $since $deadline -MaxFindings 1
    Assert ($scan.Findings.Count -eq 1 -and $scan.Coverage.Status -eq 'Limited') 'Finding cap must be visible'
    Assert ((Read-DfirIisLog $log $since ([datetime]::UtcNow.AddSeconds(-1))).Coverage.Status -eq 'Limited') 'Deadline not enforced'
    Assert ((Read-DfirIisLog $log $since $deadline -MaxBytes 1).Coverage.Status -eq 'Skipped') 'Byte limit not enforced'
    Assert ((Read-DfirIisLog $log $since $deadline -MaxLines 2).Coverage.Status -eq 'Limited') 'Line limit not enforced'
    Assert ((Read-DfirIisLog (Join-Path $temp 'missing.log') $since $deadline).Coverage.Status -eq 'Unavailable') 'Missing log not reported'
    ('x'*65537) | Set-Content -LiteralPath $log
    Assert ((Read-DfirIisLog $log $since $deadline).Coverage.Status -eq 'Limited') 'Oversized line not bounded'
    Assert ((Get-DfirBoundedFiles '\\server\share' $deadline).Coverage.Status -eq 'Unavailable') 'UNC scanning should be excluded'
    if($env:OS -eq 'Windows_NT'){
        $files=Get-DfirBoundedFiles $temp $deadline -MaxEntries 1
        Assert ($files.Coverage.Read -le 2) 'Discovery entry cap exceeded'
    }
    # Mock event APIs: no Windows logs or host data accessed in this test.
    function Get-WinEvent {
        param($ListLog,$LogName,$FilterHashtable,$MaxEvents,[switch]$Oldest)
        if($ListLog){
            if($ListLog -match 'Sysmon'){throw 'Not installed'}
            if($ListLog -match 'TaskScheduler'){return [pscustomobject]@{IsEnabled=$false}}
            return [pscustomobject]@{IsEnabled=$true}
        }
        if($Oldest){return [pscustomobject]@{TimeCreated=[datetime]'2026-12-11T00:00:00Z'}}
        $evt=[pscustomobject]@{Id=4688;RecordId=42;TimeCreated=[datetime]'2026-12-12T01:00:00Z'}
        $evt | Add-Member ScriptMethod ToXml {'<Event><EventData><Data Name="ParentProcessName">C:\Windows\System32\inetsrv\w3wp.exe</Data><Data Name="NewProcessName">C:\Windows\System32\cmd.exe</Data></EventData></Event>'}
        return $evt
    }
    $events=Get-DfirEventEvidence $since
    Assert (@($events.Findings | Where-Object Kind -eq 'Process').Count -eq 1) 'IIS worker child process evidence missed'
    Assert (@($events.Coverage | Where-Object Status -eq 'Limited').Count -gt 0) 'Retention gap not surfaced'
    Assert (@($events.Coverage | Where-Object Status -eq 'Disabled').Count -eq 1) 'Disabled log not surfaced'
    Assert (@($events.Coverage | Where-Object Status -eq 'Unavailable').Count -eq 1) 'Missing source not surfaced'
    # Stub collection to verify a complete report retains coverage, provenance and no false clean verdict.
    function Get-DfirHostSnapshot {[pscustomobject]@{Inventory=[pscustomobject]@{OS=@([pscustomobject]@{ProductType=1});IisService=@()};Coverage=@(New-DfirCoverage 'IisService' 'Absent' 'Not installed')}}
    function Get-DfirIisPaths {[pscustomobject]@{LogRoots=@();WebRoots=@();Coverage=@(New-DfirCoverage 'IIS discovery' 'Unavailable' 'No config')}}
    function Get-ItemProperty {throw 'Registry unavailable in fixture'}
    $report=Invoke-DfirNemesIis -SinceUtc $since
    Assert ($report.Patch.DotNet.Status -eq 'Manual verification required') 'Unvalidated .NET mapping must not yield patched verdict'
    Assert ($report.RuleVersion -eq $rules.RuleVersion -and $report.References.Count -eq 2) 'Rule provenance missing'
    Assert ($report.IisPresence -eq 'Absent') 'IIS applicability status failed'
    Assert (@($report.Coverage | Where-Object Source -eq 'OS revision').Count -eq 1) 'OS revision error must be retained'
    $report.Findings=@(New-DfirFinding 'Fixture' 'Synthetic evidence' 'fixture.log' '2026-12-12T01:00:00Z' 'No real client data')
    $bundle=Export-DfirBundle $report $temp
    Assert (Test-Path -LiteralPath $bundle.Zip) 'ZIP not created'
    Assert ((Get-FileHash $bundle.Zip -Algorithm SHA256).Hash -eq $bundle.SHA256) 'ZIP hash mismatch'
    $manifest=Get-Content (Join-Path $bundle.Directory 'manifest.json') -Raw | ConvertFrom-Json
    Assert (@($manifest).Count -eq 2) 'Manifest must cover report and readme'
    foreach($entry in $manifest){Assert ((Get-FileHash (Join-Path $bundle.Directory $entry.File) -Algorithm SHA256).Hash -eq $entry.SHA256) 'Manifest hash mismatch'}
    $saved=Get-Content (Join-Path $bundle.Directory 'report.json') -Raw | ConvertFrom-Json
    Assert ($saved.Findings[0].Evidence -eq 'No real client data' -and $saved.Coverage.Count -gt 0) 'Export lost evidence/coverage'
    $second=Export-DfirBundle $report $temp
    Assert ($second.Directory -ne $bundle.Directory) 'Exports must never overwrite an existing case'
    $zip=[IO.Compression.ZipFile]::OpenRead($bundle.Zip)
    try{Assert (@($zip.Entries).Count -eq 3) 'ZIP contains unexpected or missing entries'}finally{$zip.Dispose()}
    $endpoint=Join-Path $PSScriptRoot '../dfir-win/index.html'
    Assert ((Get-FileHash $endpoint).Hash -eq (Get-FileHash (Join-Path $PSScriptRoot '../dfir-win/DFIR-Toolkit.ps1')).Hash) 'Published endpoint drift'
    Write-Output 'DFIR tests passed: W3C parsing, limits, patch boundaries, source gaps, report provenance and bundle integrity.'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
