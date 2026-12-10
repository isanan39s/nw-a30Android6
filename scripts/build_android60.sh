#!/usr/bin/env bash
set -euo pipefail

ROOT="/home/sou/git/nw-a30Android4.4/android60"
A44="/home/sou/git/nw-a30Android4.4/android44"
SRC="${ROOT}/work/extracted/armeabi-v7a"
RAMDISK="${ROOT}/work/ramdisk"
OUT="${ROOT}/out"
STAGE="${ROOT}/work/rootfs_stage"

rm -rf "${OUT}" "${STAGE}"
mkdir -p "${OUT}" "${STAGE}"

echo "[1/4] Preparing patched system.img ..."
cp "${SRC}/system.img" "${OUT}/system.img"

cat > "${ROOT}/work/egl.cfg" << 'EOF'
0 0 android
0 1 mali
EOF

sed 's/^ro\.kernel\.android\.checkjni=1/ro.kernel.android.checkjni=0/' "${SRC}/build.prop" > "${ROOT}/work/build.prop"
cat >> "${ROOT}/work/build.prop" << 'EOF'

# --- NW-A30 Android 6.0 Container Overrides (Mali-450 HW GPU, 512MB RAM) ---
ro.config.low_ram=true
ro.sf.lcd_density=213
ro.kernel.qemu=0
debug.sf.hw=1
debug.egl.hw=1
ro.opengles.version=131072
ro.zygote.disable_gl_preload=true
ro.hardware=icx
qemu.hw.mainkeys=0
persist.sys.timezone=Asia/Tokyo

# ART / Dalvik memory optimization (512MB RAM profile)
dalvik.vm.checkjni=false
dalvik.vm.heapstartsize=5m
dalvik.vm.heapgrowthlimit=48m
dalvik.vm.heapsize=128m
dalvik.vm.heaptargetutilization=0.75
dalvik.vm.heapminfree=512k
dalvik.vm.heapmaxfree=2m
dalvik.vm.dex2oat-Xms=32m
dalvik.vm.dex2oat-Xmx=128m
dalvik.vm.image-dex2oat-Xms=32m
dalvik.vm.image-dex2oat-Xmx=64m
dalvik.vm.dex2oat-threads=1
dalvik.vm.boot-dex2oat-threads=2
dalvik.vm.dex2oat-filter=space

# HWUI / GPU cache reduction (480x800, 512MB)
ro.hwui.texture_cache_size=18
ro.hwui.layer_cache_size=12
ro.hwui.r_buffer_cache_size=2
ro.hwui.path_cache_size=4
ro.hwui.gradient_cache_size=0.5
ro.hwui.drop_shadow_cache_size=2
ro.hwui.text_small_cache_width=1024
ro.hwui.text_small_cache_height=512
config.disable_atlas=true

# Background limit & disable cellular/GPS (keep BT PAN networking)
ro.sys.fw.bg_apps_limit=8
ro.radio.noril=yes
ro.telephony.disable-call=true
config.disable_location=true
config.disable_consumerir=true
ro.gps.agps_provider=0
EOF

cat > "${ROOT}/work/himax-hx8526-icx.idc" << 'EOF'
touch.deviceType = touchScreen
touch.orientationAware = 1
device.internal = 1
EOF

cat > "${ROOT}/work/audio_policy.conf" << 'EOF'
# Audio policy configuration for NW-A30 (CXD3778GF ALSA)

global_configuration {
  attached_output_devices AUDIO_DEVICE_OUT_WIRED_HEADPHONE
  default_output_device AUDIO_DEVICE_OUT_WIRED_HEADPHONE
  attached_input_devices AUDIO_DEVICE_IN_BUILTIN_MIC
}

audio_hw_modules {
  primary {
    outputs {
      primary {
        sampling_rates 44100|48000
        channel_masks AUDIO_CHANNEL_OUT_STEREO
        formats AUDIO_FORMAT_PCM_16_BIT
        devices AUDIO_DEVICE_OUT_WIRED_HEADPHONE|AUDIO_DEVICE_OUT_SPEAKER
        flags AUDIO_OUTPUT_FLAG_PRIMARY
      }
    }
    inputs {
      primary {
        sampling_rates 44100|48000
        channel_masks AUDIO_CHANNEL_IN_MONO|AUDIO_CHANNEL_IN_STEREO
        formats AUDIO_FORMAT_PCM_16_BIT
        devices AUDIO_DEVICE_IN_BUILTIN_MIC
      }
    }
  }
}
EOF

