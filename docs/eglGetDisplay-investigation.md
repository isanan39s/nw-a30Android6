# `eglGetDisplay(0)` が `0x0` (`EGL_NO_DISPLAY`) を返す件の調査記録

## 1. 概要

Android 6.0 (`ns_chroot` コンテナ) 上で `SurfaceFlinger` が `egl_display_t::getDisplay()` に失敗し、`libEGL` の `dlclose` 時に `SIGSEGV` で停止する問題について、単体テストバイナリ ([mali_probe60.c](../src/mali_probe60.c)) および Ghidra による逆アセンブルで原因の切り分けを行った。

---

## 2. 判明した問題と修正済み事項

### 2.1 `gralloc_extra_sf_init` シンボル不足 (`libgralloc_extra.so` の不整合)
- **現象**: `mali_probe60` で `dlopen("/system/lib/hw/gralloc.mt6580.so")` すると以下のエラーで失敗。
  ```
  FAIL gralloc: dlopen failed: cannot locate symbol "gralloc_extra_sf_init" referenced by "/system/lib/hw/gralloc.mt6580.so"...
  ```
- **原因**: [build_android60.sh](../scripts/build_android60.sh) が `android44/work/mali_test/libgralloc_extra.so` (20,716B) をコピーしていたが、Android 6.0 用にパディング済みの [mali_padded/libgralloc_extra.so](../work/mali_padded/libgralloc_extra.so) (22,460B) 側に `gralloc_extra_sf_init` が含まれていた。
- **対策**: `build_android60.sh` を更新し、`mali_padded/` の各 `.so`（`libged.so`, `libc++.so` 含む）を使用＆ `lib*_emulation.so` を削除するよう修正。`/dev` マウント状態で `gralloc open(gpu0) = 0`, `gralloc open(fb0) = 0` まで成功を確認。

### 2.2 `r6p0` バイナリの `-0x2000` リロケーションズレ (`fault addr 0x100`)
- **現象**: `mali_padded/libGLES_mali.so` (`r6p0-00dev0`) を使って `eglGetDisplay(0)` を呼ぶと、内部で `SIGSEGV (fault=0x00000100)` が発生。
- **原因**: `android44` 向けパッチ（Android 4.4 `linker.cpp` のバグ対策として `R_ARM_RELATIVE` や関連テーブルを `-min_vaddr` (`-0x2000`) 減算したもの）が適用されていたため、Android 6.0 の正常なリンカ上では `FUN_0006e634` 等が `0x2000` ズレた `LAB_0001d22c`（`"16 bit frambuffer (<%s>) is not a legal reading target."` のエラー処理途中）へ飛び、`[r6, #0x810]` (`0`) + `0x100` を参照してクラッシュしていた（本来の飛び先は `FUN_0001f22c`）。
- **対策**: `build_android60.sh` の `lib/egl/libGLES_mali.so` を [mali_padded/libGLES_mali_r8p0.so](../work/mali_padded/libGLES_mali_r8p0.so) に変更し再ビルド・反映。`fault=0x100` のクラッシュは解消。

### 2.3 `r8p0` の `dlopen("/vendor/lib/egl/libGLES_mali.so")` 失敗および `-min_vaddr` 未復元
- **現象**: `libGLES_mali_r8p0.so` に切り替えた後、`mali_probe60` で `eglGetDisplay(0)` が `0x0 (err=0x3000)` を返し、`io_trace.c`（`LD_PRELOAD`）にもシステムコールが一切現れなかった。また `libEGL` からの `dlclose` 時に `SIGSEGV (fault addr 0x43)` が発生していた。
- **原因（2 点）**:
  1. **ハードコードされた `/vendor` パス**: `FUN_00068f80()` (`0x69164`) から呼ばれる `FUN_00072384()` が、Android 8.1 (Treble) 由来のため固定パス `"/vendor/lib/egl/libGLES_mali.so"`（`vaddr 0x128c64` / file offset `0x125c64`）を `dlopen(..., RTLD_LAZY)` で 4 回開いていた（`0x7239c`, `0x724e0`, `0x7262c`, `0x726a8`）。`/vendor/lib/egl/libGLES_mali.so` が存在しないため `0x7262c` で `NULL` となり、`FUN_00072384()` が即 `0` を返していた（`dlopen` は `/system/bin/linker` 内の静的リンクされた `openat` を使うため `LD_PRELOAD` の `open` フックにかからなかった）。
  2. **`R_ARM_RELATIVE` の `-min_vaddr` 未復元**: Android 4.4 向けに [add_dt_hash.py](../../android44/scripts/add_dt_hash.py) が減算した `-min_vaddr` が、`mali_padded/libGLES_mali_r8p0.so`（`min_vaddr=0x3000`, 1,850 件）および `mali_padded/libpqservice.so`（`min_vaddr=0x1000`, 382 件）に残っていた。
     - `libGLES_mali_r8p0.so` の `FINI_ARRAY[0]` が `0x0000b540`（`.gnu.version` 領域のデータ、正しくは `0x0000e540` の `__cxa_finalize` ラッパー）を指しており、`dlclose` 時の `SIGSEGV (fault addr 0x43)` の原因になっていた。
     - `FUN_00072384()` 通過直後に `FUN_000716a4()` が呼ぶ関数ポインタ（GOT `0x1398fc`）も `0x0001bc68`（正しくは `0x0001ec68`）にズレていた。
