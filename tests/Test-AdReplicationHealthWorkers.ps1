# No domain/remoting traffic: exercise real bounded workers and no-overwrite exports.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../win/modules/Rpc-Diagnostics.ps1')
. (Join-Path $PSScriptRoot '../win/modules/Ad-ReplicationHealth.ps1')
function Assert($Value,$Message){if(-not $Value){throw $Message};Write-Output ('PASS: '+$Message)}
$result=Invoke-PcAdRhTask -Seconds 15 -Script {param($values);[pscustomobject]@{Joined=($values -join '|');Count=$values.Count}} -Arguments @(,@('/showrepl','*','/csv'))
Assert ($result.Complete -and $result.Data[0].Count -eq 3 -and $result.Data[0].Joined -eq '/showrepl|*|/csv') 'Worker preserves literal wildcard and argument array boundaries'
$result=Invoke-PcAdRhTask -Seconds 15 -Script {[pscustomobject]@{Marker='partial'};throw 'fixture error'}
Assert (-not $result.Complete -and $result.Data[0].Marker -eq 'partial' -and ($result.Errors -join ' ') -match 'fixture error') 'Failed worker retains partial evidence and errors'
$result=Invoke-PcAdRhTask -Seconds 2 -Script {[pscustomobject]@{Marker='before timeout'};Start-Sleep -Seconds 20}
Assert (-not $result.Complete -and ($result.Errors -join ' ') -match 'time budget') 'Timeout cannot become an empty successful diagnostic'
Assert (@(Get-Job).Count -eq 0) 'Owned workers are removed after success, failure and timeout'
if($env:OS -eq 'Windows_NT'){
 $native=Invoke-PcAdRhTask -Seconds 15 -Script {Invoke-PcAdRhNative 'w32tm.exe' @('/query','/source') 5}
 Assert ($native.Complete -and $native.Data[0].Available -and $native.Data[0].OutputComplete) 'Read-only local W32Time native output drains completely, independently of service exit status'
 Assert (($native.Data[0].Arguments -join ' ') -eq '/query /source') 'Native arguments remain exact through the isolated worker'
}
# Export uses the existing JSON/CSV implementation without introducing a second writer.
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../win/modules/File-Search.ps1'))
$tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseInput($source,[ref]$tokens,[ref]$errors)
$export=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Export-PcSearchResults'},$true)
. ([scriptblock]::Create($export.Extent.Text))
$temp=Join-Path ([IO.Path]::GetTempPath()) ('ad-rh-'+[guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp
try{
 $script:Replies=[Collections.Generic.Queue[string]]::new()
 function Read-PcInput($Prompt){$script:Replies.Dequeue()}
 $report=[pscustomobject]@{StartedUtc=[datetime]::UtcNow.ToString('o');Overall='UNKNOWN';Results=@([pscustomobject]@{Name='=danger';Status='UNKNOWN';Data=[pscustomobject]@{Raw='Salida localizada';ExecutionMachine='dc1'}})}
 $json=Join-Path $temp 'report.json';$script:Replies.Enqueue('JSON');$script:Replies.Enqueue($json);Export-PcSearchResults $report
 $read=[IO.File]::ReadAllText($json)|ConvertFrom-Json
 Assert ($read.Results[0].Data.Raw -eq 'Salida localizada' -and $read.Results[0].Data.ExecutionMachine -eq 'dc1') 'JSON export preserves raw evidence and execution origin'
 $script:Replies.Enqueue('JSON');$script:Replies.Enqueue($json);$blocked=$false;try{Export-PcSearchResults $report}catch{$blocked=$true};Assert $blocked 'Existing exports cannot be overwritten'
 $csv=Join-Path $temp 'report.csv';$script:Replies.Enqueue('CSV');$script:Replies.Enqueue($csv);Export-PcSearchResults $report
 Assert (([IO.File]::ReadAllText($csv)) -match "'=danger") 'CSV export neutralizes formula-like summary cells'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
Write-Output 'Bounded AD worker and export tests passed; no AD queries or remoting performed.'
