Xiaomi Pad 5 Pro (elish) Windows GPU driver install package (a friend's UEFI + ACPI tables for the GPU)
(English version of 说明.txt)

For: tablets that already have Windows installed (it need not have been installed with the one-click installer).
No partitions are flashed and Android data is not touched.
Keep the USB cable connected the whole time. Extract the whole archive to a folder before running anything.

What is inside
- uefi\boot-elish-fgpu.img: the friend's UEFI (v182 memory detection + v183 ESP lookup), with ACPI tables
  that include PEP0 / GPU0. It is only started with fastboot boot.
  Note: it only recognises the ESP on the friend's tablet (partition 35); on other tablets it will not find Windows.
- winpe\gpu.img: the installer (WinPE), which installs the GPU drivers into Windows.
- GPU drivers: the PEP power driver (v0.36), the Adreno 650 display driver elishrgpu, the D3D user-mode driver,
  Vulkan (turnip), DXVK, vkd3d-proton (including x64 builds), and the GPU firmware.

Installing (first time)
1. Boot the tablet into Android (USB debugging on and this PC allowed), or into fastboot
   (hold power + volume down), and connect it to the PC.
2. Double-click "刷入GPU.cmd" (install GPU) and choose 1.
3. When the screen shows "DONE" and "agent finished", hold power + volume down for 10-15 seconds to enter
   fastboot. The script continues automatically and collects the logs.
4. When the script asks whether to boot Windows, type y. Wait 5 minutes on the first boot;
   "GPU安装结果.txt" (GPU install result) appears on the desktop.
5. Do what it says: hold the power key for 10-15 seconds to shut down (do not use Restart), then double-click
   "进入Windows.cmd" (enter Windows) to boot.
   This time the display is handed to the Adreno, and the GPU shows in Task Manager → Performance.

Booting Windows later
- Only use "进入Windows.cmd" (it uses the fgpu UEFI). Shut down and return to Android by holding the power key;
  do not use Restart (the GPU needs a cold boot to be stable).

If something goes wrong
- Black screen after choosing 1: hold power to return to Android, run "刷入GPU.cmd" and choose 2
  (the display stays on basic display; the GPU only renders).
- To switch back to the original UEFI: first run "刷入GPU.cmd" and choose 3 to turn off the GPU driver;
  otherwise booting with the original UEFI may hang.
- Choose 4 to only read the logs. The logs are in the logs folder; send them to the author.
  If the screen shows STOP, take a photo of those lines.
- Before every change, the installer backs up the registry (SYSTEM, SOFTWARE) and the BCD to
  C:\elish\gpu-backup\<number>\.

Notes
- Windows test signing is turned on ("Test Mode" appears in the bottom-right corner of the desktop).
- This GPU driver set has only been tested on the author's 8 GB tablet (Windows 11 22621);
  other Windows versions are not guaranteed to work.
- The Qualcomm / Xiaomi drivers and firmware inside are for personal use only.
