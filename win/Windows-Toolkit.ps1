# Random Toolkits | Windows Toolkit 0.43.1

# Self-contained: local execution and irm ... | iex use the same source.
[CmdletBinding()]
param(
    [switch]$NoMenu,
    [string]$Check,
    [string]$Target = 'example.com',
    [ValidateRange(1,65535)][int]$Port = 443,
    [string]$DomainController
)
$script:PcToolkitVersion='0.43.1'

function Read-PcInput {
    param([string]$Prompt)
    $answer=Read-Host ($Prompt+' [B: back]')
    if ($null -ne $answer -and $answer.Trim() -eq 'B') { throw [OperationCanceledException]::new('Back to menu.') }
    return $answer
}

# BEGIN REGISTRY TWEAKS
function Get-PcRegistryTweak {
    param([ValidateSet('outlook','rdp','rdpclientudp','rdpservertransport')][string]$Id)
    switch ($Id) {
        'outlook' { [pscustomobject]@{Path='HKCU:\Software\Microsoft\Office\16.0\Outlook\PST';RegPath='HKEY_CURRENT_USER\Software\Microsoft\Office\16.0\Outlook\PST';Names=@('MaxLargeFileSize','WarnLargeFileSize');Admin=$false} }
        'rdp' { [pscustomobject]@{Path='HKLM:\Software\Policies\Microsoft\Windows NT\Terminal Services\Client';RegPath='HKEY_LOCAL_MACHINE\Software\Policies\Microsoft\Windows NT\Terminal Services\Client';Names=@('RedirectionWarningDialogVersion');Admin=$true} }
        'rdpclientudp' { [pscustomobject]@{Path='HKLM:\Software\Policies\Microsoft\Windows NT\Terminal Services\Client';RegPath='HKEY_LOCAL_MACHINE\Software\Policies\Microsoft\Windows NT\Terminal Services\Client';Names=@('fClientDisableUDP');Admin=$true} }
        'rdpservertransport' { [pscustomobject]@{Path='HKLM:\Software\Policies\Microsoft\Windows NT\Terminal Services';RegPath='HKEY_LOCAL_MACHINE\Software\Policies\Microsoft\Windows NT\Terminal Services';Names=@('SelectTransport');Admin=$true} }
    }
}

function Get-PcRegistryValues {
    param($Tweak)
    $key = Get-Item -LiteralPath $Tweak.Path -ErrorAction SilentlyContinue -ErrorVariable registryError
    if ($registryError -and $registryError[0].CategoryInfo.Category -ne 'ObjectNotFound') { throw $registryError[0] }
    foreach ($name in $Tweak.Names) {
        $exists = $null -ne $key -and $key.GetValueNames() -contains $name
        if ($exists -and $key.GetValueKind($name) -ne 'DWord') { throw "$name is not REG_DWORD; inspect it manually before changing." }
        [pscustomobject]@{Name=$name;Exists=$exists;Value=$(if ($exists) { $key.GetValue($name) } else { $null })}
    }
}

function Invoke-PcRegistryTweak {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param([ValidateSet('outlook','rdp','rdpclientudp','rdpservertransport')][string]$Id,
        [ValidateRange(1,1000)][int]$SizeGB=100, [switch]$Reset)
    $tweak = Get-PcRegistryTweak $Id
    $availability = Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$tweak.Admin})
    if (-not $availability.Available) { throw $availability.Reason }
    if ($Id -eq 'outlook') {
        Write-Host "Classic Outlook Office 16.0, current account: $([Environment]::UserName). Close Outlook first."
        Write-Host 'Local Unicode PST/OST files only; does not increase Exchange/M365 mailbox quotas or configure new Outlook.'
        Write-Host 'Above 50 GB can reduce performance. WarnLargeFileSize is a data threshold, not a warning popup.'
        if (Get-Process -Name OUTLOOK -ErrorAction SilentlyContinue) { throw 'Close classic Outlook before applying or resetting limits.' }
        $policy = 'HKCU:\Software\Policies\Microsoft\Office\16.0\Outlook\PST'
        $policyValues = @(Get-PcRegistryValues ([pscustomobject]@{Path=$policy;Names=$tweak.Names}))
        if (@($policyValues | Where-Object Exists).Count) { throw 'Outlook size policy is configured. Ask its administrator to change it; preferences may be overridden.' }
        $values = @(($SizeGB * 1024), ([int][math]::Floor($SizeGB * 1024 * 0.95)))
    } else {
        switch ($Id) {
            'rdp' {
                Write-Host 'Machine-wide RDP file redirection warning: restore the older dialog for trusted connections only.'
                Write-Host 'Reduces the newer per-resource consent protection. Does not disable NLA or certificate checks.'
                Write-Host 'Temporary compatibility setting; a future Windows update may remove it. Prefer trusted, signed RDP files.'
                $values = @(1)
            }
            'rdpclientudp' {
                Write-Host 'Machine-wide RDP client transport: force outbound Remote Desktop connections to use TCP only.'
                Write-Host 'Use for UDP-related compatibility or stability troubleshooting; TCP-only can reduce RDP performance.'
                Write-Host 'This affects connections initiated by this device, not inbound connections to it.'
                $values = @(1)
            }
            'rdpservertransport' {
                Write-Host 'Machine-wide RDP Session Host transport: force inbound Remote Desktop connections to use TCP only.'
                Write-Host 'Use for UDP-related compatibility or stability troubleshooting; TCP-only can reduce RDP performance.'
                Write-Host 'This affects the server side of new RDP connections, not outbound connections from this device.'
                $values = @(1)
            }
        }
    }
    $before = @(Get-PcRegistryValues $tweak)
    Write-Host $tweak.Path
    $before | Format-Table Name,Exists,Value -AutoSize | Out-Host
    if ($Reset) {
        Write-Host 'Remove these overrides and use defaults.'
        if ($Id -eq 'outlook') { Write-Host 'Existing large Outlook files may then exceed the default limit.' }
    }
    else {
        for ($i=0; $i -lt $tweak.Names.Count; $i++) { Write-Host "$($tweak.Names[$i]) = $($values[$i]) (REG_DWORD, decimal)" }
    }
    if (-not $PSCmdlet.ShouldProcess($tweak.Path,'Change registry values and save undo file')) { return }
    if ((Read-Host 'Apply this change? [y/N]') -notmatch '^(?i:y|yes)$') { Write-Host 'Cancelled.'; return }
    $backupDir = Join-Path $env:LOCALAPPDATA 'Random-Toolkits\registry-backups'
    $null = New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop
    $backup = Join-Path $backupDir ("{0}-{1}.reg" -f $Id,[guid]::NewGuid().ToString('N'))
    $lines = @('Windows Registry Editor Version 5.00','',('['+$tweak.RegPath+']'))
    foreach ($row in $before) {
        if ($row.Exists) { $lines += ('"{0}"=dword:{1:x8}' -f $row.Name,[int]$row.Value) }
        else { $lines += ('"{0}"=-' -f $row.Name) }
    }
    $lines + '' | Set-Content -LiteralPath $backup -Encoding Unicode -ErrorAction Stop
    Write-Host "Undo file: $backup (import with regedit using this same account; RDP requires administrator)."
    try {
        if (-not $Reset) { $null = New-Item -Path $tweak.Path -Force -ErrorAction Stop }
        for ($i=0; $i -lt $tweak.Names.Count; $i++) {
            if ($Reset) {
                if ($before[$i].Exists) { Remove-ItemProperty -LiteralPath $tweak.Path -Name $tweak.Names[$i] -ErrorAction Stop }
            } else { $null = New-ItemProperty -LiteralPath $tweak.Path -Name $tweak.Names[$i] -Value $values[$i] -PropertyType DWord -Force -ErrorAction Stop }
        }
        $after = @(Get-PcRegistryValues $tweak)
        for ($i=0; $i -lt $after.Count; $i++) {
            if (($Reset -and $after[$i].Exists) -or (-not $Reset -and (-not $after[$i].Exists -or $after[$i].Value -ne $values[$i]))) { throw 'Registry read-back did not match the requested change.' }
        }
        if ($Id -eq 'outlook') { Write-Host 'Registry values verified. Reopen Outlook to use the setting.' }
        else { Write-Host 'Registry values verified. Start a new RDP connection to use the setting.' }
    } catch { throw "Change failed or was partially applied: $($_.Exception.Message) Restore previous values with $backup" }
}

function Start-PcRegistryCategory {
    param([ValidateSet('outlook','rdp','rdpclientudp','rdpservertransport')][string]$Id)
    $state=@{}
    while ($true) {
        $tweak=Get-PcRegistryTweak $Id
        $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$tweak.Admin})
        $reason=if(-not $availability.Available){$availability.Reason}else{''}
        switch($Id){
            'outlook' {
                $title='Windows > Registry > End-user devices > Outlook'
                $menu=@(New-PcMenuItem '1' 'Inspect current size overrides' 'Check';New-PcMenuItem '2' 'Set PST/OST size limit' 'Change' 'Current account; classic Outlook' $reason;New-PcMenuItem '3' 'Reset size overrides' 'Change' 'Restore defaults' $reason)
            }
            'rdp' {
                $title='Windows > Registry > End-user devices > RDP client > Warning dialog'
                $menu=@(New-PcMenuItem '1' 'Inspect warning override' 'Check';New-PcMenuItem '2' 'Restore older RDP warning dialog' 'Change' 'Machine-wide; administrator' $reason;New-PcMenuItem '3' 'Reset RDP warning override' 'Change' 'Windows default; administrator' $reason)
            }
            'rdpclientudp' {
                $title='Windows > Registry > End-user devices > RDP client > Transport'
                $menu=@(New-PcMenuItem '1' 'Inspect client transport override' 'Check';New-PcMenuItem '2' 'Force outbound RDP to use TCP only' 'Change' 'Machine-wide; administrator' $reason;New-PcMenuItem '3' 'Reset client transport override' 'Change' 'Automatic UDP/TCP; administrator' $reason)
            }
            'rdpservertransport' {
                $title='Windows > Registry > Servers > RDP Session Host > Transport'
                $menu=@(New-PcMenuItem '1' 'Inspect Session Host transport override' 'Check';New-PcMenuItem '2' 'Force inbound RDP to use TCP only' 'Change' 'Machine-wide; administrator' $reason;New-PcMenuItem '3' 'Reset Session Host transport override' 'Change' 'Automatic UDP/TCP; administrator' $reason)
            }
        }
        $answer=Read-PcCategoryMenu $title $menu $state
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        Clear-PcMenuScreen
        try {
            switch ($answer.Trim()) {
                '1' { $tweak=Get-PcRegistryTweak $Id; Write-Host $tweak.Path; Get-PcRegistryValues $tweak | Format-Table -AutoSize | Out-Host }
                '2' {
                    if ($Id -eq 'outlook') {
                        $size=Read-PcInput 'Maximum GB (1-1000; Enter for 100)'
                        if ([string]::IsNullOrWhiteSpace($size)) { $size='100' }
                        if ($size -notmatch '^\d+$') { throw 'Enter a whole number of GB.' }
                        Invoke-PcRegistryTweak outlook -SizeGB ([int]$size)
                    } else { Invoke-PcRegistryTweak $Id }
                }
                '3' { Invoke-PcRegistryTweak $Id -Reset }
                default { Write-Warning 'Choose a listed option.' }
            }
        } catch [OperationCanceledException] { continue } catch { Write-Warning $_.Exception.Message }
        Wait-PcMenuReturn
    }
}

function Start-PcRegistryRdpClientMenu {
    $state=@{}
    while ($true) {
        $menu=@(New-PcMenuItem '1' 'Transport protocol' 'Menu' 'Outbound RDP; TCP-only troubleshooting';New-PcMenuItem '2' 'Redirection warning dialog' 'Menu' 'RDP file consent compatibility')
        $answer=Read-PcCategoryMenu 'Windows > Registry > End-user devices > Remote Desktop client' $menu $state
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        switch ($answer.Trim()) {
            '1' { Start-PcRegistryCategory rdpclientudp }
            '2' { Start-PcRegistryCategory rdp }
            default { Write-Warning 'Choose a listed option.' }
        }
    }
}

function Start-PcRegistryEndUserMenu {
    $state=@{}
    while ($true) {
        $menu=@(New-PcMenuItem '1' 'Outlook' 'Menu' 'PST/OST file size limits';New-PcMenuItem '2' 'Remote Desktop client' 'Menu' 'Transport and warning behavior')
        $answer=Read-PcCategoryMenu 'Windows > Registry > End-user devices' $menu $state
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        switch ($answer.Trim()) {
            '1' { Start-PcRegistryCategory outlook }
            '2' { Start-PcRegistryRdpClientMenu }
            default { Write-Warning 'Choose a listed option.' }
        }
    }
}

function Start-PcRegistryServerMenu {
    $state=@{}
    while ($true) {
        $menu=@(New-PcMenuItem '1' 'Remote Desktop Session Host' 'Menu' 'Inbound RDP transport')
        $answer=Read-PcCategoryMenu 'Windows > Registry > Servers' $menu $state
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        switch ($answer.Trim()) {
            '1' { Start-PcRegistryCategory rdpservertransport }
            default { Write-Warning 'Choose a listed option.' }
        }
    }
}

function Start-PcRegistryMenu {
    $state=@{}
    while ($true) {
        $menu=@(New-PcMenuItem '1' 'End-user devices' 'Menu' 'Outlook and Remote Desktop client';New-PcMenuItem '2' 'Servers' 'Menu' 'Remote Desktop Session Host';New-PcMenuItem '3' 'Windows Update pause/resume' 'Menu' 'Aetherinox 1.6.0 registry presets')
        $answer=Read-PcCategoryMenu 'Windows > Registry tweaks' $menu $state
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        switch ($answer.Trim()) {
            '1' { Start-PcRegistryEndUserMenu }
            '2' { Start-PcRegistryServerMenu }
            '3' { Start-PcUpdateRegistryMenu }
            default { Write-Warning 'Choose a listed option.' }
        }
    }
}


# Active entries from Aetherinox/pause-windows-updates tag 1.6.0.
# Commented examples are excluded. Resume is an upstream preset, not a restore.
function Get-PcUpdateRegistryPreset {
    param([ValidateSet('Pause','Resume')][string]$Mode)
    switch($Mode){
        'Pause' { @(
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseFeatureUpdatesStartTime';Kind='String';Value='2025-01-01T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseFeatureUpdatesEndTime';Kind='String';Value='2051-12-31T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseQualityUpdatesStartTime';Kind='String';Value='2025-01-01T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseQualityUpdatesEndTime';Kind='String';Value='2051-12-31T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseUpdatesStartTime';Kind='String';Value='2025-01-01T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseUpdatesExpiryTime';Kind='String';Value='2051-12-31T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='ActiveHoursStart';Kind='DWord';Value=13}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='ActiveHoursEnd';Kind='DWord';Value=7}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='FlightSettingsMaxPauseDays';Kind='DWord';Value=10023}
            [pscustomobject]@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';RegPath='HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';Name='Start';Kind='DWord';Value=4}
            [pscustomobject]@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';RegPath='HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';Name='FailureActions';Kind='Binary';Value=@(0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AUOptions';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAutoUpdate';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAUShutdownOption';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AlwaysAutoRebootAtScheduledTime';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAutoRebootWithLoggedOnUsers';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AutoInstallMinorUpdates';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='UseWUServer';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedFeatureStatus';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedQualityStatus';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedQualityDate';Kind='String';Value='2025-01-01T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedFeatureDate';Kind='String';Value='2025-01-01T00:00:00Z'}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Update';Name='ExcludeWUDriversInQualityUpdate';Kind='DWord';Value=1}
        ) }
        'Resume' { @(
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseFeatureUpdatesStartTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseFeatureUpdatesEndTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseQualityUpdatesStartTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseQualityUpdatesEndTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseUpdatesStartTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='PauseUpdatesExpiryTime';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='ActiveHoursStart';Kind='DWord';Value=13}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='ActiveHoursEnd';Kind='DWord';Value=7}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='FlightSettingsMaxPauseDays';Kind='DWord';Value=10023}
            [pscustomobject]@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';RegPath='HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';Name='Start';Kind='DWord';Value=3}
            [pscustomobject]@{Path='HKLM:\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';RegPath='HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\WaaSMedicSvc';Name='FailureActions';Kind='Binary';Value=@(132,3,0,0,0,0,0,0,0,0,0,0,3,0,0,0,20,0,0,0,1,0,0,0,192,212,1,0,1,0,0,0,224,147,4,0,0,0,0,0,0,0,0,0)}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AUOptions';Kind='DWord';Value=4}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAutoUpdate';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAUShutdownOption';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AlwaysAutoRebootAtScheduledTime';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='NoAutoRebootWithLoggedOnUsers';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU';Name='AutoInstallMinorUpdates';Kind='DWord';Value=1}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedFeatureStatus';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedQualityStatus';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedQualityDate';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings';Name='PausedFeatureDate';Kind='Delete';Value=$null}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Update';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Update';Name='ExcludeWUDriversInQualityUpdate';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\PolicyManager\default\Update';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\default\Update';Name='ExcludeWUDriversInQualityUpdate';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings';Name='ExcludeWUDriversInQualityUpdate';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate';Name='ExcludeWUDriversInQualityUpdate';Kind='DWord';Value=0}
            [pscustomobject]@{Path='HKLM:\SOFTWARE\Microsoft\PolicyManager\default\Update\ExcludeWUDriversInQualityUpdate';RegPath='HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\default\Update\ExcludeWUDriversInQualityUpdate';Name='value';Kind='DWord';Value=0}
        ) }
    }
}

function Get-PcUpdateRegistryValue($Entry) {
    $key=Get-Item -LiteralPath $Entry.Path -ErrorAction SilentlyContinue -ErrorVariable readError
    if($readError -and $readError[0].CategoryInfo.Category -ne 'ObjectNotFound'){throw $readError[0]}
    $exists=$null -ne $key -and $Entry.Name -in $key.GetValueNames()
    $kind=if($exists){[string]$key.GetValueKind($Entry.Name)}else{$null}
    if($exists -and $kind -notin @('DWord','String','Binary')){throw "Unsupported existing type $kind for $($Entry.Path)\$($Entry.Name); no changes made."}
    [pscustomobject]@{Exists=$exists;Kind=$kind;Value=$(if($exists){$key.GetValue($Entry.Name)}else{$null})}
}

function ConvertTo-PcUpdateUndoLine($Entry,$Before) {
    $name=$Entry.Name.Replace('\','\\').Replace('"','\"')
    if(-not $Before.Exists){return ('"'+$name+'"=-')}
    switch($Before.Kind){
        'String' {return ('"'+$name+'"="'+([string]$Before.Value).Replace('\','\\').Replace('"','\"')+'"')}
        'DWord' {return ('"'+$name+'"=dword:'+('{0:x8}' -f [int]$Before.Value))}
        'Binary' {return ('"'+$name+'"=hex:'+((@($Before.Value) | ForEach-Object {'{0:x2}' -f [byte]$_}) -join ','))}
        default {throw 'Unsupported registry backup type.'}
    }
}

function Invoke-PcUpdateRegistryPreset {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param([ValidateSet('Pause','Resume')][string]$Mode)
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
    if(-not $availability.Available){throw $availability.Reason}
    $entries=@(Get-PcUpdateRegistryPreset $Mode)
    Write-Host 'Source: Aetherinox/pause-windows-updates 1.6.0 (active .reg entries only).' -ForegroundColor Cyan
    Write-Host 'Pause delays quality/security and feature updates until 2051, disables Medic and changes automatic update, driver and WSUS settings.' -ForegroundColor Yellow
    Write-Host 'Resume applies upstream settings; it is NOT an undo. Both presets can override organization-managed settings. Windows may reject or reapply values.' -ForegroundColor Yellow
    Write-Host 'No services are stopped, permissions bypassed, tasks removed, or reboot initiated. Registry read-back does not prove effective update behavior.'
    $before=@(foreach($entry in $entries){Get-PcUpdateRegistryValue $entry})
    for($i=0;$i -lt $entries.Count;$i++){
        $entry=$entries[$i];$value=if($entry.Kind -eq 'Delete'){'<delete value>'}elseif($entry.Kind -eq 'Binary'){(@($entry.Value) -join ',')}else{$entry.Value}
        Write-Host ("{0}\{1} : {2} => {3} ({4})" -f $entry.Path,$entry.Name,$before[$i].Value,$value,$entry.Kind)
    }
    if(-not $PSCmdlet.ShouldProcess('Machine-wide Windows Update registry values',"Apply $Mode preset and save previous values")){return}
    if((Read-Host 'Apply this Windows Update preset? [y/N]') -notmatch '^(?i:y|yes)$'){Write-Host 'Cancelled.';return}
    $backupDir=Join-Path $env:LOCALAPPDATA 'Random-Toolkits\registry-backups'
    $null=New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop
    $backup=Join-Path $backupDir ('windows-update-'+$Mode+'-'+[guid]::NewGuid().ToString('N')+'.reg')
    $lines=@('Windows Registry Editor Version 5.00','')
    for($i=0;$i -lt $entries.Count;$i++){
        $lines+=('['+$entries[$i].RegPath+']')
        $lines+=ConvertTo-PcUpdateUndoLine $entries[$i] $before[$i]
        $lines+=''
    }
    $lines | Set-Content -LiteralPath $backup -Encoding Unicode -ErrorAction Stop
    Write-Host "Undo file: $backup (import as administrator to restore previous values)."
    try{
        for($i=0;$i -lt $entries.Count;$i++){
            $entry=$entries[$i]
            if($entry.Kind -eq 'Delete'){
                if($before[$i].Exists){Remove-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -ErrorAction Stop}
            }else{
                $null=New-Item -Path $entry.Path -Force -ErrorAction Stop
                $value=if($entry.Kind -eq 'Binary'){[byte[]]$entry.Value}else{$entry.Value}
                $null=New-ItemProperty -LiteralPath $entry.Path -Name $entry.Name -Value $value -PropertyType $entry.Kind -Force -ErrorAction Stop
            }
        }
        foreach($entry in $entries){
            $after=Get-PcUpdateRegistryValue $entry
            if($entry.Kind -eq 'Delete'){if($after.Exists){throw 'Deleted value still exists.'}}
            elseif(-not $after.Exists -or $after.Kind -ne $entry.Kind -or (@($after.Value) -join ',') -cne (@($entry.Value) -join ',')){throw "Read-back mismatch: $($entry.Path)\$($entry.Name)"}
        }
        Write-Host 'Registry values verified. Review Windows Update settings for actual status.' -ForegroundColor Green
    }catch{throw "Preset failed or was partially applied: $($_.Exception.Message) Restore previous values with $backup"}
}

function Start-PcUpdateRegistryMenu {
    $state=@{}
    while($true){
        $menu=@(New-PcMenuItem '1' 'Preview pause preset' 'Check';New-PcMenuItem '2' 'Apply pause preset' 'Change' 'Administrator; includes security updates, Medic and WSUS settings';New-PcMenuItem '3' 'Preview resume preset' 'Check';New-PcMenuItem '4' 'Apply resume preset' 'Change' 'Upstream settings; not a restore of prior values')
        $answer=Read-PcCategoryMenu 'Windows > Registry tweaks > Windows Update' $menu $state 'Aetherinox 1.6.0. Both apply actions preview values, require confirmation, and save an undo file.'
        if($null -eq $answer -or $answer.Trim() -in @('0','B')){return}
        try{
            switch($answer.Trim()){
                '1' {Get-PcUpdateRegistryPreset Pause | Format-List | Out-Host}
                '2' {Invoke-PcUpdateRegistryPreset Pause}
                '3' {Get-PcUpdateRegistryPreset Resume | Format-List | Out-Host}
                '4' {Invoke-PcUpdateRegistryPreset Resume}
            }
        }catch [OperationCanceledException]{continue}catch{Write-Warning $_.Exception.Message}
        Wait-PcMenuReturn
    }
}
# END REGISTRY TWEAKS

# BEGIN SYSINTERNALS LAUNCHER
# Shortcuts to Microsoft's Sysinternals Live WebDAV share. No binaries are downloaded or redistributed.
$script:PcSysinternalsLiveRoot='\\live.sysinternals.com\tools'

function Get-PcSysinternalsArchitecture {
    $architecture=[string]$env:PROCESSOR_ARCHITEW6432
    if(-not $architecture){$architecture=[string]$env:PROCESSOR_ARCHITECTURE}
    if($architecture -match 'ARM64'){return 'arm64'}
    if($architecture -match 'AMD64'){return 'x64'}
    return 'x86'
}

function Get-PcSysinternalsLiveCatalog {
    @(
        [pscustomobject]@{Key='1';Id='procexp';Name='Process Explorer';Detail='Processes, handles, DLLs and system activity';x86='procexp.exe';x64='procexp64.exe';arm64='procexp64a.exe'}
        [pscustomobject]@{Key='2';Id='procmon';Name='Process Monitor';Detail='Live file, Registry, process and network events';x86='Procmon.exe';x64='Procmon64.exe';arm64='Procmon64a.exe'}
        [pscustomobject]@{Key='3';Id='autoruns';Name='Autoruns';Detail='Logon, service, driver and extension persistence';x86='Autoruns.exe';x64='Autoruns64.exe';arm64='Autoruns64a.exe'}
        [pscustomobject]@{Key='4';Id='tcpview';Name='TCPView';Detail='Live TCP and UDP endpoints with owning processes';x86='tcpview.exe';x64='tcpview64.exe';arm64='tcpview64a.exe'}
        [pscustomobject]@{Key='5';Id='rammap';Name='RAMMap';Detail='Physical-memory usage and cache inspection';x86='RAMMap.exe';x64='RAMMap64.exe';arm64='RAMMap64a.exe'}
        [pscustomobject]@{Key='6';Id='winobj';Name='WinObj';Detail='Windows Object Manager namespace viewer';x86='Winobj.exe';x64='Winobj64.exe';arm64='Winobj64a.exe'}
        [pscustomobject]@{Key='7';Id='vmmap';Name='VMMap';Detail='Detailed virtual and physical process memory map';x86='vmmap.exe';x64='vmmap64.exe';arm64='vmmap64a.exe'}
        [pscustomobject]@{Key='8';Id='dbgview';Name='DebugView';Detail='Capture local and kernel debug output';x86='Dbgview.exe';x64='Dbgview64.exe';arm64='Dbgview64a.exe'}
        [pscustomobject]@{Key='9';Id='accesschk';Name='AccessChk';Detail='Inspect effective permissions on files, Registry keys, services and processes';x86='accesschk.exe';x64='accesschk64.exe';arm64='accesschk64a.exe'}
        [pscustomobject]@{Key='10';Id='disk2vhd';Name='Disk2vhd';Detail='Create VHD images of selected physical volumes';x86='disk2vhd.exe';x64='disk2vhd64.exe';arm64='disk2vhd64a.exe'}
        [pscustomobject]@{Key='11';Id='accessenum';Name='AccessEnum';Detail='Compare file/folder and Registry permissions in a GUI';x86='AccessEnum.exe';x64='AccessEnum.exe';arm64='AccessEnum.exe';RootOnArm64=$true}
        [pscustomobject]@{Key='12';Id='shareenum';Name='ShareEnum';Detail='Browse network shares and their permissions in a GUI';x86='ShareEnum.exe';x64='ShareEnum64.exe';arm64='ShareEnum.exe';RootOnArm64=$true}
        [pscustomobject]@{Key='13';Id='handle';Name='Handle';Detail='Find processes holding a file/folder open (inspection only; Administrator)';x86='handle.exe';x64='handle64.exe';arm64='handle64a.exe'}
        [pscustomobject]@{Key='14';Id='pendmoves';Name='PendMoves';Detail='Inspect file moves and deletions pending at the next boot';x86='pendmoves.exe';x64='pendmoves64.exe';arm64='pendmoves64a.exe'}
    )
}

function Get-PcSysinternalsLivePath([string]$Id) {
    $tool=Get-PcSysinternalsLiveCatalog | Where-Object Id -EQ $Id | Select-Object -First 1
    if(-not $tool){throw "Unknown Sysinternals tool: $Id"}
    $architecture=Get-PcSysinternalsArchitecture
    $file=[string]$tool.$architecture
    if([string]::IsNullOrWhiteSpace($file)){throw "$($tool.Name) has no $architecture Sysinternals Live shortcut."}
    $directory=if($architecture -eq 'arm64' -and -not $tool.RootOnArm64){$script:PcSysinternalsLiveRoot+'\ARM64'}else{$script:PcSysinternalsLiveRoot}
    [pscustomobject]@{Tool=$tool;Path=($directory+'\'+$file);Architecture=$architecture}
}

function New-PcAccessChkArguments {
    param([string]$Account,[string]$Path,[ValidateSet('All','Read','Write')][string]$Access='All',[switch]$Recurse)
    $Account=$Account.Trim();$Path=$Path.Trim()
    if(-not $Account -or $Account -match '^[/-]|["\x00-\x1f]'){throw 'Enter a user or group such as DOMAIN\user, COMPUTER\user or Everyone.'}
    if($Path -notmatch '^(?:[A-Za-z]:\\|\\\\[^\\]+\\[^\\]+)' -or $Path -match '["*?\x00-\x1f]'){throw 'Enter an absolute file/folder path (C:\Data or \\server\share\Data), without quotes or wildcards.'}
    # Avoid Windows PowerShell native quoting ambiguity for a trailing backslash.
    if($Path.EndsWith('\')){$Path+='.'}
    $arguments=@('-v')
    if($Access -eq 'Read'){$arguments+='-r'}
    if($Access -eq 'Write'){$arguments+='-w'}
    if($Recurse){$arguments+='-s'}
    $arguments+=$Account;$arguments+=$Path
    return $arguments
}

function Invoke-PcAccessChk([string]$Executable,[string[]]$Arguments) {
    # Pass data directly to the executable, never through cmd.exe or Invoke-Expression.
    & $Executable @Arguments | Out-Host
    return $LASTEXITCODE
}

function Resolve-PcAccessChkAccount([string]$Account,[string]$DefaultAccount) {
    $Account=$Account.Trim()
    if(-not $Account){return $DefaultAccount}
    # Explicit identities and well-known principals must retain their meaning.
    if($Account -match '[\\@]' -or $Account -match '^S-1-' -or $Account -in @('Everyone','SYSTEM','LOCAL SERVICE','NETWORK SERVICE','Authenticated Users','INTERACTIVE','ANONYMOUS LOGON')){return $Account}
    if($DefaultAccount -match '^([^\\]+)\\[^\\]+$'){return $Matches[1]+'\'+$Account}
    return $Account
}

function Start-PcAccessChk {
    Write-Host "`nAccessChk file/folder permissions (read-only)" -ForegroundColor Cyan
    Write-Host 'Enter B at any prompt to return. Output reports effective access for the specified account.'
    $defaultAccount=[string]$script:PcSystemSummary.Username
    if(-not $defaultAccount -or $defaultAccount -eq 'Unavailable'){
        $defaultAccount=if($env:USERDOMAIN){$env:USERDOMAIN+'\'+[Environment]::UserName}else{[Environment]::UserName}
    }
    Write-Host ('Default account: '+$defaultAccount) -ForegroundColor DarkGray
    $account=Read-Host 'User/group (Enter = default; username uses its domain; DOMAIN\user or user@domain overrides)'
    if($null -eq $account -or $account.Trim() -eq 'B'){return}
    $account=Resolve-PcAccessChkAccount $account $defaultAccount
    $path=Read-Host 'Absolute file/folder path (without surrounding quotes)'
    if($null -eq $path -or $path.Trim() -eq 'B'){return}
    $choice=Read-Host 'Access: [1] All permissions (R/W) [2] Read [3] Write (default 1)'
    if($null -eq $choice -or $choice.Trim() -eq 'B'){return}
    $access=switch($choice.Trim()){'2'{'Read'}'3'{'Write'}{$_ -in @('','1')}{'All'}default{throw 'Choose 1, 2 or 3.'}}
    $recursive=Read-Host 'Recurse into subfolders? [y/N]'
    if($null -eq $recursive -or $recursive.Trim() -eq 'B'){return}
    if($recursive.Trim() -notmatch '^(?i:y|yes|n|no)?$'){throw 'Choose Y or N.'}
    $arguments=@(New-PcAccessChkArguments -Account $account -Path $path -Access $access -Recurse:($recursive.Trim() -match '^(?i:y|yes)$'))
    $resolved=Get-PcSysinternalsLivePath 'accesschk'
    Write-Host ('Executable: '+$resolved.Path) -ForegroundColor DarkGray
    Write-Host ('Arguments: '+(($arguments | ForEach-Object {'"'+$_+'"'}) -join ' ')) -ForegroundColor DarkGray
    Write-Host 'R = read, W = write; verbose output lists specific rights. Filtered/empty output is not proof of denial if the command reports an error.'
    Write-Host 'UNC checks do not separately establish SMB share permissions. Microsoft EULA prompts remain enabled.' -ForegroundColor Yellow
    try{
        $exitCode=Invoke-PcAccessChk $resolved.Path $arguments
        Write-Host "AccessChk exit code: $exitCode"
    }finally{
        $null=Read-Host 'Press Enter to return'
    }
}

function New-PcHandleArguments([string]$Search) {
    $Search=$Search.Trim()
    if(-not $Search -or $Search -match '^[/-]|["\x00-\x1f]'){
        throw 'Enter a file/folder path or name fragment, without quotes or a leading option switch.'
    }
    # Only a fixed inspection flag and a single search argument are allowed.
    # Never expose -c (close handle) or -y (skip confirmation).
    return @('-u',$Search)
}

function Invoke-PcHandle([string]$Executable,[string[]]$Arguments) {
    & $Executable @Arguments | Out-Host
    return $LASTEXITCODE
}

function Start-PcHandle {
    Write-Host "`nHandle: find open files/folders" -ForegroundColor Cyan
    Write-Host 'Requires an Administrator session. Searches are case-insensitive name/path fragments, not wildcard patterns.'
    Write-Host 'Inspection only: this menu does not close handles. Microsoft EULA prompts remain enabled.'
    $search=Read-Host 'File/folder path or name fragment (B = back)'
    if($null -eq $search -or $search.Trim() -eq 'B'){return}
    $arguments=@(New-PcHandleArguments $search)
    $resolved=Get-PcSysinternalsLivePath 'handle'
    Write-Host ('Searching for: '+$search.Trim()) -ForegroundColor Cyan
    try{
        $exitCode=Invoke-PcHandle $resolved.Path $arguments
        Write-Host "Handle exit code: $exitCode"
        Write-Host 'No matches is not proof that a file is unlocked; access errors or processes changing during the scan can limit results.' -ForegroundColor DarkGray
    }finally{
        $null=Read-Host 'Press Enter to return'
    }
}

function Invoke-PcPendMoves([string]$Executable) {
    & $Executable | Out-Host
    return $LASTEXITCODE
}

function Start-PcPendMoves {
    $resolved=Get-PcSysinternalsLivePath 'pendmoves'
    Write-Host "`nPendMoves: pending boot-time file moves and deletions" -ForegroundColor Cyan
    Write-Host 'Read-only snapshot of PendingFileRenameOperations. No operations are scheduled or cleared.'
    Write-Host $resolved.Path -ForegroundColor DarkGray
    try{
        $exitCode=Invoke-PcPendMoves $resolved.Path
        Write-Host "PendMoves exit code: $exitCode"
        if($exitCode -ne 0){Write-Warning 'PendMoves reported an error; review its output above.'}
        Write-Host 'No listed operations does not rule out other reasons Windows may require a reboot.' -ForegroundColor DarkGray
    }finally{
        $null=Read-Host 'Press Enter to return'
    }
}

function Start-PcSysinternalsLiveTool([string]$Id) {
    if($Id -eq 'accesschk'){Start-PcAccessChk;return}
    if($Id -eq 'handle'){Start-PcHandle;return}
    if($Id -eq 'pendmoves'){Start-PcPendMoves;return}
    $resolved=Get-PcSysinternalsLivePath $Id
    Write-Host "Opening $($resolved.Tool.Name) from Microsoft's Sysinternals Live share..." -ForegroundColor Cyan
    Write-Host $resolved.Path -ForegroundColor DarkGray
    Start-Process -FilePath $resolved.Path -ErrorAction Stop
    Write-Host 'The executable remains hosted by Microsoft. Its EULA and elevation prompts are not bypassed.' -ForegroundColor Green
}

function Show-PcSysinternalsLiveNotes {
    Clear-PcMenuScreen
    Write-Host "`nMicrosoft Sysinternals Live" -ForegroundColor Cyan
    Write-Host 'Share: \\live.sysinternals.com\tools'
    Write-Host 'Browser: https://live.sysinternals.com/'
    Write-Host 'Documentation: https://learn.microsoft.com/sysinternals/'
    Write-Host 'Each shortcut runs the current Microsoft-hosted executable over the network; nothing is installed or cached by this toolkit.'
    Write-Host 'A working internet connection and Windows WebDAV access are required. Corporate policy, proxy settings, or the WebClient service can block the share.' -ForegroundColor Yellow
    Write-Host 'Tools may request elevation and EULA acceptance. Captured diagnostics can contain sensitive system information.' -ForegroundColor Yellow
    $null=Read-Host 'Press Enter to return'
}

function Start-PcSysinternalsMenu {
    $state=@{}
    while($true){
        $menu=@(Get-PcSysinternalsLiveCatalog | ForEach-Object {New-PcMenuItem $_.Key $_.Name 'Open' $_.Detail})
        $menu+=New-PcMenuItem 'F' 'Open the Sysinternals Live tools share' 'Open' '\\live.sysinternals.com\tools'
        $menu+=New-PcMenuItem 'L' 'Network-share, EULA and safety notes' 'Check'
        $answer=Read-PcCategoryMenu 'Windows > Microsoft Sysinternals Live' $menu $state 'Microsoft-hosted network shortcuts; no toolkit download or local cache.'
        if($null -eq $answer -or $answer -in @('0','B')){return}
        try{
            $tool=Get-PcSysinternalsLiveCatalog | Where-Object Key -EQ $answer | Select-Object -First 1
            if($tool){Start-PcSysinternalsLiveTool $tool.Id;continue}
            switch($answer){
                'F'{Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$script:PcSysinternalsLiveRoot+'"') -ErrorAction Stop}
                'L'{Show-PcSysinternalsLiveNotes}
            }
        }catch{
            Write-Host "Sysinternals Live shortcut failed: $($_.Exception.Message)" -ForegroundColor Red
            Write-Host 'Try https://live.sysinternals.com/ in a browser, or check whether WebDAV/Sysinternals Live is allowed by your network policy.' -ForegroundColor Yellow
            $null=Read-Host 'Press Enter to return'
        }
    }
}
# END SYSINTERNALS LAUNCHER

function Test-NetworkTarget {
    param([string]$Value)
    # Accept a hostname or IP address, never a URL, command argument, or expression.
    if ([string]::IsNullOrWhiteSpace($Value) -or $Value.Length -gt 253 -or
        $Value -match '[\s/\\]' -or $Value.StartsWith('-') -or
        [Uri]::CheckHostName($Value) -eq [UriHostNameType]::Unknown) {
        throw 'Enter a hostname or IP address only (for example example.com or 192.168.1.1).'
    }
}

function Test-NetworkTcp {
    param([string]$ComputerName, [ValidateRange(1,65535)][int]$RemotePort,
          [ValidateRange(100,30000)][int]$TimeoutMs = 3000)
    Test-NetworkTarget $ComputerName
    $client = New-Object System.Net.Sockets.TcpClient
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $pending = $null
    try {
        $pending = $client.BeginConnect($ComputerName, $RemotePort, $null, $null)
        if (-not $pending.AsyncWaitHandle.WaitOne($TimeoutMs)) { throw 'Connection timed out (including name resolution).' }
        $client.EndConnect($pending)
        [pscustomobject]@{Test='TCP'; Target=$ComputerName; Port=$RemotePort; Status='PASS'; Milliseconds=$timer.ElapsedMilliseconds; Detail='TCP handshake succeeded; application/TLS health not tested.'}
    } catch {
        [pscustomobject]@{Test='TCP'; Target=$ComputerName; Port=$RemotePort; Status='WARN'; Milliseconds=$timer.ElapsedMilliseconds; Detail=$_.Exception.Message}
    } finally {
        $client.Close()
        if ($null -ne $pending) { $pending.AsyncWaitHandle.Close() }
        $timer.Stop()
    }
}

function Test-NetworkPing {
    param([string]$ComputerName)
    Test-NetworkTarget $ComputerName
    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        $reply = $ping.Send($ComputerName, 2000)
        $status = 'WARN'
        if ($reply.Status -eq 'Success') { $status = 'PASS' }
        [pscustomobject]@{Test='ICMP'; Target=$ComputerName; Status=$status; Milliseconds=$reply.RoundtripTime; Detail=[string]$reply.Status}
    } catch {
        [pscustomobject]@{Test='ICMP'; Target=$ComputerName; Status='WARN'; Milliseconds=$null; Detail=$_.Exception.Message}
    } finally { $ping.Dispose() }
}

function Get-NetworkOverview {
    foreach ($adapter in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        $properties = $adapter.GetIPProperties()
        [pscustomobject]@{
            Adapter=$adapter.Name; Description=$adapter.Description; State=[string]$adapter.OperationalStatus
            Type=[string]$adapter.NetworkInterfaceType; MAC=$adapter.GetPhysicalAddress().ToString()
            Addresses=(@($properties.UnicastAddresses | ForEach-Object { $_.Address.ToString() }) -join ', ')
            Gateways=(@($properties.GatewayAddresses | ForEach-Object { $_.Address.ToString() }) -join ', ')
            DNS=(@($properties.DnsAddresses | ForEach-Object { $_.ToString() }) -join ', ')
        }
    }
}

function Test-NetworkConnectivity {
    param([string]$ComputerName)
    $gateways = @([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
        Where-Object { $_.OperationalStatus -eq 'Up' } |
        ForEach-Object { $_.GetIPProperties().GatewayAddresses } |
        ForEach-Object { $_.Address.ToString() } |
        Where-Object { $_ -ne '0.0.0.0' -and $_ -ne '::' } | Select-Object -Unique)
    if ($gateways.Count -eq 0) {
        [pscustomobject]@{Test='Gateway'; Target='Local'; Status='WARN'; Detail='No gateway reported on active adapters; VPN or special routing may still work.'}
    }
    foreach ($gateway in $gateways) { Test-NetworkPing $gateway }
    Test-NetworkPing $ComputerName
    Test-NetworkTcp $ComputerName 443
}

function Get-NetworkDns {
    param([string]$ComputerName)
    Test-NetworkTarget $ComputerName
    if (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue) {
        Resolve-DnsName -Name $ComputerName -ErrorAction Stop |
            Select-Object Name,Type,IPAddress,NameHost,TTL
    } else {
        # System resolver fallback does not expose record types or TTLs.
        [Net.Dns]::GetHostAddresses($ComputerName) | ForEach-Object {
            [pscustomobject]@{Name=$ComputerName; IPAddress=$_.ToString(); Resolver='System resolver fallback'}
        }
    }
}

function Get-NetworkRoutes {
    & route.exe print
    if ($LASTEXITCODE -ne 0) { throw "route.exe failed with exit code $LASTEXITCODE" }
}

function Get-NetworkProxy {
    Write-Host 'WinHTTP proxy (may differ from browser/user proxy):' -ForegroundColor Cyan
    & netsh.exe winhttp show proxy
    if ($LASTEXITCODE -ne 0) { throw "netsh.exe failed with exit code $LASTEXITCODE" }
    $settings = Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    [pscustomobject]@{Scope='Current user Internet Settings'; ProxyEnabled=$settings.ProxyEnable; ProxyServer=$settings.ProxyServer; PAC=$settings.AutoConfigURL}
}

function Get-NetworkFirewall {
    Get-NetFirewallProfile -ErrorAction Stop | Select-Object Name,Enabled,DefaultInboundAction,DefaultOutboundAction
}

function Get-PcPrinters {
    if (Get-Command Get-Printer -ErrorAction SilentlyContinue) {
        Get-Printer -ErrorAction Stop | Select-Object Name,Type,PrinterStatus,DriverName,PortName,Shared
    } else {
        Get-CimInstance Win32_Printer -ErrorAction Stop | Select-Object Name,Default,WorkOffline,PrinterStatus,DriverName,PortName,Shared
    }
}

function Get-PcPrintJobs {
    foreach ($printer in @(Get-Printer -ErrorAction Stop)) {
        try {
            $jobs=@(Get-PrintJob -PrinterName $printer.Name -ErrorAction Stop)
            if ($jobs.Count -eq 0) { [pscustomobject]@{Printer=$printer.Name;Detail='Queue empty'} }
            foreach ($job in $jobs) { [pscustomobject]@{Printer=$printer.Name;Id=$job.ID;Document=$job.DocumentName;User=$job.UserName;Status=$job.JobStatus;Submitted=$job.SubmittedTime;Size=$job.Size;TotalPages=$job.TotalPages} }
        } catch { [pscustomobject]@{Printer=$printer.Name;Detail=$_.Exception.Message} }
    }
}

function Get-PcEventRecords {
    [CmdletBinding()]
    param(
        [string]$LogName='System',
        [ValidateRange(1,8760)][int]$Hours=24,
        [int[]]$Ids=@(),
        [int[]]$Levels=@(),
        [string]$Provider,
        [string]$Text,
        [ValidateRange(1,1000)][int]$Limit=200
    )
    if ([string]::IsNullOrWhiteSpace($LogName) -or $LogName -match '[*?]') { throw 'Enter one exact log name (no wildcards).' }
    if (@($Ids | Where-Object { $_ -lt 0 -or $_ -gt 65535 }).Count) { throw 'Event IDs must be between 0 and 65535.' }
    if (@($Levels | Where-Object { $_ -lt 0 -or $_ -gt 5 }).Count) { throw 'Levels must be between 0 and 5.' }
    $filter=@{LogName=$LogName;StartTime=(Get-Date).AddHours(-$Hours)}
    if ($Ids.Count) { $filter.Id=$Ids }
    if ($Levels.Count) { $filter.Level=$Levels }
    if ($Provider) { $filter.ProviderName=$Provider }
    try { $records=@(Get-WinEvent -FilterHashtable $filter -MaxEvents $Limit -ErrorAction Stop) }
    catch {
        if ($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*') { return }
        throw
    }
    foreach ($record in $records) {
        try { $message=[string]$record.Message } catch { $message='[Message unavailable: '+$_.Exception.Message+']' }
        if ($Text -and $message.IndexOf($Text,[StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        $xml='';$xmlError=''
        try{$xml=$record.ToXml()}catch{$xmlError=$_.Exception.Message}
        [pscustomobject]@{Time=$record.TimeCreated;Id=$record.Id;Level=$record.LevelDisplayName;Provider=$record.ProviderName;Log=$record.LogName;RecordId=$record.RecordId;Machine=$record.MachineName;Message=$message;Xml=$xml;XmlError=$xmlError}
    }
}

function ConvertTo-PcEventNumbers {
    param([string]$Value,[int]$Maximum)
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    foreach ($part in $Value.Split(',')) {
        $number=0
        if (-not [int]::TryParse($part.Trim(),[ref]$number) -or $number -lt 0 -or $number -gt $Maximum) { throw "Enter comma-separated integers between 0 and $Maximum." }
        $number
    }
}

function Format-PcEventPreview {
    param([string]$Message,[ValidateRange(20,200)][int]$Width=100,[ValidateRange(1,3)][int]$Lines=3)
    $text=($Message -replace '[\x00-\x1F\x7F]',' ' -replace '\s+',' ').Trim()
    if(-not $text){return '[No rendered message; open event for XML.]'}
    for($line=0;$line -lt $Lines -and $text.Length;$line++){
        if($text.Length -le $Width){$text;break}
        $take=$Width
        if([char]::IsHighSurrogate($text[$take-1])){$take--}
        $space=$text.LastIndexOf(' ',$take-1,$take)
        if($space -gt 0){$take=$space}
        if($line -eq ($Lines-1)){$text.Substring(0,$take).TrimEnd()+' ...';break}
        $text.Substring(0,$take).TrimEnd();$text=$text.Substring($take).TrimStart()
    }
}
function Test-PcEventKeyboard {
    try{return $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected}catch{return $false}
}
function ConvertFrom-PcEventKey($Key) {
    switch([string]$Key.Key){
        'UpArrow'{return '@UP'} 'DownArrow'{return '@DOWN'}
        'Enter'{return '@ENTER'} 'RightArrow'{return '@ENTER'}
        'Q'{return 'B'} 'LeftArrow'{return 'B'} 'Backspace'{return 'B'} 'Escape'{return 'B'}
        'PageUp'{return 'P'} 'PageDown'{return 'N'}
        'Home'{return '@HOME'} 'End'{return '@END'}
    }
    return ([string]$Key.KeyChar).ToUpperInvariant()
}
function Read-PcEventChoice([bool]$Keyboard,[string]$Prompt='Select') {
    if(-not $Keyboard){return Read-Host $Prompt}
    $digits=''
    while($true){
        $key=[Console]::ReadKey($true)
        $command=ConvertFrom-PcEventKey $key
        if($command -match '^\d$'){$digits+=$command;continue}
        if($command -eq '@ENTER' -and $digits.Length){return $digits}
        if($command -in @('@UP','@DOWN','@ENTER','@HOME','@END','B','N','P','R','F','X','M','C','L')){return $command}
    }
}
function Show-PcEventDetails($EventRecord) {
    $keyboard=Test-PcMenuKeyboard
    if($keyboard){Clear-Host}
    $EventRecord | Select-Object Time,Id,Level,Provider,Log,RecordId,Machine | Format-List | Out-Host
    Write-Host $EventRecord.Message
    while($true){
        Write-Host 'X: raw XML | M: full message | Enter / Esc / Backspace: back'
        $answer=Read-PcMenuInput $keyboard
        switch(([string]$answer).Trim().ToUpperInvariant()){
            ''{return} 'B'{return} '0'{return} 'SELECT'{return} 'BACK'{return}
            'M'{Write-Host $EventRecord.Message}
            'X'{if($EventRecord.Xml){Write-Host $EventRecord.Xml}else{Write-Warning ('XML unavailable: '+$EventRecord.XmlError)}}
        }
    }
}
function New-PcEventMenuItem($Event) {
    $preview=@(Format-PcEventPreview -Message $Event.Message -Width 100)
    $levelColor=switch -Regex ([string]$Event.Level){'Critical|Error'{'Red'}'Warning'{'Yellow'}'Information'{'Gray'}'Verbose'{'DarkGray'}default{'Gray'}}
    [pscustomobject]@{
        Id=($Event.Log+'|'+$Event.RecordId)
        Label=("{0} | {1} | ID {2} | {3}" -f $Event.Time,$Event.Level,$Event.Id,$Event.Provider)
        Detail=($preview -join ' ');SelectedDetail=$preview;SearchText=$Event.Message;Data=$Event
        LabelParts=@(
            [pscustomobject]@{Text=([string]$Event.Time);Color='DarkGray'}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Event.Level);Color=$levelColor}
            [pscustomobject]@{Text=' | ID ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Event.Id);Color='Magenta'}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Event.Provider);Color='Cyan'}
        )
    }
}
function Start-PcEventBrowser {
    param([string]$DefaultLog='System',[switch]$Quick,[switch]$FixedLog,[string]$InitialProvider='',[string]$InitialText='')
    $log=$DefaultLog;$hours=24;$ids=@();$levels=@();$provider=$InitialProvider;$text=$InitialText;$limit=200
    if(-not $Quick){
    if(-not $FixedLog){$log=Read-PcInput "Log name [$DefaultLog]"}
    if ([string]::IsNullOrWhiteSpace($log)) { $log=$DefaultLog } else { $log=$log.Trim() }
    $hours=24; $answer=Read-PcInput 'Look back hours [24; max 8760]'
    if ($answer -and (-not [int]::TryParse($answer,[ref]$hours) -or $hours -lt 1 -or $hours -gt 8760)) { throw 'Hours must be 1-8760.' }
    $ids=@(ConvertTo-PcEventNumbers (Read-PcInput 'Event IDs, comma-separated [all]') 65535)
    $levels=@(ConvertTo-PcEventNumbers (Read-PcInput 'Levels: 0=log always,1=critical,2=error,3=warning,4=information,5=verbose [all]') 5)
    $provider=Read-PcInput 'Provider name or wildcard [all]'
    $text=Read-PcInput 'Message contains text [any]'
    $limit=200; $answer=Read-PcInput 'Maximum recent candidates [200; max 1000]'
    if ($answer -and (-not [int]::TryParse($answer,[ref]$limit) -or $limit -lt 1 -or $limit -gt 1000)) { throw 'Limit must be 1-1000.' }
    }
    Write-Host 'Newest first. Message text filtering applies only to the capped candidate set; older matches may be omitted.' -ForegroundColor Yellow
    $events=@(Get-PcEventRecords -LogName $log -Hours $hours -Ids $ids -Levels $levels -Provider $provider -Text $text -Limit $limit)
    $state=@{}
    while($true){
        $menu=@(foreach($event in $events){New-PcEventMenuItem $event})
        $choice=Show-PcMenu -Title ('Windows > Events > '+$log) -Items $menu -State $state -Filterable -Refreshable -ExpandedPreview -PageSize 20 -Description ("Last {0}h | Candidate cap: {1}. Text filter searches cached candidates; older matches may be omitted." -f $hours,$limit) -Commands @{C='Advanced query (time, IDs, levels, provider)'}
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$events=@(Get-PcEventRecords -LogName $log -Hours $hours -Ids $ids -Levels $levels -Provider $provider -Text $text -Limit $limit)}
            'Command'{try{Start-PcEventBrowser -DefaultLog $log -FixedLog}catch [OperationCanceledException]{}}
            'Select'{Show-PcEventDetails $choice.Item.Data}
        }
    }
}

function Get-PcEventLogChoices {
    @(
        [pscustomobject]@{Name='Application';Log='Application';Purpose='Application crashes and service-specific errors';Directories=@('client','server')}
        [pscustomobject]@{Name='System';Log='System';Purpose='Drivers, hardware, services, storage and core networking';Directories=@('client','server')}
        [pscustomobject]@{Name='Security (may require elevated access)';Log='Security';Purpose='Sign-in, audit and policy events';Directories=@('server','security')}
        [pscustomobject]@{Name='Setup';Log='Setup';Purpose='Windows setup, roles and servicing';Directories=@('client','server')}
        [pscustomobject]@{Name='Forwarded events (collector subscriptions)';Log='ForwardedEvents';Purpose='Events received by Windows Event Collector';Directories=@('server')}
        [pscustomobject]@{Name='Windows PowerShell (legacy)';Log='Windows PowerShell';Purpose='Windows PowerShell engine and provider events';Directories=@('automation')}
        [pscustomobject]@{Name='PowerShell engine operational';Log='Microsoft-Windows-PowerShell/Operational';Purpose='PowerShell engine, remoting and script execution';Directories=@('automation')}
        [pscustomobject]@{Name='WLAN AutoConfig operational';Log='Microsoft-Windows-WLAN-AutoConfig/Operational';Purpose='Wi-Fi association, roaming and authentication failures';Directories=@('client')}
        [pscustomobject]@{Name='Wired AutoConfig operational';Log='Microsoft-Windows-Wired-AutoConfig/Operational';Purpose='Wired 802.1X authentication and profile failures';Directories=@('client')}
        [pscustomobject]@{Name='Network connection profiles';Log='Microsoft-Windows-NetworkProfile/Operational';Purpose='Network identification and profile changes';Directories=@('client')}
        [pscustomobject]@{Name='Hyper-V VM management service';Log='Microsoft-Windows-Hyper-V-VMMS/Admin';Purpose='VM configuration, start, migration and management failures';Directories=@('server')}
        [pscustomobject]@{Name='Hyper-V VM worker';Log='Microsoft-Windows-Hyper-V-Worker/Admin';Purpose='Guest runtime, device and VM start failures';Directories=@('server')}
        [pscustomobject]@{Name='Hyper-V virtual switch';Log='Microsoft-Windows-Hyper-V-VmSwitch/Operational';Purpose='Virtual switch, port, VLAN and VM network failures';Directories=@('server')}
        [pscustomobject]@{Name='Hyper-V hypervisor';Log='Microsoft-Windows-Hyper-V-Hypervisor/Admin';Purpose='Hypervisor startup and platform failures';Directories=@('server')}
        [pscustomobject]@{Name='Hyper-V failover clustering';Log='Microsoft-Windows-FailoverClustering/Operational';Purpose='Cluster membership, failover and live-migration context';Directories=@('server')}
        [pscustomobject]@{Name='Microsoft Defender';Log='Microsoft-Windows-Windows Defender/Operational';Purpose='Protection, scan, detection and remediation events';Directories=@('client','security')}
        [pscustomobject]@{Name='Windows Update';Log='Microsoft-Windows-WindowsUpdateClient/Operational';Purpose='Update discovery, download and installation failures';Directories=@('client','server')}
        [pscustomobject]@{Name='Group Policy';Log='Microsoft-Windows-GroupPolicy/Operational';Purpose='Policy discovery, processing and extension failures';Directories=@('client','server')}
        [pscustomobject]@{Name='Printing';Log='Microsoft-Windows-PrintService/Admin';Purpose='Print service, driver and job failures';Directories=@('client','server')}
        [pscustomobject]@{Name='Task Scheduler operational';Log='Microsoft-Windows-TaskScheduler/Operational';Purpose='Task triggers, launches, actions and result codes';Directories=@('automation')}
        [pscustomobject]@{Name='Remote Desktop sessions';Log='Microsoft-Windows-TerminalServices-LocalSessionManager/Operational';Purpose='RDP session creation, disconnect and reconnect events';Directories=@('client','server')}
        [pscustomobject]@{Name='Code Integrity operational';Log='Microsoft-Windows-CodeIntegrity/Operational';Purpose='Blocked or invalid drivers and executable images';Directories=@('client','security')}
        [pscustomobject]@{Name='BitLocker API operational';Log='Microsoft-Windows-BitLocker-API/Operational';Purpose='Encryption, TPM, protector and recovery failures';Directories=@('client','security')}
    )
}
function Get-PcEventLogDirectories {
    @(
        [pscustomobject]@{Key='1';Id='client';Name='End-user devices';Purpose='Workstation applications, networking, updates, printing and device protection'}
        [pscustomobject]@{Key='2';Id='server';Name='Servers and infrastructure';Purpose='Windows Server, Event Collector, Hyper-V and failover clustering'}
        [pscustomobject]@{Key='3';Id='automation';Name='Automation and scripting';Purpose='PowerShell engines and scheduled tasks'}
        [pscustomobject]@{Key='4';Id='security';Name='Security and access';Purpose='Audit, Defender, Code Integrity and BitLocker'}
    )
}
function Start-PcEventLogDirectory($Directory) {
    $state=@{}
    while($true){
        $choices=@(Get-PcEventLogChoices | Where-Object {$_.Directories -contains $Directory.Id})
        $menu=@(for($i=0;$i -lt $choices.Count;$i++){New-PcMenuItem ([string]($i+1)) $choices[$i].Name 'Browse' $choices[$i].Purpose})
        $answer=Read-PcCategoryMenu ('Windows > Event Logs > '+$Directory.Name) $menu $state $Directory.Purpose
        if($answer -eq 'B'){return}
        try{
            $log=$choices[([int]$answer)-1].Log
            $info=Get-WinEvent -ListLog $log -ErrorAction Stop
            if(-not $info.IsEnabled){Write-Warning "$log is disabled. No logging settings were changed.";Wait-PcMenuReturn;continue}
            Start-PcEventBrowser -DefaultLog $log -Quick
        }catch [OperationCanceledException]{continue}
        catch{Write-Warning ("Unable to read this log: {0}. Some logs need elevated access or are not installed on this PC." -f $_.Exception.Message);Wait-PcMenuReturn}
    }
}
function Start-PcEventLogMenu {
    $state=@{}
    while($true){
        $directories=@(Get-PcEventLogDirectories)
        $menu=@(foreach($directory in $directories){New-PcMenuItem $directory.Key $directory.Name 'Menu' $directory.Purpose})
        $menu+=New-PcMenuItem 'C' 'Custom log / advanced filters' 'Browse'
        $menu+=New-PcMenuItem 'L' 'List/search available logs' 'Check'
        $answer=Read-PcCategoryMenu 'Windows > Event Logs' $menu $state 'Choose a troubleshooting directory. Presets show the latest 200 candidates from the last 24 hours.'
        if($answer -eq 'B'){return}
        try{
            if($answer -eq 'C'){Start-PcEventBrowser;continue}
            if($answer -eq 'L'){Get-PcEventLogs | Format-Table -AutoSize | Out-Host;Wait-PcMenuReturn;continue}
            $directory=$directories | Where-Object Key -EQ $answer | Select-Object -First 1
            if($directory){Start-PcEventLogDirectory $directory}
        }catch [OperationCanceledException]{continue}
        catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}

function Get-PcEventLogs {
    $pattern=Read-PcInput 'Log name pattern [*]'
    if ([string]::IsNullOrWhiteSpace($pattern)) { $pattern='*' }
    # Preserve warnings for inaccessible logs; disabled logs are shown but never enabled automatically.
    Get-WinEvent -ListLog $pattern -ErrorAction Continue | Sort-Object LogName | Select-Object LogName,IsEnabled,RecordCount,LogMode,MaximumSizeInBytes
}

function Get-PcPowerPlans {
    $lines = & powercfg.exe /list 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($lines -join ' ') }
    foreach ($line in $lines) {
        if ([string]$line -match '(?i)([0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})\s+\((.*)\)') {
            [pscustomobject]@{Guid=$Matches[1];Name=$Matches[2];Active=([string]$line -match '\*\s*$')}
        }
    }
}

function Get-PcPowerOverview {
    $enclosures = @(Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop)
    $batteries = @(Get-CimInstance Win32_Battery -ErrorAction Stop)
    $portable = @($enclosures.ChassisTypes | Where-Object { $_ -in @(8,9,10,11,14,30,31,32) }).Count -gt 0
    $device = 'Desktop / other (reported chassis)'
    if ($portable) { $device = 'Laptop / portable (reported chassis)' }
    elseif ($batteries.Count -gt 0) { $device = 'Battery detected; chassis not identified as portable' }
    $plans = @(Get-PcPowerPlans)
    $active = $plans | Where-Object Active | Select-Object -First 1
    $high = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    $assessment = 'Active plan is not the standard High performance plan. Custom plans may be equivalent; power mode overlays are separate.'
    if ($active.Guid -eq $high) { $assessment = 'Standard High performance plan is active.' }
    elseif ($portable) { $assessment = 'Laptop is not using standard High performance. Consider it on AC for performance troubleshooting; Balanced can be appropriate for battery/heat.' }
    if ($high -notin $plans.Guid) { $assessment += ' High performance is not exposed on this device; no plan is created or forced.' }
    [pscustomobject]@{Device=$device;ChassisCodes=($enclosures.ChassisTypes -join ', ');BatteryCount=$batteries.Count;ActivePlan=$active.Name;PlanGuid=$active.Guid;Assessment=$assessment}
    foreach ($battery in $batteries) {
        [pscustomobject]@{Battery=$battery.Name;ChargePercent=$battery.EstimatedChargeRemaining;BatteryStatusCode=$battery.BatteryStatus;Detail='Battery/chassis values are firmware-reported; battery presence alone does not prove a laptop.'}
    }
    $plans
}

function Get-PcNicPower {
    foreach ($adapter in @(Get-NetAdapter -Physical -ErrorAction Stop)) {
        try {
            $pm = Get-NetAdapterPowerManagement -Name ([WildcardPattern]::Escape($adapter.Name)) -ErrorAction Stop
            [pscustomobject]@{Adapter=$adapter.Name;InterfaceIndex=$adapter.InterfaceIndex;Status=$adapter.Status;AllowComputerToTurnOffDevice=[string]$pm.AllowComputerToTurnOffDevice;SelectiveSuspend=[string]$pm.SelectiveSuspend;DeviceSleepOnDisconnect=[string]$pm.DeviceSleepOnDisconnect;Detail='Unsupported/blank settings are driver limitations. Disabling NIC sleep does not prevent the PC itself from sleeping.'}
        } catch { [pscustomobject]@{Adapter=$adapter.Name;InterfaceIndex=$adapter.InterfaceIndex;Status='UNAVAILABLE';Detail=$_.Exception.Message} }
    }
}

function Get-PcQualityChecks {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    [pscustomobject]@{Check='Uptime';Value=((Get-Date)-$os.LastBootUpTime).ToString();Detail='Long uptime can help explain pending maintenance; it is not itself a fault.'}
    foreach ($disk in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 3' -ErrorAction Stop)) {
        if ($disk.Size -gt 0) {
            $percent = [math]::Round(100*$disk.FreeSpace/$disk.Size,1)
            $status='PASS'; if ($percent -lt 10) { $status='WARN' }
            [pscustomobject]@{Check='Free disk space';Drive=$disk.DeviceID;FreeGiB=[math]::Round($disk.FreeSpace/1GB,2);FreePercent=$percent;Status=$status;Detail='Warning threshold: less than 10% free; use Disk usage to inspect.'}
        }
    }
    foreach ($registryPath in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')) {
        [pscustomobject]@{Check='Reboot indicator';Path=$registryPath;Present=(Test-Path -LiteralPath $registryPath -ErrorAction Stop);Detail='Checks common Windows servicing markers only; absence does not prove no restart is needed.'}
    }
}

function Start-PcDiskExplorer {
    $revision='eb3227bcdb8d6d8b91e8fc8b72aa6cc2d62e1b76'
    $expected='2528D695914F46FF8D0B60510DC8C5CC47FAE5EC844658957815DE0EB0CD7507'
    $download=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-disk-'+[guid]::NewGuid().ToString('N')+'.ps1')
    try {
        Write-Host 'Downloading verified Disk Usage 0.4.6 from D13desu/random-toolkits...'
        Invoke-WebRequest -UseBasicParsing -Uri "https://raw.githubusercontent.com/D13desu/random-toolkits/$revision/win/disk/Disk-Usage.ps1" -OutFile $download -TimeoutSec 60 -ErrorAction Stop
        if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $expected) { throw 'Disk explorer checksum mismatch. Script not executed.' }
        & $download
    } finally { if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download -Force } }
}

function Get-PcDiskHelperRuntimeReason {
    $framework=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' -ErrorAction SilentlyContinue
    if (-not $framework -or [int]$framework.Release -lt 378675) { return 'Requires .NET Framework 4.5.1+ (full Windows runtime)' }
}

function Get-PcDiskHelperPackage {
    [pscustomobject]@{
        Version='1.3.1'
        Uri='https://github.com/D13desu/random-toolkits/releases/download/disk-helper-v1.3.1/DiskHelper-1.3.1.zip'
        Sha256='B8827F9A3FA43B37F0F9D82C95BB15FC097EB7107CEE01F91B24F8F6EC1BE565'
    }
}

function Start-PcDiskHelper {
    $entry=Get-NetworkChecks | Where-Object Id -eq 'disk-helper' | Select-Object -First 1
    $availability=Get-NetworkAvailability $entry
    if (-not $availability.Available) { throw $availability.Reason }
    $package=Get-PcDiskHelperPackage
    $temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')+'\'
    $work=[IO.Path]::GetFullPath((Join-Path $temp ('toolkit-helper-'+[guid]::NewGuid().ToString('N'))))
    $null=[IO.Directory]::CreateDirectory($work)
    try {
        $archive=Join-Path $work 'helper.zip'
        Write-Host "Downloading verified Disk Usage $($package.Version)..."
        Invoke-WebRequest -UseBasicParsing -Uri $package.Uri -OutFile $archive -TimeoutSec 60 -ErrorAction Stop
        if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $package.Sha256) { throw 'Disk helper package checksum mismatch. Nothing extracted or executed.' }
        $unpacked=Join-Path $work 'package'
        Expand-Archive -LiteralPath $archive -DestinationPath $unpacked -ErrorAction Stop
        $runner=Join-Path $unpacked 'Start-DiskHelper.ps1'
        $manifest=Get-Content -LiteralPath (Join-Path $unpacked 'out/manifest.json') -Raw | ConvertFrom-Json
        if ($manifest.Version -ne $package.Version -or -not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw 'Unexpected disk helper package layout or version.' }
        # The packaged client also verifies the executable hash and version handshake.
        & $runner -HelperDirectory (Join-Path $unpacked 'out') -Engine auto
    } finally {
        # Delete only this invocation's GUID directory beneath the resolved TEMP root.
        $resolved=[IO.Path]::GetFullPath($work)
        if ($resolved.StartsWith($temp,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($resolved) -match '^toolkit-helper-[0-9a-f]{32}$') {
            if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

# BEGIN AD REPLICATION HEALTH
# Read-only AD replication evidence. Every worker is bounded; native output stays localized.
function Get-PcAdRhDefinitions {
 $names=@('Get-PcAdRhDefinitions','Invoke-PcAdRhTask','Invoke-PcAdRhNative','Get-PcAdRhMachineName','Invoke-PcAdRhRpcWorker','Test-PcRpcTarget','Initialize-PcRpcNative','Get-PcRpcEndpoints','Get-PcRpcEndpointPort')
 (@(foreach($name in $names){$cmd=Get-Command $name -CommandType Function -ErrorAction Stop;'function '+$name+' {'+"`n"+$cmd.Definition+"`n}"}) -join "`n")
}
function Invoke-PcAdRhTask {
 param([scriptblock]$Script,[object[]]$Arguments=@(),[ValidateRange(1,300)][int]$Seconds=45)
 $job=$null;$watch=[Diagnostics.Stopwatch]::StartNew();$data=@();$errors=@();$state='Failed'
 try{
  $definitions=Get-PcAdRhDefinitions
  $job=Start-Job -ScriptBlock {param($Definitions,$Text,$Values);$ErrorActionPreference='Stop';. ([scriptblock]::Create($Definitions));& ([scriptblock]::Create($Text)) @Values} -ArgumentList @($definitions,$Script.ToString(),$Arguments) -ErrorAction Stop
  $null=Wait-Job -Job $job -Timeout $Seconds
  $state=[string]$job.State
  $data=@(Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable errors)
  if($state -ne 'Completed'){$errors+=('Worker '+$state+'; '+$(if($state -eq 'Running'){'time budget '+$Seconds+'s exceeded; partial output retained'}else{[string]$job.ChildJobs[0].JobStateInfo.Reason}))}
 }catch{$errors+=$_.Exception.Message}finally{if($job){if($job.State -eq 'Running'){Stop-Job -Job $job -ErrorAction SilentlyContinue};Remove-Job -Job $job -Force -ErrorAction SilentlyContinue};$watch.Stop()}
 [pscustomobject]@{Complete=($state -eq 'Completed' -and $errors.Count -eq 0);Data=@($data);Errors=@($errors|ForEach-Object {[string]$_});DurationMs=$watch.ElapsedMilliseconds;BudgetSeconds=$Seconds}
}
function Invoke-PcAdRhNative {
 param([ValidateSet('repadmin.exe','dcdiag.exe','w32tm.exe','portqry.exe')][string]$Command,[string[]]$Arguments,[ValidateRange(1,240)][int]$Seconds=60)
 # This allowlist is shared by local and source-DC workers: no arbitrary native commands/switches.
 $valid=$false
 $joined=$Arguments -join ' '
 switch($Command){
  'repadmin.exe'{$valid=$joined -in @('/replsummary','/showrepl *','/showrepl * /csv','/queue *','/showconn *')}
  'dcdiag.exe'{$valid=$joined -in @('/test:Replications /e /v','/test:DNS /e /v /DnsRecordRegistration','/test:Advertising /e')}
  'w32tm.exe'{$valid=$joined -in @('/monitor','/query /status','/query /source');if($Arguments.Count -eq 3 -and $Arguments[0] -eq '/query' -and $Arguments[1] -match '^/computer:([A-Za-z0-9._-]+)$' -and $Arguments[2] -in @('/source','/status','/configuration')){$valid=$true}}
  'portqry.exe'{$valid=$Arguments.Count -eq 6 -and $Arguments[0] -eq '-n' -and $Arguments[1] -match '^[A-Za-z0-9._-]+$' -and ($Arguments[2..5] -join ' ') -eq '-e 135 -p TCP'}
 }
 if(-not $valid){throw 'Diagnostic command/arguments are not allowlisted.'}
 $application=Get-Command $Command -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if(-not $application){return [pscustomobject]@{Command=$Command;Arguments=$Arguments;Available=$false;ExitCode=$null;TimedOut=$false;Output='';Error='Missing executable (RSAT AD DS tools may be required); nothing installed.';Machine=$env:COMPUTERNAME}}
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$application.Source;$info.Arguments=$joined;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 try{$info.StandardOutputEncoding=[Console]::OutputEncoding;$info.StandardErrorEncoding=[Console]::OutputEncoding}catch{}
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$out=$process.StandardOutput.ReadToEndAsync();$err=$process.StandardError.ReadToEndAsync();$timedOut=-not $process.WaitForExit($Seconds*1000)
  if($timedOut){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{}}
  $outputComplete=[Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($out,$err),2000)
  $output='';$errorText='';if($out.IsCompleted){$output=$out.GetAwaiter().GetResult()};if($err.IsCompleted){$errorText=$err.GetAwaiter().GetResult()}
  [pscustomobject]@{Command=$Command;Arguments=$Arguments;Available=$true;OutputComplete=$outputComplete;ExitCode=$(if(-not $timedOut){$process.ExitCode}else{$null});TimedOut=$timedOut;Output=$output;Error=$errorText;Machine=$env:COMPUTERNAME}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Get-PcAdRhMachineName {
 $system=Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop
 if(-not $system.DNSHostName -or -not $system.PartOfDomain -or [int]$system.DomainRole -notin @(4,5)){throw 'Source DC identity/role could not be established.'}
 $name=[string]$system.DNSHostName
 if($name -notlike '*.*'){$suffix=[Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().DomainName;if(-not $suffix){$suffix=[string]$system.Domain};$name+='.'+$suffix}
 $name.TrimEnd('.').ToLowerInvariant()
}
function New-PcAdRhResult {
 param([string]$Name,[string]$Category,[ValidateSet('PASS','WARNING','FAIL','UNKNOWN')][string]$Status,[string]$Summary,$Data=$null,[string]$Source='',[bool]$HealthEvidence=$true)
 [pscustomobject]@{Name=$Name;Category=$Category;Status=$Status;Summary=$Summary;Source=$Source;ObservedUtc=[datetime]::UtcNow.ToString('o');HealthEvidence=$HealthEvidence;Data=$Data}
}
function Get-PcAdRhOverall($Results) {
 $health=@($Results|Where-Object HealthEvidence)
 if(@($health|Where-Object Status -eq 'FAIL').Count){return 'FAIL'}
 if(@($health|Where-Object Status -eq 'WARNING').Count){return 'WARNING'}
 if(-not $health.Count -or @($health|Where-Object Status -eq 'UNKNOWN').Count){return 'UNKNOWN'}
 'PASS'
}
function Get-PcAdRhDiscovery {
 # Domain enumeration errors remain explicit rather than returning a falsely complete forest.
 Invoke-PcAdRhTask -Seconds 60 -Script {
  Import-Module ActiveDirectory -ErrorAction Stop
  $forest=Get-ADForest -ErrorAction Stop;$current=Get-ADDomain -ErrorAction Stop
  $domains=@();$controllers=@();$errors=@();$limited=$false
  foreach($name in @($forest.Domains|Select-Object -First 32)){
   try{
    $domain=Get-ADDomain -Identity $name -Server $name -ErrorAction Stop
    $domains+=[pscustomobject]@{DNSRoot=$domain.DNSRoot;NetBIOSName=$domain.NetBIOSName;PDCEmulator=$domain.PDCEmulator;RIDMaster=$domain.RIDMaster;InfrastructureMaster=$domain.InfrastructureMaster}
    $found=@(Get-ADDomainController -Filter * -Server $name -ErrorAction Stop|Select-Object -First 65)
    foreach($dc in $found){$controllers+=[pscustomobject]@{HostName=$dc.HostName;Domain=$dc.Domain;Forest=$dc.Forest;Site=$dc.Site;IPv4Address=$dc.IPv4Address;IPv6Address=$dc.IPv6Address;IsReadOnly=$dc.IsReadOnly;IsGlobalCatalog=$dc.IsGlobalCatalog;OperatingSystem=$dc.OperatingSystem}}
   }catch{$errors+=($name+': '+$_.Exception.Message)}
  }
  if(@($forest.Domains).Count -gt 32 -or $controllers.Count -gt 64){$limited=$true}
  [pscustomobject]@{Forest=$forest.Name;RootDomain=$forest.RootDomain;Domain=$current.DNSRoot;SchemaMaster=$forest.SchemaMaster;DomainNamingMaster=$forest.DomainNamingMaster;Domains=$domains;Controllers=@($controllers|Sort-Object HostName -Unique|Select-Object -First 64);Errors=$errors;Limited=$limited}
 }
}
function Get-PcAdRhDependencies {
 $names=@('Get-ADForest','Get-ADDomain','Get-ADDomainController','Get-ADReplicationFailure','Get-ADReplicationPartnerMetadata','Get-ADReplicationQueueOperation','Get-ADReplicationConnection','Get-ADReplicationSiteLink','repadmin.exe','dcdiag.exe','w32tm.exe','portqry.exe','Resolve-DnsName','Test-NetConnection','Invoke-Command','Get-WinEvent')
 $module=@(Get-Module -ListAvailable ActiveDirectory -ErrorAction SilentlyContinue).Count -gt 0
 [pscustomobject]@{ActiveDirectoryModule=$module;RSAT=$(if($module){'AD PowerShell available; native AD DS tools checked independently'}else{'AD PowerShell not found; RSAT/AD DS tools required for structured forest inventory'});Tools=@(foreach($name in $names){[pscustomobject]@{Name=$name;Available=[bool](Get-Command $name -ErrorAction SilentlyContinue);Optional=($name -eq 'portqry.exe')}});Note='No dependencies are installed. PortQry availability is checked again on the selected RPC source DC. AD PowerShell can use Windows compatibility import on PowerShell 7 when required by the installed RSAT version.'}
}
function Add-PcAdRhNativeResult($Results,[string]$Category,[string]$Command,[string[]]$Arguments,[int]$Seconds=60) {
 Write-Host ('  Collecting '+$Command+' '+($Arguments -join ' ')) -ForegroundColor DarkGray
 $task=Invoke-PcAdRhTask -Seconds ($Seconds+10) -Script {param($c,$a,$s);Invoke-PcAdRhNative $c $a $s} -Arguments @($Command,$Arguments,$Seconds)
 $native=@($task.Data)|Select-Object -First 1;$status='PASS';$summary='Native command completed. Exit 0 is execution evidence, not proof of AD health; localized output retained.'
 if(-not $task.Complete -or -not $native -or -not $native.Available -or $native.TimedOut -or ($native.PSObject.Properties['OutputComplete'] -and -not $native.OutputComplete)){$status='UNKNOWN';$summary='Unavailable, timed out or failed diagnostic; inspect worker/native errors.'}
 elseif($native.ExitCode -ne 0){$status='WARNING';$summary='Native diagnostic returned exit '+$native.ExitCode+'; inspect its raw output (not parsed as English).'}
 $Results.Add((New-PcAdRhResult ($Command+' '+($Arguments -join ' ')) $Category $status $summary $task $env:COMPUTERNAME $false))
 if($status -ne 'PASS'){$Results.Add((New-PcAdRhResult ('Coverage: '+$Command+' '+($Arguments -join ' ')) 'Coverage' 'UNKNOWN' 'Diagnostic missing/failed/partial; the full report cannot establish complete health.' $null $env:COMPUTERNAME))}
}
function Add-PcAdRhReplication($Results,$Inventory,[bool]$Detailed=$false) {
 $failureTask=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory.Forest) -Script {param($forest);Import-Module ActiveDirectory -ErrorAction Stop;if(-not $forest){$forest=(Get-ADForest -ErrorAction Stop).Name};Get-ADReplicationFailure -Target $forest -Scope Forest -ErrorAction Stop|Select-Object -First 5001 Server,Partner,FailureType,FailureCount,FirstFailureTime,LastError}
 $failures=@($failureTask.Data|Select-Object -First 5000);$status='UNKNOWN';$summary='Replication failure inventory unavailable/partial.'
 if($failures.Count){$status='FAIL';$summary=($failures.Count.ToString()+' replication failure records observed; see LastError and FailureCount.')}
 elseif($failureTask.Complete){$status='PASS';$summary='No replication failure objects returned by the completed forest query.'}
 $Results.Add((New-PcAdRhResult 'Forest replication failures' 'Replication' $status $summary $failureTask $env:COMPUTERNAME))
 $partnerTask=Invoke-PcAdRhTask -Seconds 90 -Arguments @($Inventory.Forest) -Script {param($forest);Import-Module ActiveDirectory -ErrorAction Stop;if(-not $forest){$forest=(Get-ADForest -ErrorAction Stop).Name};Get-ADReplicationPartnerMetadata -Target $forest -Scope Forest -Partition * -ErrorAction Stop|Select-Object -First 5001 Server,Partner,Partition,PartnerType,LastReplicationAttempt,LastReplicationSuccess,LastReplicationResult,ConsecutiveReplicationFailures,UsnFilter,Writable}
 $partners=@($partnerTask.Data|Select-Object -First 5000);$status='PASS';$summary='Partner metadata includes last attempt/success and result codes across hosted partitions.'
 if(-not $partnerTask.Complete -or -not $partners.Count){$status='UNKNOWN';$summary='Partner metadata unavailable, partial or empty; empty does not prove a healthy topology.'}
 if(@($partners|Where-Object {($null -ne $_.LastReplicationResult -and [long]$_.LastReplicationResult -ne 0) -or [long]$_.ConsecutiveReplicationFailures -gt 0}).Count){$status='FAIL';$summary='A replication partner reports a nonzero result or consecutive failures.'}
 elseif($partners.Count){
  $unknown=@($partners|Where-Object {-not $_.LastReplicationSuccess -or [datetime]$_.LastReplicationSuccess -le [datetime]'1900-01-01' -or $null -eq $_.LastReplicationResult}).Count
  $old=@($partners|Where-Object {$_.LastReplicationSuccess -and [datetime]$_.LastReplicationSuccess -lt (Get-Date).AddHours(-24)}).Count
  if($unknown){$status='UNKNOWN';$summary='Some partner last-success/result values are unavailable.'}elseif($old -and $status -eq 'PASS'){$status='WARNING';$summary='Some last successes are older than the 24-hour review threshold; account for site schedules/offline DCs.'}
 }
 $Results.Add((New-PcAdRhResult 'Forest replication partner metadata' 'Replication' $status $summary $partnerTask $env:COMPUTERNAME))
 if(-not $failureTask.Complete -or -not $partnerTask.Complete -or @($failureTask.Data).Count -gt 5000 -or @($partnerTask.Data).Count -gt 5000){$Results.Add((New-PcAdRhResult 'Replication query coverage' 'Coverage' 'UNKNOWN' 'One query failed/returned partial output or reached its 5,000-row cap.' $null $env:COMPUTERNAME))}
 if($Detailed){Add-PcAdRhNativeResult $Results 'Replication' 'repadmin.exe' @('/showrepl','*') 90;Add-PcAdRhNativeResult $Results 'Replication' 'repadmin.exe' @('/showrepl','*','/csv') 90;Add-PcAdRhNativeResult $Results 'Replication' 'dcdiag.exe' @('/test:Replications','/e','/v') 120}
}
function Add-PcAdRhTopology($Results,$Inventory) {
 Add-PcAdRhNativeResult $Results 'Topology' 'repadmin.exe' @('/queue','*') 90
 Add-PcAdRhNativeResult $Results 'Topology' 'repadmin.exe' @('/showconn','*') 90
 if(-not $Inventory.RootDomain){$Results.Add((New-PcAdRhResult 'Topology coverage' 'Topology' 'UNKNOWN' 'Forest root unavailable; structured topology not queried.'));return}
 $task=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory) -Script {param($i);Import-Module ActiveDirectory -ErrorAction Stop
  Get-ADReplicationConnection -Filter * -Server $i.RootDomain -ErrorAction Stop|Select-Object -First 1001 Name,ReplicateFromDirectoryServer,ReplicateToDirectoryServer,EnabledConnection,AutoGenerated,InterSiteTransportProtocol
  Get-ADReplicationSiteLink -Filter * -Server $i.RootDomain -ErrorAction Stop|Select-Object -First 1001 Name,SitesIncluded,Cost,ReplicationFrequencyInMinutes
  foreach($dc in $i.Controllers){Get-ADReplicationQueueOperation -Server $dc.HostName -ErrorAction Stop|Select-Object -First 201 Server,OperationType,Partition,Partner,EnqueueTime,Priority}
 }
 $Results.Add((New-PcAdRhResult 'Connections, site links and pending operations' 'Topology' 'UNKNOWN' 'Point-in-time topology/queue evidence; native output and schedules require review. Limits: 1,001 connections/site links, 201 operations per DC; all returned rows retained, cap equality means coverage may be partial.' $task $env:COMPUTERNAME))
}
function Add-PcAdRhDns($Results,$Inventory) {
 # /DnsAll includes DynamicUpdate. Use only record registration/basic read-only checks.
 Add-PcAdRhNativeResult $Results 'DNS' 'dcdiag.exe' @('/test:DNS','/e','/v','/DnsRecordRegistration') 120
 Add-PcAdRhNativeResult $Results 'DNS' 'dcdiag.exe' @('/test:Advertising','/e') 90
 if(-not @($Inventory.Domains).Count -or -not @($Inventory.Controllers).Count){$Results.Add((New-PcAdRhResult 'DNS coverage' 'DNS' 'UNKNOWN' 'Domain/controller inventory unavailable; structured DNS queries skipped.'));return}
 $task=Invoke-PcAdRhTask -Seconds 60 -Arguments @($Inventory) -Script {param($i)
  $queries=@(foreach($domain in $i.Domains){'_ldap._tcp.dc._msdcs.'+$domain.DNSRoot;'_kerberos._tcp.'+$domain.DNSRoot;'_ldap._tcp.pdc._msdcs.'+$domain.DNSRoot});$queries+='_ldap._tcp.gc._msdcs.'+$i.Forest
  foreach($query in $queries){try{$answers=@(Resolve-DnsName -Name $query -Type SRV -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object Type -eq 'SRV'|Select-Object NameTarget,Port,Priority,Weight);[pscustomobject]@{Query=$query;Kind='SRV';Status=$(if($answers.Count){'PASS'}else{'FAIL'});Answers=$answers;Error=''}}catch{[pscustomobject]@{Query=$query;Kind='SRV';Status='UNKNOWN';Answers=@();Error=$_.Exception.Message}}}
  foreach($dc in $i.Controllers){try{$answers=@(Resolve-DnsName -Name $dc.HostName -DnsOnly -QuickTimeout -ErrorAction Stop|Where-Object IPAddress|Select-Object Name,Type,IPAddress);[pscustomobject]@{Query=$dc.HostName;Kind='DC hostname';Status=$(if($answers.Count){'PASS'}else{'FAIL'});Answers=$answers;Error=''}}catch{[pscustomobject]@{Query=$dc.HostName;Kind='DC hostname';Status='UNKNOWN';Answers=@();Error=$_.Exception.Message}}}
 }
 $status='PASS';if(-not $task.Complete -or -not @($task.Data).Count -or @($task.Data|Where-Object Status -eq 'UNKNOWN').Count){$status='UNKNOWN'};if(@($task.Data|Where-Object Status -eq 'FAIL').Count){$status='FAIL'}
 $Results.Add((New-PcAdRhResult 'DC hostnames and AD SRV records' 'DNS' $status 'Queries use this machine DNS client/resolvers; this is not per-DC resolver equivalence or proof of DNS replication. Negative/failed queries retain their errors.' $task $env:COMPUTERNAME))
}
function Add-PcAdRhTime($Results,$Inventory) {
 foreach($timeArgs in @(@('/monitor'),@('/query','/status'),@('/query','/source'))){Add-PcAdRhNativeResult $Results 'Time' 'w32tm.exe' $timeArgs 30}
 foreach($pdc in @($Inventory.Domains|Select-Object -First 8)){
  foreach($kind in @('/source','/status','/configuration')){Add-PcAdRhNativeResult $Results 'Time' 'w32tm.exe' @('/query',('/computer:'+$pdc.PDCEmulator),$kind) 20}
 }
 $Results.Add((New-PcAdRhResult 'Time synchronization assessment' 'Time' 'UNKNOWN' 'PDC Emulator source/status/configuration and local monitor output are preserved without English-label parsing. Native exit success alone cannot establish offset, upstream trust or configured-versus-active source correctness. Review raw evidence; up to 8 domain PDCs queried.' $Inventory.Domains $env:COMPUTERNAME))
}
function Invoke-PcAdRhRpcWorker {
 param([string]$ExpectedSource,[string]$Destination)
 $actual=Get-PcAdRhMachineName
 if($actual -ne $ExpectedSource.TrimEnd('.').ToLowerInvariant()){throw ('Source identity mismatch: requested '+$ExpectedSource+'; actual '+$actual+'. No tests executed.')}
 Test-PcRpcTarget $Destination
 $probe={param($target,$port);$r=Test-NetConnection -ComputerName $target -Port $port -InformationLevel Detailed -WarningAction SilentlyContinue -ErrorAction Stop;[pscustomobject]@{Computer=$env:COMPUTERNAME;Target=$target;Port=$port;RemoteAddress=[string]$r.RemoteAddress;SourceAddress=[string]$r.SourceAddress;TcpTestSucceeded=[bool]$r.TcpTestSucceeded;InterfaceAlias=$r.InterfaceAlias}}
 $mapper=Invoke-PcAdRhTask -Script $probe -Arguments @($Destination,135) -Seconds 15
 $portqry=Invoke-PcAdRhNative 'portqry.exe' @('-n',$Destination,'-e','135','-p','TCP') 20
 $enumeration=$null;$ports=@();$drs=@();$errorText=''
 if($mapper.Complete -and @($mapper.Data).Count -and $mapper.Data[0].TcpTestSucceeded){
  $address=[string]$mapper.Data[0].RemoteAddress
  try{
   $ip=$null;if(-not [Net.IPAddress]::TryParse($address,[ref]$ip)){throw 'Mapper test did not return a usable numeric address; refusing an unpinned endpoint query.'}
   $enumeration=Get-PcRpcEndpoints $address
   $drs=@($enumeration.Endpoints|Where-Object {$_.InterfaceId -eq 'e3514235-4b06-11d1-ab04-00c04fc2dcd2' -and $_.Protocol -eq 'ncacn_ip_tcp'})
   $numbers=@($drs|ForEach-Object {Get-PcRpcEndpointPort $_}|Where-Object {$null -ne $_}|Sort-Object -Unique|Select-Object -First 8)
   foreach($port in $numbers){$ports+=Invoke-PcAdRhTask -Script $probe -Arguments @($address,$port) -Seconds 15}
  }catch{$errorText=$_.Exception.GetBaseException().Message}
 }
 [pscustomobject]@{RequestedSource=$ExpectedSource;ExecutionMachine=$actual;Destination=$Destination;Mapper=$mapper;PortQry=$portqry;Enumeration=$enumeration;DrsEndpoints=$drs;DrsProbes=$ports;Error=$errorText;Note='DRS UUID e3514235-4b06-11d1-ab04-00c04fc2dcd2. Probe only its advertised TCP ports (max 8) pinned to the mapper-tested IP. Native enumeration is capped at 256 entries / 15s loop; absence in a partial list proves nothing. TCP handshake is not an authenticated DRS RPC operation or replication success.'}
}
function Get-PcAdRhRpcAssessment($Task) {
 $status='UNKNOWN';$summary='Selected source DC could not complete its diagnostic; no local substitute was used.'
 $data=@($Task.Data)|Select-Object -First 1
 if($data -and $data.Mapper){
  if($data.Mapper.Complete -and @($data.Mapper.Data).Count -and -not $data.Mapper.Data[0].TcpTestSucceeded){$status='FAIL';$summary='TCP 135 handshake failed from the verified source DC.'}
  elseif(@($data.DrsProbes).Count){
   if(@($data.DrsProbes|Where-Object {$_.Complete -and @($_.Data).Count -and -not $_.Data[0].TcpTestSucceeded}).Count){$status='FAIL';$summary='An advertised DRS TCP port failed from the verified source DC.'}
   elseif(@($data.DrsProbes|Where-Object {-not $_.Complete -or -not @($_.Data).Count}).Count){$summary='Some DRS TCP probes were unavailable or timed out.'}
   else{$summary='Mapper and observed DRS TCP port handshakes succeeded from the verified source DC. Authenticated DRS RPC/service operation health remains UNKNOWN.'}
  }else{$summary='TCP 135 alone cannot establish DRS reachability; no valid DRS TCP endpoint/probe was obtained.'}
 }
 New-PcAdRhResult 'Selected DC-to-DC RPC path' 'RPC' $status $summary $Task $(if($data){$data.ExecutionMachine}else{'Not verified'})
}
function Add-PcAdRhRpc($Results,[string]$Source,[string]$Destination) {
 if(-not $Source -or -not $Destination){$Results.Add((New-PcAdRhResult 'DC-to-DC RPC coverage' 'RPC' 'UNKNOWN' 'No DC pair selected/discovered; no local fallback executed.'));return}
 $local=Invoke-PcAdRhTask -Seconds 12 -Script {Get-PcAdRhMachineName}
 $isLocal=$local.Complete -and @($local.Data).Count -eq 1 -and [string]$local.Data[0] -eq $Source
 $task=Invoke-PcAdRhTask -Seconds 180 -Arguments @($Source,$Destination,$isLocal) -Script {param($s,$d,$local)
  if($local){Invoke-PcAdRhRpcWorker $s $d}else{
   $definitions=Get-PcAdRhDefinitions
   $option=New-PSSessionOption -OpenTimeout 5000 -OperationTimeout 20000
   Invoke-Command -ComputerName $s -SessionOption $option -ScriptBlock {param($defs,$source,$dest);$ErrorActionPreference='Stop';. ([scriptblock]::Create($defs));Invoke-PcAdRhRpcWorker $source $dest} -ArgumentList @($definitions,$s,$d) -ErrorAction Stop
  }
 }
 $Results.Add((Get-PcAdRhRpcAssessment $task))
 $Results.Add((New-PcAdRhResult 'RPC scope' 'Coverage' 'UNKNOWN' 'Only the explicitly selected directed DC pair is tested. This is not forest-wide RPC coverage; reverse direction is a separate test. WinRM/credential failure is not destination RPC failure.'))
}
function Add-PcAdRhEvents($Results,$Inventory) {
 foreach($dc in $Inventory.Controllers){
  $task=Invoke-PcAdRhTask -Seconds 15 -Arguments @($dc.HostName) -Script {param($server)
   $filter=@{LogName='Directory Service';StartTime=(Get-Date).AddHours(-24);Level=@(1,2,3)}
   try{$events=@(Get-WinEvent -ComputerName $server -FilterHashtable $filter -MaxEvents 25 -ErrorAction Stop)}catch{if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){return [pscustomobject]@{Empty=$true;Server=$server}};throw}
   foreach($event in $events){$message='';$xml='';try{$message=[string]$event.Message}catch{$message=$_.Exception.Message};try{$xml=$event.ToXml()}catch{};[pscustomobject]@{Server=$server;Id=$event.Id;Level=$event.Level;Time=$event.TimeCreated;RecordId=$event.RecordId;Provider=$event.ProviderName;Message=$message;Xml=$xml}}
  }
  $status='UNKNOWN';$summary='Directory Service log query incomplete/unavailable.'
  if($task.Complete -and @($task.Data).Count){if($task.Data[0].Empty){$status='PASS';$summary='No warnings/errors returned in retained Directory Service events for the past 24h; not proof of no past failures.'}else{$status='WARNING';$summary='Directory Service warnings/errors observed (latest 25, past 24h); review IDs, full messages and XML; cap may omit older events.'}}
  $Results.Add((New-PcAdRhResult ('Directory Service events: '+$dc.HostName) 'Events' $status $summary $task $env:COMPUTERNAME))
 }
 if(-not @($Inventory.Controllers).Count){$Results.Add((New-PcAdRhResult 'Directory Service event coverage' 'Events' 'UNKNOWN' 'No discovered controllers available for event queries.'))}
}
function New-PcAdRhReport {
 param([ValidateSet('Quick','Detailed','Topology','DNS','Time','RPC','Full')][string]$Mode='Quick',[string]$Source='',[string]$Destination='',$Discovery=$null)
 $start=[datetime]::UtcNow.ToString('o');$results=New-Object 'Collections.Generic.List[object]';$dependencies=Get-PcAdRhDependencies
 if(-not $Discovery){$Discovery=Get-PcAdRhDiscovery}
 $inventory=@($Discovery.Data)|Select-Object -First 1
 $discoveryStatus='PASS';if(-not $Discovery.Complete -or -not $inventory -or @($inventory.Errors).Count -or $inventory.Limited -or -not @($inventory.Controllers).Count){$discoveryStatus='UNKNOWN'}
 $results.Add((New-PcAdRhResult 'Domain, forest, controllers and FSMO inventory' 'Inventory' $discoveryStatus 'Structured forest discovery; domain errors and 32-domain/64-DC caps are explicit. FSMO roles are observed inventory, not availability tests.' $Discovery $env:COMPUTERNAME))
 if(-not $inventory){$inventory=[pscustomobject]@{Domains=@();Controllers=@();Forest='';Domain='';RootDomain='';Errors=@('Structured discovery unavailable');Limited=$true}}
 switch($Mode){
  'Quick'{Add-PcAdRhNativeResult $results 'Replication' 'repadmin.exe' @('/replsummary') 60;Add-PcAdRhReplication $results $inventory}
  'Detailed'{Add-PcAdRhReplication $results $inventory $true}
  'Topology'{Add-PcAdRhTopology $results $inventory}
  'DNS'{Add-PcAdRhDns $results $inventory}
  'Time'{Add-PcAdRhTime $results $inventory}
  'RPC'{Add-PcAdRhRpc $results $Source $Destination}
  'Full'{Add-PcAdRhNativeResult $results 'Replication' 'repadmin.exe' @('/replsummary') 60;Add-PcAdRhReplication $results $inventory $true;Add-PcAdRhTopology $results $inventory;Add-PcAdRhDns $results $inventory;Add-PcAdRhTime $results $inventory;Add-PcAdRhRpc $results $Source $Destination;Add-PcAdRhEvents $results $inventory}
 }
 [pscustomobject]@{SchemaVersion=1;ToolkitVersion=$script:PcToolkitVersion;Type='ADReplicationHealth';Mode=$Mode;StartedUtc=$start;FinishedUtc=[datetime]::UtcNow.ToString('o');Collector=$env:COMPUTERNAME;Domain=$inventory.Domain;Forest=$inventory.Forest;Dependencies=$dependencies;Inventory=$inventory;SourceDC=$Source;DestinationDC=$Destination;Overall=(Get-PcAdRhOverall $results);Results=@($results.ToArray());Note='Diagnostic only. PASS is scoped to the named observation; native exit 0 does not prove replication health. UNKNOWN coverage, raw-only time assessment and untested RPC application operations remain visible. Warning/failure precedence never erases UNKNOWN rows. Forest-wide native checks can be slow; Ctrl+C cancels. No secrets/credentials requested or stored; exports contain sensitive topology/account/event data.'}
}
function Show-PcAdRhReport($Report) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Report.Results.Count;$i++){$r=$Report.Results[$i];$color=switch($r.Status){'PASS'{'Green'} 'WARNING'{'Yellow'} 'FAIL'{'Red'} default{'Magenta'}};[pscustomobject]@{Id=[string]$i;Label=('['+$r.Status+'] '+$r.Name);Detail=$r.Summary;LabelParts=@([pscustomobject]@{Text=('['+$r.Status+'] '+$r.Name);Color=$color});Record=$r}})
  $choice=Show-PcMenu -Title 'AD replication health report' -Items $rows -State $state -Filterable -HeaderLines @(('Overall: '+$Report.Overall+' | Mode: '+$Report.Mode+' | Collector: '+$Report.Collector),('Domain: '+$Report.Domain+' | Forest: '+$Report.Forest),('UTC: '+$Report.StartedUtc+' to '+$Report.FinishedUtc),'E: export JSON/CSV | D: dependencies, coverage and scope | Select: full evidence/raw output') -Commands @{E='Export';D='Coverage'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 14|Out-Host;Wait-PcMenuReturn;continue}
  if($choice.Command -eq 'E'){Write-Host 'Use JSON for the complete timestamped report and raw evidence; CSV contains summary rows only. Existing files are never overwritten.';Export-PcSearchResults $Report}
  else{$Report|Select-Object Collector,SourceDC,DestinationDC,Dependencies,Inventory,Note|ConvertTo-Json -Depth 12|Out-Host}
  Wait-PcMenuReturn
 }
}
function Select-PcAdRhController($Inventory,[string]$Title,[string]$Exclude='') {
 $rows=@(foreach($dc in $Inventory.Controllers){if($dc.HostName -ne $Exclude){[pscustomobject]@{Id=$dc.HostName;Label=$dc.HostName;Detail=($dc.Site+' | '+$dc.Domain);Record=$dc}}})
 $selection=Show-PcMenu -Title $Title -Items $rows -State @{} -Filterable -HeaderLines @('RPC tests run on the chosen source DC, using existing WinRM/current-account permissions when remote. Nothing is enabled or installed.')
 if($selection.Action -eq 'Select'){return [string]$selection.Item.Record.HostName}
 ''
}
function Start-PcAdReplicationHealth {
 $state=@{}
 while($true){
  $choice=Read-PcCategoryMenu -Title 'Windows > Active Directory > Replication Health' -State $state -Description @('Diagnostic only. Forest-wide native checks may take minutes; each worker has a timeout.','Reports preserve raw output and UNKNOWN coverage. Exports follow existing JSON/CSV conventions.') -Items @(
   (New-PcMenuItem '1' 'Quick replication health check'),(New-PcMenuItem '2' 'Detailed replication diagnostics'),(New-PcMenuItem '3' 'Replication queues and topology'),(New-PcMenuItem '4' 'DNS health check'),(New-PcMenuItem '5' 'Time synchronisation check'),(New-PcMenuItem '6' 'RPC connectivity diagnostics'),(New-PcMenuItem '7' 'Full replication health report'),(New-PcMenuItem '8' 'Return to previous menu'))
  if($choice -in @('B','8')){return}
  try{
   $modes=@{'1'='Quick';'2'='Detailed';'3'='Topology';'4'='DNS';'5'='Time';'6'='RPC';'7'='Full'};$mode=$modes[$choice];if(-not $mode){continue}
   if($mode -ne 'Quick' -and (Read-Host 'Run these read-only forest diagnostics now? They can be slow and contact multiple DCs. [y/N]') -notmatch '^(?i:y|yes)$'){continue}
   $source='';$destination='';$discovery=$null
   if($mode -in @('RPC','Full')){
    Write-Host 'Discovering domain controllers...' -ForegroundColor Cyan;$discovery=Get-PcAdRhDiscovery;$inventory=@($discovery.Data)|Select-Object -First 1
    if($inventory -and @($inventory.Controllers).Count -ge 2){$source=Select-PcAdRhController $inventory 'Select source domain controller';if(-not $source){continue};$destination=Select-PcAdRhController $inventory 'Select destination domain controller' $source;if(-not $destination){continue}}
    else{Write-Warning 'Fewer than two DCs discovered. RPC will be UNKNOWN; other full-report evidence can still be collected.'}
   }
   Write-Host ('Collecting '+$mode+' replication health evidence...') -ForegroundColor Cyan
   $report=New-PcAdRhReport -Mode $mode -Source $source -Destination $destination -Discovery $discovery
   Show-PcAdRhReport $report
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
# END AD REPLICATION HEALTH

function Get-AdContext {
    try {
        $computer = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
        $role = 'Unknown'
        if ($null -ne $computer.DomainRole) {
            if ($computer.PartOfDomain -and [int]$computer.DomainRole -in @(4,5)) { $role = 'Domain controller' }
            elseif ($computer.PartOfDomain -and [int]$computer.DomainRole -in @(1,3)) { $role = 'Domain member' }
            elseif (-not $computer.PartOfDomain -and [int]$computer.DomainRole -in @(0,2)) { $role = 'Workgroup' }
        }
        [pscustomobject]@{Computer=$computer.Name; Domain=$computer.Domain; Role=$role; Detail='Local Windows domain membership (Entra join is not AD domain membership).'}
    } catch {
        [pscustomobject]@{Computer=$env:COMPUTERNAME; Domain=$null; Role='Unknown'; Detail=$_.Exception.Message}
    }
}

function Invoke-AdNative {
    param([string]$Command, [string[]]$Arguments)
    $output = & $Command @Arguments 2>&1
    $code = $LASTEXITCODE
    $status = 'PASS'
    if ($code -ne 0) { $status = 'WARN' }
    # Preserve localized output. Exit status is not proof of overall AD health.
    [pscustomobject]@{Test=$Command; Arguments=($Arguments -join ' '); Status=$status; ExitCode=$code; Detail=($output -join [Environment]::NewLine)}
}

function Get-AdController {
    param([string]$Requested)
    if ($Requested) {
        Test-NetworkTarget $Requested
        if ([Uri]::CheckHostName($Requested) -ne [UriHostNameType]::Dns) { throw 'Use a DC hostname, not an IP address, for authenticated domain checks.' }
        return $Requested
    }
    Add-Type -AssemblyName System.DirectoryServices -ErrorAction Stop
    $domainObject = $null
    $dcObject = $null
    try {
        $domainObject = [DirectoryServices.ActiveDirectory.Domain]::GetComputerDomain()
        $dcObject = $domainObject.FindDomainController()
        $dcObject.Name
    } finally {
        if ($dcObject) { $dcObject.Dispose() }
        if ($domainObject) { $domainObject.Dispose() }
    }
}

function Get-AdDiscovery {
    param($Context)
    Test-NetworkTarget $Context.Domain
    Invoke-AdNative 'nltest.exe' @('/dsgetdc:' + $Context.Domain)
    Invoke-AdNative 'nltest.exe' @('/dsgetsite')
}

function Get-AdDns {
    param($Context)
    Test-NetworkTarget $Context.Domain
    foreach ($prefix in @('_ldap._tcp.dc._msdcs.', '_kerberos._tcp.')) {
        $name = $prefix + $Context.Domain
        try {
            $records = @(Resolve-DnsName -Name $name -Type SRV -DnsOnly -ErrorAction Stop | Where-Object { $_.Type -eq 'SRV' })
            if ($records.Count -eq 0) { throw 'No SRV records returned.' }
            foreach ($record in $records) {
                [pscustomobject]@{Test='AD SRV'; Query=$name; Status='PASS'; Target=$record.NameTarget; Port=$record.Port; Priority=$record.Priority; Weight=$record.Weight}
            }
            foreach ($dcName in @($records.NameTarget | Select-Object -Unique)) {
                try {
                    $addresses = @(Resolve-DnsName -Name $dcName -DnsOnly -ErrorAction Stop | Where-Object { $_.IPAddress })
                    if ($addresses.Count -eq 0) { throw 'No address records returned.' }
                    [pscustomobject]@{Test='DC address'; Target=$dcName; Status='PASS'; Detail=($addresses.IPAddress -join ', ')}
                } catch { [pscustomobject]@{Test='DC address'; Target=$dcName; Status='WARN'; Detail=$_.Exception.Message} }
            }
        } catch { [pscustomobject]@{Test='AD SRV'; Query=$name; Status='WARN'; Detail=$_.Exception.Message} }
    }
}

function Test-AdSecureChannel {
    param([string]$Controller)
    # Recheck role even when called directly; this command is invalid on DCs.
    $context = Get-AdContext
    if ($context.Role -ne 'Domain member') { throw 'Secure-channel testing applies only to domain-member computers; not DCs, workgroups, or unknown roles.' }
    $parameters = @{ErrorAction='Stop'}
    if ($Controller) { $parameters.Server = Get-AdController $Controller }
    $healthy = Test-ComputerSecureChannel @parameters
    $status = 'WARN'
    if ($healthy) { $status = 'PASS' }
    $serverLabel = 'Automatically selected'
    if ($Controller) { $serverLabel = $Controller }
    [pscustomobject]@{Test='Computer secure channel'; Target=$serverLabel; Status=$status; Detail="Secure channel healthy: $healthy. No repair attempted."}
}

function Get-AdTime {
    param([string]$Controller)
    Invoke-AdNative 'w32tm.exe' @('/query','/source')
    Invoke-AdNative 'w32tm.exe' @('/query','/status')
    $dcName = Get-AdController $Controller
    Invoke-AdNative 'w32tm.exe' @('/stripchart',('/computer:' + $dcName),'/samples:3','/dataonly')
}

function Test-AdShares {
    param([string]$Controller)
    $dcName = Get-AdController $Controller
    foreach ($share in @('SYSVOL','NETLOGON')) {
        $path = '\\' + $dcName + '\' + $share
        try {
            $null = Get-Item -LiteralPath $path -ErrorAction Stop
            [pscustomobject]@{Test='Share access'; Target=$path; Status='PASS'; Detail='Share root accessible using current Windows credentials; contents/replication not validated.'}
        } catch {
            [pscustomobject]@{Test='Share access'; Target=$path; Status='WARN'; Detail=$_.Exception.Message}
        }
    }
}

function Get-AdIdentity {
    Invoke-AdNative 'whoami.exe' @('/all')
    Invoke-AdNative 'klist.exe' @()
    Invoke-AdNative 'klist.exe' @('sessions')
}

function Test-AdDcPorts {
    param([string]$Controller)
    $dcName = Get-AdController $Controller
    $services = @(
        [pscustomobject]@{Name='DNS';Port=53;Detail='TCP only; UDP DNS is not tested.'}
        [pscustomobject]@{Name='Kerberos';Port=88;Detail='Kerberos authentication.'}
        [pscustomobject]@{Name='RPC endpoint mapper';Port=135;Detail='RPC endpoint discovery; dynamic RPC ports are not tested.'}
        [pscustomobject]@{Name='LDAP';Port=389;Detail='LDAP TCP reachability; bind and directory health are not tested.'}
        [pscustomobject]@{Name='SMB';Port=445;Detail='SMB transport used by SYSVOL and NETLOGON.'}
        [pscustomobject]@{Name='Kerberos password';Port=464;Detail='Kerberos password change service.'}
        [pscustomobject]@{Name='LDAPS';Port=636;Detail='TLS handshake and certificate validity are not tested.'}
        [pscustomobject]@{Name='Global Catalog';Port=3268;Detail='Global Catalog LDAP.'}
        [pscustomobject]@{Name='Global Catalog TLS';Port=3269;Detail='TLS handshake and certificate validity are not tested.'}
        [pscustomobject]@{Name='AD Web Services';Port=9389;Detail='Used by the ActiveDirectory PowerShell module.'}
    )
    foreach ($service in $services) {
        $result = Test-NetworkTcp $dcName $service.Port 2000
        $detail = $result.Detail
        if ($result.Status -eq 'PASS') { $detail = $service.Detail }
        [pscustomobject]@{
            Test='AD DC port'
            Target=$result.Target
            Service=$service.Name
            Port=$service.Port
            Status=$result.Status
            Milliseconds=$result.Milliseconds
            Detail=$detail
        }
    }
}

function Invoke-AdLdapRootDseRequest {
    param([string]$Controller, [string[]]$Attributes)
    Add-Type -AssemblyName System.DirectoryServices.Protocols -ErrorAction Stop
    $connection = [System.DirectoryServices.Protocols.LdapConnection]::new($Controller)
    try {
        $connection.AuthType = [System.DirectoryServices.Protocols.AuthType]::Negotiate
        $connection.Timeout = [timespan]::FromSeconds(10)
        $connection.SessionOptions.ProtocolVersion = 3
        $request = [System.DirectoryServices.Protocols.SearchRequest]::new(
            '',
            '(objectClass=*)',
            [System.DirectoryServices.Protocols.SearchScope]::Base,
            $Attributes
        )
        $connection.SendRequest($request)
    } finally {
        $connection.Dispose()
    }
}

function ConvertFrom-AdRootDseResponse {
    param($Response, [string]$Controller, [string[]]$Attributes)
    if ($Response.Entries.Count -ne 1) { throw "RootDSE returned $($Response.Entries.Count) entries; expected one." }
    $attributeSet = $Response.Entries[0].Attributes
    $row = [ordered]@{Test='LDAP RootDSE';Target=$Controller;Status='PASS'}
    foreach ($attribute in $Attributes) {
        $raw = $null
        if ($attributeSet -is [Collections.IDictionary]) {
            if ($attributeSet.Contains($attribute)) { $raw = $attributeSet[$attribute] }
        } elseif ($attributeSet.Contains($attribute)) {
            $raw = $attributeSet[$attribute].GetValues([string])
        }
        $row[$attribute] = @($raw) -join '; '
    }
    [pscustomobject]$row
}

function Get-AdRootDse {
    param([string]$Controller)
    $dcName = Get-AdController $Controller
    $attributes = @(
        'dnsHostName','defaultNamingContext','rootDomainNamingContext','configurationNamingContext',
        'schemaNamingContext','domainControllerFunctionality','domainFunctionality','forestFunctionality',
        'isGlobalCatalogReady','isSynchronized','supportedLDAPVersion','supportedSASLMechanisms'
    )
    try {
        $response = Invoke-AdLdapRootDseRequest $dcName $attributes
        ConvertFrom-AdRootDseResponse $response $dcName $attributes
    } catch {
        [pscustomobject]@{Test='LDAP RootDSE';Target=$dcName;Status='WARN';Detail=$_.Exception.Message}
    }
}

function Get-AdFsmoRoles {
    param($Context)
    Test-NetworkTarget $Context.Domain
    Invoke-AdNative 'netdom.exe' @('query',('/domain:' + $Context.Domain),'FSMO')
}

function Get-AdReplicationHealth {
    param([string]$Controller)
    $dcName = Get-AdController $Controller
    Invoke-AdNative 'repadmin.exe' @('/replsummary',$dcName,'/bysrc','/bydest','/sort:delta')
    Invoke-AdNative 'repadmin.exe' @('/showrepl',$dcName,'/all')
    Invoke-AdNative 'repadmin.exe' @('/queue',$dcName)
}

function Get-AdDcDiagnostics {
    param([string]$Controller)
    $dcName = Get-AdController $Controller
    foreach ($test in @('Advertising','Services','NetLogons','SysVolCheck','DFSREvent','Replications','DNS')) {
        Invoke-AdNative 'dcdiag.exe' @(('/s:' + $dcName),('/test:' + $test))
    }
}

function Get-AdEventSummary {
    param([string]$Controller, [ValidateRange(1,168)][int]$Hours = 24)
    $dcName = Get-AdController $Controller
    $start = (Get-Date).AddHours(-$Hours)
    $sources = @(
        [pscustomobject]@{Name='Directory Service';Log='Directory Service';Providers=@()}
        [pscustomobject]@{Name='DNS Server';Log='DNS Server';Providers=@()}
        [pscustomobject]@{Name='DFS Replication';Log='DFS Replication';Providers=@()}
        [pscustomobject]@{Name='Netlogon and KDC';Log='System';Providers=@('NETLOGON','Microsoft-Windows-Kerberos-Key-Distribution-Center')}
    )
    foreach ($source in $sources) {
        try {
            $null = Get-WinEvent -ListLog $source.Log -ComputerName $dcName -ErrorAction Stop
            $filter = @{LogName=$source.Log;StartTime=$start;Level=@(1,2,3)}
            if ($source.Providers.Count) { $filter.ProviderName = $source.Providers }
            $events = @(Get-WinEvent -ComputerName $dcName -FilterHashtable $filter -MaxEvents 25 -ErrorAction SilentlyContinue)
            if (-not $events.Count) {
                [pscustomobject]@{Test='AD event summary';Target=$dcName;Source=$source.Name;Status='PASS';Detail="No critical, error, or warning events returned in the last $Hours hours."}
                continue
            }
            foreach ($event in $events) {
                $message = ([string]$event.Message -replace '\s+',' ').Trim()
                if ($message.Length -gt 500) { $message = $message.Substring(0,497) + '...' }
                [pscustomobject]@{Test='AD event summary';Target=$dcName;Source=$source.Name;Status='WARN';Time=$event.TimeCreated;Provider=$event.ProviderName;Id=$event.Id;Level=$event.LevelDisplayName;Detail=$message}
            }
        } catch {
            [pscustomobject]@{Test='AD event summary';Target=$dcName;Source=$source.Name;Status='WARN';Detail=$_.Exception.Message}
        }
    }
}

function Test-AdObjectIdentity {
    param([string]$Identity)
    if ([string]::IsNullOrWhiteSpace($Identity) -or $Identity.Length -gt 512 -or $Identity -match '[\x00-\x1F\x7F]') {
        throw 'Enter one user or computer identity (SAM name, distinguished name, GUID, or SID).'
    }
}

function Get-AdUserDiagnostic {
    param([string]$Identity)
    Test-AdObjectIdentity $Identity
    $properties=@('Enabled','LockedOut','PasswordExpired','PasswordLastSet','PasswordNeverExpires','LastBadPasswordAttempt','BadPwdCount','LastLogonDate','UserPrincipalName','AccountExpirationDate')
    $user=Get-ADUser -Identity $Identity -Properties $properties -ErrorAction Stop
    [pscustomobject]@{
        Test='AD user';SamAccountName=$user.SamAccountName;UserPrincipalName=$user.UserPrincipalName;Enabled=$user.Enabled;LockedOut=$user.LockedOut
        PasswordExpired=$user.PasswordExpired;PasswordNeverExpires=$user.PasswordNeverExpires;PasswordLastSet=$user.PasswordLastSet
        LastBadPasswordAttempt=$user.LastBadPasswordAttempt;BadPasswordCount=$user.BadPwdCount;LastLogonEstimate=$user.LastLogonDate
        AccountExpiration=$user.AccountExpirationDate;DistinguishedName=$user.DistinguishedName
        Detail='LastLogonDate is replicated and approximate; this check does not reset passwords, unlock accounts, or change directory data.'
    }
}

function Get-AdComputerDiagnostic {
    param([string]$Identity)
    Test-AdObjectIdentity $Identity
    $properties=@('Enabled','OperatingSystem','OperatingSystemVersion','LastLogonDate','DNSHostName','TrustedForDelegation','TrustedToAuthForDelegation','ServicePrincipalName','PasswordLastSet')
    $computer=Get-ADComputer -Identity $Identity -Properties $properties -ErrorAction Stop
    [pscustomobject]@{
        Test='AD computer';Name=$computer.Name;DNSHostName=$computer.DNSHostName;Enabled=$computer.Enabled;OperatingSystem=$computer.OperatingSystem
        OperatingSystemVersion=$computer.OperatingSystemVersion;LastLogonEstimate=$computer.LastLogonDate;PasswordLastSet=$computer.PasswordLastSet
        TrustedForDelegation=$computer.TrustedForDelegation;TrustedToAuthForDelegation=$computer.TrustedToAuthForDelegation
        ServicePrincipalNames=@($computer.ServicePrincipalName) -join '; ';DistinguishedName=$computer.DistinguishedName
        Detail='LastLogonDate is replicated and approximate; delegation flags and SPNs are reported without changing the computer object.'
    }
}

function Test-AdSpnValue {
    param([string]$Spn)
    if ([string]::IsNullOrWhiteSpace($Spn) -or $Spn.Length -gt 512 -or $Spn.StartsWith('-') -or
        $Spn -match '[\s\x00-\x1F\x7F*?]' -or $Spn -notmatch '^[^/]+/.+$') {
        throw 'Enter one exact SPN without wildcards (for example HTTP/server.example.com).'
    }
}

function Find-AdSpn {
    param([string]$Spn)
    Test-AdSpnValue $Spn
    Invoke-AdNative 'setspn.exe' @('-Q',$Spn)
}

function Find-AdDuplicateSpn {
    Invoke-AdNative 'setspn.exe' @('-F','-X')
}

function Find-AdSubnetMapping {
    param([string]$Address,[object[]]$Subnets)
    $number=ConvertTo-DiscoveryNumber $Address
    $candidates=@()
    foreach($subnet in $Subnets){
        if([string]$subnet.Name -notmatch '^(\d{1,3}(?:\.\d{1,3}){3})/(\d|[12]\d|3[0-2])$'){continue}
        $prefix=[int]$Matches[2]
        $base=ConvertTo-DiscoveryNumber $Matches[1]
        [uint64]$size=[math]::Pow(2,32-$prefix)
        if([uint64]([math]::Floor($number/[double]$size)*$size) -eq $base){$candidates+=[pscustomobject]@{Subnet=$subnet;Prefix=$prefix}}
    }
    $candidates | Sort-Object Prefix -Descending | Select-Object -First 1
}

function Get-AdSiteSubnetDiagnostic {
    $siteResult=Invoke-AdNative 'nltest.exe' @('/dsgetsite')
    $currentSite='Unavailable'
    if($siteResult.ExitCode -eq 0){$currentSite=@($siteResult.Detail -split '[\r\n]+' | Where-Object {-not [string]::IsNullOrWhiteSpace($_)})[0].Trim()}
    $subnets=@(Get-ADReplicationSubnet -Filter * -Properties Site -ErrorAction Stop)
    $addresses=@(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object {$_.IPAddress -notmatch '^(127\.|169\.254\.|0\.0\.0\.0$)'})
    if(-not $addresses.Count){return [pscustomobject]@{Test='AD site/subnet';Status='WARN';CurrentSite=$currentSite;Detail='No usable local IPv4 addresses were found.'}}
    foreach($address in $addresses){
        $mapping=Find-AdSubnetMapping $address.IPAddress $subnets
        if(-not $mapping){[pscustomobject]@{Test='AD site/subnet';Status='WARN';Address=$address.IPAddress;Interface=$address.InterfaceAlias;CurrentSite=$currentSite;Detail='No matching IPv4 subnet object exists in Active Directory.'};continue}
        $site=[string]$mapping.Subnet.Site;$siteName=$site
        if($site -match '^CN=([^,]+)'){$siteName=$Matches[1]}
        $status=if($siteResult.ExitCode -eq 0 -and $siteName -eq $currentSite){'PASS'}else{'WARN'}
        [pscustomobject]@{Test='AD site/subnet';Status=$status;Address=$address.IPAddress;Interface=$address.InterfaceAlias;CurrentSite=$currentSite;MappedSubnet=$mapping.Subnet.Name;MappedSite=$siteName;Detail='Uses the longest matching IPv4 AD subnet. VPN and virtual adapters may legitimately map differently.'}
    }
}

function Test-AdPrivateIpv4 {
    param([string]$Address)
    $parsed=$null
    if(-not [Net.IPAddress]::TryParse($Address,[ref]$parsed) -or $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork){return $false}
    $bytes=$parsed.GetAddressBytes()
    return $bytes[0] -eq 10 -or ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or ($bytes[0] -eq 192 -and $bytes[1] -eq 168) -or $bytes[0] -eq 127 -or ($bytes[0] -eq 169 -and $bytes[1] -eq 254)
}

function Get-AdDnsClientQuality {
    param($Context)
    $query='_ldap._tcp.dc._msdcs.'+$Context.Domain
    $rows=@(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object {$_.ServerAddresses.Count})
    if(-not $rows.Count){return [pscustomobject]@{Test='AD DNS client';Status='WARN';Query=$query;Detail='No configured IPv4 DNS servers were reported.'}}
    foreach($row in $rows){foreach($server in @($row.ServerAddresses)){
        $public=-not (Test-AdPrivateIpv4 $server)
        try{
            $records=@(Resolve-DnsName -Server $server -Name $query -Type SRV -DnsOnly -ErrorAction Stop | Where-Object {$_.Type -eq 'SRV'})
            if(-not $records.Count){throw 'No AD domain-controller SRV records returned.'}
            $status=if($public){'WARN'}else{'PASS'}
            $detail="Returned $($records.Count) AD SRV record(s)."
            if($public){$detail+=' Resolver is publicly routable; verify it is an approved authoritative/internal AD DNS service.'}
            [pscustomobject]@{Test='AD DNS client';Status=$status;Interface=$row.InterfaceAlias;Server=$server;Query=$query;Targets=@($records.NameTarget | Select-Object -Unique) -join ', ';Detail=$detail}
        }catch{[pscustomobject]@{Test='AD DNS client';Status='WARN';Interface=$row.InterfaceAlias;Server=$server;Query=$query;Detail=$_.Exception.Message}}
    }}
}

function Get-AdChecks {
    @(
        [pscustomobject]@{Key='20';Id='ad-replication-health';Name='Replication Health (forest diagnostics and report)';MinPS='5.0';Commands=@();Admin=$false;Roles=@('Domain member','Domain controller');Action={param($c,$dc) Start-PcAdReplicationHealth}}
        [pscustomobject]@{Key='1'; Id='ad-context'; Name='Domain membership and machine role'; MinPS='5.0'; Commands=@('Get-CimInstance'); Admin=$false; Roles=@(); Action={param($c,$dc) $c}}
        [pscustomobject]@{Key='2'; Id='ad-discovery'; Name='DC discovery and AD site'; MinPS='5.0'; Commands=@('nltest.exe'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdDiscovery $c}}
        [pscustomobject]@{Key='3'; Id='ad-dns'; Name='AD LDAP / Kerberos SRV and DC addresses'; MinPS='5.0'; Commands=@('Resolve-DnsName'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdDns $c}}
        [pscustomobject]@{Key='4'; Id='ad-secure'; Name='Computer secure channel (no repair)'; MinPS='5.0'; Commands=@('Test-ComputerSecureChannel'); Admin=$false; Roles=@('Domain member'); Action={param($c,$dc) Test-AdSecureChannel $dc}}
        [pscustomobject]@{Key='5'; Id='ad-time'; Name='Time source / status and DC offset'; MinPS='5.0'; Commands=@('w32tm.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdTime $dc}}
        [pscustomobject]@{Key='6'; Id='ad-shares'; Name='SYSVOL and NETLOGON access'; MinPS='5.0'; Commands=@(); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Test-AdShares $dc}}
        [pscustomobject]@{Key='7'; Id='ad-identity'; Name='Current identity and Kerberos tickets / sessions'; MinPS='5.0'; Commands=@('whoami.exe','klist.exe'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdIdentity}}
        [pscustomobject]@{Key='8'; Id='ad-ports'; Name='Domain controller service ports'; MinPS='5.0'; Commands=@(); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Test-AdDcPorts $dc}}
        [pscustomobject]@{Key='9'; Id='ad-rootdse'; Name='LDAP RootDSE capabilities and naming contexts'; MinPS='5.0'; Commands=@(); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdRootDse $dc}}
        [pscustomobject]@{Key='10'; Id='ad-fsmo'; Name='FSMO role owners'; MinPS='5.0'; Commands=@('netdom.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdFsmoRoles $c}}
        [pscustomobject]@{Key='11'; Id='ad-replication'; Name='AD replication summary, inbound status, and queue'; MinPS='5.0'; Commands=@('repadmin.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdReplicationHealth $dc}}
        [pscustomobject]@{Key='12'; Id='ad-dcdiag'; Name='Selected domain controller diagnostics'; MinPS='5.0'; Commands=@('dcdiag.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdDcDiagnostics $dc}}
        [pscustomobject]@{Key='13'; Id='ad-events'; Name='Recent AD, DNS, DFSR, Netlogon, and KDC events'; MinPS='5.0'; Commands=@('Get-WinEvent'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc) Get-AdEventSummary $dc}}
        [pscustomobject]@{Key='14'; Id='ad-site-subnet'; Name='Local AD site and subnet mapping'; MinPS='5.0'; Commands=@('nltest.exe','Get-ADReplicationSubnet','Get-NetIPAddress'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Get-AdSiteSubnetDiagnostic}}
        [pscustomobject]@{Key='15'; Id='ad-user'; Name='Targeted AD user diagnostic'; MinPS='5.0'; Commands=@('Get-ADUser'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Get-AdUserDiagnostic $value}}
        [pscustomobject]@{Key='16'; Id='ad-computer'; Name='Targeted AD computer diagnostic'; MinPS='5.0'; Commands=@('Get-ADComputer'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Get-AdComputerDiagnostic $value}}
        [pscustomobject]@{Key='17'; Id='ad-spn'; Name='Exact service principal name lookup'; MinPS='5.0'; Commands=@('setspn.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Find-AdSpn $value}}
        [pscustomobject]@{Key='18'; Id='ad-spn-duplicates'; Name='Duplicate SPN scan (forest-wide; potentially slow)'; MinPS='5.0'; Commands=@('setspn.exe'); Admin=$true; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Find-AdDuplicateSpn}}
        [pscustomobject]@{Key='19'; Id='ad-dns-quality'; Name='DNS client quality and per-resolver AD SRV test'; MinPS='5.0'; Commands=@('Get-DnsClientServerAddress','Resolve-DnsName'); Admin=$false; Roles=@('Domain member','Domain controller'); Action={param($c,$dc,$value) Get-AdDnsClientQuality $c}}
    )
}

function Get-AdAvailability {
    param($Entry, $Context)
    $base = Get-NetworkAvailability $Entry
    $reasons = @()
    if (-not $base.Available) { $reasons += $base.Reason }
    if ($Entry.Roles.Count -gt 0 -and $Context.Role -notin $Entry.Roles) {
        $reasons += "Requires $($Entry.Roles -join ' or '); detected: $($Context.Role)"
        if ($Context.Role -eq 'Workgroup') { $reasons += 'No AD domain trust exists to test or repair' }
    }
    [pscustomobject]@{Available=($reasons.Count -eq 0); Reason=($reasons -join '; ')}
}

function Invoke-AdCheck {
    param([string]$Id, [string]$Controller, [string]$InputValue)
    $entry = Get-AdChecks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $entry) { throw "Unknown AD check: $Id" }
    $context = Get-AdContext
    $availability = Get-AdAvailability $entry $context
    if (-not $availability.Available) { throw $availability.Reason }
    & $entry.Action $context $Controller $InputValue
}

function Start-AdMenu { Start-NetworkCategory -Id 'ad' }

function Get-NetworkRepairs {
    @(
        [pscustomobject]@{Key='7';Id='restart-spooler';Name='Restart / start local Print Spooler';MinPS='5.0';Commands=@('Get-Service','Restart-Service','Start-Service');Admin=$true;Roles=@();Impact='Restarts the local spooler (or starts it if stopped). Interrupts printing and may affect connected clients on a print server. Does not delete spool files or intentionally cancel jobs.'}
        [pscustomobject]@{Key='8';Id='gp-refresh-user';Name='Refresh current-user Group Policy';MinPS='5.0';Commands=@('gpupdate.exe');Admin=$false;Roles=@();Impact='Requests reapplication of current-user policy. Policy can change settings and run configured extensions/scripts. Uses the current Windows account, which may differ in an elevated session. No automatic reboot/logoff requested.'}
        [pscustomobject]@{Key='9';Id='gp-refresh-computer';Name='Refresh computer Group Policy';MinPS='5.0';Commands=@('gpupdate.exe');Admin=$true;Roles=@();Impact='Requests reapplication of computer policy. Policy can change machine settings and run configured extensions/scripts. No automatic reboot/logoff requested.'}
        [pscustomobject]@{Key='5'; Id='set-power-plan'; Name='Select an available power plan'; MinPS='5.0'; Commands=@('powercfg.exe'); Admin=$true; Roles=@(); Impact='Changes the active plan for this PC, including its AC/battery sleep and performance settings. High performance may increase battery drain, heat and fan noise. Note the previous plan to switch back.'}
        [pscustomobject]@{Key='6'; Id='nic-awake'; Name='Disable supported NIC sleep settings'; MinPS='5.0'; Commands=@('Get-NetAdapter','Get-NetAdapterPowerManagement','Set-NetAdapterPowerManagement'); Admin=$true; Roles=@(); Impact='Disables supported sleep settings on ONE physical NIC. May increase power use. No automatic NIC restart; a later adapter restart or reboot may be needed. Wake-on-LAN settings are preserved.'}
        [pscustomobject]@{Key='1'; Id='flush-dns'; Name='Flush local DNS cache'; MinPS='5.0'; Commands=@('ipconfig.exe'); Admin=$true; Roles=@(); Impact='Clears cached DNS answers on this PC. Subsequent lookups query DNS again.'}
        [pscustomobject]@{Key='2'; Id='renew-dhcp'; Name='Renew IPv4 DHCP lease (select adapter)'; MinPS='5.0'; Commands=@('Get-CimInstance','Invoke-CimMethod'); Admin=$true; Roles=@(); Impact='Renews IPv4 DHCP on ONE adapter. IP/routes may change and remote access may disconnect. No release or static-IP change.'}
        [pscustomobject]@{Key='3'; Id='resync-time'; Name='Resynchronize local clock'; MinPS='5.0'; Commands=@('w32tm.exe'); Admin=$true; Roles=@(); Impact='Requests local clock synchronization using existing time configuration. May change system time; does not change time servers.'}
        [pscustomobject]@{Key='4'; Id='repair-trust'; Name='Repair AD computer secure channel'; MinPS='5.0'; Commands=@('Test-ComputerSecureChannel'); Admin=$true; Roles=@('Domain member'); Impact='Rebuilds this member PC/server trust channel with AD. Requires authorized domain credentials and DC connectivity. Does not join a workgroup PC to a domain.'}
    )
}

function Get-NetworkDhcpAdapters {
    Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE AND DHCPEnabled = TRUE' -ErrorAction Stop |
        Select-Object InterfaceIndex,Description,IPAddress
}

function Invoke-NetworkRepair {
    [CmdletBinding(SupportsShouldProcess=$true, ConfirmImpact='High')]
    param(
        [Parameter(Mandatory=$true)][string]$Id,
        [string]$Controller,
        [int]$InterfaceIndex = -1,
        [string]$PlanGuid
    )
    $entry = Get-NetworkRepairs | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $entry) { throw "Unknown repair: $Id" }
    $context = Get-AdContext
    $availability = Get-AdAvailability $entry $context
    if (-not $availability.Available) { throw $availability.Reason }
    $targetLabel = $env:COMPUTERNAME
    $adapter = $null
    $powerManagement = $null
    if ($Id -eq 'set-power-plan') {
        $plans = @(Get-PcPowerPlans)
        $selected = $plans | Where-Object { $_.Guid -eq $PlanGuid } | Select-Object -First 1
        if (-not $selected) { throw 'Select a plan listed by powercfg. This tool does not create unsupported plans.' }
        $previous = $plans | Where-Object Active | Select-Object -First 1
        $targetLabel += " / $($previous.Name) [$($previous.Guid)] -> $($selected.Name) [$($selected.Guid)]"
    }
    if ($Id -eq 'nic-awake') {
        $adapter = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex })
        if ($adapter.Count -ne 1) { throw 'Select exactly one physical adapter by InterfaceIndex.' }
        $adapter=$adapter[0]
        $powerManagement = Get-NetAdapterPowerManagement -Name ([WildcardPattern]::Escape($adapter.Name)) -ErrorAction Stop
        $supported = @('AllowComputerToTurnOffDevice','SelectiveSuspend','DeviceSleepOnDisconnect' | Where-Object { [string]$powerManagement.$_ -in @('Enabled','Disabled') })
        if ($supported.Count -eq 0) { throw 'This NIC driver exposes no supported sleep settings. No change made.' }
        $targetLabel += " / $($adapter.Name) [$InterfaceIndex] / " + (($supported | ForEach-Object { "$_=$($powerManagement.$_)" }) -join ', ')
    }
    if ($Id -eq 'renew-dhcp') {
        if ($InterfaceIndex -lt 0) { throw 'Select a DHCP-enabled adapter by its InterfaceIndex.' }
        $adapters = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter "InterfaceIndex = $InterfaceIndex" -ErrorAction Stop)
        if ($adapters.Count -ne 1 -or -not $adapters[0].DHCPEnabled -or -not $adapters[0].IPEnabled) {
            throw 'Selected adapter is unavailable, static, or not IP-enabled. No change made.'
        }
        $adapter = $adapters[0]
        $targetLabel += " / adapter $InterfaceIndex ($($adapter.Description))"
    }
    if ($Id -eq 'repair-trust') {
        # Resolve and retain the same controller for precheck, repair, and verification.
        $Controller = Get-AdController $Controller
        $targetLabel += " / domain $($context.Domain) / DC $Controller"
    }
    Write-Host "Action: $($entry.Name)" -ForegroundColor Yellow
    Write-Host "Target: $targetLabel"
    Write-Host $entry.Impact -ForegroundColor Yellow
    if (-not $PSCmdlet.ShouldProcess($targetLabel, $entry.Name)) { return }
    $confirmation = Read-Host 'Apply this change? [y/N]'
    if ([string]::IsNullOrWhiteSpace($confirmation) -or $confirmation.Trim() -notmatch '^(y|yes)$') {
        [pscustomobject]@{Action=$Id; Status='CANCELLED'; Detail='No changes made.'}
        return
    }
    # Recheck requirements after confirmation, including privilege and current machine role.
    $availability = Get-AdAvailability $entry (Get-AdContext)
    if (-not $availability.Available) { throw $availability.Reason }
    switch ($Id) {
        'restart-spooler' {
            $service=Get-Service -Name Spooler -ErrorAction Stop
            if ($service.Status -eq 'Stopped') { Start-Service -Name Spooler -ErrorAction Stop }
            else { Restart-Service -Name Spooler -ErrorAction Stop }
            $service=Get-Service -Name Spooler -ErrorAction Stop
            $service.WaitForStatus('Running',[timespan]::FromSeconds(15))
            [pscustomobject]@{Action=$Id;Status='PASS';Detail='Local Print Spooler is running. Recheck queues; this does not prove end-to-end printing works.'}
        }
        { $_ -in @('gp-refresh-user','gp-refresh-computer') } {
            $scope='user'; if ($Id -eq 'gp-refresh-computer') { $scope='computer' }
            Invoke-AdNative 'gpupdate.exe' @("/target:$scope",'/force','/wait:0')
            Write-Host 'Policy refresh requested asynchronously. Completion is not verified; check gpresult and GroupPolicy events. Some settings require a later logoff/reboot.' -ForegroundColor Yellow
        }
        'set-power-plan' {
            $result = Invoke-AdNative 'powercfg.exe' @('/setactive',$selected.Guid)
            $result
            if ($result.ExitCode -eq 0) {
                $now = @(Get-PcPowerPlans | Where-Object Active)
                if ($selected.Guid -notin $now.Guid) { throw 'Windows did not report the requested plan as active. Policy or hardware may override it.' }
                $now
            }
        }
        'nic-awake' {
            $currentAdapter = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.InterfaceIndex -eq $InterfaceIndex })
            if ($currentAdapter.Count -ne 1 -or $currentAdapter[0].InterfaceGuid -ne $adapter.InterfaceGuid) { throw 'Adapter changed; select it again.' }
            $powerManagement = Get-NetAdapterPowerManagement -Name ([WildcardPattern]::Escape($currentAdapter[0].Name)) -ErrorAction Stop
            $settings = @{InputObject=$powerManagement;NoRestart=$true;ErrorAction='Stop'}
            if ('AllowComputerToTurnOffDevice' -in $supported) { $powerManagement.AllowComputerToTurnOffDevice='Disabled' }
            foreach ($feature in @('SelectiveSuspend','DeviceSleepOnDisconnect')) {
                if ($feature -in $supported) { $settings[$feature]='Disabled' }
            }
            Set-NetAdapterPowerManagement @settings | Out-Null
            $after = Get-NetAdapterPowerManagement -Name ([WildcardPattern]::Escape($currentAdapter[0].Name)) -ErrorAction Stop
            foreach ($feature in $supported) {
                $status='WARN'; if ([string]$after.$feature -eq 'Disabled') { $status='PASS' }
                [pscustomobject]@{Adapter=$adapter.Name;Setting=$feature;Value=[string]$after.$feature;Status=$status;Detail='Configuration read-back only. No NIC restart performed; reboot/restart may be needed to apply. Check driver if setting did not persist.'}
            }
        }
        'flush-dns' {
            Invoke-AdNative 'ipconfig.exe' @('/flushdns')
        }
        'resync-time' {
            Invoke-AdNative 'w32tm.exe' @('/resync')
        }
        'renew-dhcp' {
            $current = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter "InterfaceIndex = $InterfaceIndex" -ErrorAction Stop)
            if ($current.Count -ne 1 -or -not $current[0].DHCPEnabled -or -not $current[0].IPEnabled -or $current[0].SettingID -ne $adapter.SettingID) {
                throw 'Adapter configuration changed; select it again. No change made.'
            }
            $result = Invoke-CimMethod -InputObject $current[0] -MethodName RenewDHCPLease -ErrorAction Stop
            $status = 'WARN'
            $detail = 'DHCP renewal failed. Check adapter connectivity and DHCP service availability.'
            if ($result.ReturnValue -eq 0) { $status = 'PASS'; $detail = 'DHCP renewal completed. Re-run adapter overview to inspect addresses.' }
            elseif ($result.ReturnValue -eq 1) { $status = 'WARN'; $detail = 'Renewal reports success with reboot required. No automatic reboot performed.' }
            [pscustomobject]@{Action=$Id; Target=$targetLabel; Status=$status; ReturnCode=$result.ReturnValue; Detail=$detail}
        }
        'repair-trust' {
            $before = Test-AdSecureChannel $Controller
            if ($before.Status -eq 'PASS') {
                [pscustomobject]@{Action=$Id; Status='SKIPPED'; Detail='Secure channel is already healthy. No repair needed.'}
                return
            }
            $credential = Get-Credential -Message "Domain account authorized to repair $($context.Computer) in $($context.Domain)"
            if ($null -eq $credential) { throw 'Credential prompt cancelled. No repair attempted.' }
            try {
                if ((Get-AdContext).Role -ne 'Domain member') { throw 'Computer role changed. Repair blocked.' }
                $repaired = Test-ComputerSecureChannel -Repair -Server $Controller -Credential $credential -ErrorAction Stop
                if (-not $repaired) { throw 'Secure-channel repair reported failure. No automatic retry or domain rejoin attempted.' }
            } finally { $credential = $null }
            # Return the actual post-repair result rather than assuming repair means success.
            Test-AdSecureChannel $Controller
        }
    }
}

function Invoke-InteractiveRepair {
    param($Entry)
    $availability = Get-AdAvailability $Entry (Get-AdContext)
    if (-not $availability.Available) { throw $availability.Reason }
    $repairParameters = @{Id=$Entry.Id; Confirm=$false}
    if ($Entry.Id -eq 'set-power-plan') {
        $plans=@(Get-PcPowerPlans)
        for ($i=0; $i -lt $plans.Count; $i++) { Write-Host " [$($i+1)] $($plans[$i].Name) | Active: $($plans[$i].Active) | $($plans[$i].Guid)" }
        $number=0
        if (-not [int]::TryParse((Read-PcInput 'Plan number'),[ref]$number) -or $number -lt 1 -or $number -gt $plans.Count) { throw 'Choose a listed plan.' }
        $repairParameters.PlanGuid=$plans[$number-1].Guid
    }
    if ($Entry.Id -eq 'nic-awake') {
        $nics=@(Get-NetAdapter -Physical -ErrorAction Stop)
        $nics | Select-Object InterfaceIndex,Name,Status,InterfaceDescription | Format-Table -AutoSize | Out-Host
        $index=-1
        if (-not [int]::TryParse((Read-PcInput 'NIC InterfaceIndex'),[ref]$index) -or $index -notin $nics.InterfaceIndex) { throw 'Choose a listed physical NIC.' }
        $repairParameters.InterfaceIndex=$index
    }
    if ($Entry.Id -eq 'repair-trust') {
        $answer = Read-PcInput 'DC hostname [automatic discovery]'
        if ($answer) { $repairParameters.Controller = $answer.Trim() }
    }
    if ($Entry.Id -eq 'renew-dhcp') {
        $adapters = @(Get-NetworkDhcpAdapters)
        if ($adapters.Count -eq 0) { throw 'No active DHCP-enabled IPv4 adapters found.' }
        $adapters | Format-Table -AutoSize | Out-Host
        $index = -1
        if (-not [int]::TryParse((Read-PcInput 'InterfaceIndex to renew'), [ref]$index) -or $index -notin $adapters.InterfaceIndex) { throw 'Choose an InterfaceIndex from the list.' }
        $repairParameters.InterfaceIndex = $index
    }
    Invoke-NetworkRepair @repairParameters
}
# BEGIN NETWORK DISCOVERY
# Embedded into Windows-Toolkit.ps1 for the single-download launcher.
function ConvertTo-DiscoveryMac([string]$Mac) {
    $value=$Mac.Trim()
    if($value -notmatch '^(?:[0-9A-Fa-f]{12}|(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}|[0-9A-Fa-f]{4}(?:\.[0-9A-Fa-f]{4}){2})$'){return ''}
    return ($value -replace '[:.\-]','').ToUpperInvariant()
}
function Get-DiscoveryOuiDatabase {
    param([string]$CacheDirectory=(Join-Path $env:LOCALAPPDATA 'Random-Toolkits\oui'))
    $map=@{};$date='';$status='Unavailable';$cache=Join-Path $CacheDirectory 'assignments.csv'
    try{
        if(Test-Path -LiteralPath $cache){
            foreach($row in (Import-Csv -LiteralPath $cache -Encoding UTF8 -ErrorAction Stop)){
                if($row.Assignment -notmatch '^(?:[A-F0-9]{6}|[A-F0-9]{7}|[A-F0-9]{9})$' -or [string]::IsNullOrWhiteSpace($row.Organization)){throw 'Invalid cached assignment data.'}
                $map[$row.Assignment]=$row.Organization
            }
            if(-not $map.Count){throw 'Empty cached assignment data.'}
            $date=(Get-Item -LiteralPath $cache).LastWriteTimeUtc.ToString('o');$status='Cached'
        }
    }catch{$map=@{};$date=''}
    $temporary=New-Object 'Collections.Generic.List[string]'
    try{
        $attempt=Join-Path $CacheDirectory 'last-attempt.txt'
        $fresh=$date -and ([datetime]::UtcNow-[datetime]::Parse($date).ToUniversalTime()).TotalDays -lt 30
        $recent=(Test-Path -LiteralPath $attempt) -and ([datetime]::UtcNow-(Get-Item -LiteralPath $attempt).LastWriteTimeUtc).TotalHours -lt 24
        if(-not $fresh -and -not $recent){
            $null=[IO.Directory]::CreateDirectory($CacheDirectory)
            [IO.File]::WriteAllText($attempt,[datetime]::UtcNow.ToString('o'))
            Write-Host 'Downloading IEEE MAC assignment lists for local lookup (cached for 30 days)...'
            $records=New-Object 'Collections.Generic.List[object]';$newMap=@{}
            foreach($source in @(@('oui/oui.csv',6,'MA-L'),@('oui28/mam.csv',7,'MA-M'),@('oui36/oui36.csv',9,'MA-S'))){
                $file=Join-Path $CacheDirectory ([guid]::NewGuid().ToString('N')+'.tmp');$temporary.Add($file)
                Invoke-WebRequest -UseBasicParsing -Uri ('https://standards-oui.ieee.org/'+$source[0]) -OutFile $file -TimeoutSec 15 -ErrorAction Stop
                $count=0
                foreach($row in (Import-Csv -LiteralPath $file -Encoding UTF8 -ErrorAction Stop)){
                    if($row.Registry -ne $source[2] -or $row.Assignment -notmatch ('^[A-Fa-f0-9]{'+$source[1]+'}$') -or [string]::IsNullOrWhiteSpace($row.'Organization Name')){throw 'Invalid IEEE assignment list.'}
                    $key=$row.Assignment.ToUpperInvariant();$name=$row.'Organization Name' -replace '[\x00-\x1F\x7F]',' '
                    $records.Add([pscustomobject]@{Assignment=$key;Organization=$name});$newMap[$key]=$name;$count++
                }
                if(-not $count){throw 'Empty IEEE assignment list.'}
            }
            $staged=Join-Path $CacheDirectory ([guid]::NewGuid().ToString('N')+'.tmp');$temporary.Add($staged)
            $records.ToArray() | Export-Csv -LiteralPath $staged -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
            Move-Item -LiteralPath $staged -Destination $cache -Force -ErrorAction Stop
            $map=$newMap;$date=(Get-Item -LiteralPath $cache).LastWriteTimeUtc.ToString('o');$status='Downloaded'
        }elseif($map.Count -and -not $fresh){$status='Stale cache'}
    }catch{
        $status=if($map.Count){'Stale cache (refresh unavailable)'}else{'Unavailable (download/cache error)'}
        Write-Verbose $_.Exception.Message
        Write-Warning 'IEEE lookup data could not be refreshed. Discovery still works; cached assignments will be used when available.'
    }finally{foreach($file in $temporary){if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue}}}
    [pscustomobject]@{Entries=$map;RetrievedUtc=$date;Status=$status}
}
function Resolve-DiscoveryOui([string]$Mac,$Database) {
    $value=ConvertTo-DiscoveryMac $Mac;$prefix='';$vendor='';$kind='Invalid MAC'
    if($value){
        $first=[Convert]::ToInt32($value.Substring(0,2),16)
        if($value -eq '000000000000'){$kind='Unspecified'}
        elseif($value -eq 'FFFFFFFFFFFF'){$kind='Broadcast'}
        elseif($first -band 1){$kind='Multicast'}
        elseif($first -band 2){$kind='Locally administered (may be randomized)'}
        elseif(-not $Database -or -not $Database.Entries.Count){$kind='Database unavailable'}
        else{
            $kind='No IEEE match'
            foreach($length in @(9,7,6)){
                $candidate=$value.Substring(0,$length)
                if($Database.Entries.ContainsKey($candidate)){$prefix=$candidate+'/'+($length*4);$vendor=$Database.Entries[$candidate];$kind='IEEE assignment';break}
            }
        }
    }
    $formatted=if($value){([regex]::Matches($value,'..') | ForEach-Object {$_.Value}) -join ':'}else{''}
    [pscustomobject]@{MAC=$formatted;OuiPrefix=$prefix;Vendor=$vendor;MacStatus=$kind}
}
function Add-DiscoveryMacInfo($Rows,$Database,[object[]]$Neighbors) {
    $index=@{}
    foreach($neighbor in $Neighbors){
        if([string]$neighbor.State -notin @('Reachable','Stale','Delay','Probe','Permanent')){continue}
        $mac=ConvertTo-DiscoveryMac ([string]$neighbor.LinkLayerAddress)
        if(-not $mac -or $mac -in @('000000000000','FFFFFFFFFFFF')){continue}
        if(-not $index.ContainsKey([string]$neighbor.IPAddress)){$index[[string]$neighbor.IPAddress]=@()}
        $index[[string]$neighbor.IPAddress]+=$neighbor
    }
    foreach($row in $Rows){
        $matches=@($index[[string]$row.Address] | Where-Object {$null -ne $_})
        $macs=@($matches | ForEach-Object {ConvertTo-DiscoveryMac $_.LinkLayerAddress} | Select-Object -Unique)
        $info=Resolve-DiscoveryOui '' $Database
        if($macs.Count -eq 1){$info=Resolve-DiscoveryOui $macs[0] $Database}
        elseif($macs.Count -gt 1){$info.MacStatus='Ambiguous neighbor entries'}
        else{$info.MacStatus='No neighbor MAC available'}
        foreach($property in $info.PSObject.Properties){$row | Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value -Force}
        $row | Add-Member -NotePropertyName MacInterfaces -NotePropertyValue (($matches | Select-Object -ExpandProperty InterfaceIndex -Unique) -join ',') -Force
        $row | Add-Member -NotePropertyName MacNeighborState -NotePropertyValue (($matches | ForEach-Object {[string]$_.State} | Select-Object -Unique) -join ',') -Force
        $row | Add-Member -NotePropertyName OuiRetrievedUtc -NotePropertyValue $Database.RetrievedUtc -Force
        $row | Add-Member -NotePropertyName OuiDatabaseStatus -NotePropertyValue $Database.Status -Force
    }
}
function ConvertTo-DiscoveryNumber([string]$Address) {
    if($Address -notmatch '^\d{1,3}(\.\d{1,3}){3}$'){throw 'Use dotted-decimal IPv4 addresses.'}
    [uint64]$value=0
    foreach($part in $Address.Split('.')){if([int]$part -gt 255){throw 'IPv4 octets must be 0-255.'};$value=$value*256+[int]$part}
    return $value
}
function ConvertFrom-DiscoveryNumber([uint64]$Value) {
    return ('{0}.{1}.{2}.{3}' -f (($Value -shr 24) -band 255),(($Value -shr 16) -band 255),(($Value -shr 8) -band 255),($Value -band 255))
}
function Get-DiscoveryTargets([string]$Scope) {
    $text=$Scope.Trim();[uint64]$first=0;[uint64]$last=0
    if($text.Contains('/')){
        $parts=$text.Split('/');$prefix=0
        if($parts.Count -ne 2 -or -not [int]::TryParse($parts[1],[ref]$prefix) -or $prefix -lt 22 -or $prefix -gt 32){throw 'Use an IPv4 CIDR prefix from /22 to /32 (maximum 1024 addresses).'}
        $ip=ConvertTo-DiscoveryNumber $parts[0];[uint64]$size=[math]::Pow(2,32-$prefix)
        $first=[uint64]([math]::Floor($ip/[double]$size)*$size);$last=$first+$size-1
        if($prefix -le 30){$first++;$last--}
    }elseif($text.Contains('-')){
        $parts=$text.Split('-');if($parts.Count -ne 2){throw 'Use startIPv4-endIPv4.'}
        $first=ConvertTo-DiscoveryNumber $parts[0].Trim();$last=ConvertTo-DiscoveryNumber $parts[1].Trim()
    }else{$first=ConvertTo-DiscoveryNumber $text;$last=$first}
    if($last -lt $first -or $last-$first+1 -gt 1024){throw 'Choose an ascending range of at most 1024 addresses.'}
    if($first -eq 0 -or $last -ge 3758096384){throw 'Unspecified, multicast and reserved broadcast targets are not supported.'}
    for($n=$first;$n -le $last;$n++){ConvertFrom-DiscoveryNumber $n}
}
function Get-DiscoveryInterfaceScopes([object[]]$Addresses) {
    $rows=New-Object 'Collections.Generic.List[object]'
    foreach($address in $Addresses){
        try{
            $ip=[string]$address.IPAddress;$value=ConvertTo-DiscoveryNumber $ip;$prefix=[int]$address.PrefixLength
            if($value -eq 0 -or $value -ge 3758096384 -or $ip -like '127.*' -or $prefix -lt 0 -or $prefix -gt 32){continue}
            if($address.PSObject.Properties['AddressState'] -and [string]$address.AddressState -notin @('Preferred','Deprecated')){continue}
            # A /22 is the largest range accepted by the scanner. For broader connected
            # networks, scan the /22 window containing this interface instead of failing.
            $scanPrefix=[math]::Max(22,$prefix);[uint64]$size=[math]::Pow(2,32-$scanPrefix)
            [uint64]$network=[math]::Floor($value/[double]$size)*$size
            $scope=(ConvertFrom-DiscoveryNumber $network)+'/'+$scanPrefix
            $count=@(Get-DiscoveryTargets $scope).Count
            $note=if($ip -like '169.254.*'){'link-local; excluded from A'}elseif($prefix -lt 22){"subnet /$prefix; capped to /22"}else{'connected subnet'}
            $rows.Add([pscustomobject]@{Number=0;Interface=[string]$address.InterfaceAlias;Address=$ip;PrefixLength=$prefix;AutoScope=$scope;Addresses=$count;Routable=($ip -notlike '169.254.*');Note=$note})
        }catch{Write-Verbose ("Ignoring unusable interface address: "+$_.Exception.Message)}
    }
    $sorted=@($rows.ToArray() | Sort-Object @{Expression='Routable';Descending=$true},Interface,Address)
    for($index=0;$index -lt $sorted.Count;$index++){$sorted[$index].Number=$index+1}
    return $sorted
}
function Select-DiscoveryScopes([object[]]$Interfaces) {
    if(-not $Interfaces.Count){
        Write-Warning 'No usable local IPv4 interfaces were detected.'
        return @((Read-PcInput 'Target CIDR, single IPv4 or startIPv4-endIPv4 (max 1024 addresses)'))
    }
    Write-Host ''
    $Interfaces | Select-Object @{n='#';e={$_.Number}},Interface,Address,@{n='Prefix';e={'/'+$_.PrefixLength}},AutoScope,Addresses,Note | Format-Table -AutoSize | Out-Host
    $answer=Read-PcInput 'Interface number(s), A: all routable interfaces, or M: manual target'
    if($answer.Trim() -eq 'M'){
        return @((Read-PcInput 'Target CIDR, single IPv4 or startIPv4-endIPv4 (max 1024 addresses)'))
    }
    $selected=@()
    if($answer.Trim() -eq 'A'){$selected=@($Interfaces | Where-Object Routable)}
    else{
        foreach($token in $answer.Split(',')){
            $number=0
            if(-not [int]::TryParse($token.Trim(),[ref]$number)){throw 'Choose A, M, or comma-separated interface numbers.'}
            $match=@($Interfaces | Where-Object Number -eq $number)
            if($match.Count -ne 1){throw "Interface number $number is not available."}
            $selected+=$match[0]
        }
    }
    $scopes=@($selected | Select-Object -ExpandProperty AutoScope -Unique)
    if(-not $scopes.Count){throw 'No routable IPv4 interfaces are available. Choose M for a manual target.'}
    return $scopes
}
function Get-DiscoveryPorts([string]$Text) {
    $ports=@($Text.Split(',') | ForEach-Object {
        $port=0;if(-not [int]::TryParse($_.Trim(),[ref]$port) -or $port -lt 1 -or $port -gt 65535){throw 'Ports must be comma-separated integers from 1 to 65535.'};$port
    } | Select-Object -Unique)
    if($ports.Count -gt 16){throw 'Choose at most 16 TCP ports.'}
    return $ports
}
function Read-DiscoveryCancelKey {
    try{if(-not [Console]::IsInputRedirected -and [Console]::KeyAvailable){return [Console]::ReadKey($true).Key}}catch{}
}
function Invoke-NetworkDiscovery {
    param([Parameter(Mandatory=$true)][string]$Scope,[int[]]$Ports=@(22,80,443,445,3389,9100),
        [ValidateRange(100,2000)][int]$TimeoutMs=400,[ValidateRange(1,64)][int]$Concurrency=32)
    $targets=@(Get-DiscoveryTargets $Scope)
    $Ports=@(Get-DiscoveryPorts ($Ports -join ','))
    $worker={param($ip,$ports,$timeout)
        $pingStatus='No response';$latency=$null;$ping=New-Object Net.NetworkInformation.Ping
        try{$reply=$ping.Send($ip,$timeout);$pingStatus=[string]$reply.Status;if($reply.Status -eq 'Success'){$latency=$reply.RoundtripTime}}
        catch{$pingStatus='Error'}finally{$ping.Dispose()}
        $open=@();$closed=@();$unanswered=@();$errors=@()
        foreach($port in $ports){
            $client=New-Object Net.Sockets.TcpClient;$pending=$null
            try{
                $pending=$client.BeginConnect($ip,$port,$null,$null)
                if($pending.AsyncWaitHandle.WaitOne($timeout)){$client.EndConnect($pending);$open+=$port}else{$unanswered+=$port}
            }catch{
                $errorObject=$_.Exception;while($errorObject.InnerException){$errorObject=$errorObject.InnerException}
                if($errorObject -is [Net.Sockets.SocketException] -and $errorObject.SocketErrorCode -eq 'ConnectionRefused'){$closed+=$port}
                else{$errors+=$port}
            }finally{$client.Close();if($pending){$pending.AsyncWaitHandle.Close()}}
        }
        [pscustomobject]@{Address=$ip;Responded=($pingStatus -eq 'Success' -or $open.Count -gt 0 -or $closed.Count -gt 0);Ping=$pingStatus;LatencyMs=$latency;OpenTCP=($open -join ',');ClosedTCP=($closed -join ',');NoResponseTCP=($unanswered -join ',');ErrorTCP=($errors -join ',')}
    }
    $pool=[RunspaceFactory]::CreateRunspacePool(1,$Concurrency);$pool.Open()
    $active=New-Object Collections.ArrayList;$rows=New-Object 'Collections.Generic.List[object]';$next=0;$cancelled=$false
    try{
        while($next -lt $targets.Count -or $active.Count){
            while($next -lt $targets.Count -and $active.Count -lt $Concurrency){
                $ps=[PowerShell]::Create();$ps.RunspacePool=$pool
                $null=$ps.AddScript($worker.ToString()).AddArgument($targets[$next]).AddArgument($Ports).AddArgument($TimeoutMs)
                $null=$active.Add([pscustomobject]@{Shell=$ps;Handle=$ps.BeginInvoke()});$next++
            }
            foreach($job in @($active.ToArray())){
                if($job.Handle.IsCompleted){
                    try{foreach($row in $job.Shell.EndInvoke($job.Handle)){$rows.Add($row)};if($job.Shell.HadErrors){throw ($job.Shell.Streams.Error | Out-String)}}
                    finally{$job.Shell.Dispose();$active.Remove($job)}
                }
            }
            Write-Progress -Activity 'Network discovery' -Status ("{0}/{1} addresses complete | B: stop and browse partial results" -f $rows.Count,$targets.Count) -PercentComplete (100*$rows.Count/$targets.Count)
            $key=Read-DiscoveryCancelKey
            if($key -eq 'B' -or $key -eq 'Escape'){$cancelled=$true;break}
            if($active.Count){Start-Sleep -Milliseconds 50}
        }
    }finally{
        foreach($job in $active){$job.Shell.Stop();$job.Shell.Dispose()}
        $pool.Close();$pool.Dispose();Write-Progress -Activity 'Network discovery' -Completed
    }
    [pscustomobject]@{Scope=$Scope;Requested=$targets.Count;Completed=$rows.Count;Cancelled=$cancelled;Rows=@($rows.ToArray() | Sort-Object {ConvertTo-DiscoveryNumber $_.Address})}
}
function Invoke-NetworkDiscoveryScopes {
    param([Parameter(Mandatory=$true)][string[]]$Scopes,[int[]]$Ports=@(22,80,443,445,3389,9100),
        [ValidateRange(100,2000)][int]$TimeoutMs=400,[ValidateRange(1,64)][int]$Concurrency=32)
    $requested=0
    foreach($scope in $Scopes){$requested+=@(Get-DiscoveryTargets $scope).Count}
    $rows=New-Object 'Collections.Generic.List[object]';$completed=0;$cancelled=$false
    foreach($scope in $Scopes){
        $targets=@(Get-DiscoveryTargets $scope)
        Write-Host ("Scanning {0} through {1}: {2} addresses; TCP ports {3}. B stops the scan." -f $targets[0],$targets[-1],$targets.Count,($Ports -join ','))
        $scan=Invoke-NetworkDiscovery -Scope $scope -Ports $Ports -TimeoutMs $TimeoutMs -Concurrency $Concurrency
        foreach($row in $scan.Rows){$rows.Add($row)};$completed+=$scan.Completed
        if($scan.Cancelled){$cancelled=$true;break}
    }
    [pscustomobject]@{Scope=($Scopes -join '; ');Scopes=@($Scopes);Requested=$requested;Completed=$completed;Cancelled=$cancelled;Rows=@($rows.ToArray() | Sort-Object {ConvertTo-DiscoveryNumber $_.Address})}
}
function New-NetworkDiscoveryMenuItem($Row,[switch]$ProbeView) {
    $open=if([string]::IsNullOrWhiteSpace([string]$Row.OpenTCP)){'none'}else{[string]$Row.OpenTCP}
    $labelParts=@(
        [pscustomobject]@{Text=([string]$Row.Address);Color='Cyan'}
        [pscustomobject]@{Text=' | TCP open: ';Color='DarkGray'}
        [pscustomobject]@{Text=$open;Color=$(if($open -eq 'none'){'DarkGray'}else{'Yellow'})}
    )
    if($ProbeView){
        $detail="Ping: $($Row.Ping) | $($Row.LatencyMs) ms | Open: $($Row.OpenTCP) | Closed: $($Row.ClosedTCP) | No response: $($Row.NoResponseTCP) | Errors: $($Row.ErrorTCP)"
        $pingColor=if($Row.Ping -eq 'Success'){'Green'}elseif($Row.Ping -eq 'Error'){'Red'}else{'DarkGray'}
        $detailParts=@(
            [pscustomobject]@{Text='Ping: ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.Ping);Color=$pingColor}
            [pscustomobject]@{Text=(' | '+[string]$Row.LatencyMs+' ms | Open: ');Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.OpenTCP);Color='Yellow'}
            [pscustomobject]@{Text=' | Closed: ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.ClosedTCP);Color='Gray'}
            [pscustomobject]@{Text=' | No response: ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.NoResponseTCP);Color='DarkGray'}
            [pscustomobject]@{Text=' | Errors: ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.ErrorTCP);Color='Red'}
        )
    }else{
        $detail="MAC: $($Row.MAC) | $($Row.Vendor) | $($Row.MacStatus)"
        $detailParts=@(
            [pscustomobject]@{Text='MAC: ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.MAC);Color='Magenta'}
            [pscustomobject]@{Text=' | ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.Vendor);Color='Cyan'}
            [pscustomobject]@{Text=' | ';Color='DarkGray'},[pscustomobject]@{Text=([string]$Row.MacStatus);Color='Gray'}
        )
    }
    [pscustomobject]@{Id=$Row.Address;Label=($Row.Address+' | TCP open: '+$Row.OpenTCP);Detail=$detail;LabelParts=$labelParts;DetailParts=$detailParts;SearchText=($Row.MAC+' '+$Row.Vendor+' '+$Row.Ping);Data=$Row}
}
function Start-NetworkDiscovery {
    Write-Host 'NETWORK DISCOVERY | IPv4 ICMP + TCP connect | No administrator required' -ForegroundColor Cyan
    $interfaces=@()
    if(Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue){$interfaces=@(Get-DiscoveryInterfaceScopes @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue))}
    $scopes=@(Select-DiscoveryScopes $interfaces)
    foreach($scope in $scopes){$null=@(Get-DiscoveryTargets $scope)}
    $text=Read-PcInput 'TCP ports [22,80,443,445,3389,9100; maximum 16]'
    if([string]::IsNullOrWhiteSpace($text)){$text='22,80,443,445,3389,9100'}
    $ports=@(Get-DiscoveryPorts $text)
    $timeout=400;$answer=Read-PcInput 'Probe timeout milliseconds [400; 100-2000]'
    if(-not [string]::IsNullOrWhiteSpace($answer)){
        if(-not [int]::TryParse($answer,[ref]$timeout) -or $timeout -lt 100 -or $timeout -gt 2000){throw 'Timeout must be 100-2000 milliseconds.'}
    }
    $result=Invoke-NetworkDiscoveryScopes -Scopes $scopes -Ports $ports -TimeoutMs $timeout
    $neighbors=@()
    try{if(Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue){$neighbors=@(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop)}}catch{Write-Warning 'Neighbor cache unavailable; MAC addresses will be omitted.'}
    $database=Get-DiscoveryOuiDatabase
    Add-DiscoveryMacInfo $result.Rows $database $neighbors
    $state=@{};$showAll=$false;$probeView=$false
    while($true){
        $rows=@($result.Rows | Where-Object {$showAll -or $_.Responded})
        $menu=@(foreach($row in $rows){New-NetworkDiscoveryMenuItem $row -ProbeView:$probeView})
        $description="$($result.Completed)/$($result.Requested) checked | Partial/cancelled: $($result.Cancelled). No response does not mean offline; MAC/vendor are unverified cache observations."
        $choice=Show-PcMenu -Title 'Windows > Network > Discovery' -Items $menu -State $state -Filterable -Refreshable -Description $description -Commands @{A=('All/responding (all: '+$showAll+')');D='MAC/probe view';M='Lookup MAC';E='Export all scan rows to CSV';L='Scan and vendor-data notes'}
        switch($choice.Action){
            'Back'{return}
            'Select'{Show-PcListDetails $choice.Item.Data 'Device observations'}
            'Refresh'{
                Write-Host "Rescan the same scope(s): $($scopes -join ', '); ports: $($ports -join ', ')"
                $result=Invoke-NetworkDiscoveryScopes -Scopes $scopes -Ports $ports -TimeoutMs $timeout
                $neighbors=@();try{if(Get-Command Get-NetNeighbor -ErrorAction SilentlyContinue){$neighbors=@(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop)}}catch{Write-Warning 'Neighbor cache unavailable.'}
                Add-DiscoveryMacInfo $result.Rows $database $neighbors
            }
            'Command'{switch($choice.Command){
                'A'{$showAll=-not $showAll}
                'D'{$probeView=-not $probeView}
                'L'{Show-PcListDetails ([pscustomobject]@{Scope=$result.Scope;Completed=$result.Completed;Requested=$result.Requested;Cancelled=$result.Cancelled;IEEEStatus=$database.Status;RetrievedUTC=$database.RetrievedUtc;Notes='No response does not mean offline. Open ports do not identify services/device type. Closed means refused. MACs are exact-IP neighbor-cache observations, possibly stale/proxied. Routed targets usually have no MAC. Local/randomized MACs have no vendor attribution; vendor is the registered assignee, not verified identity.'}) 'Scan notes'}
                'M'{try{Show-PcListDetails (Resolve-DiscoveryOui (Read-PcInput 'MAC address') $database) 'MAC lookup'}catch [OperationCanceledException]{}}
                'E'{
                    try{$path=Read-PcInput 'New CSV file path';if(Test-Path -LiteralPath $path){throw 'Choose a new filename; existing files are not overwritten.'};$result.Rows | Select-Object *,@{n='ScanScope';e={$result.Scope}},@{n='ScanCancelled';e={$result.Cancelled}},@{n='AddressesRequested';e={$result.Requested}},@{n='AddressesCompleted';e={$result.Completed}} | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding UTF8 -NoClobber -ErrorAction Stop;Write-Host "Saved: $path";Wait-PcMenuReturn}
                    catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
                }
            }}
        }
    }
}
# END NETWORK DISCOVERY

# BEGIN NETWORK CONNECTIONS
function Format-PcSocketEndpoint {
    param([string]$Address,[int]$Port)
    if($Address.Contains(':')){return ('[{0}]:{1}' -f $Address,$Port)}
    return ('{0}:{1}' -f $Address,$Port)
}
function Get-PcNetworkConnections {
    $issues=New-Object 'Collections.Generic.List[string]'
    $sockets=New-Object 'Collections.Generic.List[object]'
    foreach($protocol in @('TCP','UDP')){
        $command=if($protocol -eq 'TCP'){'Get-NetTCPConnection'}else{'Get-NetUDPEndpoint'}
        try{
            if(-not (Get-Command $command -ErrorAction SilentlyContinue)){throw "$command is unavailable on this Windows installation."}
            foreach($socket in @(& $command -ErrorAction Stop)){$sockets.Add([pscustomobject]@{Protocol=$protocol;Socket=$socket})}
        }catch{$issues.Add($protocol+': '+$_.Exception.Message)}
    }
    $processes=@{}
    try{
        foreach($process in @(Get-CimInstance Win32_Process -Property ProcessId,Name,ExecutablePath,CreationDate -OperationTimeoutSec 5 -ErrorAction Stop)){
            $processes[[string]$process.ProcessId]=$process
        }
    }catch{$issues.Add('Process metadata: '+$_.Exception.Message)}
    $rows=New-Object 'Collections.Generic.List[object]'
    $identities=@{}
    foreach($entry in $sockets){
        $socket=$entry.Socket;$ownerId=[long]$socket.OwningProcess
        $local=Format-PcSocketEndpoint ([string]$socket.LocalAddress) ([int]$socket.LocalPort)
        $remote=if($entry.Protocol -eq 'TCP'){Format-PcSocketEndpoint ([string]$socket.RemoteAddress) ([int]$socket.RemotePort)}else{'*'}
        $state=if($entry.Protocol -eq 'TCP'){[string]$socket.State}else{'Bound'}
        $name='Unavailable / exited';$path=$null;$ownership='Best-effort PID lookup; snapshots are not atomic.'
        if($ownerId -eq 0){$name='Unattributed';$ownership='Windows supplied PID 0; no live process is attributed.'}
        elseif($processes.ContainsKey([string]$ownerId)){
            $process=$processes[[string]$ownerId];$reused=$false
            if($socket.CreationTime -is [datetime] -and $process.CreationDate -is [datetime] -and $socket.CreationTime.Year -ge 2000){
                $reused=($process.CreationDate.ToUniversalTime() - $socket.CreationTime.ToUniversalTime()).TotalSeconds -gt 2
            }
            if($reused){$name='PID reused / exited';$ownership='Current process started after this endpoint; ownership withheld.'}
            else{$name=[string]$process.Name;$path=[string]$process.ExecutablePath}
        }
        $pathStatus=if($path){'Available'}else{'Unavailable (permissions, exited process or kernel/unattributed endpoint)'}
        $identity=$entry.Protocol+'|'+$local+'|'+$remote+'|'+$ownerId+'|'+$socket.CreationTime
        $base=$identity;$suffix=1;while($identities.ContainsKey($identity)){$suffix++;$identity=$base+'|'+$suffix};$identities[$identity]=$true
        $rows.Add([pscustomobject]@{Id=$identity;Protocol=$entry.Protocol;State=$state;LocalEndpoint=$local;RemoteEndpoint=$remote;LocalAddress=$socket.LocalAddress;LocalPort=$socket.LocalPort;RemoteAddress=$(if($entry.Protocol -eq 'TCP'){$socket.RemoteAddress}else{$null});RemotePort=$(if($entry.Protocol -eq 'TCP'){$socket.RemotePort}else{$null});ProcessId=$ownerId;ProcessName=$name;ExecutablePath=$path;PathStatus=$pathStatus;Ownership=$ownership;Created=$socket.CreationTime})
    }
    [pscustomobject]@{CollectedAt=(Get-Date);Rows=@($rows.ToArray() | Sort-Object Protocol,@{Expression={if($_.State -eq 'Listen'){0}else{1}}},LocalPort,LocalAddress,RemoteEndpoint,ProcessId);Issues=@($issues.ToArray())}
}
function New-PcNetworkConnectionMenuItem {
    param($Row)
    $path=if($Row.ExecutablePath){$Row.ExecutablePath}else{'Executable path unavailable'}
    $stateColor=switch([string]$Row.State){'Established'{'Green'}'Listen'{'Yellow'}'Bound'{'Cyan'}'TimeWait'{'DarkGray'}default{'Gray'}}
    $remoteAddress=if($Row.Protocol -eq 'UDP'){'*'}else{[string]$Row.RemoteAddress}
    $remotePort=if($null -ne $Row.RemotePort){[string]$Row.RemotePort}else{''}
    $localAddress=if(([string]$Row.LocalAddress).Contains(':')){'['+[string]$Row.LocalAddress+']'}else{[string]$Row.LocalAddress}
    if($Row.Protocol -ne 'UDP' -and $remoteAddress.Contains(':')){$remoteAddress='['+$remoteAddress+']'}
    $labelParts=@(
        [pscustomobject]@{Text=([string]$Row.Protocol);Color='Cyan'}
        [pscustomobject]@{Text=' ';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.State);Color=$stateColor}
        [pscustomobject]@{Text=' | ';Color='DarkGray'}
        [pscustomobject]@{Text=$localAddress;Color='White'}
        [pscustomobject]@{Text=':';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.LocalPort);Color='Yellow'}
        [pscustomobject]@{Text=' -> ';Color='DarkGray'}
        [pscustomobject]@{Text=$remoteAddress;Color='Gray'}
    )
    if($remotePort){$labelParts+=@([pscustomobject]@{Text=':';Color='DarkGray'},[pscustomobject]@{Text=$remotePort;Color='Yellow'})}
    $detailParts=@(
        [pscustomobject]@{Text='PID ';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.ProcessId);Color='Magenta'}
        [pscustomobject]@{Text=' | ';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.ProcessName);Color='Cyan'}
        [pscustomobject]@{Text=' | ';Color='DarkGray'}
        [pscustomobject]@{Text=$path;Color='Gray'}
    )
    [pscustomobject]@{
        Id=$Row.Id
        Label=('{0} {1} | {2} -> {3}' -f $Row.Protocol,$Row.State,$Row.LocalEndpoint,$Row.RemoteEndpoint)
        Detail=('PID {0} | {1} | {2}' -f $Row.ProcessId,$Row.ProcessName,$path)
        LabelParts=$labelParts
        DetailParts=$detailParts
        SearchText=($Row.ProcessId.ToString()+' '+$Row.ProcessName+' '+$Row.ExecutablePath)
        Data=$Row
    }
}
function Start-PcNetworkConnections {
    $snapshot=Get-PcNetworkConnections;$state=@{};$protocol='TCP';$tcpState='All'
    while($true){
        $rows=@($snapshot.Rows | Where-Object {($protocol -eq 'Both' -or $_.Protocol -eq $protocol) -and ($tcpState -eq 'All' -or ($_.Protocol -eq 'TCP' -and $_.State -eq $tcpState))})
        $menu=@(foreach($row in $rows){New-PcNetworkConnectionMenuItem $row})
        $description=('{0:HH:mm:ss} snapshot | {1} / {2} | {3} entries | Collection issues: {4} (C)' -f $snapshot.CollectedAt,$protocol,$tcpState,$rows.Count,$snapshot.Issues.Count)
        $choice=Show-PcMenu -Title 'Windows > Network > Connections' -Items $menu -State $state -Filterable -Refreshable -Description $description -Commands @{T='TCP/UDP/both';L='TCP listeners';E='Established TCP';A='All states';C='Collection notes'}
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcNetworkConnections}
            'Select'{Show-PcListDetails ($choice.Item.Data | Select-Object Protocol,State,LocalEndpoint,RemoteEndpoint,ProcessId,ProcessName,ExecutablePath,PathStatus,Ownership,Created) 'Connection details (cached snapshot)'}
            'Command'{switch($choice.Command){
                'T'{$protocol=switch($protocol){'TCP'{'UDP'}'UDP'{'Both'}default{'TCP'}};$tcpState='All'}
                'L'{$protocol='TCP';$tcpState='Listen'}
                'E'{$protocol='TCP';$tcpState='Established'}
                'A'{$tcpState='All'}
                'C'{Show-PcListDetails ([pscustomobject]@{CollectedAt=$snapshot.CollectedAt;TCP=@($snapshot.Rows | Where-Object Protocol -EQ TCP).Count;UDP=@($snapshot.Rows | Where-Object Protocol -EQ UDP).Count;CollectionIssues=($snapshot.Issues -join "`n");Notes='Read-only numeric endpoints; no DNS queries or network probes. R collects a fresh snapshot. UDP rows are bound local sockets, not TCP-style connections; no remote peer is supplied. Process attribution is best effort because endpoints and processes are collected separately. Administrator access may reveal additional executable paths. A listener does not establish firewall reachability.'}) 'Connection collection notes'}
            }}
        }
    }
}

function Get-PcSmbConnectionField($Connection,[string]$Name) {
    $property=$Connection.PSObject.Properties[$Name]
    if($null -eq $property -or $null -eq $property.Value){return 'Unavailable'}
    return $property.Value
}
function Get-PcSmbConnections {
    $collectedAt=Get-Date
    $rows=New-Object 'Collections.Generic.List[object]'
    $status='OK';$issue=''
    if(-not (Get-Command Get-SmbConnection -ErrorAction SilentlyContinue)){
        $status='Unavailable';$issue='Get-SmbConnection (SmbShare module) is unavailable on this Windows installation.'
    }else{
        try{
            # Finish collection before constructing rows: an error must not leave a
            # partial/stale set that looks like a successful empty snapshot.
            $connections=@(Get-SmbConnection -ErrorAction Stop)
            $index=0
            foreach($connection in $connections){
                if($null -eq $connection){continue}
                $index++
                $identity='Unavailable'
                if($connection.Credential -is [string]){$identity=$connection.Credential}
                elseif($connection.Credential -is [Management.Automation.PSCredential]){$identity=$connection.Credential.UserName}
                $server=[string](Get-PcSmbConnectionField $connection 'ServerName')
                $share=[string](Get-PcSmbConnectionField $connection 'ShareName')
                $rows.Add([pscustomobject]@{
                    Id=('smb-'+$index);ServerName=$server;ShareName=$share
                    SharePath=('\\'+$server+'\'+$share)
                    UserName=(Get-PcSmbConnectionField $connection 'UserName')
                    CredentialIdentity=$identity
                    Dialect=(Get-PcSmbConnectionField $connection 'Dialect')
                    NumOpens=(Get-PcSmbConnectionField $connection 'NumOpens')
                    Encrypted=(Get-PcSmbConnectionField $connection 'Encrypted')
                    ContinuouslyAvailable=(Get-PcSmbConnectionField $connection 'ContinuouslyAvailable')
                })
            }
        }catch{
            $rows.Clear();$status='Failed';$issue=$_.Exception.Message
        }
    }
    [pscustomobject]@{CollectedAt=$collectedAt;Status=$status;Issue=$issue;Rows=$rows.ToArray()}
}
function New-PcSmbConnectionMenuItem($Row) {
    [pscustomobject]@{
        Id=$Row.Id
        Label=('{0} | SMB {1} | Opens: {2}' -f $Row.SharePath,$Row.Dialect,$Row.NumOpens)
        Detail=('User: {0} | Credential identity: {1}' -f $Row.UserName,$Row.CredentialIdentity)
        SearchText=($Row.ServerName+' '+$Row.ShareName+' '+$Row.UserName+' '+$Row.CredentialIdentity)
        Data=$Row
    }
}
function Start-PcSmbConnections {
    $snapshot=Get-PcSmbConnections;$state=@{}
    while($true){
        $menu=@(foreach($row in $snapshot.Rows){New-PcSmbConnectionMenuItem $row})
        $result=if($snapshot.Status -ne 'OK'){$snapshot.Status+': '+$snapshot.Issue}elseif(-not $snapshot.Rows.Count){'No SMB client connections returned in this logon/elevation context.'}else{'Connections: '+$snapshot.Rows.Count}
        $description=('{0:HH:mm:ss} snapshot | {1} | Local SMB client only; C: scope and collection notes' -f $snapshot.CollectedAt,$result)
        $choice=Show-PcMenu -Title 'Windows > Network > SMB client connections' -Items $menu -State $state -Filterable -Refreshable -Description $description -Commands @{C='Scope and collection notes'}
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcSmbConnections}
            'Select'{Show-PcListDetails ($choice.Item.Data | Select-Object ServerName,ShareName,SharePath,UserName,CredentialIdentity,Dialect,NumOpens,Encrypted,ContinuouslyAvailable) 'SMB client connection (cached snapshot)'}
            'Command'{if($choice.Command -eq 'C'){
                Show-PcListDetails ([pscustomobject]@{
                    CollectedAt=$snapshot.CollectedAt;Status=$snapshot.Status;CollectionIssue=$snapshot.Issue
                    Scope='Outbound SMB connections from this Windows client, visible to the current logon/elevation context. An elevated console may see a different set; an access error may require an Administrator session.'
                    Identity='UserName is the logon identity. CredentialIdentity is the account used for the share connection, which can differ. No password or credential object is displayed.'
                    Limitations='NumOpens is an aggregate count, not a list of filenames or locks. This does not enumerate NAS-wide sessions, other clients, server-side open files, share ACLs or effective write permissions. Zero opens/empty results do not prove a document is unlocked.'
                    Actions='Read-only snapshot; filter by server, share or identity, select for full details, and use R to refresh. No connections are created, disconnected or modified.'
                }) 'SMB collection notes'
            }}
        }
    }
}

function Get-PcSmbDiagnosticCatalog {
    @(
        [pscustomobject]@{Key='1';Id='Connections';Name='Client connections and identities';Command='Get-SmbConnection';Admin=$false;Fields=@()}
        [pscustomobject]@{Key='2';Id='Mappings';Name='Mapped shares and drive letters';Command='Get-SmbMapping';Admin=$false;Fields=@('LocalPath','RemotePath','Status','Persistent')}
        [pscustomobject]@{Key='3';Id='ClientConfiguration';Name='SMB client signing, encryption and guest settings';Command='Get-SmbClientConfiguration';Admin=$false;Fields=@('EnableSecuritySignature','RequireSecuritySignature','EnableInsecureGuestLogons','RequireEncryption','EnableMultiChannel','ConnectionCountPerRssNetworkInterface','DirectoryCacheLifetime','FileInfoCacheLifetime','FileNotFoundCacheLifetime')}
        [pscustomobject]@{Key='4';Id='Multichannel';Name='Client multichannel paths and interfaces';Command='Get-SmbMultichannelConnection';Admin=$false;Fields=@('ServerName','Selected','ClientIpAddress','ServerIpAddress','ClientInterfaceIndex','ServerInterfaceIndex','ClientRssCapable','ClientRdmaCapable','CurrentChannels','MaxChannels')}
        [pscustomobject]@{Key='5';Id='Sessions';Name='Clients connected to THIS Windows file server';Command='Get-SmbSession';Admin=$true;Fields=@('SessionId','ClientComputerName','ClientUserName','NumOpens','SecondsExists','SecondsIdle','Dialect','Encrypted')}
        [pscustomobject]@{Key='6';Id='OpenFiles';Name='Open files hosted by THIS Windows file server';Command='Get-SmbOpenFile';Admin=$true;Fields=@('FileId','SessionId','Path','ShareRelativePath','ClientComputerName','ClientUserName','Permissions','Locks')}
        [pscustomobject]@{Key='7';Id='Shares';Name='Shares hosted by THIS Windows file server';Command='Get-SmbShare';Admin=$false;Fields=@('Name','Path','Description','ScopeName','Special','EncryptData','FolderEnumerationMode','CachingMode','ContinuouslyAvailable')}
        [pscustomobject]@{Key='8';Id='ShareAccess';Name='Share-level permissions on THIS Windows server';Command='Get-SmbShareAccess';Admin=$false;Fields=@('Name','ScopeName','AccountName','AccessControlType','AccessRight')}
    )
}
function Get-PcSmbDiagnosticSnapshot {
    param([ValidateSet('Mappings','ClientConfiguration','Multichannel','Sessions','OpenFiles','Shares','ShareAccess')][string]$Kind,[string]$ShareName)
    $spec=Get-PcSmbDiagnosticCatalog | Where-Object Id -EQ $Kind | Select-Object -First 1
    $rows=New-Object 'Collections.Generic.List[object]';$status='OK';$issue=''
    if(-not (Get-Command $spec.Command -ErrorAction SilentlyContinue)){$status='Unavailable';$issue='Missing '+$spec.Command}
    else{
        try{
            if($Kind -eq 'ShareAccess'){
                if([string]::IsNullOrWhiteSpace($ShareName) -or $ShareName.IndexOfAny([char[]]'*?[]') -ge 0){throw 'Enter one exact local share name, without wildcard characters.'}
                $raw=@(Get-SmbShareAccess -Name $ShareName -ErrorAction Stop)
            }else{$raw=@(& $spec.Command -ErrorAction Stop)}
            $index=0
            foreach($record in $raw){
                if($null -eq $record){continue};$index++
                $projected=[ordered]@{Id=($Kind+'-'+$index)}
                foreach($field in $spec.Fields){$projected[$field]=Get-PcSmbConnectionField $record $field}
                $rows.Add([pscustomobject]$projected)
            }
        }catch{$rows.Clear();$status='Failed';$issue=$_.Exception.Message}
    }
    [pscustomobject]@{CollectedAt=(Get-Date);Status=$status;Issue=$issue;Rows=$rows.ToArray();Kind=$Kind}
}
function Start-PcSmbDiagnosticView([string]$Kind,[string]$ShareName) {
    $snapshot=Get-PcSmbDiagnosticSnapshot $Kind $ShareName;$state=@{}
    $spec=Get-PcSmbDiagnosticCatalog | Where-Object Id -EQ $Kind | Select-Object -First 1
    while($true){
        $items=@(foreach($row in $snapshot.Rows){
            $parts=@(foreach($field in $spec.Fields){'{0}: {1}' -f $field,$row.$field})
            [pscustomobject]@{Id=$row.Id;Label=($parts[0..([math]::Min(2,$parts.Count-1))] -join ' | ');Detail=($parts -join ' | ');SearchText=($parts -join ' ');Data=$row}
        })
        $description=if($snapshot.Status -eq 'OK'){'Snapshot '+$snapshot.CollectedAt.ToString('HH:mm:ss')+' | '+$snapshot.Rows.Count+' returned | Local Windows scope; current logon/elevation context.'}else{$snapshot.Status+': '+$snapshot.Issue}
        $choice=Show-PcMenu -Title ('Windows > Network > SMB > '+$spec.Name) -Items $items -State $state -Filterable -Refreshable -Description $description
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcSmbDiagnosticSnapshot $Kind $ShareName}
            'Select'{Show-PcListDetails ($choice.Item.Data | Select-Object -Property $spec.Fields) 'SMB details (cached; read-only)'}
        }
    }
}
function Get-PcFilesystemAclSnapshot([string]$LiteralPath) {
    if($LiteralPath -notmatch '^(?:[a-zA-Z]:[\\/]|\\\\[^\\]+\\[^\\]+)'){throw 'Enter an absolute filesystem path, such as C:\Data or \\NAS\Share\Folder.'}
    $item=Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
    if($item.PSProvider.Name -ne 'FileSystem'){throw 'Only filesystem paths are supported.'}
    $acl=Get-Acl -LiteralPath $item.FullName -ErrorAction Stop
    $rules=@(foreach($rule in $acl.Access){
        [pscustomobject]@{Identity=[string]$rule.IdentityReference;Type=[string]$rule.AccessControlType;Rights=[string]$rule.FileSystemRights;IsInherited=$rule.IsInherited;InheritanceFlags=[string]$rule.InheritanceFlags;PropagationFlags=[string]$rule.PropagationFlags}
    })
    [pscustomobject]@{Path=$item.FullName;Owner=[string]$acl.Owner;InheritanceProtected=$acl.AreAccessRulesProtected;Attributes=[string]$item.Attributes;Rules=$rules;Notes='ACL entries and inheritance only; not an effective-access calculation. Allow/Deny ordering, groups, share permissions and the server filesystem all affect access. A Synology SMB view may not expose every DSM ACL detail.'}
}
function Start-PcFilesystemAclInspector {
    $path=Read-PcInput 'Absolute local or UNC file/folder path (literal; no quotes)'
    if([string]::IsNullOrWhiteSpace($path)){return}
    $snapshot=Get-PcFilesystemAclSnapshot $path
    $state=@{};$index=0
    $items=@(foreach($rule in $snapshot.Rules){
        $index++
        [pscustomobject]@{Id=('ace-'+$index);Label=($rule.Type+' | '+$rule.Identity+' | '+$rule.Rights);Detail=('Inherited: '+$rule.IsInherited+' | '+$rule.InheritanceFlags+' | '+$rule.PropagationFlags);Data=$rule}
    })
    while($true){
        $choice=Show-PcMenu -Title 'Filesystem ACL entries (not calculated effective access)' -Items $items -State $state -Filterable -Description ($snapshot.Path+' | Owner: '+$snapshot.Owner+' | Inheritance protected: '+$snapshot.InheritanceProtected) -Commands @{C='Ownership, attributes and scope'}
        switch($choice.Action){
            'Back'{return}
            'Select'{Show-PcListDetails $choice.Item.Data 'Filesystem ACE (cached)'}
            'Command'{if($choice.Command -eq 'C'){Show-PcListDetails ($snapshot | Select-Object Path,Owner,InheritanceProtected,Attributes,Notes) 'ACL scope and ownership'}}
        }
    }
}
function Start-PcSmbEvents {
    if(-not (Get-Command Get-WinEvent -ErrorAction SilentlyContinue)){throw 'Get-WinEvent is unavailable.'}
    $logs=@(Get-WinEvent -ListLog 'Microsoft-Windows-SMB*' -ErrorAction Stop | Sort-Object LogName)
    if(-not $logs.Count){Write-Host 'No SMB event channels returned for this Windows installation.';Wait-PcMenuReturn;return}
    $items=@(foreach($log in $logs){[pscustomobject]@{Id=$log.LogName;Label=$log.LogName;Detail=('Enabled: '+$log.IsEnabled+' | Records: '+$log.RecordCount);Data=$log}})
    $state=@{}
    while($true){
        $choice=Show-PcMenu -Title 'Windows > SMB event channels' -Items $items -State $state -Filterable -Description 'Local client/server channels. Disabled logs are not enabled by this tool; permissions may restrict access.'
        if($choice.Action -eq 'Back'){return}
        if($choice.Action -eq 'Select'){Start-PcEventBrowser $choice.Item.Data.LogName}
    }
}
function Start-PcSmbMenu {
    $state=@{}
    while($true){
        $menu=@(foreach($entry in @(Get-PcSmbDiagnosticCatalog)){
            $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@($entry.Command);Admin=$entry.Admin})
            $reason=if($availability.Available){''}else{$availability.Reason}
            New-PcMenuItem $entry.Key $entry.Name 'Check' 'Read-only' $reason
        })
        $events=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false})
        $acl=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@('Get-Item','Get-Acl');Admin=$false})
        $menu+=New-PcMenuItem '9' 'SMB client/server event logs' 'Menu' '' $(if($events.Available){''}else{$events.Reason})
        $menu+=New-PcMenuItem '10' 'Filesystem ACL and inheritance inspector' 'Check' 'Local or UNC path; no permissions are changed' $(if($acl.Available){''}else{$acl.Reason})
        $answer=Read-PcCategoryMenu 'Windows > Network > SMB diagnostics' $menu $state 'Server views query THIS Windows machine, not a Synology NAS. No disconnect, close, delete or permission-change actions.'
        if($null -eq $answer -or $answer -in @('0','B')){return}
        try{
            if($answer -eq '9'){Start-PcSmbEvents;continue}
            if($answer -eq '10'){Start-PcFilesystemAclInspector;continue}
            $entry=Get-PcSmbDiagnosticCatalog | Where-Object Key -EQ $answer | Select-Object -First 1
            if(-not $entry){continue}
            $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@($entry.Command);Admin=$entry.Admin})
            if(-not $availability.Available){throw $availability.Reason}
            if($entry.Id -eq 'Connections'){Start-PcSmbConnections;continue}
            $share=''
            if($entry.Id -eq 'ShareAccess'){$share=Read-PcInput 'Exact share name hosted on THIS Windows server';if(-not $share){continue}}
            Start-PcSmbDiagnosticView $entry.Id $share
        }catch [OperationCanceledException]{continue}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
# END NETWORK CONNECTIONS

# BEGIN PRINTER DIAGNOSTICS
# Read-only printer diagnosis. Network checks send TCP handshakes, never print data.
function New-PcPrintFinding($Level,$Title,$Evidence,$NextCheck) {
 [pscustomobject]@{Level=$Level;Title=$Title;Evidence=$Evidence;NextCheck=$NextCheck}
}
function New-PcPrintCoverage($Source,$Status,$Detail,$Count=0) {
 [pscustomobject]@{Source=$Source;Status=$Status;Count=$Count;Detail=$Detail}
}
function Get-PcPrintTransport($Printer,$Port) {
 $name=[string]$Printer.Name;$portName=[string]$Printer.PortName
 if($name -match '^\\\\([^\\]+)\\(.+)$'){
  return [pscustomobject]@{Kind='Print server';Server=$Matches[1];Probes=@();Note='Connected shared queue. Local evidence does not expose server-side jobs, logs or the physical printer port. Investigate on the named print server; no automatic server probes.'}
 }
 if([string]$Printer.Type -eq 'Connection'){return [pscustomobject]@{Kind='Print server';Server='';Probes=@();Note='Connected queue; server endpoint not established. Local logs may omit the failure on the print server.'}}
 if($portName -match '^(?i)WSD-' -or [string]$Port.PortMonitor -match '(?i)WSD') {return [pscustomobject]@{Kind='WSD';Server='';Probes=@();Note='WSD discovery/device status is not a RAW TCP port. No port 9100 assumption; verify discovery and the device panel.'}}
 $uri=$null
 if([uri]::TryCreate($portName,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('ipp','ipps','http','https')){
  if($uri.UserInfo){return [pscustomobject]@{Kind='URI with credentials';Server='';Probes=@();Note='Embedded URI credentials: endpoint probe skipped.'}}
  $number=$uri.Port;if($number -lt 1){$number=if($uri.Scheme -in @('ipp','ipps')){631}elseif($uri.Scheme -eq 'https'){443}else{80}}
  return [pscustomobject]@{Kind=($uri.Scheme.ToUpperInvariant());Server='';Probes=@([pscustomobject]@{Target=$uri.DnsSafeHost;Port=$number});Note='URI TCP endpoint only; IPP, HTTP authentication, TLS and application responses are not tested.'}
 }
 if($Port.PrinterHostAddress){
  $protocol=[string]$Port.Protocol;$number=0
  if($protocol -in @('2','LPR')){$kind='LPR';$number=515}
  elseif($protocol -in @('1','RAW')){$kind='RAW';$null=[int]::TryParse([string]$Port.PortNumber,[ref]$number)}
  else{return [pscustomobject]@{Kind='Unknown TCP protocol';Server='';Probes=@();Note='Host known but protocol is not recognized. No port is guessed.'}}
  $probes=@();if($number -ge 1 -and $number -le 65535){$probes=@([pscustomobject]@{Target=[string]$Port.PrinterHostAddress;Port=$number})}
  return [pscustomobject]@{Kind=$kind;Server='';Probes=$probes;Note='Only the configured RAW port or standard LPR port is checked. A successful handshake does not prove that the printer can render or print a job.'}
 }
 $kind=if($portName -match '^(?i)(USB\d+|LPT\d+:?|COM\d+:?)$'){'Local device'}elseif($portName -match '^(?i)(FILE:|PORTPROMPT:|NUL:)$'){'File / virtual port'}else{'Unknown / pooled port'}
 [pscustomobject]@{Kind=$kind;Server='';Probes=@();Note='No established network endpoint. USB/device connectivity, virtual output and pooled/custom ports require their own investigation.'}
}
function ConvertTo-PcPrintSafePort([string]$Name) {
 $uri=$null
 if([uri]::TryCreate($Name,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -in @('ipp','ipps','http','https')){return ($uri.Scheme+'://'+$uri.DnsSafeHost+$(if($uri.Port -gt 0){':'+$uri.Port}else{''})+'/[path and credentials omitted]')}
 return $Name
}
function Test-PcPrintEndpoint {
 param([string]$Target,[ValidateRange(1,65535)][int]$Port,[ValidateRange(100,10000)][int]$TimeoutMs=2500)
 Test-NetworkTarget $Target
 $client=$null
 try{if([Net.Sockets.Socket]::OSSupportsIPv6){$client=[Net.Sockets.TcpClient]::new([Net.Sockets.AddressFamily]::InterNetworkV6);$client.Client.DualMode=$true}else{$client=[Net.Sockets.TcpClient]::new()}}catch{if($client){$client.Close()};$client=[Net.Sockets.TcpClient]::new()}
 $pending=$null;$watch=[Diagnostics.Stopwatch]::StartNew();$status='Failed';$detail='';$code=''
 try{
  $pending=$client.BeginConnect($Target,$Port,$null,$null)
  if(-not $pending.AsyncWaitHandle.WaitOne($TimeoutMs)){$status='Timed out';$detail='Connection timed out, including name resolution.'}
  else{$client.EndConnect($pending);$status='Connected';$detail='TCP handshake succeeded; printing/application health is not established.'}
 }catch{
  $detail=$_.Exception.Message;$cause=$_.Exception
  while($cause -and -not ($cause -is [Net.Sockets.SocketException])){$cause=$cause.InnerException}
  if($cause){$code=[string]$cause.SocketErrorCode;$status=switch($code){'HostNotFound'{'DNS failure'} 'NoData'{'DNS failure'} 'TryAgain'{'DNS failure'} 'ConnectionRefused'{'Refused'} default{'Failed'}}}
 }finally{if($pending){$pending.AsyncWaitHandle.Close()};$client.Close();$watch.Stop()}
 [pscustomobject]@{Target=$Target;Port=$Port;Status=$status;SocketError=$code;Detail=$detail;Milliseconds=$watch.ElapsedMilliseconds}
}
function ConvertFrom-PcPrintXml([string]$Text) {
 if($Text.Length -gt 1MB){throw 'Event XML exceeds 1 MiB.'}
 $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=1MB
 $inputReader=[IO.StringReader]::new($Text);$reader=$null
 try{
  $reader=[Xml.XmlReader]::Create($inputReader,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader);$data=[ordered]@{};$index=0
  foreach($node in $doc.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"] | /*[local-name()="Event"]/*[local-name()="UserData"]//*[not(*)]')){
   $index++;$key=if($node.HasAttribute('Name')){$node.GetAttribute('Name')}elseif($node.LocalName -ne 'Data'){$node.LocalName}else{'Data'+$index}
   if($data.Contains($key)){$key+='_'+$index};$data[$key]=$node.InnerText
  }
  [pscustomobject]$data
 }finally{if($reader){$reader.Dispose()};$inputReader.Dispose()}
}
function Get-PcPrintErrorDescription([string]$Value,[switch]$HResult) {
 $number=[uint32]0;$text=$Value.Trim()
 try{
  if($text -match '^0x[0-9a-fA-F]{1,8}$'){$number=[Convert]::ToUInt32($text.Substring(2),16)}
  elseif($text -match '^-?\d{1,10}$'){$signed=[long]::Parse($text);if($signed -lt [int]::MinValue -or $signed -gt [uint32]::MaxValue){return $null};$number=if($signed -lt 0){[uint32]($signed+4294967296)}else{[uint32]$signed}}else{return $null}
 }catch{return $null}
 if($number -eq 0){return $null}
 $code=$null
 if($number -le 65535 -and -not $HResult){$code=[int]$number}
 elseif(($number -band [uint32]4294901760) -eq [uint32]2147942400){$code=[int]($number -band 65535)}
 if($null -eq $code){return ('Raw code '+$text+'; not identified as a Win32 code or HRESULT_FROM_WIN32.')}
 $description=([ComponentModel.Win32Exception]::new($code)).Message
 return ($text+' | Win32 '+$code+': '+$description+' (meaning depends on the failing operation)')
}
function Get-PcPrinterEvents {
 param($Printer,$Spooler,[datetime]$StartUtc,[datetime]$EndUtc,[ValidateRange(1,500)][int]$Limit=200,[object[]]$Jobs=@())
 $events=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
 $aliases=@([string]$Printer.Name);if([string]$Printer.Name -match '^\\\\[^\\]+\\(.+)$'){$aliases+=$Matches[1]}
 $sources=@(
  @{Log='Microsoft-Windows-PrintService/Admin';Provider='Microsoft-Windows-PrintService';Ids=@();Kind='Print'},
  @{Log='Microsoft-Windows-PrintService/Operational';Provider='Microsoft-Windows-PrintService';Ids=@();Kind='Print'},
  @{Log='Application';Provider='Application Error','Windows Error Reporting';Ids=@(1000,1001);Kind='Crash'},
  @{Log='System';Provider='Service Control Manager';Ids=@(7000,7023,7031,7034);Kind='Service'}
 )
 foreach($source in $sources){
  try{
   $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
   if(-not $log.IsEnabled){$coverage.Add((New-PcPrintCoverage $source.Log 'Disabled' 'Channel disabled. Past failures cannot be recovered by enabling it now.'));continue}
   if($log.RecordCount -eq 0){$coverage.Add((New-PcPrintCoverage $source.Log 'Empty' 'No retained events.'));continue}
   $oldest=@(Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop)
   $gap=$oldest.Count -and $oldest[0].TimeCreated.ToUniversalTime() -gt $StartUtc
   $filter=@{LogName=$source.Log;ProviderName=$source.Provider;StartTime=$StartUtc;EndTime=$EndUtc};if($source.Ids.Count){$filter.Id=$source.Ids}
   $errors=@();$raw=@(Get-WinEvent -FilterHashtable $filter -MaxEvents $Limit -ErrorAction SilentlyContinue -ErrorVariable errors)
   $unexpected=@($errors|Where-Object {$_.FullyQualifiedErrorId -notmatch '^NoMatchingEventsFound'});if($unexpected.Count){throw $unexpected[0]}
   $bad=0;$bytes=0;$limited=$false;$retained=0
   foreach($event in $raw){
    try{
     $xml=$event.ToXml();$bytes+=[Text.Encoding]::UTF8.GetByteCount($xml);if($bytes -gt 4MB){$limited=$true;break}
     $data=ConvertFrom-PcPrintXml $xml;$message='';try{$message=[string]$event.Message}catch{$message='[Rendered message unavailable; inspect XML.]'}
     $match='';$values=@($data.PSObject.Properties|ForEach-Object {[string]$_.Value})
     if($source.Kind -eq 'Print'){
      $printerFields=@($data.PSObject.Properties|Where-Object Name -Match '^(?i)(PrinterName|Printer|QueueName|PrintQueue|DeviceName)$'|ForEach-Object {[string]$_.Value})
      foreach($alias in $aliases){
       if($printerFields -contains $alias){$match='Structured printer-name field';break}
       # An explicit different queue overrides coincidental user/document/message text.
       if($printerFields.Count){continue}
       if($values -contains $alias){$match='Structured value only (possible match)';break}
       if($alias.Length -ge 3 -and $message -match ('(?i)(?<![\p{L}\p{N}_])'+[regex]::Escape($alias)+'(?![\p{L}\p{N}_])')){$match='Message text only (possible match)'}
      }
     }elseif($source.Kind -eq 'Crash'){
      if(($values -join ' ')+' '+$message -match '(?i)(?<![a-z0-9_])(spoolsv|splwow64|PrintIsolationHost)\.exe(?![a-z0-9_])'){$match='Local print-process context (not printer-specific)'}
     }else{
      $names=@('Spooler','Print Spooler');if($Spooler.DisplayName){$names+=[string]$Spooler.DisplayName}
      if(@($values|Where-Object {$_ -in $names}).Count){$match='Local spooler service context (not printer-specific)'}
     }
     if(-not $match){continue}
     $codes=New-Object 'Collections.Generic.List[string]'
     foreach($p in $data.PSObject.Properties){if($p.Name -match '^(?i)(ErrorCode|Win32Error|Win32ErrorCode|HRESULT|HResult|ResultCode)$'){$decoded=Get-PcPrintErrorDescription ([string]$p.Value) -HResult:($p.Name -eq 'HRESULT');if($decoded){$codes.Add($decoded)}}}
     if(-not $codes.Count -and $message -match '(?i)Win32[^:\r\n]*:\s*(0x[0-9a-f]+|-?\d+)'){$decoded=Get-PcPrintErrorDescription $Matches[1];if($decoded){$codes.Add($decoded)}}
     $jobId=$null
     foreach($p in $data.PSObject.Properties){if($p.Name -match '^(?i)(JobId|JobIdentifier|JobNumber)$'){$number=0;if([int]::TryParse([string]$p.Value,[ref]$number)){$jobId=$number;break}}}
     $currentJobMatch=$null -ne $jobId -and @($Jobs|Where-Object ID -EQ $jobId).Count -gt 0
     $events.Add([pscustomobject]@{JobId=$jobId;CurrentJobIdMatch=$currentJobMatch;Log=$source.Log;Id=$event.Id;RecordId=$event.RecordId;TimeUtc=$event.TimeCreated.ToUniversalTime().ToString('o');Level=$event.Level;Kind=$source.Kind;Match=$match;Codes=@($codes.ToArray());Fields=$data;Message=$message;Xml=$xml});$retained++
    }catch{$bad++}
   }
   $status=if($raw.Count -ge $Limit -or $gap -or $limited){'Limited'}elseif($bad){'Partial'}elseif(-not $raw.Count){'Empty'}else{'Read'}
   $coverage.Add((New-PcPrintCoverage $source.Log $status ("Newest $Limit candidates before correlation; matched $retained. Retention gap: $gap. Malformed/oversized events skipped: $bad. 4 MiB XML budget. Only local retained logs; not a complete history.") $raw.Count))
  }catch{$coverage.Add((New-PcPrintCoverage $source.Log 'Unavailable' $_.Exception.Message))}
 }
 [pscustomobject]@{Events=@($events.ToArray()|Sort-Object TimeUtc -Descending);Coverage=@($coverage.ToArray())}
}
function Get-PcPrinterDiagnosis {
 param($Printer,[ValidateRange(1,168)][int]$Hours=24)
 $end=[datetime]::UtcNow;$start=$end.AddHours(-$Hours);$findings=New-Object 'Collections.Generic.List[object]';$coverage=New-Object 'Collections.Generic.List[object]'
 $cim=$null;$jobs=@();$port=$null;$driver=$null;$spooler=$null;$probes=@()
 try{
  $cim=@(Get-CimInstance -ClassName Win32_Printer -OperationTimeoutSec 10 -ErrorAction Stop|Where-Object Name -EQ $Printer.Name|Select-Object Name,WorkOffline,PrinterStatus,DetectedErrorState,ExtendedDetectedErrorState,ExtendedPrinterStatus,PrintProcessor,PrintJobDataType,DriverName,PortName)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'CIM printer status' $(if($cim){'Read'}else{'Absent'}) 'Combines CIM status with the PrintManagement queue; no silent fallback.' $(if($cim){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'CIM printer status' 'Unavailable' $_.Exception.Message))}
 try{$jobs=@(Get-PrintJob -PrinterName $Printer.Name -ErrorAction Stop|Select-Object -First 101|Select-Object ID,DocumentName,UserName,JobStatus,SubmittedTime,Size,TotalPages,PagesPrinted);$coverage.Add((New-PcPrintCoverage 'Print jobs' $(if($jobs.Count -gt 100){'Limited'}elseif($jobs.Count){'Read'}else{'Empty'}) 'Newest/order as returned by Windows; maximum 100 jobs. Current user may not see other users jobs.' $jobs.Count));$jobs=@($jobs|Select-Object -First 100)}catch{$coverage.Add((New-PcPrintCoverage 'Print jobs' 'Unavailable' $_.Exception.Message))}
 try{
  $port=@(Get-PrinterPort -ErrorAction Stop|Where-Object Name -EQ $Printer.PortName|Select-Object Name,Description,PortMonitor,PrinterHostAddress,PortNumber,Protocol,SNMPEnabled,SNMPIndex,LprQueueName)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'Printer port' $(if($port){'Read'}else{'Absent'}) 'Exact port match only; pooled/custom ports may not resolve. SNMP community values excluded.' $(if($port){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'Printer port' 'Unavailable' $_.Exception.Message))}
 try{
  $driver=@(Get-PrinterDriver -ErrorAction Stop|Where-Object Name -EQ $Printer.DriverName|Select-Object Name,Manufacturer,PrinterEnvironment,MajorVersion,DriverVersion,InfPath,DriverPath,ConfigFile,PrintProcessor)|Select-Object -First 1
  $coverage.Add((New-PcPrintCoverage 'Printer driver' $(if($driver){'Read'}else{'Absent'}) 'Local driver inventory only; presence/version alone does not establish a working driver.' $(if($driver){1}else{0})))
 }catch{$coverage.Add((New-PcPrintCoverage 'Printer driver' 'Unavailable' $_.Exception.Message))}
 try{$spooler=Get-Service Spooler -ErrorAction Stop|Select-Object Name,DisplayName,Status,StartType;$coverage.Add((New-PcPrintCoverage 'Local spooler' 'Read' 'Current service state, not the state at failure.' 1))}catch{$coverage.Add((New-PcPrintCoverage 'Local spooler' 'Unavailable' $_.Exception.Message))}
 $transport=Get-PcPrintTransport $Printer $port
 foreach($endpoint in $transport.Probes){
  try{$probes+=Test-PcPrintEndpoint $endpoint.Target $endpoint.Port;$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Read' 'One bounded TCP handshake; includes name resolution. Does not send a test page.' 1))}catch{$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Unavailable' $_.Exception.Message))}
 }
 if(-not $transport.Probes.Count){$coverage.Add((New-PcPrintCoverage 'Configured endpoint' 'Not tested' $transport.Note))}
 if($spooler -and [string]$spooler.Status -ne 'Running'){$findings.Add((New-PcPrintFinding 'Observed' 'Local Print Spooler is not running' ([string]$spooler.Status) 'Review service failures below. Use the existing confirmed start/restart action if appropriate.'))}
 $status=[string]$Printer.PrinterStatus
 if($status -match '(?i)(Paused|Error|PaperJam|PaperOut|PaperProblem|Offline|OutputBinFull|NotAvailable|NoToner|UserIntervention|OutOfMemory|DoorOpen|ServerUnknown)'){$findings.Add((New-PcPrintFinding 'Reported' 'Windows reports a printer condition' $status 'Check the printer panel and associated job/event details; device status may be stale.'))}
 if($cim.WorkOffline){$findings.Add((New-PcPrintFinding 'Observed' 'Queue is configured to work offline' 'Win32_Printer.WorkOffline=True' 'Review the queue offline setting and device connectivity.'))}
 $states=@{3='Low paper';4='No paper';5='Low toner';6='No toner';7='Door open';8='Paper jam';9='Offline';10='Service requested';11='Output bin full'}
 if($cim -and $states.ContainsKey([int]$cim.DetectedErrorState)){$findings.Add((New-PcPrintFinding 'Reported' ('Device condition: '+$states[[int]$cim.DetectedErrorState]) ('CIM DetectedErrorState='+$cim.DetectedErrorState) 'Verify on the device panel. Windows/driver status may be stale; low supplies need not stop printing.'))}
 foreach($job in $jobs){
  if([string]$job.JobStatus -match '(?i)(Error|Paused|Offline|Blocked|PaperOut|UserIntervention)'){$findings.Add((New-PcPrintFinding 'Reported' ('Job '+$job.ID+' reports '+$job.JobStatus) ('Submitted: '+$job.SubmittedTime+' | Pages: '+$job.PagesPrinted+'/'+$job.TotalPages) 'Inspect matching event evidence. A failed job flag alone does not identify the cause.'))}
  elseif($job.SubmittedTime -and ([string]$job.JobStatus -notmatch '(?i)(Printed|Deleted|Completed|Retained)') -and $job.SubmittedTime.ToUniversalTime() -lt $end.AddMinutes(-15)){$findings.Add((New-PcPrintFinding 'Context' ('Job '+$job.ID+' has been pending for over 15 minutes') ('Status: '+$job.JobStatus+' | Submitted: '+$job.SubmittedTime) 'Review size, page progress and earlier jobs. Age alone does not prove a blocked queue.'))}
 }
 foreach($probe in $probes){
  $evidence=$probe.Target+':'+$probe.Port+' | '+$probe.Status+' | '+$probe.SocketError+' | '+$probe.Detail
  if($probe.Status -ne 'Connected'){$findings.Add((New-PcPrintFinding 'Likely' 'Configured printing endpoint could not be reached' $evidence 'Verify the configured address, DNS, power and network/firewall path. A timeout does not identify which device is at fault.'))}
  else{$findings.Add((New-PcPrintFinding 'Context' 'Printing endpoint accepts TCP connections' $evidence 'If printing still fails, inspect job, rendering and device errors; an open port does not prove printing works.'))}
 }
 if($port.SNMPEnabled){$findings.Add((New-PcPrintFinding 'Context' 'SNMP status monitoring is enabled' ('Device index: '+$port.SNMPIndex) 'If Windows says offline while the endpoint responds, verify SNMP monitoring against device settings. This is a hypothesis; SNMP was not queried or changed.'))}
 if($transport.Kind -eq 'Print server'){$findings.Add((New-PcPrintFinding 'Context' 'Print-server evidence may be required' ($transport.Server+' | '+$transport.Note) 'Run this diagnostic on the print server for its local queue and logs. A client report cannot establish the server-side cause.'))}
 if(-not $driver -and @($coverage|Where-Object {$_.Source -eq 'Printer driver' -and $_.Status -eq 'Absent'}).Count){$findings.Add((New-PcPrintFinding 'Context' 'Configured driver was not found in local inventory' ([string]$Printer.DriverName) 'Verify the driver on the machine that hosts this queue. This does not prove the driver is missing on a print server.'))}
 $history=Get-PcPrinterEvents $Printer $spooler $start $end -Jobs $jobs;foreach($c in $history.Coverage){$coverage.Add($c)}
 foreach($event in $history.Events){
  if($event.Kind -eq 'Print' -and $event.Level -in @(1,2,3)){
   $level=if($event.Match -eq 'Structured printer-name field'){'Reported'}else{'Context'}
   $findings.Add((New-PcPrintFinding $level ('Print failure/warning event '+$event.Id) ($event.TimeUtc+' | '+$event.Log+'#'+$event.RecordId+' | '+$event.Match+' | '+($event.Codes -join '; ')+' | '+$event.Message) 'Open the event evidence for the original Windows message and XML. Verify job/time; name matching is not definitive job correlation.'))
  }elseif($event.Kind -ne 'Print'){$findings.Add((New-PcPrintFinding 'Context' ('Local '+$event.Kind.ToLowerInvariant()+' event '+$event.Id) ($event.TimeUtc+' | '+$event.Log+'#'+$event.RecordId+' | '+$event.Message) 'Review failing component/module and timing; this event is not attributed to this printer or driver automatically.'))}
 }
 if(-not @($findings|Where-Object Level -in @('Likely','Reported','Observed')).Count){$findings.Add((New-PcPrintFinding 'Unknown' 'No specific cause established from the available evidence' 'Review coverage and source data; a normal status or empty queue is not proof of successful printing.' 'Reproduce one failure, note the exact time/job, and refresh. Check device and print-server evidence where applicable.'))}
 $safePrinter=$Printer|Select-Object Name,Type,PrinterStatus,DriverName,PortName,Shared;$safePrinter.PortName=ConvertTo-PcPrintSafePort $safePrinter.PortName
 if($port){$port.Name=ConvertTo-PcPrintSafePort $port.Name};if($cim){$cim.PortName=ConvertTo-PcPrintSafePort $cim.PortName}
 [pscustomobject]@{PrinterName=$Printer.Name;Hours=$Hours;StartUtc=$start.ToString('o');EndUtc=$end.ToString('o');CapturedUtc=[datetime]::UtcNow.ToString('o');Printer=$safePrinter;CimPrinter=$cim;Jobs=$jobs;Port=$port;Driver=$driver;Spooler=$spooler;Transport=$transport;Probes=$probes;Events=$history.Events;Results=@($findings.ToArray());Coverage=@($coverage.ToArray());Note='Live local evidence and review leads, not a guaranteed root cause. Event names can be ambiguous and historical job IDs reused. Remote server/device-only failures, disabled/rotated logs and driver status gaps may hide the cause. No settings/jobs/logs are changed; no test page is sent. JSON export includes document names, users and event text. URI paths/credentials and SNMP communities are excluded from configuration snapshots; event/job text may still contain sensitive data.'}
}
function Show-PcPrinterDiagnosis($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$f=$Snapshot.Results[$i];$color=switch($f.Level){'Reported'{'Red'} 'Observed'{'Yellow'} 'Likely'{'Yellow'} 'Unknown'{'Magenta'} default{'Gray'}};[pscustomobject]@{Id=[string]$i;Label=('['+$f.Level+'] '+$f.Title);Detail=$f.Evidence;LabelParts=@([pscustomobject]@{Text=('['+$f.Level+'] '+$f.Title);Color=$color});Record=$f}})
  $choice=Show-PcMenu -Title 'Printer diagnosis (read only)' -Items $rows -State $state -Filterable -HeaderLines @(('Printer: '+$Snapshot.PrinterName+' | Connection: '+$Snapshot.Transport.Kind),('UTC: '+$Snapshot.StartUtc+' to '+$Snapshot.EndUtc),'Reported: Windows/device signal | Observed: current state | Likely: inference | Context: check relevance.','R: coverage | D: jobs/config/events | E: export JSON/CSV | T: refresh') -Commands @{R='Coverage';D='Source data';E='Export';T='Refresh'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|Format-List *|Out-String|ForEach-Object {Write-Host ($_ -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Wait-PcMenuReturn;continue}
  switch($choice.Command){
   'R'{$Snapshot.Coverage|Format-Table -Wrap|Out-String|ForEach-Object {Write-Host ($_ -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Write-Host $Snapshot.Note;Wait-PcMenuReturn}
   'D'{($Snapshot|Select-Object Printer,CimPrinter,Jobs,Port,Driver,Spooler,Transport,Probes,Events|ConvertTo-Json -Depth 12)|Out-Host;Wait-PcMenuReturn}
   'E'{Write-Host 'JSON includes job/document/user names, Windows messages and XML; choose an appropriate local destination.';Export-PcSearchResults $Snapshot;Wait-PcMenuReturn}
   'T'{try{$fresh=@(Get-PcPrinters|Where-Object Name -EQ $Snapshot.PrinterName)|Select-Object -First 1;if(-not $fresh){throw 'Selected printer is no longer visible.'};$Snapshot=Get-PcPrinterDiagnosis -Printer $fresh -Hours $Snapshot.Hours}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}}
  }
 }
}
function New-PcPrinterSelection {
 param([object[]]$Printers)
 $default=[pscustomobject]@{Name='';Status='None';Detail='No default printer reported for the current Windows account.'}
 try{
  $matches=@(Get-CimInstance -ClassName Win32_Printer -Filter 'Default = TRUE' -OperationTimeoutSec 10 -ErrorAction Stop|Select-Object -First 2 -Property Name)
  if($matches.Count -eq 1 -and -not [string]::IsNullOrWhiteSpace($matches[0].Name)){$default.Name=[string]$matches[0].Name;$default.Status='Read';$default.Detail='Windows default printer for the current account; queried at selection time.'}
  elseif($matches.Count){$default.Status='Ambiguous';$default.Detail='Default-printer query returned ambiguous data; no queue is assumed default.'}
 }catch{$default.Status='Unavailable';$default.Detail=$_.Exception.Message}
 $state=@{};$found=$false
 $rows=@(for($i=0;$i -lt $Printers.Count;$i++){
  $p=$Printers[$i];$isDefault=$default.Status -eq 'Read' -and [string]::Equals([string]$p.Name,$default.Name,[StringComparison]::OrdinalIgnoreCase)
  if($isDefault -and -not $found){$state.SelectedId=[string]$i;$found=$true}
  [pscustomobject]@{Id=[string]$i;Label=($(if($isDefault){'[Default] '}else{''})+$p.Name);Detail=([string]$p.PrinterStatus+' | '+$p.DriverName);Record=$p}
 })
 $header=switch($default.Status){
  'Read'{'Default printer for current account: '+$default.Name+$(if(-not $found){' (not in the visible list)'}else{''})}
  'None'{'No default printer reported for the current account; choose a queue.'}
  'Ambiguous'{'Default printer is ambiguous; choose a queue.'}
  default{'Default printer could not be determined; choose a queue.'}
 }
 [pscustomobject]@{Items=$rows;State=$state;Default=$default;Header=$header}
}
function Start-PcPrinterDiagnosis {
 try{
  $inventoryError=''
  try{$printers=@(Get-PcPrinters)}catch{
   $inventoryError=$_.Exception.Message
   Write-Warning ('PrintManagement inventory failed; attempting CIM queue names: '+$inventoryError)
   $printers=@(Get-CimInstance -ClassName Win32_Printer -OperationTimeoutSec 10 -ErrorAction Stop|Select-Object Name,PrinterStatus,DriverName,PortName,Shared)
  }
  $selection=New-PcPrinterSelection $printers
  $choice=Show-PcMenu -Title 'Select printer to diagnose' -Items $selection.Items -State $selection.State -Filterable -HeaderLines @($selection.Header,'Printers visible to the current account; elevation may change connected queues. Arrows + Enter: choose.')
  if($choice.Action -ne 'Select'){return}
  $time=Read-PcCategoryMenu -Title 'Printer diagnosis lookback' -Items @((New-PcMenuItem '1' 'Last 24 hours'),(New-PcMenuItem '2' 'Last hour'),(New-PcMenuItem '3' 'Last 7 days')) -State @{}
  $hours=switch($time){'1'{24} '2'{1} '3'{168} default{return}}
  Write-Host 'Reading queue, device status and retained local events; probing only an established configured TCP endpoint...' -ForegroundColor Cyan
  $report=Get-PcPrinterDiagnosis -Printer $choice.Item.Record -Hours $hours
  $report|Add-Member NoteProperty DefaultPrinter $selection.Default
  $report.Coverage+=New-PcPrintCoverage 'Current-account default printer' $selection.Default.Status $selection.Default.Detail $(if($selection.Default.Status -eq 'Read'){1}else{0})
  if($inventoryError){$report.Coverage+=New-PcPrintCoverage 'PrintManagement queue inventory' 'Unavailable' ($inventoryError+' | Queue selected from CIM fallback.')}
  Show-PcPrinterDiagnosis $report
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{
  Write-Warning $_.Exception.Message
  try{$service=Get-Service Spooler -ErrorAction Stop;Write-Host ('Local spooler: '+$service.Status);if([string]$service.Status -ne 'Running'){Write-Warning 'A stopped/paused spooler blocks local printing and can prevent queue enumeration. Review service failures and the existing confirmed start/restart action.'}}catch{Write-Warning ('Spooler state unavailable: '+$_.Exception.Message)}
  Wait-PcMenuReturn
 }
}
# END PRINTER DIAGNOSTICS

# BEGIN PKTMON
# Packet Monitor is machine-wide. No eval/shell execution or implicit global filter clear/stop.
function Get-PcPktmonExecutable {
 $system=if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){'Sysnative'}else{'System32'}
 $path=Join-Path $env:windir ($system+'\pktmon.exe')
 if(-not [IO.File]::Exists($path)){throw 'Built-in pktmon.exe was not found. Packet Monitor requires a supported Windows 10/11 or Windows Server build.'}
 $path
}
function ConvertTo-PcPktmonArgument([string]$Value) {
 '"'+([regex]::Replace([regex]::Replace($Value,'(\\*)"','$1$1\"'),'(\\+)$','$1$1'))+'"'
}
function Invoke-PcPktmon {
 param([string[]]$Arguments,[ValidateRange(1,300)][int]$TimeoutSeconds=20,[switch]$AllowGlobalFilterClear)
 $allowed=@('help','status','list','counters','filter','start','stop','etl2pcap','etl2txt')
 if(-not $Arguments.Count -or $Arguments[0] -notin $allowed){throw 'Unsupported pktmon command.'}
 if($Arguments[0] -eq 'filter' -and ($Arguments.Count -lt 2 -or $Arguments[1] -notin @('list','add','remove'))){throw 'Unsupported filter command.'}
 if($Arguments[0] -eq 'filter' -and $Arguments[1] -eq 'remove'){
  $clear=$Arguments.Count -eq 2 -and $AllowGlobalFilterClear
  $named=$Arguments.Count -eq 3 -and ($Arguments[2] -eq 'help' -or $Arguments[2] -match '^d0xd_[a-f0-9]{12}$')
  if(-not $clear -and -not $named){throw 'Filter removal requires a named wrapper filter or an explicitly confirmed global-clear operation.'}
 }
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=Get-PcPktmonExecutable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
 $info.Arguments=(@($Arguments|ForEach-Object {ConvertTo-PcPktmonArgument $_}) -join ' ');$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit($TimeoutSeconds*1000)){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{};throw 'pktmon command timed out. Capture state may be uncertain; inspect pktmon status.'}
  [pscustomobject]@{Arguments=$Arguments;ExitCode=$process.ExitCode;Output=($stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()).Trim()}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Write-PcPktmonResult($Result) {
 Write-Host ($Result.Output -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')
 if($Result.ExitCode -ne 0){Write-Warning ('pktmon exit code: '+$Result.ExitCode)}
}
function Assert-PcPktmonResult($Result) {
 if($Result.ExitCode -ne 0){throw ('pktmon exit '+$Result.ExitCode+': '+$Result.Output)}
}
function Get-PcPktmonCapabilities {
 $start=Invoke-PcPktmon @('start','help');$pcap=Invoke-PcPktmon @('etl2pcap','help');$text=Invoke-PcPktmon @('etl2txt','help');$remove=Invoke-PcPktmon @('filter','remove','help')
 $capture=$start.ExitCode -eq 0
 foreach($token in @('--capture','--comp','--pkt-size','--file-name','--file-size','--log-mode','--type')){if($start.Output.IndexOf($token,[StringComparison]::OrdinalIgnoreCase) -lt 0){$capture=$false}}
 [pscustomobject]@{Capture=$capture;Pcap=($pcap.ExitCode -eq 0 -and $pcap.Output -match '--out');Text=($text.ExitCode -eq 0 -and $text.Output -match '--out');NamedRemove=($remove.ExitCode -eq 0 -and $remove.Output -match '(?i)[<\[]name[>\]]');StartHelp=$start.Output;RemoveHelp=$remove.Output}
}
function Enter-PcPktmonLock {
 $mutex=[Threading.Mutex]::new($false,'Global\d0xd-Pktmon-Wrapper')
 try{try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Another toolkit pktmon operation is active. Use its console to stop the capture.'};return $mutex}catch{$mutex.Dispose();throw}
}
function Exit-PcPktmonLock($Mutex) {if($Mutex){try{$Mutex.ReleaseMutex()}finally{$Mutex.Dispose()}}}
function Test-PcPktmonDirectory([string]$Path) {
 if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.IndexOfAny([char[]]@([char]13,[char]10,[char]0,[char]34)) -ge 0){throw 'Choose a local absolute directory path; UNC paths are not supported.'}
 $full=[IO.Path]::GetFullPath($Path);$node=[IO.DirectoryInfo]::new($full)
 while($node){
  if([IO.File]::Exists($node.FullName)){throw 'Capture directory or ancestor is a file.'}
  if($node.Exists -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Capture directory and ancestors must not be reparse points.'}
  $node=$node.Parent
 }
 $full
}
function New-PcPktmonPlan {
 param([string]$Directory,[ValidateRange(5,600)][int]$Seconds=30,[ValidateSet(0,128,256,512)][int]$PacketSize=128,[ValidateSet('nics','all')][string]$Components='nics',[ValidateSet('all','drop')][string]$PacketType='all',[ValidateRange(16,512)][int]$SizeMB=64)
 $base=Test-PcPktmonDirectory $Directory;$id=[guid]::NewGuid().ToString('N');$folder=Join-Path $base ('Pktmon-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+$id.Substring(0,8));$file=Join-Path $folder ('pktmon_'+$id+'.etl')
 [pscustomobject]@{Directory=$folder;File=$file;Seconds=$Seconds;PacketSize=$PacketSize;Components=$Components;PacketType=$PacketType;SizeMB=$SizeMB;Arguments=@('start','--capture','--comp',$Components,'--type',$PacketType,'--pkt-size',[string]$PacketSize,'--file-name',$file,'--file-size',[string]$SizeMB,'--log-mode','circular')}
}
function Stop-PcOwnedPktmon($Plan) {
 $status=Invoke-PcPktmon @('status')
 # Unique ASCII ETL basename works with localized output and Unicode parent paths.
 $name=[IO.Path]::GetFileName($Plan.File)
 if($status.ExitCode -ne 0 -or -not $name -or $status.Output.IndexOf($name,[StringComparison]::OrdinalIgnoreCase) -lt 0){return [pscustomobject]@{Stopped=$false;Detail='Native status did not confirm this capture filename. Automatic stop skipped; inspect status and use the explicitly confirmed global stop if necessary.'}}
 $stop=Invoke-PcPktmon @('stop');Write-PcPktmonResult $stop
 [pscustomobject]@{Stopped=($stop.ExitCode -eq 0);Detail=$stop.Output}
}
function Wait-PcPktmonCapture([int]$Seconds) {
 $clock=[Diagnostics.Stopwatch]::StartNew();$last=-1
 while($clock.Elapsed.TotalSeconds -lt $Seconds){
  $remaining=[int][math]::Ceiling($Seconds-$clock.Elapsed.TotalSeconds)
  if($remaining -ne $last){Write-Progress -Activity 'Packet capture (local ETL)' -Status ($remaining.ToString()+' seconds remaining | Enter/S/Q/Esc/Backspace: stop') -PercentComplete ([int][math]::Min(100,100*$clock.Elapsed.TotalSeconds/$Seconds));$last=$remaining}
  if(Test-PcMenuKeyboard){if([Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};if($key.Key -in @([ConsoleKey]::Enter,[ConsoleKey]::S,[ConsoleKey]::Q,[ConsoleKey]::Escape,[ConsoleKey]::Backspace)){break}}}
  Start-Sleep -Milliseconds 100
 }
 Write-Progress -Activity 'Packet capture (local ETL)' -Completed
}
function Invoke-PcPktmonCapture($Plan) {
 $mutex=Enter-PcPktmonLock;$attempted=$false;$started=$false;$stop=$null;$errorText='';$startUtc=[datetime]::UtcNow.ToString('o');$filters=$null
 try{
  $filters=Invoke-PcPktmon @('filter','list');Assert-PcPktmonResult $filters
  $null=Test-PcPktmonDirectory $Plan.Directory
  if(Test-Path -LiteralPath $Plan.Directory){throw 'Capture directory already exists; choose a fresh capture.'}
  $null=New-Item -ItemType Directory -Path (Split-Path -Parent $Plan.Directory) -Force -ErrorAction Stop
  $null=New-Item -ItemType Directory -Path $Plan.Directory -ErrorAction Stop
  $attempted=$true;$result=Invoke-PcPktmon $Plan.Arguments;Write-PcPktmonResult $result;Assert-PcPktmonResult $result;$started=$true
  Write-Host ('Capturing to '+$Plan.File) -ForegroundColor Cyan
  Wait-PcPktmonCapture $Plan.Seconds
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message;Write-Warning $errorText}
 finally{
  try{
   try{Write-Progress -Activity 'Packet capture (local ETL)' -Completed}catch{}
   if($attempted){try{$stop=Stop-PcOwnedPktmon $Plan;if(-not $stop.Stopped){Write-Warning $stop.Detail}}catch{Write-Warning ('Automatic stop failed: '+$_.Exception.Message)}}
   if([IO.Directory]::Exists($Plan.Directory)){
    $record=[pscustomobject]@{StartedUtc=$startUtc;FinishedUtc=[datetime]::UtcNow.ToString('o');File=$Plan.File;StartSucceeded=$started;StopConfirmed=($null -ne $stop -and $stop.Stopped);Error=$errorText;Seconds=$Plan.Seconds;PacketSize=$Plan.PacketSize;Components=$Plan.Components;PacketType=$Plan.PacketType;SizeMB=$Plan.SizeMB;GlobalFilters=$filters;Note='Circular ETL may overwrite older packets. Existing filters are OR-ed and remain unchanged. Packet bytes can contain sensitive data. Pktmon is global; concurrent native use can race with filename-based ownership checks. Forced termination can leave capture active. Keep original ETL for drop/component metadata.'}
    try{$record|ConvertTo-Json -Depth 6|Set-Content -LiteralPath (Join-Path $Plan.Directory 'capture.json') -Encoding UTF8}catch{Write-Warning ('Capture metadata could not be saved: '+$_.Exception.Message)}
   }
  }finally{Exit-PcPktmonLock $mutex}
 }
 [pscustomobject]@{File=$Plan.File;Started=$started;Stopped=($null -ne $stop -and $stop.Stopped);Error=$errorText}
}
function New-PcPktmonFilter {
 param([string]$Address='',[string]$Port='',[ValidateSet('Any','TCP','UDP','ICMP','ICMPv6')][string]$Protocol='Any')
 $arguments=@('filter','add',('d0xd_'+[guid]::NewGuid().ToString('N').Substring(0,12)));$addressText=$Address.Trim();$portText=$Port.Trim()
 if($addressText){
  $parts=$addressText.Split('/');$ip=$null
  if($parts.Count -gt 2 -or $parts[0] -match '[%\s]' -or -not [Net.IPAddress]::TryParse($parts[0],[ref]$ip)){throw 'Filter address must be an IPv4/IPv6 literal, optionally with CIDR prefix.'}
  if($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and $parts[0] -notmatch '^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$'){throw 'Use four decimal IPv4 octets without leading zeros.'}
  if(($Protocol -eq 'ICMP' -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) -or ($Protocol -eq 'ICMPv6' -and $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetworkV6)){throw 'ICMP requires IPv4 and ICMPv6 requires IPv6.'}
  if($parts.Count -eq 2){$prefix=0;$max=if($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork){32}else{128};if($parts[1] -notmatch '^\d{1,3}$' -or -not [int]::TryParse($parts[1],[ref]$prefix) -or $prefix -gt $max){throw 'Invalid address prefix.'}}
  $arguments+=@('-i',$addressText)
 }
 if($portText){$number=0;if($portText -notmatch '^\d{1,5}$' -or -not [int]::TryParse($portText,[ref]$number) -or $number -lt 1 -or $number -gt 65535){throw 'Choose a port from 1 to 65535.'};if($Protocol -notin @('TCP','UDP')){throw 'Choose TCP or UDP when specifying a port.'};$arguments+=@('-p',[string]$number)}
 if($Protocol -ne 'Any'){$arguments+=@('-t',$Protocol)}
 if(-not $addressText -and -not $portText -and $Protocol -eq 'Any'){throw 'Specify an address, port/protocol or transport filter; an empty filter is not added.'}
 [pscustomobject]@{Name=$arguments[2];Arguments=$arguments;Address=$addressText;Port=$portText;Protocol=$Protocol}
}
function Add-PcPktmonFilter($Filter,[switch]$Confirmed) {
 if(-not $Confirmed){throw 'Global filter changes require explicit confirmation.'}
 if($Filter.Name -notmatch '^d0xd_[a-f0-9]{12}$' -or $Filter.Arguments[2] -ne $Filter.Name){throw 'Invalid wrapper filter name.'}
 $mutex=Enter-PcPktmonLock
 try{$result=Invoke-PcPktmon $Filter.Arguments;Write-PcPktmonResult $result;Assert-PcPktmonResult $result;return $Filter}finally{Exit-PcPktmonLock $mutex}
}
function Remove-PcPktmonFilter([string]$Name,[switch]$Confirmed) {
 if(-not $Confirmed -or $Name -notmatch '^d0xd_[a-f0-9]{12}$'){throw 'Select and confirm one wrapper filter.'}
 $mutex=Enter-PcPktmonLock
 try{$result=Invoke-PcPktmon @('filter','remove',$Name);Write-PcPktmonResult $result;Assert-PcPktmonResult $result}finally{Exit-PcPktmonLock $mutex}
}
function Clear-PcPktmonFilters {
 param([string]$ExpectedFilters,[switch]$Confirmed)
 if(-not $Confirmed){throw 'Clearing all global filters requires explicit confirmation.'}
 $mutex=Enter-PcPktmonLock
 try{
  $current=Invoke-PcPktmon @('filter','list');Assert-PcPktmonResult $current
  if($current.Output -cne $ExpectedFilters){throw 'Filters changed after preview; review the new list before clearing.'}
  $result=Invoke-PcPktmon @('filter','remove') -AllowGlobalFilterClear;Write-PcPktmonResult $result;Assert-PcPktmonResult $result
 }finally{Exit-PcPktmonLock $mutex}
}
function Convert-PcPktmonCapture {
 param([string]$Path,[ValidateSet('pcapng','drops','text','stats')][string]$Format)
 $full=[IO.Path]::GetFullPath($Path);$null=Test-PcPktmonDirectory ([IO.Path]::GetDirectoryName($full))
 $file=Get-Item -LiteralPath $full -ErrorAction Stop
 if($file.PSIsContainer -or $file.Extension -ne '.etl' -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose an existing, stopped local ETL file (not a link).'}
 $directory=Test-PcPktmonDirectory $file.DirectoryName
 $suffix=[guid]::NewGuid().ToString('N').Substring(0,8);$extension=if($Format -in @('pcapng','drops')){'.pcapng'}else{'.txt'}
 $output=Join-Path $directory ($file.BaseName+'-'+$Format+'-'+$suffix+$extension)
 if(Test-Path -LiteralPath $output){throw 'Output already exists.'}
 $command=if($Format -in @('pcapng','drops')){'etl2pcap'}else{'etl2txt'}
 $arguments=@($command,$file.FullName,'--out',$output);if($Format -eq 'drops'){$arguments+='--drop-only'};if($Format -eq 'stats'){$arguments+='--stats-only'}
 $sourceStream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
 try{$result=Invoke-PcPktmon $arguments -TimeoutSeconds 120;Write-PcPktmonResult $result;Assert-PcPktmonResult $result}finally{$sourceStream.Dispose()}
 if(-not (Test-Path -LiteralPath $output)){throw 'Conversion did not create an output file.'}
 [pscustomobject]@{Path=$output;SHA256=(Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash;Note='Keep the source ETL. PCAPNG loses drop reasons/component traversal and normal export omits drops; use drop-only and text/stats outputs as needed.'}
}
function Start-PcPktmon {
 $allowed=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
 if(-not $allowed.Available){throw $allowed.Reason}
 $null=Get-PcPktmonExecutable
 $capabilities=Get-PcPktmonCapabilities;$state=@{};$filters=New-Object 'Collections.Generic.List[object]';$last=''
 while($true){
  $choice=Read-PcCategoryMenu -Title 'Windows > Network > Packet Monitor (pktmon)' -State $state -Description @('Machine-wide capture and filters; coordinate with other operators. Files stay local.','Capture defaults: 30 seconds, NICs, 128 bytes/packet, 64 MB circular ETL. Even headers can contain payload.') -Items @(
   (New-PcMenuItem '1' 'Status and current filters'),(New-PcMenuItem '2' 'Packet-processing components'),(New-PcMenuItem '3' 'Packet counters'),
   (New-PcMenuItem '4' 'Start bounded capture' 'Change' -DisabledReason $(if(-not $capabilities.Capture){'Modern pktmon capture syntax is unavailable'}else{''})),
   (New-PcMenuItem '5' 'Add named IP / port / transport filter' 'Change'),
   (New-PcMenuItem '6' $(if($capabilities.NamedRemove){'Remove a filter added in this wrapper'}else{'Clear ALL machine-wide filters (native removal scope)'}) 'Change'),
   (New-PcMenuItem '7' 'Convert a stopped ETL (PCAPNG / text / stats)'),
   (New-PcMenuItem '8' 'Stop current machine-wide capture' 'Change'),(New-PcMenuItem '9' 'Native command help')
  )
  if($choice -eq 'B'){if($filters.Count){Write-Host ('Filters left configured: '+(($filters|ForEach-Object Name) -join ', ')) -ForegroundColor Yellow};return}
  try{
   switch($choice){
    '1'{Write-PcPktmonResult (Invoke-PcPktmon @('status'));Write-PcPktmonResult (Invoke-PcPktmon @('filter','list'));if($last){Write-Host ('Last capture: '+$last)}}
    '2'{Write-PcPktmonResult (Invoke-PcPktmon @('list'))}
    '3'{Write-PcPktmonResult (Invoke-PcPktmon @('counters'))}
    '4'{
     $default=Join-Path $env:LOCALAPPDATA 'Random-Toolkits\win\captures';$directory=Read-PcInput ('Local capture parent directory ['+$default+']');if(-not $directory){$directory=$default}
     $seconds=Read-PcInput 'Capture seconds [30], 5-600';if(-not $seconds){$seconds='30'};if($seconds -notmatch '^\d{1,3}$'){throw 'Choose 5-600 seconds.'}
     $size=Read-PcInput 'Bytes per packet [128]: 0 (full), 128, 256 or 512';if(-not $size){$size='128'};if($size -notin @('0','128','256','512')){throw 'Choose 0, 128, 256 or 512.'}
     $component=Read-PcCategoryMenu -Title 'Capture scope' -State @{} -Items @((New-PcMenuItem '1' 'NICs only (recommended)'),(New-PcMenuItem '2' 'All stack components (can contain duplicate observations)'));if($component -eq 'B'){continue}
     $type=Read-PcCategoryMenu -Title 'Packets to capture' -State @{} -Items @((New-PcMenuItem '1' 'All packets matching current filters'),(New-PcMenuItem '2' 'Dropped packets only'));if($type -eq 'B'){continue}
     $plan=New-PcPktmonPlan -Directory $directory -Seconds ([int]$seconds) -PacketSize ([int]$size) -Components $(if($component -eq '2'){'all'}else{'nics'}) -PacketType $(if($type -eq '2'){'drop'}else{'all'})
     Write-PcPktmonResult (Invoke-PcPktmon @('status'));$current=Invoke-PcPktmon @('filter','list');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
     Write-Host ('ETL: '+$plan.File+' | '+$plan.Seconds+' seconds | '+$plan.PacketSize+' bytes/packet | 64 MB circular') -ForegroundColor Cyan
     Write-Host 'Current global filters are OR-ed. With no filters, all traffic in scope is eligible. Packet data can contain credentials and personal information. No data is uploaded.' -ForegroundColor Yellow
     if((Read-Host 'Start this capture? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
     $result=Invoke-PcPktmonCapture $plan;$last=$result.File;Write-Host ('ETL: '+$last+' | Start succeeded: '+$result.Started+' | Stop confirmed: '+$result.Stopped)
    }
    '5'{
     $protocol=Read-PcInput 'Transport [Any]: Any, TCP, UDP, ICMP or ICMPv6';if(-not $protocol){$protocol='Any'}
     $address=Read-PcInput 'IP address or CIDR [optional]';$port=Read-PcInput 'Port [optional; TCP/UDP only]';$filter=New-PcPktmonFilter -Address $address -Port $port -Protocol $protocol
     Write-PcPktmonResult (Invoke-PcPktmon @('status'));Write-PcPktmonResult (Invoke-PcPktmon @('filter','list'))
     Write-Host ('New filter: '+($filter.Arguments -join ' '));Write-Host 'This changes machine-wide filtering, including any active native capture. Existing filters remain; separate filters are OR-ed.' -ForegroundColor Yellow
     if((Read-Host 'Add this global filter? [y/N]') -match '^(?i:y|yes)$'){$filters.Add((Add-PcPktmonFilter $filter -Confirmed))}
    }
    '6'{
     if(-not $capabilities.NamedRemove){
      Write-PcPktmonResult (Invoke-PcPktmon @('status'));$current=Invoke-PcPktmon @('filter','list');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
      Write-Host 'This Windows build only removes ALL pktmon filters. This includes filters added by other tools and changes any active capture. With no filters, all traffic in scope is eligible.' -ForegroundColor Yellow
      if((Read-Host 'Type CLEAR to remove ALL displayed filters, or Enter to return') -ceq 'CLEAR'){Clear-PcPktmonFilters -ExpectedFilters $current.Output -Confirmed;$filters.Clear()}
      break
     }
     if(-not $filters.Count){Write-Host 'No filters added in this wrapper session.';break}
     $items=@(for($i=0;$i -lt $filters.Count;$i++){New-PcMenuItem ([string]($i+1)) ($filters[$i].Name+' '+$filters[$i].Address+' '+$filters[$i].Port+' '+$filters[$i].Protocol)})
     $selected=Read-PcCategoryMenu -Title 'Remove one wrapper filter' -State @{} -Items $items;if($selected -eq 'B'){continue};$filter=$filters[[int]$selected-1]
     Write-Host ('Remove only '+$filter.Name+'; this affects global filtering, including active captures.') -ForegroundColor Yellow
     if((Read-Host 'Remove this filter? [y/N]') -match '^(?i:y|yes)$'){Remove-PcPktmonFilter $filter.Name -Confirmed;$null=$filters.Remove($filter)}
    }
    '7'{
     $file=Read-PcInput ('Stopped ETL path'+$(if($last){' ['+$last+']'}else{''}));if(-not $file){$file=$last};if(-not $file){continue}
     $format=Read-PcCategoryMenu -Title 'Convert stopped ETL' -State @{} -Items @((New-PcMenuItem '1' 'PCAPNG (normal packet export, omits drops)'),(New-PcMenuItem '2' 'PCAPNG (dropped packets only)'),(New-PcMenuItem '3' 'Text with packet/drop details'),(New-PcMenuItem '4' 'Text statistics only'));if($format -eq 'B'){continue}
     $kind=@{'1'='pcapng';'2'='drops';'3'='text';'4'='stats'}[$format]
     if($kind -in @('pcapng','drops') -and -not $capabilities.Pcap){throw 'etl2pcap conversion is unavailable on this Windows build.'}
     if($kind -in @('text','stats') -and -not $capabilities.Text){throw 'etl2txt conversion is unavailable on this Windows build.'}
     Write-Host 'Source must be stopped/finalized. PCAPNG loses drop-reason/component metadata; retain ETL.' -ForegroundColor Yellow
     Convert-PcPktmonCapture $file $kind|Format-List|Out-Host
    }
    '8'{
     $current=Invoke-PcPktmon @('status');Write-PcPktmonResult $current;Assert-PcPktmonResult $current
     Write-Host 'This stops machine-wide pktmon collection, including sessions started outside the toolkit.' -ForegroundColor Yellow
     if((Read-Host 'Stop the current global capture? [y/N]') -match '^(?i:y|yes)$'){$mutex=Enter-PcPktmonLock;try{Write-PcPktmonResult (Invoke-PcPktmon @('stop'))}finally{Exit-PcPktmonLock $mutex}}
    }
    '9'{Write-PcPktmonResult (Invoke-PcPktmon @('help'));Write-Host $capabilities.StartHelp;Write-Host $capabilities.RemoveHelp}
   }
   Wait-PcMenuReturn
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
# END PKTMON

# BEGIN RPC DIAGNOSTICS
# Read-only endpoint mapper queries. No downloads, service changes or firewall changes.
function Test-PcRpcTarget([string]$Target) {
 if([string]::IsNullOrWhiteSpace($Target) -or $Target.Length -gt 253 -or $Target -match '[\s/\\]' -or $Target.StartsWith('-') -or [Uri]::CheckHostName($Target) -eq [UriHostNameType]::Unknown){throw 'Enter a hostname or IP address, without a URL, port or arguments.'}
}
function Initialize-PcRpcNative {
 if('D0xd.RpcInspector' -as [type]){return}
 Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
namespace D0xd {
 public class RpcEndpoint { public string InterfaceId; public string Version; public string Protocol; public string Address; public string Endpoint; public string Annotation; public string Binding; }
 public class RpcResult { public RpcEndpoint[] Endpoints; public int Status; public bool Complete; public string Limit; }
 public static class RpcInspector {
  [StructLayout(LayoutKind.Sequential)] struct IfId { public Guid Uuid; public ushort Major; public ushort Minor; }
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringBindingComposeW(string obj, string proto, string address, string endpoint, string options, out IntPtr text);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcBindingFromStringBindingW(string text, out IntPtr binding);
  [DllImport("rpcrt4.dll")] static extern int RpcBindingSetOption(IntPtr binding, uint option, UIntPtr value);
  [DllImport("rpcrt4.dll")] static extern int RpcMgmtEpEltInqBegin(IntPtr binding, uint type, IntPtr iface, uint version, IntPtr obj, out IntPtr context);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcMgmtEpEltInqNextW(IntPtr context, out IfId iface, out IntPtr binding, out Guid obj, out IntPtr annotation);
  [DllImport("rpcrt4.dll")] static extern int RpcMgmtEpEltInqDone(ref IntPtr context);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcBindingToStringBindingW(IntPtr binding, out IntPtr text);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringBindingParseW(string binding, out IntPtr obj, out IntPtr proto, out IntPtr address, out IntPtr endpoint, out IntPtr options);
  [DllImport("rpcrt4.dll")] static extern int RpcBindingFree(ref IntPtr binding);
  [DllImport("rpcrt4.dll", CharSet=CharSet.Unicode)] static extern int RpcStringFreeW(ref IntPtr text);
  static string Text(IntPtr ptr) { return ptr==IntPtr.Zero ? "" : Marshal.PtrToStringUni(ptr); }
  static void FreeText(ref IntPtr ptr) { if(ptr!=IntPtr.Zero) RpcStringFreeW(ref ptr); }
  public static RpcResult Query(string address) {
   IntPtr text=IntPtr.Zero, binding=IntPtr.Zero, context=IntPtr.Zero;
   var rows=new List<RpcEndpoint>(); var result=new RpcResult(); int status=0;
   try {
    status=RpcStringBindingComposeW(null,"ncacn_ip_tcp",address,"135",null,out text);
    if(status==0) status=RpcBindingFromStringBindingW(Text(text),out binding);
    // RPC_C_OPT_CALL_TIMEOUT: milliseconds per RPC call. Also bound total enumeration time/rows.
    if(status==0) status=RpcBindingSetOption(binding,12,new UIntPtr(3000));
    if(status==0) status=RpcMgmtEpEltInqBegin(binding,0,IntPtr.Zero,1,IntPtr.Zero,out context);
    if(status!=0) { result.Status=status; return result; }
    var timer=Stopwatch.StartNew();
    while(rows.Count<256 && timer.ElapsedMilliseconds<15000) {
     IfId iface; Guid obj; IntPtr entry=IntPtr.Zero, annotation=IntPtr.Zero, raw=IntPtr.Zero;
     IntPtr o=IntPtr.Zero,p=IntPtr.Zero,a=IntPtr.Zero,e=IntPtr.Zero,opt=IntPtr.Zero;
     try {
      status=RpcMgmtEpEltInqNextW(context,out iface,out entry,out obj,out annotation);
      if(status!=0) break;
      status=RpcBindingToStringBindingW(entry,out raw); if(status!=0) break;
      status=RpcStringBindingParseW(Text(raw),out o,out p,out a,out e,out opt); if(status!=0) break;
      rows.Add(new RpcEndpoint { InterfaceId=iface.Uuid.ToString(), Version=iface.Major+"."+iface.Minor,
       Protocol=Text(p),Address=Text(a),Endpoint=Text(e),Annotation=Text(annotation),Binding=Text(raw) });
     } finally {
      FreeText(ref annotation); FreeText(ref raw); FreeText(ref o); FreeText(ref p); FreeText(ref a); FreeText(ref e); FreeText(ref opt);
      if(entry!=IntPtr.Zero) RpcBindingFree(ref entry);
     }
    }
    result.Status=status;
    result.Complete=status==1772; // RPC_X_NO_MORE_ENTRIES
    result.Limit=result.Complete ? "" : (rows.Count>=256 ? "256 endpoint limit" : (timer.ElapsedMilliseconds>=15000 ? "15 second enumeration budget" : "RPC error"));
    return result;
   } finally {
    result.Endpoints=rows.ToArray();
    if(context!=IntPtr.Zero) RpcMgmtEpEltInqDone(ref context);
    if(binding!=IntPtr.Zero) RpcBindingFree(ref binding);
    FreeText(ref text);
   }
  }
 }
}
'@
}
function Resolve-PcRpcTarget([string]$Target) {
 Test-PcRpcTarget $Target
 $ip=$null;if([Net.IPAddress]::TryParse($Target,[ref]$ip)){return ,@($ip.IPAddressToString)}
 $pending=[Net.Dns]::BeginGetHostAddresses($Target,$null,$null)
 try{if(-not $pending.AsyncWaitHandle.WaitOne(3000)){throw 'DNS resolution timed out after 3 seconds.'};$addresses=@([Net.Dns]::EndGetHostAddresses($pending)|ForEach-Object {$_.IPAddressToString});if(-not $addresses.Count){throw 'DNS returned no addresses.'};return ,$addresses}finally{$pending.AsyncWaitHandle.Close()}
}
function Test-PcRpcTcp([string]$Address,[ValidateRange(1,65535)][int]$Port) {
 $ip=$null;if(-not [Net.IPAddress]::TryParse($Address,[ref]$ip)){throw 'TCP probe requires a resolved IP address.'}
 $client=[Net.Sockets.TcpClient]::new($ip.AddressFamily);$pending=$null
 try{$pending=$client.BeginConnect($ip,$Port,$null,$null);if(-not $pending.AsyncWaitHandle.WaitOne(2000)){return [pscustomobject]@{Address=$Address;Port=$Port;Status='Timeout';Detail='No TCP handshake within 2 seconds.'}};$client.EndConnect($pending);[pscustomobject]@{Address=$Address;Port=$Port;Status='Reachable';Detail='TCP handshake only; RPC bind, authentication and service operations are not tested.'}}
 catch{[pscustomobject]@{Address=$Address;Port=$Port;Status='Failed';Detail=$_.Exception.GetBaseException().Message}}
 finally{if($pending){$pending.AsyncWaitHandle.Close()};$client.Dispose()}
}
function Get-PcRpcEndpoints([string]$Address) {Initialize-PcRpcNative;[D0xd.RpcInspector]::Query($Address)}
function Get-PcRpcDiagnosis([string]$Target) {
 Test-PcRpcTarget $Target
 try{$addresses=Resolve-PcRpcTarget $Target}catch{return [pscustomobject]@{Target=$Target;Status='DNS failed';Detail=$_.Exception.Message;Addresses=@();Address='';Mapper=$null;Enumeration=$null}}
 # Probe one explicit address; do not imply all DNS addresses have been tested.
 $address=[string]$addresses[0];$mapper=Test-PcRpcTcp $address 135;$enumeration=$null;$status='Mapper TCP '+$mapper.Status;$detail=$mapper.Detail
 if($mapper.Status -eq 'Reachable'){
  try{$enumeration=Get-PcRpcEndpoints $address;$status=if($enumeration.Complete){'Enumeration complete'}else{'Enumeration incomplete'};$detail='RPC status '+$enumeration.Status+' | '+$enumeration.Limit
   if($enumeration.Status -eq 5){$detail+=' | Access denied to endpoint enumeration; TCP connectivity alone does not grant RPC permissions.'}
  }catch{$status='Enumeration unavailable';$detail=$_.Exception.GetBaseException().Message}
 }
 [pscustomobject]@{Target=$Target;Status=$status;Detail=$detail;Addresses=@($addresses);Address=$address;Mapper=$mapper;Enumeration=$enumeration}
}
function Get-PcRpcEndpointPort($Endpoint) {
 $port=0
 if($Endpoint.Protocol -ne 'ncacn_ip_tcp' -or [string]$Endpoint.Endpoint -notmatch '^\d{1,5}$' -or -not [int]::TryParse([string]$Endpoint.Endpoint,[ref]$port) -or $port -lt 1 -or $port -gt 65535){return $null}
 $port
}
function Start-PcRpcDiagnostics {
 $target=Read-PcInput 'RPC server hostname or IP [localhost]';if(-not $target){$target='localhost'}
 $report=Get-PcRpcDiagnosis $target;$state=@{}
 while($true){
  $rows=@();if($report.Enumeration){$number=0;$rows=@(foreach($endpoint in $report.Enumeration.Endpoints){$number++;[pscustomobject]@{Id=[string]$number;Label=($endpoint.Protocol+' | '+$endpoint.Endpoint+' | '+$endpoint.InterfaceId);Detail=($endpoint.Annotation -replace '[\x00-\x1f\x7f]',' ');Record=$endpoint}})}
  $choice=Show-PcMenu -Title 'RPC endpoint and connectivity diagnostics' -Items $rows -State $state -Filterable -Commands @{R='Refresh';D='Diagnosis'} -HeaderLines @(
   ($report.Status+' | '+$report.Detail),('Requested: '+$target+' | Tested address: '+$report.Address),
   ('DNS addresses: '+($report.Addresses -join ', ')),
   'Select an endpoint to inspect and optionally probe its TCP port. R: refresh | D: diagnosis.',
   '256 endpoint / 15s enumeration budget; each RPC call up to 3s. Local/named-pipe endpoints are displayed only.',
   'Port 135 reachability does not prove service reachability; enumeration does not test an application RPC operation.')
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Command'){if($choice.Command -eq 'R'){$report=Get-PcRpcDiagnosis $target}else{$report|ConvertTo-Json -Depth 8|Out-Host;Wait-PcMenuReturn};continue}
  if($choice.Action -eq 'Select'){
   $endpoint=$choice.Item.Record;$endpoint|ConvertTo-Json -Depth 4|Out-Host;$port=Get-PcRpcEndpointPort $endpoint
   if($null -ne $port -and (Read-Host ('TCP probe '+$report.Address+':'+$port+'? [y/N]')) -match '^(?i:y|yes)$'){
    # Ignore any address advertised in the binding: probe only the originally resolved target.
    Test-PcRpcTcp $report.Address $port|Format-List|Out-Host
   }
   Wait-PcMenuReturn
  }
 }
}
# END RPC DIAGNOSTICS

function Get-NetworkChecks {
    # Add entries here. Requirements are evaluated before displaying AND running a check.
    @(
        [pscustomobject]@{Key='rpc';Id='rpc';Name='RPC endpoint and connectivity diagnostics';MinPS='5.0';Commands=@();Admin=$false;Action={param($t,$p) Start-PcRpcDiagnostics}}
        [pscustomobject]@{Key='pktmon';Id='pktmon';Name='Packet Monitor (pktmon capture and exports)';MinPS='5.0';Commands=@();Admin=$true;Action={param($t,$p) Start-PcPktmon}}
        [pscustomobject]@{Key='connections';Id='connections';Name='Network connections (TCP/UDP, PID and process)';MinPS='5.0';Commands=@('Get-NetTCPConnection','Get-CimInstance');Admin=$false;Action={param($t,$p) Start-PcNetworkConnections}}
        [pscustomobject]@{Key='smb-connections';Id='smb-connections';Name='SMB diagnostics (connections, mappings, files and ACLs)';MinPS='5.0';Commands=@();Admin=$false;Action={param($t,$p) Start-PcSmbMenu}}
        [pscustomobject]@{Key='discovery';Id='discovery';Name='Discover network devices / TCP ports';MinPS='5.0';Commands=@();Admin=$false;Action={param($t,$p) Start-NetworkDiscovery}}
        [pscustomobject]@{Key='printer-diagnosis';Id='printer-diagnosis';Name='Diagnose selected printer (errors and evidence)';MinPS='5.0';Commands=@('Get-CimInstance');Admin=$false;Action={param($t,$p) Start-PcPrinterDiagnosis}}
        [pscustomobject]@{Key='printers';Id='printers';Name='Installed printers and status';MinPS='5.0';Commands=@('Get-CimInstance');Admin=$false;Action={param($t,$p) Get-PcPrinters}}
        [pscustomobject]@{Key='print-jobs';Id='print-jobs';Name='Print queues and jobs';MinPS='5.0';Commands=@('Get-Printer','Get-PrintJob');Admin=$false;Action={param($t,$p) Get-PcPrintJobs}}
        [pscustomobject]@{Key='print-ports';Id='print-ports';Name='Printer ports and drivers';MinPS='5.0';Commands=@('Get-PrinterPort','Get-PrinterDriver');Admin=$false;Action={param($t,$p) Get-PrinterPort -ErrorAction Stop | Select-Object Name,Description,PrinterHostAddress,PortNumber; Get-PrinterDriver -ErrorAction Stop | Select-Object Name,Manufacturer,PrinterEnvironment,MajorVersion}}
        [pscustomobject]@{Key='spooler';Id='spooler';Name='Print Spooler service';MinPS='5.0';Commands=@('Get-Service');Admin=$false;Action={param($t,$p) Get-Service Spooler -ErrorAction Stop | Select-Object Name,Status,StartType}}
        [pscustomobject]@{Key='print-events';Id='print-events';Name='Printing event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;Action={param($t,$p) Start-PcEventBrowser 'Microsoft-Windows-PrintService/Admin'}}
        [pscustomobject]@{Key='gp-user';Id='gp-user';Name='Applied user policy (current account)';MinPS='5.0';Commands=@('gpresult.exe');Admin=$false;Action={param($t,$p) Invoke-AdNative 'gpresult.exe' @('/scope','user','/r')}}
        [pscustomobject]@{Key='gp-computer';Id='gp-computer';Name='Applied computer policy';MinPS='5.0';Commands=@('gpresult.exe');Admin=$true;Action={param($t,$p) Invoke-AdNative 'gpresult.exe' @('/scope','computer','/r')}}
        [pscustomobject]@{Key='gp-events';Id='gp-events';Name='Group Policy event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;Action={param($t,$p) Start-PcEventBrowser 'Microsoft-Windows-GroupPolicy/Operational'}}
        [pscustomobject]@{Key='event-logs';Id='event-logs';Name='List available logs (name filter)';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;Action={param($t,$p) Get-PcEventLogs}}
        [pscustomobject]@{Key='event-browser';Id='event-browser';Name='Browse/filter events and full messages';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;Action={param($t,$p) Start-PcEventBrowser}}
        [pscustomobject]@{Key='power';Id='power';Name='Laptop / battery / active power plan';MinPS='5.0';Commands=@('Get-CimInstance','powercfg.exe');Admin=$false;Action={param($t,$p) Get-PcPowerOverview}}
        [pscustomobject]@{Key='nic-power';Id='nic-power';Name='NIC sleep and power-saving settings';MinPS='5.0';Commands=@('Get-NetAdapter','Get-NetAdapterPowerManagement');Admin=$false;Action={param($t,$p) Get-PcNicPower}}
        [pscustomobject]@{Key='sleep';Id='sleep';Name='Sleep states and AC/battery timeouts';MinPS='5.0';Commands=@('powercfg.exe');Admin=$false;Action={param($t,$p) Invoke-AdNative 'powercfg.exe' @('/a'); Invoke-AdNative 'powercfg.exe' @('/query','SCHEME_CURRENT','SUB_SLEEP'); Invoke-AdNative 'powercfg.exe' @('/query','SCHEME_CURRENT','SUB_VIDEO')}}
        [pscustomobject]@{Key='wake';Id='wake';Name='Sleep blockers and last wake reason';MinPS='5.0';Commands=@('powercfg.exe');Admin=$true;Action={param($t,$p) Invoke-AdNative 'powercfg.exe' @('/requests'); Invoke-AdNative 'powercfg.exe' @('/lastwake')}}
        [pscustomobject]@{Key='quality';Id='quality';Name='Uptime, disk headroom and reboot indicators';MinPS='5.0';Commands=@('Get-CimInstance');Admin=$false;Action={param($t,$p) Get-PcQualityChecks}}
        [pscustomobject]@{Key='disk';Id='disk';Name='Compatibility disk scanner 0.4.6 (verified download)';MinPS='5.0';Commands=@();Admin=$false;Action={param($t,$p) Start-PcDiskExplorer}}
        [pscustomobject]@{Key='shadow-recovery';Id='shadow-recovery';Name='Shadow copies / file recovery';MinPS='5.1';Commands=@('Get-CimInstance','Add-Type');Admin=$true;Action={param($t,$p) Start-PcShadowRecovery}}
        [pscustomobject]@{Key='disk-helper';Id='disk-helper';Name='Disk Usage 1.3.1 (automatic MFT/native)';MinPS='5.1';Commands=@('Expand-Archive','Get-FileHash');Admin=$false;Action={param($t,$p) Start-PcDiskHelper}}
        [pscustomobject]@{Key='1'; Id='overview'; Name='Adapter / IP / DNS overview'; MinPS='5.0'; Commands=@(); Admin=$false; Action={param($t,$p) Get-NetworkOverview}}
        [pscustomobject]@{Key='2'; Id='connectivity'; Name='Gateway + target ping / TCP 443'; MinPS='5.0'; Commands=@(); Admin=$false; Action={param($t,$p) Test-NetworkConnectivity $t}}
        [pscustomobject]@{Key='3'; Id='dns'; Name='DNS lookup (system resolver fallback)'; MinPS='5.0'; Commands=@(); Admin=$false; Action={param($t,$p) Get-NetworkDns $t}}
        [pscustomobject]@{Key='4'; Id='tcp'; Name='TCP port check'; MinPS='5.0'; Commands=@(); Admin=$false; Action={param($t,$p) Test-NetworkTcp $t $p}}
        [pscustomobject]@{Key='5'; Id='routes'; Name='IPv4 / IPv6 routing table'; MinPS='5.0'; Commands=@('route.exe'); Admin=$false; Action={param($t,$p) Get-NetworkRoutes}}
        [pscustomobject]@{Key='6'; Id='proxy'; Name='WinHTTP and current-user proxy'; MinPS='5.0'; Commands=@('netsh.exe'); Admin=$false; Action={param($t,$p) Get-NetworkProxy}}
        [pscustomobject]@{Key='7'; Id='firewall'; Name='Firewall profile status'; MinPS='5.0'; Commands=@('Get-NetFirewallProfile'); Admin=$false; Action={param($t,$p) Get-NetworkFirewall}}
        [pscustomobject]@{Key='8'; Id='quick'; Name='Quick check: overview, connectivity, DNS'; MinPS='5.0'; Commands=@(); Admin=$false; Action={param($t,$p)
            foreach ($id in @('overview','connectivity','dns')) {
                try { Invoke-NetworkCheck $id $t $p } catch { [pscustomobject]@{Test=$id; Status='WARN'; Detail=$_.Exception.Message} }
            }
        }}
    )
}

function Get-NetworkAvailability {
    param($Entry, [version]$Version = $PSVersionTable.PSVersion)
    $reasons = @()
    if ($Version -lt [version]$Entry.MinPS) { $reasons += "Requires PowerShell $($Entry.MinPS)+" }
    if ($Entry.Id -eq 'disk-helper') { $runtimeReason=Get-PcDiskHelperRuntimeReason; if ($runtimeReason) { $reasons += $runtimeReason } }
    foreach ($command in $Entry.Commands) {
        if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { $reasons += "Missing $command" }
    }
    if ($Entry.Admin) {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { $reasons += 'Requires administrator' }
    }
    [pscustomobject]@{Available=($reasons.Count -eq 0); Reason=($reasons -join '; ')}
}

function Invoke-NetworkCheck {
    param([string]$Id, [string]$ComputerName = 'example.com', [int]$RemotePort = 443)
    $entry = Get-NetworkChecks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if (-not $entry) { throw "Unknown check: $Id" }
    $availability = Get-NetworkAvailability $entry
    if (-not $availability.Available) { throw $availability.Reason }
    & $entry.Action $ComputerName $RemotePort
}

function Get-NetworkCategories {
    @(
        [pscustomobject]@{Key='1'; Id='overview'; Name='Overview and quick diagnosis'; Checks=@('overview','quick'); AdChecks=@(); Repairs=@()}
        [pscustomobject]@{Key='2'; Id='connectivity'; Name='Connectivity and adapters'; Checks=@('connectivity','tcp','overview','discovery','connections','smb-connections','pktmon','rpc'); AdChecks=@(); Repairs=@('renew-dhcp')}
        [pscustomobject]@{Key='3'; Id='dns'; Name='DNS'; Checks=@('dns'); AdChecks=@(); Repairs=@('flush-dns')}
        [pscustomobject]@{Key='4'; Id='ad'; Name='Active Directory and time'; Checks=@(); AdChecks=@('ad-context','ad-discovery','ad-dns','ad-secure','ad-time','ad-shares','ad-identity','ad-ports','ad-rootdse','ad-fsmo','ad-replication','ad-dcdiag','ad-events','ad-site-subnet','ad-user','ad-computer','ad-spn','ad-spn-duplicates','ad-dns-quality','ad-replication-health'); Repairs=@('repair-trust','resync-time')}
        [pscustomobject]@{Key='5'; Id='routing'; Name='Routing and proxy'; Checks=@('routes','proxy'); AdChecks=@(); Repairs=@()}
        [pscustomobject]@{Key='6'; Id='firewall'; Name='Firewall'; Checks=@('firewall'); AdChecks=@(); Repairs=@()}
        [pscustomobject]@{Key='7'; Id='power'; Name='Power and device health'; Checks=@('power','nic-power','sleep','wake','quality'); AdChecks=@(); Repairs=@('set-power-plan','nic-awake')}
        [pscustomobject]@{Key='8'; Id='storage'; Name='Storage and file recovery'; Checks=@('disk-helper','disk','shadow-recovery'); AdChecks=@(); Repairs=@()}
        [pscustomobject]@{Key='9';Id='printing';Name='Printing';Checks=@('printer-diagnosis','printers','print-jobs','print-ports','spooler','print-events');AdChecks=@();Repairs=@('restart-spooler')}
        [pscustomobject]@{Key='10';Id='policy';Name='Group Policy';Checks=@('gp-user','gp-computer','gp-events');AdChecks=@('ad-context');Repairs=@('gp-refresh-user','gp-refresh-computer')}
        [pscustomobject]@{Key='11';Id='events';Name='Event Logs';Checks=@('event-logs','event-browser');AdChecks=@();Repairs=@()}
    )
}

function Get-NetworkMenuItems {
    param($Category)
    $number = 1
    foreach ($kind in @('Check','AD','Repair')) {
        $ids = @()
        $registry = @()
        switch ($kind) {
            'Check' { $ids=$Category.Checks; $registry=@(Get-NetworkChecks) }
            'AD' { $ids=$Category.AdChecks; $registry=@(Get-AdChecks) }
            'Repair' { $ids=$Category.Repairs; $registry=@(Get-NetworkRepairs) }
        }
        foreach ($id in $ids) {
            $entry = $registry | Where-Object { $_.Id -eq $id } | Select-Object -First 1
            if (-not $entry) { throw "Menu references unknown action: $id" }
            [pscustomobject]@{Key=[string]$number; Kind=$kind; Entry=$entry}
            $number++
        }
    }
}

function Invoke-InteractiveCheck {
    param($Item)
    $entry = $Item.Entry
    if ($Item.Kind -eq 'Repair') { Invoke-InteractiveRepair $entry; return }
    if ($Item.Kind -eq 'AD') {
        $dcName = $null
        $inputValue = $null
        if ($entry.Id -in @('ad-secure','ad-time','ad-shares','ad-ports','ad-rootdse','ad-replication','ad-dcdiag','ad-events')) {
            $answer = Read-PcInput 'DC hostname [automatic discovery]'
            if ($answer) { $dcName = $answer.Trim() }
            if ($dcName) { $null = Get-AdController $dcName }
        }
        if($entry.Id -eq 'ad-user'){$inputValue=Read-PcInput 'User identity';Test-AdObjectIdentity $inputValue;$inputValue=$inputValue.Trim()}
        if($entry.Id -eq 'ad-computer'){$inputValue=Read-PcInput 'Computer identity';Test-AdObjectIdentity $inputValue;$inputValue=$inputValue.Trim()}
        if($entry.Id -eq 'ad-spn'){$inputValue=Read-PcInput 'Exact SPN [for example HTTP/server.example.com]';Test-AdSpnValue $inputValue;$inputValue=$inputValue.Trim()}
        if($entry.Id -eq 'ad-spn-duplicates'){
            $confirmation=Read-Host 'Scan the current forest for duplicate SPNs? This can take time. [y/N]'
            if($confirmation -notmatch '^(?i:y|yes)$'){[pscustomobject]@{Test='Duplicate SPN scan';Status='CANCELLED';Detail='Scan not started.'};return}
        }
        Invoke-AdCheck $entry.Id $dcName $inputValue
        return
    }
    $probeTarget = 'example.com'
    $probePort = 443
    if ($entry.Id -in @('connectivity','dns','tcp','quick')) {
        $answer = Read-PcInput 'Target hostname or IP [example.com]'
        if (-not [string]::IsNullOrWhiteSpace($answer)) { $probeTarget = $answer.Trim() }
        Test-NetworkTarget $probeTarget
    }
    if ($entry.Id -eq 'tcp') {
        $answer = Read-PcInput 'TCP port [443]'
        if (-not [string]::IsNullOrWhiteSpace($answer)) {
            if (-not [int]::TryParse($answer, [ref]$probePort) -or $probePort -lt 1 -or $probePort -gt 65535) { throw 'Port must be between 1 and 65535.' }
        }
    }
    Invoke-NetworkCheck $entry.Id $probeTarget $probePort
}

function Get-NetworkItemAvailability {
    param($Item,$Context)
    if ($Item.Kind -eq 'Check') { Get-NetworkAvailability $Item.Entry }
    else { Get-AdAvailability $Item.Entry $Context }
}

function Start-NetworkCategory {
    param([string]$Id)
    $category=Get-NetworkCategories | Where-Object Id -EQ $Id | Select-Object -First 1
    if(-not $category){throw "Unknown category: $Id"}
    $state=@{}
    while($true){
        $context=Get-AdContext;$items=@(Get-NetworkMenuItems $category)
        $menu=@(foreach($item in $items){
            $availability=Get-NetworkItemAvailability $item $context
            $reason=if(-not $availability.Available){$availability.Reason}else{''}
            $kind=if($item.Kind -eq 'Repair'){'Change'}else{'Check'}
            $detail="PowerShell $($item.Entry.MinPS)+"
            if($item.Entry.Admin){$detail+=' | Administrator'}
            if($kind -eq 'Change'){$detail+=' | Requires confirmation'}
            New-PcMenuItem $item.Key $item.Entry.Name $kind $detail $reason
        })
        $description=if($Id -eq 'ad'){"$($context.Computer) | $($context.Role) | $($context.Domain)"}else{'Changes require confirmation.'}
        $answer=Read-PcCategoryMenu ("Windows > "+$category.Name) $menu $state $description
        if($answer -eq 'B'){return}
        $item=$items | Where-Object Key -EQ $answer | Select-Object -First 1
        Clear-PcMenuScreen
        try{
            $availability=Get-NetworkItemAvailability $item (Get-AdContext)
            if(-not $availability.Available){throw $availability.Reason}
            Invoke-InteractiveCheck $item | Format-List | Out-Host
        }catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw};continue}catch{Write-Warning $_.Exception.Message}
        if($item.Entry.Id -in @('disk','disk-helper','shadow-recovery','event-browser','discovery','connections','smb-connections','printer-diagnosis','pktmon')){continue}
        $null=Read-Host 'Press Enter to return'
    }
}

function Start-NetworkMenu {
    $state=@{}
    while($true){
        $categories=@(Get-NetworkCategories | Where-Object {$_.Id -in @('overview','connectivity','dns','ad','routing','firewall')})
        $menu=@($categories | ForEach-Object {New-PcMenuItem $_.Key $_.Name})
        $menu+=New-PcMenuItem 'A' 'Active Directory shortcut'
        $answer=Read-PcCategoryMenu 'Windows > Network' $menu $state
        if($answer -eq 'B'){return}
        if($answer -eq 'A'){Start-AdMenu;continue}
        $category=$categories | Where-Object Key -EQ $answer | Select-Object -First 1
        Start-NetworkCategory $category.Id
    }
}

# BEGIN TOOLKIT CLEANUP
function Get-ToolkitCleanupRoots {
    [pscustomobject]@{Temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\');Data=[IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Random-Toolkits')).TrimEnd('\')}
}
function Assert-ToolkitCleanupPath([string]$Path,[string]$Root) {
    $full=[IO.Path]::GetFullPath($Path).TrimEnd('\');$boundary=[IO.Path]::GetFullPath($Root).TrimEnd('\')
    if(-not $full.StartsWith($boundary+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Path is outside the cleanup boundary.'}
    $cursor=$full
    while($cursor){
        if(Test-Path -LiteralPath $cursor){$entry=Get-Item -LiteralPath $cursor -Force -ErrorAction Stop;if($entry.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Links/reparse points are excluded.'}}
        $cursor=[IO.Path]::GetDirectoryName($cursor)
    }
}
function Get-ToolkitCleanupTree([string]$Path,[string]$Root) {
    Assert-ToolkitCleanupPath $Path $Root
    $pending=New-Object 'Collections.Generic.Stack[string]';$pending.Push($Path)
    $entries=New-Object 'Collections.Generic.List[object]'
    while($pending.Count){
        $item=Get-Item -LiteralPath $pending.Pop() -Force -ErrorAction Stop
        if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Contains a link/reparse point; skipped without following it.'}
        if($item.LastWriteTimeUtc -gt [datetime]::UtcNow.AddMinutes(-10)){throw 'Recently modified (within 10 minutes); may still be in use.'}
        $entries.Add([pscustomobject]@{Path=$item.FullName;Directory=$item.PSIsContainer;Bytes=$(if($item.PSIsContainer){0L}else{$item.Length});Stamp=$item.LastWriteTimeUtc.Ticks})
        if($item.PSIsContainer){foreach($child in (Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction Stop)){$pending.Push($child.FullName)}}
    }
    return $entries.ToArray()
}
function Get-ToolkitCleanupCandidates {
    param([ValidateSet('Temp','Cache','Both')][string]$Scope='Temp')
    $roots=Get-ToolkitCleanupRoots;$targets=New-Object 'Collections.Generic.List[object]'
    if($Scope -ne 'Cache'){
        foreach($item in (Get-ChildItem -LiteralPath $roots.Temp -Force -ErrorAction Stop)){
            $kind=''
            if($item.Name -match '^toolkit-disk-[a-f0-9]{32}\.ps1$'){$kind='Temporary script'}
            elseif($item.Name -match '^toolkit-helper-[a-f0-9]{32}$'){$kind='Helper package / fixture'}
            elseif($item.Name -match '^(?:toolkit-(?:helper-compare|disk-test|long-test|disk-benchmark|allocation|mft-live|wof)|helper-navigation|helper keyboard |oui-test|cleanup-safety-test)[-]?[a-f0-9]{32}$'){$kind='Test fixture'}
            elseif($item.Name -match '^toolkit-(?:helper|launcher)-[a-z0-9-]+\.json$'){$kind='Diagnostic report (may contain local paths)'}
            elseif($item.Name -match '^discovery-test-[a-f0-9]{32}\.csv$'){$kind='Discovery test export'}
            if($kind){$targets.Add([pscustomobject]@{Path=$item.FullName;Root=$roots.Temp;Kind=$kind})}
        }
    }
    if($Scope -ne 'Temp'){
        $oui=Join-Path $roots.Data 'oui'
        if(Test-Path -LiteralPath $oui){$targets.Add([pscustomobject]@{Path=$oui;Root=$roots.Data;Kind='Public IEEE cache'})}
        $ripgrep=Join-Path $roots.Data 'win/cache/ripgrep'
        if(Test-Path -LiteralPath $ripgrep){$targets.Add([pscustomobject]@{Path=$ripgrep;Root=$roots.Data;Kind='Portable ripgrep cache'})}
        $handle=Join-Path $roots.Data 'win/cache/handle'
        if(Test-Path -LiteralPath $handle){$targets.Add([pscustomobject]@{Path=$handle;Root=$roots.Data;Kind='Portable Handle cache'})}
        $m365=Join-Path $roots.Data 'm365'
        if(Test-Path -LiteralPath $m365){
            Assert-ToolkitCleanupPath $m365 $roots.Data
            foreach($version in (Get-ChildItem -LiteralPath $m365 -Directory -Force -ErrorAction Stop)){
                if($version.Name -notmatch '^\d+\.\d+\.\d+$' -or ($version.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                foreach($file in (Get-ChildItem -LiteralPath $version.FullName -File -Force -ErrorAction Stop)){
                    if($file.Name -eq 'M365-Toolkit.ps1' -or $file.Name -match '^\.download-[a-f0-9]{32}\.ps1$'){$targets.Add([pscustomobject]@{Path=$file.FullName;Root=$roots.Data;Kind='Cached M365 script'})}
                }
            }
        }
    }
    $helperRunning=@(Get-Process DiskHelper -ErrorAction SilentlyContinue).Count -gt 0
    foreach($target in $targets){
        $reason='';$entries=@();$bytes=0L
        try{
            if($helperRunning -and $target.Kind -eq 'Helper package / fixture'){throw 'A DiskHelper process is running; packages are retained.'}
            $entries=@(Get-ToolkitCleanupTree $target.Path $target.Root)
            foreach($entry in $entries){$bytes+=$entry.Bytes}
        }catch{$reason=$_.Exception.Message}
        [pscustomobject]@{Path=$target.Path;Root=$target.Root;Kind=$target.Kind;Bytes=$bytes;Eligible=($reason -eq '');Reason=$reason;Entries=$entries}
    }
}
function Remove-ToolkitCleanupCandidate($Candidate,[string]$Scope) {
    # Re-discover ownership and contents after confirmation; never trust a supplied path alone.
    $current=@(Get-ToolkitCleanupCandidates $Scope | Where-Object {$_.Path -eq $Candidate.Path})
    if($current.Count -ne 1 -or -not $current[0].Eligible){throw 'Target is no longer eligible; rescan the cleanup preview.'}
    $before=($Candidate.Entries | Sort-Object Path | ForEach-Object {"$($_.Path)|$($_.Directory)|$($_.Bytes)|$($_.Stamp)"}) -join "`n"
    $after=($current[0].Entries | Sort-Object Path | ForEach-Object {"$($_.Path)|$($_.Directory)|$($_.Bytes)|$($_.Stamp)"}) -join "`n"
    if($before -cne $after){throw 'Contents changed since preview; skipped.'}
    foreach($entry in ($current[0].Entries | Sort-Object @{Expression={$_.Path.Length};Descending=$true})){
        Assert-ToolkitCleanupPath $entry.Path $current[0].Root
        # Nonrecursive deletion: a newly added child prevents directory deletion.
        if($entry.Directory){[IO.Directory]::Delete($entry.Path,$false)}
        else{Remove-Item -LiteralPath $entry.Path -Force -ErrorAction Stop}
    }
}
function Start-ToolkitCleanup {
    $state=@{}
    while($true){
        $menu=@(
            New-PcMenuItem '1' 'Temporary packages, diagnostic reports and test fixtures' 'Change' 'Preview before confirmation'
            New-PcMenuItem '2' 'Download caches' 'Change' 'IEEE, ripgrep, Handle and cached M365 scripts; preview first'
            New-PcMenuItem '3' 'Temporary files and download caches' 'Change' 'Preview both'
        )
        $answer=Read-PcCategoryMenu 'Windows > Toolkit cleanup' $menu $state 'Current account only. User exports, reports, registry undo files and sign-in sessions are retained.'
        if($answer -in @('B','0') -or $null -eq $answer){return}
        $scope=switch($answer){'1'{'Temp'}'2'{'Cache'}'3'{'Both'}default{''}}
        if(-not $scope){continue}
        Clear-PcMenuScreen
        try{
            $items=@(Get-ToolkitCleanupCandidates $scope)
            if(-not $items.Count){Write-Host 'No recognized cleanup candidates found.';continue}
            $items | Select-Object Path,Kind,Bytes,Eligible,Reason | Format-List | Out-Host
            $eligible=@($items | Where-Object Eligible);$size=($eligible | Measure-Object Bytes -Sum).Sum
            Write-Host ("Eligible: {0} items, {1:N2} MiB. Skipped items remain. Deletion is permanent, not a secure erase." -f $eligible.Count,($size/1MB))
            if(-not $eligible.Count){continue}
            if((Read-Host 'Delete only the eligible items listed above? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
            foreach($item in $eligible){
                try{Remove-ToolkitCleanupCandidate $item $scope;Write-Host ('Removed: '+$item.Path)}
                catch{Write-Warning ("Retained or partially removed: {0}: {1}" -f $item.Path,$_.Exception.Message)}
            }
        }catch{Write-Warning $_.Exception.Message}finally{Wait-PcMenuReturn}
    }
}
# END TOOLKIT CLEANUP

# BEGIN HEALTH DASHBOARD
function New-PcHealthFinding($Status,$Title,$Detail,$Target) {
    [pscustomobject]@{Status=$Status;Title=$Title;Detail=[string]$Detail;Target=$Target}
}
function Get-PcHealthProbes {
    param([switch]$IncludeNetwork)
    @(
        [pscustomobject]@{Name='Disk space';Target='storage';Run={
            $disks=@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 3' -OperationTimeoutSec 5 -ErrorAction Stop)
            if(-not $disks.Count){throw 'No fixed logical disks were reported.'}
            foreach($disk in $disks){
                if($disk.Size -le 0){New-PcHealthFinding UNAVAILABLE ($disk.DeviceID+' capacity') 'Capacity was not reported.' storage;continue}
                $percent=100*$disk.FreeSpace/$disk.Size;$status=if($percent -lt 10){'WARN'}else{'PASS'}
                New-PcHealthFinding $status ($disk.DeviceID+' free space') ('{0:N1} GiB free ({1:N1}%). Warning threshold: below 10% free.' -f ($disk.FreeSpace/1GB),$percent) storage
            }
        }}
        [pscustomobject]@{Name='Storage health';Target='storage';Run={
            $disks=@(Get-PhysicalDisk -ErrorAction Stop)
            if(-not $disks.Count){throw 'The storage provider reported no physical disks.'}
            foreach($disk in $disks){
                $health=[string]$disk.HealthStatus
                $status=if($health -eq 'Healthy'){'PASS'}elseif($health -in @('Warning','Unhealthy')){'WARN'}else{'UNAVAILABLE'}
                if($status -eq 'PASS' -and @($disk.OperationalStatus | Where-Object {[string]$_ -ne 'OK'}).Count){$status='REVIEW'}
                New-PcHealthFinding $status ('Storage: '+$disk.FriendlyName) ("Provider health: $health; operation: $($disk.OperationalStatus -join ', '). This is the Windows storage-provider assessment, not a complete surface/SMART test.") storage
            }
        }}
        [pscustomobject]@{Name='Pending reboot';Target='power';Run={
            $paths=@('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
            $present=@($paths | Where-Object {Test-Path -LiteralPath $_ -ErrorAction Stop})
            if($present.Count){New-PcHealthFinding WARN 'Restart requested by Windows servicing' ($present -join "`n") power}
            else{New-PcHealthFinding PASS 'Servicing reboot indicators' 'Neither of the two servicing reboot markers is present. Other applications may still need a restart.' power}
        }}
        [pscustomobject]@{Name='Automatic services';Target='log:System';Run={
            $stopped=@(Get-CimInstance Win32_Service -Filter "StartMode = 'Auto' AND State <> 'Running'" -OperationTimeoutSec 5 -ErrorAction Stop)
            if(-not $stopped.Count){New-PcHealthFinding PASS 'Automatic services' 'No automatic service is currently outside the Running state.' 'log:System'}
            else{
                $failed=@($stopped | Where-Object {$_.ExitCode -notin @(0,1077,$null)})
                $status=if($failed.Count){'WARN'}else{'REVIEW'}
                $detail=($stopped | ForEach-Object {"$($_.Name): $($_.State), exit code $($_.ExitCode)"}) -join "`n"
                New-PcHealthFinding $status ("{0} automatic services not running" -f $stopped.Count) ("Trigger-start, delayed-start and idle services can legitimately stop. Nonzero exit codes are evidence to inspect, not an instruction to start every service.`n"+$detail) 'log:System'
            }
        }}
        [pscustomobject]@{Name='Recent application crashes';Target='log:Application';Run={
            $events=@(Get-PcEventRecords -LogName Application -Hours 24 -Ids 1000 -Provider 'Application Error' -Limit 100)
            $detail=if($events.Count){($events | Select-Object -First 5 | ForEach-Object {"$($_.Time): $($_.Message)"}) -join "`n"}else{'No Application Error / 1000 events found in the last 24 hours. Other crash records may use different providers.'}
            $status=if($events.Count){'REVIEW'}else{'PASS'}
            New-PcHealthFinding $status ("Application crash events: {0}{1}" -f $events.Count,$(if($events.Count -eq 100){' (query cap reached)'}else{''})) $detail 'log:Application'
        }}
        [pscustomobject]@{Name='Recent Windows Update failures';Target='log:Microsoft-Windows-WindowsUpdateClient/Operational';Run={
            $events=@(Get-PcEventRecords -LogName 'Microsoft-Windows-WindowsUpdateClient/Operational' -Hours 168 -Ids 20 -Limit 100)
            $detail=if($events.Count){($events | Select-Object -First 5 | ForEach-Object {"$($_.Time): $($_.Message)"}) -join "`n"}else{'No update-install failure events (ID 20) in this channel over seven days. This does not check for missing updates.'}
            $status=if($events.Count){'REVIEW'}else{'PASS'}
            New-PcHealthFinding $status ("Update failure events: {0}{1}" -f $events.Count,$(if($events.Count -eq 100){' (query cap reached)'}else{''})) $detail 'log:Microsoft-Windows-WindowsUpdateClient/Operational'
        }}
        [pscustomobject]@{Name='Power plan';Target='power';Run={
            $power=@(Get-PcPowerOverview);$overview=$power | Where-Object {$_.PSObject.Properties['ActivePlan']} | Select-Object -First 1
            if(-not $overview -or -not $overview.ActivePlan){throw 'Active power plan could not be determined.'}
            New-PcHealthFinding INFO ('Power plan: '+$overview.ActivePlan) ($overview.Device+"`n"+$overview.Assessment+' Balanced is not automatically a fault; choose settings appropriate to AC/battery use.') power
        }}
        [pscustomobject]@{Name='NIC sleep settings';Target='power';Run={
            $nics=@(Get-PcNicPower)
            if(-not $nics.Count){New-PcHealthFinding INFO 'NIC power settings' 'No physical adapters were reported.' power}
            foreach($nic in $nics){
                # Power-saving support is a policy choice, not a health failure. Keep it
                # available as context without putting normal laptop settings in Attention.
                $status=if($nic.Status -eq 'UNAVAILABLE'){'UNAVAILABLE'}else{'INFO'}
                New-PcHealthFinding $status ('NIC sleep: '+$nic.Adapter) ("Power off: $($nic.AllowComputerToTurnOffDevice); selective suspend: $($nic.SelectiveSuspend); disconnect sleep: $($nic.DeviceSleepOnDisconnect). $($nic.Detail)") power
            }
        }}
        [pscustomobject]@{Name='Network configuration';Target='connectivity';Run={
            $adapters=@(Get-NetworkOverview | Where-Object {$_.State -eq 'Up' -and $_.Type -ne 'Loopback'})
            if(-not $adapters.Count){New-PcHealthFinding WARN 'Network adapters' 'No non-loopback adapter reports Up. This does not test external connectivity.' connectivity}
            $addressed=@($adapters | Where-Object Addresses);$unaddressed=@($adapters | Where-Object {-not $_.Addresses})
            if($unaddressed.Count){
                $status=if($addressed.Count){'INFO'}else{'REVIEW'}
                New-PcHealthFinding $status ("{0} active interfaces without IP addresses" -f $unaddressed.Count) ('Virtual/filter interfaces can legitimately lack addresses; they are not separate network failures. Interfaces: '+($unaddressed.Adapter -join ', ')) connectivity
            }
            foreach($adapter in $addressed){
                $adapterIdentity=[string]$adapter.Adapter+' '+[string]$adapter.Description
                $virtual=([string]$adapter.Type -eq 'Tunnel') -or ($adapterIdentity -match '(?i)\bvirtual\b|\bvmware\b|\bhyper-v\b|\bvethernet\b|\bvirtualbox\b|\bwireguard\b|\bwintun\b|\btap-windows\b|\bvpn\b')
                $status=if((-not $adapter.Gateways -or -not $adapter.DNS) -and -not $virtual){'REVIEW'}else{'INFO'}
                New-PcHealthFinding $status ('Network: '+$adapter.Adapter) ("Addresses: $($adapter.Addresses)`nGateways: $($adapter.Gateways)`nDNS servers: $($adapter.DNS)`nVirtual/VPN/local-only adapters may legitimately have no gateway or DNS. Open connectivity checks to test reachability.") connectivity
            }
        }}
        [pscustomobject]@{Name='AD domain context';Target='ad';Run={
            $context=Get-AdContext
            $status=if($context.Role -eq 'Unknown'){'UNAVAILABLE'}else{'INFO'}
            $detail="$($context.Computer): $($context.Role); domain: $($context.Domain). $($context.Detail)"
            if($context.Role -eq 'Domain member'){$detail+=' Membership alone does not validate trust. Run the live checks or open AD tools to verify trust and DNS.'}
            elseif($context.Role -eq 'Domain controller'){$detail+=' Member-computer secure-channel tests are not appropriate for a domain controller.'}
            else{$detail+=' AD secure-channel checks are not applicable to a workgroup PC.'}
            New-PcHealthFinding $status 'Domain membership / trust scope' $detail ad
        }}
    )
    if($IncludeNetwork){
        [pscustomobject]@{Name='Gateway reachability';Target='connectivity';Run={
            $gateways=@(Get-NetworkOverview | Where-Object State -eq Up | ForEach-Object {$_.Gateways -split ',\s*'} | Where-Object {$_ -and $_ -notin @('0.0.0.0','::')} | Select-Object -Unique -First 3)
            if(-not $gateways.Count){New-PcHealthFinding REVIEW 'Gateway reachability' 'No gateway was reported. VPN or local-only routing may still work.' connectivity}
            foreach($gateway in $gateways){$reply=Test-NetworkPing $gateway;New-PcHealthFinding $reply.Status ('Gateway: '+$gateway) ($reply.Detail+'. ICMP can be blocked; failure does not prove the network is down. At most three configured gateways are checked.') connectivity}
        }}
        [pscustomobject]@{Name='DNS resolution';Target='dns';Run={
            $context=Get-AdContext;$name=if($context.Role -in @('Domain member','Domain controller')){$context.Domain}else{'example.com'}
            try{
                $task=[Net.Dns]::GetHostAddressesAsync($name)
                if(-not $task.Wait(2000)){throw 'Resolver exceeded the two-second wait; the underlying OS lookup may finish later.'}
                $addresses=@($task.Result | ForEach-Object {$_.ToString()});if(-not $addresses.Count){throw 'No addresses returned.'}
                New-PcHealthFinding PASS ('DNS: '+$name) ("System resolver returned: $($addresses -join ', '). Cached results may be used; this does not test AD SRV records or every configured DNS server.") dns
            }catch{New-PcHealthFinding WARN ('DNS: '+$name) $_.Exception.Message dns}
        }}
        [pscustomobject]@{Name='AD secure channel';Target='ad';Run={
            $context=Get-AdContext
            if($context.Role -eq 'Domain member'){
                $result=Test-AdSecureChannel
                New-PcHealthFinding $result.Status 'AD secure channel' ($result.Detail+' A failure can reflect DC reachability; inspect before repairing.') ad
            }else{$status=if($context.Role -eq 'Unknown'){'UNAVAILABLE'}else{'INFO'};New-PcHealthFinding $status 'AD secure channel not run' ("Detected role: $($context.Role). Only domain-member computers use this check; DCs and workgroups are not tested.") ad}
        }}
    }
}
function Get-PcHealthDashboard {
    param([switch]$IncludeNetwork)
    $rows=New-Object 'Collections.Generic.List[object]';$probes=@(Get-PcHealthProbes -IncludeNetwork:$IncludeNetwork);$index=0
    try{
        foreach($probe in $probes){
            Write-Progress -Activity 'Windows health dashboard (read-only)' -Status $probe.Name -PercentComplete (100*$index/$probes.Count)
            try{foreach($row in @(& $probe.Run)){$rows.Add($row)}}catch{$rows.Add((New-PcHealthFinding UNAVAILABLE $probe.Name $_.Exception.Message $probe.Target))}
            $index++
        }
    }finally{Write-Progress -Activity 'Windows health dashboard (read-only)' -Completed}
    $rank=@{WARN=0;REVIEW=1;UNAVAILABLE=2;INFO=3;PASS=4}
    [pscustomobject]@{CollectedAt=(Get-Date);Rows=@($rows.ToArray() | Sort-Object @{Expression={$rank[$_.Status]}},Title)}
}
function Open-PcHealthTarget([string]$Target) {
    if($Target.StartsWith('log:')){Start-PcEventBrowser -DefaultLog $Target.Substring(4) -Quick}
    elseif($Target -in @('storage','power','connectivity','dns','ad')){Start-NetworkCategory $Target}
    else{throw 'Unknown dashboard target.'}
}
function Show-PcHealthFinding($Finding) {
    Clear-PcMenuScreen
    Write-Host ("`n[{0}] {1}" -f $Finding.Status,$Finding.Title) -ForegroundColor Cyan
    Write-Host $Finding.Detail
    while($true){
        Write-Host '1: related tools | Enter / Esc / Backspace / B: back (opening tools does not run a repair)'
        $answer=Read-PcMenuInput (Test-PcMenuKeyboard)
        if($null -eq $answer -or $answer.Trim() -in @('','Select','Back','B','0')){return}
        if($answer.Trim() -eq '1'){try{Open-PcHealthTarget $Finding.Target}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn};return}
    }
}
function New-PcHealthMenuItem($Row,[string]$Identity) {
    $statusColor=switch([string]$Row.Status){'PASS'{'Green'}'WARN'{'Yellow'}'REVIEW'{'Yellow'}'UNAVAILABLE'{'DarkGray'}'INFO'{'Cyan'}default{'Gray'}}
    [pscustomobject]@{
        Id=$Identity;Label=($Row.Status+' | '+$Row.Title);SearchText=$Row.Detail;Data=$Row
        LabelParts=@(
            [pscustomobject]@{Text=([string]$Row.Status);Color=$statusColor}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Row.Title);Color='White'}
        )
    }
}
function Start-PcHealthDashboard {
    $network=$false;$showAll=$false;$snapshot=Get-PcHealthDashboard;$state=@{}
    while($true){
        $identities=@{}
        $visibleRows=if($showAll){@($snapshot.Rows)}else{@($snapshot.Rows | Where-Object Status -in @('WARN','REVIEW','UNAVAILABLE'))}
        $menu=@(foreach($row in $visibleRows){
            $identity=$row.Target+'|'+$row.Title
            if(@($snapshot.Rows | Where-Object {($_.Target+'|'+$_.Title) -eq $identity}).Count -gt 1){$identity+='|'+$row.Detail}
            $base=$identity;$suffix=1
            while($identities.ContainsKey($identity)){$suffix++;$identity=$base+'|'+$suffix}
            $identities[$identity]=$true
            New-PcHealthMenuItem $row $identity
        })
        $counts=@{};foreach($status in @('WARN','REVIEW','UNAVAILABLE','INFO','PASS')){$counts[$status]=@($snapshot.Rows | Where-Object Status -eq $status).Count}
        $view=if($showAll){'All results'}else{'Attention only'}
        $description=("{0:g} | {1} | W {2}, R {3}, U {4}, info {5}, pass {6} | Live checks {7}" -f $snapshot.CollectedAt,$view,$counts.WARN,$counts.REVIEW,$counts.UNAVAILABLE,$counts.INFO,$counts.PASS,$(if($network){'on'}else{'off'}))
        $choice=Show-PcMenu -Title 'Windows > Health dashboard' -Items $menu -State $state -Filterable -Refreshable -Compact -EmptyMessage 'No results in this view. Clear the filter or press A to change views.' -Description $description -Commands @{A=('View: '+$(if($showAll){'all results'}else{'attention only'}));C='Run live network checks (no repair)'}
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcHealthDashboard -IncludeNetwork:$network}
            'Command'{if($choice.Command -eq 'A'){$showAll=-not $showAll;$state.SelectedId=''}else{$network=$true;$snapshot=Get-PcHealthDashboard -IncludeNetwork}}
            'Select'{Show-PcHealthFinding $choice.Item.Data}
        }
    }
}
# END HEALTH DASHBOARD

# BEGIN STARTUP TASKS
function Test-PcLaunchPath([string]$Command,[switch]$CommandLine) {
    $path=$Command.Trim()
    if(-not $path){return [pscustomobject]@{Path='';Status='UNVERIFIED';Detail='No executable action (may be COM-based).'}}
    if($CommandLine){
        if($path.StartsWith('"')){if($path -notmatch '^"([^"]+)"') {return [pscustomobject]@{Path=$path;Status='UNVERIFIED';Detail='Malformed quoted command.'}};$path=$Matches[1]}
        else{
            if($path -match '^(.+?\.exe)(?:\s|$)' -and $Matches[1].Contains(' ')){return [pscustomobject]@{Path=$Matches[1];Status='UNVERIFIED';Detail='Unquoted executable path with spaces is ambiguous; inspect the original command.'}}
            $path=($path -split '\s+',2)[0]
        }
    }else{$path=$path.Trim('"')}
    if($path -match '%(?:USERPROFILE|APPDATA|LOCALAPPDATA|HOMEDRIVE|HOMEPATH|USERNAME)%'){return [pscustomobject]@{Path=$path;Status='UNVERIFIED';Detail='User-dependent environment variable; the run-as account may differ.'}}
    $path=[Environment]::ExpandEnvironmentVariables($path)
    if($path -match '%' -or $path -notmatch '^[A-Za-z]:\\' -or $path.StartsWith('\\')){return [pscustomobject]@{Path=$path;Status='UNVERIFIED';Detail='Relative, network or unresolved path; not probed or resolved through the current PATH.'}}
    try{
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if($item.PSIsContainer){return [pscustomobject]@{Path=$path;Status='REVIEW';Detail='Executable path points to a directory.'}}
        [pscustomobject]@{Path=$path;Status='FOUND';Detail='File exists; arguments, scripts, signatures and dependencies are not validated.'}
    }catch{
        $status=if($_.CategoryInfo.Category -eq 'ObjectNotFound'){'MISSING'}else{'UNVERIFIED'}
        [pscustomobject]@{Path=$path;Status=$status;Detail=$_.Exception.Message}
    }
}
function Get-PcTaskResult($Code,$LastRunTime) {
    if($null -eq $Code){return [pscustomobject]@{Status='UNAVAILABLE';Hex='';Meaning='Run information unavailable'}}
    [long]$value=$Code;if($value -lt 0){$value+=4294967296L}
    $hex='0x{0:X8}' -f $value
    if($value -eq 267011 -or ($value -eq 0 -and (-not $LastRunTime -or [datetime]$LastRunTime -lt [datetime]'2000-01-01'))){return [pscustomobject]@{Status='INFO';Hex=$hex;Meaning='Has not run / no usable last-run timestamp'}}
    if($value -eq 0){return [pscustomobject]@{Status='OK';Hex=$hex;Meaning='Last result was zero (does not validate application output)'}}
    $info=@{267008='Ready';267009='Running';267010='Disabled';267012='No more scheduled runs';267013='Not scheduled';267016='Event trigger has no set run time';267045='Queued'}
    if($value -le [int]::MaxValue -and $info.ContainsKey([int]$value)){return [pscustomobject]@{Status='INFO';Hex=$hex;Meaning=$info[[int]$value]}}
    [pscustomobject]@{Status='REVIEW';Hex=$hex;Meaning='Nonzero result: inspect scheduler history and action-specific exit-code meaning. Not every nonzero application code means failure.'}
}
function Get-PcStartupEntries {
    foreach($entry in @(Get-CimInstance Win32_StartupCommand -OperationTimeoutSec 5 -ErrorAction Stop)){
        $check=Test-PcLaunchPath ([string]$entry.Command) -CommandLine
        $status=if($check.Status -in @('MISSING','REVIEW')){'REVIEW'}else{'INFO'}
        [pscustomobject]@{Kind='Startup';Name=$entry.Name;Status=$status;State='Enabled state not determined';Location=$entry.Location;User=$entry.User;Command=$entry.Command;Executable=$check.Path;PathStatus=$check.Status;Detail=$check.Detail}
    }
}
function Get-PcScheduledTaskEntries {
    $tasks=@(Get-ScheduledTask -ErrorAction Stop);$index=0
    try{
        foreach($task in $tasks){
            Write-Progress -Activity 'Inspecting scheduled tasks (read-only)' -Status ("{0}/{1}: {2}" -f ($index+1),$tasks.Count,$task.TaskName) -PercentComplete (100*$index/[math]::Max(1,$tasks.Count))
            $info=$null;$errorText=''
            try{$info=$task | Get-ScheduledTaskInfo -ErrorAction Stop}catch{$errorText=$_.Exception.Message}
            $result=Get-PcTaskResult $info.LastTaskResult $info.LastRunTime
            $checks=@();$actions=@()
            foreach($action in $task.Actions){
                $checks+=Test-PcLaunchPath ([string]$action.Execute)
                $actions+=[pscustomobject]@{Execute=$action.Execute;Arguments=$action.Arguments;WorkingDirectory=$action.WorkingDirectory;ClassId=$action.ClassId}
            }
            $status=$result.Status
            if(@($checks | Where-Object {$_.Status -in @('MISSING','REVIEW')}).Count){$status='REVIEW'}
            [pscustomobject]@{Kind='Task';Name=$task.TaskName;Status=$status;State=[string]$task.State;Location=$task.TaskPath;User=$task.Principal.UserId;LastRun=$info.LastRunTime;NextRun=$info.NextRunTime;MissedRuns=$info.NumberOfMissedRuns;Result=$result.Hex;ResultMeaning=$result.Meaning;Actions=($actions | ConvertTo-Json -Depth 4 -Compress);Paths=($checks | ConvertTo-Json -Depth 4 -Compress);Triggers=($task.Triggers | Select-Object Enabled,StartBoundary,EndBoundary,DaysInterval,UserId | ConvertTo-Json -Depth 4 -Compress);Detail=$errorText}
            $index++
        }
    }finally{Write-Progress -Activity 'Inspecting scheduled tasks (read-only)' -Completed}
}
function New-PcStartupTaskMenuItem($Row,[ValidateSet('Startup','Task')][string]$Kind) {
    $statusColor=switch([string]$Row.Status){'OK'{'Green'}'FOUND'{'Green'}'REVIEW'{'Yellow'}'MISSING'{'Red'}'UNAVAILABLE'{'DarkGray'}'INFO'{'Cyan'}default{'Gray'}}
    $detail=if($Kind -eq 'Startup'){@('Command: '+$Row.Command; 'Source: '+$Row.Location+' | Path: '+$Row.PathStatus)}else{@($Row.Location+' | '+$Row.State;'Result: '+$Row.Result+' | '+$Row.ResultMeaning)}
    $firstDetailParts=if($Kind -eq 'Startup'){@(
        [pscustomobject]@{Text='Command: ';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.Command);Color='Gray'}
    )}else{@(
        [pscustomobject]@{Text=([string]$Row.Location);Color='Gray'}
        [pscustomobject]@{Text=' | ';Color='DarkGray'}
        [pscustomobject]@{Text=([string]$Row.State);Color=$(if($Row.State -eq 'Running'){'Green'}elseif($Row.State -eq 'Disabled'){'DarkGray'}else{'Cyan'})}
    )}
    [pscustomobject]@{
        Id=($Row.Location+'|'+$Row.Name+'|'+$Row.User+'|'+$Row.Command)
        Label=($Row.Status+' | '+$Row.Name);Detail=$detail;SearchText=($Row.Command+' '+$Row.Executable);Data=$Row
        LabelParts=@(
            [pscustomobject]@{Text=([string]$Row.Status);Color=$statusColor}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Row.Name);Color='Cyan'}
        )
        DetailParts=$firstDetailParts
    }
}
function Start-PcStartupTaskBrowser([ValidateSet('Startup','Task')][string]$Kind) {
    $state=@{};$reviewOnly=$false;$reload=$true;$all=@()
    while($true){
        if($reload){$all=if($Kind -eq 'Startup'){@(Get-PcStartupEntries)}else{@(Get-PcScheduledTaskEntries)};$reload=$false}
        $rows=@($all | Where-Object {-not $reviewOnly -or $_.Status -in @('REVIEW','UNAVAILABLE')} | Sort-Object @{Expression={if($_.Status -eq 'REVIEW'){0}elseif($_.Status -eq 'UNAVAILABLE'){1}else{2}}},Name)
        $menu=@(foreach($row in $rows){New-PcStartupTaskMenuItem $row $Kind})
        $description=if($Kind -eq 'Startup'){'Read-only; inventory may omit packaged apps and enabled/approved state.'}else{'Read-only; visible tasks only. Nonzero results need review, not proof of failure.'}
        $choice=Show-PcMenu -Title ('Windows > Startup/tasks > '+$Kind) -Items $menu -State $state -Filterable -Refreshable -DetailLines 2 -Description $description -Commands @{C=('Review only: '+$reviewOnly+' / toggle')}
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$reload=$true}
            'Command'{$reviewOnly=-not $reviewOnly}
            'Select'{Show-PcListDetails $choice.Item.Data ($Kind+' details')}
        }
    }
}
function Start-PcStartupTaskMenu {
    $state=@{}
    while($true){
        $menu=@(
            New-PcMenuItem '1' 'Startup entries' 'Browse'
            New-PcMenuItem '2' 'Scheduled tasks' 'Browse'
            New-PcMenuItem '3' 'Task Scheduler event log' 'Browse'
            New-PcMenuItem '4' 'Open Windows Startup Apps settings' 'Open'
            New-PcMenuItem '5' 'Open Task Scheduler' 'Open'
        )
        $answer=Read-PcCategoryMenu 'Windows > Startup and scheduled tasks' $menu $state 'Inventory is read-only; Windows management shortcuts open separately.'
        if($null -eq $answer -or $answer.Trim() -in @('B','0')){return}
        try{
            switch($answer.Trim()){
                '1'{Start-PcStartupTaskBrowser Startup}
                '2'{Start-PcStartupTaskBrowser Task}
                '3'{Start-PcEventBrowser -DefaultLog 'Microsoft-Windows-TaskScheduler/Operational' -Quick}
                '4'{Start-Process 'ms-settings:startupapps' -ErrorAction Stop}
                '5'{Start-Process -FilePath (Join-Path $env:WINDIR 'System32\mmc.exe') -ArgumentList ('"'+(Join-Path $env:WINDIR 'System32\taskschd.msc')+'"') -ErrorAction Stop}
                default{Write-Warning 'Choose a listed option.'}
            }
        }catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
# END STARTUP TASKS

# BEGIN SYSTEM MAINTENANCE
function Assert-PcMaintenanceAdmin {
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
    if(-not $availability.Available){throw $availability.Reason}
}
function Get-PcServiceInventory {
    Get-CimInstance Win32_Service -OperationTimeoutSec 10 -ErrorAction Stop | Sort-Object DisplayName | Select-Object Name,DisplayName,State,StartMode,StartName,PathName,ProcessId,Description
}
function Invoke-PcServiceAction {
    param([string]$Name,[ValidateSet('Start','Stop','Restart')][string]$Action)
    Assert-PcMaintenanceAdmin
    $service=Get-Service -Name $Name -ErrorAction Stop | Where-Object Name -EQ $Name
    if(-not $service){throw 'Service no longer exists.'}
    $running=@($service.DependentServices | Where-Object Status -NE 'Stopped')
    if($Action -ne 'Start' -and $running.Count){throw ('Stop/restart blocked: active dependent services: '+($running.Name -join ', ')+'. Review them individually first.')}
    if($Action -ne 'Start' -and -not $service.CanStop){throw 'This service cannot currently be stopped.'}
    Write-Host ("{0} service {1} ({2}); current state: {3}. This may interrupt applications or remote access." -f $Action,$service.Name,$service.DisplayName,$service.Status)
    if((Read-Host 'Proceed? [y/N]') -notmatch '^(?i:y|yes)$'){return}
    switch($Action){
        'Start' {Start-Service -InputObject $service -ErrorAction Stop}
        'Stop' {Stop-Service -InputObject $service -ErrorAction Stop}
        'Restart' {Restart-Service -InputObject $service -ErrorAction Stop}
    }
    Get-Service -Name $Name -ErrorAction Stop | Select-Object Name,DisplayName,Status | Format-Table | Out-Host
}
function Show-PcServiceDetails($Row) {
    $state=@{}
    while($true){
        $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
        $reason=if(-not $availability.Available){$availability.Reason}else{''}
        $menu=@(
            New-PcMenuItem 'D' 'Details, account, path and dependencies' 'Check'
            New-PcMenuItem '1' 'Start service' 'Change' 'Requires confirmation' $reason
            New-PcMenuItem '2' 'Stop service' 'Change' 'Active dependents block stopping' $reason
            New-PcMenuItem '3' 'Restart service' 'Change' 'Active dependents block restarting' $reason
            New-PcMenuItem 'E' 'Related Service Control Manager events' 'Browse' 'Last 24 hours; message match'
        )
        $answer=Read-PcCategoryMenu ('Windows > Services > '+$Row.Name) $menu $state ($Row.DisplayName+' | '+$Row.State+' | '+$Row.StartMode)
        if($answer -eq 'B'){return}
        Clear-PcMenuScreen
        try{
            switch($answer){
                'D'{
                    $Row | Format-List * | Out-Host
                    $service=Get-Service -Name $Row.Name -ErrorAction Stop | Where-Object Name -EQ $Row.Name
                    Write-Host ('Requires: '+($service.ServicesDependedOn.Name -join ', '))
                    Write-Host ('Dependents: '+($service.DependentServices.Name -join ', '))
                }
                '1'{Invoke-PcServiceAction $Row.Name Start}
                '2'{Invoke-PcServiceAction $Row.Name Stop}
                '3'{Invoke-PcServiceAction $Row.Name Restart}
                'E'{Start-PcEventBrowser -DefaultLog System -Quick -InitialProvider 'Service Control Manager' -InitialText $Row.DisplayName}
            }
            $updated=@(Get-PcServiceInventory | Where-Object Name -EQ $Row.Name)
            if(-not $updated.Count){Write-Warning 'Service no longer exists.';Wait-PcMenuReturn;return};$Row=$updated[0]
        }catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn;continue}
        if($answer -ne 'E'){Wait-PcMenuReturn}
    }
}
function New-PcServiceMenuItem($Row) {
    $stateColor=switch([string]$Row.State){'Running'{'Green'}'Start Pending'{'Yellow'}'Stop Pending'{'Yellow'}'Paused'{'Yellow'}'Stopped'{'Gray'}default{'DarkGray'}}
    $modeColor=switch([string]$Row.StartMode){'Auto'{'Cyan'}'Automatic'{'Cyan'}'Disabled'{'DarkGray'}default{'Gray'}}
    [pscustomobject]@{
        Id=$Row.Name;Label=($Row.State+' | '+$Row.StartMode+' | '+$Row.DisplayName+' ('+$Row.Name+')');Detail=$Row.PathName;SearchText=$Row.StartName;Data=$Row
        LabelParts=@(
            [pscustomobject]@{Text=([string]$Row.State);Color=$stateColor}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Row.StartMode);Color=$modeColor}
            [pscustomobject]@{Text=' | ';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Row.DisplayName);Color='White'}
            [pscustomobject]@{Text=' (';Color='DarkGray'}
            [pscustomobject]@{Text=([string]$Row.Name);Color='Magenta'}
            [pscustomobject]@{Text=')';Color='DarkGray'}
        )
        DetailParts=@([pscustomobject]@{Text=([string]$Row.PathName);Color='Gray'})
    }
}
function Start-PcServices {
    $state=@{};$reload=$true;$rows=@()
    while($true){
        try{if($reload){$rows=@(Get-PcServiceInventory);$reload=$false}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn;return}
        $menu=@(foreach($row in $rows){New-PcServiceMenuItem $row})
        $choice=Show-PcMenu -Title 'Windows > Services' -Items $menu -State $state -Filterable -Refreshable -Description 'Enter opens details and confirmed actions. Filtering also searches executable paths and accounts.'
        switch($choice.Action){
            'Back'{return} 'Refresh'{$reload=$true}
            'Select'{Show-PcServiceDetails $choice.Item.Data;$reload=$true}
        }
    }
}
function Get-PcRepairCommand {
    param([ValidateSet('CheckHealth','ScanHealth','VerifyFiles','RestoreHealth','RepairFiles')][string]$Action)
    $folder=if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){'Sysnative'}else{'System32'}
    $binary='dism.exe';$arguments=@('/Online','/Cleanup-Image',('/'+$Action),'/NoRestart')
    if($Action -in @('VerifyFiles','RepairFiles')){$binary='sfc.exe';$arguments=@($(if($Action -eq 'VerifyFiles'){'/verifyonly'}else{'/scannow'}))}
    [pscustomobject]@{Path=(Join-Path $env:WINDIR "$folder\$binary");Arguments=$arguments;Repair=($Action -in @('RestoreHealth','RepairFiles'));Action=$Action}
}
function Invoke-PcRepairNative($Command) {
    & $Command.Path @($Command.Arguments) | Out-Host
    return $LASTEXITCODE
}
function Invoke-PcWindowsRepair {
    param([ValidateSet('CheckHealth','ScanHealth','VerifyFiles','RestoreHealth','RepairFiles')][string]$Action)
    Assert-PcMaintenanceAdmin
    $command=Get-PcRepairCommand $Action
    if(-not (Test-Path -LiteralPath $command.Path -PathType Leaf)){throw "Unavailable: $($command.Path)"}
    if($Action -notin @('VerifyFiles','RepairFiles') -and [Environment]::OSVersion.Version -lt [version]'6.2'){throw 'Online component-store health commands require Windows 8 / Server 2012 or later.'}
    Write-Host ($command.Path+' '+($command.Arguments -join ' '))
    if($command.Repair){
        Write-Host 'This repairs Windows components/files. RestoreHealth may use Windows Update or your configured repair source. No automatic reboot.'
        if((Read-Host 'Run this repair? [y/N]') -notmatch '^(?i:y|yes)$'){return}
    }
    Write-Host 'This can take time. Native progress/results follow; let the operation finish before leaving this screen.'
    $timer=[Diagnostics.Stopwatch]::StartNew();$code=Invoke-PcRepairNative $command;$timer.Stop()
    Write-Host ("Completed in {0:n1} minutes; exit code: {1}" -f $timer.Elapsed.TotalMinutes,$code)
    if($code -eq 3010){Write-Warning 'A restart is required. Restart manually when ready.'}
    elseif($code -ne 0){Write-Warning 'Review the native result and logs; the operation did not return zero.'}
    else{Write-Host 'Command returned zero. Read its findings above; this alone does not establish that Windows is healthy.'}
    Write-Host ('DISM log: '+(Join-Path $env:WINDIR 'Logs\DISM\dism.log'))
    Write-Host ('SFC/CBS log: '+(Join-Path $env:WINDIR 'Logs\CBS\CBS.log'))
}
function Start-PcWindowsRepair {
    $state=@{}
    while($true){
        $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
        $reason=if(-not $availability.Available){$availability.Reason}else{''}
        $definitions=@(
            @('1','DISM CheckHealth','Check','Previously recorded corruption; quick','CheckHealth'),
            @('2','DISM ScanHealth','Check','Scan component store; no repair','ScanHealth'),
            @('3','SFC verify-only','Check','Check protected system files; no repair','VerifyFiles'),
            @('4','DISM RestoreHealth','Change','Repair component store; confirmation required','RestoreHealth'),
            @('5','SFC scannow','Change','Repair system files; confirmation required','RepairFiles')
        )
        $menu=@(foreach($definition in $definitions){
            $blocked=$reason;$command=Get-PcRepairCommand $definition[4]
            if(-not (Test-Path -LiteralPath $command.Path -PathType Leaf)){$blocked='Missing '+$command.Path}
            if($definition[4] -notin @('VerifyFiles','RepairFiles') -and [Environment]::OSVersion.Version -lt [version]'6.2'){$blocked='Requires Windows 8 / Server 2012 or later'}
            New-PcMenuItem $definition[0] $definition[1] $definition[2] $definition[3] $blocked
        })
        $answer=Read-PcCategoryMenu 'Windows > Repair centre' $menu $state 'Administrator required. Repair order: RestoreHealth, review result, then SFC scannow.'
        if($null -eq $answer -or $answer.Trim() -in @('B','0')){return}
        $action=switch($answer.Trim()){'1'{'CheckHealth'} '2'{'ScanHealth'} '3'{'VerifyFiles'} '4'{'RestoreHealth'} '5'{'RepairFiles'}}
        if(-not $action){Write-Warning 'Choose a listed option.';continue}
        Clear-PcMenuScreen
        try{Invoke-PcWindowsRepair $action}catch{Write-Warning $_.Exception.Message}
        $null=Read-Host 'Enter to return'
    }
}
# END SYSTEM MAINTENANCE

# BEGIN MENU ENGINE
# Shared menu foundation. Returns a choice; never invokes an item's action.
function Test-PcMenuKeyboard {
    try{return $Host.Name -eq 'ConsoleHost' -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected}catch{return $false}
}
function Clear-PcMenuScreen {
    if(Test-PcMenuKeyboard){try{Clear-Host}catch{}}
}
function ConvertFrom-PcMenuKey($Key) {
    switch([string]$Key.Key){
        'UpArrow'{return 'Up'} 'DownArrow'{return 'Down'}
        'Q'{return 'Back'} 'Enter'{return 'Select'} 'Escape'{return 'Back'} 'Backspace'{return 'Back'}
        'PageUp'{return 'Previous'} 'PageDown'{return 'Next'}
        'Home'{return 'First'} 'End'{return 'Last'}
    }
    return [string]$Key.KeyChar
}
function Read-PcMenuKey { return [Console]::ReadKey($true) }
function Test-PcMenuQuitKey($Key) {
    return ($Key.Key -eq [ConsoleKey]::C -and ($Key.Modifiers -band [ConsoleModifiers]::Control) -ne 0)
}
function Write-PcMenuSelection([string]$Digits) {
    Write-Host ("`rSelection: {0,-10}" -f ($Digits+'_')) -NoNewline -ForegroundColor Cyan
}
function Read-PcMenuInput([bool]$Keyboard) {
    if(-not $Keyboard){$answer=Read-Host 'Number / Enter: select | Q/B/0: back | Ctrl+C: quit';if($answer -match '^(?i:q)$'){return 'Back'};return $answer}
    $digits=''
    Write-PcMenuSelection $digits
    try {
        while($true){
            $key=Read-PcMenuKey
            if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')}
            $value=ConvertFrom-PcMenuKey $key
            if($value -match '^\d$'){if($digits.Length -lt 9){$digits+=$value};Write-PcMenuSelection $digits;continue}
            if($value -eq 'Select' -and $digits.Length){return $digits}
            if($value -match '^[A-Za-z]$' -or $value -in @('Up','Down','Select','Back','Previous','Next','First','Last','f','r','b','n','p','a','c','l','e','d','m','x','s','t')){return $value}
        }
    } finally {Write-Host ''}
}
function Format-PcMenuText {
    param([AllowNull()][string]$Text,[int]$Width=100)
    $clean=($Text -replace '[\x00-\x1F\x7F]',' ')
    $Width=[math]::Max(4,$Width)
    if($clean.Length -le $Width){return $clean}
    $length=$Width-3
    if([char]::IsHighSurrogate($clean[$length-1])){$length--}
    return $clean.Substring(0,$length)+'...'
}
function Get-PcMenuHeading {
    param([string]$Title,[string]$Version=$script:PcToolkitVersion)
    if($Title -eq 'Windows'){return "WINDOWS TOOLKIT $Version"}
    if($Title.StartsWith('Windows > ')){$Title=$Title.Substring(10)}
    return "WINDOWS TOOLKIT $Version | $Title"
}
function Get-PcMenuPageSize {
    param([int]$WindowHeight,[ValidateRange(0,3)][int]$DetailLines=1,[ValidateRange(1,100)][int]$Maximum=100,[ValidateRange(0,2147483647)][int]$ExtraRows=0)
    # Header, filter, page/status lines, controls and selection prompt use about six rows.
    # Keep three additional rows for wrapping and terminal variance without wasting a third of the viewport.
    $reservedRows=9
    return [int][math]::Max(1,[math]::Min($Maximum,[math]::Floor(($WindowHeight-$reservedRows-$ExtraRows)/[double]($DetailLines+1))))
}
function Write-PcMenuSegments {
    param([object[]]$Segments,[string]$Prefix='',[int]$Width=100,[string]$FallbackColor='Gray')
    $cleanPrefix=($Prefix -replace '[\x00-\x1F\x7F]',' ')
    $cleanSegments=@(foreach($segment in $Segments){
        [pscustomobject]@{Text=([string]$segment.Text -replace '[\x00-\x1F\x7F]',' ');Color=$(if($segment.Color){[string]$segment.Color}else{$FallbackColor})}
    })
    $bounded=Format-PcMenuText ($cleanPrefix+(($cleanSegments | ForEach-Object Text) -join '')) $Width
    $prefixLength=[math]::Min($cleanPrefix.Length,$bounded.Length)
    if($prefixLength){Write-Host $bounded.Substring(0,$prefixLength) -NoNewline -ForegroundColor $FallbackColor}
    $offset=$prefixLength
    foreach($segment in $cleanSegments){
        if($offset -ge $bounded.Length){break}
        $count=[math]::Min($segment.Text.Length,$bounded.Length-$offset)
        if($count){Write-Host $bounded.Substring($offset,$count) -NoNewline -ForegroundColor $segment.Color;$offset+=$count}
    }
    if($offset -lt $bounded.Length){Write-Host $bounded.Substring($offset) -NoNewline -ForegroundColor $FallbackColor}
    Write-Host ''
}
function Test-PcMenuCursorControl {
    try{return -not [Console]::IsOutputRedirected -and [Console]::CursorTop -ge 0}catch{return $false}
}
function Get-PcMenuCursorTop { return [Console]::CursorTop }
function Set-PcMenuCursorPosition([int]$Left,[int]$Top) { [Console]::SetCursorPosition($Left,$Top) }
function Clear-PcMenuRegion {
    param([int]$Top,[int]$Lines,[int]$Width)
    for($line=0;$line -lt $Lines;$line++){
        Set-PcMenuCursorPosition 0 ($Top+$line)
        Write-Host (' '*$Width) -NoNewline
    }
}
function Write-PcMenuDisplayItem {
    param($Row,[string]$DisplayKey,[bool]$Selected,[int]$Width,[int]$DetailLines,[switch]$ExpandedPreview,[switch]$Compact)
    $marker=if($Selected){'>'}else{' '}
    $kind=if($Row.Kind){' ['+$Row.Kind+']'}else{''}
    $color=if($Row.DisabledReason){'DarkGray'}elseif($Selected){'Cyan'}else{'Gray'}
    if($Row.LabelParts -and -not $Row.DisabledReason){
        $labelParts=@($Row.LabelParts)
        if($kind){$labelParts+=@([pscustomobject]@{Text=$kind;Color=$color})}
        Write-PcMenuSegments $labelParts ('{0} [{1}] ' -f $marker,$DisplayKey) $Width $color
    }else{Write-Host (Format-PcMenuText ('{0} [{1}] {2}{3}' -f $marker,$DisplayKey,$Row.Label,$kind) $Width) -ForegroundColor $color}
    $detail=@()
    if(-not $Compact){$detail=@($Row.Detail | Select-Object -First $DetailLines)}
    if($ExpandedPreview -and $Selected -and $Row.SelectedDetail){$detail=@($Row.SelectedDetail | Select-Object -First 3)}
    if($Row.DisabledReason){$detail=@('UNAVAILABLE: '+$Row.DisabledReason)}
    if(-not $Compact -and -not $detail.Count){$detail=@('')}
    for($detailIndex=0;$detailIndex -lt $detail.Count;$detailIndex++){
        if($detailIndex -eq 0 -and $Row.DetailParts -and -not $Row.DisabledReason -and -not ($ExpandedPreview -and $Selected -and $Row.SelectedDetail)){
            Write-PcMenuSegments @($Row.DetailParts) '    ' $Width $color
        }else{Write-Host (Format-PcMenuText ('    '+$detail[$detailIndex]) $Width) -ForegroundColor $color}
    }
    return 1+$detail.Count
}
function Show-PcMenu {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Title,
        [object[]]$Items=@(),
        [string]$Version=$script:PcToolkitVersion,
        [string]$Description='',
        [string[]]$HeaderLines=@(),
        [hashtable]$State=@{},
        [switch]$Filterable,
        [switch]$Refreshable,
        [ValidateRange(1,100)][int]$PageSize=100,
        [switch]$Plain,
        [switch]$Compact,
        [string]$EmptyMessage='No matching items.',
        [hashtable]$Commands=@{},
        [ValidateRange(1,3)][int]$DetailLines=1,
        [switch]$ExpandedPreview
    )
    # Item contract: unique nonempty Id, Label; optional Kind, Detail, DisabledReason,
    # LabelParts and DetailParts arrays containing Text/Color objects.
    # Caller retains State and handles Select/Refresh/Back; no scriptblock is executed here.
    $ids=@{};$keys=@{};$displayKeys=@{};$ordinal=0
    foreach($item in $Items){
        if([string]::IsNullOrWhiteSpace([string]$item.Id) -or [string]::IsNullOrWhiteSpace([string]$item.Label)){throw 'Menu items require Id and Label.'}
        if($ids.ContainsKey([string]$item.Id)){throw "Duplicate menu item Id: $($item.Id)"}
        $ids[[string]$item.Id]=$true
        $ordinal++;$key=if($item.Key){[string]$item.Key}else{[string]$ordinal}
        if($key -notmatch '^(?:[1-9][0-9]*|[ACLED])$' -or $keys.ContainsKey($key)){throw "Invalid or duplicate menu key: $key"}
        $keys[$key]=[string]$item.Id;$displayKeys[[string]$item.Id]=$key
    }
    foreach($key in $Commands.Keys){if($key -notmatch '^[ACDEFGHIJKLMOQRSTUVWXYZ]$' -or $keys.ContainsKey($key) -or ($key -eq 'F' -and $Filterable)){throw "Invalid or conflicting menu command: $key"}}
    if(-not $State.ContainsKey('Filter')){$State.Filter=''}
    if(-not $State.ContainsKey('SelectedId')){$State.SelectedId=''}
    $keyboard=(-not $Plain -and (Test-PcMenuKeyboard));$notice=''
    while($true){
        $rows=@($Items | Where-Object {(-not $Filterable) -or (-not $State.Filter) -or (($_.Label+' '+($_.Detail -join ' ')+' '+$_.SearchText).IndexOf([string]$State.Filter,[StringComparison]::OrdinalIgnoreCase) -ge 0)})
        $selected=0
        for($i=0;$i -lt $rows.Count;$i++){if([string]$rows[$i].Id -eq $State.SelectedId){$selected=$i;break}}
        if($rows.Count){$State.SelectedId=[string]$rows[$selected].Id}
        $size=$PageSize;$width=100;$cursorControl=$false;$menuDetailLines=if($Compact){0}else{$DetailLines}
        # Reserve header/command rows before converting remaining rows to item slots.
        $extraRows=$HeaderLines.Count+$Commands.Count+[int][bool]$Description
        if($keyboard){
            try{$size=Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize $extraRows;$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1)}catch{}
            $cursorControl=Test-PcMenuCursorControl
            Clear-Host
        }
        $page=[int][math]::Floor($selected/[double]$size)
        Write-Host (Format-PcMenuText (Get-PcMenuHeading $Title $Version) $width) -ForegroundColor Cyan
        if($Description){Write-Host (Format-PcMenuText $Description $width)}
        foreach($line in $HeaderLines){Write-Host (Format-PcMenuText $line $width)}
        if($Filterable){Write-Host (Format-PcMenuText ('Filter: '+$State.Filter) $width)}
        if(-not $rows.Count){Write-Host $EmptyMessage}
        $rowTops=@{};$rowHeights=@{}
        for($i=$page*$size;$i -lt [math]::Min($rows.Count,($page+1)*$size);$i++){
            if($cursorControl){$rowTops[$i]=Get-PcMenuCursorTop}
            $rowHeights[$i]=Write-PcMenuDisplayItem $rows[$i] $displayKeys[[string]$rows[$i].Id] ($i -eq $selected) $width $menuDetailLines -ExpandedPreview:$ExpandedPreview -Compact:$Compact
        }
        Write-Host ("Page {0}/{1} | {2} items" -f ($page+1),[math]::Max(1,[math]::Ceiling($rows.Count/[double]$size)),$rows.Count)
        $footer=if($keyboard){'Arrows: select | Enter: open | Esc/Backspace/Q: back'}else{'Number/Enter: open | B/0: back'}
        if($rows.Count -gt $size){$footer+=' | N/P: pages'}
        if($Filterable){$footer+=' | F: filter'}
        if($Refreshable){$footer+=' | R: refresh'}
        Write-Host $footer
        foreach($commandKey in ($Commands.Keys | Sort-Object)){Write-Host (Format-PcMenuText ($commandKey+': '+$Commands[$commandKey]) $width)}
        if($notice){Write-Warning $notice;$notice=''}
        while($true){
            $promptTop=if($cursorControl){Get-PcMenuCursorTop}else{-1}
            $answer=Read-PcMenuInput $keyboard
            if($null -eq $answer){return [pscustomobject]@{Action='Back';Item=$null;State=$State}}
            $choice=$answer.Trim();$open=$false;$navigated=$false;$oldSelected=$selected
            if($Commands.ContainsKey($choice)){return [pscustomobject]@{Action='Command';Command=$choice.ToUpperInvariant();Item=$null;State=$State}}
            switch($choice.ToUpperInvariant()){
                {$_ -in @('BACK','B','Q','0')}{return [pscustomobject]@{Action='Back';Item=$null;State=$State}}
                'UP'{$selected=[math]::Max(0,$selected-1);$navigated=$true}
                'DOWN'{$selected=[math]::Min($rows.Count-1,$selected+1);$navigated=$true}
                'FIRST'{$selected=0;$navigated=$true} 'LAST'{$selected=$rows.Count-1;$navigated=$true}
                {$_ -in @('NEXT','N')}{$selected=[math]::Min($rows.Count-1,$selected+$size);$navigated=$true}
                {$_ -in @('PREVIOUS','P')}{$selected=[math]::Max(0,$selected-$size);$navigated=$true}
                'F'{
                    if($Filterable){$filter=Read-Host 'Filter contains [blank: all; B: cancel]';if($null -ne $filter -and $filter.Trim() -ne 'B'){$State.Filter=$filter}}
                    else{$notice='Filtering is not available in this menu.'}
                }
                'R'{if($Refreshable){return [pscustomobject]@{Action='Refresh';Item=$null;State=$State}}else{$notice='Refresh is not available in this menu.'}}
                {$_ -in @('SELECT','')}{$open=$true}
                default{
                    $match=-1
                    if($keys.ContainsKey($choice)){for($j=0;$j -lt $rows.Count;$j++){if([string]$rows[$j].Id -eq $keys[$choice]){$match=$j;break}}}
                    if($match -ge 0){$selected=$match;$open=$true}else{$notice='Choose a listed item or control.'}
                }
            }
            if($selected -ge 0 -and $selected -lt $rows.Count){
                $State.SelectedId=[string]$rows[$selected].Id
                if($open){
                    if($rows[$selected].DisabledReason){$notice=[string]$rows[$selected].DisabledReason}
                    else{return [pscustomobject]@{Action='Select';Item=$rows[$selected];State=$State}}
                }
            }
            if($navigated -and $rows.Count -and $selected -eq $oldSelected -and $cursorControl){
                try{Clear-PcMenuRegion $promptTop 2 $width;Set-PcMenuCursorPosition 0 $promptTop;continue}catch{$cursorControl=$false;break}
            }
            $newPage=if($rows.Count){[int][math]::Floor($selected/[double]$size)}else{0}
            $layoutMatches=$false
            if($cursorControl -and -not $ExpandedPreview -and $navigated -and $newPage -eq $page){
                try{$layoutMatches=([math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1) -eq $width -and (Get-PcMenuPageSize $Host.UI.RawUI.WindowSize.Height $menuDetailLines $PageSize $extraRows) -eq $size)}catch{}
            }
            if($layoutMatches){
                try{
                    foreach($rowIndex in @($oldSelected,$selected | Select-Object -Unique)){
                        Clear-PcMenuRegion $rowTops[$rowIndex] $rowHeights[$rowIndex] $width
                        Set-PcMenuCursorPosition 0 $rowTops[$rowIndex]
                        $null=Write-PcMenuDisplayItem $rows[$rowIndex] $displayKeys[[string]$rows[$rowIndex].Id] ($rowIndex -eq $selected) $width $menuDetailLines -Compact:$Compact
                    }
                    Clear-PcMenuRegion $promptTop 2 $width;Set-PcMenuCursorPosition 0 $promptTop
                    continue
                }catch{$cursorControl=$false}
            }
            break
        }
    }
}
function Confirm-PcMenuChange {
    param([Parameter(Mandatory=$true)][string]$Description)
    Write-Host $Description
    return ((Read-Host 'Apply this change? [y/N]') -match '^(?i:y|yes)$')
}

function New-PcMenuItem {
    param([string]$Key,[string]$Label,[string]$Kind='Menu',[string]$Detail='', [string]$DisabledReason='')
    [pscustomobject]@{Id=$Key;Key=$Key;Label=$Label;Kind=$Kind;Detail=$Detail;DisabledReason=$DisabledReason}
}
function Get-PcMainSummaryColor([string]$Text) {
    switch -Regex ($Text){
        '^(Device|Network):'{return 'Cyan'}
        '^Storage:'{return 'Green'}
        '^Resources:'{return 'Yellow'}
        '^(Security|Protection):'{return 'Magenta'}
        default{return 'White'}
    }
}
function Get-PcCategoryLayout {
    $size=$Host.UI.RawUI.WindowSize
    [pscustomobject]@{Width=[math]::Max(20,$size.Width-1);Height=$size.Height;Top=[Console]::WindowTop}
}
function Write-PcCategoryItem {
    param($Item,[bool]$Selected,[int]$Width,[switch]$NoNewline)
    $color=if($Selected){'Cyan'}elseif($item.DisabledReason){'DarkGray'}elseif($item.Kind -eq 'Change'){'Yellow'}else{'Gray'}
    $marker=if($Selected){'>'}else{' '}
    $label='{0} [{1}] {2}' -f $marker,$item.Key,$item.Label
    if($item.Kind -eq 'Change'){$label+=' [CHANGES SYSTEM]'}
    if($item.DisabledReason){$label+=' [UNAVAILABLE: '+$item.DisabledReason+']'}
    elseif(([string]($item.Detail -join ' ')) -match '(?i)\bPowerShell\s+(7(?:\.\d+)*)\+'){$label+=' - PowerShell '+$Matches[1]+'+'}
    Write-Host (Format-PcMenuText $label $Width).PadRight($Width) -ForegroundColor $color -NoNewline:$NoNewline
}
function Read-PcCategoryMenu {
    param([string]$Title,[object[]]$Items,[hashtable]$State,[string[]]$Description=@(),[switch]$Root,[string]$GroupBreakBefore='')
    $keyboard=Test-PcMenuKeyboard;$selected=0;$redraw=$true;$cursorControl=$false
    for($i=0;$i -lt $Items.Count;$i++){if($Items[$i].Id -eq $State.SelectedId){$selected=$i;break}}
    while($true){
        if($redraw){
            $width=120;$rowTops=@{};$layout=$null;$pageSize=[math]::Max(1,$Items.Count)
            $cursorControl=$keyboard -and (Test-PcMenuCursorControl)
            if($keyboard){Clear-Host;try{$layout=Get-PcCategoryLayout;$width=$layout.Width}catch{}}
            # The Windows root has a full system summary. Leave space for that
            # header, page status, controls and both prompt rows before drawing.
            if($keyboard -and $layout -and $layout.Height -gt 0){
                $descriptionRows=@($Description | Where-Object {$_}).Count
                $pageSize=[math]::Max(1,[math]::Min($Items.Count,$layout.Height-$descriptionRows-7-([int][bool]$GroupBreakBefore)))
            }
            $page=[int][math]::Floor($selected/[double]$pageSize)
            $pageStart=$page*$pageSize;$pageEnd=[math]::Min($Items.Count,$pageStart+$pageSize)
            Write-Host ("`n"+(Format-PcMenuText (Get-PcMenuHeading $Title) $width)) -ForegroundColor Cyan
            foreach($line in $Description){if($line){$descriptionColor=if($Root){Get-PcMainSummaryColor $line}else{'DarkGray'};Write-Host (Format-PcMenuText $line $width) -ForegroundColor $descriptionColor}}
            for($i=$pageStart;$i -lt $pageEnd;$i++){
                if($GroupBreakBefore -and $i -gt $pageStart -and $Items[$i].Key -eq $GroupBreakBefore){Write-Host ''}
                if($cursorControl){$rowTops[$i]=Get-PcMenuCursorTop}
                Write-PcCategoryItem $Items[$i] ($keyboard -and $i -eq $selected) $width
            }
            if($Items.Count -gt $pageSize){Write-Host (Format-PcMenuText ('Page {0}/{1} | PgUp/PgDn | Home/End' -f ($page+1),[math]::Ceiling($Items.Count/[double]$pageSize)) $width)}
            if($Root){
                if($keyboard){Write-Host (Format-PcMenuText 'Arrows + Enter or number + Enter | Ctrl+C: quit' $width)}
                else{Write-Host (Format-PcMenuText 'Number + Enter | Ctrl+C: quit' $width)}
            }elseif($keyboard){Write-Host (Format-PcMenuText 'Arrows + Enter or number + Enter | Esc/Backspace/Q/B/0: back' $width)}
            else{Write-Host (Format-PcMenuText 'Number + Enter | B / 0: back' $width)}
            $promptTop=if($cursorControl){Get-PcMenuCursorTop}else{-1}
            if($cursorControl){
                $previous=-1
                for($rowIndex=$pageStart;$rowIndex -lt $pageEnd;$rowIndex++){
                    $top=$rowTops[$rowIndex]
                    if($top -le $previous -or $top -lt $layout.Top -or $top -ge $promptTop){$cursorControl=$false};$previous=$top
                }
                if(-not $layout -or $layout.Height -le 0 -or $promptTop+2 -ge $layout.Top+$layout.Height){$cursorControl=$false}
            }
        }
        $redraw=$true
        $answer=Read-PcMenuInput $keyboard
        if($keyboard -and $layout){
            try{$current=Get-PcCategoryLayout;if($current.Width -ne $layout.Width -or $current.Height -ne $layout.Height -or $current.Top -ne $layout.Top){continue}}catch{$cursorControl=$false}
        }
        $oldSelected=$selected
        if($null -eq $answer){return 'B'}
        if($answer.Trim() -in @('Back','B','Q','0')){if($Root){continue};return 'B'}
        $item=$null
        switch($answer.Trim().ToUpperInvariant()){
            'UP'{$selected=[math]::Max(0,$selected-1)}
            'DOWN'{$selected=[math]::Min($Items.Count-1,$selected+1)}
            'FIRST'{$selected=0} 'LAST'{$selected=$Items.Count-1}
            'NEXT'{$selected=[math]::Min($Items.Count-1,$selected+$pageSize)}
            'PREVIOUS'{$selected=[math]::Max(0,$selected-$pageSize)}
            {$_ -in @('SELECT','')}{if($Items.Count){$item=$Items[$selected]}}
            default{$item=$Items | Where-Object Key -EQ $answer.Trim() | Select-Object -First 1;if(-not $item){Write-Warning 'Choose a listed number or shortcut.';Wait-PcMenuReturn}}
        }
        if($selected -ge 0 -and $selected -lt $Items.Count){$State.SelectedId=[string]$Items[$selected].Id}
        if(-not $item){
            if($cursorControl -and [int][math]::Floor($selected/[double]$pageSize) -eq $page -and $answer.Trim().ToUpperInvariant() -in @('UP','DOWN','FIRST','LAST','NEXT','PREVIOUS')){
                try{
                    foreach($index in @($oldSelected,$selected | Select-Object -Unique)){
                        if($index -ge 0 -and $index -lt $Items.Count){
                            Set-PcMenuCursorPosition 0 $rowTops[$index]
                            Write-PcCategoryItem $Items[$index] ($index -eq $selected) $width -NoNewline
                        }
                    }
                    Clear-PcMenuRegion $promptTop 2 $width
                    Set-PcMenuCursorPosition 0 $promptTop
                    $redraw=$false
                }catch{$cursorControl=$false}
            }
            continue
        }
        for($i=0;$i -lt $Items.Count;$i++){if($Items[$i].Id -eq $item.Id){$selected=$i;break}}
        $State.SelectedId=[string]$item.Id
        if($item.DisabledReason){Write-Warning $item.DisabledReason;Wait-PcMenuReturn;continue}
        $State.SelectedId=[string]$item.Id
        return [string]$item.Id
    }
}
function Wait-PcMenuReturn {
    if(Test-PcMenuKeyboard){$null=Read-Host 'Enter to return'}
}

function Show-PcListDetails {
    param($Row,[string]$Title='Details')
    Clear-PcMenuScreen
    Write-Host ("`n"+$Title) -ForegroundColor Cyan
    $Row | Format-List * | Out-Host
    while($true){
        Write-Host 'Enter / Esc / Backspace / B: back'
        $answer=Read-PcMenuInput (Test-PcMenuKeyboard)
        if($null -eq $answer -or $answer.Trim() -in @('','Select','Back','B','0')){return}
    }
}
# END MENU ENGINE

function Get-PcInternetPrivateIPv4 {
    try {
        $routes=@(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object {$_.State -ne 'Invalid'} | Sort-Object @{Expression={([int64]$_.RouteMetric)+([int64]$_.InterfaceMetric)}},InterfaceIndex)
        foreach($route in $routes){
            $addresses=@(Get-NetIPAddress -AddressFamily IPv4 -InterfaceIndex $route.InterfaceIndex -ErrorAction Stop | Where-Object {
                $_.IPAddress -and -not $_.SkipAsSource -and $_.AddressState -notin @('Tentative','Duplicate','Invalid') -and $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*'
            } | Sort-Object @{Expression={if($_.AddressState -eq 'Preferred'){0}else{1}}},IPAddress)
            if($addresses.Count){return [string]$addresses[0].IPAddress}
        }
    } catch {}

    $socket=$null
    try {
        # A connected UDP socket asks the Windows routing stack for the selected source
        # address without sending a packet.
        $socket=New-Object Net.Sockets.Socket ([Net.Sockets.AddressFamily]::InterNetwork),([Net.Sockets.SocketType]::Dgram),([Net.Sockets.ProtocolType]::Udp)
        $socket.Connect([Net.IPAddress]::Parse('1.1.1.1'),53)
        $address=[string]$socket.LocalEndPoint.Address
        if($address -and $address -notlike '127.*' -and $address -notlike '169.254.*'){return $address}
    } catch {} finally {if($socket){$socket.Dispose()}}
    return $null
}

function Get-PcSecurityHeader {
    $defender=$null
    try{if(Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue){$defender=Get-MpComputerStatus -ErrorAction Stop}}catch{}
    if($defender -and $defender.AntivirusEnabled -and $defender.RealTimeProtectionEnabled){
        $label='Microsoft Defender';if($defender.AMProductVersion){$label+=' '+[string]$defender.AMProductVersion}
        $label+=' | Real-time: On';if($defender.AntivirusSignatureVersion){$label+=' | Signatures: '+[string]$defender.AntivirusSignatureVersion}
        return $label
    }
    $providers=@()
    try{
        $registered=@(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -OperationTimeoutSec 3 -ErrorAction Stop | Where-Object {$_.displayName -and $_.displayName -notmatch 'Microsoft Defender|Windows Defender'})
        foreach($name in @($registered.displayName | Sort-Object -Unique)){
            $version=$null
            foreach($product in @($registered | Where-Object displayName -eq $name)){
                try{$version=(Get-Item -LiteralPath $product.pathToSignedProductExe -ErrorAction Stop).VersionInfo.ProductVersion}catch{}
                if($version){break}
            }
            $providers+=if($version){$name+' '+$version}else{$name}
        }
    }catch{}
    $mode=if($defender -and $defender.AMRunningMode){[string]$defender.AMRunningMode}elseif($defender){'Inactive'}else{'Unavailable'}
    if($providers.Count){return (($providers -join ', ')+' (registered) | Defender: '+$mode)}
    if($defender){
        $label='Microsoft Defender';if($defender.AMProductVersion){$label+=' '+[string]$defender.AMProductVersion}
        return ($label+' | Real-time: Off | Mode: '+$mode)
    }
    return 'Unavailable'
}

function ConvertFrom-PcDsRegStatus {
    param([AllowEmptyString()][string]$Text)
    $readValue={param([string]$Name)
        $match=[regex]::Match($Text,('(?im)^\s*'+[regex]::Escape($Name)+'\s*:\s*([^\r\n]+)'))
        if($match.Success){return $match.Groups[1].Value.Trim()}
        return 'Unavailable'
    }
    [pscustomobject]@{
        AzureAdJoined=& $readValue 'AzureAdJoined'
        WorkplaceJoined=& $readValue 'WorkplaceJoined'
        AzureAdPrt=& $readValue 'AzureAdPrt'
        DeviceAuthStatus=& $readValue 'DeviceAuthStatus'
    }
}

function Get-PcDeviceJoinHeader {
    $result=[pscustomobject]@{Entra='Unavailable';Prt='Unavailable';DeviceAuth='Unavailable'}
    try{
        $command=Get-Command dsregcmd.exe -ErrorAction SilentlyContinue
        if(-not $command){return $result}
        $text=& $command.Source /status 2>$null | Out-String
        $status=ConvertFrom-PcDsRegStatus $text
        $result=ConvertTo-PcDeviceJoinHeader $status
    }catch{}
    return $result
}

function ConvertTo-PcDeviceJoinHeader($Status) {
    # WorkplaceJoined is user-scoped registration and must not be presented as
    # Microsoft Entra device membership.
    [pscustomobject]@{
        Entra=if($Status.AzureAdJoined -eq 'YES'){'Joined'}elseif($Status.AzureAdJoined -eq 'NO'){'No'}else{'Unavailable'}
        Prt=if($Status.AzureAdPrt -eq 'YES'){'Yes'}elseif($Status.AzureAdPrt -eq 'NO'){'No'}else{'Unavailable'}
        DeviceAuth=$Status.DeviceAuthStatus
    }
}

function Get-PcNetworkPathHeader {
    $result=[ordered]@{Adapter='Unavailable';LinkSpeed='Unavailable';Gateway='Unavailable';Dns='Unavailable';Vpn='Unavailable';Proxy='Unavailable'}
    try{
        $routes=@(Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object {$_.State -ne 'Invalid'} | Sort-Object @{Expression={([int64]$_.RouteMetric)+([int64]$_.InterfaceMetric)}},InterfaceIndex)
        if($routes.Count){
            $index=[int]$routes[0].InterfaceIndex
            $adapter=Get-NetAdapter -InterfaceIndex $index -ErrorAction Stop
            if($adapter.Name){$result.Adapter=[string]$adapter.Name}
            if($adapter.LinkSpeed){$result.LinkSpeed=[string]$adapter.LinkSpeed}
            $description=([string]$adapter.Name+' '+[string]$adapter.InterfaceDescription)
            $result.Vpn=if($description -match '(?i)\b(VPN|WireGuard|OpenVPN|AnyConnect|GlobalProtect|Fortinet|TAP|TUN)\b'){'Yes'}else{'No'}
            try{
                $config=Get-NetIPConfiguration -InterfaceIndex $index -ErrorAction Stop
                if($config.IPv4DefaultGateway.NextHop){$result.Gateway=[string]$config.IPv4DefaultGateway.NextHop}
                $dns=@($config.DnsServer.ServerAddresses | Where-Object {$_})
                if($dns.Count){$result.Dns=$dns -join ','}
            }catch{}
        }
    }catch{}
    if($result.Adapter -eq 'Unavailable'){
        try{
            $privateIp=Get-PcInternetPrivateIPv4
            $interfaces=@([Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {$_.OperationalStatus -eq [Net.NetworkInformation.OperationalStatus]::Up})
            $selected=$interfaces | Where-Object {
                $properties=$_.GetIPProperties()
                @($properties.UnicastAddresses | Where-Object {[string]$_.Address -eq $privateIp}).Count -gt 0
            } | Select-Object -First 1
            if(-not $selected){$selected=$interfaces | Where-Object {@($_.GetIPProperties().GatewayAddresses | Where-Object {$_.Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork}).Count} | Select-Object -First 1}
            if($selected){
                $properties=$selected.GetIPProperties()
                $result.Adapter=[string]$selected.Name
                if([int64]$selected.Speed -gt 0){$result.LinkSpeed=if($selected.Speed -ge 1000000000){'{0:N1} Gbps' -f ($selected.Speed/1000000000)}else{'{0:N0} Mbps' -f ($selected.Speed/1000000)}}
                $gateway=@($properties.GatewayAddresses | Where-Object {$_.Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork} | Select-Object -First 1)
                if($gateway.Count){$result.Gateway=[string]$gateway[0].Address}
                $dns=@($properties.DnsAddresses | Where-Object {$_.AddressFamily -in @([Net.Sockets.AddressFamily]::InterNetwork,[Net.Sockets.AddressFamily]::InterNetworkV6)} | ForEach-Object {[string]$_})
                if($dns.Count){$result.Dns=$dns -join ','}
                $description=([string]$selected.Name+' '+[string]$selected.Description)
                $result.Vpn=if($selected.NetworkInterfaceType -in @([Net.NetworkInformation.NetworkInterfaceType]::Ppp,[Net.NetworkInformation.NetworkInterfaceType]::Tunnel) -or $description -match '(?i)\b(VPN|WireGuard|OpenVPN|AnyConnect|GlobalProtect|Fortinet|TAP|TUN)\b'){'Yes'}else{'No'}
            }
        }catch{}
    }
    try{
        $proxy=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        $result.Proxy=if([int]$proxy.ProxyEnable -eq 1){if($proxy.ProxyServer){'On ('+[string]$proxy.ProxyServer+')'}else{'On'}}else{'Off'}
    }catch{}
    [pscustomobject]$result
}

function Get-PcRestartHeader {
    try{
        $pending=(Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
            (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
        $rename=(Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
        if($pending -or $rename){return 'Yes'}
        return 'No'
    }catch{return 'Unavailable'}
}

function Get-PcProtectionHeader {
    $firewall='Unavailable';$bitLocker='Unavailable';$secureBoot='Unavailable';$tpm='Unavailable';$vbs='Unavailable'
    try{
        if(Get-Command Get-NetFirewallProfile -ErrorAction SilentlyContinue){
            $profiles=@(Get-NetFirewallProfile -ErrorAction Stop)
            $disabled=@($profiles | Where-Object {-not $_.Enabled})
            if($profiles.Count){$firewall=if($disabled.Count){'Review ('+(@($disabled.Name) -join ',')+' off)'}else{'On'}}
        }
    }catch{}
    try{
        if(Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue){
            $volume=Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction Stop
            $bitLocker=if([string]$volume.ProtectionStatus -eq 'On'){'On'}elseif($null -ne $volume.ProtectionStatus){'Off'}else{'Unavailable'}
        }
    }catch{}
    try{$secureBoot=if(Confirm-SecureBootUEFI -ErrorAction Stop){'On'}else{'Off'}}catch{}
    try{
        if(Get-Command Get-Tpm -ErrorAction SilentlyContinue){$chip=Get-Tpm -ErrorAction Stop;$tpm=if($chip.TpmPresent){if($chip.TpmReady){'Ready'}else{'Not ready'}}else{'Not present'}}
    }catch{}
    try{
        $guard=Get-CimInstance -Namespace 'root/Microsoft/Windows/DeviceGuard' -ClassName Win32_DeviceGuard -OperationTimeoutSec 3 -ErrorAction Stop
        $vbs=switch([int]$guard.VirtualizationBasedSecurityStatus){2{'Running'}1{'Enabled'}0{'Off'}default{'Unknown'}}
    }catch{}
    [pscustomobject]@{Firewall=$firewall;BitLocker=$bitLocker;SecureBoot=$secureBoot;Tpm=$tpm;Vbs=$vbs}
}

function Test-PcSystemSummaryCache($Summary,[string]$SchemaVersion='0.28.2') {
    return ($null -ne $Summary -and [string]$Summary.SchemaVersion -eq $SchemaVersion)
}

function Format-PcUptime([timespan]$Value) {
    if($Value.TotalSeconds -lt 0){return 'Unavailable'}
    if($Value.Days -gt 0){return ('{0}d {1:00}h {2:00}m' -f $Value.Days,$Value.Hours,$Value.Minutes)}
    if($Value.Hours -gt 0){return ('{0}h {1:00}m' -f $Value.Hours,$Value.Minutes)}
    return ('{0}m' -f [math]::Max(0,$Value.Minutes))
}

function Get-PcSystemSummary {
    $schemaVersion='0.28.2'
    if(Test-PcSystemSummaryCache $script:PcSystemSummary $schemaVersion){return $script:PcSystemSummary}

    $unavailable='Unavailable'
    $username=$unavailable;$groups=$unavailable;$privateIp=$unavailable;$publicIp=$unavailable
    $hostname=[Environment]::MachineName;$storage=$unavailable;$cpu=$unavailable;$ram=$unavailable;$osVersion=$unavailable;$securitySummary=$unavailable
    $userSid=$unavailable;$authenticationType=$unavailable;$administrator=$unavailable;$groupNames=@()
    $manufacturer=$unavailable;$model=$unavailable;$domain=$unavailable;$domainJoined=$unavailable
    $cpuCores=$unavailable;$logicalProcessors=$unavailable;$diskDetails=@();$osArchitecture=$unavailable;$lastBoot=$unavailable;$lastBootTime=$null;$uptime=$unavailable
    $runtime=('PowerShell '+$PSVersionTable.PSVersion+' '+$(if([Environment]::Is64BitProcess){'x64'}else{'x86'}))
    $storageFreePercent=$unavailable;$cpuLoad=$unavailable;$ramUsage=$unavailable;$restartPending=$unavailable
    $joinSummary=$unavailable;$entra='Unavailable';$prt='Unavailable';$networkPath=$null;$protection=$null

    try {
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        $username=[string]$identity.Name
        $userSid=[string]$identity.User.Value
        $authenticationType=[string]$identity.AuthenticationType
        $principal=New-Object Security.Principal.WindowsPrincipal($identity)
        $administrator=[string]($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))
        $groupNames=@(foreach($sid in $identity.Groups){try{$sid.Translate([Security.Principal.NTAccount]).Value}catch{[string]$sid.Value}}) | Sort-Object -Unique
        if($groupNames.Count){$groups=$groupNames -join ', '}
    } catch {
        if([Environment]::UserName){$username=[Environment]::UserName}
    }
    try {$selectedAddress=Get-PcInternetPrivateIPv4;if($selectedAddress){$privateIp=$selectedAddress}} catch {}
    try {
        $response=Invoke-RestMethod -UseBasicParsing -Uri 'https://api.ipify.org?format=json' -TimeoutSec 3 -ErrorAction Stop
        if($response.ip){$publicIp=[string]$response.ip}
    } catch {}
    try {
        $disks=@(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 3' -OperationTimeoutSec 5 -ErrorAction Stop | Where-Object Size)
        if($disks.Count){
            $total=($disks | Measure-Object Size -Sum).Sum;$free=($disks | Measure-Object FreeSpace -Sum).Sum
            $storageFreePercent=('{0:N1}%' -f (100*$free/$total))
            $storage=('{0:N1} GiB free / {1:N1} GiB ({2})' -f ($free/1GB),($total/1GB),$storageFreePercent)
            $diskDetails=@($disks | Sort-Object DeviceID | ForEach-Object {('{0} {1:N1} GiB free / {2:N1} GiB' -f $_.DeviceID,($_.FreeSpace/1GB),($_.Size/1GB))})
        }
    } catch {}
    try {
        $processors=@(Get-CimInstance Win32_Processor -OperationTimeoutSec 5 -ErrorAction Stop)
        if($processors.Count){
            $cpu=(@($processors.Name | ForEach-Object {$_.Trim()} | Sort-Object -Unique) -join ' + ')
            $cpuCores=[string](($processors | Measure-Object NumberOfCores -Sum).Sum)
            $logicalProcessors=[string](($processors | Measure-Object NumberOfLogicalProcessors -Sum).Sum)
            $loads=@($processors.LoadPercentage | Where-Object {$null -ne $_})
            if($loads.Count){$cpuLoad=('{0:N0}%' -f (($loads | Measure-Object -Average).Average))}
        }
    } catch {}
    try {
        $computer=Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop
        if($computer.TotalPhysicalMemory){$ram=('{0:N1} GiB' -f ($computer.TotalPhysicalMemory/1GB))}
        if($computer.Manufacturer){$manufacturer=[string]$computer.Manufacturer}
        if($computer.Model){$model=[string]$computer.Model}
        if($computer.Domain){$domain=[string]$computer.Domain}
        $domainJoined=[string][bool]$computer.PartOfDomain
        $joinSummary=if($computer.PartOfDomain){'AD: '+$domain}else{'Workgroup: '+$domain}
    } catch {}
    try {
        $os=Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5 -ErrorAction Stop
        $osVersion=('{0} {1} (build {2})' -f $os.Caption,$os.Version,$os.BuildNumber).Trim()
        if($os.OSArchitecture){$osArchitecture=[string]$os.OSArchitecture}
        if($os.TotalVisibleMemorySize){
            $usedKb=[double]$os.TotalVisibleMemorySize-[double]$os.FreePhysicalMemory
            $ramUsage=('{0:N1} / {1:N1} GiB used ({2:N1}%)' -f ($usedKb/1MB),([double]$os.TotalVisibleMemorySize/1MB),(100*$usedKb/[double]$os.TotalVisibleMemorySize))
        }
        if($os.LastBootUpTime){$lastBootTime=[datetime]$os.LastBootUpTime;$lastBoot=$lastBootTime.ToString('yyyy-MM-dd HH:mm:ss');$uptime=Format-PcUptime ((Get-Date)-$lastBootTime)}
    } catch {}
    try{$securitySummary=Get-PcSecurityHeader}catch{}
    try{$join=Get-PcDeviceJoinHeader;$entra=$join.Entra;$prt=$join.Prt}catch{}
    try{$networkPath=Get-PcNetworkPathHeader}catch{}
    try{$restartPending=Get-PcRestartHeader}catch{}
    try{$protection=Get-PcProtectionHeader}catch{}

    $script:PcSystemSummary=[pscustomobject]@{
        SchemaVersion=$schemaVersion
        Username=$username;Groups=$groups;Hostname=$hostname;PrivateIp=$privateIp;PublicIp=$publicIp
        Storage=$storage;Cpu=$cpu;Ram=$ram;OsVersion=$osVersion;SecuritySummary=$securitySummary
        UserSid=$userSid;AuthenticationType=$authenticationType;Administrator=$administrator;GroupNames=@($groupNames)
        Manufacturer=$manufacturer;Model=$model;Domain=$domain;DomainJoined=$domainJoined
        CpuCores=$cpuCores;LogicalProcessors=$logicalProcessors;DiskDetails=@($diskDetails)
        OsArchitecture=$osArchitecture;LastBoot=$lastBoot;LastBootTime=$lastBootTime;Uptime=$uptime
        Runtime=$runtime;StorageFreePercent=$storageFreePercent;CpuLoad=$cpuLoad;RamUsage=$ramUsage;RestartPending=$restartPending
        JoinSummary=$joinSummary;Entra=$entra;Prt=$prt;NetworkPath=$networkPath;Protection=$protection
    }
    return $script:PcSystemSummary
}

function Show-PcSystemDetails($Summary) {
    Clear-PcMenuScreen
    Write-Host "`nCOMPUTER AND USER DETAILS" -ForegroundColor Cyan
    Write-Host "`nUSER" -ForegroundColor Cyan
    Write-Host ('Name: '+$Summary.Username)
    Write-Host ('SID: '+$Summary.UserSid)
    Write-Host ('Authentication: '+$Summary.AuthenticationType)
    Write-Host ('Administrator token: '+$Summary.Administrator)
    Write-Host 'Groups:'
    if(@($Summary.GroupNames).Count){foreach($group in $Summary.GroupNames){Write-Host ('  '+$group)}}else{Write-Host ('  '+$Summary.Groups)}

    Write-Host "`nCOMPUTER" -ForegroundColor Cyan
    Write-Host ('Hostname: '+$Summary.Hostname)
    Write-Host ('Manufacturer: '+$Summary.Manufacturer)
    Write-Host ('Model: '+$Summary.Model)
    Write-Host ('Domain/workgroup: '+$Summary.Domain)
    Write-Host ('Domain joined: '+$Summary.DomainJoined)
    Write-Host ('Join summary: '+$Summary.JoinSummary)
    Write-Host ('Microsoft Entra: '+$Summary.Entra)
    Write-Host ('Primary Refresh Token: '+$Summary.Prt)

    Write-Host "`nNETWORK" -ForegroundColor Cyan
    Write-Host ('Internet-route private IPv4: '+$Summary.PrivateIp)
    Write-Host ('Public IP: '+$Summary.PublicIp)
    if($Summary.NetworkPath){
        Write-Host ('Active adapter: '+$Summary.NetworkPath.Adapter)
        Write-Host ('Link speed: '+$Summary.NetworkPath.LinkSpeed)
        Write-Host ('Default gateway: '+$Summary.NetworkPath.Gateway)
        Write-Host ('DNS servers: '+$Summary.NetworkPath.Dns)
        Write-Host ('VPN detected: '+$Summary.NetworkPath.Vpn)
        Write-Host ('User proxy: '+$Summary.NetworkPath.Proxy)
    }

    Write-Host "`nHARDWARE" -ForegroundColor Cyan
    Write-Host ('CPU: '+$Summary.Cpu)
    Write-Host ('Physical cores: '+$Summary.CpuCores)
    Write-Host ('Logical processors: '+$Summary.LogicalProcessors)
    Write-Host ('Physical RAM: '+$Summary.Ram)
    Write-Host ('Current CPU load: '+$Summary.CpuLoad)
    Write-Host ('Current RAM: '+$Summary.RamUsage)
    Write-Host 'Fixed storage:'
    if(@($Summary.DiskDetails).Count){foreach($disk in $Summary.DiskDetails){Write-Host ('  '+$disk)}}else{Write-Host ('  '+$Summary.Storage)}

    Write-Host "`nWINDOWS" -ForegroundColor Cyan
    Write-Host ('Version: '+$Summary.OsVersion)
    Write-Host ('Architecture: '+$Summary.OsArchitecture)
    Write-Host ('Last boot: '+$Summary.LastBoot)
    Write-Host ('Uptime: '+(Get-PcSummaryUptime $Summary))
    Write-Host ('Restart pending: '+$Summary.RestartPending)
    Write-Host ('PowerShell runtime: '+$Summary.Runtime)
    if($Summary.Protection){
        Write-Host "`nPROTECTION" -ForegroundColor Cyan
        Write-Host ('Firewall: '+$Summary.Protection.Firewall)
        Write-Host ('BitLocker OS volume: '+$Summary.Protection.BitLocker)
        Write-Host ('Secure Boot: '+$Summary.Protection.SecureBoot)
        Write-Host ('TPM: '+$Summary.Protection.Tpm)
        Write-Host ('VBS: '+$Summary.Protection.Vbs)
    }
    Write-Host "`nEnter / Esc / Backspace / B: back"
    if(Test-PcMenuKeyboard){
        while($true){
            $answer=ConvertFrom-PcMenuKey (Read-PcMenuKey)
            if($answer -in @('Select','Back','b','B')){return}
        }
    }
    $null=Read-Host 'Enter to return'
}

function Get-PcSummaryUptime($Summary) {
    if($Summary.LastBootTime){try{return Format-PcUptime ((Get-Date)-[datetime]$Summary.LastBootTime)}catch{}}
    return [string]$Summary.Uptime
}

function Format-PcSystemSummary($Summary) {
    $uptime=Get-PcSummaryUptime $Summary
    $admin=if([string]$Summary.Administrator -eq 'True'){'Yes'}elseif([string]$Summary.Administrator -eq 'False'){'No'}else{[string]$Summary.Administrator}
    $network=$Summary.NetworkPath
    $networkText=if($network){"$($network.Adapter) | $($network.LinkSpeed) | Private: $($Summary.PrivateIp) | Gateway: $($network.Gateway) | VPN: $($network.Vpn) | Public: $($Summary.PublicIp)"}else{"Private: $($Summary.PrivateIp) | Public: $($Summary.PublicIp)"}
    $protection=$Summary.Protection
    $protectionText=if($protection){"Firewall: $($protection.Firewall) | BitLocker: $($protection.BitLocker) | Secure Boot: $($protection.SecureBoot) | TPM: $($protection.Tpm) | VBS: $($protection.Vbs)"}else{'Unavailable'}
    @(
        "Identity: $($Summary.Username) | Admin: $admin | $($Summary.Runtime)"
        "Device: $($Summary.Hostname) | $($Summary.JoinSummary) | Entra: $($Summary.Entra) | PRT: $($Summary.Prt)"
        "Network: $networkText"
        "Storage: $($Summary.Storage) | CPU: $($Summary.Cpu) | RAM: $($Summary.Ram)"
        "Resources: CPU $($Summary.CpuLoad) | RAM $($Summary.RamUsage)"
        "OS: $($Summary.OsVersion) | Uptime: $uptime | Restart pending: $($Summary.RestartPending)"
        "Security: $($Summary.SecuritySummary)"
        "Protection: $protectionText"
    )
}

# BEGIN CERTIFICATE AND TLS DIAGNOSTICS
function Get-PcCertificateDnsNames($Certificate) {
    $names=New-Object 'Collections.Generic.List[string]'
    if($Certificate.PSObject.Properties['DnsNameList']){
        foreach($name in @($Certificate.DnsNameList)){
            $value=if($name.PSObject.Properties['Unicode']){[string]$name.Unicode}else{[string]$name}
            if($value -and -not $names.Contains($value)){$names.Add($value)}
        }
    }
    if(-not $names.Count){
        $simple=$Certificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::DnsName,$false)
        if($simple){$names.Add($simple)}
    }
    $names.ToArray()
}

function Get-PcCertificateEkus($Certificate) {
    $values=New-Object 'Collections.Generic.List[string]'
    foreach($extension in @($Certificate.Extensions)){
        if($extension.Oid.Value -ne '2.5.29.37'){continue}
        try{
            $eku=New-Object Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension($extension,$extension.Critical)
            foreach($oid in $eku.EnhancedKeyUsages){$values.Add($(if($oid.FriendlyName){$oid.FriendlyName}else{$oid.Value}))}
        }catch{$values.Add('Unreadable EKU extension')}
    }
    $values.ToArray()
}

function Get-PcCertificateKeyInfo($Certificate) {
    $algorithm=$Certificate.PublicKey.Oid.FriendlyName
    $size=$null
    try{$size=$Certificate.PublicKey.Key.KeySize}catch{}
    [pscustomobject]@{Algorithm=$algorithm;Size=$size}
}

function Get-PcCertificateAssessment($Certificate,[string]$Location,[string]$Store,[int]$WarningDays=30) {
    $now=Get-Date;$status='PASS';$findings=New-Object 'Collections.Generic.List[string]'
    if($Certificate.NotAfter -lt $now){$status='WARN';$findings.Add('Expired')}
    elseif($Certificate.NotBefore -gt $now){$status='WARN';$findings.Add('Not yet valid')}
    elseif($Certificate.NotAfter -le $now.AddDays($WarningDays)){$status='WARN';$findings.Add("Expires within $WarningDays days")}
    $key=Get-PcCertificateKeyInfo $Certificate
    if([string]$Certificate.SignatureAlgorithm.FriendlyName -match '(?i)md5|sha1'){
        if($status -eq 'PASS'){$status='REVIEW'};$findings.Add('Legacy signature algorithm')
    }
    if($key.Algorithm -match '(?i)RSA' -and $key.Size -and $key.Size -lt 2048){
        if($status -eq 'PASS'){$status='REVIEW'};$findings.Add('RSA key shorter than 2048 bits')
    }
    if($Store -in @('My','WebHosting') -and -not $Certificate.HasPrivateKey){
        if($status -eq 'PASS'){$status='REVIEW'};$findings.Add('No private key')
    }
    if($Store -in @('My','WebHosting') -and $Certificate.Subject -eq $Certificate.Issuer){
        if($status -eq 'PASS'){$status='REVIEW'};$findings.Add('Self-signed certificate in a leaf store')
    }
    $ekus=@(Get-PcCertificateEkus $Certificate)
    [pscustomobject]@{
        Status=$status;Location=$Location;Store=$Store;Subject=$Certificate.Subject
        DnsNames=@(Get-PcCertificateDnsNames $Certificate) -join ', '
        Issuer=$Certificate.Issuer;NotBefore=$Certificate.NotBefore;NotAfter=$Certificate.NotAfter
        DaysRemaining=[math]::Floor(($Certificate.NotAfter-$now).TotalDays);Thumbprint=$Certificate.Thumbprint
        HasPrivateKey=$Certificate.HasPrivateKey;KeyAlgorithm=$key.Algorithm;KeySize=$key.Size
        SignatureAlgorithm=$Certificate.SignatureAlgorithm.FriendlyName;EnhancedKeyUsage=$ekus -join ', '
        Finding=$(if($findings.Count){$findings -join '; '}else{'No issue found by the local metadata checks.'})
        Detail='Metadata assessment only. Application bindings, chain trust, revocation and private-key permissions are separate checks.'
    }
}

function Get-PcCertificateStoreItems([string]$Location,[string]$Store) {
    @(Get-ChildItem -LiteralPath ("Cert:\{0}\{1}" -f $Location,$Store) -ErrorAction Stop)
}

function Get-PcCertificateInventory {
    param([int]$WarningDays=30)
    foreach($location in @('LocalMachine','CurrentUser')){
        foreach($store in @('My','WebHosting')){
            try{
                foreach($certificate in @(Get-PcCertificateStoreItems $location $store)){
                    Get-PcCertificateAssessment $certificate $location $store $WarningDays
                }
            }catch{
                [pscustomobject]@{Status='UNAVAILABLE';Location=$location;Store=$store;Subject='Certificate store unavailable';Finding=$_.Exception.Message;Detail='The toolkit continued with the remaining stores.'}
            }
        }
    }
}

function Find-PcCertificate {
    param([Parameter(Mandatory=$true)][string]$Thumbprint)
    $normalized=($Thumbprint -replace '[^0-9a-fA-F]','').ToUpperInvariant()
    if(-not $normalized){throw 'Enter a certificate thumbprint.'}
    foreach($location in @('LocalMachine','CurrentUser')){
        foreach($store in @('My','WebHosting','CA','Root','TrustedPeople')){
            try{
                $match=Get-PcCertificateStoreItems $location $store | Where-Object {($_.Thumbprint -replace '\s','').ToUpperInvariant() -eq $normalized} | Select-Object -First 1
                if($match){return [pscustomobject]@{Certificate=$match;Location=$location;Store=$store}}
            }catch{}
        }
    }
    throw "Certificate $normalized was not found in the inspected user or computer stores."
}

function Get-PcCertificateFromInput([string]$InputValue) {
    $value=$InputValue.Trim()
    if(-not $value){throw 'Enter a certificate thumbprint or a .cer/.crt file path.'}
    if(Test-Path -LiteralPath $value -PathType Leaf){
        $full=[IO.Path]::GetFullPath($value)
        if([IO.Path]::GetExtension($full).ToLowerInvariant() -notin @('.cer','.crt','.der')){throw 'Only public .cer, .crt, or .der certificate files are accepted. PFX/private-key files are not loaded.'}
        $certificate=New-Object Security.Cryptography.X509Certificates.X509Certificate2($full)
        return [pscustomobject]@{Certificate=$certificate;Source=$full;Disposable=$true}
    }
    $found=Find-PcCertificate $value
    [pscustomobject]@{Certificate=$found.Certificate;Source=("{0}\{1}" -f $found.Location,$found.Store);Disposable=$false}
}

function Test-PcCertificateChain {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)]$Certificate,[switch]$OnlineRevocation,[string]$Source='Certificate')
    $chain=New-Object Security.Cryptography.X509Certificates.X509Chain
    try{
        $chain.ChainPolicy.RevocationMode=if($OnlineRevocation){[Security.Cryptography.X509Certificates.X509RevocationMode]::Online}else{[Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck}
        $chain.ChainPolicy.RevocationFlag=[Security.Cryptography.X509Certificates.X509RevocationFlag]::EntireChain
        $chain.ChainPolicy.VerificationFlags=[Security.Cryptography.X509Certificates.X509VerificationFlags]::NoFlag
        $chain.ChainPolicy.UrlRetrievalTimeout=[timespan]::FromSeconds(10)
        $valid=$chain.Build($Certificate)
        $overall=@($chain.ChainStatus | ForEach-Object {$_.Status.ToString()+': '+$_.StatusInformation.Trim()}) -join '; '
        if(-not $overall){$overall='Chain built successfully.'}
        $index=0
        foreach($element in @($chain.ChainElements)){
            $statuses=@($element.ChainElementStatus | ForEach-Object {$_.Status.ToString()+': '+$_.StatusInformation.Trim()}) -join '; '
            if(-not $statuses){$statuses='OK'}
            [pscustomobject]@{Status=$(if($valid){'PASS'}else{'WARN'});Source=$Source;Position=$index;Subject=$element.Certificate.Subject;Issuer=$element.Certificate.Issuer;NotAfter=$element.Certificate.NotAfter;Thumbprint=$element.Certificate.Thumbprint;ChainStatus=$statuses;RevocationMode=$chain.ChainPolicy.RevocationMode;Detail=$overall}
            $index++
        }
        if(-not $chain.ChainElements.Count){[pscustomobject]@{Status='WARN';Source=$Source;Position=0;Subject=$Certificate.Subject;Thumbprint=$Certificate.Thumbprint;ChainStatus=$overall;RevocationMode=$chain.ChainPolicy.RevocationMode;Detail='Windows returned no chain elements.'}}
    }finally{$chain.Dispose()}
}

function Invoke-PcCertificateChainPrompt {
    $inputValue=Read-PcInput 'Certificate thumbprint or .cer/.crt path'
    $online=(Read-PcInput 'Check revocation online? [y/N]') -match '^(?i:y|yes)$'
    $selected=Get-PcCertificateFromInput $inputValue
    try{Test-PcCertificateChain -Certificate $selected.Certificate -OnlineRevocation:$online -Source $selected.Source}
    finally{if($selected.Disposable){$selected.Certificate.Dispose()}}
}

function Connect-PcTcpClient([string]$HostName,[int]$Port,[int]$TimeoutMilliseconds) {
    $client=New-Object Net.Sockets.TcpClient
    $pending=$client.BeginConnect($HostName,$Port,$null,$null)
    try{
        if(-not $pending.AsyncWaitHandle.WaitOne($TimeoutMilliseconds)){$client.Dispose();throw "TCP connection timed out after $TimeoutMilliseconds ms."}
        try{$client.EndConnect($pending)}catch{$client.Dispose();throw}
    }finally{$pending.AsyncWaitHandle.Close()}
    $client
}

function Test-PcTlsEndpoint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$HostName,
        [ValidateRange(1,65535)][int]$Port=443,
        [ValidateSet('SystemDefault','Tls12','Tls11','Tls')][string]$Protocol='SystemDefault',
        [ValidateRange(1000,30000)][int]$TimeoutMilliseconds=8000,
        [switch]$OnlineRevocation
    )
    $dnsTask=[Net.Dns]::GetHostAddressesAsync($HostName)
    if(-not $dnsTask.Wait($TimeoutMilliseconds)){throw "DNS resolution timed out after $TimeoutMilliseconds ms."}
    $addresses=@($dnsTask.Result | ForEach-Object {$_.IPAddressToString})
    if(-not $addresses.Count){throw "DNS returned no addresses for $HostName."}
    $watch=[Diagnostics.Stopwatch]::StartNew();$client=$null;$stream=$null;$remote=$null;$policyErrors=$null
    try{
        $client=Connect-PcTcpClient $HostName $Port $TimeoutMilliseconds;$tcpMs=$watch.ElapsedMilliseconds;$watch.Restart()
        $client.ReceiveTimeout=$TimeoutMilliseconds;$client.SendTimeout=$TimeoutMilliseconds
        $callback=[Net.Security.RemoteCertificateValidationCallback]{param($sender,$certificate,$chain,$errors)$script:PcTlsRemoteCertificateBytes=$certificate.GetRawCertData();$script:PcTlsPolicyErrors=$errors;return $true}
        $script:PcTlsRemoteCertificateBytes=$null;$script:PcTlsPolicyErrors=$null
        $stream=New-Object Net.Security.SslStream($client.GetStream(),$false,$callback)
        $stream.ReadTimeout=$TimeoutMilliseconds;$stream.WriteTimeout=$TimeoutMilliseconds
        $requested=switch($Protocol){'Tls12'{[Security.Authentication.SslProtocols]::Tls12}'Tls11'{[Security.Authentication.SslProtocols]::Tls11}'Tls'{[Security.Authentication.SslProtocols]::Tls}default{[Security.Authentication.SslProtocols]::None}}
        $stream.AuthenticateAsClient($HostName,$null,$requested,$false);$tlsMs=$watch.ElapsedMilliseconds
        if(-not $script:PcTlsRemoteCertificateBytes){throw 'The peer did not present a certificate.'}
        $remote=New-Object Security.Cryptography.X509Certificates.X509Certificate2(,$script:PcTlsRemoteCertificateBytes)
        $policyErrors=[string]$script:PcTlsPolicyErrors
        $chainRows=@(Test-PcCertificateChain -Certificate $remote -OnlineRevocation:$OnlineRevocation -Source ("{0}:{1}" -f $HostName,$Port))
        $chainValid=-not @($chainRows | Where-Object Status -ne 'PASS').Count
        $status=if($policyErrors -eq 'None' -and $chainValid -and $remote.NotBefore -le (Get-Date) -and $remote.NotAfter -ge (Get-Date)){'PASS'}else{'WARN'}
        [pscustomobject]@{
            Status=$status;Host=$HostName;Port=$Port;Addresses=$addresses -join ', ';RequestedProtocol=$Protocol
            NegotiatedProtocol=$stream.SslProtocol;Cipher=$stream.CipherAlgorithm;CipherStrength=$stream.CipherStrength
            Hash=$stream.HashAlgorithm;HashStrength=$stream.HashStrength;KeyExchange=$stream.KeyExchangeAlgorithm;KeyExchangeStrength=$stream.KeyExchangeStrength
            TcpMilliseconds=$tcpMs;TlsMilliseconds=$tlsMs;Subject=$remote.Subject;DnsNames=@(Get-PcCertificateDnsNames $remote) -join ', '
            Issuer=$remote.Issuer;NotBefore=$remote.NotBefore;NotAfter=$remote.NotAfter;Thumbprint=$remote.Thumbprint
            PolicyErrors=$policyErrors;ChainStatus=($chainRows | Select-Object -ExpandProperty Detail -First 1)
            Detail='The diagnostic accepted the presented certificate only to inspect it and sent no application data. PolicyErrors and ChainStatus remain authoritative findings.'
        }
    }finally{
        $script:PcTlsRemoteCertificateBytes=$null;$script:PcTlsPolicyErrors=$null
        if($remote){$remote.Dispose()};if($stream){$stream.Dispose()};if($client){$client.Dispose()}
    }
}

function Invoke-PcTlsEndpointPrompt {
    $hostName=(Read-PcInput 'TLS host name').Trim();if(-not $hostName){throw 'Enter a TLS host name.'}
    $portText=(Read-PcInput 'Port [443]').Trim();$port=443
    if($portText -and (-not [int]::TryParse($portText,[ref]$port) -or $port -lt 1 -or $port -gt 65535)){throw 'Port must be from 1 to 65535.'}
    $protocolText=(Read-PcInput 'Protocol: system, tls12, tls11 or tls [system]').Trim().ToLowerInvariant()
    $protocol=switch($protocolText){'tls12'{'Tls12'}'tls11'{'Tls11'}'tls'{'Tls'}default{'SystemDefault'}}
    $online=(Read-PcInput 'Check certificate revocation online? [y/N]') -match '^(?i:y|yes)$'
    Test-PcTlsEndpoint -HostName $hostName -Port $port -Protocol $protocol -OnlineRevocation:$online
}

function Invoke-PcNetshHttp([string[]]$Arguments) {
    $output=@(& netsh.exe @Arguments 2>&1);$exit=$LASTEXITCODE
    [pscustomobject]@{ExitCode=$exit;Output=@($output | ForEach-Object {[string]$_})}
}

function ConvertFrom-PcHttpSslBindingText([string[]]$Lines) {
    $rows=New-Object 'Collections.Generic.List[object]';$current=$null
    foreach($line in $Lines){
        if($line -match '^\s*(IP:port|Hostname:port|Central Certificate Store)\s*:\s*(.+?)\s*$'){
            if($current){$rows.Add([pscustomobject]$current)}
            $current=[ordered]@{Binding=$Matches[2].Trim();BindingType=$Matches[1];CertificateHash='';CertificateStore='';ApplicationId='';Raw=New-Object 'Collections.Generic.List[string]'}
        }
        if($current){
            $current.Raw.Add($line.Trim())
            if($line -match '^\s*Certificate Hash\s*:\s*(.+?)\s*$'){$current.CertificateHash=($Matches[1] -replace '\s','')}
            elseif($line -match '^\s*Certificate Store Name\s*:\s*(.+?)\s*$'){$current.CertificateStore=$Matches[1].Trim()}
            elseif($line -match '^\s*Application ID\s*:\s*(.+?)\s*$'){$current.ApplicationId=$Matches[1].Trim()}
        }
    }
    if($current){$rows.Add([pscustomobject]$current)}
    $rows.ToArray()
}

function Get-PcHttpSslBindings {
    $result=Invoke-PcNetshHttp @('http','show','sslcert')
    if($result.ExitCode -ne 0){throw ('netsh http show sslcert failed: '+($result.Output -join ' '))}
    $bindings=@(ConvertFrom-PcHttpSslBindingText $result.Output)
    if(-not $bindings.Count){return [pscustomobject]@{Status='INFO';Binding='None found';Finding='No parseable HTTP.sys SSL bindings were returned.';Detail=($result.Output -join "`n")}}
    foreach($binding in $bindings){
        $status='PASS';$finding='Binding certificate found.';$certificate=$null
        if(-not $binding.CertificateHash){$status='WARN';$finding='Binding has no certificate hash.'}
        else{
            $store=if($binding.CertificateStore){$binding.CertificateStore}else{'My'}
            try{$certificate=Get-PcCertificateStoreItems LocalMachine $store | Where-Object {($_.Thumbprint -replace '\s','') -eq ($binding.CertificateHash -replace '\s','')} | Select-Object -First 1}catch{}
            if(-not $certificate){$status='WARN';$finding="Certificate was not found in LocalMachine\$store."}
            elseif($certificate.NotAfter -lt (Get-Date)){$status='WARN';$finding='Bound certificate is expired.'}
            elseif($certificate.NotAfter -le (Get-Date).AddDays(30)){$status='WARN';$finding='Bound certificate expires within 30 days.'}
            elseif(-not $certificate.HasPrivateKey){$status='WARN';$finding='Bound certificate has no accessible private-key association.'}
        }
        [pscustomobject]@{Status=$status;Binding=$binding.Binding;BindingType=$binding.BindingType;ApplicationId=$binding.ApplicationId;CertificateStore=$(if($binding.CertificateStore){$binding.CertificateStore}else{'My'});CertificateHash=$binding.CertificateHash;Subject=$(if($certificate){$certificate.Subject}else{$null});NotAfter=$(if($certificate){$certificate.NotAfter}else{$null});Finding=$finding;Detail=($binding.Raw -join '; ')}
    }
}

function Get-PcCertificateEventSummary {
    param([int]$Hours=168)
    $events=@(Get-PcEventRecords -LogName System -Hours $Hours -Provider Schannel -Limit 100)
    if(-not $events.Count){return [pscustomobject]@{Status='PASS';Log='System';Provider='Schannel';Count=0;Finding="No Schannel events were found in the last $Hours hours.";Detail='Event logging level and log retention affect this result.'}}
    [pscustomobject]@{Status='REVIEW';Log='System';Provider='Schannel';Count=$events.Count;Finding="Schannel events found in the last $Hours hours.";Recent=($events | Select-Object -First 5 | ForEach-Object {"$($_.Time): $($_.Id) $($_.Message)"}) -join "`n";Detail='Historical events are evidence to inspect, not proof of a current fault.'}
}

function Get-PcCertificateReadiness {
    $rows=New-Object 'Collections.Generic.List[object]'
    $certificates=@(Get-PcCertificateInventory)
    $attention=@($certificates | Where-Object Status -in @('WARN','REVIEW','UNAVAILABLE'))
    $rows.Add([pscustomobject]@{Status=$(if(@($certificates|Where-Object Status -eq 'WARN').Count){'WARN'}elseif($attention.Count){'REVIEW'}else{'PASS'});Check='Local certificate metadata';Finding=$(if($attention.Count){"$($attention.Count) certificate/store findings need review."}else{"$($certificates.Count) certificates checked; no metadata finding."});Detail=($attention | Select-Object -First 10 | ForEach-Object {"$($_.Location)\$($_.Store) $($_.Subject): $($_.Finding)"}) -join "`n"})
    try{
        $bindings=@(Get-PcHttpSslBindings);$bindingAttention=@($bindings|Where-Object Status -in @('WARN','REVIEW','UNAVAILABLE'))
        $rows.Add([pscustomobject]@{Status=$(if(@($bindings|Where-Object Status -eq 'WARN').Count){'WARN'}elseif($bindingAttention.Count){'REVIEW'}else{'PASS'});Check='HTTP.sys SSL bindings';Finding=$(if($bindingAttention.Count){"$($bindingAttention.Count) binding findings need review."}else{"$($bindings.Count) binding results checked."});Detail=($bindingAttention|ForEach-Object{"$($_.Binding): $($_.Finding)"}) -join "`n"})
    }catch{$rows.Add([pscustomobject]@{Status='UNAVAILABLE';Check='HTTP.sys SSL bindings';Finding=$_.Exception.Message;Detail='The readiness check continued.'})}
    try{$rows.Add((Get-PcCertificateEventSummary))}catch{$rows.Add([pscustomobject]@{Status='UNAVAILABLE';Check='Recent Schannel events';Finding=$_.Exception.Message;Detail='The readiness check continued.'})}
    $rows.ToArray()
}

function Get-PcCertificateChecks {
    @(
        [pscustomobject]@{Key='1';Id='cert-inventory';Name='Local certificate health';MinPS='5.0';Commands=@('Get-ChildItem');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcCertificateInventory}}
        [pscustomobject]@{Key='2';Id='tls-endpoint';Name='Remote TLS endpoint test';MinPS='5.0';Commands=@();Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Invoke-PcTlsEndpointPrompt}}
        [pscustomobject]@{Key='3';Id='cert-chain';Name='Certificate chain validator';MinPS='5.0';Commands=@('Get-ChildItem');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Invoke-PcCertificateChainPrompt}}
        [pscustomobject]@{Key='4';Id='http-ssl-bindings';Name='HTTP.sys SSL binding audit';MinPS='5.0';Commands=@('netsh.exe');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcHttpSslBindings}}
        [pscustomobject]@{Key='5';Id='cert-readiness';Name='Certificate readiness summary';MinPS='5.0';Commands=@('Get-ChildItem','netsh.exe','Get-WinEvent');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcCertificateReadiness}}
        [pscustomobject]@{Key='6';Id='schannel-summary';Name='Recent Schannel event summary';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcCertificateEventSummary}}
        [pscustomobject]@{Key='7';Id='capi2-events';Name='CAPI2 certificate event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Microsoft-Windows-CAPI2/Operational'}}
        [pscustomobject]@{Key='8';Id='cert-lifecycle-system';Name='Machine certificate lifecycle events';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Microsoft-Windows-CertificateServicesClient-Lifecycle-System/Operational'}}
        [pscustomobject]@{Key='9';Id='cert-lifecycle-user';Name='User certificate lifecycle events';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Microsoft-Windows-CertificateServicesClient-Lifecycle-User/Operational'}}
    )
}

function Start-PcCertificateMenu { Start-PcDiagnosticMenu 'Windows > Certificates and TLS' @(Get-PcCertificateChecks) }
# END CERTIFICATE AND TLS DIAGNOSTICS


function Get-PcDefenderStatus {
    $status=Get-MpComputerStatus -ErrorAction Stop
    [pscustomobject]@{
        Test='Microsoft Defender status';Status=$(if($status.AntivirusEnabled -and $status.RealTimeProtectionEnabled){'PASS'}else{'WARN'})
        AntivirusEnabled=$status.AntivirusEnabled;AntispywareEnabled=$status.AntispywareEnabled;AMServiceEnabled=$status.AMServiceEnabled
        RealTimeProtectionEnabled=$status.RealTimeProtectionEnabled;BehaviorMonitorEnabled=$status.BehaviorMonitorEnabled;IoavProtectionEnabled=$status.IoavProtectionEnabled
        NetworkInspectionEnabled=$status.NISEnabled;TamperProtected=$status.IsTamperProtected;EngineVersion=$status.AMEngineVersion
        ProductVersion=$status.AMProductVersion;AntivirusSignatureVersion=$status.AntivirusSignatureVersion;AntivirusSignatureUpdated=$status.AntivirusSignatureLastUpdated
        QuickScanAgeDays=$status.QuickScanAge;QuickScanEnd=$status.QuickScanEndTime;FullScanAgeDays=$status.FullScanAge;FullScanEnd=$status.FullScanEndTime
        Detail='Status reported by the local Defender provider. Another registered antivirus product can legitimately place Defender in passive mode.'
    }
}

function Get-PcDefenderDetections {
    $detections=@(Get-MpThreatDetection -ErrorAction Stop | Sort-Object InitialDetectionTime -Descending | Select-Object -First 50)
    if(-not $detections.Count){return [pscustomobject]@{Test='Defender detections';Status='PASS';Detail='No active or past detections were returned by Microsoft Defender.'}}
    foreach($detection in $detections){
        [pscustomobject]@{Test='Defender detection';Status='WARN';InitialDetection=$detection.InitialDetectionTime;LastThreatStatusChange=$detection.LastThreatStatusChangeTime;ThreatId=$detection.ThreatID;ThreatStatusId=$detection.ThreatStatusID;ActionSuccess=$detection.ActionSuccess;Resources=@($detection.Resources) -join '; ';Detail='Detection history does not by itself prove that a threat remains active.'}
    }
}

function Get-PcAntivirusProviders {
    $products=@(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction Stop)
    if(-not $products.Count){return [pscustomobject]@{Test='Registered antivirus';Status='WARN';Detail='Windows Security Center reported no antivirus products. This namespace may be unavailable on Windows Server.'}}
    foreach($product in $products){[pscustomobject]@{Test='Registered antivirus';Status='INFO';Name=$product.displayName;ProductState=('0x{0:X6}' -f [int]$product.productState);ProductPath=$product.pathToSignedProductExe;ReportingPath=$product.pathToSignedReportingExe;Timestamp=$product.timestamp;Detail='ProductState is provider-defined Security Center metadata; use the product status command for authoritative protection state.'}}
}

function Get-PcPlatformSecurity {
    try{
        $tpm=Get-Tpm -ErrorAction Stop
        [pscustomobject]@{Test='TPM';Status=$(if($tpm.TpmPresent -and $tpm.TpmReady){'PASS'}else{'WARN'});Present=$tpm.TpmPresent;Ready=$tpm.TpmReady;Enabled=$tpm.TpmEnabled;Activated=$tpm.TpmActivated;Owned=$tpm.TpmOwned;ManufacturerVersion=$tpm.ManufacturerVersion;Detail='TPM state only; no ownership, provisioning, or clearing operation is performed.'}
    }catch{[pscustomobject]@{Test='TPM';Status='WARN';Detail=$_.Exception.Message}}
    try{
        $enabled=Confirm-SecureBootUEFI -ErrorAction Stop
        [pscustomobject]@{Test='Secure Boot';Status=$(if($enabled){'PASS'}else{'WARN'});Enabled=[bool]$enabled;Detail='Firmware Secure Boot state; no firmware setting is changed.'}
    }catch{[pscustomobject]@{Test='Secure Boot';Status='WARN';Detail=$_.Exception.Message}}
}

function Get-PcDeviceGuardStatus {
    $guard=Get-CimInstance -Namespace 'root/Microsoft/Windows/DeviceGuard' -ClassName Win32_DeviceGuard -ErrorAction Stop
    $vbs=@('Disabled','Enabled but not running','Running')
    $vbsCode=[int]$guard.VirtualizationBasedSecurityStatus
    $vbsLabel=if($vbsCode -ge 0 -and $vbsCode -lt $vbs.Count){$vbs[$vbsCode]}else{'Unknown'}
    [pscustomobject]@{Test='VBS / Device Guard';Status=$(if([int]$guard.VirtualizationBasedSecurityStatus -eq 2){'PASS'}else{'REVIEW'});VirtualizationBasedSecurity=$vbsLabel;SecurityServicesConfigured=@($guard.SecurityServicesConfigured) -join ',';SecurityServicesRunning=@($guard.SecurityServicesRunning) -join ',';CodeIntegrityPolicyEnforcementStatus=$guard.CodeIntegrityPolicyEnforcementStatus;UserModeCodeIntegrityPolicyEnforcementStatus=$guard.UserModeCodeIntegrityPolicyEnforcementStatus;Detail='Numeric service identifiers are preserved because configured protections vary by Windows edition and policy.'}
}

function Get-PcBitLockerStatus {
    foreach($volume in @(Get-BitLockerVolume -ErrorAction Stop)){
        [pscustomobject]@{Test='BitLocker';Status=$(if([string]$volume.ProtectionStatus -eq 'On'){'PASS'}else{'REVIEW'});MountPoint=$volume.MountPoint;VolumeType=$volume.VolumeType;VolumeStatus=$volume.VolumeStatus;ProtectionStatus=$volume.ProtectionStatus;EncryptionMethod=$volume.EncryptionMethod;EncryptionPercentage=$volume.EncryptionPercentage;LockStatus=$volume.LockStatus;AutoUnlockEnabled=$volume.AutoUnlockEnabled;Detail='Recovery keys and key-protector material are not displayed.'}
    }
}

# BEGIN NPS AUDIT
# System NPS audit subcategory only; no category-wide backup/restore or NPS accounting changes.
function Get-PcNpsAuditGuid { '{0CCE9243-69AE-11D9-BED3-505054503030}' }
function Get-PcNpsAuditExecutable {
 $system=if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){'Sysnative'}else{'System32'}
 $path=Join-Path $env:windir ($system+'\auditpol.exe')
 if(-not [IO.File]::Exists($path)){throw 'Built-in auditpol.exe was not found.'}
 $path
}
function Invoke-PcNpsAuditPol {
 param([ValidateSet('Get','Set')][string]$Operation,[ValidateRange(0,3)][int]$Value=0)
 $subcategory='/subcategory:'+(Get-PcNpsAuditGuid)
 $arguments=if($Operation -eq 'Get'){@('/get',$subcategory,'/r')}else{@('/set',$subcategory,('/success:'+$(if($Value -band 1){'enable'}else{'disable'})),('/failure:'+$(if($Value -band 2){'enable'}else{'disable'})))}
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=Get-PcNpsAuditExecutable;$info.Arguments=$arguments -join ' ';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 try{$info.StandardOutputEncoding=[Console]::OutputEncoding;$info.StandardErrorEncoding=[Console]::OutputEncoding}catch{}
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false
 try{
  $null=$process.Start();$started=$true;$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync()
  if(-not $process.WaitForExit(20000)){try{$process.Kill();$null=$process.WaitForExit(2000)}catch{};throw 'auditpol timed out. Policy state may be uncertain; query it again before taking further action.'}
  [pscustomobject]@{ExitCode=$process.ExitCode;Arguments=$arguments;Output=($stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()).Trim()}
 }finally{if($started -and -not $process.HasExited){try{$process.Kill()}catch{}};$process.Dispose()}
}
function Get-PcNpsAuditFlags {
 if(-not ('D0xd.NpsAuditNative' -as [type])){
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace D0xd {
 public static class NpsAuditNative {
  [StructLayout(LayoutKind.Sequential)] struct Policy { public Guid Subcategory; public uint Flags; public Guid Category; }
  [DllImport("advapi32.dll", SetLastError=true)] [return:MarshalAs(UnmanagedType.U1)]
  static extern bool AuditQuerySystemPolicy(ref Guid subcategory, uint count, out IntPtr policy);
  [DllImport("advapi32.dll")] static extern void AuditFree(IntPtr buffer);
  public static int Query(Guid subcategory) {
   IntPtr buffer;
   if(!AuditQuerySystemPolicy(ref subcategory, 1, out buffer)) throw new Win32Exception(Marshal.GetLastWin32Error());
   try {
    Policy value=(Policy)Marshal.PtrToStructure(buffer, typeof(Policy));
    if(value.Subcategory!=subcategory) throw new InvalidOperationException("Unexpected audit subcategory returned.");
    // POLICY_AUDIT_EVENT_NONE is 4; 0 also has no enabled flags. Reject undefined combinations.
    if(value.Flags>4) throw new InvalidOperationException("Unexpected native audit flags.");
    return value.Flags==4 ? 0 : (int)value.Flags;
   } finally { AuditFree(buffer); }
  }
 }
}
'@
 }
 [D0xd.NpsAuditNative]::Query([guid](Get-PcNpsAuditGuid))
}
function ConvertFrom-PcNpsAuditReport([string]$Text,[int]$Flags=-1) {
 if($Flags -notin @(0,1,2,3)){throw 'Exact native NPS audit flags are required.'}
 # /get /r has six CSV columns with translated labels, not numeric flags.
 # Use its fixed GUID for identity/name and AuditQuerySystemPolicy for exact flags.
 $clean=$Text.Replace([string][char]0,'').Trim([char[]]@([char]0xFEFF,[char]0xFFFD,[char]32,[char]13,[char]10))
 $rows=@($clean|ConvertFrom-Csv -ErrorAction Stop);$matching=New-Object 'Collections.Generic.List[object]';$wanted=[guid](Get-PcNpsAuditGuid)
 foreach($row in $rows){
  $values=@($row.PSObject.Properties|ForEach-Object {[string]$_.Value});$hasGuid=$false
  foreach($cell in $values){$id=[guid]::Empty;if([guid]::TryParse($cell.Trim(),[ref]$id) -and $id -eq $wanted){$hasGuid=$true;break}}
  if(-not $hasGuid){continue}
  if($values.Count -ne 6 -or $values[3].Trim() -ne (Get-PcNpsAuditGuid)){throw 'Unexpected auditpol report format; no audit setting will be guessed.'}
  $number=$Flags
  $matching.Add([pscustomobject]@{Guid=(Get-PcNpsAuditGuid);Value=$number;Success=([bool]($number -band 1));Failure=([bool]($number -band 2));NativeName=$values[2];QueriedUtc=[datetime]::UtcNow.ToString('o')})
 }
 if($matching.Count -ne 1){throw 'Expected exactly one NPS system-policy row; query was unavailable or ambiguous.'}
 $matching[0]
}
function Get-PcNpsAuditPolicy {
 $result=Invoke-PcNpsAuditPol Get
 if($result.ExitCode -ne 0){throw ('auditpol query failed ('+$result.ExitCode+'): '+$result.Output)}
 $flags=Get-PcNpsAuditFlags
 $policy=ConvertFrom-PcNpsAuditReport $result.Output $flags
 $policy|Add-Member NoteProperty NativeOutput $result.Output
 $policy
}
function Get-PcNpsMachineIdentity {
 $guid=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid -ErrorAction Stop).MachineGuid
 if([string]::IsNullOrWhiteSpace($guid)){throw 'Machine identity unavailable; no policy change will be made.'}
 [pscustomobject]@{Computer=[Environment]::MachineName;MachineGuid=$guid}
}
function Test-PcNpsAuditDirectory([string]$Path) {
 if($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.IndexOfAny([char[]]@([char]13,[char]10,[char]0,[char]34)) -ge 0){throw 'Audit snapshots require a local absolute directory.'}
 $full=[IO.Path]::GetFullPath($Path);$node=[IO.DirectoryInfo]::new($full)
 while($node){if([IO.File]::Exists($node.FullName)){throw 'Snapshot directory or ancestor is a file.'};if($node.Exists -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Snapshot directories and ancestors must not be reparse points.'};$node=$node.Parent}
 $full
}
function Get-PcNpsAuditDirectory { Test-PcNpsAuditDirectory (Join-Path $env:LOCALAPPDATA 'Random-Toolkits\win\audit-policy\nps') }
function Write-PcNpsAuditRecord($Record,[string]$Path) {
 $bytes=[Text.UTF8Encoding]::new($false).GetBytes(($Record|ConvertTo-Json -Depth 10))
 $file=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
 try{$file.Write($bytes,0,$bytes.Length);$file.Flush($true)}finally{$file.Dispose()}
}
function Read-PcNpsAuditSnapshot([string]$Path) {
 $full=[IO.Path]::GetFullPath($Path);$null=Test-PcNpsAuditDirectory ([IO.Path]::GetDirectoryName($full));$item=Get-Item -LiteralPath $full -ErrorAction Stop
 if($item.PSIsContainer -or $item.Length -gt 65536 -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a regular NPS snapshot up to 64 KiB.'}
 $saved=[IO.File]::ReadAllText($full)|ConvertFrom-Json -ErrorAction Stop;$identity=Get-PcNpsMachineIdentity
 if($saved.SchemaVersion -ne 1 -or $saved.Kind -ne 'NpsAuditBefore' -or $saved.SubcategoryGuid -ne (Get-PcNpsAuditGuid) -or $saved.Machine.Computer -ne $identity.Computer -or $saved.Machine.MachineGuid -ne $identity.MachineGuid){throw 'Snapshot does not belong to this machine and NPS audit subcategory.'}
 if(($saved.Before.Value -isnot [int] -and $saved.Before.Value -isnot [long]) -or $saved.Before.Value -notin @(0,1,2,3) -or $saved.Before.Success -isnot [bool] -or $saved.Before.Failure -isnot [bool] -or [int]$saved.Before.Value -ne ([int]$saved.Before.Success+2*[int]$saved.Before.Failure)){throw 'Snapshot contains inconsistent success/failure flags.'}
 [pscustomobject]@{Path=$full;Record=$saved;Value=[int]$saved.Before.Value}
}
function Enter-PcNpsAuditLock {
 $mutex=[Threading.Mutex]::new($false,'Global\d0xd-Nps-Audit-Policy')
 try{try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Another toolkit NPS audit change is active.'};$mutex}catch{$mutex.Dispose();throw}
}
function Exit-PcNpsAuditLock($Mutex){if($Mutex){try{$Mutex.ReleaseMutex()}finally{$Mutex.Dispose()}}}
function Set-PcNpsAuditPolicy {
 param([ValidateRange(0,3)][int]$Value,[ValidateRange(0,3)][int]$ExpectedValue,[string]$RestorePath='',[switch]$Confirmed)
 if(-not $Confirmed){throw 'NPS audit changes require explicit confirmation.'}
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
 $mutex=Enter-PcNpsAuditLock
 try{
  if($RestorePath){$saved=Read-PcNpsAuditSnapshot $RestorePath;if($saved.Value -ne $Value){throw 'Restore target changed after preview; reopen the snapshot.'}}
  $before=Get-PcNpsAuditPolicy
  if($before.Value -ne $ExpectedValue){throw 'NPS audit settings changed after preview. Review the current policy before applying.'}
  if($before.Value -eq $Value){return [pscustomobject]@{Status='Unchanged';Before=$before;Desired=$Value;After=$before;Snapshot='';ResultFile='';Detail='Requested success/failure settings already apply.'}}
  $identity=Get-PcNpsMachineIdentity;$directory=Get-PcNpsAuditDirectory;$null=New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop
  $id='nps-'+[datetime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[guid]::NewGuid().ToString('N');$path=Join-Path $directory ($id+'.before.json');$resultFile=Join-Path $directory ($id+'.result.json')
  $record=[pscustomobject]@{SchemaVersion=1;Kind='NpsAuditBefore';SubcategoryGuid=(Get-PcNpsAuditGuid);Machine=$identity;CapturedUtc=[datetime]::UtcNow.ToString('o');Before=[pscustomobject]@{Value=$before.Value;Success=$before.Success;Failure=$before.Failure};Desired=$Value;RestoredFrom=$RestorePath}
  # A durable, non-overwriting snapshot is a prerequisite for the native write.
  Write-PcNpsAuditRecord $record $path
  $native=$null;$after=$null;$errorText='';$status='Verification failed'
  try{$native=Invoke-PcNpsAuditPol Set $Value}catch{$errorText=$_.Exception.Message}
  try{$after=Get-PcNpsAuditPolicy}catch{$errorText+=' Read-back failed: '+$_.Exception.Message}
  if($null -eq $native -or $native.ExitCode -ne 0){$status='Native change failed';if($native){$errorText+=' auditpol exit '+$native.ExitCode+': '+$native.Output}}
  elseif($null -eq $after){$status='Verification failed'}
  elseif($after.Value -ne $Value){$status='Verification mismatch';$errorText+=' Read-back differs from the requested state. Policy/GPO or another operator may have overridden it.'}
  else{$status='Verified'}
  $result=[pscustomobject]@{Status=$status;Before=$before;Desired=$Value;After=$after;Snapshot=$path;ResultFile=$resultFile;Native=$native;FinishedUtc=[datetime]::UtcNow.ToString('o');Detail=($errorText+' Current system policy only; GPO or other policy tools may later override it. No unrelated policy was restored or changed by this command.')}
  try{Write-PcNpsAuditRecord $result $resultFile}catch{Write-Warning ('Result record could not be saved: '+$_.Exception.Message+' | Before snapshot remains at '+$path)}
  $result
 }finally{Exit-PcNpsAuditLock $mutex}
}
function Get-PcNpsAuditContext {
 $role='NPS service not detected';try{$service=Get-Service IAS -ErrorAction Stop;$role='NPS service: '+$service.Status}catch{$role+=' / unavailable: '+$_.Exception.Message}
 $legacy='Unknown';try{$value=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name SCENoApplyLegacyAuditPolicy -ErrorAction Stop;$legacy=if($value.SCENoApplyLegacyAuditPolicy -eq 1){'Advanced subcategory override enabled'}else{'Legacy category policy may override subcategories'}}catch{$legacy='Legacy override not determined; category policy/GPO may override subcategories'}
 [pscustomobject]@{Role=$role;PolicyContext=$legacy;Note='These controls affect system NPS events in the Windows Security log, not NPS text-file/SQL accounting. No service is started and no GPO/legacy override or accounting setting is changed.'}
}
function Read-PcNpsEventFields([string]$Xml) {
 if($Xml.Length -gt 1MB){throw 'Event XML exceeds 1 MiB.'}
 $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=1MB
 $source=[IO.StringReader]::new($Xml);$reader=$null
 try{$reader=[Xml.XmlReader]::Create($source,$settings);$doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader);$data=[ordered]@{};$index=0
  foreach($node in $doc.SelectNodes('/*[local-name()="Event"]/*[local-name()="EventData"]/*[local-name()="Data"]')){$index++;$name=$node.GetAttribute('Name');if(-not $name){$name='Data'+$index};if($data.Contains($name)){$name+='_'+$index};$data[$name]=$node.InnerText}
  [pscustomobject]$data
 }finally{if($reader){$reader.Dispose()};$source.Dispose()}
}
function Get-PcNpsAuditEvents {
 param([ValidateRange(1,168)][int]$Hours=24,[ValidateRange(1,1000)][int]$Limit=200)
 $events=@(Get-PcEventRecords -LogName Security -Hours $Hours -Ids @(6272,6273,6274) -Provider 'Microsoft-Windows-Security-Auditing' -Limit $Limit)
 $records=@(foreach($event in $events){
  $fields=$null;$parseError='';try{$fields=Read-PcNpsEventFields $event.Xml}catch{$parseError=$_.Exception.Message}
  $decision=switch($event.Id){6272{'Granted'} 6273{'Denied'} 6274{'Discarded'} default{'Other'}}
  $user=[string]$fields.SubjectUserName;if($fields.SubjectDomainName -and $user -and $user -notmatch '\\'){$user=$fields.SubjectDomainName+'\'+$user}
  [pscustomobject]@{Id=$event.Id;Decision=$decision;User=$user;RadiusClient=[string]$fields.ClientIPAddress;CallingStation=[string]$fields.CallingStationID;ReasonCode=[string]$fields.ReasonCode;Reason=[string]$fields.Reason;NetworkPolicy=[string]$fields.NetworkPolicyName;Fields=$fields;Source=$event;ParseError=$parseError}
 })
 [pscustomobject]@{Records=$records;Hours=$Hours;Limit=$Limit;Capped=($events.Count -ge $Limit);Note='Security events 6272-6274 only; current account permissions, audit settings, retention/deletion and the candidate cap can hide events. Empty results do not prove that no requests failed. RADIUS client is the NAS/AP/server, not necessarily the end-user device. Calling station identifiers are preserved without inferring an IP address. Audit changes do not recover past events.'}
}
function Show-PcNpsAuditEvents {
 $snapshot=Get-PcNpsAuditEvents;$state=@{}
 while($true){
  $rows=@(foreach($record in $snapshot.Records){[pscustomobject]@{Id=([string]$record.Source.RecordId);Label=($record.Source.Time+' | '+$record.Decision+' | '+$record.User);Detail=('RADIUS client: '+$record.RadiusClient+' | Reason '+$record.ReasonCode+' '+$record.Reason+' | '+$record.NetworkPolicy);Record=$record}})
  $choice=Show-PcMenu -Title 'NPS Security events (6272 / 6273 / 6274)' -Items $rows -State $state -Filterable -HeaderLines @(('Last '+$snapshot.Hours+' hours | Candidates: '+$snapshot.Limit+' | Cap reached: '+$snapshot.Capped),'C: coverage/limits | R: refresh. Granted/denied/discarded are Windows decisions, not a diagnosis of the cause.') -Commands @{C='Coverage';R='Refresh'}
  if($choice.Action -eq 'Back'){return}
  if($choice.Action -eq 'Select'){$choice.Item.Record|ConvertTo-Json -Depth 12|Out-Host;Wait-PcMenuReturn;continue}
  switch($choice.Command){'C'{Write-Host $snapshot.Note;Wait-PcMenuReturn} 'R'{$snapshot=Get-PcNpsAuditEvents}}
 }
}
function Start-PcNpsAuditChange([ValidateRange(0,3)][int]$Value,[string]$RestorePath='') {
 if($RestorePath){$saved=Read-PcNpsAuditSnapshot $RestorePath;$Value=$saved.Value}
 $before=Get-PcNpsAuditPolicy
 Write-Host ('NPS system audit policy | success '+$before.Success+' -> '+[bool]($Value -band 1)+' | failure '+$before.Failure+' -> '+[bool]($Value -band 2)) -ForegroundColor Cyan
 Write-Host ('Subcategory GUID: '+(Get-PcNpsAuditGuid));if($RestorePath){Write-Host ('Restore source: '+$RestorePath)}
 Write-Host 'Only this machine NPS success/failure flags change. A before snapshot is required; domain GPO can override local settings.'
 if(($before.Value -band 1) -and -not ($Value -band 1)){Write-Warning 'Successful NPS access events will no longer be audited by this system subcategory.'}
 if(($before.Value -band 2) -and -not ($Value -band 2)){Write-Warning 'Failed NPS access events will no longer be audited by this system subcategory.'}
 if((Read-Host 'Apply this NPS audit change? [y/N]') -notmatch '^(?i:y|yes)$'){return}
 $result=Set-PcNpsAuditPolicy -Value $Value -ExpectedValue $before.Value -RestorePath $RestorePath -Confirmed
 $result|Select-Object Status,Desired,Snapshot,ResultFile,Detail|Format-List|Out-Host
 if($result.After){Write-Host ('Read-back: success '+$result.After.Success+' | failure '+$result.After.Failure)}
}
function Start-PcNpsAuditMenu {
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
 $state=@{}
 while($true){
  $summary='NPS audit state unavailable';try{$policy=Get-PcNpsAuditPolicy;$summary='NPS system auditing | Success: '+$policy.Success+' | Failure: '+$policy.Failure}catch{$summary+=': '+$_.Exception.Message}
  $context=Get-PcNpsAuditContext
  $choice=Read-PcCategoryMenu -Title 'Windows > Security > Audit policy > NPS' -State $state -Description @($summary,$context.Role,$context.PolicyContext,'Security audit events only; NPS text/SQL accounting is separate. GPO can override local settings.') -Items @(
   (New-PcMenuItem '1' 'Show NPS policy and context'),(New-PcMenuItem '2' 'Enable success and failure auditing' 'Change'),(New-PcMenuItem '3' 'Enable failures only' 'Change'),(New-PcMenuItem '4' 'Disable NPS success and failure auditing' 'Change'),(New-PcMenuItem '5' 'Restore saved NPS settings' 'Change'),(New-PcMenuItem '6' 'Browse recent NPS access decisions'),(New-PcMenuItem '7' 'View all current system audit policy (read only)')
  )
  if($choice -eq 'B'){return}
  try{
   switch($choice){
    '1'{Get-PcNpsAuditPolicy|Format-List|Out-Host;$context|Format-List|Out-Host}
    '2'{Start-PcNpsAuditChange -Value 3}
    '3'{Start-PcNpsAuditChange -Value 2}
    '4'{Start-PcNpsAuditChange -Value 0}
    '5'{
     $directory=Get-PcNpsAuditDirectory;$files=@();if(Test-Path -LiteralPath $directory){$files=@(Get-ChildItem -LiteralPath $directory -Filter 'nps-*.before.json' -File -ErrorAction Stop|Sort-Object LastWriteTimeUtc -Descending|Select-Object -First 100)}
     $rows=@(foreach($file in $files){[pscustomobject]@{Id=$file.FullName;Label=$file.Name;Detail=$file.LastWriteTimeUtc.ToString('o');Record=$file}})
     $selected=Show-PcMenu -Title 'Restore NPS success/failure settings' -Items $rows -State @{} -Filterable -HeaderLines @('Up to 100 newest local before snapshots. Only this machine and the NPS subcategory are accepted.')
     if($selected.Action -eq 'Select'){Start-PcNpsAuditChange -RestorePath $selected.Item.Record.FullName}
    }
    '6'{Show-PcNpsAuditEvents;continue}
    '7'{Get-PcAuditPolicy|Format-List|Out-Host}
   }
   Wait-PcMenuReturn
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
# END NPS AUDIT

function Get-PcAuditPolicy { Invoke-AdNative 'auditpol.exe' @('/get','/category:*') }

function Get-PcWindowsUpdateServices {
    $names=@('wuauserv','UsoSvc','WaaSMedicSvc','BITS','CryptSvc')
    $services=@(Get-Service -Name $names -ErrorAction SilentlyContinue)
    foreach($name in $names){
        $service=$services | Where-Object Name -eq $name | Select-Object -First 1
        if($service){[pscustomobject]@{Test='Windows Update service';Status=$(if($service.Status -eq 'Running' -or $service.StartType -in @('Manual','Automatic')){'PASS'}else{'REVIEW'});Name=$service.Name;DisplayName=$service.DisplayName;ServiceStatus=$service.Status;StartType=$service.StartType;Detail='Trigger-start services can legitimately be stopped when idle.'}}
        else{[pscustomobject]@{Test='Windows Update service';Status='UNAVAILABLE';Name=$name;Detail='Service was not found on this Windows edition.'}}
    }
}

function Get-PcWindowsUpdatePolicy {
    $paths=@('HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate','HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU')
    $rows=New-Object 'Collections.Generic.List[object]'
    foreach($path in $paths){
        $item=Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue
        if(-not $item){continue}
        foreach($property in $item.PSObject.Properties | Where-Object {$_.Name -notmatch '^PS(Path|ParentPath|ChildName|Drive|Provider)$'}){
            $rows.Add([pscustomobject]@{Test='Windows Update policy';Status='INFO';Path=$path;Name=$property.Name;Value=([string]$property.Value);Detail='Configured policy value; interpretation depends on Windows version and management authority.'})
        }
    }
    if(-not $rows.Count){return [pscustomobject]@{Test='Windows Update policy';Status='INFO';Detail='No values were found in the two standard Windows Update policy registry paths. MDM policy may still apply.'}}
    $rows.ToArray()
}

function New-PcWindowsUpdateSession { New-Object -ComObject Microsoft.Update.Session }
function Release-PcComObject($Value) { if($null -ne $Value -and [Runtime.InteropServices.Marshal]::IsComObject($Value)){$null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($Value)} }
function ConvertFrom-PcUpdateResultCode([int]$Code) { @('Not started','In progress','Succeeded','Succeeded with errors','Failed','Aborted')[[math]::Min([math]::Max($Code,0),5)] }

function Get-PcWindowsUpdateHistory {
    $session=$null;$searcher=$null;$history=$null
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher();$count=[math]::Min(50,[int]$searcher.GetTotalHistoryCount())
        if($count -eq 0){return [pscustomobject]@{Test='Windows Update history';Status='INFO';Detail='Windows Update Agent returned no history entries.'}}
        $history=$searcher.QueryHistory(0,$count)
        for($i=0;$i -lt $history.Count;$i++){$entry=$history.Item($i);$result=ConvertFrom-PcUpdateResultCode ([int]$entry.ResultCode);$hresult=[uint32]([int64]$entry.HResult -band 0xffffffffL);[pscustomobject]@{Test='Windows Update history';Status=$(if([int]$entry.ResultCode -eq 2){'PASS'}else{'WARN'});Date=$entry.Date;Title=$entry.Title;Operation=$(switch([int]$entry.Operation){1{'Installation'}2{'Uninstallation'}default{'Other'}});Result=$result;HResult=('0x{0:X8}' -f $hresult);SupportUrl=$entry.SupportUrl;Detail='Latest 50 Windows Update Agent history events; Settings can use additional orchestrator history.'}}
    }finally{Release-PcComObject $history;Release-PcComObject $searcher;Release-PcComObject $session}
}

function Get-PcInstalledUpdates {
    Get-HotFix -ErrorAction Stop | Sort-Object InstalledOn -Descending | Select-Object Source,Description,HotFixID,InstalledBy,InstalledOn
}

function Get-PcUpdateRebootStatus {
    $indicators=@(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    foreach($path in $indicators){[pscustomobject]@{Test='Update reboot indicator';Status=$(if(Test-Path -LiteralPath $path){'WARN'}else{'PASS'});Indicator=$path;Present=[bool](Test-Path -LiteralPath $path);Detail='Common servicing marker only; absence does not prove that no application or update needs a restart.'}}
    $rename=(Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue).PendingFileRenameOperations
    [pscustomobject]@{Test='Pending file rename';Status=$(if($rename){'WARN'}else{'PASS'});Present=[bool]$rename;Detail='Pending file rename operations can be created by updates, drivers, or applications.'}
}

function Find-PcAvailableUpdates {
    $session=$null;$searcher=$null;$result=$null;$updates=$null
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher();$result=$searcher.Search('IsInstalled=0 and IsHidden=0');$updates=$result.Updates
        if(-not $updates.Count){return [pscustomobject]@{Test='Available updates';Status='PASS';Detail='Windows Update Agent returned no applicable, non-hidden updates.'}}
        for($i=0;$i -lt $updates.Count;$i++){$update=$updates.Item($i);[pscustomobject]@{Test='Available update';Status='REVIEW';Title=$update.Title;KB=@($update.KBArticleIDs) -join ',';Severity=$update.MsrcSeverity;Type=$update.Type;Downloaded=$update.IsDownloaded;Mandatory=$update.IsMandatory;RebootRequired=$update.RebootRequired;Detail='Discovery only. The toolkit did not accept a license, download, install, hide, or uninstall this update.'}}
    }finally{Release-PcComObject $updates;Release-PcComObject $result;Release-PcComObject $searcher;Release-PcComObject $session}
}

# BEGIN BROWSER INSPECTION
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
# END BROWSER INSPECTION

function Get-PcSecurityChecks {
    @(
        [pscustomobject]@{Key='1';Id='security-defender';Name='Microsoft Defender protection status';MinPS='5.0';Commands=@('Get-MpComputerStatus');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcDefenderStatus}}
        [pscustomobject]@{Key='2';Id='security-detections';Name='Microsoft Defender detection history';MinPS='5.0';Commands=@('Get-MpThreatDetection');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcDefenderDetections}}
        [pscustomobject]@{Key='3';Id='security-providers';Name='Registered antivirus providers';MinPS='5.0';Commands=@('Get-CimInstance');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcAntivirusProviders}}
        [pscustomobject]@{Key='4';Id='security-platform';Name='TPM and Secure Boot status';MinPS='5.0';Commands=@('Get-Tpm','Confirm-SecureBootUEFI');Admin=$true;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcPlatformSecurity}}
        [pscustomobject]@{Key='5';Id='security-vbs';Name='VBS, Credential Guard, and code-integrity status';MinPS='5.0';Commands=@('Get-CimInstance');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcDeviceGuardStatus}}
        [pscustomobject]@{Key='6';Id='security-bitlocker';Name='BitLocker volume status';MinPS='5.0';Commands=@('Get-BitLockerVolume');Admin=$true;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcBitLockerStatus}}
        [pscustomobject]@{Key='7';Id='security-audit';Name='Audit policy / NPS controls';MinPS='5.0';Commands=@('auditpol.exe');Admin=$true;OpenMenu=$true;ConfirmRun=$false;ChangesState=$true;ChangeDescription='NPS audit changes require confirmation';Action={Start-PcNpsAuditMenu}}
        [pscustomobject]@{Key='8';Id='security-firewall';Name='Windows Firewall profiles';MinPS='5.0';Commands=@('Get-NetFirewallProfile');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-NetworkFirewall}}
        [pscustomobject]@{Key='9';Id='security-events';Name='Security event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$true;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Security'}}
        [pscustomobject]@{Key='10';Id='security-defender-events';Name='Microsoft Defender event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Microsoft-Windows-Windows Defender/Operational'}}
        [pscustomobject]@{Key='11';Id='security-browser';Name='Browser inspection (extensions, settings, policies, shortcuts)';MinPS='5.1';Commands=@();Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcBrowserInspection}}
    )
}

# BEGIN DRIVER UPDATE VISIBILITY
# Windows Update Agent driver visibility only. No download/install/service-policy changes.
function Get-PcDriverUpdateField($Update,[string]$Name) {
    try{$value=$Update.$Name;if($null -ne $value){return $value}}catch{}
    return 'Unavailable'
}
function Test-PcDriverUpdateOffer($Update,[bool]$Hidden) {
    try{
        return ([int]$Update.Type -eq 2 -and $Update.IsInstalled -eq $false -and $Update.IsMandatory -eq $false -and $Update.IsHidden -eq $Hidden)
    }catch{return $false}
}
function ConvertTo-PcDriverUpdateRow($Update) {
    $identity=$null
    try{
        $identity=$Update.Identity
        $title=[string]$Update.Title
        $version='Unavailable';$versionSource='WUA does not expose a separate driver version; inspect the full title.'
        if($title -match '-\s*(\d+(?:\.\d+){1,3})\s*$'){$version=$Matches[1];$versionSource='Version text from the exact update title suffix (not independently validated).'}
        $driverDate=Get-PcDriverUpdateField $Update 'DriverVerDate'
        if($driverDate -is [datetime]){$driverDate=$driverDate.ToString('o',[Globalization.CultureInfo]::InvariantCulture)}
        [pscustomobject]@{
            Id=([string]$identity.UpdateID+':'+[string]$identity.RevisionNumber)
            UpdateId=[string]$identity.UpdateID;Revision=[int]$identity.RevisionNumber
            Title=$title;Version=$version;VersionSource=$versionSource;DriverDate=$driverDate
            Model=(Get-PcDriverUpdateField $Update 'DriverModel');Manufacturer=(Get-PcDriverUpdateField $Update 'DriverManufacturer')
            Provider=(Get-PcDriverUpdateField $Update 'DriverProvider');DriverClass=(Get-PcDriverUpdateField $Update 'DriverClass')
            HardwareId=(Get-PcDriverUpdateField $Update 'DriverHardwareID');IsHidden=[bool]$Update.IsHidden
        }
    }finally{Release-PcComObject $identity}
}
function Assert-PcDriverSearchSucceeded($Result) {
    if($null -eq $Result -or [int]$Result.ResultCode -ne 2){throw 'Windows Update search did not complete successfully. Results may be incomplete; no driver action is allowed. Check the configured update service and policies.'}
}
function Get-PcDriverUpdateSnapshot([bool]$Hidden=$false) {
    $session=$null;$searcher=$null;$result=$null;$updates=$null
    $rows=New-Object 'Collections.Generic.List[object]'
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher()
        $criteria="IsInstalled=0 and Type='Driver' and IsHidden="+[int]$Hidden
        $result=$searcher.Search($criteria);Assert-PcDriverSearchSucceeded $result;$updates=$result.Updates
        for($i=0;$i -lt $updates.Count;$i++){
            $update=$null
            try{$update=$updates.Item($i);if(Test-PcDriverUpdateOffer $update $Hidden){$rows.Add((ConvertTo-PcDriverUpdateRow $update))}}
            finally{Release-PcComObject $update}
        }
        [pscustomobject]@{CollectedAt=(Get-Date);Hidden=$Hidden;Rows=$rows.ToArray();Criteria=$criteria;Scope='Configured Windows Update service; currently applicable driver offers only. Superseded/inapplicable hidden offers may not be returned.'}
    }finally{Release-PcComObject $updates;Release-PcComObject $result;Release-PcComObject $searcher;Release-PcComObject $session}
}
function Invoke-PcDriverUpdateVisibility {
    [CmdletBinding(SupportsShouldProcess=$true)]
    param([Parameter(Mandatory=$true)]$Selected,[bool]$Hidden)
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
    if(-not $availability.Available){throw $availability.Reason}
    $guid=[guid]::Empty;$revision=0
    if(-not [guid]::TryParse([string]$Selected.UpdateId,[ref]$guid) -or -not [int]::TryParse([string]$Selected.Revision,[ref]$revision) -or $revision -lt 0){throw 'Invalid update identity. Rescan and select an update from the list.'}
    if($Selected.IsHidden -eq $Hidden){throw 'Selected snapshot already has the requested state. Rescan first.'}
    $action=if($Hidden){'Hide'}else{'Restore'}
    $Selected | Select-Object Title,Version,VersionSource,DriverDate,Manufacturer,Model,Provider,DriverClass,HardwareId,UpdateId,Revision | Format-List | Out-Host
    Write-Host 'Only this driver offer/revision on this machine is changed. No installed driver is uninstalled, no future version is blocked, and no managed update policy is changed.'
    if(-not $PSCmdlet.ShouldProcess(($guid.ToString()+' revision '+$revision),"$action the selected driver offer")){return}
    if((Read-Host "$action this exact driver offer? [y/N]") -notmatch '^(?i:y|yes)$'){Write-Host 'Cancelled.';return}
    $session=$null;$searcher=$null;$result=$null;$updates=$null;$update=$null;$verifyResult=$null;$verifyUpdates=$null;$verified=$null
    $attempted=$false
    try{
        $session=New-PcWindowsUpdateSession;$searcher=$session.CreateUpdateSearcher()
        $identityCriteria="IsInstalled=0 and Type='Driver' and UpdateID='"+$guid.ToString()+"' and RevisionNumber="+$revision
        $result=$searcher.Search($identityCriteria+' and IsHidden='+[int](-not $Hidden))
        Assert-PcDriverSearchSucceeded $result;$updates=$result.Updates
        if($updates.Count -ne 1){throw 'Selected driver offer changed or is no longer applicable. No change made; rescan first.'}
        $update=$updates.Item(0)
        if(-not (Test-PcDriverUpdateOffer $update (-not $Hidden))){throw 'Offer is installed, mandatory, not a driver, or changed visibility. No change made.'}
        $fresh=ConvertTo-PcDriverUpdateRow $update
        foreach($field in @('UpdateId','Revision','Title','Version','DriverDate','HardwareId','Model','Manufacturer','Provider','DriverClass')){
            if([string]$fresh.$field -cne [string]$Selected.$field){throw "Offer metadata changed ($field). No change made; rescan and review the new details."}
        }
        $attempted=$true
        $update.IsHidden=$Hidden
        # A separate WUA search verifies the same identity and revision in its new state.
        $verifyResult=$searcher.Search($identityCriteria+' and IsHidden='+[int]$Hidden)
        Assert-PcDriverSearchSucceeded $verifyResult;$verifyUpdates=$verifyResult.Updates
        if($verifyUpdates.Count -ne 1){throw 'The requested state was not verified by a fresh search.'}
        $verified=$verifyUpdates.Item(0)
        if(-not (Test-PcDriverUpdateOffer $verified $Hidden)){throw 'Fresh search did not verify a non-installed, non-mandatory driver in the requested state.'}
        $checked=ConvertTo-PcDriverUpdateRow $verified
        if($checked.UpdateId -ne $guid.ToString() -or $checked.Revision -ne $revision){throw 'Verification returned a different update identity.'}
        Write-Host "$action verified by a fresh Windows Update search." -ForegroundColor Green
        [pscustomobject]@{Status='Verified';Action=$action;UpdateId=$checked.UpdateId;Revision=$checked.Revision;Title=$checked.Title;IsHidden=$Hidden;VerifiedAt=(Get-Date)}
    }catch{
        if($attempted){throw "A visibility change was attempted, but could not be verified: $($_.Exception.Message) Rescan both offered and hidden driver lists before retrying; no automatic rollback was attempted."}
        throw
    }finally{
        Release-PcComObject $verified;Release-PcComObject $verifyUpdates;Release-PcComObject $verifyResult
        Release-PcComObject $update;Release-PcComObject $updates;Release-PcComObject $result;Release-PcComObject $searcher;Release-PcComObject $session
    }
}
function Start-PcDriverUpdateList([bool]$Hidden) {
    if((Read-Host 'Scan the configured update service for driver offers? This may take several minutes. [y/N]') -notmatch '^(?i:y|yes)$'){return}
    Write-Host 'Using the configured update service. Only currently applicable driver offers are returned; superseded/inapplicable hidden offers may be absent.' -ForegroundColor DarkGray
    $snapshot=Get-PcDriverUpdateSnapshot $Hidden;$state=@{}
    $action=if($Hidden){'Restore'}else{'Hide'}
    while($true){
        $items=@(foreach($row in $snapshot.Rows){[pscustomobject]@{Id=$row.Id;Label=$row.Title;Detail=('Version: '+$row.Version+' | '+$row.Model+' | '+$row.DriverDate);SearchText=($row.HardwareId+' '+$row.Manufacturer+' '+$row.Provider);Data=$row}})
        $choice=Show-PcMenu -Title ("Windows > Windows Update > $action a driver update") -Items $items -State $state -Filterable -Refreshable -Description ($snapshot.CollectedAt.ToString('HH:mm:ss')+' | '+$snapshot.Rows.Count+' eligible drivers | Select to inspect and confirm. R rescans; security/cumulative updates are excluded.')
        switch($choice.Action){
            'Back'{return}
            'Refresh'{$snapshot=Get-PcDriverUpdateSnapshot $Hidden}
            'Select'{
                try{
                    Invoke-PcDriverUpdateVisibility -Selected $choice.Item.Data -Hidden:(-not $Hidden) | Format-List | Out-Host
                    # Explicitly refresh after every attempt. A failed scan exits rather than showing stale offers.
                    $snapshot=Get-PcDriverUpdateSnapshot $Hidden
                }catch{Write-Warning $_.Exception.Message;return}
                finally{Wait-PcMenuReturn}
            }
        }
    }
}
function Start-PcDriverUpdateMenu {
    $state=@{}
    while($true){
        $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
        $reason=if($availability.Available){''}else{$availability.Reason}
        $menu=@(New-PcMenuItem '1' 'Hide an offered driver update' 'Change' 'Scan, review, confirm, then verify' $reason;New-PcMenuItem '2' 'Restore a hidden driver update' 'Change' 'Scan, review, confirm, then verify' $reason)
        $answer=Read-PcCategoryMenu 'Windows > Windows Update > Hide or restore a driver update' $menu $state 'Driver offers only. Configured service/policies are preserved. Future versions may be offered again.'
        if($null -eq $answer -or $answer -in @('0','B')){return}
        try{
            if(-not $availability.Available){throw $availability.Reason}
            switch($answer){'1'{Start-PcDriverUpdateList $false}'2'{Start-PcDriverUpdateList $true}}
        }catch [OperationCanceledException]{continue}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
# END DRIVER UPDATE VISIBILITY

function Get-PcUpdateChecks {
    @(
        [pscustomobject]@{Key='1';Id='update-services';Name='Windows Update service state';MinPS='5.0';Commands=@('Get-Service');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcWindowsUpdateServices}}
        [pscustomobject]@{Key='2';Id='update-policy';Name='Configured Windows Update policy';MinPS='5.0';Commands=@('Get-ItemProperty');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcWindowsUpdatePolicy}}
        [pscustomobject]@{Key='3';Id='update-history';Name='Windows Update Agent history (latest 50)';MinPS='5.0';Commands=@();Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcWindowsUpdateHistory}}
        [pscustomobject]@{Key='4';Id='update-installed';Name='Installed hotfix inventory';MinPS='5.0';Commands=@('Get-HotFix');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcInstalledUpdates}}
        [pscustomobject]@{Key='5';Id='update-reboot';Name='Update and servicing reboot indicators';MinPS='5.0';Commands=@('Test-Path','Get-ItemProperty');Admin=$false;OpenMenu=$false;ConfirmRun=$false;Action={Get-PcUpdateRebootStatus}}
        [pscustomobject]@{Key='6';Id='update-available';Name='Search configured update service for applicable updates';MinPS='5.0';Commands=@();Admin=$true;OpenMenu=$false;ConfirmRun=$true;Action={Find-PcAvailableUpdates}}
        [pscustomobject]@{Key='8';Id='driver-update-visibility';Name='Hide or restore a driver update';MinPS='5.0';Commands=@();Admin=$true;OpenMenu=$true;ConfirmRun=$false;ChangesState=$true;Action={Start-PcDriverUpdateMenu}}
        [pscustomobject]@{Key='7';Id='update-events';Name='Windows Update event browser';MinPS='5.0';Commands=@('Get-WinEvent');Admin=$false;OpenMenu=$true;ConfirmRun=$false;Action={Start-PcEventBrowser 'Microsoft-Windows-WindowsUpdateClient/Operational'}}
    )
}

function Start-PcDiagnosticMenu {
    param([string]$Title,[object[]]$Entries,[string]$MenuDescription='')
    $state=@{}
    while($true){
        $menu=@(foreach($entry in $Entries){$availability=Get-NetworkAvailability $entry;$reason=if($availability.Available){''}else{$availability.Reason};$detail=if($entry.ChangesState){if($entry.ChangeDescription){$entry.ChangeDescription}else{'Changes require confirmation'}}else{'Read-only'};$kind=if($entry.ChangesState){'Menu'}else{'Check'};if($entry.Admin){$detail+=' | Administrator'};if($entry.ConfirmRun){$detail+=' | Confirmation before potentially slow scan'};New-PcMenuItem $entry.Key $entry.Name $kind $detail $reason})
        $description=if($MenuDescription){$MenuDescription}elseif(@($Entries | Where-Object ChangesState).Count){'Read-only diagnostics plus explicitly confirmed driver visibility changes. No updates are downloaded or installed.'}else{'Diagnostics only. No security setting or update installation is changed.'}
        $answer=Read-PcCategoryMenu $Title $menu $state $description
        if($answer -eq 'B'){return}
        $entry=$Entries | Where-Object Key -eq $answer | Select-Object -First 1
        if(-not $entry){continue}
        Clear-PcMenuScreen
        try{
            $availability=Get-NetworkAvailability $entry;if(-not $availability.Available){throw $availability.Reason}
            if($entry.ConfirmRun -and (Read-Host 'Run this read-only scan now? It may contact the configured update service and take several minutes. [y/N]') -notmatch '^(?i:y|yes)$'){[pscustomobject]@{Test=$entry.Id;Status='CANCELLED';Detail='Scan not started.'}|Format-List|Out-Host;continue}
            & $entry.Action | Format-List | Out-Host
        }catch [OperationCanceledException]{if($_.Exception.Message -eq 'Windows Toolkit quit requested.'){throw};continue}catch{Write-Warning $_.Exception.Message}
        if($entry.OpenMenu){continue}
        $null=Read-Host 'Press Enter to return'
    }
}

function Start-PcSecurityMenu { Start-PcDiagnosticMenu 'Windows > Security' @(Get-PcSecurityChecks) -MenuDescription 'Read-only security views; NPS audit controls show impact and require confirmation.' }
function Start-PcUpdateMenu { Start-PcDiagnosticMenu 'Windows > Windows Update' @(Get-PcUpdateChecks) }

# BEGIN FILE SEARCH
function Get-PcRipgrepRelease {
 $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
 if($architecture -eq 'ARM64'){throw 'Portable ripgrep download is not offered for ARM64. Use PowerShell or an existing native rg.exe.'}
 if([Environment]::Is64BitOperatingSystem){
  [pscustomobject]@{Version='14.1.1';Target='x86_64-pc-windows-msvc';Archive='d0f534024c42afd6cb4d38907c25cd2b249b79bbe6cc1dbee8e3e37c2b6e25a1';Exe='f162b54de2adfc72d78adb1dbada2dedda111ae0a5e2f6e9500f4f909664c5d2'}
 }else{
  [pscustomobject]@{Version='14.1.1';Target='i686-pc-windows-msvc';Archive='1e5c99e4851c964152db07c79151982c7fa7a549b645b6b47daae07a9c185f8e';Exe='d56d201c26e832050ce5b4340a347edcc203f17e9490c90035af13ef5cec80a7'}
 }
}
function Get-PcRipgrep {
 $existing=Get-Command rg.exe -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1
 if($existing){Write-Host "Using existing installation: $($existing.Source)";return $existing.Source}
 $release=Get-PcRipgrepRelease
 $root=Join-Path $env:LOCALAPPDATA 'Random-Toolkits';$cache=Join-Path $root ('win/cache/ripgrep/'+$release.Version+'/'+$release.Target)
 $exe=Join-Path $cache 'rg.exe'
 Assert-ToolkitCleanupPath $exe $root
 if(Test-Path -LiteralPath $exe){if((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ine $release.Exe){throw 'Cached rg.exe hash mismatch. Use Toolkit cleanup to remove it before downloading again.'};return $exe}
 $package='ripgrep-'+$release.Version+'-'+$release.Target
 $uri='https://github.com/BurntSushi/ripgrep/releases/download/'+$release.Version+'/'+$package+'.zip'
 Write-Host "Optional portable download: $uri`nCache: $exe`nNo installation, admin elevation or PATH changes."
 if((Read-Host 'Download and verify ripgrep? [y/N]') -notmatch '^(?i:y|yes)$'){throw 'Download cancelled. Choose the PowerShell engine to search without a download.'}
 $null=[IO.Directory]::CreateDirectory($cache)
 Assert-ToolkitCleanupPath $exe $root
 $zip=Join-Path $cache ('.download-'+[guid]::NewGuid().ToString('N')+'.zip');$temp=Join-Path $cache ('.extract-'+[guid]::NewGuid().ToString('N'))
 try{
  Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $zip -TimeoutSec 60 -ErrorAction Stop
  if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $release.Archive){throw 'Ripgrep archive SHA-256 mismatch.'}
  Add-Type -AssemblyName System.IO.Compression
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try{
   $entry=$archive.GetEntry($package+'/rg.exe');if(-not $entry -or $entry.Length -gt 20MB){throw 'Unexpected ripgrep package entry.'}
   # Extract only the pinned executable; no archive paths are used as filesystem destinations.
   [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$temp,$false)
  }finally{$archive.Dispose()}
  if((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ine $release.Exe){throw 'Extracted rg.exe SHA-256 mismatch.'}
  Assert-ToolkitCleanupPath $exe $root
  [IO.File]::Move($temp,$exe)
  return $exe
 }finally{foreach($path in @($zip,$temp)){if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue}}}
}
function ConvertTo-PcNativeArgument([string]$Value) {
 # CommandLineToArgvW quoting, including embedded quotes and trailing backslashes.
 '"'+[regex]::Replace(([regex]::Replace($Value,'(\\*)"','$1$1\"')),'(\\+)$','$1$1')+'"'
}
function New-PcSearchSnapshot($Root,$Engine,$Mode,$Pattern) {
 [pscustomobject]@{Root=$Root;Engine=$Engine;Mode=$Mode;Pattern=$Pattern;StartedUtc=[datetime]::UtcNow.ToString('o');Complete=$true;LimitReason='';Files=0;BinarySkipped=0;OversizeSkipped=0;LinksSkipped=0;ErrorCount=0;Errors=[Collections.Generic.List[string]]::new();Results=[Collections.Generic.List[object]]::new();Note='Read-only search, maximum 1,000 loaded results, 100,000 enumerated entries and 120 seconds. Files over 50 MiB are skipped. Errors/skips mean coverage is incomplete. Regex syntax differs between .NET and ripgrep. Received text may be decoded; exports are search evidence, not original file copies.'}
}
function Add-PcSearchError($Snapshot,[string]$Message) {
 $Snapshot.Complete=$false;$Snapshot.ErrorCount++;if($Snapshot.Errors.Count -lt 100){$Snapshot.Errors.Add($Message)}
}
function Write-PcSearchMatch($Match,[int]$Count) {
 # Information/host output leaves the single returned snapshot intact.
 $path=[string]$Match.Path -replace '[\x00-\x1F\x7F]',' '
 Write-Host ("[{0}] {1}{2}" -f $Count,$path,$(if($Match.Line){':'+$Match.Line}else{''})) -ForegroundColor Cyan
 if($Match.Line){Write-Host ('  '+([string]$Match.Text -replace '[\x00-\x1F\x7F]',' '))}
}
function Add-PcSearchMatch($Snapshot,$Match,[switch]$Live) {
 $Snapshot.Results.Add($Match)
 if($Live){Write-PcSearchMatch -Match $Match -Count $Snapshot.Results.Count}
}
function Invoke-PcPowerShellSearch {
 param([string]$Root,[ValidateSet('Names','Contents')][string]$Mode,[string]$Pattern,[string]$FilePattern='*',[switch]$Regex,[switch]$CaseSensitive,[switch]$IncludeHidden,[switch]$IncludeBinary,[switch]$Live)
 $folder=Get-Item -LiteralPath $Root -Force -ErrorAction Stop
 if(-not $folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a real directory, not a file or junction.'}
 if([string]::IsNullOrEmpty($Pattern)){throw 'Enter a search pattern.'}
 $snapshot=New-PcSearchSnapshot $folder.FullName 'PowerShell' $Mode $Pattern
 $regexObject=$null
 if($Regex -and $Mode -eq 'Contents'){$flags=if($CaseSensitive){[Text.RegularExpressions.RegexOptions]::None}else{[Text.RegularExpressions.RegexOptions]::IgnoreCase};$regexObject=[regex]::new($Pattern,$flags,[timespan]::FromSeconds(1))}
 $watch=[Diagnostics.Stopwatch]::StartNew();$pending=[Collections.Generic.Stack[string]]::new();$pending.Push($folder.FullName);$entries=0
 while($pending.Count -and $snapshot.Results.Count -lt 1000){
  if($watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='120-second time limit';break}
  $dir=$pending.Pop()
  try{
   # Enumerate lazily; do not buffer an entire directory or follow reparse points.
   foreach($path in [IO.Directory]::EnumerateFileSystemEntries($dir)){
    $entries++;if($entries -gt 100000 -or $watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='Entry/time limit';$pending.Clear();break}
    try{
     $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
     if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){$snapshot.LinksSkipped++;continue}
     if(-not $IncludeHidden -and ($item.Attributes -band ([IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System))){continue}
     if($item.PSIsContainer){$pending.Push($item.FullName);continue}
     if($item.Name -notlike $FilePattern){continue};$snapshot.Files++
     if($Mode -eq 'Names'){
      $match=if($CaseSensitive){$item.Name -clike $Pattern}else{$item.Name -like $Pattern}
      if($match){Add-PcSearchMatch -Snapshot $snapshot -Live:$Live -Match ([pscustomobject]@{Path=$item.FullName;Line=$null;Text='';Bytes=$item.Length})}
     }elseif($item.Length -gt 50MB){$snapshot.OversizeSkipped++}
     else{
      $stream=$null;$reader=$null
      try{
       $stream=[IO.File]::Open($item.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
       $sample=[byte[]]::new(8192);$n=$stream.Read($sample,0,$sample.Length);$stream.Position=0
       $unicode=($n -ge 2 -and (($sample[0] -eq 255 -and $sample[1] -eq 254) -or ($sample[0] -eq 254 -and $sample[1] -eq 255)))
       if($n -gt 0 -and -not $IncludeBinary -and -not $unicode -and ($sample[0..([math]::Max(0,$n-1))] -contains [byte]0)){$snapshot.BinarySkipped++;continue}
       $reader=[IO.StreamReader]::new($stream,[Text.UTF8Encoding]::new($false,(-not $IncludeBinary)),$true,65536)
       $number=0
       while(-not $reader.EndOfStream){
        if($snapshot.Results.Count -ge 1000 -or $watch.Elapsed.TotalSeconds -ge 120){$snapshot.Complete=$false;$snapshot.LimitReason='Result/time limit';break}
        $line=$reader.ReadLine();$number++
        $match=if($regexObject){$regexObject.IsMatch($line)}else{$line.IndexOf($Pattern,$(if($CaseSensitive){[StringComparison]::Ordinal}else{[StringComparison]::OrdinalIgnoreCase})) -ge 0}
        if($match){Add-PcSearchMatch -Snapshot $snapshot -Live:$Live -Match ([pscustomobject]@{Path=$item.FullName;Line=$number;Text=$line.Substring(0,[math]::Min(4096,$line.Length));Bytes=$item.Length})}
       }
      }finally{if($reader){$reader.Dispose()}elseif($stream){$stream.Dispose()}}
     }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcSearchError $snapshot ($path+': '+$_.Exception.Message)}
    if($snapshot.Results.Count -ge 1000){$snapshot.Complete=$false;$snapshot.LimitReason='1,000-result limit';break}
   }
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcSearchError $snapshot ($dir+': '+$_.Exception.Message)}
 }
 if($snapshot.BinarySkipped -or $snapshot.OversizeSkipped -or $snapshot.LinksSkipped){$snapshot.Complete=$false}
 return $snapshot
}
function Invoke-PcRipgrepSearch {
 param([string]$Root,[ValidateSet('Names','Contents')][string]$Mode,[string]$Pattern,[string]$Executable,[string]$FilePattern='*',[switch]$Regex,[switch]$CaseSensitive,[switch]$IncludeHidden,[switch]$IncludeBinary)
 $folder=Get-Item -LiteralPath $Root -Force -ErrorAction Stop
 if(-not $folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Choose a real directory, not a file or junction.'}
 if([string]::IsNullOrEmpty($Pattern)){throw 'Enter a search pattern.'}
 $snapshot=New-PcSearchSnapshot $folder.FullName 'ripgrep' $Mode $Pattern
 $snapshot.Note='Read-only native traversal: 1,000 loaded results, 120 seconds and 50 MiB content-file cap. Ripgrep globs match relative paths; PowerShell filters match file basenames. Ripgrep skips links by default and ignores ignore-files; binary/oversize skips are not individually counted by its JSON stream. Text previews are capped at 4,096 characters. Native file counts come from ripgrep; the PowerShell 100,000-entry traversal cap does not apply.'
 # A native engine owns traversal. No shell, expression evaluation or config expansion.
 $globOption=if($CaseSensitive){'--glob='}else{'--iglob='}
 $arguments=@('--no-config','--no-ignore','--color','never',($globOption+$FilePattern))
 if($IncludeHidden){$arguments+='--hidden'}
 if($Mode -eq 'Names'){$arguments+='--files'}else{
  $arguments+=@('--json','--stats','--line-number','--max-filesize','50M','--max-count','1000')
  if(-not $CaseSensitive){$arguments+='--ignore-case'}
  if(-not $Regex){$arguments+='--fixed-strings'}
  if($IncludeBinary){$arguments+='--text'}
  $arguments+=('--regexp='+$Pattern)
 }
 $arguments+=@('--',$folder.FullName)
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Executable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true
 $info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false)
 $info.Arguments=($arguments|ForEach-Object {ConvertTo-PcNativeArgument $_}) -join ' '
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$watch=[Diagnostics.Stopwatch]::StartNew();$natural=$false;$started=$false
 try{
  $null=$process.Start();$started=$true;$stderr=$process.StandardError.ReadToEndAsync();$read=$process.StandardOutput.ReadLineAsync()
  while($true){
   if($watch.Elapsed.TotalSeconds -ge 120 -or $snapshot.Results.Count -ge 1000){$snapshot.Complete=$false;$snapshot.LimitReason='Result/time limit';break}
   if(-not $read.Wait(100)){continue}
   $line=$read.GetAwaiter().GetResult();if($null -eq $line){$natural=$true;break}
   if($Mode -eq 'Names'){
    $snapshot.Files++
    if($snapshot.Files -gt 100000){$snapshot.Complete=$false;$snapshot.LimitReason='100,000-file limit';break}
    $match=if($CaseSensitive){[IO.Path]::GetFileName($line) -clike $Pattern}else{[IO.Path]::GetFileName($line) -like $Pattern}
    if($match){$snapshot.Results.Add([pscustomobject]@{Path=$line;Line=$null;Text='';Bytes=$null})}
   }else{
    $event=ConvertFrom-Json -InputObject $line -ErrorAction Stop
    if($event.type -eq 'begin'){$snapshot.Files++;if($snapshot.Files -gt 100000){$snapshot.Complete=$false;$snapshot.LimitReason='100,000-event-file limit';break}}
    if($event.type -eq 'match'){
     if(-not $event.data.path.text){throw 'Ripgrep returned a non-text path.'}
     $text=[string]$event.data.lines.text
     $snapshot.Results.Add([pscustomobject]@{Path=$event.data.path.text;Line=$event.data.line_number;Text=$text.Substring(0,[math]::Min(4096,$text.Length)).TrimEnd("`r","`n");Bytes=$null})
    }
    if($event.type -eq 'summary'){$snapshot.Files=$event.data.stats.searches}
   }
   $read=$process.StandardOutput.ReadLineAsync()
  }
  if(-not $natural -and -not $process.HasExited){$process.Kill()}
  if(-not $process.WaitForExit(5000)){throw 'Ripgrep did not exit after cancellation.'}
  $errorText=$stderr.GetAwaiter().GetResult()
  if($errorText){Add-PcSearchError $snapshot $errorText.Substring(0,[math]::Min(16000,$errorText.Length))}
  if($natural -and $process.ExitCode -notin @(0,1)){Add-PcSearchError $snapshot ('Ripgrep exit code '+$process.ExitCode)}
 }finally{if($started -and -not $process.HasExited){$process.Kill()};$process.Dispose()}
 return $snapshot
}
function Export-PcSearchResults($Snapshot) {
 $format=(Read-PcInput 'Export JSON or CSV [default JSON]').Trim()
 if(-not $format){$format='JSON'};if($format -notin @('JSON','CSV')){throw 'Choose JSON or CSV.'}
 $path=Read-PcInput ('Full export filename (.'+$format.ToLowerInvariant()+')')
 if([string]::IsNullOrWhiteSpace($path)){return}
 $full=[IO.Path]::GetFullPath($path)
 if($format -eq 'JSON'){$content=$Snapshot|ConvertTo-Json -Depth 15}
 else{
  $safe=@(foreach($row in $Snapshot.Results){$copy=[ordered]@{};foreach($p in $row.PSObject.Properties){$value=[string]$p.Value;if($value -match '^[=+@\-\t\r]'){$value="'"+$value};$copy[$p.Name]=$value};[pscustomobject]$copy})
  $content=($safe|ConvertTo-Csv -NoTypeInformation) -join "`r`n"
 }
 $file=[IO.File]::Open($full,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
 try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes($content);$file.Write($bytes,0,$bytes.Length)}finally{$file.Dispose()}
 Write-Host "Saved: $full" -ForegroundColor Green
 if($format -eq 'CSV'){Write-Host 'CSV contains loaded result rows only; use JSON for coverage/errors. Formula-like cells are prefixed with an apostrophe.'}
}
function Show-PcSearchResults($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$r=$Snapshot.Results[$i];[pscustomobject]@{Id=[string]$i;Label=($r.Path+$(if($r.Line){':'+$r.Line}else{''}));Detail=$r.Text;Record=$r}})
  $header=@("Engine: $($Snapshot.Engine) | Files: $($Snapshot.Files) | Loaded results: $($rows.Count)","Complete: $($Snapshot.Complete) | Limit: $($Snapshot.LimitReason) | Errors: $($Snapshot.ErrorCount)","Skipped binary: $($Snapshot.BinarySkipped) | Oversize: $($Snapshot.OversizeSkipped) | Links: $($Snapshot.LinksSkipped)")
  $result=Show-PcMenu -Title 'File and content search' -Items $rows -HeaderLines $header -State $state -Filterable -Commands @{E='Export loaded results';R='Coverage / errors'}
  switch($result.Action){
   'Back'{return}
   'Select'{$r=$result.Item.Record;Write-Host $r.Path;Write-Host ('Line: '+$r.Line);Write-Host (($r.Text -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' '));Wait-PcMenuReturn}
   'Command'{if($result.Command -eq 'E'){Export-PcSearchResults $Snapshot}else{$Snapshot|Select-Object Root,Engine,Mode,Pattern,StartedUtc,Complete,LimitReason,ErrorCount,Note|Format-List|Out-Host;foreach($errorText in $Snapshot.Errors){Write-Host ($errorText -replace '[\x00-\x1F\x7F]',' ')} };Wait-PcMenuReturn}
  }
 }
}
function Start-PcFileSearch {
 $state=@{}
 while($true){
  $engine=Read-PcCategoryMenu -Title 'Windows > File and content search' -Items @((New-PcMenuItem '1' 'PowerShell (built in)'),(New-PcMenuItem '2' 'ripgrep (existing or verified portable download)')) -State $state
  if($engine -eq 'B'){return}
  try{
   $executable=$null;if($engine -eq '2'){$executable=Get-PcRipgrep}
   $kind=(Read-PcInput '1: Find file names | 2: Search file contents').Trim();if($kind -notin @('1','2')){continue}
   $root=Read-PcInput 'Folder to search recursively'
   $pattern=Read-PcInput $(if($kind -eq '1'){'Filename wildcard (e.g. *invoice* or *.log)'}else{'Text or regex pattern'})
   $filePattern=Read-PcInput 'File filter [default *; e.g. *.log]';if(-not $filePattern){$filePattern='*'}
   $regex=$false;if($kind -eq '2'){$regex=(Read-PcInput 'Use regular expressions? [y/N]') -match '^(?i:y|yes)$'}
   $case=(Read-PcInput 'Case-sensitive? [y/N]') -match '^(?i:y|yes)$'
   $hidden=(Read-PcInput 'Include hidden/system files? [Y/n]') -notmatch '^(?i:n|no)$'
   $binary=$false;if($kind -eq '2'){$binary=(Read-PcInput 'Treat binary as text? [y/N]') -match '^(?i:y|yes)$'}
   $params=@{Root=$root;Mode=$(if($kind -eq '1'){'Names'}else{'Contents'});Pattern=$pattern;FilePattern=$filePattern;Regex=$regex;CaseSensitive=$case;IncludeHidden=$hidden;IncludeBinary=$binary}
   Write-Host 'Searching... Ctrl+C interrupts. Reparse points are skipped; loaded results are bounded.'
   $snapshot=if($engine -eq '2'){Invoke-PcRipgrepSearch @params -Executable $executable}else{Invoke-PcPowerShellSearch @params -Live}
   if($engine -eq '1'){
    Write-Host ("Search finished: {0} matches | {1} files | Errors: {2} | Complete: {3} | {4}" -f $snapshot.Results.Count,$snapshot.Files,$snapshot.ErrorCount,$snapshot.Complete,$snapshot.LimitReason)
    Write-Host 'Live matches remain above. Return to open the result browser and export options.'
    Wait-PcMenuReturn
   }
   Show-PcSearchResults $snapshot
  }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
 }
}
# END FILE SEARCH

# BEGIN LOCKS TIMELINE
function Test-PcHandlePublisher([string]$Path) {
 $signature=Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
 if($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or $signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Microsoft Corporation(?:,|$)'){throw 'Handle must have a valid Microsoft Authenticode signature.'}
}
function Get-PcHandlePackage {
 $arch=Get-PcSysinternalsArchitecture
 switch($arch){
  'arm64'{$name='handle64a.exe';$hash='21bd4ed38f08015f39f1653a1a4dccf19ce06cd44ee32720488a9096a306080d'}
  'x64'{$name='handle64.exe';$hash='24bafcc570cc9bbb6b6e6652a57a519e0464e3996891aaba6f55299cce20b04f'}
  default{$name='handle.exe';$hash='84c22579ca09f4fd8a8d9f56a6348c4ad2a92d4722c9f1213dd73c2f68a381e3'}
 }
 [pscustomobject]@{Version='5.0';Name=$name;Hash=$hash;ArchiveHash='279aaf8eccb6f79147f4dcc6ba091fb895c4cb8b199a0dd186a4c76bc519d2cd';Uri='https://download.sysinternals.com/files/Handle.zip'}
}
function Get-PcHandleExecutable {
 $package=Get-PcHandlePackage
 foreach($name in @($package.Name,'handle.exe')|Select-Object -Unique){$existing=Get-Command $name -CommandType Application -ErrorAction SilentlyContinue|Select-Object -First 1;if($existing){Test-PcHandlePublisher $existing.Source;return $existing.Source}}
 $root=Join-Path $env:LOCALAPPDATA 'Random-Toolkits';$cache=Join-Path $root ('win/cache/handle/'+$package.Version);$path=Join-Path $cache $package.Name
 Assert-ToolkitCleanupPath $path $root
 if(Test-Path -LiteralPath $path){if((Get-FileHash $path -Algorithm SHA256).Hash -ine $package.Hash){throw 'Cached Handle hash mismatch. Remove its cache through Toolkit cleanup.'};Test-PcHandlePublisher $path;return $path}
 Write-Host "Microsoft Sysinternals Handle portable package: $($package.Uri)`nCache: $path`nMicrosoft EULA prompts remain enabled. No PATH change."
 if((Read-Host 'Download and verify Handle? [y/N]') -notmatch '^(?i:y|yes)$'){throw 'Handle download cancelled.'}
 $null=[IO.Directory]::CreateDirectory($cache);Assert-ToolkitCleanupPath $path $root
 $zip=Join-Path $cache ('.download-'+[guid]::NewGuid().ToString('N')+'.zip');$temp=Join-Path $cache ('.extract-'+[guid]::NewGuid().ToString('N'))
 try{
  Invoke-WebRequest -UseBasicParsing -Uri $package.Uri -OutFile $zip -TimeoutSec 60 -ErrorAction Stop
  if((Get-FileHash $zip -Algorithm SHA256).Hash -ine $package.ArchiveHash){throw 'Handle archive hash mismatch; the upstream package may have changed. Nothing will run.'}
  Add-Type -AssemblyName System.IO.Compression;Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try{$entry=$archive.GetEntry($package.Name);if(-not $entry -or $entry.Length -gt 20MB){throw 'Unexpected Handle executable entry.'};[IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$temp,$false)}finally{$archive.Dispose()}
  if((Get-FileHash $temp -Algorithm SHA256).Hash -ine $package.Hash){throw 'Extracted Handle executable hash mismatch.'}
  Test-PcHandlePublisher $temp;Assert-ToolkitCleanupPath $path $root;[IO.File]::Move($temp,$path);return $path
 }finally{foreach($file in @($zip,$temp)){if(Test-Path -LiteralPath $file){Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue}}}
}
function ConvertFrom-PcHandleOutput([string[]]$Lines) {
 $header=-1
 for($i=0;$i -lt $Lines.Count;$i++){if($Lines[$i] -match '^"?Process"?\t"?PID"?\t'){$header=$i;break}}
 if($header -lt 0){
  if(($Lines -join "`n") -match '(?im)^No matching handles found\.?\s*$'){return}
  throw 'Handle output has no recognised tab-separated header. Inspect diagnostic output; no empty-result claim is made.'
 }
 foreach($row in @($Lines[$header..($Lines.Count-1)]|ConvertFrom-Csv -Delimiter "`t")){
  $pidValue=0
  if(-not [int]::TryParse([string]$row.PID,[ref]$pidValue) -or $pidValue -lt 0 -or -not $row.Process -or -not $row.Handle -or -not $row.Name){throw 'Malformed Handle result row.'}
  [pscustomobject]@{Process=[string]$row.Process;PID=$pidValue;Type=[string]$row.Type;Handle=[string]$row.Handle;Path=[string]$row.Name}
 }
}
function New-PcFileLockArguments([string]$Search) {
 $null=New-PcHandleArguments $Search
 @('-nobanner','-vt',$Search.Trim())
}
function Invoke-PcFileLockSearch([string]$Executable,[string]$Search) {
 $arguments=@(New-PcFileLockArguments $Search)
 $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Executable;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
 $info.Arguments=($arguments|ForEach-Object {ConvertTo-PcNativeArgument $_}) -join ' '
 $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$false;$lines=[Collections.Generic.List[string]]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$reason='';$errorText='';$exitCode=$null;$rows=@()
 try{
  $null=$process.Start();$started=$true;$stderr=$process.StandardError.ReadToEndAsync();$read=$process.StandardOutput.ReadLineAsync();$size=0
  while($true){
   if($watch.Elapsed.TotalSeconds -ge 120){$reason='120-second limit (including any native EULA prompt)';break}
   if(-not $read.Wait(100)){continue};$line=$read.GetAwaiter().GetResult();if($null -eq $line){break}
   $size+=$line.Length;if($size -gt 2MB -or $lines.Count -ge 5001){$reason='Output limit';break};$lines.Add($line);$read=$process.StandardOutput.ReadLineAsync()
  }
  if($reason -and -not $process.HasExited){$process.Kill()}
  if(-not $process.WaitForExit(5000)){throw 'Handle process did not exit.'}
  $exitCode=$process.ExitCode;$errorText=$stderr.GetAwaiter().GetResult()
  if(@($lines|Where-Object {$_ -match '(?i)access.*denied|error opening|unable to|failed to'}).Count){$errorText+=' Handle reported access/inspection errors; inspect raw output.'}
  try{$rows=@(ConvertFrom-PcHandleOutput $lines.ToArray())}catch{$errorText+=(' '+$_.Exception.Message)}
 }finally{if($started -and -not $process.HasExited){$process.Kill()};$process.Dispose()}
 [pscustomobject]@{Search=$Search;CapturedUtc=[datetime]::UtcNow.ToString('o');Executable=$Executable;ExitCode=$exitCode;Complete=([string]::IsNullOrEmpty($reason) -and [string]::IsNullOrEmpty($errorText) -and $exitCode -eq 0);LimitReason=$reason;Error=$errorText;Results=$rows;RawOutput=$lines.ToArray();Note='Case-insensitive path/name fragment matches, not proof of an exclusive lock. Processes and handles may change immediately. Empty results do not prove a file is unlocked. No handles are closed or processes terminated.'}
}
function Show-PcLockResults($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(for($i=0;$i -lt $Snapshot.Results.Count;$i++){$r=$Snapshot.Results[$i];[pscustomobject]@{Id=[string]$i;Label=($r.Process+' | PID '+$r.PID+' | '+$r.Path);Detail=($r.Type+' | handle '+$r.Handle);Record=$r}})
  $choice=Show-PcMenu -Title 'File lock finder (read only)' -Items $rows -State $state -Filterable -HeaderLines @("Search: $($Snapshot.Search)","Matches: $($rows.Count) | Complete: $($Snapshot.Complete) | Exit: $($Snapshot.ExitCode)",$Snapshot.Note) -Commands @{E='Export JSON/CSV';R='Diagnostics / raw output'}
  switch($choice.Action){
   'Back'{return}
   'Select'{$choice.Item.Record|Format-List|Out-Host;Wait-PcMenuReturn}
   'Command'{if($choice.Command -eq 'E'){Export-PcSearchResults $Snapshot}else{Write-Host (($Snapshot|ConvertTo-Json -Depth 10) -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')};Wait-PcMenuReturn}
  }
 }
}
function Start-PcFileLockFinder {
 $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.0';Commands=@();Admin=$true})
 if(-not $availability.Available){Write-Warning 'Run the toolkit in an Administrator terminal for Handle inspection. No automatic elevation is performed.';Wait-PcMenuReturn;return}
 try{
  Write-Host 'Read-only Handle inspection. No forced handle closing or process termination. Native Microsoft EULA acceptance remains explicit.'
  $search=Read-PcInput 'File/folder path or name fragment (not a wildcard)';$null=New-PcHandleArguments $search
  $executable=Get-PcHandleExecutable
  $snapshot=Invoke-PcFileLockSearch -Executable $executable -Search $search
  Show-PcLockResults $snapshot
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
}
function Get-PcChangeSources {
 @(
  [pscustomobject]@{Category='Software installer';Log='Application';Provider='MsiInstaller';Ids=@(1033,1034,11707,11708,11724)}
  [pscustomobject]@{Category='Windows Update';Log='System';Provider='Microsoft-Windows-WindowsUpdateClient';Ids=@(19,20,21)}
  [pscustomobject]@{Category='Windows Update';Log='Microsoft-Windows-WindowsUpdateClient/Operational';Provider='Microsoft-Windows-WindowsUpdateClient';Ids=@(19,20,21,43,44)}
  [pscustomobject]@{Category='Services (install/start type)';Log='System';Provider='Service Control Manager';Ids=@(7040,7045)}
  [pscustomobject]@{Category='Device configuration';Log='Microsoft-Windows-Kernel-PnP/Configuration';Provider='Microsoft-Windows-Kernel-PnP';Ids=@(400,410,411,420,430,442)}
  [pscustomobject]@{Category='Driver installation';Log='System';Provider='Microsoft-Windows-UserPnp';Ids=@(20001)}
 )
}
function Get-PcChangePresentation($Record) {
 $action='Event recorded';$color='Gray';$badge='EVENT';$badgeColor='Gray';$subject='';$change='';$data=@{}
 try{
  if($Record.Xml -and $Record.Xml.Length -le 1MB){
   $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null
   $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($Record.Xml),$settings)
   try{$document=[Xml.XmlDocument]::new();$document.XmlResolver=$null;$document.Load($reader)}finally{$reader.Dispose()}
   foreach($node in $document.SelectNodes("//*[local-name()='EventData']/*[local-name()='Data']")){
    $name=$node.GetAttribute('Name');if($name -and -not $data.ContainsKey($name)){$data[$name]=$node.InnerText}
   }
  }
 }catch{} # Display enrichment never drops original evidence.
 switch([string]$Record.Provider){
  'MsiInstaller'{
   $badge='SOFTWARE';$badgeColor='Blue'
   switch([int]$Record.EventId){11707{$action='Installed';$color='Green'} 11724{$action='Removed';$color='Magenta'} 11708{$action='Install failed';$color='Red'} 1033{$action='Installation reported';$color='Cyan'} 1034{$action='Removal reported';$color='Magenta'}}
   foreach($key in @('ProductName','param1')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Microsoft-Windows-WindowsUpdateClient'{
   $badge='UPDATE';$badgeColor='Cyan'
   switch([int]$Record.EventId){19{$action='Installed';$color='Green'} 20{$action='Install failed';$color='Red'} 21{$action='Restart required';$color='Yellow'} default{$action='Update activity';$color='Cyan'}}
   foreach($key in @('updateTitle','Title','UpdateName')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Service Control Manager'{
   $badge='SERVICE';$badgeColor='DarkYellow'
   if($Record.EventId -eq 7040){$action='Start type changed';$color='Yellow';$subject=$data['param1'];if($data['param2'] -and $data['param3']){$change=$data['param2']+' -> '+$data['param3']}}
   elseif($Record.EventId -eq 7045){$action='Service installed';$color='Cyan';$subject=$data['ServiceName'];if($data['ImagePath']){$change='Image: '+$data['ImagePath']}}
  }
  'Microsoft-Windows-Kernel-PnP'{
   $badge='DEVICE';$badgeColor='Magenta'
   switch([int]$Record.EventId){400{$action='Device configured';$color='Cyan'} 410{$action='Device started';$color='Cyan'} 411{$action='Device start problem';$color='Red'} 420{$action='Device removed';$color='Magenta'} 442{$action='Migration warning';$color='Yellow'} default{$action='Device activity';$color='Cyan'}}
   foreach($key in @('DeviceInstanceId','DeviceId','DriverName')){if($data[$key]){$subject=$data[$key];break}}
  }
  'Microsoft-Windows-UserPnp'{
   $badge='DRIVER';$badgeColor='DarkCyan';$action='Driver install reported';$color='Cyan'
   foreach($key in @('DriverName','DeviceInstanceId','DeviceId')){if($data[$key]){$subject=$data[$key];break}}
  }
 }
 if(-not $subject){$subject=([string]$Record.Message -split '[\r\n]+')[0];if(-not $subject){$subject='No readable message; inspect event evidence'}}
 $subject=($subject -replace '[\x00-\x1F\x7F]',' ').Trim();$change=($change -replace '[\x00-\x1F\x7F]',' ').Trim()
 [pscustomobject]@{Action=$action;Color=$color;Badge=$badge;BadgeColor=$badgeColor;Subject=$subject;Change=$change}
}
function New-PcChangeMenuRow($Record) {
 $p=Get-PcChangePresentation $Record
 $time=if($Record.TimeUtc){try{([datetimeoffset]$Record.TimeUtc).UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss')+'Z'}catch{[string]$Record.TimeUtc}}else{'Time unavailable'}
 $summary=$p.Subject+$(if($p.Change){' | '+$p.Change}else{''})
 $source=$Record.Provider+' | Event '+$Record.EventId+' | Record '+$Record.RecordId+' | '+$Record.Log
 [pscustomobject]@{Id=($Record.Log+'#'+$Record.RecordId);Label=($time+' ['+$p.Badge+'] '+$p.Action);LabelParts=@([pscustomobject]@{Text=($time+' ');Color='Gray'},[pscustomobject]@{Text=('['+$p.Badge+'] ');Color=$p.BadgeColor},[pscustomobject]@{Text=$p.Action;Color=$p.Color});Detail=@($summary,$source);DetailParts=@([pscustomobject]@{Text=$p.Subject;Color='White'},[pscustomobject]@{Text=$(if($p.Change){' | '+$p.Change}else{''});Color='Yellow'});SearchText=($Record.Category+' '+$Record.Message+' '+$p.Subject+' '+$p.Change);Record=$Record}
}
function ConvertTo-PcChangeRecord($Event,$Source) {
 $message='';$messageError=''
 try{$message=[string]$Event.Message}catch{$messageError=$_.Exception.Message}
 $xml='';try{$xml=[string]$Event.ToXml();if($xml.Length -gt 1MB){$xml=$xml.Substring(0,1MB);$messageError+=' Event XML preview truncated.'}}catch{$messageError+=' XML unavailable: '+$_.Exception.Message}
 [pscustomobject]@{TimeUtc=$(if($Event.TimeCreated){$Event.TimeCreated.ToUniversalTime().ToString('o')}else{$null});Category=$Source.Category;Log=[string]$Event.LogName;Provider=[string]$Event.ProviderName;EventId=$Event.Id;RecordId=$Event.RecordId;Computer=[string]$Event.MachineName;Message=$message;MessageError=$messageError;Xml=$xml}
}
function Get-PcRecentChanges {
 param([ValidateRange(1,2160)][int]$Hours=168,[ValidateRange(1,1000)][int]$PerSource=500)
 $end=[datetime]::UtcNow;$start=$end.AddHours(-$Hours);$rows=[Collections.Generic.List[object]]::new();$coverage=[Collections.Generic.List[object]]::new()
 foreach($source in @(Get-PcChangeSources)){
  $status='Available';$errorText='';$events=@();$truncated=$false;$oldest=$null
  try{
   $log=Get-WinEvent -ListLog $source.Log -ErrorAction Stop
   if(-not $log.IsEnabled){$status='Disabled'}else{
    try{$first=Get-WinEvent -LogName $source.Log -Oldest -MaxEvents 1 -ErrorAction Stop;$oldest=$first.TimeCreated.ToUniversalTime().ToString('o')}catch{if($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound'){$errorText='Oldest retained event unavailable: '+$_.Exception.Message}}
    $filter=@{LogName=$source.Log;ProviderName=$source.Provider;Id=$source.Ids;StartTime=$start;EndTime=$end}
    try{$events=@(Get-WinEvent -FilterHashtable $filter -MaxEvents ($PerSource+1) -ErrorAction Stop)}catch{if($_.FullyQualifiedErrorId -notmatch 'NoMatchingEventsFound'){throw}}
    if($events.Count -gt $PerSource){$truncated=$true;$status='Capped';$events=@($events|Select-Object -First $PerSource)}
    elseif(-not $events.Count){$status='No matching events'}
    foreach($event in $events){$rows.Add((ConvertTo-PcChangeRecord $event $source))}
   }
  }catch{$status='Unavailable';$errorText=$_.Exception.Message}
  $coverage.Add([pscustomobject]@{Category=$source.Category;Log=$source.Log;Provider=$source.Provider;EventIds=$source.Ids;Status=$status;Loaded=$events.Count;Truncated=$truncated;OldestRetainedUtc=$oldest;RetentionGap=([string]::IsNullOrEmpty($oldest) -or [datetimeoffset]$oldest -gt [datetimeoffset]$start);Error=$errorText})
 }
 $results=@($rows.ToArray()|Sort-Object @{Expression='TimeUtc';Descending=$true},Log,RecordId)
 [pscustomobject]@{StartUtc=$start.ToString('o');EndUtc=$end.ToString('o');CapturedUtc=[datetime]::UtcNow.ToString('o');Results=$results;Coverage=$coverage.ToArray();Complete=(@($coverage|Where-Object {$_.Status -in @('Disabled','Unavailable','Capped') -or $_.RetentionGap -or $_.Error}).Count -eq 0);Note='Selected retained event records only, not a complete change history or proof of causation. Installer events exclude many non-MSI/portable installs. Device/start events do not prove a new driver package. Service configuration coverage is install/start-type events only. Missing logs, disabled logging, retention and clearing can hide changes. Times are UTC; provider messages may be unavailable.'}
}
function Show-PcChangeDetails($Record) {
 $p=Get-PcChangePresentation $Record
 $clean={param($value)([string]$value -replace '[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]',' ')}
 Write-Host ("`n["+$p.Badge+'] '+$p.Action) -ForegroundColor $p.Color
 Write-Host (& $clean $p.Subject) -ForegroundColor White
 if($p.Change){Write-Host (& $clean $p.Change) -ForegroundColor Yellow}
 Write-Host ('UTC: '+$Record.TimeUtc+' | '+$Record.Computer) -ForegroundColor Cyan
 Write-Host (& $clean ($Record.Log+' | '+$Record.Provider+' | Event '+$Record.EventId+' | Record '+$Record.RecordId)) -ForegroundColor DarkGray
 Write-Host "`nFull source message" -ForegroundColor Cyan
 Write-Host (& $clean $Record.Message)
 if($Record.MessageError){Write-Warning (& $clean $Record.MessageError)}
 Write-Host "`nX: raw XML | Enter / Esc / Backspace / Q: back"
 $choice=Read-PcMenuInput (Test-PcMenuKeyboard)
 if($choice -eq 'X'){Write-Host (& $clean $Record.Xml);Wait-PcMenuReturn}
}
function Show-PcRecentChanges($Snapshot) {
 $state=@{}
 while($true){
  $rows=@(foreach($record in $Snapshot.Results){New-PcChangeMenuRow $record})
  $counts=(@($Snapshot.Results|Group-Object Category|ForEach-Object {$_.Name+': '+$_.Count}) -join ' | ')
  $choice=Show-PcMenu -Title 'Recent changes timeline (read only)' -Items $rows -State $state -Filterable -DetailLines 1 -HeaderLines @("UTC window: $($Snapshot.StartUtc) to $($Snapshot.EndUtc)","Loaded events: $($rows.Count) | Coverage complete: $($Snapshot.Complete)",$counts,'Green: installed | Yellow: change/restart | Red: failure/problem | Magenta: removal. Colors describe events, not security verdicts.','Selected logs only. R: coverage and limits; E: export; T: refresh same lookback.') -Commands @{E='Export JSON/CSV';R='Coverage';T='Refresh'}
  switch($choice.Action){
   'Back'{return}
   'Select'{Show-PcChangeDetails $choice.Item.Record}
   'Command'{switch($choice.Command){'E'{Export-PcSearchResults $Snapshot;Wait-PcMenuReturn} 'R'{$Snapshot.Coverage|Format-Table -AutoSize -Wrap|Out-Host;Write-Host $Snapshot.Note;Wait-PcMenuReturn} 'T'{$hours=[int][math]::Round(([datetime]$Snapshot.EndUtc-[datetime]$Snapshot.StartUtc).TotalHours);$Snapshot=Get-PcRecentChanges -Hours $hours}}}
  }
 }
}
function Start-PcRecentChanges {
 try{
  $choice=Read-PcCategoryMenu -Title 'Windows > Recent changes' -Items @((New-PcMenuItem '1' 'Last 24 hours'),(New-PcMenuItem '2' 'Last 7 days'),(New-PcMenuItem '3' 'Custom lookback (hours, up to 90 days)')) -State @{}
  $hours=switch($choice){'1'{24} '2'{168} '3'{$value=Read-PcInput 'Lookback hours (1-2160)';$number=0;if(-not [int]::TryParse($value,[ref]$number) -or $number -lt 1 -or $number -gt 2160){throw 'Choose 1-2160 hours.'};$number} default{return}}
  Write-Host 'Reading retained Windows event logs...'
  Show-PcRecentChanges (Get-PcRecentChanges -Hours $hours)
 }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
}
# END LOCKS TIMELINE


# BEGIN HYPERV TROUBLESHOOTING
# Local-host troubleshooting. Changes require explicit saved-state or emergency-worker confirmation.
function Assert-PcHyperVCommands([string[]]$Names) {
    $missing=@($Names|Where-Object {-not (Get-Command -Name $_ -ErrorAction SilentlyContinue)})
    if($missing.Count){throw ('Missing Hyper-V/Windows commands: '+($missing -join ', ')+'. Install/enable the appropriate Hyper-V management tools separately. Nothing was installed.')}
}
function Get-PcHyperVHost {
    # Use the runtime identity, not an editable environment variable that could redirect a "local" query.
    [string][Environment]::MachineName
}
function Get-PcHyperVSelectedVm([guid]$Id) {
    Assert-PcHyperVCommands @('Get-VM')
    $hostName=Get-PcHyperVHost
    $rows=@(Get-VM -Id $Id -ComputerName $hostName -ErrorAction Stop)
    if($rows.Count -ne 1 -or [guid]$rows[0].Id -ne $Id){throw 'The selected VM is no longer uniquely available on this host. Select it again.'}
    # Do not let a moved VM or remote object silently change the target of an action.
    if([string]$rows[0].ComputerName -ine $hostName){throw 'The VM object does not identify this local host. Remote/cluster-owner substitution is not supported.'}
    $rows[0]
}
function Select-PcHyperVVm([switch]$SavedOnly) {
    Assert-PcHyperVCommands @('Get-VM')
    $hostName=Get-PcHyperVHost;$state=@{}
    while($true){
        $vms=@(Get-VM -ComputerName $hostName -ErrorAction Stop|Select-Object -First 501)
        if($vms.Count -gt 500){Write-Warning 'VM inventory is capped at 500 entries. Some VMs are not shown.';$vms=@($vms|Select-Object -First 500)}
        $items=@(foreach($vm in @($vms|Where-Object {-not $SavedOnly -or [string]$_.State -in @('Saved','SavedCritical')}|Sort-Object Name,Id)){
            [pscustomobject]@{Id=([guid]$vm.Id).ToString();Label=(ConvertTo-PcBrowserDisplayText ([string]$vm.State+' | '+$vm.Name));Detail=('VM ID: '+$vm.Id+' | Host: '+$vm.ComputerName);Data=$vm
                LabelParts=@([pscustomobject]@{Text=([string]$vm.State+' | ');Color=$(if([string]$vm.State -in @('Saved','SavedCritical')){'Yellow'}else{'Cyan'})},[pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText $vm.Name);Color='White'})}
        })
        $choice=Show-PcMenu -Title 'Windows > Hyper-V > Select VM' -Items $items -State $state -Filterable -Refreshable -HeaderLines @("Local host: $hostName",$(if($SavedOnly){'Saved-state removal: only VMs currently reported as Saved or SavedCritical are shown.'}else{'Read-only inventory. Select a VM by arrows + Enter or its number.'})) -EmptyMessage 'No eligible VMs visible. Check host, state and Hyper-V permissions; R refreshes.'
        switch($choice.Action){'Back'{return $null}'Refresh'{continue}'Select'{return (Get-PcHyperVSelectedVm ([guid]$choice.Item.Id))}}
    }
}
function New-PcHyperVReport($Vm,[string]$Kind) {
    [pscustomobject]@{Kind=$Kind;Host=(Get-PcHyperVHost);VMId=([guid]$Vm.Id).ToString();VMName=[string]$Vm.Name;CapturedUtc=[datetime]::UtcNow.ToString('o');Complete=$true
        Results=[Collections.Generic.List[object]]::new();Coverage=[Collections.Generic.List[object]]::new()
        Note='Local-host evidence, not an atomic snapshot or a definitive root cause. VM migration, state changes, permissions and event retention can affect coverage. No VM start/stop, checkpoint creation/deletion, disk repair, mounting or merging is performed. Saved-state removal is a separate confirmed action.'}
}
function Add-PcHyperVEvidence($Report,[string]$Kind,[string]$Status,[string]$Name,[string]$Source,$Data,[string]$Detail='') {
    $Report.Results.Add([pscustomobject]@{Kind=$Kind;Status=$Status;Name=$Name;Source=$Source;Data=($Data|ConvertTo-Json -Depth 7 -Compress);Detail=$Detail})
}
function Add-PcHyperVCoverage($Report,[string]$Source,[string]$Status,[string]$Detail) {
    if($Status -ne 'READ'){$Report.Complete=$false}
    $Report.Coverage.Add([pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail})
}
function Test-PcHyperVEventIdentity([string]$Xml,[guid]$Id) {
    # Match GUID values from structured event data, never localized message text or a VM-name substring.
    $settings=[Xml.XmlReaderSettings]::new();$settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit;$settings.XmlResolver=$null
    $reader=[Xml.XmlReader]::Create([IO.StringReader]::new($Xml),$settings)
    try{
        $doc=[Xml.XmlDocument]::new();$doc.XmlResolver=$null;$doc.Load($reader)
        foreach($node in $doc.SelectNodes('//*[local-name()="EventData"]/* | //*[local-name()="UserData"]//*[not(*)] | //*[local-name()="UserData"]//@*')){
            $candidate=[guid]::Empty
            if([guid]::TryParse($node.InnerText.Trim(),[ref]$candidate) -and $candidate -eq $Id){return $true}
        }
    }finally{$reader.Dispose()}
    return $false
}
function Get-PcHyperVFailureReport([guid]$Id,[ValidateRange(1,168)][int]$Hours=24) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'VM failure diagnostics'
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,ComputerName,State,Status,OperationalStatus,PrimaryStatusDescription,SecondaryStatusDescription,Generation,Version,Path,ConfigurationLocation,SnapshotFileLocation,SmartPagingFilePath,MemoryAssigned,ProcessorCount,Uptime) 'Reported state/status and paths; no failure cause is inferred from state alone.'
    try{
        Add-PcHyperVEvidence $report 'Service' 'INFO' 'Virtual Machine Management' 'vmms' (Get-Service -Name vmms -ErrorAction Stop|Select-Object Name,Status,StartType) 'Status only; no service action.'
    }catch{Add-PcHyperVCoverage $report 'vmms' 'UNKNOWN' $_.Exception.Message}
    foreach($log in @('Microsoft-Windows-Hyper-V-VMMS/Admin','Microsoft-Windows-Hyper-V-Worker/Admin')){
        try{
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$log;StartTime=(Get-Date).AddHours(-$Hours)} -MaxEvents 201 -ErrorAction Stop)
            if($events.Count -gt 200){Add-PcHyperVCoverage $report $log 'LIMIT' 'Only the newest 200 events in this host log are inspected. Older VM-specific events may be omitted.'}
            $matched=0;$context=0
            foreach($event in @($events|Select-Object -First 200)){
                try{
                    $xml=$event.ToXml();if($xml.Length -gt 64KB){throw 'Event XML exceeds 64 KiB; not parsed.'}
                    $isVm=Test-PcHyperVEventIdentity $xml $Id
                    if(-not $isVm -and ($event.Level -notin @(1,2,3) -or $context -ge 20)){continue}
                    $scope=if($isVm){$matched++;'VM GUID match'}else{$context++;'HOST CONTEXT - not attributed to selected VM'}
                    $message='';try{$message=[string]$event.Message}catch{Add-PcHyperVCoverage $report $log 'UNKNOWN' ('Message formatting failed for record '+$event.RecordId)}
                    if($message.Length -gt 16KB){$message=$message.Substring(0,16KB)+' [TRUNCATED]';Add-PcHyperVCoverage $report $log 'LIMIT' 'Formatted message truncated at 16 KiB.'}
                    $status=if($event.Level -in @(1,2)){'FAIL'}elseif($event.Level -eq 3){'WARNING'}else{'INFO'}
                    Add-PcHyperVEvidence $report 'Event' $status ($scope+' | Event '+$event.Id) $log ([ordered]@{Scope=$scope;EventId=$event.Id;RecordId=$event.RecordId;TimeUtc=$event.TimeCreated.ToUniversalTime().ToString('o');Provider=$event.ProviderName;Level=$event.Level;Message=$message;Xml=$xml}) 'Event severity is historical evidence, not proof of a current VM failure or a diagnosis.'
                }catch{Add-PcHyperVCoverage $report $log 'UNKNOWN' ('Record '+$event.RecordId+': '+$_.Exception.Message)}
            }
            Add-PcHyperVCoverage $report $log 'READ' ("Last $Hours hours; VM GUID matches: $matched; unassigned host warnings/errors: $context. No matches does not prove absence of VM failures.")
        }catch{
            if($_.FullyQualifiedErrorId -like 'NoMatchingEventsFound*'){Add-PcHyperVCoverage $report $log 'READ' "No retained events matched the $Hours-hour query; not proof of no failures."}
            else{Add-PcHyperVCoverage $report $log 'UNKNOWN' $_.Exception.Message}
        }
    }
    $report
}
function Get-PcHyperVDiskPath([string]$Path) {
    if(-not [IO.Path]::IsPathRooted($Path) -or $Path.StartsWith('\\')){throw 'Relative/SMB/device disk paths are outside local disk inspection scope.'}
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT -and $Path -notmatch '^[A-Za-z]:[\\/]'){throw 'Only fully qualified local drive paths are inspected.'}
    [IO.Path]::GetFullPath($Path)
}
function Read-PcHyperVDiskChain($Report,[string]$Path,[string]$Origin,$Watch) {
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase);$depth=0
    while($Path){
        if($depth -ge 32 -or $Report.Results.Count -ge 2000 -or $Watch.Elapsed.TotalSeconds -ge 30){Add-PcHyperVCoverage $Report $Origin 'LIMIT' 'Disk collection capped at 32 parents per chain, 2,000 findings and a 30-second budget checked between calls.';return}
        try{$full=Get-PcHyperVDiskPath $Path}catch{Add-PcHyperVCoverage $Report $Path 'UNKNOWN' $_.Exception.Message;return}
        if(-not $seen.Add($full)){Add-PcHyperVEvidence $Report 'Disk chain' 'FAIL' 'Parent cycle' $full $Origin 'A repeated path was observed; no repair attempted.';Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Cycle prevents chain traversal.';return}
        try{
            $item=Get-Item -LiteralPath $full -Force -ErrorAction Stop
            if($item.PSIsContainer){throw 'Disk path is a directory.'}
            $disks=@(Get-VHD -Path $full -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
            if($disks.Count -ne 1){throw 'Expected exactly one virtual disk metadata result.'};$disk=$disks[0]
            Add-PcHyperVEvidence $Report 'Disk chain' 'INFO' ($Origin+' | depth '+$depth) $full ($disk|Select-Object Path,VhdFormat,VhdType,FileSize,Size,ParentPath,DiskIdentifier,Attached) 'Metadata only; chain accessibility is not guest filesystem integrity or proof that a merge is safe.'
            try{
                if(Get-Command Get-Volume -ErrorAction SilentlyContinue){
                    $volume=Get-Volume -FilePath $full -ErrorAction Stop|Select-Object Path,FileSystemLabel,FileSystem,Size,SizeRemaining,HealthStatus
                    Add-PcHyperVEvidence $Report 'Storage' 'INFO' 'Containing volume' $full $volume 'Reported free space is a snapshot, not an estimate of merge/checkpoint requirements.'
                }else{Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Get-Volume unavailable; free space not determined.'}
            }catch{Add-PcHyperVCoverage $Report $full 'UNKNOWN' ('Volume/free space: '+$_.Exception.Message)}
            $parent=[string]$disk.ParentPath
            if([string]$disk.VhdType -eq 'Differencing' -and -not $parent){Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Differencing disk has no reported parent; chain cannot be verified.';return}
            if($parent -and -not [IO.Path]::IsPathRooted($parent)){$parent=Join-Path ([IO.Path]::GetDirectoryName($full)) $parent}
            $Path=$parent;$depth++
        }catch{
            $status=if($_.CategoryInfo.Category -eq 'ObjectNotFound'){'FAIL'}else{'UNKNOWN'}
            Add-PcHyperVEvidence $Report 'Disk chain' $status ('Cannot inspect '+$Origin) $full $null $_.Exception.Message
            Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Could not continue this chain; missing, in-use, permissions and metadata errors require investigation.';return
        }
    }
}
function Test-PcHyperVReadBudget($Report,$Watch,[string]$Source) {
    if($Watch.Elapsed.TotalSeconds -ge 30 -or $Report.Results.Count -ge 2000){Add-PcHyperVCoverage $Report $Source 'LIMIT' '30-second budget or 2,000 findings reached; checked between native calls.';return $false}
    return $true
}
function Read-PcHyperVVhdTests($Report,$Roots) {
    if(-not (Get-Command Test-VHD -ErrorAction SilentlyContinue)){Add-PcHyperVCoverage $Report 'Test-VHD' 'UNKNOWN' 'Test-VHD is unavailable; metadata findings are retained. Nothing was installed.';return}
    $watch=[Diagnostics.Stopwatch]::StartNew();$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try{
        foreach($root in $Roots){
            if(-not (Test-PcHyperVReadBudget $Report $watch 'Test-VHD')){return}
            try{$full=Get-PcHyperVDiskPath $root.Path}catch{Add-PcHyperVCoverage $Report ([string]$root.Path) 'UNKNOWN' $_.Exception.Message;continue}
            if($seen.Contains($full)){continue}
            if($seen.Count -ge 64){Add-PcHyperVCoverage $Report 'Test-VHD' 'LIMIT' 'Usability testing capped at 64 distinct active/checkpoint disk roots.';return}
            $null=$seen.Add($full)
            try{
                # Test leaf roots once; the cmdlet determines usability of their disk chains.
                $result=@(Test-VHD -Path $full -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
                if($result.Count -ne 1 -or $result[0] -isnot [bool]){throw 'Test-VHD did not return one Boolean result; usability is unknown.'}
                $status=if($result[0]){'INFO'}else{'FAIL'}
                Add-PcHyperVEvidence $Report 'Disk usability' $status ('Test-VHD | '+$root.Origin) $full ([ordered]@{NativeResult=$result[0];Host=(Get-PcHyperVHost);Origin=$root.Origin}) $(if($result[0]){'Test-VHD returned true: usable under these test conditions. This does not certify guest filesystem integrity or safe repair/merge.'}else{'Test-VHD returned false: not usable under these test conditions. This does not by itself identify corruption or its cause.'})
                Add-PcHyperVCoverage $Report $full 'READ' 'Native Test-VHD completed; no mounting, repair, persistent-reservation test or VM state change requested.'
            }catch{
                Add-PcHyperVEvidence $Report 'Disk usability' 'UNKNOWN' ('Test-VHD | '+$root.Origin) $full $null $_.Exception.Message
                Add-PcHyperVCoverage $Report $full 'UNKNOWN' 'Test-VHD could not complete. In-use, access, availability and metadata errors require investigation; no Boolean result was inferred.'
            }
        }
        if(-not $seen.Count){Add-PcHyperVCoverage $Report 'Test-VHD' 'UNKNOWN' 'No eligible local VHD paths were available for usability testing.'}
    }finally{$watch.Stop()}
}
function Get-PcHyperVDiskReport {
    param([guid]$Id,[switch]$TestUsability)
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Disk and checkpoint inspection';$watch=[Diagnostics.Stopwatch]::StartNew();$roots=[Collections.Generic.List[object]]::new()
    Assert-PcHyperVCommands @('Get-VMHardDiskDrive','Get-VMSnapshot','Get-VHD')
    try{
        $drives=@(Get-VMHardDiskDrive -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($drives.Count -gt 128){Add-PcHyperVCoverage $report 'Active disks' 'LIMIT' 'Active attachments capped at 128.'}
        foreach($drive in @($drives|Select-Object -First 128)){
            Add-PcHyperVEvidence $report 'Attachment' 'INFO' 'Active disk' 'Get-VMHardDiskDrive' ($drive|Select-Object Path,DiskNumber,ControllerType,ControllerNumber,ControllerLocation)
            if($drive.Path){$roots.Add([pscustomobject]@{Path=$drive.Path;Origin='Active disk'})}else{Add-PcHyperVCoverage $report 'Pass-through disk' 'UNKNOWN' 'Attachment has no VHD path. Physical/pass-through disks are not inspected.'}
        }
        Add-PcHyperVCoverage $report 'Active disks' 'READ' ('Loaded attachments: '+$drives.Count)
    }catch{Add-PcHyperVCoverage $report 'Active disks' 'UNKNOWN' $_.Exception.Message}
    try{
        $checkpoints=@(Get-VMSnapshot -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($checkpoints.Count -gt 128){Add-PcHyperVCoverage $report 'Checkpoints' 'LIMIT' 'Checkpoint inventory capped at 128.'}
        foreach($checkpoint in @($checkpoints|Select-Object -First 128)){
            if($watch.Elapsed.TotalSeconds -ge 30){Add-PcHyperVCoverage $report 'Checkpoints' 'LIMIT' '30-second budget reached between calls.';break}
            Add-PcHyperVEvidence $report 'Checkpoint' 'INFO' $checkpoint.Name 'Get-VMSnapshot' ($checkpoint|Select-Object Id,Name,SnapshotType,CreationTime,ParentSnapshotId,ParentSnapshotName)
            try{
                $checkpointDrives=@(Get-VMHardDiskDrive -VMSnapshot $checkpoint -ErrorAction Stop|Select-Object -First 129)
                if($checkpointDrives.Count -gt 128){Add-PcHyperVCoverage $report ([string]$checkpoint.Id) 'LIMIT' 'Checkpoint disk attachments capped at 128.'}
                foreach($drive in @($checkpointDrives|Select-Object -First 128)){
                    if($roots.Count -ge 256){Add-PcHyperVCoverage $report 'Checkpoint disks' 'LIMIT' 'Disk roots capped at 256.';break}
                    if($drive.Path){$roots.Add([pscustomobject]@{Path=$drive.Path;Origin=('Checkpoint '+$checkpoint.Id)})}else{Add-PcHyperVCoverage $report 'Checkpoint disk' 'UNKNOWN' 'Attachment has no VHD path.'}
                }
            }catch{Add-PcHyperVCoverage $report ([string]$checkpoint.Id) 'UNKNOWN' $_.Exception.Message}
        }
        Add-PcHyperVCoverage $report 'Checkpoints' 'READ' ('Loaded checkpoints: '+$checkpoints.Count)
    }catch{Add-PcHyperVCoverage $report 'Checkpoints' 'UNKNOWN' $_.Exception.Message}
    foreach($root in $roots){Read-PcHyperVDiskChain $report $root.Path $root.Origin $watch}
    $watch.Stop()
    if($TestUsability){$report.Kind='Virtual disk usability test';Read-PcHyperVVhdTests $report $roots}
    $report
}
function ConvertTo-PcHyperVIntegrationStatusNames($Value) {
    # Enum member names are invariant; localized description text is never used for classification.
    # Bare numbers/unknown deserialized values are retained, not mapped using guessed vendor codes.
    foreach($item in @($Value)){
        foreach($part in ([string]$item -split ',')){if($part.Trim()){$part.Trim()}}
    }
}
function Get-PcHyperVIntegrationInterpretation($Service,[string]$VmState) {
    $primary=@(ConvertTo-PcHyperVIntegrationStatusNames $Service.PrimaryOperationalStatus)
    $secondary=@(ConvertTo-PcHyperVIntegrationStatusNames $Service.SecondaryOperationalStatus)
    $all=@($primary)+@($secondary);$enabled=$null
    if($Service.Enabled -is [bool]){$enabled=[bool]$Service.Enabled}
    elseif($Service.Enabled -is [string]){$parsed=$false;if([bool]::TryParse($Service.Enabled.Trim(),[ref]$parsed)){$enabled=$parsed}}
    $result=[pscustomobject]@{Status='UNKNOWN';Summary='Cannot interpret status';Meaning='The reported fields do not establish this service readiness.';NextCheck='Inspect the original operational values and host/guest support; re-query using the supported Hyper-V PowerShell module.';Enabled=$enabled;Assessed=$false;Primary=$primary;Secondary=$secondary}
    if($null -eq $enabled){$result.Summary='Enabled state unavailable';return $result}
    if(-not $enabled){$result.Status='INFO';$result.Summary='Disabled in host configuration';$result.Meaning='This integration capability is disabled for this VM; that may be intentional, not a guest failure.';$result.NextCheck='Review whether this capability is needed and supported before changing its configuration.';return $result}
    if($VmState -in @('Off','Saved','SavedCritical','Paused','PausedCritical')){
        $result.Status='INFO';$result.Summary=('Not assessed - VM '+$VmState);$result.Meaning='Live guest readiness is not assessed while the VM is stopped, saved or paused. Reported status may be stale.';$result.NextCheck='If live readiness is needed, collect again when the VM is intentionally running.';return $result
    }
    if($VmState -in @('Starting','Stopping','Saving','Pausing','Resuming','Reset','FastSaved','FastSaving','ForceShutdown','ForceReboot')){
        $result.Status='INFO';$result.Summary=('Not assessed - VM transitioning ('+$VmState+')');$result.Meaning='The VM is changing state; integration status during the transition is not a stable readiness result.';$result.NextCheck='Wait for the intended VM state transition to finish, then collect again.';return $result
    }
    if($VmState -eq 'RunningCritical'){$result.Status='WARNING';$result.Summary='VM reports RunningCritical';$result.Meaning='The VM has a critical running state; service values are retained without certifying readiness.';$result.NextCheck='Review VM failure diagnostics and VMMS/Worker events before interpreting service readiness.';return $result}
    if($VmState -ne 'Running'){$result.Summary=('VM state not assessed ('+$VmState+')');return $result}
    $result.Assessed=$true
    if(@($all|Where-Object {$_ -in @('Error','NonRecoverableError','SupportingEntityInError','Aborted')}).Count){
        $result.Status='FAIL';$result.Summary='Service reports an error';$result.Meaning='The host reports an error for this enabled integration channel on a running VM; it does not identify a root cause.';$result.NextCheck='Review the raw primary/secondary status and VMMS/Worker events, then inspect the corresponding component inside the guest.';return $result
    }
    if($all -contains 'ProtocolMismatch'){
        $result.Status='WARNING';$result.Summary='Host/guest protocol mismatch';$result.Meaning='The reported integration protocol is incompatible or out of date between host and guest.';$result.NextCheck='Check supported host/guest versions and guest integration-component servicing/update state; re-query after approved maintenance.';return $result
    }
    if(@($all|Where-Object {$_ -in @('NoContact','LostCommunication','CommunicationTimedOut')}).Count){
        $result.Status='WARNING';$result.Summary='No reliable guest contact';$result.Meaning='This enabled channel is not communicating normally while the VM reports Running; this alone does not prove that the guest is hung.';$result.NextCheck='Check guest boot progress and its integration component/service, then review VMMS/Worker events.';return $result
    }
    if(@($all|Where-Object {$_ -in @('Degraded','Stressed','PredictiveFailure')}).Count){$result.Status='WARNING';$result.Summary='Service reports degraded operation';$result.Meaning='The host reports reduced service operation or a warning condition.';$result.NextCheck='Inspect the original status descriptions, guest resource/service state and related Hyper-V events.';return $result}
    if(@($all|Where-Object {$_ -in @('Starting','Stopping','Stopped','InService','Dormant','NotApplicable')}).Count){$result.Status='WARNING';$result.Summary='Service not reporting stable readiness';$result.Meaning='The enabled channel is transitional, stopped or otherwise not reporting a stable OK result.';$result.NextCheck='Review whether this state is expected for the guest and capability; collect again after any intended transition.';return $result}
    if($primary.Count -and @($primary|Where-Object {$_ -ne 'Ok'}).Count -eq 0 -and @($secondary|Where-Object {$_ -notin @('Ok','None')}).Count -eq 0){
        $result.Status='PASS';$result.Summary='Reported OK';$result.Meaning='The host reports OK for this enabled integration channel on a running VM at collection time. No guest operation or end-to-end health test was performed.';$result.NextCheck='If symptoms persist, inspect the affected guest operation and related Hyper-V events; this status alone does not clear the guest.'
    }
    $result
}
function Get-PcHyperVIntegrationReport([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Guest integration services'
    $findings=[Collections.Generic.List[object]]::new()
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,State,Status,Generation,Version) 'Guest service readiness depends on VM state and guest support; host-side observations do not establish guest health.'
    try{
        Assert-PcHyperVCommands @('Get-VMIntegrationService')
        $services=@(Get-VMIntegrationService -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($services.Count -gt 128){Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'LIMIT' 'Integration service inventory capped at 128 entries.'}
        foreach($service in @($services|Select-Object -First 128)){
            $parsed=Get-PcHyperVIntegrationInterpretation $service ([string]$vm.State)
            $findings.Add($parsed)
            $raw=$service|Select-Object Id,Name,Enabled,@{Name='PrimaryOperationalStatus';Expression={[string]$_.PrimaryOperationalStatus}},@{Name='SecondaryOperationalStatus';Expression={[string]$_.SecondaryOperationalStatus}},PrimaryStatusDescription,SecondaryStatusDescription
            $raw|Add-Member NoteProperty NativePrimaryOperationalStatus $service.PrimaryOperationalStatus
            $raw|Add-Member NoteProperty NativeSecondaryOperationalStatus $service.SecondaryOperationalStatus
            $raw|Add-Member NoteProperty Interpretation $parsed
            $raw|Add-Member NoteProperty VMState ([string]$vm.State)
            Add-PcHyperVEvidence $report 'Integration service' $parsed.Status $service.Name 'Get-VMIntegrationService' $raw ($parsed.Meaning+' VM state: '+[string]$vm.State)
            $row=$report.Results[$report.Results.Count-1]
            $row|Add-Member NoteProperty Summary $parsed.Summary
            $row|Add-Member NoteProperty NextCheck $parsed.NextCheck
            if($parsed.Status -eq 'UNKNOWN'){Add-PcHyperVCoverage $report ([string]$service.Id) 'UNKNOWN' ('Service interpretation unavailable: '+$parsed.Summary+'. Original values retained.')}
        }
        if(-not $services.Count){Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'UNKNOWN' 'No integration services returned; check guest support, permissions and VM state. No healthy status inferred.'}
        else{Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'READ' ('Loaded services: '+[math]::Min(128,$services.Count)+'. Interpretation uses VM/configured state and invariant operational names, not localized descriptions. Unrecognized numeric/status values are not guessed.')}
    }catch{Add-PcHyperVCoverage $report 'Get-VMIntegrationService' 'UNKNOWN' $_.Exception.Message}
    $summary=[pscustomobject]@{Reported=$findings.Count;Pass=@($findings|Where-Object Status -eq PASS).Count;Warning=@($findings|Where-Object Status -eq WARNING).Count;Fail=@($findings|Where-Object Status -eq FAIL).Count;Unknown=@($findings|Where-Object Status -eq UNKNOWN).Count;Info=@($findings|Where-Object Status -eq INFO).Count;Disabled=@($findings|Where-Object {$_.Enabled -eq $false}).Count;NotAssessed=@($findings|Where-Object {-not $_.Assessed}).Count;UnknownSources=@($report.Coverage|Where-Object Status -eq UNKNOWN).Count;VMState=[string]$vm.State}
    $report|Add-Member NoteProperty IntegrationSummary $summary
    Add-PcHyperVEvidence $report 'Integration summary' $(if(-not $findings.Count){'UNKNOWN'}else{'INFO'}) 'Collected service findings' 'Get-VMIntegrationService' $summary 'Counts summarize collected service interpretations, not overall VM health. Review partial coverage and original values.'
    # ConvertTo-Csv derives its columns from the first row; use the same schema for every row.
    foreach($row in $report.Results){if(-not $row.PSObject.Properties['Summary']){$row|Add-Member NoteProperty Summary '';$row|Add-Member NoteProperty NextCheck ''}}
    $report
}
function Read-PcHyperVAdapterSettings($Report,$Adapter,[ValidateSet('VLAN','ACL')][string]$Kind,$Watch) {
    $source=$Kind+' | Adapter ID: '+[string]$Adapter.Id
    if(-not (Test-PcHyperVReadBudget $Report $Watch $source)){return}
    try{
        if($Kind -eq 'VLAN'){
            Assert-PcHyperVCommands @('Get-VMNetworkAdapterVlan')
            $rows=@(Get-VMNetworkAdapterVlan -VMNetworkAdapter $Adapter -ErrorAction Stop|Select-Object -First 2)
            if($rows.Count -ne 1){throw 'Expected one VLAN configuration for this adapter; configuration is unknown.'}
            Add-PcHyperVEvidence $Report 'VLAN' 'INFO' $Adapter.Name $source ($rows[0]|Select-Object @{Name='OperationMode';Expression={[string]$_.OperationMode}},AccessVlanId,NativeVlanId,AllowedVlanIdList,@{Name='PrivateVlanMode';Expression={[string]$_.PrivateVlanMode}},PrimaryVlanId,SecondaryVlanId,SecondaryVlanIdList) 'Configured host-side VLAN settings; physical switch trunk/access configuration is not verified.'
        }else{
            Assert-PcHyperVCommands @('Get-VMNetworkAdapterAcl')
            $rows=@(Get-VMNetworkAdapterAcl -VMNetworkAdapter $Adapter -ErrorAction Stop|Select-Object -First 129)
            if($rows.Count -gt 128){Add-PcHyperVCoverage $Report $source 'LIMIT' 'Standard adapter ACLs capped at 128 entries.'}
            foreach($row in @($rows|Select-Object -First 128)){
                if(-not (Test-PcHyperVReadBudget $Report $Watch $source)){return}
                Add-PcHyperVEvidence $Report 'Adapter ACL' 'INFO' $Adapter.Name $source ($row|Select-Object @{Name='Direction';Expression={[string]$_.Direction}},@{Name='Action';Expression={[string]$_.Action}},LocalAddress,RemoteAddress,@{Name='AclType';Expression={[string]$_.AclType}}) 'Standard adapter ACL observation only. No effective filtering/allow verdict is inferred.'
            }
            if(-not $rows.Count){Add-PcHyperVEvidence $Report 'Adapter ACL' 'INFO' $Adapter.Name $source ([ordered]@{StandardAclEntries=0}) 'No standard adapter ACL entries returned. Extended ACLs, switch extensions and host/guest/upstream firewalls are outside this query.'}
        }
        Add-PcHyperVCoverage $Report $source 'READ' 'Queried the selected adapter object, not an adapter-name/wildcard lookup.'
    }catch{Add-PcHyperVCoverage $Report $source 'UNKNOWN' $_.Exception.Message}
}
function Get-PcHyperVNetworkReport([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'VM networking';$watch=[Diagnostics.Stopwatch]::StartNew();$switches=[Collections.Generic.HashSet[guid]]::new()
    Add-PcHyperVEvidence $report 'VM' 'INFO' $vm.Name 'Get-VM' ($vm|Select-Object Id,Name,State,Status) 'Host-side configuration snapshot. Guest-reported IPs are not actively probed or validated.'
    try{
        Assert-PcHyperVCommands @('Get-VMNetworkAdapter')
        $adapters=@(Get-VMNetworkAdapter -VM $vm -ErrorAction Stop|Select-Object -First 129)
        if($adapters.Count -gt 128){Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'LIMIT' 'VM adapter inventory capped at 128 entries.'}
        if(-not $adapters.Count){Add-PcHyperVEvidence $report 'Network adapter' 'INFO' 'No adapters returned' 'Get-VMNetworkAdapter' ([ordered]@{ReturnedAdapters=0}) 'No VM adapters returned by this host query; review intended VM configuration. No guest connectivity verdict is inferred.'}
        foreach($adapter in @($adapters|Select-Object -First 128)){
            if(-not (Test-PcHyperVReadBudget $report $watch 'VM networking')){break}
            $adapterVm=[guid]::Empty
            if(-not [guid]::TryParse([string]$adapter.VMId,[ref]$adapterVm) -or $adapterVm -ne $Id){Add-PcHyperVCoverage $report ([string]$adapter.Id) 'UNKNOWN' 'Adapter VM identity is missing or differs from selected VM; child queries skipped.';continue}
            $source='Adapter ID: '+[string]$adapter.Id
            Add-PcHyperVEvidence $report 'Network adapter' 'INFO' $adapter.Name $source ($adapter|Select-Object Id,VMId,VMName,Name,SwitchId,SwitchName,Connected,Status,MacAddress,DynamicMacAddressEnabled,IPAddresses,IsLegacy,IsManagementOs) 'Reported guest IPs can be stale/unavailable. Adapter status and switch attachment do not prove end-to-end connectivity.'
            Read-PcHyperVAdapterSettings $report $adapter VLAN $watch
            Read-PcHyperVAdapterSettings $report $adapter ACL $watch
            if(-not (Test-PcHyperVReadBudget $report $watch $source)){break}
            $switchId=[guid]::Empty
            if(-not [guid]::TryParse([string]$adapter.SwitchId,[ref]$switchId) -or $switchId -eq [guid]::Empty){
                Add-PcHyperVEvidence $report 'Virtual switch' 'WARNING' $adapter.Name $source ([ordered]@{SwitchId=[string]$adapter.SwitchId;SwitchName=$adapter.SwitchName}) 'No usable switch ID was reported. Adapter may be disconnected or switch information unavailable; detachment may be intentional.';continue
            }
            if(-not $switches.Add($switchId)){continue}
            try{
                Assert-PcHyperVCommands @('Get-VMSwitch')
                $found=@(Get-VMSwitch -Id $switchId -ComputerName (Get-PcHyperVHost) -ErrorAction Stop)
                if($found.Count -ne 1 -or [guid]$found[0].Id -ne $switchId){throw 'Expected exactly the attached switch ID on this host.'}
                Add-PcHyperVEvidence $report 'Virtual switch' 'INFO' $found[0].Name ('Switch ID: '+$switchId) ($found[0]|Select-Object Id,Name,@{Name='SwitchType';Expression={[string]$_.SwitchType}},NetAdapterInterfaceDescription,NetAdapterInterfaceDescriptions,NetAdapterInterfaceGuid,IovEnabled,EmbeddedTeamingEnabled) 'Switch metadata only. Physical uplink health, extensions, host/guest firewalls and upstream configuration are not tested.'
            }catch{Add-PcHyperVCoverage $report ('Switch ID: '+$switchId) 'UNKNOWN' $_.Exception.Message}
        }
        Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'READ' ('Loaded VM adapters: '+[math]::Min(128,$adapters.Count)+'. No guest IP probes, scans or configuration changes performed.')
    }catch{Add-PcHyperVCoverage $report 'Get-VMNetworkAdapter' 'UNKNOWN' $_.Exception.Message}finally{$watch.Stop()}
    $report
}
function Invoke-PcHyperVRemoveSavedState {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='Medium')]
    param([Parameter(Mandatory=$true)][guid]$Id)
    Assert-PcHyperVCommands @('Get-VM','Remove-VMSavedState')
    Assert-PcMaintenanceAdmin
    $vm=Get-PcHyperVSelectedVm $Id
    $initialState=[string]$vm.State
    if($initialState -notin @('Saved','SavedCritical')){throw 'Saved-state removal is restricted to VMs currently in Saved or SavedCritical state. Nothing was changed.'}
    $hostName=Get-PcHyperVHost
    $displayName=ConvertTo-PcBrowserDisplayText $vm.Name
    if(-not $PSCmdlet.ShouldProcess(("$hostName | $displayName | $Id"),'Remove saved memory/device state; unsaved guest work will be lost')){return}
    Write-Host ("Host: $hostName`nVM: $displayName`nVM ID: $Id`nState: $($vm.State)`nCommand: Remove-VMSavedState -VM <selected VM object> -Confirm") -ForegroundColor Yellow
    Write-Host 'This discards saved memory/device state and unsaved guest work. It does not roll back virtual disks. No VM will be started automatically.' -ForegroundColor Yellow
    if((Read-Host 'Type the full VM ID to continue; Enter cancels').Trim() -ine $Id.ToString()){return}
    # Re-resolve by immutable identity after confirmation, never by wildcard/name.
    $fresh=Get-PcHyperVSelectedVm $Id
    if([string]$fresh.State -ne $initialState){throw 'VM state changed during confirmation; nothing was changed. Refresh and investigate.'}
    Remove-VMSavedState -VM $fresh -Confirm -ErrorAction Stop
    $result=[ordered]@{Host=$hostName;VMName=$fresh.Name;VMId=$Id.ToString();Operation='Remove-VMSavedState';FinishedUtc=[datetime]::UtcNow.ToString('o');StateBefore=$initialState;StateAfter='UNKNOWN';Status='UNKNOWN';Detail='Native command returned; post-state is not yet verified.'}
    try{$after=Get-PcHyperVSelectedVm $Id;$result.StateAfter=[string]$after.State;$result.Status=if([string]$after.State -in @('Saved','SavedCritical')){'WARNING'}else{'INFO'};$result.Detail='Observed post-command state only; native confirmation may have been declined. This is not a VM health verdict.'}catch{$result.Detail=$_.Exception.Message}
    [pscustomobject]$result
}
function Show-PcHyperVReport($Report) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i];[pscustomobject]@{
                Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($row.Status+' | '+$row.Kind+' | '+$row.Name));Detail=(ConvertTo-PcBrowserDisplayText $(if($row.PSObject.Properties['Summary'] -and $row.Summary){$row.Summary+' | '+$row.NextCheck}else{$row.Source}));SearchText=($row.Data+' '+$row.Detail);Data=$row
                LabelParts=@([pscustomobject]@{Text=($row.Status+' | ');Color=$(switch($row.Status){'PASS'{'Green'}'FAIL'{'Red'}'WARNING'{'Yellow'}'UNKNOWN'{'DarkGray'}default{'Cyan'}})},[pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText ($row.Kind+' | '+$row.Name));Color='White'})
            }
        })
        $headers=@("Host: $($Report.Host) | VM: $($Report.VMName) | ID: $($Report.VMId)","Complete collection: $($Report.Complete) | Findings: $($items.Count)",'Reported status/configuration is not a definitive root cause or proof of guest health.')
        if($Report.PSObject.Properties['IntegrationSummary']){
            $s=$Report.IntegrationSummary
            $headers+=("Services: $($s.Reported) | OK: $($s.Pass) | Warning: $($s.Warning) | Error: $($s.Fail) | Unknown: $($s.Unknown)")
            $headers+=("Disabled: $($s.Disabled) | Not assessed: $($s.NotAssessed) | Unknown sources: $($s.UnknownSources) | VM: $($s.VMState)")
        }
        $choice=Show-PcMenu -Title ('Hyper-V > '+$Report.Kind) -Items $items -State $state -Filterable -HeaderLines $headers -Commands @{E='Export JSON/CSV';C='Coverage and limitations'}
        switch($choice.Action){'Back'{return}'Select'{Show-PcBrowserEvidence $choice.Item.Data 'Hyper-V evidence'}'Command'{switch($choice.Command){'E'{try{Export-PcSearchResults $Report}catch{Write-Warning $_.Exception.Message};Wait-PcMenuReturn}'C'{Show-PcBrowserEvidence ([pscustomobject]@{Note=$Report.Note;Coverage=($Report.Coverage|ConvertTo-Json -Depth 4)}) 'Hyper-V coverage'}}}}
    }
}
function Start-PcHyperVMenu {
    $state=@{}
    while($true){
        $menu=@(New-PcMenuItem '1' 'VM failure diagnostics' 'Check' 'VMMS/Worker events and VM status; last 24 hours';New-PcMenuItem '2' 'Disk and checkpoint-chain inspection' 'Check' 'Read-only metadata, parent chains and free space';New-PcMenuItem '3' 'Remove saved state' 'Change' 'Discards unsaved guest work; VM ID and native confirmation required';New-PcMenuItem '4' 'Virtual disk usability test (Test-VHD)' 'Check' 'Read-only native usability checks; not a guest filesystem test';New-PcMenuItem '5' 'Guest integration services' 'Check' 'Reported service, protocol and VM-state context';New-PcMenuItem '6' 'VM networking report' 'Check' 'Adapters, switches, VLANs and standard ACLs; no IP probes';New-PcMenuItem '7' 'Emergency actions' 'Change' 'Terminate one verified VM worker; possible guest data loss/corruption';New-PcMenuItem '8' 'Live resource pressure' 'Check' 'VM CPU/memory, hypervisor CPU, root memory and backing-volume I/O')
        $answer=Read-PcCategoryMenu 'Windows > Hyper-V' $menu $state 'Local host only. Diagnostics plus separately confirmed saved-state removal and emergency worker termination.'
        if($null -eq $answer -or $answer -in @('B','0')){return}
        try{
            if($answer -eq '7'){Start-PcHyperVEmergencyMenu;continue}
            if($answer -notin @('1','2','3','4','5','6','8')){continue}
            $vm=Select-PcHyperVVm -SavedOnly:($answer -eq '3');if(-not $vm){continue}
            switch($answer){'1'{Show-PcHyperVReport (Get-PcHyperVFailureReport ([guid]$vm.Id))}'2'{Show-PcHyperVReport (Get-PcHyperVDiskReport ([guid]$vm.Id))}'3'{Invoke-PcHyperVRemoveSavedState -Id ([guid]$vm.Id)|Format-List *|Out-Host;Wait-PcMenuReturn}'4'{Show-PcHyperVReport (Get-PcHyperVDiskReport ([guid]$vm.Id) -TestUsability)}'5'{Show-PcHyperVReport (Get-PcHyperVIntegrationReport ([guid]$vm.Id))}'6'{Show-PcHyperVReport (Get-PcHyperVNetworkReport ([guid]$vm.Id))}'8'{Start-PcHyperVLivePressure ([guid]$vm.Id)}}
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
# END HYPERV TROUBLESHOOTING

# BEGIN HYPERV EMERGENCY
# Explicit emergency action only. No process-name/bulk kill, remote targeting or automatic remediation.
function Initialize-PcHyperVEmergencyNative {
    if('ToolkitHyperVEmergency.WorkerHandle' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
namespace ToolkitHyperVEmergency {
    // Own the handle explicitly across .NET Framework and modern PowerShell runtimes.
    public sealed class WorkerSafeProcessHandle : SafeHandleZeroOrMinusOneIsInvalid {
        public WorkerSafeProcessHandle() : base(true) { }
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool CloseHandle(IntPtr value);
        protected override bool ReleaseHandle() { return CloseHandle(handle); }
    }
    public sealed class WorkerHandle : IDisposable {
        [StructLayout(LayoutKind.Sequential)] private struct NativeTime { public uint Low; public uint High; }
        [DllImport("kernel32.dll", SetLastError=true)] private static extern WorkerSafeProcessHandle OpenProcess(uint access, bool inherit, uint id);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool GetProcessTimes(WorkerSafeProcessHandle handle, out NativeTime birth, out NativeTime exit, out NativeTime kernel, out NativeTime user);
        [DllImport("kernel32.dll", EntryPoint="QueryFullProcessImageNameW", ExactSpelling=true, CharSet=CharSet.Unicode, SetLastError=true)] private static extern bool QueryFullProcessImageName(WorkerSafeProcessHandle handle, uint flags, StringBuilder name, ref uint size);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern uint WaitForSingleObject(WorkerSafeProcessHandle handle, uint milliseconds);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool TerminateProcess(WorkerSafeProcessHandle handle, uint exitCode);
        [DllImport("clusapi.dll", ExactSpelling=true, CharSet=CharSet.Unicode)] private static extern uint GetNodeClusterState(string node, out uint state);
        private readonly WorkerSafeProcessHandle handle;
        private WorkerHandle(WorkerSafeProcessHandle value) { handle=value; }
        public static uint ReadClusterState(string node) {
            uint state; uint error=GetNodeClusterState(node,out state);
            if(error!=0) throw new Win32Exception((int)error);
            return state;
        }
        public static WorkerHandle OpenVerified(uint id, string expectedImage, DateTime expectedBirthUtc) {
            if(id==0) throw new InvalidOperationException("PID zero is not a VM worker.");
            WorkerSafeProcessHandle value=OpenProcess(0x00101001,false,id); // query limited information + terminate + synchronize
            if(value.IsInvalid) { int error=Marshal.GetLastWin32Error(); value.Dispose(); throw new Win32Exception(error); }
            try {
                uint length=32768; var name=new StringBuilder((int)length);
                if(!QueryFullProcessImageName(value,0,name,ref length)) throw new Win32Exception(Marshal.GetLastWin32Error());
                if(!String.Equals(Path.GetFullPath(name.ToString()),Path.GetFullPath(expectedImage),StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("Pinned process image differs from the verified system worker path.");
                NativeTime birth,exit,kernel,user;
                if(!GetProcessTimes(value,out birth,out exit,out kernel,out user)) throw new Win32Exception(Marshal.GetLastWin32Error());
                long fileTime=((long)birth.High<<32)|birth.Low;
                // WMI datetime has microsecond precision; compare to the same precision, not a seconds-wide tolerance.
                if(DateTime.FromFileTimeUtc(fileTime).Ticks/10L!=expectedBirthUtc.ToUniversalTime().Ticks/10L) throw new InvalidOperationException("Pinned process creation time differs; possible PID reuse.");
                var result=new WorkerHandle(value);
                if(!result.IsAlive()) throw new InvalidOperationException("The selected worker has already exited.");
                return result;
            } catch { value.Dispose(); throw; }
        }
        public bool IsAlive() {
            uint state=WaitForSingleObject(handle,0);
            if(state==258) return true;
            if(state==0) return false;
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public bool TerminateAndWait() {
            if(!IsAlive()) throw new InvalidOperationException("The verified worker exited before termination.");
            if(!TerminateProcess(handle,1)) throw new Win32Exception(Marshal.GetLastWin32Error());
            uint state=WaitForSingleObject(handle,5000);
            if(state==0) return true;
            if(state==258) return false;
            throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        public void Dispose() { handle.Dispose(); }
    }
}
'@ -ErrorAction Stop
}
function Get-PcHyperVWorkerImage {
    $windows=[Environment]::GetFolderPath('Windows')
    if(-not $windows){throw 'Windows system directory is unavailable.'}
    [IO.Path]::GetFullPath((Join-Path $windows 'System32\vmwp.exe'))
}
function Get-PcHyperVWorkerCommandId([string]$CommandLine) {
    # Supported vmwp layout: executable followed by an exact GUID argument, optionally quoted/braced.
    # Refuse unknown layouts instead of finding a GUID substring anywhere in the command line.
    $pattern='^\s*(?:"[^"]+"|[^\s"]+)\s+(?:"(?<vm>\{?[0-9a-fA-F-]{36,38}\}?)"|(?<vm>\{?[0-9a-fA-F-]{36,38}\}?))(?=\s|$)'
    $match=[regex]::Match($CommandLine,$pattern)
    $id=[guid]::Empty
    if(-not $match.Success -or -not [guid]::TryParse($match.Groups['vm'].Value,[ref]$id)){throw 'Worker command line is unavailable or not in the supported exact-GUID argument format.'}
    $id
}
function Get-PcHyperVWorkerIdentity([guid]$Id) {
    Assert-PcHyperVCommands @('Get-CimInstance')
    $vm=Get-PcHyperVSelectedVm $Id
    $systems=@(Get-CimInstance -Namespace root/virtualization/v2 -ClassName Msvm_ComputerSystem -Filter ("Name='$($Id.ToString())'") -OperationTimeoutSec 5 -ErrorAction Stop)
    if($systems.Count -ne 1 -or [string]$systems[0].Name -ine $Id.ToString()){throw 'Hyper-V provider did not return one exact VM identity.'}
    [uint32]$workerId=0
    if(-not [uint32]::TryParse([string]$systems[0].ProcessID,[ref]$workerId) -or $workerId -eq 0){throw 'Hyper-V reports no live worker PID for this VM. Nothing will be terminated.'}
    $processes=@(Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=$workerId") -Property ProcessId,Name,ExecutablePath,CommandLine,CreationDate -OperationTimeoutSec 5 -ErrorAction Stop)
    if($processes.Count -ne 1){throw 'Worker process lookup was absent or ambiguous.'};$process=$processes[0]
    $image=Get-PcHyperVWorkerImage
    if([uint32]$process.ProcessId -ne $workerId -or [string]$process.Name -ine 'vmwp.exe' -or -not $process.ExecutablePath -or [IO.Path]::GetFullPath([string]$process.ExecutablePath) -ine $image){throw 'The provider PID is not the expected local System32 vmwp.exe process.'}
    if((Get-PcHyperVWorkerCommandId ([string]$process.CommandLine)) -ne $Id){throw 'Worker command-line GUID differs from the selected VM.'}
    if($process.CreationDate -isnot [datetime]){throw 'Worker creation time is unavailable; PID identity cannot be verified.'}
    [pscustomobject]@{Host=(Get-PcHyperVHost);VMId=$Id;VMName=[string]$vm.Name;VMState=[string]$vm.State;VM=$vm;ProcessId=$workerId;Image=$image;CommandLine=[string]$process.CommandLine;CreatedUtc=$process.CreationDate.ToUniversalTime()}
}
function Get-PcHyperVClusterState {
    try{$service=Get-Service -Name ClusSvc -ErrorAction Stop}catch{
        if($_.FullyQualifiedErrorId -like 'NoServiceFoundForGivenName*'){return 0}
        throw
    }
    if(-not $service -or $service.Name -ine 'ClusSvc'){throw 'Cluster service identity is uncertain.'}
    Initialize-PcHyperVEmergencyNative
    [ToolkitHyperVEmergency.WorkerHandle]::ReadClusterState((Get-PcHyperVHost))
}
function Get-PcHyperVWorkerOwnership($Vm) {
    if($Vm.IsClustered -isnot [bool]){throw 'VM clustered-state flag is unavailable; ownership cannot be established.'}
    $state=Get-PcHyperVClusterState
    if($state -in @(0,1)){
        if($Vm.IsClustered){throw 'Clustered VM on a host without verified running cluster ownership.'}
        return [pscustomobject]@{Kind='Standalone';GroupId='';Owner=(Get-PcHyperVHost);State=[string]$state;Recovery='No cluster role identified by these checks.'}
    }
    if($state -ne 19){throw 'Local cluster membership/ownership is unavailable or the configured cluster is not running. Action blocked.'}
    Assert-PcHyperVCommands @('Get-ClusterGroup')
    $groups=@(Get-ClusterGroup -VMId ([guid]$Vm.Id) -Cluster '.' -ErrorAction Stop)
    if(-not $groups.Count -and -not $Vm.IsClustered){return [pscustomobject]@{Kind='Standalone';GroupId='';Owner=(Get-PcHyperVHost);State='NoVMRole';Recovery='No cluster group returned for this nonclustered VM.'}}
    if($groups.Count -ne 1 -or -not $Vm.IsClustered){throw 'Cluster role registration is absent, ambiguous or inconsistent with the VM.'}
    $group=$groups[0];$groupId=[guid]::Empty
    if(-not [guid]::TryParse([string]$group.Id,[ref]$groupId) -or $groupId -eq [guid]::Empty -or [string]$group.OwnerNode.Name -ine (Get-PcHyperVHost) -or [string]$group.OwnerNode.State -ne 'Up' -or [string]$group.State -notin @('Online','Failed','PartialOnline')){throw 'Cluster group identity, local ownership or stable owner state cannot be verified.'}
    [pscustomobject]@{Kind='Clustered';GroupId=$groupId.ToString();Owner=[string]$group.OwnerNode.Name;State=[string]$group.State;Recovery='Cluster recovery policies may restart or fail over this VM. No policies are changed.'}
}
function Assert-PcHyperVWorkerUnchanged($Before,$After,$BeforeOwner,$AfterOwner) {
    if($Before.Host -ine $After.Host -or $Before.VMId -ne $After.VMId -or $Before.ProcessId -ne $After.ProcessId -or $Before.CreatedUtc.Ticks -ne $After.CreatedUtc.Ticks -or $Before.Image -ine $After.Image -or $Before.CommandLine -cne $After.CommandLine -or $Before.VMState -ne $After.VMState){throw 'VM/worker identity or state changed during confirmation. Action blocked; inspect and select again.'}
    if($BeforeOwner.Kind -ne $AfterOwner.Kind -or $BeforeOwner.GroupId -ne $AfterOwner.GroupId -or $BeforeOwner.Owner -ine $AfterOwner.Owner -or $BeforeOwner.State -ne $AfterOwner.State){throw 'Cluster ownership/state changed during confirmation. Action blocked.'}
}
function Open-PcHyperVWorkerHandle($Identity) {
    Initialize-PcHyperVEmergencyNative
    [ToolkitHyperVEmergency.WorkerHandle]::OpenVerified([uint32]$Identity.ProcessId,$Identity.Image,$Identity.CreatedUtc)
}
function Invoke-PcHyperVEmergencyWorker {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='High')]
    param([Parameter(Mandatory=$true)][guid]$Id)
    if($Id -eq [guid]::Empty){throw 'A nonempty VM GUID is required.'}
    Assert-PcMaintenanceAdmin
    if([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess){throw 'Use 64-bit PowerShell for emergency worker and cluster identity checks.'}
    $before=Get-PcHyperVWorkerIdentity $Id;$owner=Get-PcHyperVWorkerOwnership $before.VM
    $displayName=ConvertTo-PcBrowserDisplayText $before.VMName
    Write-Host ("EMERGENCY: terminate ONE VM worker`nHost: $($before.Host)`nVM: $displayName`nVM GUID: $Id`nVM state: $($before.VMState)`nWorker PID: $($before.ProcessId)`nCreated UTC: $($before.CreatedUtc.ToString('o'))`nImage: $($before.Image)`nOwnership: $($owner.Kind) / $($owner.Owner)`n$($owner.Recovery)") -ForegroundColor Yellow
    Write-Host 'Equivalent to abrupt power loss: unsaved guest work is lost and disk/filesystem corruption is possible. No graceful shutdown or recovery is performed.' -ForegroundColor Red
    if(-not $PSCmdlet.ShouldProcess(("$($before.Host) | $displayName | $Id | PID $($before.ProcessId)"),'EMERGENCY terminate the verified VM worker; possible guest data loss/corruption')){return}
    $phrase='TERMINATE '+$Id.ToString()
    if((Read-Host ("Type exactly '$phrase' to proceed; Enter cancels")) -cne $phrase){Write-Host 'Cancelled; no termination requested.';return}
    $fresh=Get-PcHyperVWorkerIdentity $Id;$freshOwner=Get-PcHyperVWorkerOwnership $fresh.VM
    Assert-PcHyperVWorkerUnchanged $before $fresh $owner $freshOwner
    $handle=$null;$report=New-PcHyperVReport $fresh.VM 'Emergency VM worker action'
    $report.Note='Emergency worker termination is abrupt power loss with possible guest data loss/corruption. Only one verified local process handle is targeted. Exit/post-state observations do not prove guest/disk health or prevent cluster recovery/restart. No automatic retry, VM lifecycle command, cluster policy change or recovery is performed.'
    try{
        $handle=Open-PcHyperVWorkerHandle $fresh
        # Pin the original process, then recheck provider identity and ownership immediately before the action.
        $final=Get-PcHyperVWorkerIdentity $Id;$finalOwner=Get-PcHyperVWorkerOwnership $final.VM
        Assert-PcHyperVWorkerUnchanged $fresh $final $freshOwner $finalOwner
        if(-not $handle.IsAlive()){throw 'Pinned worker exited before termination. Nothing will be targeted by PID.'}
        $exited=$false;$failure=''
        try{$exited=$handle.TerminateAndWait()}catch{$failure=$_.Exception.Message}
        if($failure){
            Add-PcHyperVEvidence $report 'Emergency action' 'UNKNOWN' 'Worker termination outcome uncertain' $fresh.Image ([ordered]@{VMId=$Id.ToString();ProcessId=$fresh.ProcessId;CreatedUtc=$fresh.CreatedUtc.ToString('o');Ownership=$finalOwner;Error=$failure}) 'Native termination/exit observation raised an error. Termination may already have occurred. Inspect current VM/worker state before any further action; no automatic retry.'
            Add-PcHyperVCoverage $report 'Termination/exit observation' 'UNKNOWN' $failure
        }else{
            Add-PcHyperVEvidence $report 'Emergency action' $(if($exited){'INFO'}else{'WARNING'}) 'Verified VM worker termination requested' $fresh.Image ([ordered]@{VMId=$Id.ToString();ProcessId=$fresh.ProcessId;CreatedUtc=$fresh.CreatedUtc.ToString('o');WorkerExitObserved=[bool]$exited;Ownership=$finalOwner;FinishedUtc=[datetime]::UtcNow.ToString('o')}) 'Only the pinned worker was targeted. Process exit does not prove a healthy/off VM or intact guest disks. Recovery policies may start another worker.'
            if(-not $exited){Add-PcHyperVCoverage $report 'Worker exit' 'UNKNOWN' 'Worker exit was not observed within five seconds; no retry or fallback kill was attempted.'}
        }
        try{$after=Get-PcHyperVSelectedVm $Id;Add-PcHyperVEvidence $report 'VM' 'INFO' 'Observed post-action state' 'Get-VM' ($after|Select-Object Id,Name,State,Status) 'Observed state only; no VM lifecycle action performed.'}catch{Add-PcHyperVCoverage $report 'Post-action VM query' 'UNKNOWN' $_.Exception.Message}
        $report
    }finally{if($handle){$handle.Dispose()}}
}
function Start-PcHyperVEmergencyMenu {
    $state=@{}
    while($true){
        $choice=Read-PcCategoryMenu 'Hyper-V > Emergency actions' @((New-PcMenuItem '1' 'Terminate worker - select VM' 'Change' 'Abrupt power loss; Administrator and exact typed confirmation'),(New-PcMenuItem '2' 'Terminate worker - enter VM GUID' 'Change' 'Same identity/ownership checks; no arbitrary PID input')) $state 'Last resort for a stuck VM. Unsaved work and disk/filesystem integrity are at risk; cluster recovery may restart/fail over the VM.'
        if($null -eq $choice -or $choice -in @('B','0')){return}
        try{
            $id=[guid]::Empty
            switch($choice){'1'{$vm=Select-PcHyperVVm;if(-not $vm){continue};$id=[guid]$vm.Id}'2'{$text=Read-PcInput 'Local VM GUID';if(-not [guid]::TryParse($text,[ref]$id) -or $id -eq [guid]::Empty){throw 'Enter one valid, nonempty VM GUID.'}}default{continue}}
            $report=Invoke-PcHyperVEmergencyWorker -Id $id
            if($report){Show-PcHyperVReport $report}
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}catch{Write-Warning $_.Exception.Message;Wait-PcMenuReturn}
    }
}
# END HYPERV EMERGENCY

# BEGIN HYPERV PRESSURE
# Live observations only. VM gauges use VM GUIDs; storage rows are explicitly host-volume context.
function New-PcHyperVPressureMetric([string]$State,$Value,[string]$Unit,[string]$Source,[string]$Reason='') {
    [pscustomobject]@{State=$State;Value=$Value;Unit=$Unit;Source=$Source;Reason=$Reason}
}
function ConvertTo-PcHyperVPressureNumber($Value) {
    if($null -eq $Value -or $Value -is [bool] -or $Value -is [string] -or $Value -is [enum] -or $Value -isnot [ValueType]){throw 'Numeric provider value unavailable.'}
    if($Value -is [double] -or $Value -is [single]){if([double]::IsNaN($Value) -or [double]::IsInfinity($Value)){throw 'Non-finite provider value.'}}
    $number=[decimal]$Value;if($number -lt 0){throw 'Negative provider value.'};$number
}
function Get-PcHyperVPressureGauge($Value,[string]$Unit,[string]$Source,[decimal]$Maximum=[decimal]::MaxValue) {
    try{$number=ConvertTo-PcHyperVPressureNumber $Value;if($number -gt $Maximum){throw 'Provider value outside expected range.'};$metric=New-PcHyperVPressureMetric Available $number $Unit $Source}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$metric=New-PcHyperVPressureMetric Unavailable $null $Unit $Source $_.Exception.Message}
    $metric|Add-Member NoteProperty ReportedText ([string]$Value)
    $metric
}
function Get-PcHyperVPressureVmGauges($Vm) {
    $source='Get-VM / '+$Vm.Id;$live=[string]$Vm.State -in @('Running','RunningCritical')
    $cpu=Get-PcHyperVPressureGauge $Vm.CPUUsage '%' ($source+'/CPUUsage') 100
    $assigned=Get-PcHyperVPressureGauge $Vm.MemoryAssigned 'bytes' ($source+'/MemoryAssigned')
    $demand=New-PcHyperVPressureMetric NotApplicable $null bytes ($source+'/MemoryDemand') 'Static-memory guest; no dynamic demand ratio inferred.'
    $ratio=New-PcHyperVPressureMetric NotApplicable $null ratio $source 'Dynamic-memory demand ratio is not applicable.'
    if($Vm.DynamicMemoryEnabled -isnot [bool]){$demand=New-PcHyperVPressureMetric Unavailable $null bytes $source 'Dynamic-memory configuration unavailable.';$ratio=New-PcHyperVPressureMetric Unavailable $null ratio $source 'Dynamic-memory configuration unavailable.'}
    elseif($Vm.DynamicMemoryEnabled){
        $demand=Get-PcHyperVPressureGauge $Vm.MemoryDemand bytes ($source+'/MemoryDemand')
        if($assigned.State -eq 'Available' -and $assigned.Value -gt 0 -and $demand.State -eq 'Available' -and $demand.Value -gt 0){$ratio=New-PcHyperVPressureMetric Available ($demand.Value/$assigned.Value) ratio $source 'Hyper-V estimated demand / assigned memory, not guest RAM utilization.'}
        else{$ratio=New-PcHyperVPressureMetric Unavailable $null ratio $source 'Positive assigned memory and guest demand are required.';if($demand.Value -eq 0){$demand=New-PcHyperVPressureMetric Unavailable $null bytes $source 'No positive guest demand reported; zero is not assumed to be measured demand.'}}
    }
    if(-not $live){$cpu=New-PcHyperVPressureMetric NotApplicable $null '%' $source ('VM state: '+$Vm.State);$assigned=New-PcHyperVPressureMetric NotApplicable $null bytes $source ('VM state: '+$Vm.State);$demand=New-PcHyperVPressureMetric NotApplicable $null bytes $source ('VM state: '+$Vm.State);$ratio=New-PcHyperVPressureMetric NotApplicable $null ratio $source ('VM state: '+$Vm.State)}
    elseif($assigned.State -eq 'Available' -and $assigned.Value -eq 0){$assigned=New-PcHyperVPressureMetric Unavailable $null bytes $source 'Running VM has no positive assigned-memory reading.'}
    [pscustomobject]@{Id=[string]$Vm.Id;Name=[string]$Vm.Name;State=[string]$Vm.State;Cpu=$cpu;Assigned=$assigned;Demand=$demand;DemandRatio=$ratio;MemoryStatus=[string]$Vm.MemoryStatus;DynamicMemoryEnabled=$Vm.DynamicMemoryEnabled;ProcessorCount=$Vm.ProcessorCount}
}
function Get-PcHyperVPressureCounterDefinition($Class,[string]$Name,[long[]]$Types) {
    try{
        $property=$Class.CimClassProperties[$Name]
        $type=[long]$property.Qualifiers['CounterType'].Value
        $clock=[string]$property.Qualifiers['PerfTimeStamp'].Value;$frequency=[string]$property.Qualifiers['PerfTimeFreq'].Value
        return ($type -in $Types -and $clock -eq 'Timestamp_PerfTime' -and $frequency -eq 'Frequency_PerfTime')
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{return $false}
}
function New-PcHyperVPressureContext {
    $context=[pscustomobject]@{HostCpuClass='';DiskDefinition=@{};Issues=[Collections.Generic.List[object]]::new();PreviousVolumes=@{};HostCpuStamp=$null;MemoryStamp=$null}
    try{
        $classes=@(Get-CimClass -Namespace root/cimv2 -ClassName 'Win32_PerfFormattedData_*HyperVHypervisorLogicalProcessor' -OperationTimeoutSec 3 -ErrorAction Stop|Select-Object -First 2)
        if($classes.Count -ne 1 -or $classes[0].CimClassName -notmatch '^Win32_PerfFormattedData_[A-Za-z0-9_]*HyperVHypervisorLogicalProcessor$' -or -not $classes[0].CimClassProperties['PercentTotalRunTime']){throw 'One supported hypervisor logical-processor counter class was not found.'}
        $context.HostCpuClass=[string]$classes[0].CimClassName
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$context.Issues.Add([pscustomobject]@{Source='Hypervisor CPU';Status='UNKNOWN';Detail=$_.Exception.Message})}
    try{
        $class=Get-CimClass -Namespace root/cimv2 -ClassName Win32_PerfRawData_PerfDisk_LogicalDisk -OperationTimeoutSec 3 -ErrorAction Stop
        foreach($direction in @('Read','Write')){
            $timer='AvgDisksecPer'+$direction;$base=$timer+'_Base';$bytes='Disk'+$direction+'BytesPersec'
            $context.DiskDefinition[$timer]=(Get-PcHyperVPressureCounterDefinition $class $timer @(805438464)) -and [long]$class.CimClassProperties[$base].Qualifiers['CounterType'].Value -eq 1073939458
            $context.DiskDefinition[$bytes]=Get-PcHyperVPressureCounterDefinition $class $bytes @(272696320,272696576)
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$context.Issues.Add([pscustomobject]@{Source='Host volume counters';Status='UNKNOWN';Detail=$_.Exception.Message})}
    $context
}
function Get-PcHyperVPressureCim([string]$Class,[string]$Filter,[string[]]$Properties) {
    $parameters=@{Namespace='root/cimv2';ClassName=$Class;Property=$Properties;OperationTimeoutSec=3;ErrorAction='Stop'}
    if($Filter){$parameters.Filter=$Filter}
    $rows=@(Get-CimInstance @parameters|Select-Object -First 2)
    if($rows.Count -ne 1){throw ('Expected one local counter instance: '+$Class)}
    $rows[0]|Select-Object -Property $Properties
}
function Get-PcHyperVPressureVolumeMap($Vm,$Issues) {
    $volumes=@{};$paths=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try{
        Assert-PcHyperVCommands @('Get-VMHardDiskDrive','Get-Volume')
        $drives=@(Get-VMHardDiskDrive -VM $Vm -ErrorAction Stop|Select-Object -First 17)
        if($drives.Count -gt 16){$Issues.Add([pscustomobject]@{Source='Attached disks';Status='LIMIT';Detail='Live volume mapping capped at 16 attached leaf disk paths.'})}
        foreach($drive in @($drives|Select-Object -First 16)){
            try{
                $full=Get-PcHyperVDiskPath ([string]$drive.Path)
                if(-not $paths.Add($full)){continue}
                $found=@(Get-Volume -FilePath $full -ErrorAction Stop|Select-Object -First 2)
                if($found.Count -ne 1 -or [string]$found[0].DriveLetter -notmatch '^[A-Za-z]$' -or -not $found[0].UniqueId){throw 'No unambiguous drive-letter volume identity. Mount-point/CSV/SMB/pass-through storage is not guessed.'}
                $letter=([string]$found[0].DriveLetter).ToUpperInvariant();$id=[string]$found[0].UniqueId
                if($volumes.ContainsKey($letter) -and $volumes[$letter].Id -ne $id){throw 'The same drive letter returned conflicting volume identities.'}
                if(-not $volumes.ContainsKey($letter)){
                    if($volumes.Count -ge 8){throw 'Live view is capped at eight backing volumes.'}
                    $volumes[$letter]=[pscustomobject]@{Drive=$letter;Id=$id;Paths=[Collections.Generic.List[string]]::new()}
                }
                $volumes[$letter].Paths.Add($full)
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$Issues.Add([pscustomobject]@{Source=('Attached disk: '+[string]$drive.Path);Status='UNKNOWN';Detail=$_.Exception.Message})}
        }
        if(-not $drives.Count){$Issues.Add([pscustomobject]@{Source='Attached disks';Status='INFO';Detail='No virtual disk attachments returned; no backing-volume activity inferred.'})}
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$Issues.Add([pscustomobject]@{Source='Attached disks/volumes';Status='UNKNOWN';Detail=$_.Exception.Message})}
    @($volumes.Values|Sort-Object Drive)
}
function ConvertFrom-PcHyperVPressureDiskSample($Current,$Previous,$Definition) {
    $source='Win32_PerfRawData_PerfDisk_LogicalDisk('+[string]$Current.Name+')'
    $result=[ordered]@{ReadRate=$null;WriteRate=$null;ReadLatency=$null;WriteLatency=$null;Queue=(Get-PcHyperVPressureGauge $Current.CurrentDiskQueueLength count ($source+'/CurrentDiskQueueLength'));IntervalSeconds=$null}
    $intervalError='';$warmup=($null -eq $Previous)
    try{
        if($warmup){throw 'Two samples are required.'}
        $frequency=ConvertTo-PcHyperVPressureNumber $Current.Frequency_PerfTime
        if($frequency -le 0 -or $frequency -ne (ConvertTo-PcHyperVPressureNumber $Previous.Frequency_PerfTime)){throw 'Counter frequency changed or is invalid.'}
        $ticks=(ConvertTo-PcHyperVPressureNumber $Current.Timestamp_PerfTime)-(ConvertTo-PcHyperVPressureNumber $Previous.Timestamp_PerfTime)
        if($ticks -le 0){throw 'Counter clock did not advance or reset.'}
        $result.IntervalSeconds=$ticks/$frequency
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$intervalError=$_.Exception.Message}
    foreach($direction in @('Read','Write')){
        $bytes='Disk'+$direction+'BytesPersec';$timer='AvgDisksecPer'+$direction;$base=$timer+'_Base'
        foreach($kind in @('Rate','Latency')){
            $key=$direction+$kind;$unit=if($kind -eq 'Rate'){'MiB/s'}else{'ms'};$property=if($kind -eq 'Rate'){$bytes}else{$timer}
            try{
                if(-not $Definition[$property]){throw 'Unsupported/missing counter type or clock metadata; units are not guessed.'}
                if($warmup){$result[$key]=New-PcHyperVPressureMetric Warmup $null $unit ($source+'/'+$property) 'Waiting for a second sample.';continue}
                if($intervalError){throw $intervalError}
                if($kind -eq 'Rate'){
                    $delta=(ConvertTo-PcHyperVPressureNumber $Current.$bytes)-(ConvertTo-PcHyperVPressureNumber $Previous.$bytes)
                    if($delta -lt 0){throw 'Byte counter reset/wrap; interval discarded.'}
                    $value=$delta/$result.IntervalSeconds/1MB
                }else{
                    $operations=(ConvertTo-PcHyperVPressureNumber $Current.$base)-(ConvertTo-PcHyperVPressureNumber $Previous.$base)
                    $duration=(ConvertTo-PcHyperVPressureNumber $Current.$timer)-(ConvertTo-PcHyperVPressureNumber $Previous.$timer)
                    if($operations -lt 0 -or $duration -lt 0){throw 'Latency counter reset/wrap; interval discarded.'}
                    if($operations -eq 0){$result[$key]=New-PcHyperVPressureMetric Idle $null $unit ($source+'/'+$property) 'No completed operations in this interval; latency is undefined, not zero.';continue}
                    $value=$duration/$frequency/$operations*1000
                }
                $result[$key]=New-PcHyperVPressureMetric Available $value $unit ($source+'/'+$property)
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$result[$key]=New-PcHyperVPressureMetric Unavailable $null $unit ($source+'/'+$property) $_.Exception.Message}
        }
    }
    [pscustomobject]$result
}
function Get-PcHyperVPressureSnapshot([guid]$Id,$Context) {
    $started=[datetime]::UtcNow;$vm=Get-PcHyperVSelectedVm $Id;$issues=[Collections.Generic.List[object]]::new()
    foreach($issue in $Context.Issues){$issues.Add($issue)}
    $cpu=New-PcHyperVPressureMetric Unavailable $null '%' 'Hypervisor logical processor _Total' 'Counter class unavailable; root-partition CPU is not substituted.'
    if($Context.HostCpuClass){try{$raw=Get-PcHyperVPressureCim $Context.HostCpuClass "Name='_Total'" @('Name','PercentTotalRunTime','Timestamp_PerfTime');if($raw.Name -ne '_Total'){throw 'Unexpected hypervisor counter instance.'};$stamp=ConvertTo-PcHyperVPressureNumber $raw.Timestamp_PerfTime;$old=$Context.HostCpuStamp;$Context.HostCpuStamp=$stamp;if($stamp -le 0 -or ($null -ne $old -and $stamp -le $old)){throw 'Hypervisor formatted-counter clock did not advance/reset; freshness unavailable.'};$cpu=Get-PcHyperVPressureGauge $raw.PercentTotalRunTime '%' ($Context.HostCpuClass+'/_Total/PercentTotalRunTime') 100}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$cpu=New-PcHyperVPressureMetric Unavailable $null '%' $Context.HostCpuClass $_.Exception.Message}}
    $available=New-PcHyperVPressureMetric Unavailable $null MiB 'Root partition memory' 'Counter unavailable.';$commit=New-PcHyperVPressureMetric Unavailable $null '%' 'Root partition commit' 'Counter unavailable.'
    try{$memory=Get-PcHyperVPressureCim Win32_PerfFormattedData_PerfOS_Memory '' @('AvailableMBytes','PercentCommittedBytesInUse','Timestamp_PerfTime');$stamp=ConvertTo-PcHyperVPressureNumber $memory.Timestamp_PerfTime;$old=$Context.MemoryStamp;$Context.MemoryStamp=$stamp;if($stamp -le 0 -or ($null -ne $old -and $stamp -le $old)){throw 'Root memory formatted-counter clock did not advance/reset; freshness unavailable.'};$available=Get-PcHyperVPressureGauge $memory.AvailableMBytes MiB 'PerfOS_Memory/AvailableMBytes';$commit=Get-PcHyperVPressureGauge $memory.PercentCommittedBytesInUse '%' 'PerfOS_Memory/PercentCommittedBytesInUse' 100}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$issues.Add([pscustomobject]@{Source='Root partition memory';Status='UNKNOWN';Detail=$_.Exception.Message})}
    $volumes=[Collections.Generic.List[object]]::new();$next=@{}
    foreach($volume in @(Get-PcHyperVPressureVolumeMap $vm $issues)){
        $raw=$null;$metrics=$null;$previous=$null
        try{
            $raw=Get-PcHyperVPressureCim Win32_PerfRawData_PerfDisk_LogicalDisk ("Name='$($volume.Drive):'") @('Name','Frequency_PerfTime','Timestamp_PerfTime','DiskReadBytesPersec','DiskWriteBytesPersec','AvgDisksecPerRead','AvgDisksecPerRead_Base','AvgDisksecPerWrite','AvgDisksecPerWrite_Base','CurrentDiskQueueLength')
            if([string]$raw.Name -ine ($volume.Drive+':')){throw 'Unexpected logical-disk instance.'}
            $check=@(Get-Volume -DriveLetter $volume.Drive -ErrorAction Stop|Select-Object -First 2)
            if($check.Count -ne 1 -or [string]$check[0].UniqueId -ne $volume.Id){throw 'Volume identity changed during sampling; drive-letter reuse is not attributed.'}
            if((ConvertTo-PcHyperVPressureNumber $raw.Frequency_PerfTime) -le 0 -or (ConvertTo-PcHyperVPressureNumber $raw.Timestamp_PerfTime) -le 0){throw 'Invalid raw performance clock; baseline discarded.'}
            $previous=$Context.PreviousVolumes[$volume.Id]
            if($previous -and [string]$previous.Name -ine [string]$raw.Name){$previous=$null}
            $metrics=ConvertFrom-PcHyperVPressureDiskSample $raw $previous $Context.DiskDefinition
            $next[$volume.Id]=$raw
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$issues.Add([pscustomobject]@{Source=('Host volume '+$volume.Drive+':');Status='UNKNOWN';Detail=$_.Exception.Message})}
        $volumes.Add([pscustomobject]@{Drive=$volume.Drive;VolumeId=$volume.Id;Scope='Host-volume context: all workloads, not per-VM I/O';AttachedLeafPaths=$volume.Paths.ToArray();Metrics=$metrics;RawCurrent=$raw;RawPrevious=$previous})
    }
    $Context.PreviousVolumes=$next
    $gauges=Get-PcHyperVPressureVmGauges $vm
    $all=@($gauges.Cpu,$gauges.Assigned,$gauges.Demand,$gauges.DemandRatio,$cpu,$available,$commit)
    foreach($volume in $volumes){if($volume.Metrics){$all+=@($volume.Metrics.ReadRate,$volume.Metrics.WriteRate,$volume.Metrics.ReadLatency,$volume.Metrics.WriteLatency,$volume.Metrics.Queue)}}
    foreach($metric in $all){if($metric.State -eq 'Unavailable'){$issues.Add([pscustomobject]@{Source=$metric.Source;Status='UNKNOWN';Detail=$metric.Reason})}}
    # Do not silently continue after a VM disappears/migrates; no other-host substitution.
    $finalVm=Get-PcHyperVSelectedVm $Id
    if([string]$finalVm.State -ne [string]$vm.State){$issues.Add([pscustomobject]@{Source='VM state';Status='UNKNOWN';Detail=('State changed during capture: '+$vm.State+' -> '+$finalVm.State+'. Gauges reflect the initial read, not a simultaneous snapshot.')})}
    [pscustomobject]@{StartedUtc=$started.ToString('o');FinishedUtc=[datetime]::UtcNow.ToString('o');DurationSeconds=([datetime]::UtcNow-$started).TotalSeconds;VM=$gauges;VMStateAfter=[string]$finalVm.State;HypervisorCpu=$cpu;RootAvailableMemory=$available;RootCommit=$commit;Volumes=$volumes.ToArray();Coverage=$issues.ToArray();Complete=(@($issues|Where-Object Status -in @('UNKNOWN','LIMIT')).Count -eq 0)}
}
function Format-PcHyperVPressureValue($Metric,[decimal]$Divisor=1,[ValidateRange(0,4)][int]$Decimals=1) {
    if($null -eq $Metric -or $Metric.State -ne 'Available'){if($Metric -and $Metric.State -eq 'Warmup'){return 'warming'};if($Metric -and $Metric.State -eq 'Idle'){return 'idle'};return 'N/A'}
    $value=$Metric.Value/$Divisor;$format='{0:N'+$Decimals+'}'
    if($value -gt 0 -and [math]::Round([decimal]$value,$Decimals) -eq 0){return ('<'+($format -f (1/[decimal][math]::Pow(10,$Decimals))))}
    $format -f $value
}
function Write-PcHyperVPressureFrame($Snapshot,$Report) {
    Clear-PcMenuScreen;$width=100;$height=30
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    $state=$Snapshot.VM.State;if($Snapshot.VMStateAfter -ne $state){$state+=' -> '+$Snapshot.VMStateAfter}
    $lines=@("HYPER-V LIVE | $($Report.Host) | $($Snapshot.FinishedUtc)",("VM: "+$Snapshot.VM.Name+' | '+$state+' | '+$Report.VMId),("VM CPU: $(Format-PcHyperVPressureValue $Snapshot.VM.Cpu)% | Assigned: $(Format-PcHyperVPressureValue $Snapshot.VM.Assigned 1MB) MiB"),("Dynamic demand: $(Format-PcHyperVPressureValue $Snapshot.VM.Demand 1MB) MiB | Demand/assigned: $(Format-PcHyperVPressureValue $Snapshot.VM.DemandRatio 1 2)"),("Hypervisor LP total run: $(Format-PcHyperVPressureValue $Snapshot.HypervisorCpu)%"),("Root partition: available $(Format-PcHyperVPressureValue $Snapshot.RootAvailableMemory) MiB | committed $(Format-PcHyperVPressureValue $Snapshot.RootCommit)%"),'Backing host volumes (ALL workloads; not per-VM I/O):')
    foreach($line in $lines){Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $line) $width) -ForegroundColor Cyan}
    $visible=[math]::Max(1,[math]::Min(6,$height-12));$shown=0
    foreach($volume in @($Snapshot.Volumes|Select-Object -First $visible)){$shown++;$m=$volume.Metrics;Write-Host (Format-PcMenuText ("$($volume.Drive): R $(Format-PcHyperVPressureValue $m.ReadRate) MiB/s W $(Format-PcHyperVPressureValue $m.WriteRate) MiB/s | R $(Format-PcHyperVPressureValue $m.ReadLatency 1 3) ms W $(Format-PcHyperVPressureValue $m.WriteLatency 1 3) ms | Q $(Format-PcHyperVPressureValue $m.Queue)") $width)}
    if($Snapshot.Volumes.Count -gt $shown){Write-Host (Format-PcMenuText ('Additional volumes in details: '+($Snapshot.Volumes.Count-$shown)) $width)}
    Write-Host (Format-PcMenuText ("Source gaps: $(@($Snapshot.Coverage|Where-Object Status -in @('UNKNOWN','LIMIT')).Count) | capture $([math]::Round($Snapshot.DurationSeconds,1))s | retained $($Report.Results.Count)/30") $width) -ForegroundColor Yellow
    Write-Host (Format-PcMenuText '2s target refresh; native calls can delay it. N/A/idle/warming are not measured zero.' $width)
    Write-Host (Format-PcMenuText 'Enter/P: pause, details & export | Esc/Backspace/Q/B: back | Ctrl+C: quit' $width)
}
function Read-PcHyperVPressureControl([int]$Milliseconds,[bool]$Keyboard) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.ElapsedMilliseconds -lt $Milliseconds){
        if($Keyboard -and [Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key;if($value -in @('Back','B','b','0')){return 'Back'};if($value -in @('Select','P','p')){return 'Details'}}
        [Threading.Thread]::Sleep(25)
    }
    'Next'
}
function Start-PcHyperVLivePressure([guid]$Id) {
    $vm=Get-PcHyperVSelectedVm $Id;$report=New-PcHyperVReport $vm 'Live resource pressure';$context=New-PcHyperVPressureContext;$keyboard=Test-PcMenuKeyboard;$count=0
    $report.Note='Read-only live observations, not bottleneck/guest-health verdicts. VM CPU is the GUID-scoped Hyper-V CPUUsage gauge; host CPU is hypervisor LP total-run, never substituted with root-partition CPU. Root available memory and commit are root-partition context, not guest memory. Storage is all-workload activity on drive-letter volumes containing current attached leaf VHD paths, not per-VM I/O; parents, CSV/mount-point/SMB/pass-through storage may be outside scope. Native formatted counters use provider intervals; raw storage deltas use actual performance-clock intervals. No resource metering enabled/reset, VM/service changes or counter repair. Retain the latest 30 samples; each contains its own coverage. Pause clears disk baselines on resume. Native calls may delay controls/cancellation.'
    $report|Add-Member NoteProperty TotalCaptured 0
    while($true){
        try{$snapshot=Get-PcHyperVPressureSnapshot $Id $context}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{Add-PcHyperVCoverage $report ('VM '+$Id) UNKNOWN $_.Exception.Message;break}
        $count++;$report.TotalCaptured=$count
        if($report.Results.Count -ge 30){$report.Results.RemoveAt(0)}
        Add-PcHyperVEvidence $report 'Pressure sample' $(if($snapshot.Complete){'INFO'}else{'UNKNOWN'}) ($snapshot.FinishedUtc+' | CPU '+(Format-PcHyperVPressureValue $snapshot.VM.Cpu)+'%') ('VM GUID '+$Id+' / local host context') $snapshot 'Retained snapshot. Open Data for values, units, scope, raw disk clocks and source gaps.'
        $report.Coverage.Clear();foreach($issue in $snapshot.Coverage){$report.Coverage.Add($issue)}
        $report.Complete=(@($report.Results|Where-Object Status -eq UNKNOWN).Count -eq 0)
        if(-not $keyboard -and $count -ge 3){break}
        Write-PcHyperVPressureFrame $snapshot $report
        $action=Read-PcHyperVPressureControl ([int][math]::Max(50,2000-$snapshot.DurationSeconds*1000)) $keyboard
        if($action -eq 'Back'){return}
        if($action -eq 'Details'){Show-PcHyperVReport $report;$context.PreviousVolumes=@{}}
    }
    Show-PcHyperVReport $report
}
# END HYPERV PRESSURE

# BEGIN SHADOW RECOVERY
# Existing local VSS snapshots only. Source access never requests write/backup privileges.
function Initialize-PcShadowNative {
    if('PcShadowRecovery.Native' -as [type]){return}
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
namespace PcShadowRecovery {
 public sealed class Entry {
  public string Name; public string RelativePath; public uint Attributes; public long Length; public DateTime LastWriteUtc;
  public bool Directory { get {return (Attributes & 16)!=0;} }
 }
 public sealed class Listing {public Entry[] Entries; public bool Truncated;}
 public sealed class Source : IDisposable {
  public FileStream Stream; public long Length; public long LastWriteTicks;
  public void Dispose(){if(Stream!=null)Stream.Dispose();}
 }
 public sealed class Destination : IDisposable {
  internal List<SafeFileHandle> Handles=new List<SafeFileHandle>(); public string Container;
  public void Dispose(){foreach(var h in Handles)h.Dispose();Handles.Clear();}
 }
 public sealed class FindHandle : SafeHandleZeroOrMinusOneIsInvalid {
  public FindHandle():base(true){} protected override bool ReleaseHandle(){return Native.FindClose(handle);}
 }
 public static class Native {
  [StructLayout(LayoutKind.Sequential)] struct FileTime {public uint Low,High; public long Ticks {get{return ((long)High<<32)|Low;}}}
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct FindData {
   public uint Attributes; public FileTime Creation,Access,Write;public uint SizeHigh,SizeLow,Reserved0,Reserved1;
   [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)]public string Name;
   [MarshalAs(UnmanagedType.ByValTStr,SizeConst=14)]public string Alternate;
  }
  [StructLayout(LayoutKind.Sequential)] struct FileInfo {
   public uint Attributes;public FileTime Creation,Access,Write;public uint Serial,SizeHigh,SizeLow,Links,IndexHigh,IndexLow;
  }
  [StructLayout(LayoutKind.Sequential)] struct SecurityAttributes {public int Length;public IntPtr Descriptor;public int Inherit;}
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle h,out FileInfo info);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern FindHandle FindFirstFileW(string pattern,out FindData data);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool FindNextFileW(FindHandle h,out FindData data);
  [DllImport("kernel32.dll",SetLastError=true)] internal static extern bool FindClose(IntPtr h);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder path,uint size,uint flags);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern uint GetDriveTypeW(string path);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool CreateDirectoryW(string path,ref SecurityAttributes security);
  [DllImport("advapi32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text,uint revision,out IntPtr descriptor,out uint size);
  [DllImport("kernel32.dll")]static extern IntPtr LocalFree(IntPtr p);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool MoveFileW(string from,string to);
  static void Fail(){throw new Win32Exception(Marshal.GetLastWin32Error());}
  public static string Relative(string value) {
   if(value==null)throw new ArgumentException("Missing relative path.");
   if(value.Length==0)return "";
   if(value.Length>32000 || value.StartsWith("\\") || value.Contains("/"))throw new ArgumentException("Use a relative Windows path.");
   foreach(string part in value.Split('\\')) {
    if(part.Length==0 || part.Length>255 || part=="." || part==".." || part.EndsWith(".") || part.EndsWith(" ") ||
       Regex.IsMatch(part,@"[\x00-\x1f\x7f-\x9f<>:""/\\|?*]") || Regex.IsMatch(part,@"^(CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9\u00b9\u00b2\u00b3]|LPT[1-9\u00b9\u00b2\u00b3])(?:\.|$)",RegexOptions.IgnoreCase))
     throw new ArgumentException("Unsafe or unsupported filename component.");
   }
   return value;
  }
  public static string Root(string value) {
   if(value==null || !Regex.IsMatch(value,@"^\\\\\?\\GLOBALROOT\\Device\\HarddiskVolumeShadowCopy[1-9][0-9]*\\?$",RegexOptions.IgnoreCase))
    throw new ArgumentException("Unsupported VSS device path.");
   return value.TrimEnd('\\');
  }
  static FileInfo Info(SafeFileHandle h){FileInfo i;if(!GetFileInformationByHandle(h,out i))Fail();return i;}
  static SafeFileHandle Open(string path,uint access,uint share,uint disposition,uint flags) {
   var h=CreateFileW(path,access,share,IntPtr.Zero,disposition,flags,IntPtr.Zero);
   if(h.IsInvalid){int e=Marshal.GetLastWin32Error();h.Dispose();throw new Win32Exception(e);}return h;
  }
  static void DirectoryInfo(SafeFileHandle h) {
   var i=Info(h);if((i.Attributes & 16)==0 || (i.Attributes & (0x400|0x1000|0x40000|0x400000))!=0)throw new IOException("Not an ordinary directory; reparse points are skipped.");
  }
  static string SourceDirectory(string root,string relative) {
   string path=Root(root)+"\\";relative=Relative(relative);
   using(var h=Open(path,0x80,7,3,0x02200000)){DirectoryInfo(h);}
   if(relative.Length!=0)foreach(var part in relative.Split('\\')) {
    path=path.TrimEnd('\\')+"\\"+part;using(var h=Open(path,0x80,7,3,0x02200000)){DirectoryInfo(h);}
   }
   return path.TrimEnd('\\');
  }
  public static Listing List(string root,string relative,int maximum) {
   if(maximum<1 || maximum>10000)throw new ArgumentException("Invalid listing bound.");
   string path=SourceDirectory(root,relative);var rows=new List<Entry>();bool truncated=false;FindData d;
   using(var h=FindFirstFileW(path+"\\*",out d)) {
    if(h.IsInvalid){int e=Marshal.GetLastWin32Error();if(e==2)return new Listing{Entries=rows.ToArray()};throw new Win32Exception(e);}
    while(true) {
     if(d.Name!="." && d.Name!="..") {
      if(rows.Count>=maximum){truncated=true;break;}
      rows.Add(new Entry{Name=d.Name,RelativePath=relative.Length==0?d.Name:relative+"\\"+d.Name,Attributes=d.Attributes,
       Length=((long)d.SizeHigh<<32)|d.SizeLow,LastWriteUtc=DateTime.FromFileTimeUtc(d.Write.Ticks)});
     }
     if(!FindNextFileW(h,out d)){int e=Marshal.GetLastWin32Error();if(e!=18)throw new Win32Exception(e);break;}
    }
   }
   return new Listing{Entries=rows.ToArray(),Truncated=truncated};
  }
  public static Source Read(string root,string relative,long length,long writeTicks) {
   relative=Relative(relative);if(relative.Length==0)throw new ArgumentException("Select a file.");
   int index=relative.LastIndexOf('\\');SourceDirectory(root,index<0?"":relative.Substring(0,index));
   var h=Open(Root(root)+"\\"+relative,0x80000000,7,3,0x00200000);
   try {
    var i=Info(h);long size=((long)i.SizeHigh<<32)|i.SizeLow;
    if((i.Attributes & (16|0x400|0x1000|0x4000|0x40000|0x400000))!=0)throw new IOException("Directory, reparse, encrypted, offline or recall file is unsupported.");
    if(size!=length || DateTime.FromFileTimeUtc(i.Write.Ticks).Ticks!=writeTicks)throw new IOException("Source metadata changed; select the file again.");
    return new Source{Stream=new FileStream(h,FileAccess.Read,65536,false),Length=size,LastWriteTicks=writeTicks};
   }catch{h.Dispose();throw;}
  }
  public static Destination Prepare(string path,string sid) {
   if(!Regex.IsMatch(path??"",@"^[A-Za-z]:\\") || path.Contains("/") || path.Length>32000)throw new ArgumentException("Choose an existing absolute local drive directory.");
   string drive=path.Substring(0,3);Relative(path.Substring(3).TrimEnd('\\'));
   uint driveType=GetDriveTypeW(drive);if(driveType!=2 && driveType!=3)throw new IOException("Destination must be a local fixed or removable drive.");
   var lease=new Destination();
   try {
    string current="\\\\?\\"+drive;var h=Open(current,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);
    string tail=path.Substring(3).TrimEnd('\\');
    if(tail.Length!=0)foreach(string part in tail.Split('\\')){current=current.TrimEnd('\\')+"\\"+part;h=Open(current,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);}
    var actual=new StringBuilder(32768);uint count=GetFinalPathNameByHandleW(h,actual,(uint)actual.Capacity,2);
    if(count==0 || count>=actual.Capacity)throw new IOException("Cannot verify the physical destination.");
    if(!Regex.IsMatch(actual.ToString(),@"^\\Device\\HarddiskVolume[0-9]+(?:\\|$)",RegexOptions.IgnoreCase))throw new IOException("Destination is not a verified live local volume.");
    if(!Regex.IsMatch(sid??"",@"^S-1-[0-9-]+$"))throw new ArgumentException("Invalid recovery owner SID.");
    string container=path.TrimEnd('\\')+"\\Shadow-Recovery-"+DateTime.UtcNow.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N");
    IntPtr sd;uint size;
    if(!ConvertStringSecurityDescriptorToSecurityDescriptorW("O:"+sid+"D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FA;;;"+sid+")",1,out sd,out size))Fail();
    try{var sa=new SecurityAttributes{Length=Marshal.SizeOf(typeof(SecurityAttributes)),Descriptor=sd};if(!CreateDirectoryW("\\\\?\\"+container,ref sa))Fail();}finally{LocalFree(sd);}
    lease.Container=container;h=Open("\\\\?\\"+container,0x80,3,3,0x02200000);lease.Handles.Add(h);DirectoryInfo(h);return lease;
   }catch{lease.Dispose();throw;}
  }
  // Only fresh names inside the private recovery container are writable.
  public static FileStream WriteNew(Destination lease,string name) {
   if(lease==null || lease.Handles.Count==0 || String.IsNullOrEmpty(lease.Container))throw new IOException("Destination lease closed.");
   Relative(name);if(name.Contains("\\"))throw new ArgumentException("Basename required.");
   var h=Open("\\\\?\\"+lease.Container+"\\"+name,0x40000000,0,1,0x00200000);
   try{return new FileStream(h,FileAccess.Write,65536,false);}catch{h.Dispose();throw;}
  }
  public static void Commit(Destination lease,string temporary,string final) {
   Relative(temporary);Relative(final);if(temporary.Contains("\\") || final.Contains("\\") || lease.Handles.Count==0)throw new IOException("Invalid commit.");
   if(!MoveFileW("\\\\?\\"+lease.Container+"\\"+temporary,"\\\\?\\"+lease.Container+"\\"+final))Fail();
  }
 }
}
'@
}

function Test-PcShadowRelative([string]$Path) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Relative($Path)}
function ConvertTo-PcShadowRecord($Row) {
    $id=[guid]$Row.ID
    if($id -eq [guid]::Empty){throw 'Snapshot ID is missing.'}
    if([string]$Row.VolumeName -notmatch '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\$'){throw 'Unsupported snapshot volume identity.'}
    $volume=[guid]([string]$Row.VolumeName).Substring(11,36)
    Initialize-PcShadowNative
    $device=[PcShadowRecovery.Native]::Root([string]$Row.DeviceObject)
    $created=$null;if($Row.InstallDate -is [datetime]){$created=$Row.InstallDate.ToUniversalTime()}
    [pscustomobject]@{Id=$id;VolumeId=$volume;Device=$device;CreatedUtc=$created;State=$Row.State;ClientAccessible=$Row.ClientAccessible}
}
function Get-PcShadowInventory {
    $errors=[Collections.Generic.List[string]]::new();$snapshots=[Collections.Generic.List[object]]::new();$volumes=@();$complete=$true
    try{
        $raw=@(Get-CimInstance Win32_ShadowCopy -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 513)
        if($raw.Count -gt 512){$complete=$false;$errors.Add('Snapshot inventory capped at 512.')}
        foreach($row in @($raw | Select-Object -First 512)){
            try{$snapshots.Add((ConvertTo-PcShadowRecord $row))}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Unsupported snapshot: '+$_.Exception.Message)}
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Snapshot inventory unavailable: '+$_.Exception.Message)}
    try{$volumes=@(Get-CimInstance Win32_Volume -OperationTimeoutSec 5 -ErrorAction Stop | Select-Object -First 257);if($volumes.Count -gt 256){$complete=$false;$errors.Add('Volume inventory capped at 256.');$volumes=@($volumes | Select-Object -First 256)}}
    catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$complete=$false;$errors.Add('Volume labels unavailable: '+$_.Exception.Message)}
    [pscustomobject]@{CollectedUtc=[datetime]::UtcNow;Complete=$complete;Results=$snapshots.ToArray();Volumes=$volumes;Errors=$errors.ToArray()}
}
function Assert-PcShadowIdentity($Snapshot) {
    $rows=@(Get-CimInstance Win32_ShadowCopy -Filter ("ID='{0}'" -f ([guid]$Snapshot.Id).ToString('B')) -OperationTimeoutSec 5 -ErrorAction Stop)
    if($rows.Count -ne 1){throw 'Selected snapshot disappeared or cannot be identified. No live-file fallback is used.'}
    $now=ConvertTo-PcShadowRecord $rows[0]
    if($now.Id -ne $Snapshot.Id -or $now.VolumeId -ne $Snapshot.VolumeId -or $now.Device -ine $Snapshot.Device){throw 'Snapshot identity/device changed; stop and select again.'}
}
function Get-PcShadowSkipReason($Entry) {
    try{$null=Test-PcShadowRelative ([string]$Entry.RelativePath)}catch{return 'Unsupported filename: '+$_.Exception.Message}
    $attributes=[uint32]$Entry.Attributes
    if(($attributes -band 0x400) -ne 0){return 'Reparse point: not followed or recovered.'}
    if(($attributes -band (0x1000 -bor 0x40000 -bor 0x400000)) -ne 0){return 'Offline/cloud recall file: not hydrated.'}
    if(($attributes -band 0x4000) -ne 0){return 'EFS encrypted file: unsupported.'}
    return ''
}
function Get-PcShadowFolder($Snapshot,[string]$RelativePath,[int]$Maximum=1000) {
    $null=Test-PcShadowRelative $RelativePath;Assert-PcShadowIdentity $Snapshot
    $listing=[PcShadowRecovery.Native]::List($Snapshot.Device,$RelativePath,$Maximum)
    Assert-PcShadowIdentity $Snapshot
    $listing
}
function Find-PcShadowFiles {
    param($Snapshot,[string]$RelativePath,[string]$Pattern,[int]$MaximumResults=1000,[int]$MaximumEntries=100000,[int]$Seconds=120)
    $null=Test-PcShadowRelative $RelativePath
    if([string]::IsNullOrWhiteSpace($Pattern) -or $Pattern.Length -gt 200 -or $Pattern -match '[\\/:\x00-\x1f]'){throw 'Enter a filename wildcard only, for example *.docx or *invoice*.'}
    if($MaximumResults -lt 1 -or $MaximumResults -gt 1000 -or $MaximumEntries -lt 1 -or $MaximumEntries -gt 100000 -or $Seconds -lt 1 -or $Seconds -gt 120){throw 'Invalid search limits.'}
    $wildcard=[Management.Automation.WildcardPattern]::new($Pattern,[Management.Automation.WildcardOptions]::IgnoreCase)
    $queue=[Collections.Generic.Queue[object]]::new();$queue.Enqueue([pscustomobject]@{Path=$RelativePath;Depth=0})
    $results=[Collections.Generic.List[object]]::new();$errors=[Collections.Generic.List[string]]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$seen=0;$skipped=0;$complete=$true
    while($queue.Count -gt 0){
        if($watch.Elapsed.TotalSeconds -ge $Seconds -or $seen -ge $MaximumEntries -or $results.Count -ge $MaximumResults){$complete=$false;$errors.Add('Search time/entry/result limit reached.');break}
        $folder=$queue.Dequeue()
        try{$listing=Get-PcShadowFolder $Snapshot $folder.Path ([Math]::Min(1000,$MaximumEntries-$seen))}
        catch [System.Management.Automation.PipelineStoppedException]{throw}
        catch{$complete=$false;$errors.Add($folder.Path+': '+$_.Exception.Message);break}
        if($listing.Truncated){$complete=$false;$errors.Add($folder.Path+': folder exceeds listing limit; some entries were omitted.')}
        foreach($entry in $listing.Entries){
            $seen++;$reason=Get-PcShadowSkipReason $entry
            if($reason){$skipped++;continue}
            if($entry.Directory){
                if($folder.Depth -ge 64 -or $queue.Count -ge 10000){$complete=$false;$skipped++;continue}
                $queue.Enqueue([pscustomobject]@{Path=$entry.RelativePath;Depth=$folder.Depth+1})
            }elseif($wildcard.IsMatch($entry.Name)){$results.Add($entry);if($results.Count -ge $MaximumResults){$complete=$false;break}}
        }
        Write-Progress -Activity 'Search snapshot filenames' -Status ("$seen entries; $($results.Count) matches; $skipped skipped")
    }
    Write-Progress -Activity 'Search snapshot filenames' -Completed
    [pscustomobject]@{SnapshotId=$Snapshot.Id;VolumeId=$Snapshot.VolumeId;Folder=$RelativePath;Pattern=$Pattern;Complete=$complete;Skipped=$skipped;Examined=$seen;Errors=$errors.ToArray();Results=$results.ToArray();Note='Filename search only. Skipped/denied entries are not searched; no absence-of-file guarantee.'}
}

# Small native wrappers allow isolated tests without touching real snapshots.
function Open-PcShadowSource($Snapshot,$Entry) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Read($Snapshot.Device,$Entry.RelativePath,$Entry.Length,$Entry.LastWriteUtc.Ticks)}
function New-PcShadowDestination([string]$Path) {Initialize-PcShadowNative;[PcShadowRecovery.Native]::Prepare($Path,[Security.Principal.WindowsIdentity]::GetCurrent().User.Value)}
function New-PcShadowOutput($Destination,[string]$Name) {[PcShadowRecovery.Native]::WriteNew($Destination,$Name)}
function Complete-PcShadowOutput($Destination,[string]$Temporary,[string]$Name) {[PcShadowRecovery.Native]::Commit($Destination,$Temporary,$Name)}
function Write-PcShadowRecoveryReport($Destination,$Report,[string]$Name) {
    $stream=$null
    try{$bytes=[Text.UTF8Encoding]::new($false).GetBytes((ConvertTo-Json -InputObject $Report -Depth 8));$stream=New-PcShadowOutput $Destination $Name;$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{if($stream){$stream.Dispose()}}
}
function Copy-PcShadowFile {
    [CmdletBinding(SupportsShouldProcess=$true,ConfirmImpact='Medium')]
    param($Snapshot,$Entry,[Parameter(Mandatory=$true)][string]$DestinationDirectory)
    Assert-PcMaintenanceAdmin
    if($Entry.Directory){throw 'Select one file; recursive folder recovery is not supported.'}
    $reason=Get-PcShadowSkipReason $Entry;if($reason){throw $reason}
    $null=Test-PcShadowRelative $Entry.Name
    if($Entry.Name.Contains('\') -or ($Entry.RelativePath -split '\\')[-1] -cne $Entry.Name){throw 'Source basename does not match the selected path.'}
    if($DestinationDirectory -notmatch '^[A-Za-z]:\\' -or $DestinationDirectory.Contains('/')){throw 'Choose an existing absolute local drive directory.'}
    $null=Test-PcShadowRelative $DestinationDirectory.Substring(3).TrimEnd('\')
    Assert-PcShadowIdentity $Snapshot
    if(-not $PSCmdlet.ShouldProcess($DestinationDirectory,('Copy one file from snapshot '+$Snapshot.Id+' into a new recovery folder; never overwrite'))){return}
    $source=$null;$destination=$null;$output=$null;$temporary='._partial_'+[guid]::NewGuid().ToString('N')+'.bin';$reportName='._report_'+[guid]::NewGuid().ToString('N')+'.json'
    $report=[pscustomobject]@{StartedUtc=[datetime]::UtcNow;FinishedUtc=$null;SnapshotId=$Snapshot.Id;VolumeId=$Snapshot.VolumeId;SnapshotCreatedUtc=$Snapshot.CreatedUtc;SourceDevice=$Snapshot.Device;SourceRelativePath=$Entry.RelativePath;SourceLength=[long]$Entry.Length;SourceLastWriteUtc=$Entry.LastWriteUtc;DestinationContainer='';FilePath='';PartialPath='';ReportPath='';BytesCopied=0L;Complete=$false;Status='PARTIAL';Error='';Notes=@('Contents of one unnamed data stream only; source ACLs, alternate streams, original timestamps and sparse layout are not restored.','Snapshot application consistency and backup completeness are not certified. No automatic opening/execution. Recovery is not a forensic image. Destination ACLs depend on filesystem support. Partial files are retained.')}
    try{
        $source=Open-PcShadowSource $Snapshot $Entry
        Assert-PcShadowIdentity $Snapshot
        $destination=New-PcShadowDestination $DestinationDirectory
        $report.DestinationContainer=$destination.Container;$report.PartialPath=$destination.Container+'\'+$temporary;$report.ReportPath=$destination.Container+'\'+$reportName
        # Save a PARTIAL receipt before reading bytes, even if a hard stop prevents final reporting.
        Write-PcShadowRecoveryReport $destination $report ('._started_'+[guid]::NewGuid().ToString('N')+'.json')
        $output=New-PcShadowOutput $destination $temporary
        $buffer=New-Object byte[] 1048576
        while(($read=$source.Stream.Read($buffer,0,$buffer.Length)) -gt 0){$output.Write($buffer,0,$read);$report.BytesCopied+=$read;Write-Progress -Activity 'Recover snapshot file' -Status ("$($report.BytesCopied) / $($report.SourceLength) bytes")}
        if($report.BytesCopied -ne $report.SourceLength){throw 'Source length differs from copied bytes; output retained as partial.'}
        $output.Flush($true);$output.Dispose();$output=$null
        Assert-PcShadowIdentity $Snapshot
        Complete-PcShadowOutput $destination $temporary $Entry.Name
        $report.FilePath=$destination.Container+'\'+$Entry.Name;$report.PartialPath='';$report.Complete=$true;$report.Status='COMPLETE'
    }catch [System.Management.Automation.PipelineStoppedException]{$report.Error='Interrupted; retained output may be partial.';throw}
    catch [OperationCanceledException]{$report.Error='Interrupted; retained output may be partial.';throw}
    catch{$report.Error=$_.Exception.Message}
    finally{
        if($output){$output.Dispose()};if($source){$source.Dispose()};$report.FinishedUtc=[datetime]::UtcNow
        if($destination){
            # Direct IO through an already-owned destination; never retry the source copy.
            try{Write-PcShadowRecoveryReport $destination $report $reportName}catch{Write-Warning ('Recovery report could not be finalized: '+$_.Exception.Message)}
            $destination.Dispose()
        }
    }
    Write-Progress -Activity 'Recover snapshot file' -Completed
    $report
}

function ConvertTo-PcShadowDisplay([string]$Text) {ConvertTo-PcBrowserDisplayText $Text}
function Show-PcShadowFile($Snapshot,$Entry) {
    $state=@{}
    while($true){
        $items=@((New-PcMenuItem '1' 'File details'),(New-PcMenuItem '2' 'Copy file to a new recovery folder' 'Change' 'Never overwrites; no in-place restore'))
        $choice=Read-PcCategoryMenu 'Shadow copies > Selected file' $items $state (ConvertTo-PcShadowDisplay $Entry.RelativePath)
        if($choice -eq 'B'){return}
        if($choice -eq '1'){Show-PcBrowserEvidence $Entry 'Snapshot file details';continue}
        try{
            $path=Read-PcInput 'Existing local destination directory (a NEW recovery subfolder will be created)'
            foreach($line in @("Snapshot: $($Snapshot.Id) | $($Snapshot.CreatedUtc) UTC","File: $($Entry.RelativePath) | $($Entry.Length) bytes","Destination parent: $path")){Write-Host (ConvertTo-PcShadowDisplay $line)}
            Write-Host 'Contents only. Partial copies are retained. Nothing is opened automatically.'
            if((Read-PcInput 'Copy this file? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
            $report=Copy-PcShadowFile $Snapshot $Entry $path -Confirm:$false
            Show-PcBrowserEvidence $report 'File recovery result (check ReportPath and any report-write warning)'
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
        catch{Write-Warning (ConvertTo-PcShadowDisplay $_.Exception.Message);Wait-PcMenuReturn}
    }
}
function ConvertTo-PcShadowMenuItems($Entries) {
    foreach($entry in @($Entries | Sort-Object @{Expression='Directory';Descending=$true},Name)){
        $kind=if($entry.Directory){'[DIR]'}else{'[FILE]'}
        [pscustomobject]@{Id=$entry.RelativePath;Label=(ConvertTo-PcShadowDisplay ($kind+' '+$entry.Name));Detail=(ConvertTo-PcShadowDisplay ("$($entry.Length) bytes | $($entry.LastWriteUtc.ToString('u')) | $($entry.RelativePath)"));SearchText=(ConvertTo-PcShadowDisplay $entry.RelativePath);DisabledReason=(Get-PcShadowSkipReason $entry);Record=$entry}
    }
}
function Start-PcShadowSearch($Snapshot,[string]$RelativePath) {
    $pattern=Read-PcInput 'Filename wildcard below this folder [for example *.docx]'
    $report=Find-PcShadowFiles $Snapshot $RelativePath $pattern;$state=@{}
    while($true){
        $answer=Show-PcMenu -Title 'Shadow copies > Filename search' -Items @(ConvertTo-PcShadowMenuItems $report.Results) -State $state -Filterable -HeaderLines @("Complete traversal: $($report.Complete) | examined $($report.Examined) | skipped $($report.Skipped)",'C: coverage and limits | E: export JSON/CSV') -Commands @{C='Coverage';E='Export'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Command'){
            if($answer.Command -eq 'C'){Show-PcBrowserEvidence ($report | Select-Object * -ExcludeProperty Results) 'Search coverage'}
            if($answer.Command -eq 'E'){Export-PcSearchResults $report;Wait-PcMenuReturn}
        }elseif($answer.Action -eq 'Select'){Show-PcShadowFile $Snapshot $answer.Item.Record}
    }
}
function Start-PcShadowBrowser($Snapshot) {
    $relative='';$state=@{}
    while($true){
        try{
            $listing=Get-PcShadowFolder $Snapshot $relative
            $answer=Show-PcMenu -Title 'Shadow copies > Browse' -Items @(ConvertTo-PcShadowMenuItems $listing.Entries) -State $state -Filterable -Refreshable -HeaderLines @((ConvertTo-PcShadowDisplay ("$($Snapshot.CreatedUtc) UTC | $($Snapshot.Id) | \$relative")),"Folder capped at 1,000 entries | truncated: $($listing.Truncated) | S: filename search | I: snapshot details",'Back: parent folder (snapshot list at root) | source is read-only') -Commands @{S='Search';I='Info'}
            if($answer.Action -eq 'Back'){
                if(-not $relative){return};$at=$relative.LastIndexOf('\');$relative=if($at -lt 0){''}else{$relative.Substring(0,$at)};$state=@{};continue
            }
            if($answer.Action -eq 'Command'){
                if($answer.Command -eq 'S'){Start-PcShadowSearch $Snapshot $relative}
                if($answer.Command -eq 'I'){Show-PcBrowserEvidence $Snapshot 'Selected snapshot'}
            }elseif($answer.Action -eq 'Select'){
                $entry=$answer.Item.Record
                if($entry.Directory){$relative=$entry.RelativePath;$state=@{}}else{Show-PcShadowFile $Snapshot $entry}
            }
        }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
        catch{Write-Warning (ConvertTo-PcShadowDisplay $_.Exception.Message);Wait-PcMenuReturn;return}
    }
}
function Start-PcShadowRecovery {
    Assert-PcMaintenanceAdmin;Initialize-PcShadowNative;$state=@{}
    while($true){
        $inventory=Get-PcShadowInventory
        $ids=@($inventory.Results | ForEach-Object {$_.VolumeId.ToString()} | Sort-Object -Unique)
        $items=@(foreach($id in $ids){
            $volume=@($inventory.Volumes | Where-Object {([string]$_.DeviceID).TrimEnd('\') -ieq ('\\?\Volume{'+$id+'}')}) | Select-Object -First 1
            $count=@($inventory.Results | Where-Object {$_.VolumeId.ToString() -eq $id}).Count
            [pscustomobject]@{Id=$id;Label=(ConvertTo-PcShadowDisplay ("$($volume.DriveLetter) $($volume.Label) | $count snapshots"));Detail=('Volume {'+$id+'}');SearchText=$id;Record=$id}
        })
        $answer=Show-PcMenu -Title 'Storage > Shadow copies / file recovery' -Items $items -State $state -Filterable -Refreshable -HeaderLines @("Local host: $([Environment]::MachineName) | inventory complete: $($inventory.Complete)",'Existing snapshots only; no create/delete/mount or in-place restore.','I: inventory / errors | E: export snapshot inventory') -Commands @{I='Info';E='Export'} -EmptyMessage 'No supported snapshots discovered. Check inventory/errors; absence does not prove no backups exist.'
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Command'){
            if($answer.Command -eq 'I'){Show-PcBrowserEvidence ($inventory | Select-Object * -ExcludeProperty Results,Volumes) 'Snapshot inventory coverage'}
            if($answer.Command -eq 'E'){Export-PcSearchResults $inventory;Wait-PcMenuReturn}
        }elseif($answer.Action -eq 'Select'){
            $volumeId=$answer.Item.Record;$snapshotState=@{}
            while($true){
                $items=@(foreach($snapshot in @($inventory.Results | Where-Object {$_.VolumeId.ToString() -eq $volumeId} | Sort-Object CreatedUtc -Descending)){
                    $date=if($snapshot.CreatedUtc){$snapshot.CreatedUtc.ToString('u')}else{'Unknown creation time'}
                    [pscustomobject]@{Id=$snapshot.Id.ToString();Label=$date;Detail=($snapshot.Id.ToString()+' | '+$snapshot.Device);Record=$snapshot}
                })
                $selection=Show-PcMenu -Title 'Shadow copies > Select snapshot' -Items $items -State $snapshotState -Filterable -HeaderLines @('Dates are UTC. Snapshot IDs are revalidated before reads.')
                if($selection.Action -eq 'Back'){break}
                if($selection.Action -eq 'Select'){Start-PcShadowBrowser $selection.Item.Record}
            }
        }
    }
}
# END SHADOW RECOVERY

# BEGIN ONEDRIVE TROUBLESHOOTING
# Read-only local OneDrive diagnostics. Native helper is compiled in CI, never here.
function Get-PcOneDrivePackage {
    [pscustomobject]@{Version='0.1.0';Uri='https://tools.d0xd.com/win/onedrive/dist/OneDriveCollector.exe';Sha256='BUILD_IN_CI' # ONEDRIVE_COLLECTOR_PIN
    }
}
function Get-PcOneDriveIdentity {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'OneDrive troubleshooting requires Windows.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{[pscustomobject]@{Sid=$identity.User.Value;User=$identity.Name;SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId;Machine=[Environment]::MachineName}}finally{$identity.Dispose()}
}
function New-PcOneDriveSession {
    $identity=Get-PcOneDriveIdentity;$package=Get-PcOneDrivePackage
    if($package.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'CI-built collector pin is unavailable. Use the published /win launcher; no unverified helper was executed.'}
    $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
    if($architecture -ne 'AMD64'){throw 'The native OneDrive collector currently supports x64 Windows only.'}
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-onedrive-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($directory)
    try{
        # Private invocation directory; executable remains pinned open against writes/deletion while it runs.
        $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new($identity.Sid))
        foreach($sid in @($identity.Sid,'S-1-5-18','S-1-5-32-544')){$rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow');$acl.AddAccessRule($rule)}
        Set-Acl -LiteralPath $directory -AclObject $acl -ErrorAction Stop
        $path=Join-Path $directory 'OneDriveCollector.exe'
        Write-Host 'Downloading the CI-built OneDrive collector; SHA-256 verification is required before execution.'
        Invoke-WebRequest -UseBasicParsing -Uri ($package.Uri+'?sha256='+$package.Sha256) -OutFile $path -TimeoutSec 30 -ErrorAction Stop
        if((Get-Item -LiteralPath $path).Length -gt 4MB -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $package.Sha256){throw 'OneDrive collector checksum/size mismatch; nothing executed.'}
        [pscustomobject]@{Directory=$directory;Path=$path;Sha256=$package.Sha256;Identity=$identity;Version=$package.Version}
    }catch{Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue;throw}
}
function Remove-PcOneDriveSession($Session) {
    if($Session -and [IO.Path]::GetFileName($Session.Directory) -match '^toolkit-onedrive-[a-f0-9]{32}$'){
        $parent=[IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($Session.Directory)).TrimEnd('\','/')
        if($parent -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')){Remove-Item -LiteralPath $Session.Directory -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
function Invoke-PcOneDriveCollector {
    param($Session,[ValidateRange(1,30)][int]$Seconds=20)
    $process=$null;$pin=$null;$started=$false;$status='Failed';$errorText='';$output=[Text.StringBuilder]::new();$errors=[Text.StringBuilder]::new();$watch=[Diagnostics.Stopwatch]::StartNew();$exitCode=$null
    try{
        $pin=[IO.File]::Open($Session.Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($pin)).Replace('-','')}finally{$sha.Dispose()}
        if($actual -ne $Session.Sha256 -or $Session.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'Collector hash mismatch immediately before execution.'}
        $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Session.Path;$info.Arguments='--collect';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
        $info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false,$true)
        $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$process.Start();if(-not $started){throw 'Collector did not start.'}
        $outBuffer=New-Object char[] 65536;$errBuffer=New-Object char[] 4096
        $outTask=$process.StandardOutput.ReadAsync($outBuffer,0,$outBuffer.Length);$errTask=$process.StandardError.ReadAsync($errBuffer,0,$errBuffer.Length);$outDone=$false;$errDone=$false
        while(-not ($outDone -and $errDone -and $process.HasExited)){
            $progressed=$false
            if($watch.Elapsed.TotalSeconds -ge $Seconds){$status='Timeout';$errorText='Native collector exceeded its total time budget; complete prior JSON records may be retained.';break}
            if(-not $outDone -and $outTask.IsCompleted){$progressed=$true;$n=$outTask.GetAwaiter().GetResult();if($n -eq 0){$outDone=$true}else{
                if($output.Length+$n -gt 4MB){$status='OutputLimit';$errorText='Native output exceeded 4 MiB; collection stopped.';break};$null=$output.Append($outBuffer,0,$n);$outTask=$process.StandardOutput.ReadAsync($outBuffer,0,$outBuffer.Length)
            }}
            if(-not $errDone -and $errTask.IsCompleted){$progressed=$true;$n=$errTask.GetAwaiter().GetResult();if($n -eq 0){$errDone=$true}else{
                if($errors.Length+$n -gt 8192){$status='OutputLimit';$errorText='Native stderr exceeded 8 KiB; collection stopped.';break};$null=$errors.Append($errBuffer,0,$n);$errTask=$process.StandardError.ReadAsync($errBuffer,0,$errBuffer.Length)
            }}
            if(-not $progressed){Start-Sleep -Milliseconds 10}
        }
        if($process.HasExited){$exitCode=$process.ExitCode;if($outDone -and $errDone){$status=if($exitCode -eq 0){'Success'}else{'Crashed'};if($exitCode -ne 0){$errorText='Native collector exited unsuccessfully.'}}}
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{throw}catch{$errorText=$_.Exception.Message}
    finally{
        if($process){if($started){try{if(-not $process.HasExited){$process.Kill();if(-not $process.WaitForExit(2000)){Write-Warning 'Owned collector termination was not confirmed within two seconds.'}}}catch{Write-Warning 'The owned collector could not be confirmed stopped.'}};$process.Dispose()}
        if($pin){$pin.Dispose()};$watch.Stop()
    }
    [pscustomobject]@{Status=$status;StdOut=$output.ToString();StdErr=$errors.ToString();Error=$errorText;ExitCode=$exitCode;DurationSeconds=$watch.Elapsed.TotalSeconds}
}
function Get-PcOneDriveStateName($Raw) {
    if($null -eq $Raw){return 'Unavailable'}
    $names=@('InSync','Syncing','Paused','Error','Warning','Offline')
    if($Raw -is [bool] -or $Raw -is [string] -or $Raw -isnot [ValueType]){throw 'Native state must be an integer.'}
    $n=[decimal]$Raw;if($n -ne [math]::Truncate($n) -or $n -lt [int]::MinValue -or $n -gt [int]::MaxValue){throw 'Invalid native state.'}
    if($n -ge 0 -and $n -le 5){return $names[[int]$n]};'Unknown ('+[string]$Raw+')'
}
function New-PcOneDriveCoverage([string]$Source,[string]$Status,[string]$Detail) {[pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail}}
function ConvertFrom-PcOneDriveOutput {
    param($Native,$Identity)
    $coverage=[Collections.Generic.List[object]]::new();$inventory=[ordered]@{};$updates=@{};$header=$null;$ended=$false;$invalid=$false
    if($Native.Status -ne 'Success'){$coverage.Add((New-PcOneDriveCoverage 'Native collector' UNKNOWN ($Native.Status+': '+$Native.Error+' '+$Native.StdErr)))}
    if($Native.Status -eq 'Success' -and -not [string]::IsNullOrWhiteSpace($Native.StdErr)){$coverage.Add((New-PcOneDriveCoverage 'Native stderr' UNKNOWN $Native.StdErr))}
    try{
        if($Native.StdOut.Length -gt 4MB){throw 'Native output exceeds limit.'}
        $lines=$Native.StdOut -split "`n";if($lines.Count -gt 132){throw 'Too many native records.'}
        foreach($line in $lines){
            if([string]::IsNullOrWhiteSpace($line)){continue};if($line.Length -gt 131072){throw 'Native record exceeds limit.'}
            $row=$line | ConvertFrom-Json -ErrorAction Stop
            if($ended){throw 'Data follows the terminal record.'}
            if(-not $header){
                if($row.Type -ne 'Header' -or $row.Schema -ne 1 -or $row.Version -ne '0.1.0' -or $row.Sid -cne $Identity.Sid -or $row.SessionId -ne $Identity.SessionId){throw 'Collector schema/version/user/session identity mismatch.'}
                if($row.ContextVerified -isnot [bool] -or $row.InventoryComplete -isnot [bool] -or $row.RootCount -is [string] -or $row.RootCount -is [bool] -or $null -eq $row.RootCount -or $row.RootCount -lt 0 -or $row.RootCount -gt 64 -or [decimal]$row.RootCount -ne [math]::Truncate([decimal]$row.RootCount)){throw 'Malformed native header.'}
                if($row.ClientStatus -notin @('Running','Stopped','Unknown')){throw 'Invalid client status.'};$header=$row;continue
            }
            if($row.Type -eq 'End'){
                if($row.RootCount -ne $header.RootCount -or $inventory.Count -ne $header.RootCount -or $updates.Count -ne $inventory.Count){throw 'Native inventory/query record count mismatch.'}
                $ended=$true;if($row.InitializationError){$coverage.Add((New-PcOneDriveCoverage 'COM initialization' UNKNOWN $row.InitializationError))};continue
            }
            if($row.Type -notin @('Inventory','Root') -or $row.RootId -isnot [string] -or -not $row.RootId.StartsWith(('OneDrive!'+$Identity.Sid+'!'),[StringComparison]::Ordinal)){throw 'Unexpected record or another user sync root.'}
            foreach($field in @('RootId','Account','Library','Service','LocalPath','StatusLabel','Message','ActionLabel','ActionDescription','HResult','Detail','MetadataError','QuotaStatus','QuotaLabel')){if($row.$field -isnot [string] -or $row.$field.Length -gt 4096){throw ('Invalid native field: '+$field)}}
            if($row.QueryStatus -notin @('NotQueried','Success','WrongUserContext','UnsupportedWindows','ClientStopped','ClientUnknown','APIUnavailable','QueryFailed')){throw 'Unknown native query outcome.'}
            $state='Unavailable'
            if($row.QueryStatus -eq 'Success'){
                if($null -eq $row.RawState){throw 'Successful query has no native state.'};$state=Get-PcOneDriveStateName $row.RawState
            }elseif($null -ne $row.RawState){throw 'Failed query cannot supply a success state.'}
            foreach($field in @('QuotaUsed','QuotaTotal')){if($null -ne $row.$field){if($row.$field -is [string] -or $row.$field -is [bool] -or $row.$field -isnot [ValueType] -or [decimal]$row.$field -lt 0 -or [decimal]$row.$field -gt [decimal]'18446744073709551615' -or [decimal]$row.$field -ne [math]::Truncate([decimal]$row.$field)){throw 'Invalid quota value.'}}}
            if($row.QuotaStatus -eq 'Available' -and ($null -eq $row.QuotaUsed -or $null -eq $row.QuotaTotal)){throw 'Available quota has no numeric capacity.'}
            if($null -ne $row.Truncated -and $row.Truncated -isnot [bool]){throw 'Invalid truncation indicator.'}
            $row | Add-Member NoteProperty ParsedState $state
            if($row.Type -eq 'Inventory'){if($inventory.Contains($row.RootId) -or $updates.Count){throw 'Duplicate or late inventory record.'};$inventory[$row.RootId]=$row}
            else{
                if(-not $inventory.Contains($row.RootId) -or $updates.ContainsKey($row.RootId)){throw 'Unknown/duplicate queried root.'}
                if($row.LocalPath -cne $inventory[$row.RootId].LocalPath){throw 'Root path changed between inventory and query.'};$updates[$row.RootId]=$row
            }
        }
    }catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$invalid=$true;$coverage.Add((New-PcOneDriveCoverage 'Native output' UNKNOWN ('Malformed/incomplete output: '+$_.Exception.Message)))}
    if(-not $ended){$coverage.Add((New-PcOneDriveCoverage 'Native completion' UNKNOWN 'No valid final record. Available inventory/complete prior records are partial.'))}
    if($header){
        if(-not $header.ContextVerified -or $Identity.Sid -eq 'S-1-5-18' -or $Identity.SessionId -eq 0){$coverage.Add((New-PcOneDriveCoverage 'User context' UNKNOWN 'SYSTEM, alternate user, noninteractive session or unverified affected user. Current-user inventory only; run in the affected user session.'))}
        if(-not $header.InventoryComplete){$coverage.Add((New-PcOneDriveCoverage 'Root inventory' UNKNOWN $header.InventoryError))}
        if($header.ClientStatus -ne 'Running'){$coverage.Add((New-PcOneDriveCoverage 'OneDrive client' $(if($header.ClientStatus -eq 'Stopped'){'INFO'}else{'UNKNOWN'}) ('Current-user/session client status: '+$header.ClientStatus+'. No client was launched or restarted.')))}
        if($header.ApiGate -eq 'UnsupportedWindows'){$coverage.Add((New-PcOneDriveCoverage 'Windows compatibility' UNKNOWN ('Windows build '+$header.WindowsBuild+' is below the documented status-UI baseline 23504. Registry inventory only.')))}
        if($header.RootCount -eq 0 -and $header.InventoryComplete){$coverage.Add((New-PcOneDriveCoverage 'Root discovery' INFO 'No registered OneDrive/SharePoint sync roots found for this collecting SID. This is not a successful sync result.'))}
    }
    $results=@(foreach($id in $inventory.Keys){
        $row=$inventory[$id];if($updates.ContainsKey($id)){$row=$updates[$id]}
        # Never accept a green status from the wrong user or unsupported/stopped context, even in malformed fixtures.
        $usable=$header -and $header.ContextVerified -and $Identity.Sid -ne 'S-1-5-18' -and $Identity.SessionId -ne 0 -and $header.ClientStatus -eq 'Running' -and $header.ApiGate -eq 'ProbeRequired'
        $state=if($usable){$row.ParsedState}else{'Unavailable'};$raw=if($usable){$row.RawState}else{$null}
        if(-not $usable -or $row.QueryStatus -ne 'Success'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ($row.QueryStatus+' '+$row.HResult+'; sync state unavailable.')))}
        if($row.Truncated){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN 'Native string limit reached; some detail was truncated.'))}
        if($row.MetadataError -or $row.Detail -or $row.QuotaStatus -like 'Failed*'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ($row.MetadataError+' '+$row.Detail+' '+$row.QuotaStatus)))}
        if($state -like 'Unknown*'){$coverage.Add((New-PcOneDriveCoverage $id UNKNOWN ('Unrecognized raw provider state: '+$raw)))}
        [pscustomobject]@{RootId=$id;Account=$row.Account;Library=$row.Library;Service=$row.Service;LocalPath=$row.LocalPath;QueryStatus=$row.QueryStatus;RawState=$raw;State=$state;StatusLabel=$row.StatusLabel;Message=$row.Message;SuggestedAction=$row.ActionLabel;ActionDescription=$row.ActionDescription;QuotaStatus=$row.QuotaStatus;QuotaUsed=$row.QuotaUsed;QuotaTotal=$row.QuotaTotal;QuotaLabel=$row.QuotaLabel;DiskFreeBytes=$null;DiskSizeBytes=$null;ObservedSeconds=0;Transition='';NativeRecord=$row}
    })
    [pscustomobject]@{CollectedUtc=[datetime]::UtcNow.ToString('o');Identity=$Identity;Header=$header;Complete=($ended -and -not $invalid -and @($coverage | Where-Object Status -eq UNKNOWN).Count -eq 0);Coverage=$coverage;Results=$results;Note='Read-only provider observations, not proof of backup completeness or the exact blocked file. Prolonged Syncing is not a confirmed failure. Reports contain sensitive account names and paths.';NativeStatus=$Native.Status;NativeExitCode=$Native.ExitCode;NativeStdErr=$Native.StdErr;DurationSeconds=$Native.DurationSeconds}
}
function Get-PcOneDriveSnapshot($Session) {
    $native=Invoke-PcOneDriveCollector $Session;$snapshot=ConvertFrom-PcOneDriveOutput $native $Session.Identity
    $drives=@{}
    foreach($row in $snapshot.Results){
        if($row.LocalPath -notmatch '^([A-Za-z]):\\'){$snapshot.Coverage.Add((New-PcOneDriveCoverage $row.RootId UNKNOWN 'Local fixed/removable drive mapping unavailable; no path was opened.'));$snapshot.Complete=$false;continue}
        $drive=$matches[1].ToUpperInvariant()+':'
        if(-not $drives.ContainsKey($drive)){
            try{$disk=@(Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='$drive' AND (DriveType=3 OR DriveType=2)") -OperationTimeoutSec 3 -ErrorAction Stop);if($disk.Count -ne 1 -or $null -eq $disk[0].FreeSpace -or $null -eq $disk[0].Size){throw 'Drive capacity unavailable.'};$drives[$drive]=$disk[0]}
            catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$drives[$drive]=$null;$snapshot.Complete=$false;$snapshot.Coverage.Add((New-PcOneDriveCoverage $drive UNKNOWN ('Local capacity unavailable: '+$_.Exception.Message)))}
        }
        if($drives[$drive]){$row.DiskFreeBytes=$drives[$drive].FreeSpace;$row.DiskSizeBytes=$drives[$drive].Size}
    }
    $snapshot
}
function Update-PcOneDriveObservations($Snapshot,$Tracker,[double]$Seconds) {
    $present=@{}
    foreach($row in $Snapshot.Results){
        $present[$row.RootId]=$true;$previous=$Tracker[$row.RootId];$good=$row.QueryStatus -eq 'Success' -and $row.State -notlike 'Unknown*' -and $row.State -ne 'Unavailable'
        $row.Transition='';$row.ObservedSeconds=0
        if(-not $good){$Tracker.Remove($row.RootId);continue}
        if($previous){
            if($previous.State -eq $row.State){$row.ObservedSeconds=[math]::Max(0,[math]::Floor($Seconds-$previous.Since))}
            else{$row.Transition=$previous.State+' -> '+$row.State;$previous=$null}
        }
        if(-not $previous){$Tracker[$row.RootId]=[pscustomobject]@{State=$row.State;Since=$Seconds}}
    }
    foreach($id in @($Tracker.Keys)){if(-not $present.ContainsKey($id)){$Tracker.Remove($id)}}
}
function Get-PcOneDriveStateColor([string]$State) {switch($State){InSync{'Green'}Syncing{'Cyan'}Paused{'Yellow'}Error{'Red'}Warning{'Yellow'}Offline{'DarkYellow'}default{'DarkGray'}}}
function Show-PcOneDriveCoverage($Coverage) {
    $state=@{};$items=@(for($i=0;$i -lt $Coverage.Count;$i++){[pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($Coverage[$i].Status+' | '+$Coverage[$i].Source));Detail=(ConvertTo-PcBrowserDisplayText $Coverage[$i].Detail);Record=$Coverage[$i]}})
    while($true){$answer=Show-PcMenu -Title 'OneDrive > Coverage' -Items $items -State $state -Filterable;if($answer.Action -eq 'Back'){return};if($answer.Action -eq 'Select'){Show-PcBrowserEvidence $answer.Item.Record 'Coverage detail'}}
}
function Show-PcOneDriveReport($Report,$Session=$null) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i]
            $label=if($row.RootId){$row.State+' | '+$row.Account+' | '+$row.Library}else{$row.CapturedUtc+' | '+$row.States}
            $detail=if($row.RootId){$row.StatusLabel+' | '+$row.LocalPath+' | '+$row.QueryStatus+' | cloud quota: '+$(if($row.QuotaLabel){$row.QuotaLabel}else{$row.QuotaStatus})}else{'Sample details include root states, context and coverage.'}
            [pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText $label);Detail=(ConvertTo-PcBrowserDisplayText $detail);LabelParts=@([pscustomobject]@{Text=(ConvertTo-PcBrowserDisplayText $label);Color=(Get-PcOneDriveStateColor $row.State)});Record=$row}
        })
        $answer=Show-PcMenu -Title 'OneDrive troubleshooting > Report' -Items $items -State $state -Filterable -Refreshable:([bool]$Session) -HeaderLines @("Complete coverage: $($Report.Complete) | C: coverage | I: context | E: export JSON/CSV",'Provider state does not identify a blocked file. Reports contain sensitive names/paths.') -Commands @{C='Coverage';I='Context';E='Export'} -EmptyMessage 'No sync roots or retained samples returned. This is not a successful sync verdict; open C for coverage.'
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Refresh' -and $Session){$Report=Get-PcOneDriveSnapshot $Session;$script:PcOneDriveLastReport=$Report;continue}
        if($answer.Action -eq 'Select'){
            $row=$answer.Item.Record
            if($row.Data){Show-PcOneDriveReport $row.Data}else{Show-PcBrowserEvidence $row 'Native sync root detail'}
        }
        if($answer.Action -eq 'Command'){
            switch($answer.Command){C{Show-PcOneDriveCoverage @($Report.Coverage)}I{Show-PcBrowserEvidence ($Report | Select-Object * -ExcludeProperty Results,Coverage) 'Collecting user/session and client context';if($Report.Header){Show-PcBrowserEvidence $Report.Header 'Native context / OneDrive processes'}}E{Export-PcSearchResults $Report;Wait-PcMenuReturn}}
        }
    }
}
function Read-PcOneDriveMonitorControl([int]$Milliseconds,[bool]$Keyboard) {
    $watch=[Diagnostics.Stopwatch]::StartNew()
    while($watch.ElapsedMilliseconds -lt $Milliseconds){
        if($Keyboard -and [Console]::KeyAvailable){$key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key
            if($value -in @('Back','B','b','0')){return 'Stop'};if($value -in @('P','p','Select')){return 'Pause'};if($value -in @('R','r')){return 'Refresh'}
        };Start-Sleep -Milliseconds 25
    };'Next'
}
function Write-PcOneDriveMonitorFrame($Snapshot,$History) {
    Clear-PcMenuScreen;$width=100;$height=25
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    foreach($line in @('ONEDRIVE LIVE | '+$Snapshot.Identity.User+' | session '+$Snapshot.Identity.SessionId,$Snapshot.CollectedUtc+' | complete coverage: '+$Snapshot.Complete,"5s target refresh | retained $($History.Results.Count)/60 samples (8 MiB data cap)",'Observed state time is since consecutive samples, not proof of continuous activity.')){Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $line) $width) -ForegroundColor Cyan}
    $rows=@($Snapshot.Results | Sort-Object @{Expression={if($_.Transition){0}else{1}}},Account,Library)
    foreach($row in @($rows | Select-Object -First ([math]::Max(1,$height-8)))){
        $text=$row.State+' | '+$row.ObservedSeconds+'s observed | '+$row.Account+' / '+$row.Library
        if($row.Transition){$text+=' | CHANGED '+$row.Transition}
        Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $text) $width) -ForegroundColor $(if($row.Transition){'Magenta'}else{Get-PcOneDriveStateColor $row.State})
    }
    Write-Host 'P/Enter: pause view, details/export | R: refresh now | Esc/Q/B: stop view | Ctrl+C: quit'
    Write-Host 'Pausing this view never pauses OneDrive. All roots and history are available in details.'
}
function Start-PcOneDriveMonitor($Session) {
    $watch=[Diagnostics.Stopwatch]::StartNew();$tracker=@{};$sizes=[Collections.Generic.List[int]]::new();$bytes=0;$keyboard=Test-PcMenuKeyboard
    $history=[pscustomobject]@{StartedUtc=[datetime]::UtcNow.ToString('o');Identity=$Session.Identity;Complete=$true;Coverage=@();Results=[Collections.Generic.List[object]]::new();TotalCaptured=0;Note='Latest 60 samples / 8 MiB serialized sample data retained. Polling, pauses and failures are observation gaps. Long Syncing alone is not failure. JSON includes full observations; CSV contains sample summaries. No OneDrive pause/resume action is invoked.'}
    $script:PcOneDriveLastReport=$history
    try{
        while($true){
            $tick=$watch.Elapsed.TotalSeconds;$snapshot=Get-PcOneDriveSnapshot $Session;Update-PcOneDriveObservations $snapshot $tracker $watch.Elapsed.TotalSeconds
            $sample=[pscustomobject]@{CapturedUtc=$snapshot.CollectedUtc;Complete=$snapshot.Complete;RootCount=$snapshot.Results.Count;States=(@($snapshot.Results|ForEach-Object {$_.State+': '+$_.Library}) -join '; ');Data=$snapshot}
            $size=[Text.Encoding]::UTF8.GetByteCount((ConvertTo-Json -InputObject $sample -Depth 15 -Compress))
            while($history.Results.Count -gt 0 -and ($history.Results.Count -ge 60 -or $bytes+$size -gt 8MB)){$bytes-=$sizes[0];$sizes.RemoveAt(0);$history.Results.RemoveAt(0)}
            if($size -le 8MB){$history.Results.Add($sample);$sizes.Add($size);$bytes+=$size}else{$snapshot.Complete=$false;$snapshot.Coverage.Add((New-PcOneDriveCoverage 'History retention' UNKNOWN 'Sample exceeds the 8 MiB history budget and was omitted.'))}
            $history.TotalCaptured++;$history.Coverage=@($snapshot.Coverage);$history.Complete=($size -le 8MB -and @($history.Results | Where-Object {-not $_.Complete}).Count -eq 0)
            if(-not $keyboard){$history.Coverage+=New-PcOneDriveCoverage 'Monitor controls' INFO 'No interactive keyboard: captured one sample; use overview refresh for further observations.';break}
            Write-PcOneDriveMonitorFrame $snapshot $history
            $action=Read-PcOneDriveMonitorControl ([int][math]::Max(1,5000-1000*($watch.Elapsed.TotalSeconds-$tick))) $keyboard
            if($action -eq 'Stop'){break}
            if($action -eq 'Pause'){Show-PcOneDriveReport $history;$tracker.Clear()}
        }
    }catch [System.Management.Automation.PipelineStoppedException]{$history.Complete=$false;$history.Coverage+=New-PcOneDriveCoverage Monitor UNKNOWN 'Interrupted. Retained observations remain in this session until toolkit exit.';throw}
    catch [OperationCanceledException]{$history.Complete=$false;$history.Coverage+=New-PcOneDriveCoverage Monitor UNKNOWN 'View cancelled; no OneDrive action was taken.';throw}
    finally{$watch.Stop()}
    Show-PcOneDriveReport $history
}
function Start-PcOneDriveTroubleshooting {
    $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.1';Commands=@('Get-CimInstance','Get-FileHash','Invoke-WebRequest','Set-Acl');Admin=$false})
    if(-not $availability.Available){throw $availability.Reason}
    $session=$null;$state=@{}
    try{
        while($true){
            $choice=Read-PcCategoryMenu 'Windows > OneDrive troubleshooting' @(New-PcMenuItem '1' 'Sync overview and local diagnostics';New-PcMenuItem '2' 'Live monitoring (5s target)';New-PcMenuItem '3' 'Investigate a suspected file with File lock finder';New-PcMenuItem '4' 'Last collected report') $state 'Run as the affected user. Read-only; no reset, unlink, restart or OneDrive pause/resume.'
            if($choice -eq 'B'){return}
            try{
                if($choice -eq '3'){Write-Host 'The provider API does not identify the blocked file. Choose a specific suspected file in the existing lock finder. It requires Administrator; a separate admin identity cannot query your OneDrive state.';Start-PcFileLockFinder;continue}
                if($choice -eq '4'){if($script:PcOneDriveLastReport){Show-PcOneDriveReport $script:PcOneDriveLastReport}else{Write-Host 'No report collected in this toolkit session.';Wait-PcMenuReturn};continue}
                if(-not $session){$session=New-PcOneDriveSession}
                if($choice -eq '1'){$report=Get-PcOneDriveSnapshot $session;$script:PcOneDriveLastReport=$report;Show-PcOneDriveReport $report $session}
                if($choice -eq '2'){Start-PcOneDriveMonitor $session}
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
            catch{Write-Warning (ConvertTo-PcBrowserDisplayText $_.Exception.Message);Wait-PcMenuReturn}
        }
    }finally{if($session){Remove-PcOneDriveSession $session}}
}
# END ONEDRIVE TROUBLESHOOTING

# BEGIN ETW LIVE EXPLORER
# Read-only local Etw diagnostics. Native helper is compiled in CI, never here.
function Get-PcEtwPackage {
    [pscustomobject]@{Version='0.1.1';Uri='https://tools.d0xd.com/win/etw/dist/EtwExplorer.exe';Sha256='BUILD_IN_CI' # ETW_COLLECTOR_PIN
    }
}
function Get-PcEtwIdentity {
    if([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT){throw 'ETW Live Explorer requires Windows.'}
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    try{[pscustomobject]@{Sid=$identity.User.Value;User=$identity.Name;SessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId;Machine=[Environment]::MachineName}}finally{$identity.Dispose()}
}
function New-PcEtwSession {
    $identity=Get-PcEtwIdentity;$package=Get-PcEtwPackage
    if($package.Sha256 -notmatch '^[A-Fa-f0-9]{64}$'){throw 'CI-built collector pin is unavailable. Use the published /win launcher; no unverified helper was executed.'}
    $architecture=if($env:PROCESSOR_ARCHITEW6432){$env:PROCESSOR_ARCHITEW6432}else{$env:PROCESSOR_ARCHITECTURE}
    if($architecture -ne 'AMD64'){throw 'The native Etw collector currently supports x64 Windows only.'}
    $directory=Join-Path ([IO.Path]::GetTempPath()) ('toolkit-etw-'+[guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($directory)
    try{
        # Private invocation directory; executable remains pinned open against writes/deletion while it runs.
        $acl=[Security.AccessControl.DirectorySecurity]::new();$acl.SetAccessRuleProtection($true,$false)
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new($identity.Sid))
        foreach($sid in @($identity.Sid,'S-1-5-18','S-1-5-32-544')){$rule=[Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow');$acl.AddAccessRule($rule)}
        Set-Acl -LiteralPath $directory -AclObject $acl -ErrorAction Stop
        $path=Join-Path $directory 'EtwExplorer.exe'
        Write-Host 'Downloading the CI-built Etw collector; SHA-256 verification is required before execution.'
        Invoke-WebRequest -UseBasicParsing -Uri ($package.Uri+'?sha256='+$package.Sha256) -OutFile $path -TimeoutSec 30 -ErrorAction Stop
        if((Get-Item -LiteralPath $path).Length -gt 4MB -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $package.Sha256){throw 'Etw collector checksum/size mismatch; nothing executed.'}
        [pscustomobject]@{Directory=$directory;Path=$path;Sha256=$package.Sha256;Identity=$identity;Version=$package.Version}
    }catch{Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue;throw}
}
function Remove-PcEtwSession($Session) {
    if($Session -and [IO.Path]::GetFileName($Session.Directory) -match '^toolkit-etw-[a-f0-9]{32}$'){
        $parent=[IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($Session.Directory)).TrimEnd('\','/')
        if($parent -eq [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')){Remove-Item -LiteralPath $Session.Directory -Recurse -Force -ErrorAction SilentlyContinue}
    }
}
function New-PcEtwReport([string]$Mode) {
    [pscustomobject]@{Mode=$Mode;CollectedUtc=[datetime]::UtcNow.ToString('o');Complete=$false;Header=$null;Started=$null;Summary=$null;Results=[Collections.Generic.List[object]]::new();Coverage=[Collections.Generic.List[object]]::new();NativeStatus='Pending';NativeExitCode=$null;NativeProcessId=$null;CaptureState='Starting';ElapsedSeconds=0;TotalOutputBytes=0L;HistoryPruned=0;BytesRetained=0;RetentionSizes=[Collections.Generic.List[int]]::new();Note='Local metadata only. Missing events do not prove absence of activity or telemetry tampering. Kernel sources are system-wide before target filtering. Paths and fields are sensitive. Unknown payload values are withheld; schema names/types are retained. RequestedBytes is an I/O request size, not completed bytes.'}
}
function Add-PcEtwCoverage($Report,[string]$Source,[string]$Status,[string]$Detail) {
    $duplicate=@($Report.Coverage | Where-Object {$_.Source -ceq $Source -and $_.Status -ceq $Status -and $_.Detail -ceq $Detail}).Count -gt 0
    if(-not $duplicate){if($Report.Coverage.Count -ge 128){$Report.Coverage.RemoveAt(0)};$Report.Coverage.Add([pscustomobject]@{Source=$Source;Status=$Status;Detail=$Detail})}
    if($Status -in @('UNKNOWN','LIMIT')){$Report.Complete=$false}
}
function Get-PcEtwTarget([int]$ProcessId) {
    if($ProcessId -le 0){throw 'Choose a positive process ID.'}
    $process=[Diagnostics.Process]::GetProcessById($ProcessId)
    try{if($process.HasExited){throw 'Selected process exited.'};[pscustomobject]@{ProcessId=$process.Id;Name=$process.ProcessName;CreationFileTime=$process.StartTime.ToUniversalTime().ToFileTimeUtc().ToString();CreationUtc=$process.StartTime.ToUniversalTime().ToString('o')}}finally{$process.Dispose()}
}
function Select-PcEtwTarget {
    $state=@{}
    while($true){
        $items=@(foreach($process in @(Get-Process | Sort-Object ProcessName,Id | Select-Object -First 512)){
            $reason='';$target=$null
            try{$target=Get-PcEtwTarget $process.Id}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$reason='Process identity/creation time inaccessible or process exited.'}
            [pscustomobject]@{Id=[string]$process.Id;Label=(ConvertTo-PcBrowserDisplayText ($process.ProcessName+' | PID '+$process.Id));Detail=$(if($target){$target.CreationUtc}else{$reason});DisabledReason=$reason;Record=$target}
        })
        $answer=Show-PcMenu -Title 'ETW > Select target process' -Items $items -State $state -Filterable -Refreshable -HeaderLines @('Up to 512 processes; I: enter a PID directly. Identity is revalidated by the helper.') -Commands @{I='PID'}
        if($answer.Action -eq 'Back'){return $null}
        if($answer.Action -eq 'Select'){return $answer.Item.Record}
        if($answer.Action -eq 'Command'){$value=Read-PcInput 'Target PID';$idValue=0;if(-not [int]::TryParse($value,[ref]$idValue)){throw 'Invalid PID.'};return Get-PcEtwTarget $idValue}
    }
}
function ConvertTo-PcEtwArguments([string]$Mode,$Target,[int]$Seconds=15,[string]$Directory='',[guid]$Provider=[guid]::Empty) {
    switch($Mode){Providers{return '--providers'}Sessions{return '--sessions'}Schema{if($Provider -eq [guid]::Empty){throw 'Choose a provider GUID.'};return '--schema '+$Provider.ToString('B')} }
    if($Mode -notin @('process','file') -or -not $Target -or $Target.ProcessId -le 0 -or $Target.CreationFileTime -notmatch '^[1-9][0-9]{0,19}$' -or $Seconds -lt 1 -or $Seconds -gt 600){throw 'Invalid bounded capture selection.'}
    $filter='-'
    if($Directory){
        if($Mode -ne 'file' -or $Directory -notmatch '^[A-Za-z]:\\' -or $Directory -match '[\x00-\x1f"<>|?*]' -or $Directory.Length -gt 2048){throw 'Directory filter must be an absolute local drive path; wildcards are not supported.'}
        $Directory=[IO.Path]::GetFullPath($Directory)
        $filter=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($Directory))
    }
    '--capture '+$Mode+' '+$Target.ProcessId+' '+$Target.CreationFileTime+' '+$Seconds+' '+$filter
}
function Add-PcEtwNativeRecord($Report,[string]$Line,$Target=$null) {
    if($Line.Length -gt 65536){throw 'ETW native record exceeds 64 Ki characters.'}
    $row=ConvertFrom-Json -InputObject $Line -ErrorAction Stop
    if($Report.Summary){throw 'Native data follows terminal record.'}
    if(-not $Report.Header){if($row.Type -ne 'Header' -or $row.Schema -ne 1 -or $row.Version -ne '0.1.1' -or $row.Mode -ne $Report.Mode){throw 'ETW helper schema/version/mode mismatch.'};$Report.Header=$row;return}
    if($row.Type -eq 'Coverage'){Add-PcEtwCoverage $Report ([string]$row.Source) UNKNOWN ('Native Win32 code '+$row.Code);return}
    if($row.Type -eq 'Started'){
        if($Report.Mode -ne 'Capture' -or $Report.Started -or $row.SessionName -notmatch '^d0xd-etw-\{[0-9a-fA-F-]{36}\}$' -or -not $Target -or $row.TargetPid -ne $Target.ProcessId -or $row.CreationFileTime -cne $Target.CreationFileTime){throw 'Capture ownership/target handshake mismatch.'}
        $Report.Started=$row;$Report.CaptureState='Capturing';return
    }
    if($row.Type -eq 'Stats'){if($Report.Mode -ne 'Capture'){throw 'Unexpected stats.'};$Report | Add-Member NoteProperty LiveStats $row -Force;return}
    if($row.Type -eq 'End'){
        if($Report.Mode -eq 'Capture'){
            if(-not $Report.Started -or $row.SessionName -cne $Report.Started.SessionName -or $row.SessionStopped -isnot [bool]){throw 'Capture final ownership record mismatch.'}
            foreach($field in @('EventsLost','BuffersLost','QueueLost','PausedDiscarded','UnresolvedPaths','MetadataUnavailable','AttributionUnavailable','UnmatchedEnds','PendingOperations','CorrelationEvictions')){
                if($null -eq $row.$field -or $row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0){throw ('Invalid capture counter: '+$field)}
                if([decimal]$row.$field -gt 0){Add-PcEtwCoverage $Report $field UNKNOWN ([string]$row.$field+'; metadata/correlation coverage is incomplete.')}
            }
            if(-not $row.SessionStopped){Add-PcEtwCoverage $Report 'Owned session cleanup' UNKNOWN ('Stop not confirmed; inspect '+$row.SessionName+'. No other session will be stopped automatically.')}
            if($row.StopReason -notin @('UserStopped','DurationElapsed','TargetExited','GuardianExited','TraceEnded')){throw 'Invalid native stop reason.'}
            foreach($field in @('EventsSeen','EmittedEvents','RateLimitedEvents')){if($null -eq $row.$field -or $row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0){throw ('Invalid capture counter: '+$field)}}
            if($row.RateLimitedEvents -gt 0){Add-PcEtwCoverage $Report 'Rate-limited events' LIMIT ([string]$row.RateLimitedEvents+' events omitted by the 200-events/second UI emission limit; capture continued.')}
            $Report.CaptureState=if($row.SessionStopped){'Ended'}else{'CleanupUnconfirmed'}
            if($row.ProcessTraceCode -notin @(0,1223,6,7007)){Add-PcEtwCoverage $Report ProcessTrace UNKNOWN ('Native code '+$row.ProcessTraceCode)}
        }elseif($row.Truncated){Add-PcEtwCoverage $Report Inventory LIMIT 'Native inventory limit reached.'}
        $Report.Summary=$row;return
    }
    $allowed=@{Providers=@('Provider');Schema=@('SchemaEvent','Keyword','Level','Metadata');Sessions=@('Session');Capture=@('Event')}
    if($row.Type -notin $allowed[$Report.Mode]){throw 'Unexpected ETW record type.'}
    if($row.Type -eq 'Event'){
        if(-not $Report.Started -or $row.Pid -ne $Target.ProcessId -or $row.CreationFileTime -cne $Target.CreationFileTime -or $row.TimeFileTime -notmatch '^[0-9]{1,20}$' -or [decimal]$row.TimeFileTime -lt [decimal]$Target.CreationFileTime){throw 'Event PID/creation-time attribution mismatch.'}
        foreach($field in @('Duration100ns','RequestedBytes')){if($null -ne $row.$field -and ($row.$field -is [string] -or $row.$field -is [bool] -or [decimal]$row.$field -lt 0)){throw ('Invalid event value: '+$field)}}
        if($row.Truncated){Add-PcEtwCoverage $Report 'Event decoding' UNKNOWN 'A native field/metadata limit was reached.'}
    }
    if($row.Type -eq 'Provider'){$guidValue=[guid]$row.Guid;if($guidValue -eq [guid]::Empty){throw 'Invalid provider GUID.'}}
    if($row.Type -eq 'Session'){Add-PcEtwCoverage $Report 'Session visibility' UNKNOWN 'Only queryable sessions and their kernel EnableFlags are visible. User-provider lists/protected session details are unavailable; nothing was attached or changed.'}
    if($row.Type -eq 'SchemaEvent' -and $row.MetadataStatus -ne 'Available'){Add-PcEtwCoverage $Report 'Schema metadata' UNKNOWN ('Event '+$row.Id+' metadata unavailable: '+$row.MetadataCode)}
    if($row.Type -eq 'SchemaEvent' -and $row.FieldsTruncated){Add-PcEtwCoverage $Report 'Payload schema' UNKNOWN 'Only the first 64 top-level property descriptors are retained.'}
    if($Report.Mode -eq 'Schema'){$fieldsJson=if($row.Fields){ConvertTo-Json -InputObject @($row.Fields) -Depth 6 -Compress}else{'[]'};$row=[pscustomobject]@{Type=$row.Type;Id=$row.Id;Version=$row.Version;Opcode=$row.Opcode;Level=$row.Level;Keyword=$row.Keyword;Name=$row.Name;Value=$row.Value;Description=$row.Description;Status=$row.Status;MetadataStatus=$row.MetadataStatus;MetadataCode=$row.MetadataCode;Code=$row.Code;Fields=$row.Fields;FieldsJson=$fieldsJson;FieldsTruncated=$row.FieldsTruncated;NativeRecord=$row}}
    $cost=[Text.Encoding]::UTF8.GetByteCount($Line)
    $maximum=if($Report.Mode -eq 'Capture'){1000}else{4096}
    while($Report.Results.Count -gt 0 -and ($Report.Results.Count -ge $maximum -or $Report.BytesRetained+$cost -gt 8MB)){
        $Report.BytesRetained-=$Report.RetentionSizes[0];$Report.RetentionSizes.RemoveAt(0);$Report.Results.RemoveAt(0);$Report.HistoryPruned++
    }
    $Report.Results.Add($row);$Report.RetentionSizes.Add($cost);$Report.BytesRetained+=$cost
}
function Get-PcEtwCaptureStateText($Report) {
    if($Report.Mode -ne 'Capture'){return 'Local ETW observations'}
    if($Report.Summary){
        if(-not $Report.Summary.SessionStopped){return 'CAPTURE ENDED | cleanup unconfirmed'}
        $reason=switch($Report.Summary.StopReason){DurationElapsed{'duration limit reached'}UserStopped{'stopped by user'}TargetExited{'target process exited'}GuardianExited{'guardian exited'}default{'trace source ended'}}
        return ('CAPTURE ENDED | '+$reason+' | retained rows are a static report')
    }
    if($Report.CaptureState -eq 'Paused'){return 'CAPTURE PAUSED | history browser; wall-clock capture limit still applies'}
    if($Report.CaptureState -eq 'Stopping'){return 'CAPTURE STOPPING | waiting for owned-session cleanup'}
    if($Report.CaptureState -eq 'Failed'){return 'CAPTURE ENDED | failed to start or cleanup unconfirmed'}
    if($Report.Started){return ('CAPTURING | '+$Report.Started.Preset+' | PID '+$Report.Started.TargetPid+' | '+[math]::Floor($Report.ElapsedSeconds)+' / '+$Report.Started.DurationSeconds+'s')}
    'CAPTURE STARTING'
}
function Write-PcEtwLiveFrame($Report,[bool]$Paused) {
    Clear-PcMenuScreen;$width=100;$height=25
    try{$width=[math]::Max(20,$Host.UI.RawUI.WindowSize.Width-1);$height=[math]::Max(12,$Host.UI.RawUI.WindowSize.Height)}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{}
    $stats=$Report.LiveStats
    Write-Host (Format-PcMenuText (Get-PcEtwCaptureStateText $Report) $width) -ForegroundColor Cyan
    Write-Host (Format-PcMenuText ("Latest $($Report.Results.Count)/1000 | pruned $($Report.HistoryPruned) | rate-limited $($stats.RateLimitedEvents) | ETW lost $($stats.EventsLost) | queue lost $($stats.QueueLost) | unresolved paths $($stats.UnresolvedPaths)") $width) -ForegroundColor Yellow
    Write-Host (Format-PcMenuText 'UTC time | PID/process | provider | event/operation | relevant fields' $width)
    foreach($row in @($Report.Results | Select-Object -Last ([math]::Max(1,$height-7)))){
        $providerName=switch($row.Provider.ToLowerInvariant()){'{90cbdc39-4a3e-11d1-84f4-0000f80464e3}'{'FileIo'}'{3d6fa8d0-fe05-11d0-9dda-00c04fd7ba7c}'{'Process'}default{$row.Provider}}
        $clockText=if($row.Timestamp.Length -gt 11){$row.Timestamp.Substring(11)}else{$row.Timestamp}
        $text=$clockText+' | '+(Format-PcMenuText (ConvertTo-PcBrowserDisplayText ($row.Pid.ToString()+' '+$row.Process)) 18)+' | '+$providerName+' | '+$row.EventId+'/'+$row.Operation+' | '+$row.Path
        if($null -ne $row.RequestedBytes){$text+=' | request '+$row.RequestedBytes+'B'};if($null -ne $row.Duration100ns){$text+=' | '+([decimal]$row.Duration100ns/10000)+'ms'};if($row.NativeStatus){$text+=' | '+$row.NativeStatus}
        Write-Host (Format-PcMenuText (ConvertTo-PcBrowserDisplayText $text) $width)
    }
    Write-Host 'P/Enter: pause & browse/filter/details/export | R: resume | Esc/Q/B: stop capture | Ctrl+C: quit'
    Write-Host 'Only proven target events are retained. Missing events are not evidence of no activity.'
}
function Invoke-PcEtwHelper {
    param($Session,[string]$Arguments,[ValidateSet('Providers','Schema','Sessions','Capture')][string]$Mode,$Target=$null,[int]$Seconds=15,[switch]$Interactive)
    $report=New-PcEtwReport $Mode;$report | Add-Member NoteProperty CollectorIdentity $Session.Identity;$script:PcEtwLastReport=$report;$process=$null;$pin=$null;$started=$false;$malformed=$false;$endOut=$false;$endErr=$false;$pending='';$stderr=[Text.StringBuilder]::new();$clock=[Diagnostics.Stopwatch]::StartNew();$lastFrame=0.0;$paused=$false;$stopping=$false;$status='Failed'
    try{
        if($Arguments -notmatch '^(--providers|--sessions|--schema \{[0-9a-fA-F-]{36}\}|--capture (process|file) [0-9]+ [0-9]+ [0-9]+ ([A-Za-z0-9+/=]+|-))$'){throw 'Non-allowlisted helper arguments.'}
        if($Mode -eq 'Schema'){$report | Add-Member NoteProperty ProviderGuid ([guid]$Arguments.Substring(9))}
        $pin=[IO.File]::Open($Session.Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        $sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($pin)).Replace('-','')}finally{$sha.Dispose()}
        if($Session.Sha256 -notmatch '^[A-Fa-f0-9]{64}$' -or $actual -ne $Session.Sha256){throw 'ETW helper hash mismatch; nothing executed.'}
        $info=[Diagnostics.ProcessStartInfo]::new();$info.FileName=$Session.Path;$info.Arguments=$Arguments;$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.RedirectStandardInput=$true;$info.StandardOutputEncoding=[Text.UTF8Encoding]::new($false,$true);$info.StandardErrorEncoding=[Text.UTF8Encoding]::new($false,$true)
        $process=[Diagnostics.Process]::new();$process.StartInfo=$info;$started=$process.Start();if(-not $started){throw 'ETW helper did not start.'};$report.NativeProcessId=$process.Id
        $buffer=New-Object byte[] 65536;$utf8=[Text.UTF8Encoding]::new($false,$true);$decoder=$utf8.GetDecoder();$characters=New-Object char[] ($utf8.GetMaxCharCount($buffer.Length));$stream=$process.StandardOutput.BaseStream;$errorBuffer=New-Object char[] 4096;$read=$stream.ReadAsync($buffer,0,$buffer.Length);$readError=$process.StandardError.ReadAsync($errorBuffer,0,$errorBuffer.Length)
        $budget=if($Mode -eq 'Capture'){$Seconds+15}else{20};$keyboard=$Interactive -and (Test-PcMenuKeyboard)
        while(-not ($endOut -and $endErr -and $process.HasExited)){
            $progress=$false;$report.ElapsedSeconds=$clock.Elapsed.TotalSeconds
            if(-not $endOut -and $read.IsCompleted){$n=$read.GetAwaiter().GetResult();$progress=$true;if(-not $n){$null=$decoder.GetChars($buffer,0,0,$characters,0,$true);$endOut=$true}else{
                $report.TotalOutputBytes+=$n;if($Mode -ne 'Capture' -and $report.TotalOutputBytes -gt 16MB){throw 'ETW inventory output exceeds 16 MiB.'}
                $decoded=$decoder.GetChars($buffer,0,$n,$characters,0,$false);$pending+=([string]::new($characters,0,$decoded));$parts=$pending -split "`n";$pending=$parts[-1]
                for($i=0;$i -lt $parts.Count-1;$i++){if(-not [string]::IsNullOrWhiteSpace($parts[$i])){try{Add-PcEtwNativeRecord $report $parts[$i] $Target}catch [System.Management.Automation.PipelineStoppedException]{throw}catch{$malformed=$true;throw}}}
                if($pending.Length -gt 65536){throw 'ETW pending record exceeds bound.'};$read=$stream.ReadAsync($buffer,0,$buffer.Length)
            }}
            if(-not $endErr -and $readError.IsCompleted){$n=$readError.GetAwaiter().GetResult();$progress=$true;if(-not $n){$endErr=$true}else{if($stderr.Length+$n -gt 8192){throw 'ETW stderr exceeded bound.'};$null=$stderr.Append($errorBuffer,0,$n);$readError=$process.StandardError.ReadAsync($errorBuffer,0,$errorBuffer.Length)}}
            if($keyboard -and [Console]::KeyAvailable){
                $key=Read-PcMenuKey;if(Test-PcMenuQuitKey $key){throw [OperationCanceledException]::new('Windows Toolkit quit requested.')};$value=ConvertFrom-PcMenuKey $key
                if($value -in @('Back','B','b','0')){if(-not $stopping){$process.StandardInput.Write('S');$process.StandardInput.Flush();$stopping=$true;$report.CaptureState='Stopping'}}
                if($value -in @('P','p','Select') -and -not $stopping){$process.StandardInput.Write('P');$process.StandardInput.Flush();$paused=$true;$report.CaptureState='Paused';Show-PcEtwReport $report;if(-not $process.HasExited){$process.StandardInput.Write('R');$process.StandardInput.Flush()};$paused=$false;if(-not $report.Summary){$report.CaptureState='Capturing'}}
                if($value -in @('R','r') -and -not $stopping){$process.StandardInput.Write('R');$process.StandardInput.Flush();$paused=$false;if(-not $report.Summary){$report.CaptureState='Capturing'}}
            }
            if($Interactive -and $report.Started -and -not $report.Summary -and $clock.Elapsed.TotalSeconds-$lastFrame -ge 1){Write-PcEtwLiveFrame $report $paused;$lastFrame=$clock.Elapsed.TotalSeconds}
            if($clock.Elapsed.TotalSeconds -gt $budget -and -not $progress){throw 'Native time budget exceeded; the independent guardian must stop its owned session. Cleanup remains unconfirmed until a terminal record.'}
            if(-not $progress){Start-Sleep -Milliseconds 10}
        }
        if(-not [string]::IsNullOrWhiteSpace($pending)){Add-PcEtwNativeRecord $report $pending $Target}
        $report.NativeExitCode=$process.ExitCode;$status=if($process.ExitCode -eq 0){'Success'}else{'Failed'}
    }catch [System.Management.Automation.PipelineStoppedException]{Add-PcEtwCoverage $report Capture UNKNOWN 'Interrupted; owned-session watchdog remains responsible for cleanup.';throw}
    catch [OperationCanceledException]{Add-PcEtwCoverage $report Capture UNKNOWN 'Cancelled; owned-session watchdog remains responsible for cleanup.';throw}
    catch{Add-PcEtwCoverage $report 'Native helper' UNKNOWN $_.Exception.Message}
    finally{
        if($process){if($started){try{if(-not $process.HasExited){$process.StandardInput.Write('S');$process.StandardInput.Flush();if(-not $process.WaitForExit(2000)){$process.Kill();$null=$process.WaitForExit(2000)}}}catch{Add-PcEtwCoverage $report 'Helper cleanup' UNKNOWN 'Owned consumer exit could not be confirmed; inspect the exact session name.'}};$process.Dispose()}
        if($pin){$pin.Dispose()};$clock.Stop()
        $report.NativeStatus=$status
        if($Mode -eq 'Capture' -and -not $report.Summary){$report.CaptureState='Failed'}
        if(-not $report.Summary){Add-PcEtwCoverage $report 'Native completion' UNKNOWN 'No terminal record. Partial data retained; do not assume session cleanup or complete coverage.'}
        if($stderr.Length){Add-PcEtwCoverage $report 'Native stderr' UNKNOWN $stderr.ToString()}
        if($report.HistoryPruned){Add-PcEtwCoverage $report History LIMIT ([string]$report.HistoryPruned+' earlier rows discarded by history bounds.')}
        $report.Complete=($status -eq 'Success' -and -not $malformed -and $null -ne $report.Summary -and @($report.Coverage | Where-Object Status -in @('UNKNOWN','LIMIT')).Count -eq 0)
    }
    $report
}
function Show-PcEtwCoverage($Coverage) {
    $state=@{};$items=@(for($i=0;$i -lt $Coverage.Count;$i++){[pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText ($Coverage[$i].Status+' | '+$Coverage[$i].Source));Detail=(ConvertTo-PcBrowserDisplayText $Coverage[$i].Detail);Record=$Coverage[$i]}})
    while($true){$answer=Show-PcMenu -Title 'ETW > Coverage' -Items $items -State $state -Filterable;if($answer.Action -eq 'Back'){return};if($answer.Action -eq 'Select'){Show-PcBrowserEvidence $answer.Item.Record 'Coverage detail'}}
}
function Show-PcEtwReport($Report) {
    $state=@{}
    while($true){
        $items=@(for($i=0;$i -lt $Report.Results.Count;$i++){
            $row=$Report.Results[$i]
            $label=switch($row.Type){Provider{$row.Name+' | '+$row.Guid}Session{$row.Name+' | mode '+$row.Mode}Event{$row.Timestamp+' | '+$row.Process+'/'+$row.Pid+' | '+$row.Operation}SchemaEvent{'Event '+$row.Id+' v'+$row.Version+' | '+$row.Name}default{$row.Type+' | '+$row.Name+' '+$row.Status}}
            $detail=if($row.Type -eq 'Event'){$row.Provider+' | event '+$row.EventId+' | '+$row.Path+' | '+$row.Correlation}else{(ConvertTo-Json -InputObject $row -Compress -Depth 5)}
            [pscustomobject]@{Id=[string]$i;Label=(ConvertTo-PcBrowserDisplayText $label);Detail=(ConvertTo-PcBrowserDisplayText $detail);Record=$row}
        })
        $answer=Show-PcMenu -Title ('ETW Live Explorer > '+$(if($Report.Mode -eq 'Capture' -and $Report.Summary){'Capture ended'}elseif($Report.Mode -eq 'Capture' -and $Report.CaptureState -eq 'Paused'){'Paused capture'}else{$Report.Mode})) -Items $items -State $state -Filterable -HeaderLines @($(if($Report.Mode -eq 'Schema'){'Provider: '+$Report.ProviderGuid}else{Get-PcEtwCaptureStateText $Report}),"Retained $($Report.Results.Count) | complete coverage: $($Report.Complete) | C: coverage | I: context | E: export",'Unknown fields/correlations remain unknown. No absence-of-activity conclusion.') -Commands @{C='Coverage';I='Context';E='Export'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Select'){
            if($answer.Item.Record.Type -eq 'Provider'){
                Show-PcBrowserEvidence $answer.Item.Record 'Provider registration metadata'
                # Schema query is offered by the separate provider explorer to keep this report view read-only.
            }else{Show-PcBrowserEvidence $answer.Item.Record 'ETW record detail'}
        }
        if($answer.Action -eq 'Command'){switch($answer.Command){C{Show-PcEtwCoverage @($Report.Coverage)}I{Show-PcBrowserEvidence ($Report | Select-Object * -ExcludeProperty Results,Coverage,RetentionSizes) 'ETW collection context'}E{Export-PcSearchResults $Report;Wait-PcMenuReturn}}}
    }
}
function Start-PcEtwProviderExplorer($Session) {
    $report=Invoke-PcEtwHelper $Session '--providers' Providers;$state=@{}
    while($true){
        $items=@(foreach($row in $report.Results){[pscustomobject]@{Id=$row.Guid;Label=(ConvertTo-PcBrowserDisplayText $row.Name);Detail=$row.Guid;Record=$row}})
        $answer=Show-PcMenu -Title 'ETW > Provider inventory' -Items $items -State $state -Filterable -Refreshable -HeaderLines @('Select a provider for TDH schema/event/keyword/level metadata. Names/GUIDs searchable.','E: export inventory | C: inventory coverage') -Commands @{E='Export';C='Coverage'}
        if($answer.Action -eq 'Back'){return}
        if($answer.Action -eq 'Refresh'){$report=Invoke-PcEtwHelper $Session '--providers' Providers}
        if($answer.Action -eq 'Select'){$arguments=ConvertTo-PcEtwArguments Schema -Provider ([guid]$answer.Item.Record.Guid);$schema=Invoke-PcEtwHelper $Session $arguments Schema;Show-PcEtwReport $schema}
        if($answer.Action -eq 'Command'){if($answer.Command -eq 'E'){Export-PcSearchResults $report;Wait-PcMenuReturn}else{Show-PcEtwCoverage @($report.Coverage)}}
    }
}
function Start-PcEtwLiveExplorer {
    $session=$null;$state=@{}
    try{
        while($true){
            $choice=Read-PcCategoryMenu 'Windows > ETW Live Explorer' @(New-PcMenuItem '1' 'Provider explorer';New-PcMenuItem '2' 'Live process lifecycle (bounded proof of concept)';New-PcMenuItem '3' 'Live file I/O (bounded proof of concept)';New-PcMenuItem '4' 'Active sessions (read-only)';New-PcMenuItem '5' 'Last collected report') $state 'Process/file presets only in v1. Registry/DNS deferred until the core consumer is validated.'
            if($choice -eq 'B'){return}
            try{
                if($choice -eq '5'){if($script:PcEtwLastReport){Show-PcEtwReport $script:PcEtwLastReport};continue}
                if(-not $session){$session=New-PcEtwSession}
                if($choice -eq '1'){Start-PcEtwProviderExplorer $session;continue}
                if($choice -eq '4'){$report=Invoke-PcEtwHelper $session '--sessions' Sessions;Show-PcEtwReport $report;continue}
                $availability=Get-NetworkAvailability ([pscustomobject]@{MinPS='5.1';Commands=@();Admin=$true});if(-not $availability.Available){throw $availability.Reason}
                $mode=if($choice -eq '2'){'process'}else{'file'};$target=Select-PcEtwTarget;if(-not $target){continue}
                $duration=15;$answer=Read-PcInput 'Capture seconds [15, maximum 600 (10 minutes)]';if($answer -and (-not [int]::TryParse($answer,[ref]$duration) -or $duration -lt 1 -or $duration -gt 600)){throw 'Choose 1-600 seconds (maximum 10 minutes).'}
                $directory='';if($mode -eq 'file'){$directory=Read-PcInput 'Optional absolute directory filter [blank: all target paths; unresolved paths omitted when filtering]'}
                $arguments=ConvertTo-PcEtwArguments $mode $target $duration $directory
                Write-Host (ConvertTo-PcBrowserDisplayText ("Target $($target.Name) PID $($target.ProcessId) created $($target.CreationUtc) | $mode | $duration seconds | directory $directory"))
                Write-Host 'Kernel tracing receives system-wide metadata before filtering. Only proven target events are retained. File paths and metadata are sensitive; no file contents or command lines are collected.' -ForegroundColor Yellow
                if((Read-PcInput 'Start a dedicated temporary tracing session? [y/N]') -notmatch '^(?i:y|yes)$'){continue}
                $report=Invoke-PcEtwHelper $session $arguments Capture $target $duration -Interactive;Show-PcEtwReport $report
            }catch [System.Management.Automation.PipelineStoppedException]{throw}catch [OperationCanceledException]{if($_.Exception.Message -ne 'Back to menu.'){throw}}
            catch{Write-Warning (ConvertTo-PcBrowserDisplayText $_.Exception.Message);Wait-PcMenuReturn}
        }
    }finally{if($session){Remove-PcEtwSession $session}}
}
# END ETW LIVE EXPLORER

function Start-WindowsMenu {
    param([switch]$AllowCallerReturn)
    $state=@{}
    while ($true) {
        $systemSummary=Format-PcSystemSummary (Get-PcSystemSummary)
        $menu=@(
            New-PcMenuItem '1' 'Computer and user details' 'Check' 'Full untruncated identity, groups, hardware, network and Windows information'
            New-PcMenuItem '2' 'Network' 'Menu' 'Connectivity, DNS, AD, routing and firewall'
            New-PcMenuItem '3' 'Power and device health'
            New-PcMenuItem '4' 'Storage'
            New-PcMenuItem '5' 'Printing'
            New-PcMenuItem '6' 'Group Policy'
            New-PcMenuItem '7' 'Event Logs'
            New-PcMenuItem '8' 'Registry tweaks'
            New-PcMenuItem '9' 'Health dashboard' 'Menu'
            New-PcMenuItem '10' 'Startup apps and scheduled tasks'
            New-PcMenuItem '11' 'Services'
            New-PcMenuItem '12' 'Windows repair centre'
            New-PcMenuItem '13' 'Microsoft Sysinternals Live' 'Menu' 'Microsoft-hosted network-share shortcuts; no local download'
            New-PcMenuItem '14' 'Windows Security' 'Menu' 'Defender, platform protections, encryption, audit, firewall and events'
            New-PcMenuItem '15' 'Windows Update' 'Menu' 'Services, policy, history, installed fixes, reboot state and read-only search'
            New-PcMenuItem '16' 'Certificates and TLS' 'Menu' 'Certificate health, remote TLS, chain trust, HTTP.sys bindings and events'
            New-PcMenuItem '17' 'File and content search' 'Menu' 'PowerShell or ripgrep; read-only search'
            New-PcMenuItem '18' 'File lock finder' 'Menu' 'Read-only Handle inspection; Administrator'
            New-PcMenuItem '19' 'Recent changes timeline' 'Menu' 'Retained installer, update, service and device events'
            New-PcMenuItem '20' 'Hyper-V troubleshooting' 'Menu' 'VM failure events, disk/checkpoint chains and confirmed saved-state removal'
            New-PcMenuItem '21' 'OneDrive troubleshooting' 'Check' 'Current-user sync status, local diagnostics and monitoring'
            New-PcMenuItem '22' 'ETW Live Explorer' 'Menu' 'Provider metadata, isolated process/file captures and read-only sessions'
            New-PcMenuItem '99' 'Toolkit cleanup' 'Change' 'Preview and remove recognized toolkit temporary data or caches'
        )
        $answer=Read-PcCategoryMenu 'Windows' $menu $state $systemSummary -Root:(-not $AllowCallerReturn)
        if ($null -eq $answer -or $answer.Trim() -in @('0','B')) { return }
        switch ($answer.Trim()) {
            '1' { Show-PcSystemDetails (Get-PcSystemSummary) }
            '2' { Start-NetworkMenu }
            '3' { Start-NetworkCategory 'power' }
            '4' { Start-NetworkCategory 'storage' }
            '5' { Start-NetworkCategory 'printing' }
            '6' { Start-NetworkCategory 'policy' }
            '7' { Start-PcEventLogMenu }
            '8' { Start-PcRegistryMenu }
            '9' { Start-PcHealthDashboard }
            '10' { Start-PcStartupTaskMenu }
            '11' { Start-PcServices }
            '12' { Start-PcWindowsRepair }
            '13' { Start-PcSysinternalsMenu }
            '14' { Start-PcSecurityMenu }
            '15' { Start-PcUpdateMenu }
            '16' { Start-PcCertificateMenu }
            '17' { Start-PcFileSearch }
            '18' { Start-PcFileLockFinder }
            '19' { Start-PcRecentChanges }
            '20' { Start-PcHyperVMenu }
            '21' { Start-PcOneDriveTroubleshooting }
            '22' { Start-PcEtwLiveExplorer }
            '99' { Start-ToolkitCleanup }
            default { Write-Warning 'Choose a listed section.' }
        }
    }
}
if ($PSVersionTable.PSVersion -lt [version]'5.0') { throw 'Windows PowerShell 5.0+ is required (5.1 recommended).' }
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { throw 'This toolkit requires Windows.' }
if ($Check -like 'ad-*') { Invoke-AdCheck $Check $DomainController }
elseif ($Check) { Invoke-NetworkCheck $Check $Target $Port }
elseif (-not $NoMenu) {
    Write-Host 'Loading tools... Collecting system summary; this may take a few seconds.' -ForegroundColor Cyan
    try { Start-WindowsMenu }
    catch [OperationCanceledException] {
        if($_.Exception.Message -ne 'Windows Toolkit quit requested.'){throw}
    }
}
