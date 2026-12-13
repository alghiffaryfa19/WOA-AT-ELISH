# elish post-install (called at the end of install-all.ps1, full install only; safe to run again by hand).
#   1. elishclk: DDR vote from the display RSC (max) + CPU clocks to max.  lgs3137's UEFI leaves gold/prime
#      at 710/844 MHz; without this the GPU desktop stutters.
#   2. GPU display (G2): our KMD drives the screen at 120 Hz, BasicDisplay off - only if elishrgpu is installed.
#   3. C:\elish\rot rotation helper, C:\elish\d3 DDR level switches.
# Log: C:\elish\elish-post.log.  Takes effect after the next reboot.
$ErrorActionPreference = 'Continue'
$repo = Split-Path -Parent $PSScriptRoot
$x = Join-Path $repo 'Platform\Extensions\elish-extra'
New-Item -ItemType Directory -Force 'C:\elish' | Out-Null
Start-Transcript -Path 'C:\elish\elish-post.log' -Append -Force | Out-Null
Write-Host "=== elish-post $(Get-Date -Format s) ===" -ForegroundColor Cyan

# 1. elishclk
$sys = Join-Path $x 'elishclk.sys'
if (Test-Path $sys) {
    Copy-Item $sys "$env:SystemRoot\System32\drivers\elishclk.sys" -Force
    $svc = 'HKLM:\SYSTEM\CurrentControlSet\Services\elishclk'
    New-Item -Path "$svc\Parameters" -Force | Out-Null
    New-ItemProperty -Path $svc -Name Type -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $svc -Name Start -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $svc -Name ErrorControl -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $svc -Name ImagePath -Value '\SystemRoot\System32\drivers\elishclk.sys' -PropertyType ExpandString -Force | Out-Null
    New-ItemProperty -Path $svc -Name DisplayName -Value 'elish clocks / DDR vote' -PropertyType String -Force | Out-Null
    New-ItemProperty -Path "$svc\Parameters" -Name DdrVote -Value 2 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$svc\Parameters" -Name ClkCpu -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$svc\Parameters" -Name CpuPrimeMhz -Value 3187 -PropertyType DWord -Force | Out-Null
    Write-Host '[OK] elishclk: DdrVote 2 (max), ClkCpu 1, prime 3187 MHz' -ForegroundColor Green
} else { Write-Warning "elishclk.sys missing in $x" }

# 2. GPU display
$rgpu = 'HKLM:\SYSTEM\CurrentControlSet\Services\elishrgpu'
$img = (Get-ItemProperty $rgpu -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
if ($img) {
    New-Item -Path "$rgpu\Parameters" -Force | Out-Null
    New-ItemProperty -Path "$rgpu\Parameters" -Name DisplayEnable -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path "$rgpu\Parameters" -Name RefreshHz -Value 120 -PropertyType DWord -Force | Out-Null
    Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\BasicDisplay' -Name Start -Value 4 -ErrorAction SilentlyContinue
    Write-Host "[OK] GPU display on: DisplayEnable 1, 120 Hz, BasicDisplay off ($img)" -ForegroundColor Green
} else {
    Write-Warning 'elishrgpu not installed - GPU display left off (BasicDisplay stays on)'
}

# 3. helpers
foreach ($d in 'rot', 'ddr') {
    $src = Join-Path $x $d
    $dst = if ($d -eq 'ddr') { 'C:\elish\d3' } else { 'C:\elish\rot' }
    if (Test-Path $src) { New-Item -ItemType Directory -Force $dst | Out-Null; Copy-Item "$src\*" $dst -Force; Write-Host "[OK] $dst" -ForegroundColor Green }
}
Write-Host '=== elish-post done (reboot to apply) ===' -ForegroundColor Cyan
Stop-Transcript | Out-Null
