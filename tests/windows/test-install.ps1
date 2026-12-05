# CI (windows-latest, disposable): really run install-windows.ps1, then verify what it set up.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:pass = 0; $script:fail = 0
function Check([string]$name, $got, $want) { if ("$got" -eq "$want") { "PASS  $name"; $script:pass++ } else { "FAIL  $name (got '$got', want '$want')"; $script:fail++ } }
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'windows\install-windows.ps1') | Out-Null
$dir = 'C:\ProgramData\Kenai'
Check 'scripts + assets installed' ((Test-Path "$dir\kenai-switch.ps1") -and (Test-Path "$dir\kenai-confirm.ps1") -and (Test-Path "$dir\assets\kenai.ico")) $true
$c = Get-ScheduledTask -TaskPath '\Kenai\' -TaskName 'ClaimWindows'
$s = Get-ScheduledTask -TaskPath '\Kenai\' -TaskName 'SwitchToLinux'
Check 'ClaimWindows runs as SYSTEM at startup' "$($c.Principal.UserId -match 'SYSTEM')/$(@($c.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' }).Count)" 'True/1'
Check 'ClaimWindows action is -Mode ClaimWindows' ($c.Actions[0].Arguments -match '-Mode ClaimWindows') $true
Check 'SwitchToLinux: highest privileges, no trigger (on demand only)' "$($s.Principal.RunLevel)/$(($s.Triggers | Measure-Object).Count)" 'Highest/0'
Check 'tasks keep running on battery' "$($c.Settings.DisallowStartIfOnBatteries)/$($s.Settings.StopIfGoingOnBatteries)" 'False/False'
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kenai OS.lnk'))
Check 'Desktop shortcut "Kenai OS" opens the confirm screen (not an instant restart)' ($lnk.Arguments -match 'kenai-confirm\.ps1') $true
Check 'shortcut uses the Kenai icon' ($lnk.IconLocation -match 'kenai\.ico') $true
Check 'Fast Startup turned off' (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled 0
Check 'Steam launcher .cmd opens the confirm screen' ((Get-Content "$dir\Boot-to-Kenai.cmd" -Raw) -match 'kenai-confirm\.ps1') $true
"`n$($script:pass) passed, $($script:fail) failed"
if ($script:fail) { exit 1 }
