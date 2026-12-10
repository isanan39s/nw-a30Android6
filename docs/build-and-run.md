# Android 6.0 (Marshmallow) ビルド・配置・起動手順

Walkman NW-A30 実機で Android 6.0 (API 23 / `armeabi-v7a`) コンテナを構築・起動・運用するための完全再現手順です。

---

## 1. 前提環境

- **PC 側 (Windows + WSL Ubuntu)**
  - `adb`（Windows 側から Walkman ホスト `1045A1E5000747` に root 接続可能）
  - WSL Ubuntu 内に以下があること：
    - `clang` + `ld.lld`（`libged.so` クロスビルド用）
    - `debugfs` (`e2fsprogs`)
    - `python3`, `tar`, `gzip`, `unzip`, `openssl` / `jarsigner`（または Python 署名スクリプト）
  - `android44/out_bin/` に共通バイナリ（`ns_chroot`, `sm_uid100`, `lights.icx.so`, `audio.primary.icx.so`, `libbt-vendor.so`）がビルド済みであること
- **Walkman 側**
  - NW-A30 Series（ADB 有効・root 接続可能、`/xbin/busybox` 配置済み）
  - `/contents`（内蔵 12 GB vfat 領域）に **約 4 GB の空き容量**（`system.img` 1.5 GB + `userdata.img` 2.0 GB + `rootfs.tar` 1.5 MB）

---

## 2. ベースイメージと Bluedroid 資産の準備

### 2-1. Android 6.0 ベースイメージ (AOSP エミュレータ `armeabi-v7a-23_r06`)

```bash
cd android60
mkdir -p downloads work/extracted

# Google 公式 Android 6.0 (API 23 / armeabi-v7a) イメージ
curl -fSL -o downloads/armeabi-v7a-23_r06.zip \
  https://dl.google.com/android/repository/sys-img/android/armeabi-v7a-23_r06.zip

python3 -m zipfile -e downloads/armeabi-v7a-23_r06.zip work/extracted

# ramdisk.img を work/ramdisk/ に展開
python3 scripts/extract_ramdisk.py
```

### 2-2. Bluetooth (Bluedroid) 資産の抽出 (`work/bt/`)

AOSP エミュレータイメージには Bluedroid 一式が含まれないため、Google 公式 Android 6.0.0 (`MRA58K`) ファクトリーイメージから抽出します。

- **`razor-mra58k`** (Nexus 7 2013):
  - `system/app/Bluetooth/Bluetooth.apk`（`classes.dex` 同梱済み）→ AOSP `platform` テスト鍵（`android44/work/bt/platform.{key,x509}.pem`）で再署名し `work/bt/Bluetooth_signed.apk` として保存
  - `system/lib/libbluetooth_jni.so`
  - `system/lib/hw/audio.a2dp.default.so`
  - `system/etc/bluetooth/{bt_stack.conf,bt_did.conf,auto_pair_devlist.conf}`
- **`hammerhead-mra58k`** (Nexus 5):
  - `system/lib/hw/bluetooth.default.so`（**H4 単一ポート版**、1,329,836 bytes。※`razor` 版は Qualcomm MCT 2/4 ポート用のため不可）
- **権限 XML** (`work/bt/android.hardware.bluetooth.xml`):
  ```xml
  <?xml version="1.0" encoding="utf-8"?>
  <permissions>
      <feature name="android.hardware.bluetooth" />
      <feature name="android.hardware.bluetooth_le" />
  </permissions>
  ```
  > [!IMPORTANT]
  > `android.hardware.bluetooth_le` を必ず併記すること。欠落すると Android 6.0 の `BluetoothManagerService` が `IBluetoothGatt` をバインドせず、Bluetooth が `STATE_BLE_ON (15)` で停止します。

---

## 3. Mali-450 GPU ブロブ補正と `libged.so` シムのビルド

### 3-1. `R_ARM_RELATIVE` リロケーション復元＆パスパッチ

