# Run on the tablet as root (Magisk / KernelSU / APatch):  adb push tablet-ums.sh /data/local/tmp/ ; adb shell "su -c 'nohup sh /data/local/tmp/tablet-ums.sh >/dev/null 2>&1 &'"
# Exposes the whole UFS LUN0 (/dev/block/sda, 4 KiB sectors) to the PC as a USB disk.  ONE SHOT, adb is dropped.
# 2026-12-12 lessons:
#  - system_server / the MIUI "USB 用途" popup switch to mtp,adb within seconds -> lock FIRST (sys.usb.configfs=0, no trigger)
#  - with configfs=0 (or soon after an unbind) adbd's ffs never becomes ready again, so a gadget that includes ffs.adb
#    cannot be bound -> USB dead.  So the gadget is mass_storage ONLY (no adb).  To undo anything: long-press power (reboot).
#  - SELinux blocks the kernel fsg thread (PC shows "bad block") -> live rule below.
G=/config/usb_gadget/g1
F=$G/functions/mass_storage.0/lun.0
L=/data/local/tmp/tablet-ums.log
{
echo "start $(date)"
svc power stayon true
R="allow kernel vendor_gpt_block_device blk_file { read write getattr open ioctl lock }"
if command -v magiskpolicy >/dev/null; then magiskpolicy --live "$R"; elif command -v ksud >/dev/null; then ksud sepolicy patch "$R"; elif command -v apd >/dev/null; then apd sepolicy patch "$R"; else setenforce 0; fi
if command -v resetprop >/dev/null; then resetprop -n sys.usb.configfs 0; else setprop sys.usb.configfs 0; fi
am force-stop com.android.settings
echo "" > $G/UDC
sleep 1
rm -f $G/configs/b.1/f1 $G/configs/b.1/f2 $G/configs/b.1/f3
echo 0 > $F/removable; echo 0 > $F/ro; echo 0 > $F/cdrom; echo 1 > $F/nofua
echo /dev/block/sda > $F/file
ln -s $G/functions/mass_storage.0 $G/configs/b.1/f1
echo 0x18d1 > $G/idVendor
echo 0x4ee3 > $G/idProduct
for i in 1 2 3 4 5 6 7 8 9 10; do
  echo a600000.dwc3 > $G/UDC 2>/dev/null
  [ "$(cat $G/UDC)" = "a600000.dwc3" ] && break
  sleep 1
done
echo "UDC=[$(cat $G/UDC)] tries=$i file=$(cat $F/file) configfs=$(getprop sys.usb.configfs) $(date)"
ls -l $G/configs/b.1 | grep ' f'
} > $L 2>&1
