# SentinelOne Toolkit launcher; downloads and verifies code before any token prompt.
& {
 $ErrorActionPreference='Stop'
 $toolkitVersion='0.2.0'
 $expectedHash='711182BBCDF80B5BFCDEDF72E13D54967BE6BFB6854B5B1B6D117B68D9837907'
 if($PSVersionTable.PSVersion -lt [version]'7.4'){throw 'PowerShell 7.4+ is required. Open pwsh and retry.'}
 $root=[Environment]::GetFolderPath('LocalApplicationData');if(-not $root){$root=Join-Path $HOME '.local/share'}
 $directory=Join-Path $root ('Random-Toolkits/s1/'+$toolkitVersion)
 $null=New-Item -ItemType Directory -Path $directory -Force
 $scriptPath=Join-Path $directory 'S1-Toolkit.ps1';$download=Join-Path $directory ('.download-'+[guid]::NewGuid().ToString('N')+'.ps1')
 try{
  Write-Host ('Loading SentinelOne Toolkit '+$toolkitVersion+'...')
  Invoke-WebRequest -Uri 'https://tools.d0xd.com/s1/S1-Toolkit.ps1' -OutFile $download -TimeoutSec 60 -MaximumRedirection 0
  if((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $expectedHash){throw 'Toolkit checksum mismatch; downloaded code will not run.'}
  Move-Item -LiteralPath $download -Destination $scriptPath -Force
 }finally{if(Test-Path -LiteralPath $download){Remove-Item -LiteralPath $download -Force}}
 & $scriptPath
}
