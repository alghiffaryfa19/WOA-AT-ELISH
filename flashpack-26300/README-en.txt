elish one-click flashing package (Xiaomi Pad 5 Pro WiFi / elish)
================================================================
(English version of 使用说明.txt. Only the scripts are in this public repository;
 the full package also contains lgs3137's driver repository, our GPU drivers and firmware.)

The full package contains:
- lgs3137's driver repository;
- our GPU drivers: D3D11/Vulkan, GPU display at 120 Hz, the DWM stack overflow fix, F1 async flip;
- elishclk: CPU at full clocks, memory bandwidth at max;
- rotation tools.
Windows 11 itself is not included.

What you need
  1. PC: Windows 10/11 x64, able to run as administrator, at least 1 GB free (for logs and the ESP backup).
  2. Tablet: Android rooted (Magisk / KernelSU / APatch), USB debugging on and this PC authorised.
  3. Windows partitions already created per the guide: /dev/block/by-name/win (>= 60 GB) and /dev/block/by-name/esp.
  4. A Windows 11 ARM64 image (.iso / .wim / .esd) in the "把Win11放这里" (put Win11 here) folder.
     The script picks the Pro edition automatically and checks that the image is ARM64.

Steps
  1. Put the Win11 image into "把Win11放这里".
  2. Boot the tablet into Android and connect it to the PC with a USB cable.
  3. (Optional) Double-click "只检查不写入.cmd" (check only): checks the image, root and partitions, writes nothing.
  4. Double-click "一键刷机.cmd" (one-click flash), click "Yes" in the UAC prompt, read the notes and type YES.
     - The tablet becomes a USB drive for the PC (the tablet screen does not change) and adb disconnects. This is expected.
     - The script then formats the win partition, writes Win11, adds drivers and writes the boot files.
       This takes about 20-40 minutes; do not unplug the cable.
     - The old files on the esp partition are backed up first to backup\esp-<time>.
  5. When asked to "hold the power key", hold the tablet's power key for about 10 seconds to force a restart.
     The script waits for Android, switches to fastboot and boots Windows.
     The UEFI is only started with fastboot boot, never flashed.
  6. First boot: go through Windows setup (OOBE). After logon, all drivers are installed automatically
     (install-all + elish-post) and the tablet restarts.

Booting Windows later
  After Windows on the tablet restarts or shuts down, the tablet returns to Android.
  Connect it to the PC and double-click "启动Windows.cmd" (start Windows).

After installing
  - GPU display at 120 Hz, full CPU clocks and max memory take effect on the second boot
    (after install-all's automatic restart).
  - Landscape: run C:\elish\rot\B-横屏.cmd (landscape). There are also C-横屏反向 (landscape flipped)
    and D-竖屏 (portrait). The setting is not saved and reverts to portrait after a reboot.
  - Memory level: double-click C:\elish\d3\ddr-*.reg to switch.
  - Logs: on the PC in the logs\ folder; on the tablet C:\elish\elish-post.log and C:\elish\umdgate.log.

Notes
  - The full package contains Qualcomm, Xiaomi and Microsoft files and GPU firmware.
    For personal use only; do not upload them publicly.
  - Only the win and esp partitions are touched. Back up your GPT and important data before flashing.
