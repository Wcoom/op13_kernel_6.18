#!/bin/bash
set -euo pipefail
NAME=${1:?supply subset name, e.g. core2}
[[ $NAME =~ ^[[:alnum:]_-]+$ ]] || exit 2
cd /home/bushi/kernel/build-7.3.11/kernel
ROOT=$PWD
C=$ROOT/src/common-test4
O=$ROOT/out/gki-7311-test4b
B=$ROOT/out/boot-test4b
RD=$B/stage/rd-$NAME
test -d "$RD"
if [[ ${OP13_NOMOUNT:-0} == 1 && ${OP13_KSU:-0} != 1 ]]; then
    echo "Use OP13_KSU=1 with OP13_NOMOUNT=1" >&2
    exit 2
fi
exec 8>"$O/.buildlock"
flock -n 8 || { echo "GKI build in progress" >&2; exit 1; }
# Pin the ABI of the completed Image + modules build before relinking.
cp "$O/Module.symvers" "$B/Module.symvers.$NAME.before"
python3 -I scripts/k618_stage_crc.py "$B/Module.symvers.$NAME.before" "$RD/lib/modules"
rm -f "$B/rd-$NAME.cpio.lz4" "$B/boot-$NAME.img"

export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C.UTF-8 RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib
export KBUILD_KCONFIG="$O/Kconfig.pjz110"
export KBUILD_BUILD_HOST=build-host KBUILD_BUILD_USER=build-user KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="$(git -C "$ROOT/src/common" show -s --format=%cD stable-tip)"
KMAKE=(make -C "$C" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION= KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__)

(cd "$RD" && find . -print0 | LC_ALL=C sort -z | cpio --null -H newc -o --owner=0:0 2>/dev/null) > "$B/initramfs-$NAME.cpio"
ls -lh "$B/initramfs-$NAME.cpio"

GKI_CMDLINE=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$C/arch/arm64/configs/gki_defconfig")
if [[ ${OP13_KSU:-0} == 1 ]]; then
    ksu=$ROOT/src/KernelSU-LKM
    pin=$(awk '$1 == "src/KernelSU-LKM" {print $3}' configs/sources.lock)
    test -n "$pin" && test -f "$ksu/kernel/Kbuild" || exit 1
    test "$(git -C "$ksu" rev-parse HEAD)" = "$pin"
    test -z "$(git -C "$ksu" status --porcelain -- kernel uapi)"
    test "$(realpath "$C/drivers/kernelsu")" = "$ksu/kernel"
    test -s "$O/usr/include/linux/unistd.h"
    test "$(git -C "$ksu" rev-parse --is-shallow-repository)" = false
    export KBUILD_KCONFIG="$B/Kconfig.$NAME"
    { printf '%s\n' "$(<"$O/Kconfig.pjz110")"; printf '\nsource "drivers/kernelsu/Kconfig"\n'; } > "$KBUILD_KCONFIG"
    if [[ ${OP13_NOMOUNT:-0} == 1 ]]; then
        nm=$ROOT/src/nomount
        nm_pin=$(awk '$1 == "src/nomount" {print $3}' configs/sources.lock)
        test -n "$nm_pin" && test -f "$nm/kernel/src/Kconfig" || exit 1
        test "$(git -C "$nm" rev-parse HEAD)" = "$nm_pin"
        test -z "$(git -C "$nm" status --porcelain -- kernel/src)"
        test "$(realpath "$C/fs/nomount")" = "$nm/kernel/src"
        grep -Eq '^#define[[:space:]]+NOMOUNT_BASE_VERSION[[:space:]]+"24"$' "$nm/kernel/src/nomount.h"
        printf '\nsource "fs/nomount/Kconfig"\n' >> "$KBUILD_KCONFIG"
    fi
fi
restore_cfg() {
    export KBUILD_KCONFIG="$O/Kconfig.pjz110"
    "$C/scripts/config" --file "$O/.config" --set-str INITRAMFS_SOURCE "" --set-str CMDLINE "$GKI_CMDLINE"
    "${KMAKE[@]}" olddefconfig > /dev/null 2>&1 || true
}
trap restore_cfg EXIT

