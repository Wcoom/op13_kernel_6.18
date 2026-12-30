#!/bin/bash
# Prepare src/common-test4-mc from a verified src/common (4788aa775571eec24e297525193cf89fd848d262)
# by applying the OnePlus 13 7.3.11 GKI patch series in order.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
BASE=${1:-$ROOT/src/common}
DEST=${2:-$ROOT/src/common-test4-mc}

test -d "$BASE/.git" || {
    echo "prepare_op13_gki_7311: run scripts/prepare_gki_7311.sh first ($BASE missing)" >&2
    exit 1
}
test ! -e "$DEST" || {
    echo "prepare_op13_gki_7311: destination already exists: $DEST" >&2
    exit 1
}

git clone --shared "$BASE" "$DEST"
git -C "$DEST" switch -c op13-7.3.11

PATCHES=(
    ack-7311-op13-boot.patch
    ack-7311-op13-ramoops-dt.patch
    ack-7311-op13-nvmem.patch
    ack-7311-op13-ucsi.patch
    ack-7311-op13-memcomp.patch
    ack-7311-op13-memcomp-fix.patch
    ack-7311-op13-memcomp-swap.patch
    ack-7311-op13-mthp-64k.patch
    ack-7311-op13-rust-binder.patch
    ack-7311-op13-bore.patch
    ack-7311-op13-f2fs-ptshare.patch
    ack-7311-op13-bbr3.patch
    ack-7311-op13-fq-guard.patch
    ack-7311-op13-mm-arm64-backports.patch
    ack-7311-op13-fs-gpio-fixes.patch
    ack-7311-op13-modload-order.patch
    ack-7311-op13-autofdo.patch
    ack-7311-op13-ptshare.patch
    ack-7311-op13-hans.patch
    ack-7311-op13-oryon-tune.patch
    ack-7311-op13-sched.patch
    ack-7311-op13-autoswap.patch
)
if [[ ${WITH_KSU:-1} == 1 ]]; then
    PATCHES+=(ack-7311-op13-ksu.patch)
fi
if [[ ${WITH_NOMOUNT:-1} == 1 ]]; then
    PATCHES+=(ack-7311-op13-nomount.patch)
fi

for p in "${PATCHES[@]}"; do
    echo "prepare_op13_gki_7311: applying scripts/$p"
    git -C "$DEST" apply --verbose "$ROOT/scripts/$p"
done

echo "prepare_op13_gki_7311: ready -> $DEST"