- **対策**:
  1. [fix_mali_reloc.py](../scripts/fix_mali_reloc.py) を [mali_padded/libGLES_mali_r8p0.so](../work/mali_padded/libGLES_mali_r8p0.so)（`+0x3000`, 1,850 件）および [mali_padded/libpqservice.so](../work/mali_padded/libpqservice.so)（`+0x1000`, 382 件）に適用し、`FINI_ARRAY[0]` / `INIT_ARRAY[0]` / GOT エントリの正常値を確認。
  2. `mali_padded/libGLES_mali_r8p0.so` の file offset `0x125c64` にある `"/vendor/lib/egl/libGLES_mali.so"`（31 バイト）を `"/system/lib/egl/libGLES_mali.so"`（同じ 31 バイト）へバイナリパッチ。
- **結果**: `eglGetDisplay(0) = 0x1 (err=0x3000)` に進み、`SIGSEGV` も完全に解消。

### 2.4 `eglInitialize(0x1)` が `EGL_BAD_ALLOC (0x3003)` を返す問題（Mali-450 PP ID 変換 & `fb->post` フック不足）
- **現象**: `eglGetDisplay(0)` 通過後、`eglInitialize(0x1)` が `/dev/mali` を開いた直後に `EGL_BAD_ALLOC (0x3003)` で失敗。
- **原因**: `libGLES_mali_r8p0.so` (`0x77c5c..0x77c94`, `0x1f448`) は MT6580 (Mali-400) 向けのため、`ioctl(fd, 0x80108402)` が返す PP product ID が `0xcd070101` / `0xce070000` 以外（NW-A30 の Mali-450 は `0xcf07xxxx`）だと `_mali_base_common_context_create()` が失敗する。Android 4.4 では [libcpp_shim.c](../../android44/src/libcpp_shim.c) を `LD_PRELOAD` して変換していたが、Android 6.0 側には移植されていなかった。
- **対策**: [ged_stub.c](../src/ged_stub.c)（`libged.so`）に以下を統合して再コンパイルし、`init.icx.rc` で `export LD_PRELOAD /system/lib/libged.so` を設定：
  - `ioctl(0x80108402)` の `0xcf07xxxx` → `0xcd070101` 変換
  - `hw_get_module("gralloc")` フックによる `walkman_fb_post`（`/dev/graphics/fb0` への blit + `FBIOPAN_DISPLAY`）
  - `ged_ge_alloc` が `/dev/null` の有効な fd を返すよう修正（Binder 越しの `dup()` 対策）および `ged_ge_get` のゼロクリア
  - MediaTek DRVB スタブ (`sec_drv_base_check`, `drvb_f0/f1` 等)
- **結果**: `SurfaceFlinger` で `ARM / Mali-400 MP / OpenGL ES 2.0 58bf738` の初期化が成功。

