# kenai-selftest.ps1: prove the Windows half of Kenai's OS switch on YOUR PC.
# Read-only: changes nothing, never restarts. Run AFTER install-windows.ps1, in an
# Admin PowerShell:  Set-ExecutionPolicy -Scope Process Bypass; .\kenai-selftest.ps1
# Run it again after Kenai is installed: then it also checks the Kenai boot entry.
# Writes a report to your Desktop (Kenai-SelfTest.txt). Photo or paste it to Claude.
$ErrorActionPreference = 'Stop'
$dir = 'C:\ProgramData\Kenai'
$results = New-Object System.Collections.ArrayList
function Add-Result([string]$name, [bool]$ok, [string]$detail = '', [switch]$Wait) {
  $r = if ($ok) { 'PASS' } elseif ($Wait) { 'WAIT' } else { 'FAIL' }   # WAIT = expected until Kenai is installed
  [void]$results.Add([pscustomobject]@{ Check = $name; Result = $r; Detail = $detail })
  Write-Host ("{0,-5} {1}  {2}" -f $r, $name, $detail) -ForegroundColor @{ PASS = 'Green'; WAIT = 'Yellow'; FAIL = 'Red' }[$r]
}
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Run this from an elevated (Admin) PowerShell.' }

# 1. Installed files
foreach ($f in 'kenai-switch.ps1', 'kenai-confirm.ps1', 'assets\kenai.ico', 'Boot-to-Kenai.cmd') {
  Add-Result "file $f" (Test-Path (Join-Path $dir $f))
}
# 2. Scheduled tasks + how they run
$claim = Get-ScheduledTask -TaskPath '\Kenai\' -TaskName 'ClaimWindows' -ErrorAction SilentlyContinue
$sw    = Get-ScheduledTask -TaskPath '\Kenai\' -TaskName 'SwitchToLinux' -ErrorAction SilentlyContinue
Add-Result 'task ClaimWindows (at startup, SYSTEM)' ($claim -and $claim.Principal.UserId -match 'SYSTEM' -and ($claim.Triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskBootTrigger' }))
Add-Result 'task SwitchToLinux (you, highest privileges)' ($sw -and $sw.Principal.RunLevel -eq 'Highest' -and $sw.Principal.UserId -match [regex]::Escape($env:USERNAME))
# 3. Fast Startup off (required for safe dual boot)
$hb = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name HiberbootEnabled -ErrorAction SilentlyContinue).HiberbootEnabled
Add-Result 'Fast Startup off' ($hb -eq 0) "HiberbootEnabled=$hb"
# 4. Secure Boot on
$sb = try { Confirm-SecureBootUEFI } catch { $false }
Add-Result 'Secure Boot on' ($sb -eq $true)
# 5. Real firmware entries, read-only (same functions the switch uses)
. (Join-Path $dir 'kenai-switch.ps1')
try {
  $order = Get-DisplayOrder
  Add-Result 'read firmware boot order' ($order.Count -gt 0) ($order -join ' ')
  Add-Result 'Windows Boot Manager present' ($order -contains '{bootmgr}')
  $linux = Get-LinuxEntry
  if ($linux) { Add-Result 'Kenai boot entry found' $true "$($linux.Id) (exact shim path: $($linux.ExactPath))" }
  else { Add-Result 'Kenai boot entry found' $false 'not installed yet: run this again after installing Kenai' -Wait }
} catch { Add-Result 'read firmware entries' $false $_.Exception.Message }
# 6. Controller (XInput): press A
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class KenaiPadTest {
  [StructLayout(LayoutKind.Sequential)] public struct GAMEPAD { public ushort wButtons; public byte l; public byte r; public short a; public short b; public short c; public short d; }
  [StructLayout(LayoutKind.Sequential)] public struct STATE { public uint n; public GAMEPAD g; }
  [DllImport("xinput1_4.dll")] static extern uint XInputGetState(uint i, out STATE s);
  public static int Buttons() { int b = 0; for (uint i = 0; i < 4; i++) { STATE s; if (XInputGetState(i, out s) == 0) b |= s.g.wButtons; } return b; }
}
"@
Write-Host "`nPress A on your controller (15 s)..." -ForegroundColor Cyan
$sawA = $false; $t = [Diagnostics.Stopwatch]::StartNew()
while ($t.Elapsed.TotalSeconds -lt 15 -and -not $sawA) { if ([KenaiPadTest]::Buttons() -band 0x1000) { $sawA = $true }; Start-Sleep -Milliseconds 50 }
Add-Result 'controller A button (XInput)' $sawA $(if ($sawA) { '' } else { 'not seen: is the controller on/plugged in? (launch from Steam Big Picture uses Steam Input)' })
# 7. Confirm screen, dry run: press A then try again with B
Write-Host "`nThe Kenai confirm screen opens now (DRY RUN: it can't restart anything). Press A." -ForegroundColor Cyan
$a = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'kenai-confirm.ps1') -DryRun 2>&1 | Out-String
Add-Result 'confirm screen: A = restart' ($a -match 'result=confirm') ($a.Trim())
Write-Host "Once more. This time press B." -ForegroundColor Cyan
$b = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dir 'kenai-confirm.ps1') -DryRun 2>&1 | Out-String
Add-Result 'confirm screen: B = cancel' ($b -match 'result=cancel') ($b.Trim())

$fails = @($results | Where-Object Result -eq 'FAIL')
$waits = @($results | Where-Object Result -eq 'WAIT')
$report = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Kenai-SelfTest.txt'
"Kenai Windows self-test  $(Get-Date -Format s)`n" + ($results | Format-Table -AutoSize | Out-String -Width 200) | Set-Content $report
$passed = $results.Count - $fails.Count - $waits.Count
Write-Host "`n$passed passed, $($fails.Count) failed, $($waits.Count) waiting for Kenai install. Report: $report" -ForegroundColor $(if ($fails) { 'Red' } else { 'Green' })
