# 启动平板上的 Windows：安卓 -> adb reboot bootloader -> fastboot boot UEFI（只 boot，不刷写任何分区）
param([int]$WaitMinutes = 5)
$Tools = $PSScriptRoot
$Adb = Join-Path $Tools 'adb.exe'; $Fb = Join-Path $Tools 'fastboot.exe'; $Uefi = Join-Path $Tools 'boot-elish-lgsu0.img'
$__a = Start-Process -FilePath $Adb -ArgumentList 'start-server' -WindowStyle Hidden -PassThru; [void]$__a.WaitForExit(30000)
$state = $null
$end = (Get-Date).AddMinutes($WaitMinutes)
Write-Host '等待平板（安卓开机完成，或已在 fastboot）...' -ForegroundColor Cyan
while ((Get-Date) -lt $end) {
    if ((& $Fb devices 2>$null) -match 'fastboot') { $state = 'fastboot'; break }
    if ((& $Adb devices) -match "`tdevice") {
        if ((& $Adb shell getprop sys.boot_completed 2>$null) -match '1') { $state = 'android'; break }
    }
    Start-Sleep 3
}
if (-not $state) { Write-Host "等了 $WaitMinutes 分钟没看到平板（安卓需开 USB 调试并已授权）。" -ForegroundColor Red; exit 1 }
if ($state -eq 'android') {
    Write-Host '平板在安卓，切到 fastboot...' -ForegroundColor Cyan
    & $Adb reboot bootloader
    for ($i = 0; $i -lt 40; $i++) { Start-Sleep 2; if ((& $Fb devices 2>$null) -match 'fastboot') { $state = 'fastboot'; break } }
    if ($state -ne 'fastboot') { Write-Host '没有进入 fastboot。' -ForegroundColor Red; exit 1 }
}
$prod = (& $Fb getvar product 2>&1 | Out-String)
if ($prod -notmatch 'elish') { Write-Host "fastboot 设备不是 elish：$prod" -ForegroundColor Red; exit 1 }
Write-Host '启动 Windows（fastboot boot UEFI）...' -ForegroundColor Cyan
& $Fb boot $Uefi
if ($LASTEXITCODE -eq 0) { Write-Host '已发送，平板正在启动 Windows。' -ForegroundColor Green } else { Write-Host 'fastboot boot 失败。' -ForegroundColor Red; exit 1 }
