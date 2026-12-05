# Windows-side tests. CI runs these on a real Windows machine (windows-latest,
# Windows PowerShell 5.1, same as the owner's PC). bcdedit and shutdown are faked,
# so nothing on the runner's firmware is touched.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\windows\test-windows.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:pass = 0; $script:fail = 0
function Check([string]$name, $got, $want) {
  if ("$got" -eq "$want") { "PASS  $name"; $script:pass++ } else { "FAIL  $name (got '$got', want '$want')"; $script:fail++ }
}

# ---------------------------------------------------------------- fake bcdedit / shutdown
$global:Calls = New-Object System.Collections.ArrayList
$global:FailOn = ''
$EN_FW = @'
Firmware Boot Manager
---------------------
identifier              {fwbootmgr}
displayorder            {bootmgr}
                        {aaaaaaaa-0000-0000-0000-000000000004}
                        {aaaaaaaa-0000-0000-0000-000000000003}
timeout                 1
'@
$EN_ENUM = @'
Firmware Boot Manager
---------------------
identifier              {fwbootmgr}
displayorder            {bootmgr}
                        {aaaaaaaa-0000-0000-0000-000000000004}
                        {aaaaaaaa-0000-0000-0000-000000000003}

Windows Boot Manager
--------------------
identifier              {bootmgr}
device                  partition=\Device\HarddiskVolume1
path                    \EFI\Microsoft\Boot\bootmgfw.efi
description             Windows Boot Manager

Firmware Application (101fffff)
-------------------------------
identifier              {aaaaaaaa-0000-0000-0000-000000000003}
device                  partition=\Device\HarddiskVolume9
path                    \EFI\fedora\shimx64.efi
description             Fedora

Firmware Application (101fffff)
-------------------------------
identifier              {aaaaaaaa-0000-0000-0000-000000000004}
device                  partition=\Device\HarddiskVolume7
path                    \EFI\fedora\shimx64.efi
description             Fedora

Firmware Application (101fffff)
-------------------------------
identifier              {aaaaaaaa-0000-0000-0000-000000000009}
description             UEFI: PXE IPv4 Realtek
'@
# Same machine, German Windows: every field name translated, tokens/paths not
$DE_ENUM = $EN_ENUM -replace 'identifier', 'Bezeichner' -replace 'description', 'Beschreibung' -replace 'displayorder', 'Anzeigereihenfolge' `
                    -replace 'path      ', 'Pfad      ' -replace 'Windows Boot Manager', 'Windows-Start-Manager' -replace 'device', 'Gerät'
$DE_FW = $EN_FW -replace 'identifier', 'Bezeichner' -replace 'displayorder', 'Anzeigereihenfolge'
$global:Enum = $EN_ENUM; $global:Fw = $EN_FW

function global:bcdedit.exe {
  [void]$global:Calls.Add(($args -join ' '))
  if ($global:FailOn -and ($args -join ' ') -match $global:FailOn) { $global:LASTEXITCODE = 5; return 'The parameter is incorrect.' }
  $global:LASTEXITCODE = 0
  if ($args[0] -eq '/enum' -and $args[1] -eq 'firmware') { return ($global:Enum -split "`r?`n") }
  if ($args[0] -eq '/enum') { return ($global:Fw -split "`r?`n") }
  'The operation completed successfully.'
}
function global:shutdown.exe { [void]$global:Calls.Add('SHUTDOWN ' + ($args -join ' ')) }

$env:KENAI_LOG = Join-Path $env:TEMP 'kenai-test.log'; Remove-Item $env:KENAI_LOG -ErrorAction SilentlyContinue
. (Join-Path $root 'windows\kenai-switch.ps1')
$ErrorActionPreference = 'Stop'
function Sets { @($global:Calls | Where-Object { $_ -like '/set*' -or $_ -like 'SHUTDOWN*' }) }
function Reset([string]$enum, [string]$fw) { $global:Calls.Clear(); $global:FailOn = ''; $global:Enum = $enum; $global:Fw = $fw }

# ---------------------------------------------------------------- parsing + choice
Reset $EN_ENUM $EN_FW
Check 'finds the Kenai entry the firmware actually uses (stale 0003 loses)' (Get-LinuxEntry).Id '{aaaaaaaa-0000-0000-0000-000000000004}'
Check 'Windows Boot Manager never picked as Linux' ((Get-Entries | Where-Object Id -eq '{bootmgr}').Count) 0
Check 'reads firmware order' ((Get-DisplayOrder) -join ',') '{bootmgr},{aaaaaaaa-0000-0000-0000-000000000004},{aaaaaaaa-0000-0000-0000-000000000003}'
Reset $DE_ENUM $DE_FW
Check 'German Windows: same Kenai entry found' (Get-LinuxEntry).Id '{aaaaaaaa-0000-0000-0000-000000000004}'
Check 'German Windows: same firmware order' ((Get-DisplayOrder) | Select-Object -First 1) '{bootmgr}'

# ---------------------------------------------------------------- ToLinux
Reset $EN_ENUM $EN_FW
$rc = Invoke-KenaiSwitch -Mode ToLinux
Check 'ToLinux exits 0' $rc 0
Check 'ToLinux: Kenai first, one-shot next boot, then restart' ((Sets) -join ' | ') `
  "/set {fwbootmgr} displayorder {aaaaaaaa-0000-0000-0000-000000000004} /addfirst | /set {fwbootmgr} bootsequence {aaaaaaaa-0000-0000-0000-000000000004} | SHUTDOWN /r /t 3 /c Switching to Kenai OS"
