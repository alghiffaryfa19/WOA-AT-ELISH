# Xiaomi Pad 5 Pro (elish, SM8250) Windows 11 ARM64 port

[中文](README.md) | English

This repository collects **the source code we wrote ourselves** during the port:
- UEFI changes and a power engine plug-in (PEP);
- the Adreno 650 GPU driver, both kernel mode and user mode;
- touch, Bluetooth and backlight drivers;
- flashing, install and debugging scripts;
- a bug list for the whole system.

> Usage: Android boots as usual. From a PC, start the UEFI temporarily with `fastboot boot`, then boot into Windows. **No boot or other partitions are ever flashed.**
> Installing Windows needs one partition table change: carve `esp` and `win` partitions out of userdata.

For the list of fixed and open issues, see [BUGS.en.md](BUGS.en.md).

## 2026-12-13 update: Windows 11 26300 + lgs3137's UEFI

The current setup is Windows 11 26300.9457, plus:
- the UEFI and driver repository from [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish);
- our GPU stack on top.

On this setup our driver drives the screen and the desktop is rendered on the GPU. The refresh rate is 120 Hz, and DWM reaches 100–120 fps when the screen content changes.

To get there we fixed these issues:

| Problem | Cause | Fix |
|---|---|---|
| DWM keeps crashing (`0xc00000fd`) once the GPU drives the display | Since 26100, DWM threads have smaller stacks. Four functions in the user-mode driver reserve 70–107 KB of stack on entry:<br>• `zink_create_vertex_state` (a whole `zink_context`)<br>• `Shader_tgsi_translate_ex` (`Shader_xlate`)<br>• `zink_descriptor_program_init` (bindings / entries arrays)<br>• turnip's `try_move_postdominator` (`loads[]`), inlined into `nir_opt_varyings` | These blocks are now heap-allocated; the function bodies are unchanged (see `gpu-mesa/`). The largest stack frame is now about 15 KB |
| Two monitors while the GPU drives the display | `ROOT\BasicDisplay` keeps scanning out too | `elish-gpu.ps1 display-on` also sets BasicDisplay's Start to 4 |
| Stuttering desktop, jumpy frame rate | The UEFI leaves the big CPU cores at their minimum clocks (gold 710 / prime 844 MHz), and nothing votes for memory bandwidth | Use `elish-clk/` (elishclk.sys):<br>• votes DDR from the display RSC (DdrVote 2 = highest level)<br>• sets EPSS to the top level (ClkCpu 1, prime 3187 MHz) |
| Frame rate capped at about 60 | Every Present waited for the GPU to finish the whole frame before flipping, so the CPU and GPU ran in series | F1 async flip (`DxgiFns.cpp`):<br>• a background thread receives the fence, waits for the GPU, then flips<br>• before the next frame starts, the previous flip is confirmed to have taken effect |

The one-click flashing scripts are in `flashpack-26300/`. They run on the PC and need a rooted Android on the tablet:
1. Check the Win11 ARM64 image and Android's `/dev/block/by-name/win` and `esp`.
2. Switch the tablet to USB mass storage, write Win11 with DISM, add drivers, and write the boot files with bcdboot.
3. At first logon, install-all installs the drivers and then runs `elish-post.ps1`. It turns on elishclk and the GPU display at 120 Hz, and puts the rotation tools in place.

