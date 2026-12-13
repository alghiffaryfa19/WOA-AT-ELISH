# Bug list

[中文](BUGS.md) | English

This list has two parts: **fixed issues** and **open / known issues**, grouped by module. Version numbers in parentheses match the author's development log.

---

## 2026-12-13: Windows 11 26300 + lgs3137's UEFI

Fixed:
1. **DWM keeps crashing once the GPU display is on (0xc00000fd, `__chkstk`)**
   - Cause: on 26100 and later, DWM threads have smaller stacks. Four functions in zink / d3d10umd / turnip need 70–107 KB of stack.
   - Fix: these large blocks are now heap-allocated.
2. **Two monitors**: BasicDisplay and our KMD were both scanning out. Turning on the GPU display now also disables BasicDisplay (Start=4).
3. **Stuttering desktop, frame rate jumping between 10 and 58**
   - Cause: this UEFI never raises the CPU clocks; gold stays at 710 MHz and prime at 844 MHz. Nothing votes for DDR bandwidth either.
   - Fix: elishclk votes DDR to the highest level and sets EPSS to the top level.
4. **Frame rate capped at about 60**
   - Cause: every Present waited synchronously for the GPU to finish.
   - Fix: F1 async flip. A background thread waits for the fence, then flips.
5. **Risk from the KMD reading private dxgkrnl structures**
   - Removed the reads of private FDO offsets in the isr-sync / start logs.
   - The firmware path is now `System32\drivers\elish-gpu\`.
6. **Landscape**: the driver reports 0/90/180/270, and the tools in `flashpack-26300/rot/` (ChangeDisplaySettingsEx) switch orientation. Landscape is confirmed working on the device.

Open:
1. Settings → Display orientation still has no orientation option, so the rot tools are the only way to switch. The switch is not saved and reverts to portrait after a reboot.
2. About 3 minutes after boot, the DDR vote drops from level 2 back to level 1 although the registry is unchanged. Still under investigation.
3. When Windows on the tablet restarts, the tablet returns to Android, so the UEFI must be started again from the PC with `fastboot boot` every time.

---

## Part 1: Fixed issues

### Boot / UEFI

1. **A switch macro had the same name as a struct type, so the generated code was wrong** (v153, v154): the macro replaced the type name. Switch macros now always get their own names.
2. **WinPE reports 0xc0000225, winload.efi not found**: after updating the WIM with wimlib, its Boot Index went back to 0. Every update now re-exports the WIM and sets `--boot`.
3. **`wpeutil reboot` in WinPE causes a bugcheck**: the screen now tells the user to hold the power key instead.
4. **Replacing only the compiled DSDT.aml has no effect**: the build script recompiles the DSDT from the asl source every time. Either upload the asl, or use a ready aml and build without `--acpi`.
5. **WinPE stuck on the spinner with the full DSDT** (the Windows desktop works): WinPE now boots with a small-DSDT UEFI (pe14 / pe16); the full DSDT is only used for Windows.
6. **Our trimmed WinPE froze on the first screen**: trimming had removed `\Windows\Boot`. Restoring it fixed the problem.

### One-click installer / WinPE scripts

7. **Round 1 immediately showed "arg.env tried to reference a token that does not exist"; the installer had never run through**: `call` does not run a `.env` file as a batch file. The scripts now generate `arg.cmd` / `gpt.cmd` and `call` those.
8. **Lost chunk files** (only part3 left on W:): the cache was not flushed to disk at the end of each round, so a long-press power-off lost the files just written. Each round now ends with `fsutil volume dismount W:` / `S:`.
9. **Only the first line of a job result came back**: again the esp (FAT) cache was not flushed. Jobs now end with `fsutil volume dismount S:`.
10. **DISM `/Add-Driver` fails with 0x80004002 in this WinPE**: drivers are now bound by writing the registry offline (service, Enum and Class keys).
11. **pnputil fails to install drivers**: the tablet has no RTC, the system clock was stuck in 2022, and the test certificate was not yet valid. A one-time service now sets the clock to the current day first.
12. **WinPE image does not fit ("PE IMAGE BAD")**: the user-mode driver with debug symbols was 68 MB. Builds are now always run through `llvm-strip --strip-debug` (about 13.5 MB); the unstripped build is kept separately.
13. **Wi-Fi ETL logs lost when collecting logs**: the archive exceeded the 32 MB upload limit. ETL files now go first.

### Touch

14. Touch stops working after a while: added a watchdog that resets the controller when it stops responding (v7).

### Bluetooth (elishbt)

15. **No response to HCI_Reset**: the NVM patch changed the wrong tag. The tag to change is 17 (EDL_TAG_ID_HCI); it had been changed to tag 2 (v3).
16. **GET_VERSION sent before BthMini started got stuck**: the PDO queue was power-managed. It is now not power-managed (v4).
17. **Bluetooth adapter fails with a timeout after 4 seconds**: HCI events were handed to requests that read ACL data. Events and ACL are now split into two queues by `BTHX_HCI_PACKET_TYPE` in the READ_HCI input buffer (v11), and Bluetooth works.
18. Capabilities now declare `ScoSupportHCIBypass`, and QCA IBS wake bytes (FD / FC / FE) are handled (v5, v6).

### Backlight (elishbl)

19. **Device Manager code 31 (STATUS_INVALID_SECURITY_DESCR)**: a device object with an SDDL must have a name. Added `WdfDeviceInitAssignName`.
20. Release builds turn off the USB debugging IOCTL (`ELISH_USB_DIAG` is not defined by default).

### Power management (PEP)

**We first tried the Qualcomm PEP route and later gave it up.** Issues fixed along the way:
21. The hardware ID returned by PEPH said `DEV_05xx` and did not match the device ID, giving 0xC000000E.
22. The resource table used AML VarPackage, but the driver only accepts Package.
23. The display RSC has only 2 TCSes while the driver requires 4, so it asserted and bugchecked.
24. cmd-db was missing 9 power rails.

It finally got stuck on clock init and whole-system freezes, so we wrote our own PEP. **Issues fixed in our PEP (v0.1 → v0.36):**
25. Ringing the HFI doorbell reset the whole system (v0.25–v0.28): fixed after finding the root cause; v0.29 got the first reply from the GMU.
26. No reply to CORE_FW_START (v0.30–v0.31): decoded the GMU log; after the fix the whole HFI boot sequence got replies (v0.32).
27. Bugcheck when writing the SECVID registers (v0.34): after the fix the CP executed our first command (v0.35).
28. The CP consumed 2D fill commands but did not write a single pixel (v0.36–v0.40): debugged step by step, loading the zap shader along the way; v0.41 rendered for the first time.

### GPU kernel driver (elishrgpu)

29. **Whole-system reset about 1 second after pnputil install** (W1) and **bugcheck at boot** (W1c–W1e): causes found in the logs and fixed (W1f).
30. **Code 43** (W1f, W2b): analysing dxgkrnl revealed the missing callbacks and capabilities, which were added.
31. **Bugcheck VIDEO_SCHEDULER_INTERNAL_ERROR (0x119) after 2–3 minutes**: `DxgkCbSynchronizeExecution` never called our routine, so command completion was not reported. After the fix (W2b6), all 301 user-mode fills were correct (W2b7).
32. **GPU address translation fault** (W2b6): fixed the page table mappings.
33. **Bugcheck at boot / desktop** (W1j / W1k): root cause found by offline analysis, fixed in W1l.

### GPU user-mode driver (Mesa d3d10umd + zink + turnip)

34. **DWM rejects a driver that supports only 11.0**: DWM requires feature level 11_1 (D1b-2d).
35. A vertex buffer was used after being freed (D1b-2e).
36. **DWM never used our GPU**: elishumd.dll had no version resource (D1b-2f), and our process allow-list blocked `dxgiadaptercache.exe` (D1b-2g).
37. **DWM exits at CloseAdapter and the desktop goes black**: the screen is now kept for system processes (D1b-3d); after that DWM runs stably.
38. zink's `curr_program` issue and the SAMPLE instruction family in tgsi_to_nir (D1b-3f, D1b-4h).
39. **Corrupted desktop**: a race in submission order. After rounds of debugging from D1b-6x to 6z9, the desktop is free of corruption and smooth (54–57 fps when idle).
40. **Dropped frames under load**: turnip waited for the GPU on every submit. Submits are now async (6z10) and DWM's Flush no longer waits (6z11), raising the busy frame rate from about 31 fps to 44–49 fps.
41. **Tearing**: synchronising on the scan position, double-buffered flips (DPU flip), and GPU cache invalidation (D1b-6a–6c).
42. **x64 programs cannot use the GPU**: the x64 Vulkan loader skips a json with the same name as an existing manifest (`elish_icd.json`), so it was renamed `elish_icd_x64.json` (S1c). After that the x64 system D3D11 test passed all 51 cases.
43. **The ARM64X forwarder DLL was not ARM64X after linking**: lld-link `/noentry` alone lacks `_load_config_used`. It is now linked with clang and `-Wl,-m,arm64xpe`.

### GPU driver install package (gpu-flash-package)

44. The pre-check called `getvar boot-esp`, which boots straight into Windows: removed that pre-check.
45. The STOP check was case-insensitive and matched "STOPPED" in normal logs: now a case-sensitive `-cmatch 'STOP:'`.
46. Windows installed without the one-click installer could not be found by partition name: if the name lookup fails, all partitions on disk 0 are tried.
47. The GPU driver started before the PEP was running: the installer now checks that the PEP is bound and has written a log this boot before installing the GPU driver.
48. The PEP device instance did not match the one written offline: the binding is copied to the real instance key automatically and installed on the next boot.
49. The friend's UEFI source lacked `ElishBootTrace.h`: replaced with an empty stub.

---

## Part 2: Open / known issues

### System

1. ~~**USB (Type-C) does not work**~~: **fixed on 2026-12-11**. The UEFI did not set up an SMMU SMR for SID 0, so the controller's DMA was blocked as soon as it started and the bus hung. With that added, host mode works and USB drives can be read. The 26300 setup uses lgs3137's USB drivers, which also work.
2. **No audio** (only for 22621 + our own drivers): needs ADSP firmware loading and the full Qualcomm audio driver stack. In the 26300 setup, lgs3137's `08_elish-audio` already plays sound.
3. **No camera** (in either setup).
4. **Cold boot required**: the GPU's GMU only starts from a cold boot. Hold the power key to shut down or return to Android; do not use "Restart".
5. **Test signing required**: all drivers are signed with a self-made test certificate, so Windows shows "Test Mode".
6. **The tablet has no RTC** (only for 22621 + our own drivers): the system time may be wrong after each boot, and certificate checks fail unless the time is synced online. In the 26300 setup, lgs3137's `15_elish-rtc` reads the PM8150 RTC at boot to set the time.

### Install / boot

7. **The 6 / 12 / 16 GB UEFIs have not been tested on real devices**: their memory layout was derived from the 8 GB one.
8. **A friend's 12 GB tablet hangs on the first spinner frame in WinPE**:
   - Ruled out: the UFS path, single-core boot, memory version.
   - Cause unknown; the different base firmware is the main suspect.
9. Booting WinPE with gpuv12 and later UEFIs that carry the full DSDT hangs, so WinPE has to use a small-DSDT UEFI.
10. After the install job finishes, WinPE sometimes does not return to Android by itself (in the 6z10 and 6z11 runs). Cause not investigated.
11. The debugging job scripts hard-code partition offsets, so on another device or after repartitioning they stop at STOP (nothing is written).

### Wi-Fi

12. **2.4 GHz is 20–40 percentage points weaker than on a PC and comes and goes; some strong networks never show up.** 5 GHz is fine.
    - Ruled out: channel, region code, DFS.
    - Xiaomi's stock firmware (W12) behaves the same.
    - Suspects: the 2.4 GHz antenna / RF path, board data (BDF), Bluetooth / Wi-Fi coexistence.
    - W13 (PEP v0.37 puts the QCA6390 RF rails into high-power mode) is built but not tested.
13. 5 GHz speed was once only about 200 KB/s and has not been re-tested systematically.

### Touch

14. There was a report of touch stopping about 5 minutes after boot (2026-10-29); cause not found.

### GPU

15. **No system driver for D3D9 or D3D12**: D3D12 only works through vkd3d-proton in the application folder.
16. **No 32-bit programs**: there is no x86 user-mode driver.
17. **Vulkan programs that go through System32\vulkan-1.dll do not get the GPU**: that loader is ARM64 only; it needs an ARM64X forwarder.
18. turnip still needs `TU_DEBUG=sysmem,noubwc,nolrz`: GMEM, UBWC and LRZ are all off, so performance is not fully used.
19. Fixed per-frame cost: about 3.7 ms for the GDI mirror, and about 4.2 ms for the full-screen blit plus wait.
20. The GPU driver was developed only on Windows 11 22621 and depends on internal details of its dxgkrnl. (The 26300 setup now works as well; see the top section.)

### GPU driver install package

21. Not yet fully tested on any tablet; the fresh-install flow can only be verified on the friend's tablet.
22. The fgpu UEFI always treats partition 35 as the ESP, so on another tablet it cannot find Windows.
23. If the driver store contains Qualcomm's qcdx / qcpep, they may bind to the newly appearing GPU0 / PEP0 first.
24. A fresh install needs two boots (three if the PEP instance does not match).
25. Before switching back to the original UEFI, turn off the GPU driver first (menu 3); otherwise the GPU driver starts without power.
26. `gpufix.ps1` sets the clock to 2026-12-06 if it finds the system time is earlier than that.
27. Every run creates a new backup in `C:\elish\gpu-backup\`; old ones are never cleaned up.
28. The fgpu UEFI's `boot-trace` diagnostic command prints nothing (it uses the empty stub).