cat > "${ROOT}/work/dhcpcd.conf" << 'EOF'
# Minimal dhcpcd.conf for Android 6.0 bt-pan
interface bt-pan
option subnet_mask, routers, domain_name_servers
EOF

/usr/sbin/debugfs -w "${OUT}/system.img" << EOF
rm build.prop
write ${ROOT}/work/build.prop build.prop
rm etc/audio_policy.conf
write ${ROOT}/work/audio_policy.conf etc/audio_policy.conf
rm lib/egl/egl.cfg
write ${ROOT}/work/egl.cfg lib/egl/egl.cfg
mkdir usr/idc
write ${ROOT}/work/himax-hx8526-icx.idc usr/idc/himax-hx8526-icx.idc
write ${A44}/out_bin/lights.icx.so lib/hw/lights.icx.so
write ${A44}/out_bin/audio.primary.icx.so lib/hw/audio.primary.icx.so
rm lib/egl/libEGL_emulation.so
rm lib/egl/libGLESv1_CM_emulation.so
rm lib/egl/libGLESv2_emulation.so
rm lib/hw/audio.primary.goldfish.so
rm lib/hw/camera.goldfish.so
rm lib/hw/camera.goldfish.jpeg.so
rm lib/hw/camera.ranchu.so
rm lib/hw/camera.ranchu.jpeg.so
rm lib/hw/fingerprint.goldfish.so
rm lib/hw/fingerprint.ranchu.so
rm lib/hw/gps.goldfish.so
rm lib/hw/gps.ranchu.so
rm lib/hw/gralloc.goldfish.so
rm lib/hw/gralloc.ranchu.so
rm lib/hw/lights.goldfish.so
rm lib/hw/power.goldfish.so
rm lib/hw/sensors.goldfish.so
rm lib/hw/sensors.ranchu.so
rm lib/hw/vibrator.goldfish.so
rm etc/permissions/android.hardware.camera.xml
rm etc/permissions/android.hardware.usb.accessory.xml
rm etc/permissions/android.software.live_wallpaper.xml
rm etc/permissions/com.android.location.provider.xml
write ${ROOT}/work/mali_padded/libGLES_mali_r8p0.so lib/egl/libGLES_mali.so
write ${ROOT}/work/mali_padded/gralloc.mt6580.so_o81 lib/hw/gralloc.icx.so
write ${ROOT}/work/mali_padded/gralloc.mt6580.so_o81 lib/hw/gralloc.mt6580.so
write ${ROOT}/work/mali_padded/libbwc.so lib/libbwc.so
write ${ROOT}/work/mali_padded/libdpframework.so lib/libdpframework.so
write ${ROOT}/work/mali_padded/libgpu_aux.so lib/libgpu_aux.so
write ${ROOT}/work/mali_padded/libgralloc_extra.so_o81 lib/libgralloc_extra.so
write ${ROOT}/work/mali_padded/libion.so lib/libion.so
write ${ROOT}/work/mali_padded/libion_mtk.so lib/libion_mtk.so
write ${ROOT}/work/mali_padded/libm4u.so lib/libm4u.so
write ${ROOT}/work/mali_padded/libmtk_drvb.so lib/libmtk_drvb.so
write ${ROOT}/work/mali_padded/libmtk_mali_user.so lib/libmtk_mali_user.so
write ${ROOT}/work/mali_padded/libpq_prot.so lib/libpq_prot.so
write ${ROOT}/work/mali_padded/libpqservice.so lib/libpqservice.so
write ${ROOT}/work/mali_padded/libvcodec_oal.so lib/libvcodec_oal.so
write ${ROOT}/work/mali_padded/libvcodec_utility.so lib/libvcodec_utility.so
write ${ROOT}/work/mali_padded/libvcodecdrv.so lib/libvcodecdrv.so
write ${ROOT}/work/mali_padded/libged.so lib/libged.so
write ${ROOT}/work/mali_padded/libc++.so lib/libc++.so
mkdir app/Bluetooth
mkdir app/Bluetooth/lib
mkdir app/Bluetooth/lib/arm
write ${ROOT}/work/bt/Bluetooth_signed.apk app/Bluetooth/Bluetooth.apk
symlink app/Bluetooth/lib/arm/libbluetooth_jni.so /system/lib/libbluetooth_jni.so
write ${ROOT}/work/bt/libbluetooth_jni.so lib/libbluetooth_jni.so
write ${ROOT}/work/bt/bluetooth.default.so lib/hw/bluetooth.default.so
write ${ROOT}/work/bt/audio.a2dp.default.so lib/hw/audio.a2dp.default.so
write ${A44}/out_bin/libbt-vendor.so lib/libbt-vendor.so
mkdir etc/bluetooth
write ${ROOT}/work/bt/bt_stack.conf etc/bluetooth/bt_stack.conf
write ${ROOT}/work/bt/bt_did.conf etc/bluetooth/bt_did.conf
write ${ROOT}/work/bt/auto_pair_devlist.conf etc/bluetooth/auto_pair_devlist.conf
write ${ROOT}/work/bt/android.hardware.bluetooth.xml etc/permissions/android.hardware.bluetooth.xml
mkdir etc/dhcpcd
write ${ROOT}/work/dhcpcd.conf etc/dhcpcd/dhcpcd.conf
EOF