The driver binaries, firmware and lgs3137's repository used for packaging are **not in this repository**. When packaging, put `elish-post.ps1` into his repo's `Install\` folder and call it at the end of `install-all.ps1`.

## Status (2026-12-13)

The author's tablet currently runs:
- **Windows 11 Pro 26300.9457**;
- **the UEFI and driver repository from [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish)**;
- **our GPU stack**.

On this setup Wi-Fi, Bluetooth, audio, sensors and the rest all work normally.

### Hardware support (quoted from lgs3137's repository)

This table is quoted from the README of lgs3137's repository (commit f3f69b6). Those drivers, firmware and sources live in **his repository**, not here. Only the GPU WDDM row has been changed to our current result.

| Hardware | Status | Driver / component | Approach |
|---|---|---|---|
| Platform power management (PEP) | ✅ | `01_elish-pep` (`ACPI\QCOM2519`) | Prebuilt QualcommPEP SM8250 package |
| Bluetooth | ✅ | `02_elish-pwr` + `htbtfw20.tlv` | Takes over the QUP0 SE6 GENI UART and attaches the `BthMini` bus |
| Wi-Fi (5 GHz / 2.4 GHz) | ✅ | `02_elish-pwr` + `03_WLAN_QCA6390` | Sets up power and the PCIe0 SMMU; ships a device-specific `bdwlan.elf` |
| Dual-cell fuel gauge and fast charging | ✅ | `04_elish-batt` | Reads the PM8150B over SPMI; 15–18 W SMB5 PPS fast charging with thermal current limiting |
| Backlight and power-key lock | ✅ | `05_elish-backlight` | Drives the KTZ8866 over QUP I2C; power key turns the screen off and on, linked to `Win+L` lock |
| Touch (250 Hz) | ✅ | `06_elish-touch` | Reads the NT36523 over the QUP0 SE4 GENI SPI and reports HID, with a watchdog |
| Official magnetic keyboard | ✅ | `07_elish-keyboard` | Pull-up on LPASS LPI GPIO 9, continuous polling and a KeepAlive handshake |
| 8 speakers and built-in microphones | ✅ | `08_elish-audio` | ADSP PAS boot + MI2S2 + 8× CS35L41 + WCD9380 |
| Accelerometer / gyroscope / magnetometer / ambient light | ✅ | `09_elish-sensors` | SLPI PAS + FastRPC + QMI SSC, exposed as Windows HID sensors |
| BeiDou / GPS | ✅ | `10_elish-gps` | QUP0 SE5 GENI UART → `COMx` (off by default) |
| USB-C automatic 5 V OTG power | ✅ | `11_elish-otg` | Polls the PM8150B Type-C status and switches OTG automatically |
| Flash LED / torch | ✅ | `12_elish-torch` | Drives the PM8150L flash LED over SPMI |
| USB peripherals and tethering | ✅ | `13_elish-usb-inbox` | Inbox INFs bind hubs, USB drives, HID, RNDIS / NCM |
| No warnings in Device Manager | ✅ | `14_elish-null` | Null driver for 45 unused ACPI IDs |
| PM8150 hardware RTC time sync | ✅ | `15_elish-rtc` | Reads the PM8150 RTC at boot and corrects the system time |
| Adreno 650 power-up check | ✅ | `16_elish-gpu` | Independent power-up, GMU clock, SMMU and zap authentication check |
| **Adreno 650 WDDM 2.0 (display + render)** | ✅ **this repo** | `17_elish-rgpu` (`gpu-kmd/`, `gpu-mesa/`) | lgs3137's table still lists this as "debugging, UMD stack overflow to be fixed". We fixed the stack overflow; the GPU now drives the display (120 Hz) and DWM renders on the GPU. See the previous section |
| Side fingerprint (Goodix GF3626) | ⏸ on hold | — | Needs TrustZone QSEECom and a closed-source TA, plus a Windows Hello adapter |
| Front and rear cameras | ❌ | — | Windows ARM64 lacks an SM8250 CamSS / ISP driver framework |

For known limitations and notes on each module, see [Platform/Drivers/README.md](https://github.com/lgs3137/windows_oem_xiaomi_elish/blob/main/Platform/Drivers/README.md) in lgs3137's repository.

### What this repository covers

| Part | Status | Source |
|---|---|---|
| GPU display | ✅ Our KMD drives the screen at 120 Hz with BasicDisplay disabled. DWM reaches 100–120 fps when the content changes | `gpu-kmd/`, `gpu-mesa/` |
| GPU rendering | ✅ DWM and D3D10 / D3D11 in x64 and ARM64 programs run on the Adreno 650. Vulkan (turnip) works; D3D12 uses vkd3d-proton in the application folder. Task Manager shows the GPU | `gpu-kmd/`, `gpu-mesa/` |
| CPU / memory clocks | ✅ elishclk raises the CPU to the top level (prime 3187 MHz) and votes DDR to the highest level. lgs3137's UEFI leaves the big cores at their minimum clocks, so this is required for the GPU display | `elish-clk/` |
| One-click flashing | ✅ `flashpack-26300` runs on the PC, needs a rooted Android, and switches the tablet to USB mass storage. Verified step by step on the author's tablet, and the dry run ("check only") passes; the full one-shot flow has not been run on another tablet yet | `flashpack-26300/` |
| Boot | ✅ The PC starts the UEFI temporarily with `fastboot boot`; no boot partition is flashed. After Windows restarts the tablet returns to Android, and needs another `fastboot boot` | `flashpack-26300/boot.ps1` |
| Screen orientation | ✅ Landscape works (confirmed on the device). Settings has no orientation option, so switch with the tools in `C:\elish\rot\` (landscape / landscape flipped / portrait). The switch is not saved and reverts to portrait after a reboot | `flashpack-26300/rot/` |

### Earlier setup (22621 + our own UEFI)

Before 2026-12-12 the author used Windows 11 22621 with our own complete stack:
- a UEFI based on Renegade edk2-msm (`uefi/`);
- our own SM8250 PEP (`pep/`);
- our touch (`touch/`), Bluetooth (`elishbt`, `bluetooth/`) and backlight (`elishbl`, `backlight/`) drivers.

These sources stay in this repository. The issues and findings from that time are in [BUGS.en.md](BUGS.en.md).

## GPU software stack

```
App / DWM ──D3D10/11──> elishumd.dll (ARM64X forwarder: _arm64 native / _x64 for emulated x64 programs)
                          = Mesa d3d10umd + zink
                             └─Vulkan─> turnip (Mesa freedreno), with a new WDDM backend tu_knl_wddm.cc
                                         └─D3DKMT─> elishrgpu.sys (our WDDM 2.0 kernel driver: display + render)
                                                      └─> Adreno 650 (powered up, GMU started, SQE / zap loaded)