### 2.5 `eglMakeCurrent` の `invalid buffer handle given`（`gralloc` / `libGLES_mali` バージョン不整合）
- **現象**: `SurfaceFlinger` の OpenGL ES 2.0 初期化直後、`__egl_platform_create_surface_from_native_buffer: invalid buffer handle given` → `eglMakeCurrent error 3003 (EGL_BAD_ALLOC)` でクラッシュ。
- **原因**: `libGLES_mali_r8p0.so` (Android 8.1) に対し、`build_android60.sh` が r6p0 用の `gralloc.mt6580.so` (39,088B) / `libgralloc_extra.so` (22,460B) を配置していたため `private_handle_t` 構造体が一致しなかった。
- **対策**: [build_android60.sh](../scripts/build_android60.sh) および実機 `/system` を Android 8.1 ペア（`gralloc.mt6580.so_o81` / `libgralloc_extra.so_o81`）に切り替え。
- **結果**: `SurfaceFlinger` がシェーダーキャッシュ生成（24 shaders / 70ms）まで完了し、`bootanimation`・`zygote`・`system_server`・Android 6.0 アプリ群の起動を確認。

---

## 3. 調査経緯メモ（修正前の `r8p0` 観測結果）

`libGLES_mali_r8p0.so` に切り替えた状態で `mali_probe60` を実行した結果：

```
[1] dlopen /system/lib/hw/gralloc.mt6580.so ...
  OK gralloc=0xb6f17824 HMI=0xb6db1020 id=gralloc name=Graphics Memory Allocator Module
  gralloc open(gpu0) = 0 dev=0xb6d14070
  gralloc open(fb0)  = 0 fb=0xb6d1e000
[2] dlopen /system/lib/egl/libGLES_mali.so ...
  OK mali=0xb6d804e4 bias=0xb65b5000 getDisplay=0xb661d5d8 init=0xb661d684
  before: [13a180]=0x00000000 [13a184]=0x3f800000
  calling eglGetDisplay(0)...
  after:  [13a180]=0x00000000 (mali+0x49a4b000) [13a184]=0x3f800000 (mali+0x8924b000)
  eglGetDisplay(0) = 0x0 (err=0x3000)
```

### 3.1 `open` / `ioctl` トレース結果
- [io_trace.c](../src/io_trace.c)（`svc #0` 直接呼び出しによる `open`, `openat`, `__open_2`, `ioctl` フック）を `LD_PRELOAD` して実行しても、**1 回もシステムコールが呼ばれないまま `0x0` を返している**。
- `libGLES_mali_r8p0.so` には `DT_INIT` / `DT_INIT_ARRAY` も存在しない。

### 3.2 Ghidra 解析による呼び出し経路 (`libGLES_mali_r8p0.so`)
`eglGetDisplay` (`0x000685d8`) の冒頭で失敗していることが確認できた：

1. `eglGetDisplay(0)` → `FUN_00067680(0xffff, 0, 0, iVar1)` へ進む前に、TLS 取得関数 **`FUN_0006d37c()`** を呼ぶ。
   - 実際に `FUN_00067680` 内で使われるグローバル関数ポインタ `DAT_0013a180` / `DAT_0013a184` が実行前後で `0x00000000` / `0x3f800000` のまま変化していないことから、`FUN_00067680` には入っていないことが確定。
2. `FUN_0006d37c()` の冒頭：
   ```c
   iVar1 = FUN_00068f80();
   if (iVar1 == 0) {
     return (void *)0x0;
   }
   ```
   ここで **`FUN_00068f80()`**（Mali グローバルコンテキスト初期化）が `0` を返しているため、`FUN_0006d37c()` が `0` を返し、`eglGetDisplay(0)` が `err=0x3000` (`EGL_SUCCESS`) のまま `0x0` を返して終了している。

---

## 4. 検証用ツール

- [mali_probe60.c](../src/mali_probe60.c): `gralloc` / `libGLES_mali.so` / `libEGL.so` の単体テスト、`SIGSEGV` 時のレジスタ・スタックダンプ、`DAT_0013a180`/`0x13a184` のメモリダンプ
- [io_trace.c](../src/io_trace.c): `svc #0` ベースの `LD_PRELOAD` 用 `open`/`ioctl` トレースライブラリ
- [build_mali_probe60.sh](../scripts/build_mali_probe60.sh): 上記 2 つのビルドスクリプト
- [disasm_mali.py](../scripts/disasm_mali.py): `llvm-mc` を使った部分逆アセンブルスクリプト

---

## 5. 次のステップ

- `SurfaceFlinger` + Mali-450 HW GPU・`bootanimation`・`system_server` の起動通過まで実機確認済み。
- 実機画面の表示・タッチ操作・音声・ADB (TCP:5555) の動作確認を進める。