`android44/` で作成した `r8p0` Mali ブロブを `work/mali_padded/` にコピーした上で、Android 6.0 リンカ向けに以下を適用します：

1. **ELF 末尾 16 バイトの `\x00` パディング**（Android 6.0 Bionic リンカの厳格なセグメント終端チェック対策）
2. **Android 4.4 用 `-min_vaddr` 減算の復元**:
   ```bash
   python3 scripts/fix_mali_reloc.py work/mali_padded/libGLES_mali_r8p0.so  # +0x3000 (1,850件)
   python3 scripts/fix_mali_reloc.py work/mali_padded/libpqservice.so      # +0x1000 (382件)
   ```
3. **`libGLES_mali_r8p0.so` の自己 `dlopen` パス修正**（ファイルオフセット `0x125c64`）:
   - `"/vendor/lib/egl/libGLES_mali.so"` → `"/system/lib/egl/libGLES_mali.so"`（同長 31 バイト置換）
4. **`gralloc` ペア**: Android 8.1 / `r8p0` 対の `gralloc.mt6580.so_o81` と `libgralloc_extra.so_o81` を使用

### 3-2. `libged.so` シムのクロスコンパイル

ベース `system.img` からリンク用の `libc.so` / `libdl.so` を取り出し、[src/ged_stub.c](../src/ged_stub.c) をコンパイルします：

```bash
mkdir -p /tmp/a60_syslib
debugfs -R "dump lib/libc.so /tmp/a60_syslib/libc.so" work/extracted/armeabi-v7a/system.img
debugfs -R "dump lib/libdl.so /tmp/a60_syslib/libdl.so" work/extracted/armeabi-v7a/system.img

clang --target=armv7a-linux-androideabi23 -shared -fPIC -O2 \
  -fno-builtin -nostdlib -fuse-ld=lld \
  -L/tmp/a60_syslib -lc -ldl \
  -o work/mali_padded/libged.so src/ged_stub.c
```

---

## 4. Android 6.0 コンテナイメージの生成

```bash
bash scripts/build_android60.sh
```

`out/` に以下の 3 ファイルが生成されます：

| ファイル | サイズ | 主な内容 |
| --- | --- | --- |
| `out/system.img` | 1.5 GB | `build.prop`（512MB RAM / ART / HWUI / 低RAM / GPS・セルラー無効化）、`egl.cfg`、Mali `r8p0` + `o81` gralloc + `libged.so`、`lights.icx.so`、`audio.primary.icx.so`、`himax-hx8526-icx.idc`、Bluedroid 一式、不要 APK 33 個およびエミュレータ HAL 削除済み |
| `out/userdata.img` | 2.0 GB | 永続 `/data` 用 ext4 イメージ |
| `out/rootfs.tar` | 約 1.5 MB | `init.rc`（`/sbin/sm_uid100` 置換・`critical` 削除・`ril-daemon`/`perfprofd`/`debuggerd64`/`flash_recovery` 無効化）、`init.icx.rc`（`LD_PRELOAD=/system/lib/libged.so`・各種 `/dev/*` 権限・`dhcpcd_bt-pan`・`iprenew_bt-pan`）、ホスト USB を触らない `init.usb.rc`、TCP:5555 専用パッチ済み `/sbin/adbd`（内部 `5037→5038`・USB パス無効化）、`default.prop` |

---

## 5. Walkman への配置

`/contents/android60/` に必要ファイルを配置し、起動スクリプトを `/data/start_android60.sh` に置きます：

```powershell
# Walkman にイメージとランチャーを配置
adb shell mkdir -p /contents/android60
adb push android60\out\system.img /contents/android60/system.img
adb push android60\out\userdata.img /contents/android60/userdata.img
adb push android60\out\rootfs.tar /contents/android60/rootfs.tar
adb push android44\out_bin\ns_chroot /contents/android60/ns_chroot

# 起動スクリプトを永続 /data へ配置（USB マスストレージ接続中でも起動可能）
adb push android60\scripts\start_android60.sh /data/start_android60.sh
adb shell chmod 0755 /data/start_android60.sh
adb shell sync
```

