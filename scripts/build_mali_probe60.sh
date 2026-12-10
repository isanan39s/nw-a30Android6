#!/usr/bin/env bash
set -euo pipefail
ROOT="/home/sou/git/nw-a30Android4.4/android60"
SYSLIB="/tmp/a60_syslib"
mkdir -p "${SYSLIB}" "${ROOT}/out_bin"

/usr/sbin/debugfs -R "dump lib/libc.so ${SYSLIB}/libc.so" "${ROOT}/out/system.img"
/usr/sbin/debugfs -R "dump lib/libdl.so ${SYSLIB}/libdl.so" "${ROOT}/out/system.img"

clang --target=armv7a-linux-androideabi -mfloat-abi=softfp -fuse-ld=lld \
  -nostdlib -fPIE -pie -Os -Wl,--dynamic-linker=/system/bin/linker -Wl,--export-dynamic \
  -o "${ROOT}/out_bin/mali_probe60" "${ROOT}/src/mali_probe60.c" \
  -L"${SYSLIB}" -lc -ldl

clang --target=armv7a-linux-androideabi -mfloat-abi=softfp -fuse-ld=lld \
  -nostdlib -shared -fPIC -Os \
  -o "${ROOT}/out_bin/libio_trace.so" "${ROOT}/src/io_trace.c" \
  -L"${SYSLIB}" -lc -ldl

file "${ROOT}/out_bin/mali_probe60" "${ROOT}/out_bin/libio_trace.so"
