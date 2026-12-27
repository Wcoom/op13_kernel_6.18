#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export VARIANT=${VARIANT:-test2}
root=$PWD
base=${AUDCAM_BASE:-$([[ -d $root/port/audcam ]] && echo "$root/port/audcam" || echo "$root/../port/audcam")}
soc_work=$(realpath "${1:?supply verified SoC work directory}")
vendor_work=$(realpath "${2:?supply verified vendor work directory}")
release=$([[ $VARIANT == release ]] && echo 7.3.11-bushi.love || echo 7.3.11-bushi.love-$VARIANT)

test -s "$soc_work/verified.tsv"
test -s "$vendor_work/verified.tsv"
test -d "$vendor_work/stage/lib/modules/$release"

audcam_base=9765eb5c8c3059e4e2dcd9ea77665314597ae92e
has_audcam_git=0
if git -C "$base" rev-parse --verify -q "${audcam_base}^{tree}" >/dev/null 2>&1; then
    test "$(git -C "$base" rev-parse "${audcam_base}^{tree}")" = 129795a8ccb43103264c03a82f4d67f75198a109
    has_audcam_git=1
else
    test -s "$base/soc-autoconf.h" && test -d "$base/late_soc" && test -d "$base/vendor/qcom/opensource/audio-kernel"
fi

work=$(mktemp -d "$root/out/audcam-7311.XXXXXX")
echo "Audcam work: $work"
export SOC_WORK=$soc_work VENDOR_WORK=$vendor_work AUDCAM_SRC=$work/audcam AUDCAM_OUT=$work AUDCAM_LOG=$work/logs
mkdir -p "$AUDCAM_SRC" "$AUDCAM_LOG"
if (( has_audcam_git )); then
    git -C "$base" archive "$audcam_base" | tar -x -C "$AUDCAM_SRC"
else
    tar -C "$base" --exclude=.git -cf - . | tar -x -C "$AUDCAM_SRC"
fi
(cd "$AUDCAM_SRC"
 export GIT_CEILING_DIRECTORIES="$work"
 git -c core.whitespace=cr-at-eol apply --check "$root/scripts/audcam-7311.patch"
 git -c core.whitespace=cr-at-eol apply "$root/scripts/audcam-7311.patch"
)
bash scripts/build_audcam_7311.sh
test "$(wc -l < "$AUDCAM_LOG/modules.built")" = 64
bash scripts/stage_audcam_7311.sh "$work" "$vendor_work"
