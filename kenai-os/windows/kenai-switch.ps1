# kenai-switch.ps1: Windows side of Kenai boot switching.
#   -Mode ToLinux       make Kenai OS the default and reboot into it
#   -Mode ClaimWindows  make Windows the default (runs at every Windows startup)
#   -Mode Status        show firmware entries + order
# Installed to C:\ProgramData\Kenai by install-windows.ps1. Needs admin (the
# scheduled tasks provide it). Errors go to C:\ProgramData\Kenai\kenai.log and
# exit code 1, and the PC is NEVER rebooted after a failed step.
#
# Parsing doesn't depend on bcdedit's field names (they're translated on
# non-English Windows): it uses {GUID} tokens and \EFI\ paths, which aren't.
param(
  [ValidateSet('ToLinux', 'ClaimWindows', 'Status')][string]$Mode = 'Status',
  [switch]$NoReboot
)
$ErrorActionPreference = 'Stop'
$LinuxPath  = '\\EFI\\(fedora|kenai|bazzite)\\shimx64\.efi'
$LinuxMatch = 'Kenai|Bazzite|Fedora|shimx64'
$Log = if ($env:KENAI_LOG) { $env:KENAI_LOG } else { Join-Path $PSScriptRoot 'kenai.log' }

function Write-Log([string]$m) { "$(Get-Date -Format s) [$Mode] $m" | Add-Content -Path $Log -ErrorAction SilentlyContinue }

function Invoke-Bcd {
  $out = & bcdedit.exe @args 2>&1
  if ($LASTEXITCODE -ne 0) { throw "bcdedit $($args -join ' ') failed ($LASTEXITCODE): $out" }
  $out
}

function Get-Blocks {
  ((Invoke-Bcd /enum firmware) -join "`n") -split "`n\s*`n" | Where-Object { $_ -match '\{' }
}

# Firmware boot order as a list of ids: tokens after the {fwbootmgr} block's own id
function Get-DisplayOrder {
  $fw = (Invoke-Bcd /enum '{fwbootmgr}') -join "`n"
  @([regex]::Matches($fw, '\{[^}]+\}') | ForEach-Object Value | Select-Object -Skip 1)
}

function Get-Entries {
  foreach ($b in Get-Blocks) {
    $id = [regex]::Match($b, '\{[^}]+\}').Value
    if ($id -in '{fwbootmgr}', '{bootmgr}') { continue }
    [pscustomobject]@{
      Id       = $id
      ExactPath = $b -match $LinuxPath
      Linuxish = $b -match $LinuxMatch
    }
  }
}

# Linux entry: exact shim path beats name match; among equals, the one earliest in
# the firmware order wins (Kenai keeps its real entry near the top, so a leftover
# entry from an old install loses).
function Get-LinuxEntry {
  $order = Get-DisplayOrder
  Get-Entries | Where-Object { $_.ExactPath -or $_.Linuxish } |
    Sort-Object @{ e = { -not $_.ExactPath } }, @{ e = { $i = [array]::IndexOf($order, $_.Id); if ($i -lt 0) { 9999 } else { $i } } } |
    Select-Object -First 1
}

function Invoke-KenaiSwitch([string]$Mode, [switch]$NoReboot) {
  try {
    switch ($Mode) {
      'Status' {
        Get-Entries | Format-Table -AutoSize | Out-String | Write-Output
        "Linux pick:   $((Get-LinuxEntry).Id)"
        "Order:        $((Get-DisplayOrder) -join ', ')"
        "Secure Boot:  $(try { Confirm-SecureBootUEFI } catch { 'unknown' })"
      }
      'ClaimWindows' {
        if ((Get-DisplayOrder | Select-Object -First 1) -ne '{bootmgr}') {   # skip NVRAM write if already first
          Invoke-Bcd /set '{fwbootmgr}' displayorder '{bootmgr}' /addfirst | Out-Null
          Write-Log 'Windows Boot Manager moved first'
        }
      }
      'ToLinux' {
        $linux = Get-LinuxEntry
        if (-not $linux) { throw 'No Kenai/Bazzite firmware entry found (is Kenai installed?).' }
        Invoke-Bcd /set '{fwbootmgr}' displayorder $linux.Id /addfirst | Out-Null
        Invoke-Bcd /set '{fwbootmgr}' bootsequence $linux.Id | Out-Null
        Write-Log "Kenai entry $($linux.Id) set first; rebooting"
        if (-not $NoReboot) { & shutdown.exe /r /t 3 /c "Switching to Kenai OS" }
      }
    }
    return 0
  } catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    Write-Warning $_.Exception.Message
    return 1
  }
}

# Run only when executed (tests dot-source this file to reach the functions)
if ($MyInvocation.InvocationName -ne '.') { exit (Invoke-KenaiSwitch -Mode $Mode -NoReboot:$NoReboot) }
