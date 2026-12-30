#!/bin/bash
# Stage only source. Can also be run without a kernel build for a patch replay.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
S=$(realpath "${1:?SOC_WORK/soc}")
W=$(realpath "${2:?empty staging directory}")
test -d "$W" && test -z "$(ls -A "$W")" || { echo "sched: need empty $W" >&2; exit 1; }
src=${SCHED_SRC:-$ROOT/src}

# Extract immutable objects even if a local checkout has been prepared in place.
extract_sched_source() {
    local repo=$src/$1 prefix=$2 out=$3 rev
    rev=$(awk -v key="src/$1" '$1 == key {print $3}' "$ROOT/configs/sources.lock")
    [[ $rev =~ ^[0-9a-f]{40}$ ]] || { echo "sched: invalid pin for $1" >&2; exit 1; }
    shift 3
    mkdir -p "$W/$out"
    git -C "$repo" archive "$rev:$prefix" "$@" | tar -x -C "$W/$out"
}
extract_sched_source mods8750 vendor/oplus/kernel/cpu cpu \
    sched/sched_assist sched/frame_boost sched/sched_tune/tune.h cpufreq_bouncing oplus_overload close_loop
extract_sched_source msm8750 kernel/sched/walt penalty penalty.c penalty.h
extract_sched_source hmbird vendor_ext/oplus_bsp_sched_ext hmbird .
mkdir -p "$W/walt" "$W/inc/linux/sched" "$W/cpu_mpam"
# Both modules access mpam_part_id through the patched OP13 WALT header.
cp "$S/drivers/soc/qcom/mpam/cpu_mpam.c" "$W/cpu_mpam/"
cp "$S/include/linux/sched/walt.h" "$W/inc/linux/sched/"
cp "$S"/kernel/sched/walt/*.[ch] "$W/walt/"
cd "$W"
export GIT_CEILING_DIRECTORIES="$(dirname "$W")"
# No OP15 task headers or board /proc-only sched_ext driver in the overlay.
cp hmbird/hmbird_common.h cpu/sched/sched_assist/
# The vendor archives use CRLF here. Keep patches portable on LF checkouts.
sed -i 's/\r$//' cpu/sched/sched_assist/sa_ddl.[ch] penalty/penalty.[ch]
git -c core.whitespace=cr-at-eol apply --check "$ROOT/scripts/sched-7311.patch"
git -c core.whitespace=cr-at-eol apply "$ROOT/scripts/sched-7311.patch"
test -s walt/Kbuild && test -s cpu_mpam/Kbuild && test -s hmbird/Kbuild && test -s cpu/sched/sched_assist/Kbuild || exit 1
ln -s ../../cpu/sched/sched_assist/sa_common.h inc/linux/sa_common.h
ln -s ../../cpu/cpufreq_bouncing/cpufreq_bouncing.h inc/linux/cpufreq_bouncing.h
ln -s ../../cpu/oplus_overload/task_overload.h inc/linux/task_overload.h
