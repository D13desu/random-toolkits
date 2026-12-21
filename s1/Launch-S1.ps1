# SentinelOne Toolkit launcher; downloads and verifies code before any token prompt.
& {
 $ErrorActionPreference='Stop'
 $toolkitVersion='0.3.0'
 $expectedHash='AC01FCC711DC752259AAB1217B95B12E6FA1DDBC17C22689D46EF9F9ADB01AB7'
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
