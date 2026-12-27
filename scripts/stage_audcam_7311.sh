#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VARIANT=${VARIANT:-test2}
work=$(realpath "$1")
vendor_work=$(realpath "$2")
out=$PWD/out/gki-7311-$VARIANT
release=$([[ $VARIANT == release ]] && echo 7.3.11-bushi.love || echo 7.3.11-bushi.love-$VARIANT)
export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

rm -rf "$work/stage" "$work/soc" "$work/media" "$work/vendor_work"
cp -a "$vendor_work/stage" "$work/stage"
cp -a "$vendor_work/soc" "$work/soc"
cp "$vendor_work/media.dirs" "$work/media.dirs"
cp "$vendor_work/vendor.dirs" "$work/vendor.dirs"
cp "$vendor_work/vendor.list" "$work/vendor.list"
ln -sfn "$(realpath "$vendor_work/media")" "$work/media"
ln -sfn "$vendor_work" "$work/vendor_work"

dest=$work/stage/lib/modules/$release/updates
test -s "$work/logs/modules.built"
: > "$work/audcam.list"
: > "$work/audcam.dirs"
while IFS='|' read -r name ko; do
    test -s "$ko"
    base=${ko##*/}
    file=$dest/$base
    test ! -e "$file"
    llvm-strip --strip-debug -o "$file" "$ko"
    "$out/scripts/sign-file" sha256 "$out/certs/signing_key.pem" "$out/certs/signing_key.x509" "$file"
    echo "$base" >> "$work/audcam.list"
    echo "obj/$name" >> "$work/audcam.dirs"
done < "$work/logs/modules.built"

LC_ALL=C sort -u -o "$work/audcam.list" "$work/audcam.list"
depmod -b "$work/stage" -e -E "$out/Module.symvers" "$release" 2>"$work/depmod.log"
if [[ -s $work/depmod.log ]]; then
    head -40 "$work/depmod.log" >&2
    exit 1
fi
python3 -I scripts/verify_soc_7311.py "$work"
python3 -I scripts/check_audcam_7311.py "$work" "$vendor_work"
echo "Verified audcam stage: $work/stage"
