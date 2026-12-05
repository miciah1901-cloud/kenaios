# install-windows.ps1 — run ONCE in an elevated PowerShell:
#   Set-ExecutionPolicy -Scope Process Bypass; .\install-windows.ps1
# Sets up:
#   - \Kenai\ClaimWindows   at startup (SYSTEM): Windows becomes the sticky default
#   - \Kenai\SwitchToLinux  on demand (you, highest privileges): no UAC prompt
#   - "Kenai OS" shortcut (Kenai icon) on Desktop + Start, and Boot-to-Kenai.cmd for Steam
#     All of them open the confirm screen first
#   - Fast Startup OFF (required for safe dual boot; otherwise "shut down" isn't a real shutdown)
$ErrorActionPreference = 'Stop'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Run this from an elevated (Admin) PowerShell.' }

$dir = 'C:\ProgramData\Kenai'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
foreach ($f in 'kenai-switch.ps1', 'kenai-confirm.ps1', 'kenai-selftest.ps1') { Copy-Item -Force (Join-Path $PSScriptRoot $f) $dir }
New-Item -ItemType Directory -Force -Path "$dir\assets" | Out-Null
Copy-Item -Force (Join-Path $PSScriptRoot 'assets\*') "$dir\assets"
$ps  = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\kenai-switch.ps1`""

# 1) Sticky default: claim Windows on every boot
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
Register-ScheduledTask -TaskPath '\Kenai\' -TaskName 'ClaimWindows' -Force -Settings $settings `
  -Action    (New-ScheduledTaskAction -Execute $ps -Argument "$arg -Mode ClaimWindows") `
  -Trigger   (New-ScheduledTaskTrigger -AtStartup) `
  -Principal (New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest) | Out-Null

# 2) The switch: runs elevated as you, triggered by the shortcut (no UAC)
$me = "$env:USERDOMAIN\$env:USERNAME"
Register-ScheduledTask -TaskPath '\Kenai\' -TaskName 'SwitchToLinux' -Force -Settings $settings `
  -Action    (New-ScheduledTaskAction -Execute $ps -Argument "$arg -Mode ToLinux") `
  -Principal (New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest) | Out-Null

# 3) Launchers: everything opens the confirm screen first (5 s, A = go, B = cancel)
$confirmArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$dir\kenai-confirm.ps1`""
$cmd = Join-Path $dir 'Boot-to-Kenai.cmd'
Set-Content -Path $cmd -Encoding ASCII -Value "@start `"`" /min `"$ps`" $confirmArgs"
$shell = New-Object -ComObject WScript.Shell
foreach ($old in @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))) {
  Remove-Item -ErrorAction SilentlyContinue (Join-Path $old 'Boot to Kenai OS.lnk')   # name from v1
}
foreach ($p in @([Environment]::GetFolderPath('Desktop'),
                 (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'))) {
  $lnk = $shell.CreateShortcut((Join-Path $p 'Kenai OS.lnk'))   # short: never wraps under the icon
  $lnk.TargetPath   = $ps
  $lnk.Arguments    = $confirmArgs
  $lnk.Description  = 'Restart into Kenai OS (Kenai becomes the default)'
  $lnk.IconLocation = "$dir\assets\kenai.ico,0"
  $lnk.WindowStyle  = 7
  $lnk.Save()
}

# 4) Fast Startup off
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -Value 0

& $ps -NoProfile -ExecutionPolicy Bypass -File "$dir\kenai-switch.ps1" -Mode Status
Write-Host "`nDone. For the couch (Steam Big Picture):" -ForegroundColor Green
Write-Host "  Add a non-Steam game > Browse > $ps" -ForegroundColor Green
Write-Host "  Then Properties: rename it 'Kenai OS', Launch options: $confirmArgs" -ForegroundColor Green
Write-Host "  (powershell itself, not the .cmd, so Steam keeps the screen focused while it runs)" -ForegroundColor Green
Write-Host "Tile art: right-click it in Steam > Manage > Set custom artwork > $dir\assets\boot-to-kenai-portrait.png" -ForegroundColor Green
