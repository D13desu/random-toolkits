# SentinelOne Toolkit launcher; downloads and verifies code before any token prompt.
& {
 $ErrorActionPreference='Stop'
 $toolkitVersion='0.3.9'
 $expectedHash='BFFD00FD5AAA10DB14C7258799D8C0A32FEC3C05E35920C0B45C60453C84075D'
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
