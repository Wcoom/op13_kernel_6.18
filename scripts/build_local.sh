#!/bin/bash
# build_local.sh: One-command local build pipeline for OnePlus 13 (SM8750) ACK 6.18 LTS + 6.18.71 kernel.
# Based on palazik/op13_kernel_6.18 test-99 + latest ACK android17-6.18 + Linux 6.18.71 mainline:
# - OP13_PERF=1 + OP13_HARDENED=1 (full official GKI hardening preserved: CFI, FORTIFY_SOURCE,
#   STACKPROTECTOR_STRONG, SHADOW_CALL_STACK, UBSAN, KFENCE+DEFERRABLE, KASAN_HW_TAGS, HARDENED_USERCOPY,
#   SLAB_FREELIST_HARDENED/RANDOM, Rust Binder)
# - Official GKI name: 6.18.71-android17-6-4k + real English UTC build timestamp
# - Google official ACK AutoFDO profile (src/common/gki/aarch64/afdo/kernel.afdo) + O2/O3 hybrid
#   (-O2 global default + -O3 -mno-global-merge on hot kernel paths & 18 hot vendor modules)
# - Built-in latest KernelSU (CONFIG_KSU=y), NoMount, fgetpriority, HMBird II, mm_osvelte fix,
#   rmnet_ipa 32 mux channels, gamepad force-feedback, CoreSight/haptics/smcinvoke/ADSP-100W/modem/GSI fixes,
#   fw_devlink=on + GDSC GENPD_FLAG_NO_STAY_ON standby power fixes
# - nakixii/linux memcomp (0001-0016 incl. direct LZ4 + 64B samefill scan, ZRAM=n/ZSWAP=n) + swappiness=0/mincore
# - 21 Linux 6.19-7.4 hot-path backports (incl. SLUB sheaves everywhere + per-VMA madvise), Oryon BBML2,
#   per-VMA lock page-fault retry, NEON LZ4, Oryon -mcpu=oryon-1 / 16B align / 2MB hot text / binder_debug
# - BBRv3 + fq + CAKE/ETS, strictly NO block I/O schedulers (pure none)
# - Google Clang r596125 (22.0.2) propagated via make -j$(nproc) + RAM tmpfs temp/staging acceleration
# - AVB boot images (boot-full.img, boot.img, diag-nolayer.img) + AnyKernel3 zip (AnyKernel3-op13.zip)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

export OP13_PERF=${OP13_PERF:-1}
export OP13_HARDENED=${OP13_HARDENED:-1}
export OP13_MEMCOMP=${OP13_MEMCOMP:-1}
export OP13_LOGGER=${OP13_LOGGER:-0}
export JOBS=${JOBS:-$(nproc)}
export OP13_RAM_TMP=${OP13_RAM_TMP:-/dev/shm/op13-kbuild-tmp}
trap 'rm -rf "$OP13_RAM_TMP"' EXIT

echo "=== [1/9] Sources & Toolchain (JOBS=$JOBS, RAM_TMP=$OP13_RAM_TMP) ==="
bash scripts/fetch.sh
bash scripts/get_clang.sh

echo "=== [2/9] Build GKI Kernel (Google AutoFDO + O2/O3 hybrid + built-in KernelSU & fgetpriority) ==="
bash scripts/build_gki.sh

echo "=== [3/9] Build SoC Modules (sun) ==="
bash scripts/build_soc.sh

echo "=== [4/9] Build Qualcomm Techpack Modules ==="
bash scripts/build_tp.sh

echo "=== [5/9] Build OnePlus Boot Modules ==="
bash scripts/build_oplus.sh

echo "=== [6/9] Build OnePlus Extra Modules (touch) ==="
bash scripts/build_extra.sh

echo "=== [7/9] Build OnePlus Vendor Drivers & WALT ==="
bash scripts/build_vendor.sh

echo "=== [8/9] Build OnePlus 13 Display Driver ==="
bash scripts/build_display.sh

echo "=== [9/9] Build AVB Boot Images, AnyKernel3 Zip & Verify ==="
bash scripts/build_bootimg.sh
bash scripts/build_ak3.sh
bash scripts/check_op15_fallback.sh

mkdir -p dist
cp -f out/boot/boot-full.img out/boot/boot.img out/boot/diag-nolayer.img out/boot/AnyKernel3-op13.zip dist/
cp -f out/gki/include/config/kernel.release out/gki/.config dist/
[ -f src/pins.lock ] && cp -f src/pins.lock dist/

echo "=== DONE ==="
echo "Kernel release: $(cat dist/kernel.release)"
echo "KernelSU: $(git -C src/KernelSU-LKM describe --tags 2>/dev/null || true) ($(git -C src/KernelSU-LKM rev-parse --short HEAD 2>/dev/null || true))"
ls -lh dist/boot-full.img dist/boot.img dist/diag-nolayer.img dist/AnyKernel3-op13.zip
sha256sum dist/boot-full.img dist/boot.img dist/AnyKernel3-op13.zip
