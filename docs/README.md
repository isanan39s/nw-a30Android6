# NW-A30 Series Android 6.0 (Marshmallow) 移植ドキュメント

Sony Walkman **NW-A30 Series (`BBDMP2_linux` / `HAGOROMO_MODEL` / Linux 3.10.26 / 512 MB RAM)** の本体 ROM (`/system`) を一切改変せず、`/contents` 上の ext4 イメージと PID/Mount 名前空間コンテナ (`ns_chroot`) を使って **Android 6.0 (Marshmallow / API 23)** を起動するためのドキュメント一式です。

---

## ドキュメント一覧

- [build-and-run.md](./build-and-run.md) — ベースイメージ・Bluedroid 抽出、`libged.so` ビルド、イメージ生成、Walkman への配置・起動、BT PAN・ADB (`TCP:5555`) の使い方
- [troubleshooting-and-notes.md](./troubleshooting-and-notes.md) — Android 4.4 → 6.0 で遭遇した全ハマりどころ（Mali GPU・ELF・USB ADB・`/sdcard` FUSE・Bluetooth H4/BLE/PAN・512MB メモリ最適化・`Emergency Remount R/O` 対策）と解決策
- [eglGetDisplay-investigation.md](./eglGetDisplay-investigation.md) — `libGLES_mali_r8p0.so` の `eglGetDisplay(0) == 0x0` および `R_ARM_RELATIVE` リロケーションずれの詳細解析ログ

---

## 全体アーキテクチャ

```mermaid
flowchart TB
    subgraph Host["Walkman ホスト環境 (Linux 3.10.26 / glibc armhf)"]
        HInit["/init (Host PID 1)"]
        ADBD["/sbin/adbd (USB / 127.0.0.1:5037 維持)"]
        BT6620["6620_launcherA -> /dev/stpbt (MT6620 BT)"]
        LUN["USB Mass Storage LUN 解除"]
        CONT["/contents (mmcblk0p29, vfat 12GB, uid=1023, umask=0000)"]
        LOOP0["/dev/block/loop0 -> system.img (ext4, ro, 1.5GB)"]
        LOOP1["/dev/block/loop1 -> userdata.img (ext4, rw, 2.0GB)"]
        NS["/tmp/ns_chroot (unshare PID+Mount+UTS+IPC)"]
    end

    subgraph Container["Android 6.0 コンテナ (/tmp/a60)"]
        AInit["/init (Container PID 1 / LD_PRELOAD=libged.so)"]
        UEV["/sbin/ueventd -> コンテナ専用 /dev (tmpfs)"]
        SM["/sbin/sm_uid100 -> servicemanager (UID 100)"]
        CADB["/sbin/adbd (TCP:5555 専用 / 内部5038 / USB無効)"]
        NET["netd + dhcpcd_bt-pan (fwmark ルーティング / DNS)"]
        SD["/system/bin/sdcard (FUSE: /data/media/0 -> /sdcard)"]
        SF["surfaceflinger (Mali r8p0 + o81 gralloc + libged.so)"]
        AUD["mediaserver (audio.primary.icx.so -> CXD3778GF ALSA)"]
        BT["com.android.bluetooth (H4 Bluedroid + libbt-vendor.so -> bt-pan)"]
        ZYG["zygote (ART) -> system_server -> SystemUI + Launcher3"]
    end

    HW["実機ハードウェア: /dev/mali / /dev/ion / /dev/M4U_device / /dev/graphics/fb0 / /dev/snd/pcmC0D4p / /dev/input/event1 / /dev/stpbt / /dev/tun / /dev/binder"]

    LUN --> CONT
    CONT --> LOOP0
    CONT --> LOOP1
    CONT -- "bind mount -> /data/media/0" --> SD
    NS --> AInit
    AInit --> UEV
    AInit --> SM
    AInit --> CADB
    AInit --> NET
    AInit --> SD
    AInit --> SF
    AInit --> AUD
    AInit --> BT
    AInit --> ZYG
    SF --> HW
    AUD --> HW
    BT --> HW
    BT6620 -. "MT6620 firmware" .-> HW
    SM --> HW
    ZYG --> HW
```

---

## リポジトリ構成 (`android60/`)