"$C/scripts/config" --file "$O/.config" \
    --set-str INITRAMFS_SOURCE "$B/initramfs-$NAME.cpio" \
    -d INITRAMFS_FORCE \
    -e RD_ZSTD -e INITRAMFS_COMPRESSION_ZSTD \
    --set-str CMDLINE "$GKI_CMDLINE"
"${KMAKE[@]}" olddefconfig > /dev/null
if [[ ${OP13_KSU:-0} == 1 ]]; then
    grep -qx 'CONFIG_KSU=y' "$O/.config"
    for opt in DEBUG DISABLE_MANAGER DISABLE_POLICY; do
        grep -qx "# CONFIG_KSU_$opt is not set" "$O/.config"
    done
    if [[ ${OP13_NOMOUNT:-0} == 1 ]]; then
        grep -qx 'CONFIG_NOMOUNT=y' "$O/.config"
    fi
    cp "$O/.config" "$B/config-$NAME"
    "${KMAKE[@]}" -j10 security/selinux/ > "$B/selinux-$NAME.log" 2>&1
fi
"${KMAKE[@]}" -j10 Image > "$B/relink-$NAME.log" 2>&1 || { tail -30 "$B/relink-$NAME.log"; exit 1; }
cmp -s <(awk -F'\t' '$3 == "vmlinux"' "$B/Module.symvers.$NAME.before" | sort) <(sort "$O/vmlinux.symvers")

if [[ ${OP13_KSU:-0} == 1 ]]; then
    grep -Eq ' [tT] kernelsu_init(_early)?$' "$O/System.map"
    grep -F -- '-- KernelSU version:' "$B/relink-$NAME.log"
    test -s "$O/drivers/kernelsu/preinit/runner.elf"
    if [[ ${OP13_NOMOUNT:-0} == 1 ]]; then
        grep -Fx 'kernel/fs/nomount/nomount.ko' "$O/modules.builtin"
    fi
fi

RAMOOPS_ADDR=0xdffdbf000
RAMOOPS="op13_ramoops=0x240000@${RAMOOPS_ADDR} ramoops.mem_address=${RAMOOPS_ADDR} ramoops.mem_size=0x240000 ramoops.console_size=0x40000 ramoops.pmsg_size=0x200000 ramoops.record_size=0 ramoops.ftrace_size=0 ramoops.mem_type=0 ramoops.ecc=0 loglevel=7 ramoops.console_pin=${OP13_PIN:-98304}${OP13_START:+ ramoops.console_start=$OP13_START}"
BASE="printk.devkmsg=on log_buf_len=16M sysctl.kernel.panic_on_oops=0 panic=5 initcall_blacklist=qcom_geni_serial_init android_arch_task_struct_size=512 sched_proxy_exec=0 erofs.reserved_pages=64 restrict_cma_redirect=false sysctl.kernel.sched_util_clamp_min_rt_default=0 fw_devlink=on $RAMOOPS"
CMDLINE="${OP13_AUDIO_DIAG:+op13_audio_diag=$OP13_AUDIO_DIAG }${OP13_REBOOT:+reboot=$OP13_REBOOT }op13_deadline=60 op13_hold_reboot=${OP13_HOLD:-1} op13_modload_tolerate=1 driver_async_probe=synaptics_tcm_spi,synaptics_tcm_hbp oplus_bsp_synaptics_tcm2.async_probe=1 msm_drm.k618_bl_level=1433 $BASE panic=0"

python3 "$ROOT/tools/mkbootimg/mkbootimg.py" --header_version 4 --kernel "$O/arch/arm64/boot/Image" \
    --cmdline "$CMDLINE" -o "$B/boot-$NAME.img"
restore_cfg
trap - EXIT

ls -lh "$B/boot-$NAME.img"
cp -f "$B/boot-$NAME.img" "/mnt/d/StudioProjects/OP13-builds/7.3.11-bushi.love-test4b-BRINGUP/boot-$NAME.img"
echo "READY: boot-$NAME.img"
