#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VARIANT=${VARIANT:-test2}
root=$PWD
base=${VENDOR_BASE:-$([[ -d $root/port/vendor ]] && echo "$root/port/vendor" || echo "$root/../port/vendor")}
soc_work=$(realpath "${1:?supply verified SoC work directory}")
media_work=$(realpath "${2:?supply verified media work directory}")
release=$([[ $VARIANT == release ]] && echo 7.3.11-bushi.love || echo 7.3.11-bushi.love-$VARIANT)

test -s "$soc_work/verified.tsv"
test -s "$media_work/verified.tsv"
test -d "$media_work/stage/lib/modules/$release"

vendor_base=09356f66c2c06bce50221ac82d0232955e648077
has_vendor_git=0
if git -C "$base" rev-parse --verify -q "${vendor_base}^{tree}" >/dev/null 2>&1; then
    test "$(git -C "$base" rev-parse "${vendor_base}^{tree}")" = bc4d88af49290795b81b0126c9c48d15e1c5ae02
    has_vendor_git=1
else
    test -s "$base/soc-autoconf.h" && test -d "$base/vendor/oplus"
fi

work=$(mktemp -d "$root/out/vendor-7311.XXXXXX")
echo "Vendor work: $work"
export SOC_WORK=$soc_work MEDIA_WORK=$media_work VENDOR_SRC=$work/vendor VENDOR_OUT=$work VENDOR_LOG=$work/logs
mkdir -p "$VENDOR_SRC" "$VENDOR_LOG"
if (( has_vendor_git )); then
    git -C "$base" archive "$vendor_base" | tar -x -C "$VENDOR_SRC"
else
    tar -C "$base" --exclude=.git -cf - . | tar -x -C "$VENDOR_SRC"
fi
(cd "$VENDOR_SRC"
 export GIT_CEILING_DIRECTORIES="$work"
 git -c core.whitespace=cr-at-eol apply --check "$root/scripts/vendor-7311.patch"
 git -c core.whitespace=cr-at-eol apply "$root/scripts/vendor-7311.patch"
)
bash scripts/build_vendor_7311.sh
test "$(wc -l < "$VENDOR_LOG/modules.built")" = 59
bash scripts/stage_vendor_7311.sh "$work" "$media_work"
