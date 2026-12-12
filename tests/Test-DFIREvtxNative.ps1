# Windows CI only: reads the runner's System log, writes only a unique temporary directory.
$ErrorActionPreference='Stop'
if($env:OS -ne 'Windows_NT'){throw 'This smoke test requires Windows.'}
. (Join-Path $PSScriptRoot '../dfir-win/DFIR-Toolkit.ps1') -NoMenu
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dfir native smoke '+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $temp
try{
    $path=Join-Path $temp 'System log.evtx';$until=[datetime]::UtcNow
    $result=Invoke-DfirEvtxExport System $path $until.AddHours(-1) $until
    if($result.Status -ne 'Exported'){throw ('Native EVTX export failed: '+$result.Detail)}
    $stream=[IO.File]::OpenRead($path)
    try{$bytes=New-Object byte[] 8;$null=$stream.Read($bytes,0,8)}finally{$stream.Dispose()}
    if([Text.Encoding]::ASCII.GetString($bytes) -ne "ElfFile`0"){throw 'Native output lacks EVTX file signature.'}
    Write-Output 'Native time-filtered EVTX export passed (path with spaces); temporary output removed.'
}finally{Remove-Item -LiteralPath $temp -Recurse -Force}
