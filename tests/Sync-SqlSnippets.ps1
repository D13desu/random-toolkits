$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$registryPath = Join-Path $repoRoot 'sql-query/sql/snippets.ps1'
$sqlRoot = Join-Path $repoRoot 'sql-query/sql'

$knownCategories = @('users', 'health', 'performance', 'maintenance', 'connections', 'troubleshooting')

function ConvertTo-PcSqlSingleQuotedLiteral {
    # Single-quoted PowerShell string literal (doubles embedded quotes).
    param([AllowNull()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    return "'" + ($Value -replace "'", "''") + "'"
}

# --- Load and validate the registry ---
$snippets = @(. $registryPath)
if (-not $snippets -or $snippets.Count -eq 0) { throw 'SQL snippet registry is empty.' }

$ids = @{}
foreach ($snippet in $snippets) {
    $id = [string]$snippet.Id
    if ([string]::IsNullOrWhiteSpace($id)) { throw 'SQL snippet has an empty Id.' }
    if ($id -notmatch '^[a-z0-9-]+$') { throw "Invalid snippet Id (lowercase-kebab expected): $id" }
    if ($ids.ContainsKey($id)) { throw "Duplicate snippet Id: $id" }
    $ids[$id] = $true

    if ([string]::IsNullOrWhiteSpace([string]$snippet.Title)) { throw "Snippet $id has no Title." }
    if ([string]::IsNullOrWhiteSpace([string]$snippet.Description)) { throw "Snippet $id has no Description." }
    foreach ($field in @('Scope', 'Permissions', 'Compatibility', 'Cost')) {
        if ([string]::IsNullOrWhiteSpace([string]$snippet.$field)) { throw "Snippet $id has no $field metadata." }
    }
    if ([string]$snippet.Cost -notin @('Light', 'Moderate', 'Heavy')) { throw "Snippet $id has invalid Cost '$($snippet.Cost)'." }
    $category = [string]$snippet.Category
    if ($category -notin $knownCategories) { throw "Snippet $id has unknown Category '$category'." }
    $type = [string]$snippet.Type
    if ($type -notin @('READ-ONLY', 'MODIFICATION')) { throw "Snippet $id has invalid Type '$type'." }

    $sqlFile = [string]$snippet.SqlFile
    if ([string]::IsNullOrWhiteSpace($sqlFile)) { throw "Snippet $id has no SqlFile." }
    $expectedSqlFile = "$category/$id.sql"
    if ($sqlFile.Replace('\', '/') -cne $expectedSqlFile) { throw "Snippet $id SqlFile must be '$expectedSqlFile'." }
    $sqlPath = Join-Path $sqlRoot $sqlFile
    $resolvedSqlPath = [IO.Path]::GetFullPath($sqlPath)
    if (-not $resolvedSqlPath.StartsWith(([IO.Path]::GetFullPath($sqlRoot) + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)) {
        throw "Snippet $id SQL file escapes sql-query/sql: $sqlFile"
    }
    if (-not [IO.File]::Exists($sqlPath)) { throw "Snippet $id references missing SQL file: $sqlFile" }

    $parameters = @($snippet.Parameters)
    $paramNames = @{}
    foreach ($parameter in $parameters) {
        $name = [string]$parameter.Name
        if ([string]::IsNullOrWhiteSpace($name)) { throw "Snippet $id has a parameter with no Name." }
        if ($paramNames.ContainsKey($name)) { throw "Snippet $id has duplicate parameter '$name'." }
        $paramNames[$name] = $true
        $kind = if ($parameter.Kind) { [string]$parameter.Kind } else { 'Identifier' }
        if ($kind -notin @('Identifier', 'Literal', 'Integer', 'Decimal', 'Enum')) { throw "Snippet $id parameter '$name' has invalid Kind '$kind'." }
        if ($kind -eq 'Enum' -and @($parameter.AllowedValues).Count -eq 0) { throw "Snippet $id enum parameter '$name' has no AllowedValues." }
    }

    $sql = [IO.File]::ReadAllText($sqlPath)
    $tokenSet = @{}
    foreach ($match in [regex]::Matches($sql, '\{\{([A-Za-z][A-Za-z0-9]*)\}\}')) {
        $tokenSet[[string]$match.Groups[1].Value] = $true
    }
    foreach ($token in $tokenSet.Keys) {
        if (-not $paramNames.ContainsKey($token)) { throw "Snippet $id uses undeclared parameter token '{{$token}}'." }
    }
    foreach ($paramName in $paramNames.Keys) {
        if (-not $tokenSet.ContainsKey($paramName)) { throw "Snippet $id declares parameter '$paramName' that does not appear in the SQL." }
    }
    $unresolved = [regex]::Matches($sql, '\{\{.*?\}\}')
    foreach ($token in $unresolved) {
        if ($token.Value -notmatch '^\{\{[A-Za-z][A-Za-z0-9]*\}\}$') { throw "Snippet $id has malformed parameter token '$($token.Value)'." }
    }
    $withoutValidTokens = [regex]::Replace($sql, '\{\{[A-Za-z][A-Za-z0-9]*\}\}', '')
    if ($withoutValidTokens.Contains('{{') -or $withoutValidTokens.Contains('}}')) { throw "Snippet $id has an incomplete or malformed parameter token." }
}

$registeredFiles = @($snippets | ForEach-Object { ([string]$_.SqlFile).Replace('\', '/') })
$orphanedFiles = @(Get-ChildItem -LiteralPath $sqlRoot -Recurse -Filter '*.sql' -File | ForEach-Object {
    $_.FullName.Substring(([IO.Path]::GetFullPath($sqlRoot)).Length + 1).Replace('\', '/')
} | Where-Object { $_ -notin $registeredFiles })
if ($orphanedFiles.Count) { throw "Unregistered SQL files: $($orphanedFiles -join ', ')" }

# Generate a static ES module; the browser never loads PowerShell or contacts SQL Server.
$catalog=@(foreach($snippet in $snippets){
    $entry=[ordered]@{}
    foreach($name in @('Id','Title','Category','Description','Type','Scope','Permissions','Compatibility','Cost','Docs','SqlFile')){$entry[$name]=$snippet.$name}
    $entry['Parameters']=@(foreach($parameter in @($snippet.Parameters)){
        $ordered=[ordered]@{}
        foreach($name in @('Name','Default','Kind','Min','Max','AllowedValues')){if($null -ne $parameter.$name){$ordered[$name]=$parameter.$name}}
        [pscustomobject]$ordered
    })
    $entry['Sql']=[IO.File]::ReadAllText((Join-Path $sqlRoot ([string]$snippet.SqlFile))).Replace("`r`n","`n")
    [pscustomobject]$entry
})
$json=(ConvertTo-Json -InputObject $catalog -Depth 20).Replace("`r`n","`n")
$output="// Generated by tests/Sync-SqlSnippets.ps1 from sql-query/sql; do not edit.`nexport const catalog = "+$json+";`n"
[IO.File]::WriteAllText((Join-Path $repoRoot 'sql-query/catalog.mjs'),$output,[Text.UTF8Encoding]::new($false))
Write-Output "Browser SQL catalog synchronized ($($snippets.Count) snippets)."
