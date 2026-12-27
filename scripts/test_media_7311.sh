#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VARIANT=${VARIANT:-test2}
root=$PWD
base=${MEDIA_BASE:-$([[ -d $root/port/media ]] && echo "$root/port/media" || echo "$root/../port/media")}
soc_work=$(realpath "${1:?supply verified SoC work directory}")
out=$root/out/gki-7311-$VARIANT
release=$([[ $VARIANT == release ]] && echo 7.3.11-bushi.love || echo 7.3.11-bushi.love-$VARIANT)
test -s "$soc_work/verified.tsv"
test -d "$soc_work/stage/lib/modules/$release"
has_media_git=0
if git -C "$base" rev-parse --verify -q '2789f84d9b1f48dc30d189406392662b25105b2f^{tree}' >/dev/null 2>&1; then
    test "$(git -C "$base" rev-parse '2789f84d9b1f48dc30d189406392662b25105b2f^{tree}')" = c37388ac668d552bc2566a3c1f66290448d92f10
    has_media_git=1
else
    test -d "$base/vendor/qcom/opensource/display-drivers" && test -d "$base/board" && test -d "$base/touch"
fi
work=$(mktemp -d "$root/out/media-7311.XXXXXX")
echo "Media work: $work"
export SOC_WORK=$soc_work MEDIA_SRC=$work/media MEDIA_LOG=$work/logs
mkdir -p "$MEDIA_SRC" "$work/soc"
cp "$soc_work"/soc/{Module.symvers,modules.order} "$work/soc/"
if (( has_media_git )); then
    git -C "$base" archive 2789f84d9b1f48dc30d189406392662b25105b2f | tar -x -C "$MEDIA_SRC"
    touch_base=636eed8b29e91a8a3bc7d648338df9d220776573
    test "$(git -C "$base" rev-parse "$touch_base:touch")" = 41d25674a404932ff61c90be4648f413f6abd93c
    git -C "$base" archive "$touch_base" touch | tar -x -C "$MEDIA_SRC"
else
    tar -C "$base" --exclude=.git -cf - . | tar -x -C "$MEDIA_SRC"
fi
(cd "$MEDIA_SRC"
 export GIT_CEILING_DIRECTORIES="$work"
 git -c core.whitespace=cr-at-eol apply --check "$root/scripts/media-7311.patch"
 git -c core.whitespace=cr-at-eol apply "$root/scripts/media-7311.patch"
 git apply "$root/scripts/media-7311-drm.patch"
 git apply "$root/scripts/media-7311-r3.patch"
 test -s board/Kbuild
)
bash scripts/build_media_7311.sh
cp "$MEDIA_LOG/dirs" "$work/media.dirs"
test "$(wc -l < "$work/media.dirs")" = 15
bash scripts/stage_media_7311.sh "$work" "$soc_work"
