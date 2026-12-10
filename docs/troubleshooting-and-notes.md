# Android 6.0 (Marshmallow) トラブルシューティング・技術メモ

NW-A30 (MT8590 / Linux 3.10.26 / Mali-450 / MT6620 / 512 MB RAM) 上で Android 6.0 を実用レベルまで動かす過程で遭遇した問題と解決策をまとめています。

---

## 1. コンテナ起動・`init`・Binder まわり

### 1-1. `servicemanager` が `bad uid 1000 != 100` で連続クラッシュ
- **原因**: Walkman カーネルの Binder ドライバは Context Manager の登録を UID `100` のみに許可するカスタム制限がある。`init.icx.rc` 側で上書きしようとしても `init.rc` 本体の `service servicemanager` (`user system` = UID 1000) が優先されていた。
- **対策**: [build_android60.sh](../scripts/build_android60.sh) で `init.rc` 内の `service servicemanager` を `/sbin/sm_uid100` (`user root` / `group root`) へ直接書き換え。

### 1-2. `critical` サービス異常終了で本体パーティションが `Emergency Remount R/O`
- **原因**: Android の `init` は `critical` 指定サービスが短時間に 4 回落ちるとリカバリ再起動シーケンスに入り、`SysRq : Emergency Remount R/O` を発行してホスト側含む全マウントを Read-Only 化する。
- **対策**: `init.rc` から `critical` 行を削除。

### 1-3. Android 4.4 終了後に `start_android60.sh` が `losetup: /contents/android60/system.img` で失敗
- **原因**: Android 4.4 コンテナ (`/tmp/a44`) のシャットダウン時に `SysRq : Emergency Remount R/O` が走り、① `/tmp/a44/{system,data}` が `/dev/block/loop0`・`loop1` を掴んだまま残り、② `/contents` と `/data` が `ro` に落ちていた。
- **対策**: [start_android60.sh](../scripts/start_android60.sh) で `/tmp/a60` だけでなく **`/tmp/a44` の残存マウントと `loop0/1` も自動掃除**し、`/contents` が `ro` または `uid=1023` 無しの場合は自動で `rw,uid=1023,gid=1023,umask=0000,quiet` に再マウントするよう修正。

---

## 2. Mali-450 HW GPU・SurfaceFlinger・EGL まわり

（詳細解析は [eglGetDisplay-investigation.md](./eglGetDisplay-investigation.md) を参照）

### 2-1. `dlopen failed: invalid ELF file ... past end of file`
- **原因**: Android 6.0 の Bionic リンカは Android 4.4 より厳格で、ELF セグメント終端がファイル末尾を超えるバイナリを拒否する。
- **対策**: Mali 関連 `.so` の末尾に 16 バイトの `\x00` パディングを追加（`work/mali_padded/`）。

### 2-2. `libEGL_emulation.so` がロードされ `eglInitialize` 失敗 / `libGLES_android.so` 単体で起動不可
- **原因**: `ro.kernel.qemu=0` でもエミュレータ用 `lib*_emulation.so` が残っていると優先ロードされる。また Android 6.0 の `SurfaceFlinger` はソフトウェア GLESv1 (`libGLES_android.so`) のみでは起動できない（GLESv2 必須）。
- **対策**: `lib/egl/lib*_emulation.so` を削除し、`egl.cfg` を `0 0 android` / `0 1 mali` に設定して Mali-450 (`r8p0`) を使用。

### 2-3. `eglGetDisplay(0) == 0x0` ＆ `dlclose` で `SIGSEGV (fault addr 0x43)`
- **原因**:
  1. Android 8.1 MT6580 の `libGLES_mali_r8p0.so` 内部に Treble パス `"/vendor/lib/egl/libGLES_mali.so"` の `dlopen` がハードコードされており、Android 6.0 (`/system/lib/egl/`) では自己ロードに失敗していた。
  2. Android 4.4 用 `add_dt_hash.py` で適用されていた `R_ARM_RELATIVE` の `-min_vaddr` 減算（`libGLES_mali_r8p0.so`: `-0x3000`、`libpqservice.so`: `-0x1000`）が Android 6.0 Bionic リンカでは不要で、全内部ポインタ（`FINI_ARRAY` / `GOT`）がずれていた。
- **対策**:
  1. [fix_mali_reloc.py](../scripts/fix_mali_reloc.py) で `libGLES_mali_r8p0.so` (+0x3000 / 1,850 件)・`libpqservice.so` (+0x1000 / 382 件) の `R_ARM_RELATIVE` を復元。
  2. `libGLES_mali_r8p0.so` のファイルオフセット `0x125c64` を `"/system/lib/egl/libGLES_mali.so"`（同長 31 バイト）へバイナリパッチ。

