$ErrorActionPreference='Stop'
$root=Join-Path $PSScriptRoot '../dfir-win'
$path=Join-Path $root 'DFIR-Toolkit.ps1'
$text=[IO.File]::ReadAllText($path)
$version=(Get-Content (Join-Path $root 'VERSION') -Raw).Trim()
if($version -notmatch '^\d+\.\d+\.\d+$'){throw 'Invalid DFIR version'}
$text=[regex]::Replace($text,"(?m)^\`$script:DfirToolkitVersion='[^']+'",{param($m) "`$script:DfirToolkitVersion='$version'"})
$rules=[IO.File]::ReadAllText((Join-Path $root 'rules/nemesiis.json')).Trim()
$null=$rules | ConvertFrom-Json
$sections=[ordered]@{
    'RULES'=("`$script:DfirRules=@'`n"+$rules+"`n'@ | ConvertFrom-Json")
    'MENU ENGINE'=([IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/Menu-Engine.ps1')))
    'COLLECTORS'=((@('Triage','Activity','Persistence','Evidence') | ForEach-Object {[IO.File]::ReadAllText((Join-Path $root ('modules/'+$_+'.ps1'))).TrimEnd()}) -join "`n")
}
foreach($name in $sections.Keys){
    $start='# BEGIN DFIR '+$name;$end='# END DFIR '+$name
    $pattern='(?s)'+[regex]::Escape($start)+'.*?'+[regex]::Escape($end)
    if([regex]::Matches($text,$pattern).Count -ne 1){throw "Missing/duplicate section $name"}
    $replacement=$start+"`n"+$sections[$name].TrimEnd()+"`n"+$end
    $text=[regex]::Replace($text,$pattern,[Text.RegularExpressions.MatchEvaluator]{param($m) $replacement})
}
$tokens=$null;$errors=$null
$null=[Management.Automation.Language.Parser]::ParseInput($text,[ref]$tokens,[ref]$errors)
if($errors.Count){throw ($errors -join "`n")}
[IO.File]::WriteAllText($path,$text,[Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText((Join-Path $root 'index.html'),$text,[Text.UTF8Encoding]::new($false))
Write-Output 'DFIR toolkit and published endpoint synchronized.'