> [!TIP]
> 開発中に `system.img` 内の 1 ファイルだけ更新したい場合は、1.5 GB 全体を再転送せず、コンテナ停止後に実機上で `loop0` へ `rw` マウントしてインプレース更新すると数秒で済みます（ただし必ず `build_android60.sh` 側にも同じ変更を反映しておくこと）。

---

## 6. 起動と基本操作

### ワンコマンド起動

```powershell
adb -s 1045A1E5000747 shell sh /data/start_android60.sh
```

[start_android60.sh](../scripts/start_android60.sh) は自動で以下を実行します：
1. Walkman 側デーモン（`hagodaemons.sh stop`, `wampy`, `pstserver`, `mtkbt`）を停止
2. 既存コンテナ（`/tmp/a60` および `/tmp/a44` の両方）のプロセス終了・残存マウント解除・`loop0`/`loop1` 解放
3. USB マスストレージ LUN を解除し、`/contents` を `vfat, rw, uid=1023, gid=1023, umask=0000, quiet` でマウント（`ro` に落ちていた場合も自動復帰）
4. `/tmp/a60` (`tmpfs`) へ `rootfs.tar` を展開、`system.img` (`ro`)・`userdata.img` (`rw`) を loop マウント、`/contents` を `/tmp/a60/data/media/0` へ bind mount
5. `wake_lock` 取得・バックライト点灯（`200`）後、`/tmp/ns_chroot /tmp/a60 /init` を起動
6. 約 20〜25 秒で `bootanimation` → `Launcher3` ホーム画面に到達（ホスト側 USB ADB `1045A1E5000747` は切断されずに維持されます）

### Android 6.0 側 ADB (`TCP:5555`) への接続

ホスト USB ADB (`1045A1E5000747`) を経由して、同じ USB ケーブル 1 本で Android 6.0 コンテナの root `adbd` に直接接続できます：

```powershell
adb -s 1045A1E5000747 forward tcp:5555 tcp:5555
adb connect 127.0.0.1:5555

# 接続確認（uid=0(root), Android 6.0 / API 23）
adb -s 127.0.0.1:5555 shell getprop ro.build.version.release
adb -s 127.0.0.1:5555 install app.apk
adb -s 127.0.0.1:5555 logcat
```

ホスト側から直接コンテナ内コマンドを叩く場合（`adbd` 起動前や障害調査時）：

```bash
# <init_host_pid> は /xbin/busybox pidof init で 1 以外の PID
adb -s 1045A1E5000747 shell "/xbin/busybox chroot /proc/<init_host_pid>/root /system/bin/logcat -d -v threadtime"
```

### Bluetooth PAN インターネット接続

1. 親機（スマートフォン等）で **Bluetooth テザリング** を ON にする
2. Walkman の Android 6.0 側で **設定 → Bluetooth → ON** にし、親機とペアリング
3. ペアリング済みデバイスの歯車アイコン → **「インターネットアクセス」** を ON にする
4. `bt-pan` が起動し、`dhcpcd_bt-pan` が自動で IP・ゲートウェイ・DNS を取得、`ConnectivityService` がオンライン検証（`204 No Content`）を完了してブラウザやアプリから通信可能になります

### `/sdcard` ストレージ構成

- **`/data`**: `/contents/android60/userdata.img` (2.0 GB ext4, `rw`) — アプリ・設定・ART キャッシュを永続保持
- **`/sdcard` (`/storage/emulated/0`)**: `/contents` (12 GB vfat) を `/data/media/0` へ bind mount し、Android 6.0 標準の FUSE デーモン (`/system/bin/sdcard`) 経由で公開。`android60/.nomedia` によりイメージファイルは MediaScanner から除外

---

## 7. 元の Walkman OS に戻す方法

本体 `/system` は一切改変していないため、電源ボタン長押し等による通常再起動（または `adb -s 1045A1E5000747 reboot`）を行うだけで完全に純正 Walkman 環境へ戻ります。
