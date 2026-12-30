#!/bin/bash
# Local ACK 7.3.11 GKI build script (test1 / test2 / test4).
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
src=$root/src/common
variant=${VARIANT:-test1}
case "$variant" in
    test1) out=$root/out/gki-7311 ;;
    test2) out=$root/out/gki-7311-test2 ;;
    test4) src=$root/src/common-test4
           out=$root/out/gki-7311-test4 ;;
    test4b) src=$root/src/common-test4
            out=$root/out/gki-7311-test4b ;;
    *) exit 2 ;;
esac
export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C.UTF-8 RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib
export KBUILD_BUILD_HOST=build-host KBUILD_BUILD_USER=build-user KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="$(git -C "$root/src/common" show -s --format=%cD stable-tip)"
jobs=${JOBS:-10}
mkdir -p "$out"
exec 8>"$out/.buildlock"
flock -n 8
if [[ $variant == test2 || $variant == test4 || $variant == test4b ]]; then
    export KBUILD_KCONFIG="$out/Kconfig.pjz110"
    { printf '%s\n' "$(<"$src/Kconfig")"; printf '%s\n' "$(<"$root/configs/Kconfig.7311-media")"; } > "$KBUILD_KCONFIG"
fi
mk=(make -C "$src" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION= KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__)
date -Is
clang --version
rustc -vV
bindgen --version
pahole --version
"${mk[@]}" rustavailable
"${mk[@]}" gki_defconfig
if [[ $variant == test4 || $variant == test4b ]]; then
    GKI_MODS="MTD MTD_BLKDEVS MTD_BLOCK MTD_OOPS MTD_BLOCK2MTD MTD_OF_PARTS USB_EHSET_TEST_FIXTURE IR_SPI IIO_BUFFER_CB TLS PTP_1588_CLOCK_KVM DRM_LONTIUM_LT9611UXC COMMON_CLK_SCMI"
    NF_SW="IP_NF_TARGET_TTL IP6_NF_TARGET_HL NETFILTER_XT_MATCH_ADDRTYPE IP6_NF_NAT IP6_NF_TARGET_MASQUERADE IP_SET IP_SET_HASH_IP IP_SET_HASH_NET IP_SET_HASH_IPPORT IP_SET_HASH_NETPORT IP_SET_LIST_SET NETFILTER_XT_SET"
    cfg_args=()
    for c in $GKI_MODS; do cfg_args+=(-m "$c"); done
    for c in $NF_SW; do cfg_args+=(-e "$c"); done
    "$src/scripts/config" --file "$out/.config" \
        "${cfg_args[@]}" \
        -d STATIC_USERMODEHELPER \
        -e DEBUG_INFO_BTF -e MODULE_ALLOW_BTF_MISMATCH -e MEMCG_V1 \
        -e RUST -e GENDWARFKSYMS -d MODULE_SIG_SHA1 -e MODULE_SIG_SHA256 \
        --set-val LOG_BUF_SHIFT 18 \
        -m CORESIGHT -e PID_IN_CONTEXTIDR -e CMDLINE_EXTEND \
        -e TMPFS_XATTR -e TMPFS_POSIX_ACL -e RD_ZSTD -e PSTORE_RAM \
        --set-str LOCALVERSION "-bushi.love-$variant" -d LOCALVERSION_AUTO
    if [[ $variant == test4b ]]; then
        "$src/scripts/config" --file "$out/.config" \
            -d CFI -d KASAN -d KFENCE -d SHADOW_CALL_STACK -d HARDENED_USERCOPY \
            -d UBSAN -d FORTIFY_SOURCE -d ARM64_SVE -d ARM64_SME -d ARM_SPE_PMU -d PANIC_ON_OOPS \
            --set-str CMDLINE "console=ttynull stack_depot_disable=on cgroup_disable=pressure kasan.stacktrace=off kvm-arm.mode=protected bootconfig"
    fi
else
    "$src/scripts/config" --file "$out/.config" --set-str LOCALVERSION "-bushi.love-$variant" -d LOCALVERSION_AUTO
fi
# The shared SoC patch now relies on built-in hwmon for qti_amoled_ecm.
"$src/scripts/config" --file "$out/.config" -e HWMON
"${mk[@]}" olddefconfig
for key in ARM64 ARM64_4K_PAGES HWMON MODULES MODVERSIONS RUST ANDROID_BINDER_IPC_RUST ASHMEM_RUST; do
    grep -Fx "CONFIG_$key=y" "$out/.config" || { echo "Missing $key" >&2; exit 1; }
done
if [[ $variant == test2 || $variant == test4 || $variant == test4b ]]; then
    for key in DRM_CLIENT DRM_DISPLAY_HELPER DRM_DISPLAY_DP_HELPER DRM_DISPLAY_HDCP_HELPER DRM_DISPLAY_HDMI_HELPER DRM_BRIDGE_CONNECTOR; do
        grep -Fx "CONFIG_$key=y" "$out/.config" || { echo "Missing $key" >&2; exit 1; }
    done
fi
if [[ $variant == test4 || $variant == test4b ]]; then
    for key in MEMCG_V1 DEBUG_INFO_BTF MODULE_ALLOW_BTF_MISMATCH MODULE_SIG_SHA256 CMDLINE_EXTEND PID_IN_CONTEXTIDR TMPFS_XATTR TMPFS_POSIX_ACL RD_ZSTD PSTORE_RAM $NF_SW; do
        grep -Fx "CONFIG_$key=y" "$out/.config" || { echo "Missing test4 $key" >&2; exit 1; }
    done
    for key in $GKI_MODS CORESIGHT; do
        grep -Fx "CONFIG_$key=m" "$out/.config" || { echo "Missing test4 module $key" >&2; exit 1; }
    done
    grep -Eq '^CONFIG_SND_SOC_HDMI_CODEC=[ym]$' "$out/.config" || { echo "Missing SND_SOC_HDMI_CODEC" >&2; exit 1; }
    grep -Fx '# CONFIG_STATIC_USERMODEHELPER is not set' "$out/.config" || { echo "STATIC_USERMODEHELPER still on" >&2; exit 1; }
    grep -q '^CONFIG_CMDLINE=".*kvm-arm.mode=protected.*bootconfig' "$out/.config" || { echo "GKI CMDLINE lost" >&2; exit 1; }
fi
"${mk[@]}" -j"$jobs" Image modules
grep -Fx "7.3.11-bushi.love-$variant" "$out/include/config/kernel.release"
test -s "$out/arch/arm64/boot/Image"
test -s "$out/Module.symvers"
stage=$(mktemp -d "$root/out/modules-7311.XXXXXX")
"${mk[@]}" -j"$jobs" INSTALL_MOD_PATH="$stage" INSTALL_MOD_STRIP=1 modules_install
echo "Installed modules: $stage"
date -Is
