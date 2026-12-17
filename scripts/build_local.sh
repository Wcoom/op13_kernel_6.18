#!/bin/bash
# build_local.sh: One-command local build pipeline for OnePlus 13 (SM8750) ACK 6.18 LTS kernel.
# Based on palazik/op13_kernel_6.18 test-92 + stock_boot.sh (092720a) with local customizations:
# - OP13_PERF=0 (official GKI hardening preserved: CFI, FORTIFY_SOURCE, STACKPROTECTOR_STRONG, UBSAN)
# - Official GKI name: 6.18.68-android17-6-4k
# - Built-in KernelSU (CONFIG_KSU=y), NoMount, fgetpriority, HMBird II, mm_osvelte fix
# - Standalone nakixii/linux memcomp (0001-0014, default lz4, ZRAM=n/ZSWAP=n, drops OnePlus zram modules)
# - Standalone BBRv3 + fq defaults, all block I/O schedulers disabled (default: none)
# - ACK security patches (patches/security/)
# - AVB boot security patch 2026-12-01 (with scripts/stock_boot.sh available for older ROM rollback)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

export OP13_PERF=${OP13_PERF:-0}
export OP13_MEMCOMP=${OP13_MEMCOMP:-1}
export OP13_LOGGER=${OP13_LOGGER:-0}

echo "=== [1/9] Sources & Toolchain ==="
bash scripts/fetch.sh
bash scripts/get_clang.sh

echo "=== [2/9] Build GKI Kernel (with built-in KernelSU & fgetpriority) ==="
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

echo "=== [9/9] Build AVB Boot Images & Verify ==="
bash scripts/build_bootimg.sh
bash scripts/check_op15_fallback.sh

mkdir -p dist
cp -f out/boot/boot-full.img out/boot/boot.img out/boot/diag-nolayer.img dist/
cp -f out/gki/include/config/kernel.release out/gki/.config dist/
[ -f src/pins.lock ] && cp -f src/pins.lock dist/

echo "=== DONE ==="
echo "Kernel release: $(cat dist/kernel.release)"
ls -lh dist/boot-full.img dist/boot.img dist/diag-nolayer.img
sha256sum dist/boot-full.img dist/boot.img
