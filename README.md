# NW-A30 Android 6.0 (Marshmallow)

Sony Walkman **NW-A30 Series (`BBDMP2_linux` / `HAGOROMO_MODEL`)** の本体 ROM (`/system`) を改変せず、`/contents` 上の ext4 イメージと PID/Mount 名前空間コンテナ (`ns_chroot`) を使って **Android 6.0 (Marshmallow / API 23)** を起動するための環境・ビルドスクリプト・ドキュメント一式です。

## 要件
- NW-A30 シリーズ本体（ADB root 接続・`/xbin/busybox` 環境。WalkmanOne 等）
- データ通信できる USB ケーブル
- Linux / Android の基礎知識
- [docs/build-and-run.md](docs/build-and-run.md) のビルド環境（WSL Ubuntu + `clang`/`lld` + `debugfs` + `python3`）
- `android44/out_bin/` の共通バイナリ（`ns_chroot`, `sm_uid100`, `lights.icx.so`, `audio.primary.icx.so`, `libbt-vendor.so`）
- `/contents` に約 4 GB の空き容量

## 出来ること（NW-A30 実機で確認済み）
- **Mali-450 HW GPU 描画**（`r8p0` + `o81` gralloc + `libged.so` シム）
- **有線ヘッドホン音声出力**（CXD3778GF ALSA / `audio.primary.icx.so`）
- **Bluetooth & BT PAN テザリングでのインターネット接続**（自動 DHCP・DNS・オンライン検証・ブラウザ閲覧）
- **`/sdcard`（`/contents` 12 GB 領域）の読み書き**（Android 6.0 FUSE 経由）
- **ホスト USB ADB と Android 6.0 側 `TCP:5555` ADB の共存**（`adb forward tcp:5555 tcp:5555` + `adb connect 127.0.0.1:5555`）
- **512 MB RAM 向け軽量化**（不要 APK 33 個削除・ART/HWUI 調整・起動直後 実質空き約 235 MB）

## 既知の制限
- FM ラジオ・Wi-Fi（ハードウェア/アンテナ非搭載）・GPS・セルラーには非対応
- 側面物理ボタンのキーマップ（`.kl`）は未設定
- Bluetooth オーディオ（A2DP）は `audio.a2dp.default.so` 配置済みだが未実測
- 通常シャットダウンは非対応（電源ボタン長押し再起動で純正 Walkman へ戻ります）
- 起動には ADB 操作が必要

## ドキュメント

詳細は [docs/README.md](docs/README.md) を参照してください。

- [docs/build-and-run.md](docs/build-and-run.md) — イメージ取得・ビルド・実機への配置・起動・BT PAN / ADB 接続手順
- [docs/troubleshooting-and-notes.md](docs/troubleshooting-and-notes.md) — Android 4.4 → 6.0 で遭遇したハマりどころと解決策
- [docs/eglGetDisplay-investigation.md](docs/eglGetDisplay-investigation.md) — Mali `r8p0` の `eglGetDisplay(0) == 0x0` / `R_ARM_RELATIVE` 詳細解析ログ
- [isanan39s/nw-a30Android44](https://github.com/isanan39s/nw-a30Android44) - こっちはバージョン違い

## ディレクトリ構成

- `src/` — 実機向け C ソースコード（`ged_stub.c` / `mali_probe60.c` / `io_trace.c`）
- `scripts/` — ビルド・ELF パッチ・ramdisk 展開・実機起動スクリプト
- `out_bin/` — 診断用ビルド済みバイナリ（`mali_probe60`, `libio_trace.so`）
- `work/` — 設定ファイル（`build.prop`, `audio_policy.conf`, `egl.cfg`, `himax-hx8526-icx.idc`, `bt/*.conf`, `bt/android.hardware.bluetooth.xml`）
- `docs/` — ドキュメント

## 必要な外部ファイル（リポジトリ外）

大容量のイメージやベンダーバイナリは `.gitignore` で除外しています。ビルド時は以下を配置してください（詳細は [docs/build-and-run.md](docs/build-and-run.md) 参照）：

1. **Android 6.0 ベースイメージ**: Google 公式 `armeabi-v7a-23_r06.zip` → `downloads/` に保存し `work/extracted/` へ展開、`scripts/extract_ramdisk.py` で `work/ramdisk/` を生成
2. **Bluedroid 資産 (`work/bt/`)**:
   - `razor-mra58k` (Nexus 7 2013, Android 6.0.0) から `Bluetooth.apk`（AOSP `platform` 鍵で再署名 → `Bluetooth_signed.apk`）・`libbluetooth_jni.so`・`audio.a2dp.default.so`
   - `hammerhead-mra58k` (Nexus 5, Android 6.0.0) から H4 単一ポート版 `bluetooth.default.so`
3. **Mali-450 GPU ブロブ (`work/mali_padded/`)**: MT6580 Android 8.1 (`r8p0`) の `libGLES_mali_r8p0.so`・`gralloc.mt6580.so_o81`・`libgralloc_extra.so_o81`・MTK 補助ライブラリ群（末尾 16B パディング、`scripts/fix_mali_reloc.py` 適用、`0x125c64` の `/vendor`→`/system` パッチ、および `src/ged_stub.c` から `libged.so` をビルド）
4. **共通バイナリ (`../android44/out_bin/`)**: `ns_chroot`, `sm_uid100`, `lights.icx.so`, `audio.primary.icx.so`, `libbt-vendor.so`