### 2-4. `eglInitialize(0x1)` が `EGL_BAD_ALLOC (0x3003)` / `eglMakeCurrent` で `invalid buffer handle given`
- **原因**:
  1. MT6580 `r8p0` ドライバは `ioctl(0x80108402)` で Mali-400 PP ID (`0xcd070101`) を期待し、NW-A30 の Mali-450 (`0xcf07xxxx`) を拒否する。
  2. Android 8.1 向けシンボル（`atrace_*`, `__aeabi_*`, `__read_chk`, `__write_chk`, `ged_ge_*`）および MediaTek DRVB バイパスが Android 6.0 に存在しない。
  3. `ged_ge_alloc` が `-1` を返すと Binder の `native_handle_t` `dup()` が失敗する。
  4. `r8p0` の `libGLES_mali.so` に対して `r6p0` 用の `gralloc.mt6580.so` / `libgralloc_extra.so` を組み合わせるとバッファハンドル不整合が起きる。
- **対策**:
  1. [src/ged_stub.c](../src/ged_stub.c) (`libged.so`) に `ioctl(0x80108402)` ID 変換、`hw_get_module("gralloc")` フック経由の `walkman_fb_post`（ION → `/dev/graphics/fb0` ブリット＆`FBIOPAN_DISPLAY`）、`ged_ge_alloc`（`/dev/null` の有効 fd を返却）、DRVB スタブ、不足シンボル群を実装し、`init.icx.rc` で `LD_PRELOAD=/system/lib/libged.so` を設定。
  2. `gralloc.mt6580.so_o81` と `libgralloc_extra.so_o81` の Android 8.1 ペアを配置。
  - これにより `SurfaceFlinger` が `ARM / Mali-400 MP / OpenGL ES 2.0 58bf738` で初期化され、シェーダー 24 本を 70 ms でコンパイル、`bootanimation` → `Launcher3` まで到達。

---

## 3. USB ADB・コンテナ内 `adbd` (`TCP:5555`)

### 3-1. 起動後に Walkman ホスト側の USB ADB (`1045A1E5000747`) が切断される
- **原因**: コンテナ内の純正 `init.usb.rc` が `/sys/class/android_usb/*` を書き換えてホスト側 USB ガジェットを破壊していた。
- **対策**: `init.usb.rc` をホスト USB に一切触らない専用版へ置換（`sys.usb.config` の変化で `adbd` の起動・停止のみ制御）。

### 3-2. コンテナ内 `adbd` が 5 秒おきに status 1 で終了し続ける
- **原因**: コンテナとホストはネットワーク名前空間を共有しているため、コンテナ内 `/sbin/adbd` がホスト `adbd` の内部スマートソケット `127.0.0.1:5037` や `/dev/android_adb` と競合していた。
- **対策**: [build_android60.sh](../scripts/build_android60.sh) で Android 6.0 `/sbin/adbd` をバイナリパッチ：
  - ファイルオフセット `0x14e2`（仮想アドレス `0x94e2`）の `movw r1, #5037` (`41 f2 ad 31`) → `movw r1, #5038` (`41 f2 ae 31`)
  - `"/dev/android_adb"` → `"/dev/android_no_"`（3 箇所）
  - `"/dev/usb-ffs/adb"` → `"/dev/usb-ffs/no_"`（3 箇所）
  - `default.prop` と `init.icx.rc` で `ro.secure=0`、`ro.adb.secure=0`、`service.adb.tcp.port=5555` を設定
  - これによりホスト `127.0.0.1:5037` + USB ADB を維持したまま、コンテナ内 `adbd` が `127.0.0.1:5038` + `0.0.0.0:5555` で動作。

---

## 4. ストレージ (`/contents` → `/sdcard`)

### 4-1. `/contents` が見えない・`installd` が `Failed to setup media for user 0` で落ちる
- **原因**:
  1. Android 6.0 の `init.rc` は `/storage` に `tmpfs` を被せるため、`/storage/sdcard` への直接 bind mount は覆い隠される。
  2. `/contents` (`vfat`) をデフォルト `uid=0` でマウントして `/data/media/0` へ bind mount すると、Android 6.0 の `installd` が `chown(1023, 1023)` を実行して `EPERM` で失敗する。
- **対策**: [start_android60.sh](../scripts/start_android60.sh) で `/contents` を **`rw,uid=1023,gid=1023,umask=0000,quiet,shortname=mixed,utf8`**（`uid/gid=1023` = `media_rw`、`quiet` で `chown/chmod` エラー抑止）でマウントし、`$ROOT/data/media/0` へ bind mount。Android 6.0 標準の FUSE デーモン (`/system/bin/sdcard`) がそのまま `/sdcard`・`/storage/emulated/0` として全アプリに公開。