| パス | 役割 |
| --- | --- |
| [src/ged_stub.c](../src/ged_stub.c) | 全プロセス `LD_PRELOAD` 用 Android 6.0→8.1 互換シム（`libged.so`: Mali-450→400 PP ID 変換、`walkman_fb_post`、`ged_ge_alloc` `/dev/null` fd、`atrace_*` / `__aeabi_*` / `__*_chk`、MTK DRVB スタブ） |
| [src/mali_probe60.c](../src/mali_probe60.c) | Android 6.0 Bionic 環境での `/dev/mali`・`gralloc`・`eglGetDisplay`・`eglInitialize` 単体検証プローブ |
| [src/io_trace.c](../src/io_trace.c) | `open`/`ioctl` トレース用診断ライブラリ |
| [scripts/extract_ramdisk.py](../scripts/extract_ramdisk.py) | `ramdisk.img` (gzip + SVR4 newc cpio) 展開スクリプト |
| [scripts/fix_mali_reloc.py](../scripts/fix_mali_reloc.py) | Android 4.4 用 `-min_vaddr` 減算を `R_ARM_RELATIVE` エントリに復元する ELF パッチツール |
| [scripts/disasm_mali.py](../scripts/disasm_mali.py) | `libGLES_mali.so` の逆アセンブル補助スクリプト |
| [scripts/build_mali_probe60.sh](../scripts/build_mali_probe60.sh) | `mali_probe60` ビルドスクリプト |
| [scripts/build_android60.sh](../scripts/build_android60.sh) | `system.img` / `userdata.img` / `rootfs.tar` 一括生成スクリプト（Mali GPU・Audio/Lights HAL・Bluedroid・不要 APK 33 個削除・512MB RAM 最適化・TCP:5555 `adbd` パッチ・ホスト USB 保護 `init.usb.rc`・`dhcpcd_bt-pan`） |
| [scripts/start_android60.sh](../scripts/start_android60.sh) | 実機起動スクリプト（Walkman サービス停止、`/tmp/a60`・`/tmp/a44` 残存マウント掃除、`/contents` の `rw,uid=1023,umask=0000` 再マウント、`/data/media/0` bind mount、`ns_chroot /init` 起動） |
| `work/mali_padded/` | Android 6.0 リンカ向けパディング・リロケーション復元・パス修正済みの Mali `r8p0` / `o81` gralloc / `libged.so` 群 |
| `work/bt/` | Nexus 7/5 (`MRA58K`) から抽出した Android 6.0 Bluedroid 一式（AOSP `platform` 鍵再署名済み `Bluetooth_signed.apk`・H4 版 `bluetooth.default.so`・`libbluetooth_jni.so`・`audio.a2dp.default.so`・設定ファイル・`bluetooth_le` 宣言 XML） |
| `docs/` | 移植・ビルド・トラブルシューティングドキュメント |

> [!NOTE]
> `ns_chroot`・`sm_uid100`・`lights.icx.so`・`audio.primary.icx.so`・`libbt-vendor.so` は `android44/out_bin/` の成果物をそのまま流用しています。

---

## 動作確認済み機能（NW-A30 実機）

- **ハードウェア GPU 描画**: ARM Mali-450 MP1（`ARM / Mali-400 MP / OpenGL ES 2.0 58bf738`、`r8p0-00dev0` + `o81` gralloc + `libged.so`、`bootanimation` → `Launcher3` ホーム画面、`sys.boot_completed=1`）
- **Bluetooth & BT PAN インターネット接続**:
  - MT6620（`/dev/stpbt`）認識、`STATE_ON (12)`、ペアリング動作
  - `PanService` (`bt-pan`) 自動 DHCP（`dhcpcd_bt-pan`）、`netd` fwmark ポリシールーティング・DNS 自動設定
  - `NetworkMonitor` オンライン検証（`connectivitycheck.gstatic.com/generate_204` → `HTTP/1.1 204 No Content` / `validation passed`）、`ping 8.8.8.8` / `ping google.com`、ブラウザでの Web 閲覧確認済み
- **ストレージ (`/sdcard`)**: `/contents` (12 GB vfat) を `uid=1023,gid=1023,umask=0000,quiet` で `/data/media/0` に bind mount し、Android 6.0 FUSE (`/system/bin/sdcard`) 経由で `/sdcard`・`/storage/emulated/0` として全アプリから読み書き可能
- **コンテナ内 ADB (`TCP:5555`)**: Walkman ホスト USB ADB (`1045A1E5000747` / 内部 `5037`) を維持したまま、コンテナ内 `adbd`（内部 `5038` / `TCP:5555` 専用）へ `adb forward tcp:5555 tcp:5555` + `adb connect 127.0.0.1:5555` で root 接続可能
- **オーディオ・入力・省メモリ**:
  - 有線ヘッドホン出力 OK（CXD3778GF ALSA / `audio.primary.icx.so` → `hw:0,4`, 48kHz 2ch S16_LE）。`audio.a2dp.default.so` 配置済み（BT オーディオは未実測）
  - 直接タッチ（`himax-hx8526-icx.idc`）、バックライト制御（`lights.icx.so`）
  - 不要 APK 33 個削除・GPS/セルラー無効化・ART/HWUI 512MB 最適化（起動直後 実質空きメモリ約 235 MB / `MemTotal: 467 MB`）

## 既知の制限・補足

- 実機 `system.img` はクリーン版 `libged.so`・`bt_stack.conf` (`TRC_*=2`)・最小 `dhcpcd.conf` に同期済み
- 側面物理ボタン（`.kl`）マッピングおよび BT A2DP オーディオ実測は未実施
