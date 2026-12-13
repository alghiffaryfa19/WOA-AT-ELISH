# elish 一键刷机（电脑端）：Xiaomi Pad 5 Pro (elish) + 已 root 的安卓 + lgs3137 UEFI + 我们的 GPU
# 由 ..\一键刷机.cmd 以管理员身份启动。流程：
#   1. 检查 Win11 镜像（..\把Win11放这里）、adb、root、win/esp 分区（安卓 /dev/block/by-name）
#   2. 平板变成 U 盘（tablet-ums.sh，只暴露 sda），电脑格式化 win 分区并用 DISM 写入 Win11
#   3. 写入驱动（Kona / pep / usb-inbox / null）、固件、证书、仓库、首次登录自动安装（install-all + elish-post）
#   4. bcdboot 写 ESP（原 EFI 先备份到 ..\backup）
#   5. 长按电源键重启 -> 自动 adb reboot bootloader -> fastboot boot UEFI（不刷写任何启动分区）
# 只动 win 和 esp 两个分区，安卓分区不碰。
param([switch]$DryRun)
$ErrorActionPreference = 'Stop'
$Pack  = Split-Path -Parent $PSScriptRoot
$Tools = $PSScriptRoot
$Adb   = Join-Path $Tools 'adb.exe'
$Fb    = Join-Path $Tools 'fastboot.exe'
$Uefi  = Join-Path $Tools 'boot-elish-lgsu0.img'
$Ums   = Join-Path $Tools 'tablet-ums.sh'
$Repo  = Join-Path $Pack 'windows_oem_xiaomi_elish'
$WinIn = Join-Path $Pack '把Win11放这里'
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
New-Item -ItemType Directory -Force (Join-Path $Pack 'logs') | Out-Null
$Log   = Join-Path $Pack "logs\flash-$Stamp.log"
function L($t, $c = 'Gray') { $l = "$(Get-Date -Format 'HH:mm:ss') $t"; Write-Host $l -ForegroundColor $c; Add-Content -Path $Log -Value $l -Encoding utf8 }
function Fail($t) { L "停止：$t" 'Red'; Write-Host ''; if (-not $env:ELISH_NOPAUSE) { Read-Host '按回车退出' | Out-Null }; exit 1 }
function AdbSh([string]$cmd) { $ErrorActionPreference = 'Continue'; $o = & $Adb shell $cmd 2>&1 | Out-String; return $o.Trim() }
function Su([string]$cmd) { return (AdbSh "su -c '$cmd'") }
function N([string]$exe, [string]$argline) { $o = cmd /c "`"$exe`" $argline 2>&1"; $rc = $LASTEXITCODE; $o | ForEach-Object { L "  | $_" }; L "  rc $rc <- $(Split-Path $exe -Leaf) $argline"; return $rc }

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Fail '需要管理员权限（请双击「一键刷机.cmd」，并在弹窗点「是」）' }
foreach ($p in $Adb, $Fb, $Uefi, $Ums, $Repo, "$Repo\Install\install-all.ps1", "$Repo\Install\tools\elish_ca.reg", "$Repo\Install\tools\unattend.xml") { if (-not (Test-Path -LiteralPath $p)) { Fail "刷机包不完整，缺少 $p" } }
L "elish 一键刷机 $Stamp  日志：$Log" 'Cyan'

# ---------- 1. Win11 镜像 ----------
$img = Get-ChildItem -LiteralPath $WinIn -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.iso', '.wim', '.esd' } | Sort-Object Length -Descending | Select-Object -First 1
if (-not $img) { Fail "「把Win11放这里」文件夹里没有 .iso / .wim / .esd。请放入 Windows 11 ARM64 镜像后再运行。" }
L "Win11 镜像：$($img.Name)（$([math]::Round($img.Length/1GB,2)) GB）"
$isoMounted = $false
if ($img.Extension -eq '.iso') {
    $m = Mount-DiskImage -ImagePath $img.FullName -PassThru; $isoMounted = $true
    $il = ($m | Get-Volume).DriveLetter
    $wim = @("${il}:\sources\install.wim", "${il}:\sources\install.esd") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $wim) { Dismount-DiskImage -ImagePath $img.FullName | Out-Null; Fail 'ISO 里没有 sources\install.wim / install.esd' }
} else { $wim = $img.FullName }
try {
    $all = Get-WindowsImage -ImagePath $wim
    $all | ForEach-Object { L ("  [{0}] {1}" -f $_.ImageIndex, $_.ImageName) }
    $pick = $all | Where-Object { $_.ImageName -match 'Pro|专业' -and $_.ImageName -notmatch 'Education|教育|Workstation|工作站| N$|N 版' } | Select-Object -First 1
    if (-not $pick) { $pick = if (@($all).Count -eq 1) { $all[0] } else { $n = Read-Host '没找到专业版，请输入要安装的序号'; $all | Where-Object ImageIndex -eq ([int]$n) } }
    if (-not $pick) { Fail '没有选中可用的版本' }
    $info = Get-WindowsImage -ImagePath $wim -Index $pick.ImageIndex
    if ($info.Architecture -ne 12) { Fail "镜像不是 ARM64（Architecture=$($info.Architecture)），这台平板只能装 ARM64 版。" }
    $Index = $pick.ImageIndex
    L "将安装：[$Index] $($info.ImageName)  版本 $($info.Version)" 'Green'
} catch { if ($isoMounted) { Dismount-DiskImage -ImagePath $img.FullName | Out-Null }; throw }

# ---------- 2. 平板：adb + root + 分区 ----------
$__a = Start-Process -FilePath $Adb -ArgumentList 'start-server' -WindowStyle Hidden -PassThru; [void]$__a.WaitForExit(30000)
$devs = (cmd /c "`"$Adb`" devices 2>nul") -split "`r?`n" | Where-Object { $_ -match "`t" }
if (@($devs).Count -ne 1) { Fail "需要正好连接 1 台安卓设备（现在 $(@($devs).Count) 台）。平板开机进安卓、开 USB 调试、用数据线连电脑。" }
if ($devs -match 'unauthorized') { Fail '平板上弹出了「允许 USB 调试吗？」，请勾选「始终允许」并点允许，再运行一次。' }
$prod = AdbSh 'getprop ro.product.device'
if ($prod -ne 'elish') { Fail "设备是 '$prod'，不是 elish（小米平板 5 Pro WiFi）。" }
$id = Su 'id'
if ($id -notmatch 'uid=0') { Fail "拿不到 root（$id）。请在 Magisk/KernelSU 里允许 Shell 的超级用户权限，再运行一次。" }
$parts = @{}
foreach ($n in 'win', 'esp') {
    $dev = Su "readlink -f /dev/block/by-name/$n"
    if ($dev -notmatch '^/dev/block/sda(\d+)$') { Fail "平板上找不到 sda 里的 $n 分区（得到 '$dev'）。需要先按教程给 Windows 分区（win + esp）。" }
    $blk = "sda$($Matches[1])"
    $start = [int64](Su "cat /sys/class/block/$blk/start"); $size = [int64](Su "cat /sys/class/block/$blk/size")
    $parts[$n] = [pscustomobject]@{ Blk = $blk; Offset = $start * 512; Size = $size * 512 }
    L ("  {0} = /dev/block/{1}  偏移 {2}  大小 {3:N1} GB" -f $n, $blk, ($start * 512), ($size * 512 / 1GB))
}
if ($parts.win.Size -lt 60GB) { Fail "win 分区只有 $([math]::Round($parts.win.Size/1GB,1)) GB，至少要 60 GB。" }
if ($parts.esp.Size -gt 2GB) { Fail 'esp 分区大于 2 GB，不像 ESP，停止。' }

Write-Host ''
Write-Host "即将：格式化平板的 win 分区（$([math]::Round($parts.win.Size/1GB,1)) GB，里面的东西全部清空），写入 $($info.ImageName)，" -ForegroundColor Yellow
Write-Host "      并改写 esp 分区里的 Windows 启动文件（原来的先备份）。安卓和其他分区不碰。" -ForegroundColor Yellow
Write-Host "      平板会先变成电脑的 U 盘（屏幕不会变化），全程约 20-40 分钟，期间不要拔线。" -ForegroundColor Yellow
if ($DryRun) { L 'DryRun：检查都通过，什么都没写' 'Green'; if ($isoMounted) { Dismount-DiskImage -ImagePath $img.FullName | Out-Null }; exit 0 }
if ((Read-Host '确认请输入 YES') -cne 'YES') { L '没有确认，什么都没写'; if ($isoMounted) { Dismount-DiskImage -ImagePath $img.FullName | Out-Null }; exit 1 }

# ---------- 3. 平板 -> U 盘 ----------
cmd /c "`"$Adb`" push `"$Ums`" /data/local/tmp/tablet-ums.sh >nul 2>&1"
L '平板切换成 U 盘模式（adb 会断开，这是正常的）'
cmd /c "`"$Adb`" shell `"su -c 'nohup sh /data/local/tmp/tablet-ums.sh >/dev/null 2>&1 &'`" >nul 2>&1"
$disk = $null
for ($i = 0; $i -lt 60 -and -not $disk; $i++) {
    Start-Sleep 3; Update-HostStorageCache
    foreach ($d in Get-Disk | Where-Object BusType -eq 'USB') {
        $pp = Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue
        $we = $pp | Where-Object Offset -eq $parts.win.Offset; $ee = $pp | Where-Object Offset -eq $parts.esp.Offset
        if ($we -and $ee) { $disk = $d; $winP = $we; $espP = $ee }
    }
}
if (-not $disk) { Fail '电脑上没有出现平板的磁盘。长按电源键重启平板后再试一次（这一步什么都还没写）。' }
if ($disk.IsReadOnly) { Fail '平板磁盘是只读的，停止。长按电源键重启平板。' }
L "平板磁盘：#$($disk.Number) $($disk.FriendlyName)，win = 分区 $($winP.PartitionNumber)，esp = 分区 $($espP.PartitionNumber)"
function Get-FreeLetter { foreach ($c in 'WVUTRQPONMLKJ'.ToCharArray()) { if (-not (Test-Path "${c}:\")) { return "$c" } }; throw '没有空闲盘符' }
$WL = Get-FreeLetter
"select disk $($disk.Number)`nselect partition $($winP.PartitionNumber)`nassign letter=$WL noerr" | Out-File "$env:TEMP\elish-dp1.txt" -Encoding ascii; diskpart /s "$env:TEMP\elish-dp1.txt" | Out-Null
$SL = Get-FreeLetter
"select disk $($disk.Number)`nselect partition $($espP.PartitionNumber)`nassign letter=$SL noerr" | Out-File "$env:TEMP\elish-dp2.txt" -Encoding ascii; diskpart /s "$env:TEMP\elish-dp2.txt" | Out-Null
Start-Sleep 3
if (-not (Test-Path "${SL}:\")) { Fail "esp 分区挂载失败（${SL}:）。长按电源键重启平板。" }
L "win -> ${WL}:  esp -> ${SL}:"

# ---------- 4. 备份 ESP + 格式化 + 写入 Win11 ----------
$Bak = Join-Path $Pack "backup\esp-$Stamp"; New-Item -ItemType Directory -Force $Bak | Out-Null
robocopy "${SL}:\" $Bak /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
L "ESP 已备份到 $Bak"
L '格式化 win 分区（NTFS）'
Format-Volume -DriveLetter $WL -FileSystem NTFS -NewFileSystemLabel Windows -Force -Confirm:$false | Out-Null
$W = "${WL}:"
L "DISM 写入 Win11（约 15-30 分钟）..." 'Cyan'
try {
    $o = & { $ErrorActionPreference = 'Continue'; dism /English /Apply-Image /ImageFile:"$wim" /Index:$Index /ApplyDir:"$W\" 2>&1 }; $rc = $LASTEXITCODE
    $o | Select-Object -Last 4 | ForEach-Object { L "  | $_" }
    if ($rc -ne 0) { Fail "DISM 写入失败（$rc）" }
} finally { if ($isoMounted) { Dismount-DiskImage -ImagePath $img.FullName | Out-Null } }
L 'Win11 写入完成' 'Green'

# ---------- 5. 驱动 / 固件 / 仓库 / 首次登录自动安装 ----------
foreach ($drv in "$Repo\Platform\Kona", "$Repo\Platform\Drivers\01_elish-pep", "$Repo\Platform\Drivers\13_elish-usb-inbox", "$Repo\Platform\Drivers\14_elish-null") {
    if (-not (Test-Path $drv)) { L "  跳过（不存在）$drv" 'Yellow'; continue }
    $o = & { $ErrorActionPreference = 'Continue'; dism /English /Image:"$W\" /Add-Driver /Driver:"$drv" /Recurse /ForceUnsigned 2>&1 }; $rc = $LASTEXITCODE
    L "  注入驱动 $(Split-Path $drv -Leaf)：rc $rc"
}
robocopy "$Repo\Platform\Extensions\Firmware\System32_drivers" "$W\Windows\System32\drivers" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP /XF README.md | Out-Null; L "  固件 rc $LASTEXITCODE"
New-Item -ItemType Directory -Force "$W\Windows\Panther" | Out-Null
Copy-Item "$Repo\Install\tools\unattend.xml" "$W\Windows\Panther\unattend.xml" -Force
robocopy "$Repo" "$W\windows_oem_xiaomi_elish" /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null; L "  仓库复制 rc $LASTEXITCODE"
$spec = "$W\Windows\System32\Sysprep\ActionFiles\Specialize.xml"
if (Test-Path $spec) {
    takeown /F $spec /A | Out-Null; icacls $spec /grant Administrators:F | Out-Null
    [xml]$x = Get-Content $spec -Raw -Encoding UTF8
    $nodes = $x.SelectNodes("//*[contains(@ComponentName,'SpBcd') or contains(@name,'SpBcd')]"); $c = $nodes.Count
    $nodes | ForEach-Object { $null = $_.ParentNode.RemoveChild($_) }; $x.Save($spec); L "  Specialize.xml：去掉 $c 个 SpBcd"
}
$runOnce = 'cmd /c if exist %SystemDrive%\windows_oem_xiaomi_elish\Install\install-all.ps1 powershell.exe -NoProfile -ExecutionPolicy Bypass -File %SystemDrive%\windows_oem_xiaomi_elish\Install\install-all.ps1 -AutoRebootSeconds 30 -SkipKona -LiveInstall'
$hiveOk = $false
cmd /c 'reg unload HKLM\ELISHSW >nul 2>&1'
cmd /c "reg load HKLM\ELISHSW `"$W\Windows\System32\config\SOFTWARE`" >nul 2>&1"
if ($LASTEXITCODE -eq 0) {
    $reg = (Get-Content "$Repo\Install\tools\elish_ca.reg" -Encoding Unicode -Raw).Replace('HKEY_LOCAL_MACHINE\OFFSW\', 'HKEY_LOCAL_MACHINE\ELISHSW\')
    $tmp = "$env:TEMP\elish_ca_off.reg"; [IO.File]::WriteAllText($tmp, $reg, [Text.Encoding]::Unicode)
    cmd /c "reg import `"$tmp`" >nul 2>&1"; $r1 = $LASTEXITCODE
    cmd /c "reg add `"HKLM\ELISHSW\Microsoft\Windows\CurrentVersion\RunOnce`" /v ElishAutoInstallDrivers /t REG_SZ /d `"$runOnce`" /f >nul 2>&1"; $r2 = $LASTEXITCODE
    [gc]::Collect(); Start-Sleep 2; cmd /c 'reg unload HKLM\ELISHSW >nul 2>&1'
    $hiveOk = ($r1 -eq 0 -and $r2 -eq 0); L "  证书 + 自动安装（离线注册表）：import $r1 / runonce $r2"
}
if (-not $hiveOk) {
    # reg load fails on this USB-gadget disk (error 206) -> do it at the end of setup, as SYSTEM
    $sd = "$W\Windows\Setup\Scripts"; New-Item -ItemType Directory -Force $sd | Out-Null
    $reg = (Get-Content "$Repo\Install\tools\elish_ca.reg" -Encoding Unicode -Raw).Replace('HKEY_LOCAL_MACHINE\OFFSW\', 'HKEY_LOCAL_MACHINE\SOFTWARE\')
    [IO.File]::WriteAllText("$sd\elish_ca_live.reg", $reg, [Text.Encoding]::Unicode)
    $sc = "@echo off`r`necho %DATE% %TIME% start > %SystemRoot%\Setup\Scripts\elish-setupcomplete.log`r`nreg import %SystemRoot%\Setup\Scripts\elish_ca_live.reg >> %SystemRoot%\Setup\Scripts\elish-setupcomplete.log 2>&1`r`nreg add `"HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce`" /v ElishAutoInstallDrivers /t REG_SZ /d `"$($runOnce.Replace('%','%%'))`" /f >> %SystemRoot%\Setup\Scripts\elish-setupcomplete.log 2>&1`r`necho %DATE% %TIME% done >> %SystemRoot%\Setup\Scripts\elish-setupcomplete.log`r`n"
    [IO.File]::WriteAllText("$sd\SetupComplete.cmd", $sc, [Text.Encoding]::ASCII)
    L '  证书 + 自动安装：离线注册表不可用，改由 SetupComplete.cmd 在首次开机时写入'
}

# ---------- 6. 启动文件 ----------
$rc = N "$env:SystemRoot\System32\bcdboot.exe" "$W\Windows /s ${SL}: /f UEFI /offline"
if ($rc -ne 0) {
    $old = "${SL}:\EFI\Microsoft\Boot\BCD"
    if (Test-Path $old) { Rename-Item $old "BCD.old-$Stamp" -Force; L '  旧 BCD 改名后重试' }
    $rc = N "$env:SystemRoot\System32\bcdboot.exe" "$W\Windows /s ${SL}: /f UEFI /offline"
    if ($rc -ne 0) { $rc = N "$env:SystemRoot\System32\bcdboot.exe" "$W\Windows /s ${SL}: /f UEFI" }
}
$bcd = "${SL}:\EFI\Microsoft\Boot\BCD"
if (-not (Test-Path $bcd)) { Fail "bcdboot 没有生成 BCD。Win11 已写入，但启动文件没写好；ESP 备份在 $Bak。" }
foreach ($a in '/set {bootmgr} displayorder {default}', '/set {bootmgr} displaybootmenu no', '/timeout 0', '/set {default} testsigning on',
               '/set {default} nointegritychecks on', '/set {default} bootstatuspolicy ignoreallfailures', '/set {default} recoveryenabled no') {
    N "$env:SystemRoot\System32\bcdedit.exe" "/store `"$bcd`" $a" | Out-Null
}
"select disk $($disk.Number)`nselect partition $($espP.PartitionNumber)`nremove letter=$SL noerr`nselect partition $($winP.PartitionNumber)`nremove letter=$WL noerr" | Out-File "$env:TEMP\elish-dp3.txt" -Encoding ascii
diskpart /s "$env:TEMP\elish-dp3.txt" | Out-Null
L '写入全部完成' 'Green'

# ---------- 7. 启动 Windows ----------
Write-Host ''
Write-Host '现在请【长按平板电源键约 10 秒】强制重启，让它回到安卓（U 盘模式只能这样退出）。' -ForegroundColor Yellow
Write-Host '脚本会自动等平板进安卓，然后进 fastboot 并启动 Windows。' -ForegroundColor Yellow
& (Join-Path $Tools 'boot.ps1') -WaitMinutes 10
L '首次开机会进入 Windows 设置（OOBE），装驱动后会自动重启一次。' 'Cyan'
L '每次 Windows 重启后平板都会回到安卓：那时双击「启动Windows.cmd」即可再进 Windows。' 'Cyan'
Read-Host '按回车退出' | Out-Null