---

## 5. Bluetooth (`MT6620`)・BT PAN (`bt-pan`)

### 5-1. `bt_hci_mct: hal_open opened the wrong number of ports: got 1, expected 2 or 4`
- **原因**: `razor-mra58k` の `bluetooth.default.so` は Qualcomm MCT（マルチチャネル 2/4 ポート）ビルドだった。MT6620 (`/dev/stpbt` + `libbt-vendor.so`) は標準 **H4 単一ポート**が必要。
- **対策**: `hammerhead-mra58k` (Nexus 5, Android 6.0.0) の H4 版 `bluetooth.default.so` (1,329,836 bytes) を採用。

### 5-2. Bluetooth が `STATE_BLE_ON (15)` のまま ON (`12`) にならない
- **原因**: Android 6.0 の `BluetoothManagerService` は `android.hardware.bluetooth_le` 機能宣言が無いと `IBluetoothGatt` をバインドせず、`onLeServiceUp()` が呼ばれないため `BLE_ON (15)` → `ON (12)` へ遷移しない。
- **対策**: `/system/etc/permissions/android.hardware.bluetooth.xml` に `android.hardware.bluetooth` と `android.hardware.bluetooth_le` の両方を宣言。また `Bluetooth.apk` は AOSP `platform` テスト鍵で再署名し、`init.icx.rc` に `chmod 0666 /dev/stpbt` を追加。

### 5-3. BT PAN 接続時に `Timed out waiting for dhcpcd to start`
- **原因**: `init.icx.rc` に `service dhcpcd_bt-pan` が定義されておらず、`BluetoothTetheringNetworkFactory` の `NetworkUtils.runDhcp("bt-pan")` が 30 秒タイムアウトしていた。
- **対策**: `init.icx.rc` に以下を追加：
  ```ini
  service dhcpcd_bt-pan /system/bin/dhcpcd -ABKL
      class main
      disabled
      oneshot

  service iprenew_bt-pan /system/bin/dhcpcd -n
      class main
      disabled
      oneshot
  ```
  Walkman の Linux 3.10.26 カーネルは `fwmark` ポリシールーティングに対応しており、`netd` / `ConnectivityService` による `table bt-pan`・DNS 自動設定・`generate_204` オンライン検証まで全自動で通過。

### 5-4. 初回ペアリング直後の `bt_btif : recv cmd errno:9`（メモ）
- 初回スキャン＋ペアリング直後に `bt-pan` を接続した 1 回のみ、DHCP 完了直後に `com.android.bluetooth` の `btsock_thread` (`pan_pth`) が `EBADF (errno:9)` で終了し TX が停止する現象が発生（一度 `pan_pth` が死ぬと `btif_pan_cleanup()` が `pan_pth` をリセットしないため、プロセス再起動まで再接続しても `TX: 0` のままになる）。
- ペアリング済み状態からのクリーン起動後は `BT_FD_TRACE` 検証含め再発せず、`ping 8.8.8.8` / `ping google.com` / ブラウザ閲覧まで安定動作。万一発生した場合は `com.android.bluetooth` を再起動（または Android 6.0 コンテナ再起動）すれば復旧する。

---

## 6. 512 MB RAM 向け軽量化と実機運用 Tips

- **APK 整理**: `build_android60.sh` で電話・SMS・メール・カレンダー・GPS・印刷・エミュレータテスト等の不要 APK 33 ディレクトリおよびエミュレータ HAL 群を削除（`bt-pan`・Bluetooth・基本ブラウザ等は維持）。
- **ART / HWUI / バックグラウンド制限** (`build.prop`):
  - `ro.config.low_ram=true`、`ro.sys.fw.bg_apps_limit=8`
  - `dalvik.vm.dex2oat-Xmx=128m`、`dalvik.vm.dex2oat-threads=1`、`dalvik.vm.dex2oat-filter=space`
  - `ro.hwui.texture_cache_size=18`、`config.disable_atlas=true`
  - `ro.radio.noril=yes`、`ro.telephony.disable-call=true`、`config.disable_location=true`
  - 起動直後の実質空きメモリは約 **235 MB**（`MemTotal: 467 MB`、`MemFree + Cached`）。
- **Walkman ホストのコマンド差異**: ホスト側の `/system/bin/ln` や `/system/bin/rm` は `-sf` / `-rf` に非対応なため、ホスト側スクリプトや手動操作では必ず `/xbin/busybox` を使うこと。