echo "[1b/4] Removing unnecessary preinstalled APKs from system.img ..."
python3 - "${OUT}/system.img" << 'PYEOF'
import subprocess, sys

img = sys.argv[1]
targets = [
    # /system/app (emulator/test/telephony/camera/print/heavy background bloat)
    "app/BackupTestApp",
    "app/BasicDreams",
    "app/Calendar",
    "app/CaptivePortalLogin",
    "app/CustomLocale",
    "app/Development",
    "app/DevelopmentSettings",
    "app/Email",
    "app/EmulatorSmokeTests",
    "app/Exchange2",
    "app/LegacyCamera",
    "app/LiveWallpapersPicker",
    "app/NetSpeed",
    "app/PacProcessor",
    "app/PicoTts",
    "app/PrintSpooler",
    "app/Protips",
    "app/QuickSearchBox",
    "app/SdkSetup",
    "app/SoundRecorder",
    "app/messaging",
    # /system/priv-app (telephony/SMS/GPS/backup/provisioning bloat)
    "priv-app/BackupRestoreConfirmation",
    "priv-app/CalendarProvider",
    "priv-app/CarrierConfig",
    "priv-app/Dialer",
    "priv-app/FusedLocation",
    "priv-app/ManagedProvisioning",
    "priv-app/MmsService",
    "priv-app/ProxyHandler",
    "priv-app/SharedStorageBackup",
    "priv-app/TeleService",
    "priv-app/TelephonyProvider",
    "priv-app/VpnDialogs",
]

cmds = []
def collect_rm(path):
    p = subprocess.run(["/usr/sbin/debugfs", "-R", f"ls -p {path}", img],
                       capture_output=True, text=True)
    if p.returncode != 0 or not p.stdout.strip():
        return
    entries = []
    for line in p.stdout.splitlines():
        if not line.startswith("/"):
            continue
        parts = line.split("/")
        if len(parts) < 6:
            continue
        mode, name = parts[2], parts[5]
        if name in (".", "..", ""):
            continue
        entries.append((mode, f"{path}/{name}"))
    for mode, child in entries:
        if mode.startswith("04"):  # directory
            collect_rm(child)
        else:
            cmds.append(f"rm {child}")
    cmds.append(f"rmdir {path}")

for t in targets:
    collect_rm(t)

if cmds:
    subprocess.run(["/usr/sbin/debugfs", "-w", img], input="\n".join(cmds) + "\n",
                   text=True, check=True, stdout=subprocess.DEVNULL)
print(f"Removed {len(targets)} APK directories ({len(cmds)} debugfs ops)")
PYEOF

echo "[2/4] Preparing userdata.img ..."
cp "${SRC}/userdata.img" "${OUT}/userdata.img"

echo "[3/4] Staging rootfs ..."
cp -a "${RAMDISK}/." "${STAGE}/"
cp "${A44}/out_bin/sm_uid100" "${STAGE}/sbin/sm_uid100"
chmod 755 "${STAGE}/sbin/sm_uid100"

