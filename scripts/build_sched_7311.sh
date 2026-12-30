#!/bin/bash
# Run from the release tree after the SoC and vendor stages, before depmod.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
C=$ROOT/src/common-test4-mc
O=$ROOT/out/gki-7311-release
[[ $# == 5 ]] || { echo 'usage: build_sched_7311.sh K SOC_WORK MEDIA_WORK VENDOR_WORK AUDCAM_WORK' >&2; exit 2; }
K=$(realpath "$1")
S=$(realpath "$2/soc")
CONF=$(realpath "$4/vendor/soc-autoconf.h")
# No imports from Media or Audcam. Avoid feeding their unrelated symvers to modpost.
test -d "$3" && test -d "$5" && test -d "$K" || exit 2
test -s "$CONF" && test -s "$S/Module.symvers" && test -s "$O/Module.symvers" || exit 2
test -s "$O/vmlinux" && test -s "$O/Kconfig.pjz110" && test -x "$O/scripts/sign-file" &&
    test -s "$O/certs/signing_key.pem" && test -s "$O/certs/signing_key.x509" || exit 2
REL=$(head -1 "$O/include/config/kernel.release")
[[ "$REL" == 7.3.11-bushi.love ]] || { echo "sched: wrong release $REL" >&2; exit 1; }
for opt in ARM64 RUST MODULES MODULE_SIG_SHA256 TRACEPOINTS SCHED_CLASS_EXT SCHED_BORE ANDROID_VENDOR_HOOKS ANDROID_VENDOR_OEM_DATA \
        ANDROID_BINDER_IPC_RUST ARCH_WANTS_DYNAMIC_TASK_STRUCT CGROUP_SCHED FAIR_GROUP_SCHED \
        SYSCTL UCLAMP_TASK CONFIGFS_FS BPF_SYSCALL DEBUG_INFO_BTF DEBUG_INFO_BTF_MODULES MODULE_SIG MODVERSIONS; do
    grep -qx "CONFIG_$opt=y" "$O/.config" || { echo "sched: need CONFIG_$opt=y" >&2; exit 1; }
done
for sym in __tracepoint_android_vh_mpam_set op13_scx_find_user_dsq __tracepoint_android_vh_op13_binder_receive \
        __tracepoint_android_rvh_replace_next_task_fair __tracepoint_android_vh_switching_to_scx; do
    grep -Fq $'\t'"$sym"$'\tvmlinux\t' "$O/Module.symvers" || { echo "sched: missing GKI export $sym" >&2; exit 1; }
done
for mod in minidump socinfo mpam; do
    test -s "$K/$mod.ko" || { echo "sched: missing $mod.ko" >&2; exit 1; }
done
export KBUILD_KCONFIG="$O/Kconfig.pjz110"
unset KBUILD_MODPOST_WARN KBUILD_MODPOST_NOFINAL KBUILD_EXTRA_SYMBOLS
W=$(mktemp -d "$ROOT/out/sched-7311.XXXXXX")
echo "Scheduler work: $W"
bash "$ROOT/scripts/stage_sched_7311.sh" "$S" "$W"
python3 -I "$ROOT/scripts/check_sched_7311.py" --sources "$C" "$W"
mkdir "$W/signed"
# Private OP13 headers precede the flattened SoC tree's OP15 versions.
CPU=$W/cpu
INC="-nostdinc -I$W/inc -I$CPU/sched -I$CPU -I$W/hmbird -I$S/include -I$S/include/uapi"
INC+=" -I$CPU/sched/sched_assist -I$CPU/sched/frame_boost -I$W/walt"
INC+=" -I$S/drivers/cpuidle/governors -idirafter $C"
SYMS=$S/Module.symvers
build_sched_module() {
    local dir=$W/$1 name=$2 ko=$W/signed/$2.ko
    [[ ! -e "$K/$name.ko" && ! -e "$K/${name//-/_}.ko" && ! -e "$K/${name//_/-}.ko" ]] || {
        echo "sched: refusing duplicate $name" >&2
        exit 1
    }
    make -C "$C" O="$O" M="$dir" ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION= \
        KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__ KBUILD_EXTRA_SYMBOLS="$SYMS" \
        NOSTDINC_FLAGS="$INC" KCFLAGS="-include $CONF -Wno-error=missing-prototypes -Wno-error=unused-function" \
        -j"${JOBS:-10}" modules 2>&1 | tee "$W/$name.log"
    test -s "$dir/$name.ko"
    test -f "$dir/Module.symvers"
    SYMS+=" $dir/Module.symvers"
    llvm-strip --strip-debug -o "$ko" "$dir/$name.ko"
    "$O/scripts/sign-file" sha256 "$O/certs/signing_key.pem" "$O/certs/signing_key.x509" "$ko"
    [[ $(modinfo -F vermagic "$ko") == "$REL "* ]]
    [[ -n $(modinfo -F signer "$ko") && $(modinfo -F sig_hashalgo "$ko") == sha256 ]]
    if [[ $name == oplus_bsp_sched_ext ]]; then
        llvm-readelf -S -W "$ko" > "$W/hmbird.sections"
        grep -q ' \.BTF ' "$W/hmbird.sections" || { echo 'sched: missing HMBird kfunc BTF' >&2; exit 1; }
    fi
}
build_sched_module cpu/sched/sched_assist oplus_bsp_sched_assist
build_sched_module cpu/sched/frame_boost oplus_bsp_frame_boost
build_sched_module cpu/oplus_overload oplus_bsp_task_overload
build_sched_module cpu/cpufreq_bouncing cpufreq_bouncing
build_sched_module walt sched-walt
build_sched_module cpu_mpam cpu_mpam
build_sched_module penalty sched-penalty
build_sched_module cpu/close_loop oplus_bsp_close_loop
build_sched_module hmbird oplus_bsp_sched_ext
python3 -I "$ROOT/scripts/check_sched_7311.py" --modules "$O/Module.symvers" "$K" "$W/signed" | tee "$W/crc.txt"
cp "$W/signed/"*.ko "$K/"
