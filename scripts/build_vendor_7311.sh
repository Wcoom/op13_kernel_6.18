#!/bin/bash
# Build OP13 PJZ110 vendor modules against 7.3.11-bushi.love-test2 GKI + SoC + Media.
set -euo pipefail
cd "$(dirname "$0")/.."
K=$PWD
variant=${VARIANT:-test2}
C=$K/src/$([[ $variant == release ]] && echo common-test4-mc || ([[ $variant == test4 || $variant == test4b ]] && echo common-test4 || echo common))
O=$K/out/gki-7311-$variant
export KBUILD_KCONFIG="$O/Kconfig.pjz110"

T=$(realpath "${VENDOR_SRC:-$K/../port/vendor}")
MEDIA_WORK=$(realpath "${MEDIA_WORK:?set MEDIA_WORK to verified test2 media work dir}")
SOC_WORK=$(realpath "${SOC_WORK:?set SOC_WORK to verified test2 SoC work dir}")
MEDIA_SRC=$MEDIA_WORK/media
S=$SOC_WORK/soc
OUT=${VENDOR_OUT:-$K/out/vendor-dev}
L=${VENDOR_LOG:-$OUT/logs}
OBJ=$OUT/obj
mkdir -p "$L" "$OBJ"

export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib LC_ALL=C.UTF-8
unset KBUILD_MODPOST_WARN KBUILD_MODPOST_NOFINAL KBUILD_EXTRA_SYMBOLS

# Base Module.symvers: SoC + all 15 Media subprojects
SYMS="$S/Module.symvers"
while read -r mdir; do
    if [[ -s $MEDIA_SRC/$mdir/Module.symvers ]]; then
        SYMS+=" $MEDIA_SRC/$mdir/Module.symvers"
    fi
done < "$MEDIA_WORK/media.dirs"

CONF=$T/soc-autoconf.h
test -s "$CONF"

BASE_INC="-nostdinc -I$T/inc -I$S/include -I$S/include/uapi -I$S/drivers/pinctrl/qcom -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include/uapi -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include/uapi/synx/media -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/hw_fence/include -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/sync_fence/include -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/msm_ext_display/include -I$MEDIA_SRC/vendor/qcom/opensource/dsp-kernel/include -I$MEDIA_SRC/vendor/qcom/opensource/mmrm-driver/include -idirafter $T/inc8750 -idirafter $C -idirafter $S"