```

- DXVK and vkd3d-proton are used from the application folder, not through the system's automatic path.
- There is no system D3D9 / D3D12 user-mode driver yet, and 32-bit programs are not supported. See BUGS.en.md.

## Directories

| Directory | Contents |
|---|---|
| `uefi/edk2-msm/` | Files we added to the edk2-msm tree, all named `Elish*`:<br>• `ElishUsbImages.h`: fastboot extensions such as boot-esp / stage / ramdisk / get_staged / sosi / arg<br>• `ElishPcie.h`: PCIe0 and SMMU setup<br>• `ElishBtUart.h`, `ElishNt36Spi.h`, `ElishPmic.h` and other probes<br>• plus `elish.dsc` / `elish.fdf.inc` |
| `uefi/gpuv13/` | gpuv13's `ElishUsbImages.h` and the script that generates it: parses SMEM itself, fills in SOSI, and adds pick / put-pe / boot-pe |
| `pep/` | Our PEP `qcpep8250.sys` (KMDF), bound to `ACPI\QCOM2519`, with GMU boot, HFI, CP start and GPU SMMU |
| `gpu-kmd/` | Full source of the WDDM kernel driver `elishrgpu.sys` (display, render, GMU / CP / SMMU boot) and its INF. Firmware is read from `System32\drivers\elish-gpu\` |
| `gpu-mesa/` | Modified Mesa 26.2.7 files (MIT, same paths as upstream), the ARM64X forwarder DLL and build configs |
| `gpu-flash-package/` | Standalone GPU driver install package (uses a friend's UEFI); see the README in that folder |
| `flashpack-26300/` | One-click flashing scripts for 26300 (PC side + rooted Android + USB mass storage), `elish-post.ps1`, rotation tools `rot/` |
| `elish-clk/` | `elishclk.sys`: DDR vote (via the display RSC's TCS) and CPU EPSS clock control |
| `touch/` | NT36523 touch driver, modified from MIT-licensed open-source touch drivers |
| `bluetooth/` | `elishbt.sys`: UART HCI transport driver for the QCA6390 |
| `backlight/` | `elishbl.sys` and `brightness.c` (brightness slider) |
| `tools/winpe/` | Builds the WinPE RAM disk (GPT + FAT), plus scripts that edit the BCD and registry offline |
| `tools/dualboot/` | Partition splitting `gptsplit`, the one-click installer, WinPE jobs (agent / jobs), and touch / Bluetooth / Wi-Fi install and diagnostic scripts |

## Not in this repository

You need to supply these yourself to build or flash:
- Qualcomm / Xiaomi / Microsoft files, for personal use only:
  - GPU firmware and Wi-Fi / Bluetooth firmware;
  - Qualcomm Windows driver packages;
  - stock DTB and ACPI tables (the DSDT is based on public material from other SM8250 devices, modified for elish);
  - WinPE / Windows images.
- Built binaries: UEFI images, driver `.sys` files, DLLs and RAM disks.
- Test-signing certificates and private keys. The drivers are signed with a self-made test certificate, so test signing must be on in Windows.
- Local paths in the scripts are written as `<ROOT>` (the original work folder) or `D:\win11arm\...`; change them to your own paths before use.

## Credits / original authors

This port uses or draws on the work of these projects and authors:

| Project / author | Used for |
|---|---|
| [Renegade Project / edk2-msm](https://github.com/edk2-porting/edk2-msm) | Base UEFI source tree (BSD-2-Clause) |
| A friend's elish UEFI (v182 / v183) | The fgpu UEFI in the GPU install package: memory detection, ESP lookup, USB fixes |
| [lgs3137/windows_oem_xiaomi_elish](https://github.com/lgs3137/windows_oem_xiaomi_elish) | The UEFI (Mu-Silicium), driver repository and install-all for the 26300 setup |
| [Mesa](https://gitlab.freedesktop.org/mesa/mesa) (freedreno / turnip, zink, d3d10umd) | Base of the GPU user-mode driver and Vulkan driver (MIT) |
| Gustave Monce, [theR4K/SynapticsTouch](https://github.com/theR4K/SynapticsTouch), Bingxing Wang | Base of the touch driver (MIT) |
| [DXVK](https://github.com/doitsujin/dxvk) | D3D8–11 to Vulkan (zlib) |
| [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton) | D3D12 to Vulkan (LGPL-2.1) |
| [Khronos Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) | Vulkan loader (Apache-2.0) |
| [utmapp/viogpu-wddm](https://github.com/utmapp/viogpu-wddm) | Reference for the ARM64X user-mode driver approach |
| SM8250 ACPI material from the Silicium project | DSDT reference (used locally only, not in this repository) |
| Linux kernel (msm/adreno, btqca, pcie-qcom, arm-smmu, gcc-sm8250, etc.) | Reference for hardware init sequences |

## License

- The original work in this repository (GPU KMD, elishclk, PEP, our UEFI drivers, scripts, docs) is licensed under [GPL-3.0-or-later](LICENSE), Copyright © 2026 sjkxciuciu. Ports and modifications are welcome; if you distribute a modified version or binaries, they must also be released under the GPL with the copyright notice kept.
- Files from upstream projects keep their original licenses: Mesa and the touch driver are MIT, edk2 / edk2-msm is BSD-2-Clause-Patent. Our changes to files inside the Mesa tree stay under Mesa's MIT license so they can go upstream.
- GPU firmware and Qualcomm / Xiaomi / Microsoft drivers are not in this repository and are not covered by the license.
