# elish rotation helper.  Modes: diag | land | land2 | port
#   diag  = list current mode, all modes the driver exposes, test (no apply) 90/270, rotation policy keys
#   land / land2 = rotate to 90 / 270 for this session ONLY (not saved; a reboot returns to portrait)
#   port  = back to portrait (not saved)
param([string]$Mode = 'diag')
$ErrorActionPreference = 'Continue'
$stick = Split-Path -Parent $MyInvocation.MyCommand.Path
$log = Join-Path $stick ("rot-{0}-{1}.txt" -f $Mode, (Get-Date -Format 'MMdd-HHmmss'))
Start-Transcript -Path $log -Force | Out-Null
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ElishRot {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra; public int dmFields;
    public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public short dmLogPixels; public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
  }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool EnumDisplaySettingsExW(string dev, int mode, ref DEVMODE dm, int flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int ChangeDisplaySettingsExW(string dev, ref DEVMODE dm, IntPtr hwnd, int flags, IntPtr param);
  public static DEVMODE New() { var d = new DEVMODE(); d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return d; }
}
'@
$EDS_RAWMODE = 2; $EDS_ROTATEDMODE = 4; $CDS_TEST = 2; $DM_ORIENT = 0x80; $DM_W = 0x80000; $DM_H = 0x100000
function Show($d) { '{0}x{1} @{2}Hz orient {3} ({4} deg) bpp {5}' -f $d.dmPelsWidth, $d.dmPelsHeight, $d.dmDisplayFrequency, $d.dmDisplayOrientation, ($d.dmDisplayOrientation * 90), $d.dmBitsPerPel }
$cur = [ElishRot]::New()
[void][ElishRot]::EnumDisplaySettingsExW($null, -1, [ref]$cur, 0)
'current: ' + (Show $cur)
function Rotate([int]$o, [int]$flags) {
    $d = [ElishRot]::New(); [void][ElishRot]::EnumDisplaySettingsExW($null, -1, [ref]$d, 0)
    $portW = [Math]::Min($d.dmPelsWidth, $d.dmPelsHeight); $portH = [Math]::Max($d.dmPelsWidth, $d.dmPelsHeight)
    if ($o % 2) { $d.dmPelsWidth = $portH; $d.dmPelsHeight = $portW } else { $d.dmPelsWidth = $portW; $d.dmPelsHeight = $portH }
    $d.dmDisplayOrientation = $o; $d.dmFields = $d.dmFields -bor $DM_ORIENT -bor $DM_W -bor $DM_H
    $r = [ElishRot]::ChangeDisplaySettingsExW($null, [ref]$d, [IntPtr]::Zero, $flags, [IntPtr]::Zero)
    'ChangeDisplaySettingsEx orient {0} ({1}x{2}) flags {3} -> {4}  (0 = OK, -2 = BADMODE, 1 = RESTART, -1 = FAILED)' -f $o, $d.dmPelsWidth, $d.dmPelsHeight, $flags, $r
}
switch ($Mode) {
  'diag' {
    '--- modes (rotated + raw)'
    $i = 0; $seen = @{}
    while ($true) { $d = [ElishRot]::New(); if (-not [ElishRot]::EnumDisplaySettingsExW($null, $i, [ref]$d, $EDS_RAWMODE -bor $EDS_ROTATEDMODE)) { break }; $s = Show $d; if (-not $seen[$s]) { $seen[$s] = 1; "  #$i $s" }; $i++ }
    "  ($i entries)"
    '--- test only (nothing applied)'
    foreach ($o in 1, 2, 3) { Rotate $o $CDS_TEST }
    '--- rotation policy / sensor'
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AutoRotation', 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\ImmersiveShell') {
      if (Test-Path $k) { "$k"; Get-ItemProperty $k | Out-String -Width 200 } else { "$k (none)" } }
    Get-PnpDevice -Class Sensor -ErrorAction SilentlyContinue | Format-Table Status, FriendlyName, InstanceId -AutoSize | Out-String -Width 200
    '--- display devices'
    Get-PnpDevice -Class Display, Monitor -ErrorAction SilentlyContinue | Format-Table Status, FriendlyName, InstanceId -AutoSize | Out-String -Width 200
    '--- saved display configurations'
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers\Configuration' -ErrorAction SilentlyContinue | % { $_.PSChildName; Get-ChildItem $_.PSPath -Recurse -ErrorAction SilentlyContinue | % { $p = Get-ItemProperty $_.PSPath; if ($p.PSObject.Properties.Name -contains 'Rotation' -or $p.PSObject.Properties.Name -contains 'PrimSurfSize.cx') { '   {0}: Rotation={1} PrimSurf={2}x{3} VSync={4}/{5}' -f $_.PSChildName, $p.Rotation, $p.'PrimSurfSize.cx', $p.'PrimSurfSize.cy', $p.'VSyncFreq.Numerator', $p.'VSyncFreq.Denominator' } } }
  }
  'land'  { Rotate 1 0 }
  'land2' { Rotate 3 0 }
  'port'  { Rotate 0 0 }
}
Start-Sleep 2
$cur = [ElishRot]::New(); [void][ElishRot]::EnumDisplaySettingsExW($null, -1, [ref]$cur, 0)
'now: ' + (Show $cur)
Stop-Transcript | Out-Null
