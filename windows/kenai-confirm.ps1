# kenai-confirm.ps1: the Windows-side confirm screen (same design as Kenai's).
# 5 s countdown. A / Enter / click = restart into Kenai OS. B / Esc = cancel.
# Reads Xbox-style controllers via XInput (Steam Input presents pads as XInput
# when launched from Big Picture). Runs un-elevated; on confirm it triggers the
# elevated \Kenai\SwitchToLinux task, so there's no UAC prompt.
param(
  [int]$Seconds = 5,
  [switch]$DryRun,    # show the real screen, report A/B, but never switch (used by kenai-selftest.ps1)
  [switch]$SelfTest   # build the screen + check its parts without showing it (CI)
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public static class KenaiPad {
  [StructLayout(LayoutKind.Sequential)] public struct GAMEPAD {
    public ushort wButtons; public byte bLeftTrigger; public byte bRightTrigger;
    public short sThumbLX; public short sThumbLY; public short sThumbRX; public short sThumbRY; }
  [StructLayout(LayoutKind.Sequential)] public struct STATE { public uint dwPacketNumber; public GAMEPAD Gamepad; }
  [DllImport("xinput1_4.dll")] static extern uint XInputGetState(uint i, out STATE s);
  public static int Buttons() {
    int b = 0;
    for (uint i = 0; i < 4; i++) { STATE s; if (XInputGetState(i, out s) == 0) b |= s.Gamepad.wButtons; }
    return b;
  }
}
"@

$accent = '#E8432A'; $hot = '#FF7A3D'   # destination = Kenai -> ember
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        WindowStyle="None" WindowState="Maximized" ResizeMode="NoResize" Topmost="True"
        Background="#050404" Title="Kenai Switch" FontFamily="Segoe UI Variable Display, Segoe UI">
  <Viewbox Stretch="Uniform">
    <Grid Width="1920" Height="1080">
      <Grid.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
          <GradientStop Color="#1A0F0C" Offset="0"/><GradientStop Color="#050404" Offset="1"/>
        </LinearGradientBrush>
      </Grid.Background>
      <StackPanel Orientation="Horizontal" Margin="72,56,0,0" HorizontalAlignment="Left" VerticalAlignment="Top">
        <Image Name="Mark" Width="44" Height="44"/>
        <TextBlock Text="K E N A I" Foreground="#F4EDE8" FontSize="20" FontWeight="Bold" Margin="14,0,0,0" VerticalAlignment="Center"/>
      </StackPanel>
      <Border Width="880" Height="640" CornerRadius="28" Background="#17110F" BorderBrush="#2E221D" BorderThickness="1"
              HorizontalAlignment="Center" VerticalAlignment="Center">
        <StackPanel VerticalAlignment="Center">
          <Grid Width="176" Height="176">
            <Ellipse Stroke="#2E221D" StrokeThickness="14" Margin="10"/>
            <Path Name="Ring" Stroke="$hot" StrokeThickness="14" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
            <TextBlock Name="Count" Text="$Seconds" Foreground="#F4EDE8" FontSize="72" FontWeight="ExtraBold"
                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
          <TextBlock Text="Switching to Kenai OS" Foreground="#F4EDE8" FontSize="56" FontWeight="ExtraBold"
                     HorizontalAlignment="Center" Margin="0,36,0,0"/>
          <TextBlock Width="640" TextWrapping="Wrap" TextAlignment="Center" Foreground="#A8978E" FontSize="26" Margin="0,18,0,0"
                     Text="Your PC will restart into Kenai. Kenai stays your default until you tap Boot to Windows."/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,52,0,0">
            <Border Name="Go" Width="300" Height="84" CornerRadius="16" Background="$accent" BorderBrush="$hot" BorderThickness="3" Cursor="Hand">
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                <Border Width="40" Height="40" CornerRadius="20" Background="White">
                  <TextBlock Text="A" Foreground="$accent" FontSize="20" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <TextBlock Text="Restart now" Foreground="White" FontSize="26" FontWeight="SemiBold" Margin="16,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <Border Name="Stop" Width="220" Height="84" CornerRadius="16" Background="#2A201C" Margin="24,0,0,0" Cursor="Hand">
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                <Border Width="40" Height="40" CornerRadius="20" Background="#E8432A">
                  <TextBlock Text="B" Foreground="White" FontSize="20" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <TextBlock Text="Cancel" Foreground="#F4EDE8" FontSize="26" FontWeight="SemiBold" Margin="16,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
          </StackPanel>
        </StackPanel>
      </Border>
    </Grid>
  </Viewbox>
</Window>
"@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ring = $win.FindName('Ring'); $count = $win.FindName('Count')
$icon = Join-Path $PSScriptRoot 'assets\kenai-icon-512.png'
if (Test-Path $icon) { $win.FindName('Mark').Source = [Windows.Media.Imaging.BitmapImage]::new([Uri]$icon) }

$script:result = $null
$script:left = [double]$Seconds
$clock = [Diagnostics.Stopwatch]::StartNew()   # real time, not timer ticks
$ico = Join-Path $PSScriptRoot 'assets\kenai.ico'
if (Test-Path $ico) { $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create([Uri]$ico) }   # Alt-Tab/taskbar show Kenai
function Finish([string]$r) { if (-not $script:result) { $script:result = $r; $win.Close() } }

function Set-Ring([double]$p) {   # p: 1.0 full -> 0.0 empty, clockwise from 12 o'clock
  $c = 88.0; $r = 71.0   # centre of the grey track's stroke (Ellipse margin 10, stroke 14)
  if ($p -ge 0.9999) { $ring.Data = [Windows.Media.Geometry]::Parse("M $c,$($c-$r) A $r,$r 0 1 1 $($c-0.01),$($c-$r)"); return }
  if ($p -le 0) { $ring.Data = $null; return }
  $a = 2 * [Math]::PI * $p
  $x = $c + $r * [Math]::Sin($a); $y = $c - $r * [Math]::Cos($a)
  $large = if ($p -gt 0.5) { 1 } else { 0 }
  $ring.Data = [Windows.Media.Geometry]::Parse(("M {0},{1} A {2},{2} 0 {3} 1 {4},{5}" -f $c, ($c - $r), $r, $large,
    $x.ToString([Globalization.CultureInfo]::InvariantCulture), $y.ToString([Globalization.CultureInfo]::InvariantCulture)))
}

# Buttons held when we open (the press that launched us) are ignored until released.
$script:held = [KenaiPad]::Buttons()
$A = 0x1000; $B = 0x2000

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(50)
$timer.Add_Tick({
  $now = [KenaiPad]::Buttons()
  $pressed = $now -band (-bnot $script:held)
  $script:held = $now
  if ($pressed -band $A) { Finish 'confirm'; return }
  if ($pressed -band $B) { Finish 'cancel'; return }
  $script:left = [Math]::Max(0, $Seconds - $clock.Elapsed.TotalSeconds)
  $count.Text = [string][Math]::Max(1, [Math]::Ceiling($script:left))
  Set-Ring ($script:left / $Seconds)
  if ($script:left -le 0) { Finish 'confirm' }
})

$win.Add_KeyDown({
  param($s, $e)
  switch ($e.Key.ToString()) { 'Return' { Finish 'confirm' } 'Space' { Finish 'confirm' } 'A' { Finish 'confirm' }
                    'Escape' { Finish 'cancel' } 'Back' { Finish 'cancel' } 'B' { Finish 'cancel' } }
})
$win.FindName('Go').Add_MouseLeftButtonUp({ Finish 'confirm' })
$win.FindName('Stop').Add_MouseLeftButtonUp({ Finish 'cancel' })
$win.Add_ContentRendered({ Set-Ring 1.0; $win.Activate() | Out-Null; $clock.Restart(); $timer.Start() })
$win.Add_Closed({ $timer.Stop() })

if ($SelfTest) {
  $problems = @()
  foreach ($n in 'Ring', 'Count', 'Go', 'Stop', 'Mark') { if (-not $win.FindName($n)) { $problems += "missing $n" } }
  foreach ($p in 1.0, 0.75, 0.5, 0.25, 0.01) { Set-Ring $p; if (-not $ring.Data) { $problems += "ring empty at $p" } }
  Set-Ring 0; if ($ring.Data) { $problems += 'ring not empty at 0' }
  try { [void][KenaiPad]::Buttons() } catch { $problems += "XInput: $($_.Exception.Message)" }
  if ($problems) { Write-Output "SELFTEST FAIL: $($problems -join '; ')"; exit 1 }
  Write-Output 'SELFTEST PASS'; exit 0
}

[void]$win.ShowDialog()
if ($DryRun) { Write-Output "DRYRUN result=$($script:result)"; if ($script:result -eq 'confirm') { exit 0 } else { exit 1 } }
if ($script:result -ne 'confirm') { exit 1 }

# Run the elevated switch task and make sure it worked: if it fails, the PC
# doesn't reboot, so say so on screen instead of silently doing nothing.
function Show-Error([string]$msg) {
  [System.Windows.MessageBox]::Show("Couldn't switch to Kenai OS.`n`n$msg`n`nDetails: $PSScriptRoot\kenai.log",
    'Kenai', 'OK', 'Error') | Out-Null
  exit 1
}
try {
  $before = (Get-ScheduledTaskInfo -TaskPath '\Kenai\' -TaskName 'SwitchToLinux').LastRunTime
  Start-ScheduledTask -TaskPath '\Kenai\' -TaskName 'SwitchToLinux'
} catch { Show-Error "The SwitchToLinux task is missing. Re-run install-windows.ps1." }
for ($i = 0; $i -lt 40; $i++) {   # ~20 s: a working switch reboots long before this
  Start-Sleep -Milliseconds 500
  $info = Get-ScheduledTaskInfo -TaskPath '\Kenai\' -TaskName 'SwitchToLinux'
  $state = (Get-ScheduledTask -TaskPath '\Kenai\' -TaskName 'SwitchToLinux').State
  if ($info.LastRunTime -gt $before -and $state -ne 'Running' -and $info.LastTaskResult -ne 0) {
    $tail = (Get-Content "$PSScriptRoot\kenai.log" -Tail 1 -ErrorAction SilentlyContinue)
    Show-Error ($(if ($tail) { $tail } else { "Task result $($info.LastTaskResult)." }))
  }
}
exit 0
