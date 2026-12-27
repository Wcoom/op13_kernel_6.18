#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VARIANT=${VARIANT:-test2}
work=$(realpath "$1")
soc_work=$(realpath "$2")
out=$PWD/out/gki-7311-$VARIANT
release=$([[ $VARIANT == release ]] && echo 7.3.11-bushi.love || echo 7.3.11-bushi.love-$VARIANT)
export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
test ! -e "$work/stage"
cp -a "$soc_work/stage" "$work/stage"
dest=$work/stage/lib/modules/$release/updates
while read -r dir; do
    src=$work/media/$dir
    test -s "$src/modules.order"
    while read -r obj; do
        ko=${obj%.o}.ko
        file=$dest/${ko##*/}
        test ! -e "$file"
        llvm-strip --strip-debug -o "$file" "$src/$ko"
        "$out/scripts/sign-file" sha256 "$out/certs/signing_key.pem" "$out/certs/signing_key.x509" "$file"
    done < "$src/modules.order"
done < "$work/media.dirs"
depmod -b "$work/stage" -e -E "$out/Module.symvers" "$release" 2>"$work/depmod.log"
if [[ -s $work/depmod.log ]]; then
    head -40 "$work/depmod.log" >&2
    exit 1
fi
python3 -I scripts/verify_soc_7311.py "$work"
python3 -I scripts/check_media_7311.py "$work"
echo "Verified media stage: $work/stage"