Reset $EN_ENUM $EN_FW; $global:FailOn = 'displayorder .* /addfirst'
$rc = Invoke-KenaiSwitch -Mode ToLinux 3>$null
Check 'bcdedit fails -> exit 1 and NO restart' "$rc/$(@((Sets) | Where-Object { $_ -like 'SHUTDOWN*' }).Count)" '1/0'
Check '...and the reason is logged' ((Get-Content $env:KENAI_LOG -Raw) -match 'ERROR: bcdedit /set') $true
Reset $EN_ENUM $EN_FW; $global:FailOn = 'bootsequence'
$rc = Invoke-KenaiSwitch -Mode ToLinux 3>$null
Check 'one-shot step fails -> still no restart' "$rc/$(@((Sets) | Where-Object { $_ -like 'SHUTDOWN*' }).Count)" '1/0'
Reset ($EN_ENUM -replace '(?s)Firmware Application \(101fffff\)\s+-+\s+identifier\s+\{aaaaaaaa-0000-0000-0000-00000000000[34]\}.*?description\s+Fedora', '') $EN_FW
$rc = Invoke-KenaiSwitch -Mode ToLinux 3>$null
Check 'Kenai not installed -> exit 1, nothing changed' "$rc/$((Sets).Count)" '1/0'
Reset $EN_ENUM $EN_FW
$rc = Invoke-KenaiSwitch -Mode ToLinux -NoReboot
Check '-NoReboot sets order but never restarts' (@((Sets) | Where-Object { $_ -like 'SHUTDOWN*' }).Count) 0

# ---------------------------------------------------------------- ClaimWindows (every Windows boot)
Reset $EN_ENUM $EN_FW
[void](Invoke-KenaiSwitch -Mode ClaimWindows)
Check 'Windows already first -> no firmware write' (Sets).Count 0
Reset $EN_ENUM ($EN_FW -replace '\{bootmgr\}\r?\n(\s+)\{aaaaaaaa-0000-0000-0000-000000000004\}', "{aaaaaaaa-0000-0000-0000-000000000004}`n`$1{bootmgr}")
[void](Invoke-KenaiSwitch -Mode ClaimWindows)
Check 'Kenai first -> Windows reclaims first place' ((Sets) -join ' | ') '/set {fwbootmgr} displayorder {bootmgr} /addfirst'

# ---------------------------------------------------------------- confirm screen (real WPF + XInput)
$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'windows\kenai-confirm.ps1') -SelfTest 2>&1 | Out-String
Check 'confirm screen builds; ring, buttons, icon, XInput all OK' ($out.Trim()) 'SELFTEST PASS'

"`n$($script:pass) passed, $($script:fail) failed"
if ($script:fail) { exit 1 }