# Patch container /sbin/adbd for TCP:5555 only (never collide with host adbd):
#  1. Internal smartsocket port 5037 -> 5038 (movw r1, #5037 at file offset 0x14e2)
#  2. /dev/android_adb -> /dev/android_no_, /dev/usb-ffs/adb -> /dev/usb-ffs/no_
python3 - "${STAGE}/sbin/adbd" << 'PYEOF'
import sys
p = sys.argv[1]
d = bytearray(open(p, "rb").read())
assert d[0x14e2:0x14e6] == b"\x41\xf2\xad\x31", f"adbd movw #5037 pattern not found: {d[0x14e2:0x14e6].hex()}"
d[0x14e4] = 0xae
c1 = d.count(b"/dev/android_adb")
c2 = d.count(b"/dev/usb-ffs/adb")
assert c1 >= 1 and c2 >= 1, "adbd USB path strings not found"
d = d.replace(b"/dev/android_adb", b"/dev/android_no_")
d = d.replace(b"/dev/usb-ffs/adb", b"/dev/usb-ffs/no_")
open(p, "wb").write(d)
print(f"Patched /sbin/adbd: port 5037->5038, disabled USB ({c1}+{c2} refs)")
PYEOF
sed -i '/^service servicemanager /,/^$/ { s#/system/bin/servicemanager#/sbin/sm_uid100#; s/user system/user root/; s/group system/group root/; }' "${STAGE}/init.rc"
sed -i '/^[[:space:]]*critical$/d' "${STAGE}/init.rc"
sed -i '/^service ril-daemon /,/^$/ { /^service ril-daemon /a\    disabled
}' "${STAGE}/init.rc"
sed -i '/^service perfprofd /,/^$/ { /^service perfprofd /a\    disabled
}' "${STAGE}/init.rc"
sed -i '/^service debuggerd64 /,/^$/ { /^service debuggerd64 /a\    disabled
}' "${STAGE}/init.rc"
sed -i '/^service flash_recovery /,/^$/ { /^service flash_recovery /a\    disabled
}' "${STAGE}/init.rc"
sed -i 's/^ro\.secure=1/ro.secure=0/' "${STAGE}/default.prop"
cat >> "${STAGE}/default.prop" << 'EOF'
ro.adb.secure=0
service.adb.tcp.port=5555
EOF

cat > "${STAGE}/init.usb.rc" << 'EOF'
# Container init.usb.rc: never touch /sys/class/android_usb/* (belongs to Walkman host)
on property:sys.usb.config=none
    stop adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=mtp
    stop adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=ptp
    stop adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=mass_storage
    stop adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=adb
    setprop service.adb.tcp.port 5555
    start adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=mtp,adb
    setprop service.adb.tcp.port 5555
    start adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=ptp,adb
    setprop service.adb.tcp.port 5555
    start adbd
    setprop sys.usb.state ${sys.usb.config}

on property:sys.usb.config=mass_storage,adb
    setprop service.adb.tcp.port 5555
    start adbd
    setprop sys.usb.state ${sys.usb.config}

on property:persist.sys.usb.config=*
    setprop sys.usb.config ${persist.sys.usb.config}
EOF
chmod 0750 "${STAGE}/init.usb.rc"

cat > "${STAGE}/init.icx.rc" << 'EOF'
on early-init
    export ANDROID_ROOT /system
    export ANDROID_DATA /data
    export EXTERNAL_STORAGE /sdcard

on init
    export LD_PRELOAD /system/lib/libged.so
    mkdir /sdcard 0777 root root
    mkdir /mnt/shell/emulated 0700 shell shell
    mkdir /storage/emulated 0555 root root

on fs
    setprop ro.crypto.state unencrypted

on post-fs
    chmod 0777 /dev/graphics/fb0
    chmod 0666 /dev/binder
    chmod 0666 /dev/ashmem
    chmod 0666 /dev/mali
    chmod 0666 /dev/mali0
    chmod 0666 /dev/M4U_device
    chmod 0666 /dev/ion
    chmod 0666 /dev/MTK_SMI
    chmod 0666 /dev/mtk_disp_mgr
    chmod 0666 /dev/input/event0
    chmod 0666 /dev/input/event1
    chmod 0666 /dev/input/event2
    chmod 0666 /dev/snd/pcmC0D0p
    chmod 0666 /dev/snd/controlC0
    chmod 0666 /dev/stpbt

on post-fs-data
    mkdir /data/local 0751 root root
    mkdir /data/local/tmp 0771 shell shell
    setprop vold.post_fs_data_done 1

on boot
    setprop ro.radio.noril yes
    setprop service.adb.tcp.port 5555
    setprop vold.decrypt trigger_restart_framework
    start adbd

service dhcpcd_bt-pan /system/bin/dhcpcd -ABKL
    class main
    disabled
    oneshot

service iprenew_bt-pan /system/bin/dhcpcd -n
    class main
    disabled
    oneshot
EOF

echo "[4/4] Packaging rootfs.tar ..."
tar -C "${STAGE}" -cf "${OUT}/rootfs.tar" .
ls -lh "${OUT}"
