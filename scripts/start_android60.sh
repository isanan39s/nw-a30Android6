#!/bin/sh
set -e

BB=/xbin/busybox
SRC=/contents_ext/android60
ROOT=/tmp/a60

# 1. Stop Walkman services first (hagoromo1 watchdog & services holding /contents)
echo "[*] Stopping Walkman services..."
if [ -x /system/vendor/sony/bin/hagodaemons.sh ]; then
    /system/vendor/sony/bin/hagodaemons.sh stop || true
fi
stop wampy 2>/dev/null || true
stop pstserver 2>/dev/null || true
$BB killall mtkbt 2>/dev/null || true
sleep 1

# 2. Clean up previous container mounts (/tmp/a60 and /tmp/a44) if any
for p in $($BB pidof init 2>/dev/null); do
    if [ "$p" != "1" ]; then
        kill -9 "$p" 2>/dev/null || true
    fi
done
sleep 1
for OLD_ROOT in "$ROOT" /tmp/a44; do
    if $BB mountpoint -q "$OLD_ROOT"; then
        echo "[*] Cleaning up previous mount at $OLD_ROOT..."
        $BB umount -l "$OLD_ROOT/data/media/0" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/storage/sdcard" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/dev/pts" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/dev" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/cache" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/data" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT/system" 2>/dev/null || true
        $BB umount -l "$OLD_ROOT" 2>/dev/null || true
    fi
done
sleep 1
$BB losetup -d /dev/block/loop0 2>/dev/null || true
$BB losetup -d /dev/block/loop1 2>/dev/null || true

# 3. Release USB mass storage LUNs (lun0=/contents, lun1=/contents_ext) and mount /contents_ext
for LUN in /sys/devices/virtual/android_usb/android0/f_mass_storage/lun/file \
           /sys/devices/virtual/android_usb/android0/f_mass_storage/lun1/file; do
    if [ -f "$LUN" ] && [ -n "$(cat "$LUN")" ]; then
        echo "[*] Releasing USB mass storage LUN ($LUN)..."
        echo "" > "$LUN"
        sleep 1
    fi
done
if ! $BB mountpoint -q /contents_ext; then
    echo "[*] Mounting /contents_ext (exFAT, /dev/block/mmcblk1p1)..."
    mkdir -p /contents_ext
    /system/bin/mount.exfat /dev/block/mmcblk1p1 /contents_ext
    sleep 1
fi

for f in system.img userdata.img rootfs.tar ns_chroot; do
    if [ ! -f "$SRC/$f" ]; then
        echo "ERROR: Missing $SRC/$f"
        exit 1
    fi
done

# 4. Prepare container rootfs in tmpfs
echo "[*] Preparing container rootfs at $ROOT..."
mkdir -p "$ROOT"
$BB mount -t tmpfs -o size=8m,mode=0755 tmpfs "$ROOT"
$BB tar -xf "$SRC/rootfs.tar" -C "$ROOT"

# 5. Loop-mount system.img (ro) and userdata.img (rw, persistent /data)
echo "[*] Loop-mounting system.img and userdata.img (persistent /data)..."
mkdir -p "$ROOT/system" "$ROOT/data" "$ROOT/cache" "$ROOT/dev" "$ROOT/proc" "$ROOT/sys" "$ROOT/storage/sdcard"
$BB losetup /dev/block/loop0 "$SRC/system.img"
$BB mount -t ext4 -o ro,noatime /dev/block/loop0 "$ROOT/system"

$BB losetup /dev/block/loop1 "$SRC/userdata.img"
$BB mount -t ext4 -o rw,noatime /dev/block/loop1 "$ROOT/data"

$BB mount -t tmpfs -o size=16m,mode=0770 tmpfs "$ROOT/cache"

# 6. Persistent /sdcard backed directly by /contents_ext (116GB exFAT)
#    Android 6.0 FUSE (/system/bin/sdcard) exposes /data/media/0 as /storage/emulated/0 (/sdcard)
#    Place .nomedia in android60/ so MediaScanner ignores image files
touch "$SRC/.nomedia" 2>/dev/null || true
mkdir -p "$ROOT/data/media/0"
$BB mount --bind /contents_ext "$ROOT/data/media/0"

# 7. Copy launcher binary to /tmp (since /contents is noexec)
cp "$SRC/ns_chroot" /tmp/ns_chroot
chmod 0755 /tmp/ns_chroot
if [ -f "$SRC/rebootmenu" ]; then
    cp "$SRC/rebootmenu" /tmp/rebootmenu
    chmod 0755 /tmp/rebootmenu
fi
if [ -f "$SRC/a60rebooter.sh" ]; then
    cp "$SRC/a60rebooter.sh" /tmp/a60rebooter.sh
    chmod 0755 /tmp/a60rebooter.sh
fi

# 8. Acquire wakelock and ensure screen backlight is on
if [ -w /sys/power/wake_lock ]; then
    echo "a60_awake" > /sys/power/wake_lock 2>/dev/null || true
fi
if [ -w /sys/class/graphics/fb0/blank ]; then
    echo 0 > /sys/class/graphics/fb0/blank 2>/dev/null || true
fi
if [ -w /sys/class/leds/lcd-backlight/brightness ]; then
    echo 200 > /sys/class/leds/lcd-backlight/brightness || true
fi

echo "[*] Launching Android 6.0 /init in isolated PID+Mount namespace..."
/tmp/ns_chroot "$ROOT" /init >/tmp/a60_init.log 2>&1 </dev/null &
if [ -x /tmp/a60rebooter.sh ]; then
    nohup sh /tmp/a60rebooter.sh > /tmp/hoge.log 2>&1 < /dev/null &
fi