# Format: batch|kind|name|dir|extra_opts|extra_defs
# kind: bzl (uses OPMOD=name with Kbuild.<name>), mk (plain Makefile with extra_opts)
SPECS=(
    # --- Batch 1: Boot manifest, feedback, magcvr, tri_key, biometrics, haptics, sensors/IR, NFC, power/radio/sync (31) ---
    "b1|mk|bootloader_log|vendor/oplus/kernel/boot/bootloader_log|CONFIG_OPLUS_FEATURE_BOOTLOADER_LOG=m|"
    "b1|mk|oplus_mdmfeature|vendor/oplus/hardware/radio/kernel/mdmfeature|CONFIG_OPLUS_FEATURE_MDMFEATURE=m|-DCONFIG_OPLUS_SYSTEM_KERNEL_QCOM=1 -I$T/vendor/oplus/hardware/radio/kernel/mdmfeature"
    "b1|bzl|kernel_fb|vendor/oplus/kernel/dft/bazel||"
    "b1|bzl|oplus_mm_kevent|vendor/oplus/kernel/multimedia/feedback/bazel||"
    "b1|bzl|oplus_mm_kevent_fb|vendor/oplus/kernel/multimedia/feedback/bazel||"
    "b1|bzl|oplus_magcvr_notify|vendor/oplus/kernel/device_info/magtransfer||"
    "b1|bzl|oplus_magnetic_cover|vendor/oplus/kernel/device_info/magnetic_cover||"
    "b1|bzl|oplus_magcvr_ak09973|vendor/oplus/kernel/device_info/magnetic_cover||"
    "b1|bzl|oplus_magcvr_mkh100a|vendor/oplus/kernel/device_info/magnetic_cover||"
    "b1|bzl|oplus_magcvr_mxm1120|vendor/oplus/kernel/device_info/magnetic_cover||"
    "b1|bzl|oplus_bsp_tri_key|vendor/oplus/kernel/device_info/tri_state_key||"
    "b1|bzl|oplus_ak09970|vendor/oplus/kernel/device_info/tri_state_key||"
    "b1|bzl|oplus_secure_common|vendor/oplus/secure/common/bsp/drivers/oplus_secure_common||"
    "b1|bzl|oplus_bsp_uff_fp_driver|vendor/oplus/secure/biometrics/fingerprints/bsp/uff/driver||"
    "b1|mk|haptic_feedback|vendor/oplus/kernel/vibrator/bazel/haptic_feedback|CONFIG_HAPTIC_FEEDBACK=m|-DCONFIG_HAPTIC_FEEDBACK_MODULE=1"
    "b1|mk|oplus_haptic|vendor/oplus/kernel/vibrator/bazel/oplus_haptic|CONFIG_AW_HAPTIC=m CONFIG_OPLUS_HAPTIC_COMMON=m CONFIG_SIH_HAPTIC=m|-DCONFIG_AW_HAPTIC_MODULE=1 -DCONFIG_OPLUS_HAPTIC_COMMON_MODULE=1 -DCONFIG_SIH_HAPTIC_MODULE=1"
    "b1|bzl|oplus_sensor_deviceinfo|vendor/oplus/sensor/kernel/qcom||"
    "b1|bzl|oplus_sensor_feedback|vendor/oplus/sensor/kernel/qcom||"
    "b1|bzl|oplus_sensor_interact|vendor/oplus/sensor/kernel/qcom||"
    "b1|bzl|oplus_sensor_ir_core|vendor/oplus/sensor/kernel/qcom||"
    "b1|bzl|oplus_sensor_kookong_ir_spi|vendor/oplus/sensor/kernel/qcom||"
    "b1|mk|oplus_nfc|vendor/oplus8850/kernel/nfc/oplus_nfc|CONFIG_OPLUS_NFC=m|-DCONFIG_OPLUS_NFC_MODULE=1"
    "b1|mk|nxp-nci|vendor/nxp/opensource/driver|CONFIG_NXP_NFC_I2C=m NFC_ROOT=$T/vendor/nxp/opensource/driver|-DCONFIG_NXP_NFC_I2C_MODULE=1"
    "b1|mk|stm_nfc_i2c|vendor/st/opensource/driver|NFC_ROOT=$T/vendor/st/opensource/driver|"
    "b1|mk|stm_st54se_gpio|vendor/st/opensource/eSE-driver|ESE_ROOT=$T/vendor/st/opensource/eSE-driver|"
    "b1|bzl|oplus_power_hook|vendor/oplus/kernel/power/power_hook||"
    "b1|bzl|oplus_rpmh_statics|vendor/oplus/kernel/power/rpmh||"
    "b1|bzl|oplus_standby_netlink|vendor/oplus/kernel/power/standby_netlink||"
    "b1|bzl|oplus_subsys_sleep_monitor|vendor/oplus/kernel/power/subsys_sleep_monitor/bazel||"
    "b1|bzl|horae_shell_temp|vendor/oplus/kernel/cpu/thermal||"
    "b1|bzl|oplus_ipa_thermal|vendor/oplus/kernel/cpu/thermal||"
    "b1|bzl|thermal_pa_adc|vendor/oplus/kernel/cpu/thermal||"
    "b1|bzl|oplus_mdmrst|vendor/oplus/hardware/radio/mdmrst/bazel||"
    "b1|bzl|oplus_sync_fence|vendor/oplus/kernel/graphics||"

    # --- Batch 2: OnePlus Original Charging & Battery Stack (6) ---
    "b2|bzl|oplus_cfg|vendor/oplus/kernel/charger/bazel||"
    "b2|bzl|ufcs_class|vendor/oplus/kernel/charger/bazel||"
    "b2|bzl|test_kit|vendor/oplus/kernel/charger/bazel||"
    "b2|bzl|oplus_chg_v2|vendor/oplus/kernel/charger/bazel||"
    "b2|mk|oplus_gauge_i2c_rst|vendor/oplus/kernel/charger/bazel/gauge_i2c_rst|CONFIG_OPLUS_I2C_RST_NOTIFY=m|-DCONFIG_OPLUS_I2C_RST_NOTIFY_MODULE=1"
    "b2|mk|oplus_wireless_pen|vendor/oplus/kernel/charger/bazel/wireless_pen|CONFIG_OPLUS_WIRELESS_PEN=m CONFIG_OPLUS_WIRELESS_PEN_CPS8601=m|-DCONFIG_OPLUS_WIRELESS_PEN_MODULE=1 -DCONFIG_OPLUS_WIRELESS_PEN_CPS8601_MODULE=1"

    # --- Batch 3: QCOM SPU, Video, EVA, DataIPA, RMNET, WLAN (Wi-Fi 7), BT (19) ---
    "b3|bzl|spcom|vendor/qcom/opensource/spu-kernel||"
    "b3|bzl|spss_utils|vendor/qcom/opensource/spu-kernel||"
    "b3|bzl|msm_video|vendor/qcom/opensource/video-driver||"
    "b3|bzl|msm_eva|vendor/qcom/opensource/eva-kernel||"
    "b3|bzl|smem_mailbox|vendor/qcom/opensource/data-kernel/drivers/smem-mailbox||"
    "b3|bzl|gsim|vendor/qcom/opensource/dataipa||"
    "b3|bzl|rmnet_mem|vendor/qcom/opensource/datarmnet-ext/mem||"
    "b3|bzl|ipam|vendor/qcom/opensource/dataipa||"
    "b3|bzl|ipanetm|vendor/qcom/opensource/dataipa||"
    "b3|bzl|rmnet_ctl|vendor/qcom/opensource/datarmnet||"
    "b3|bzl|rmnet_core|vendor/qcom/opensource/datarmnet||"
    "b3|bzl|cnss_utils|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|cnss_prealloc|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|cnss_nl|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|cnss_plat_ipc_qmi_svc|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|wlan_firmware_service|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|cnss2|vendor/qcom/opensource/wlan/platform||"
    "b3|bzl|qca_cld3_peach_v2|vendor/qcom/opensource/wlan/qcacld-3.0||"
    "b3|bzl|btpower|vendor/qcom/opensource/bt-kernel||"
)

filter=" $* "
: > "$L/modules.built"
ok=0
failed=0

for spec in "${SPECS[@]}"; do
    IFS='|' read -r batch kind name dir extra_opts extra_defs <<< "$spec"
    MO=$OBJ/$name
    if (( $# )) && [[ $filter != *" $batch "* && $filter != *" $name "* ]]; then
        if [[ -s $MO/Module.symvers ]]; then
            SYMS+=" $MO/Module.symvers"
        fi
        continue
    fi
    mkdir -p "$MO"
    rm -f "$MO/$name.ko" "$MO/${name//-/_}.ko"
    extra_make=()
    if [[ $kind == bzl ]]; then
        extra_make+=(OPMOD="$name")
    else
        extra_make+=(CONFIG_OPLUS_SYSTEM_KERNEL_QCOM=y)
    fi
    # Split extra_opts into array
    if [[ -n $extra_opts ]]; then
        read -ra opt_arr <<< "$extra_opts"
        extra_make+=("${opt_arr[@]}")
    fi
    kcflags="-Wno-error -include $CONF -DCONFIG_OPLUS_SYSTEM_KERNEL_QCOM=1"
    if [[ -n $extra_defs ]]; then
        kcflags+=" $extra_defs"
    fi

    rc=0
    make -k -j"${JOBS:-9}" -C "$C" O="$O" M="$T/$dir" MO="$MO" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
        LOCALVERSION= KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__ KERNEL_SRC="$C" KERNEL_ROOT="$C" \
        VENDOR_TREE="$T" MEDIA_SRC="$MEDIA_SRC" CONFIG_ARCH_SUN=y \
        KBUILD_EXTRA_SYMBOLS="$SYMS" NOSTDINC_FLAGS="$BASE_INC" KCFLAGS="$kcflags" \
        "${extra_make[@]}" modules >"$L/$name.log" 2>&1 || rc=$?

    ko=$(find "$MO" -maxdepth 3 -name "$name.ko" -o -name "${name//-/_}.ko" | head -1 || true)
    if (( rc == 0 )) && [[ -n $ko ]]; then
        echo "OK   [$batch] $name"
        echo "$name|$ko" >> "$L/modules.built"
        ok=$((ok + 1))
        if [[ -s $MO/Module.symvers ]]; then
            SYMS+=" $MO/Module.symvers"
        fi
    else
        echo "FAIL [$batch] $name (rc=$rc)"
        grep -m4 -E ': (fatal )?error:|^ERROR:|No rule|Error [0-9]' "$L/$name.log" | sed 's/^/     /' || true
        failed=$((failed + 1))
    fi
done

echo "Summary: ok=$ok failed=$failed"
exit "$failed"
