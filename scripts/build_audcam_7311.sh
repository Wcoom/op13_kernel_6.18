#!/bin/bash
# Build OP13 PJZ110 test3b modules (64): late-SoC flash/haptics, Audio (47+4), Camera (3), DataRMNET-ext (7).
set -euo pipefail
cd "$(dirname "$0")/.."
K=$PWD
variant=${VARIANT:-test2}
C=$K/src/$([[ $variant == release ]] && echo common-test4-mc || ([[ $variant == test4 || $variant == test4b ]] && echo common-test4 || echo common))
O=$K/out/gki-7311-$variant
export KBUILD_KCONFIG="$O/Kconfig.pjz110"

T=$(realpath "${AUDCAM_SRC:-$K/../port/audcam}")
VENDOR_WORK=$(realpath "${VENDOR_WORK:?set VENDOR_WORK to verified test3 vendor work dir}")
MEDIA_SRC=$(realpath "$VENDOR_WORK/media")
SOC_WORK=$(realpath "${SOC_WORK:?set SOC_WORK to verified test2 SoC work dir}")
S=$SOC_WORK/soc
OUT=${AUDCAM_OUT:-$K/out/audcam-dev}
L=${AUDCAM_LOG:-$OUT/logs}
OBJ=$OUT/obj
mkdir -p "$L" "$OBJ"

export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib LC_ALL=C.UTF-8
unset KBUILD_MODPOST_WARN KBUILD_MODPOST_NOFINAL KBUILD_EXTRA_SYMBOLS

# Base Module.symvers: SoC + Media + test3 Vendor (56)
SYMS="$S/Module.symvers"
while read -r mdir; do
    if [[ -s $MEDIA_SRC/$mdir/Module.symvers ]]; then
        SYMS+=" $MEDIA_SRC/$mdir/Module.symvers"
    fi
done < "$VENDOR_WORK/media.dirs"
while read -r vdir; do
    if [[ -s $VENDOR_WORK/$vdir/Module.symvers ]]; then
        SYMS+=" $VENDOR_WORK/$vdir/Module.symvers"
    fi
done < "$VENDOR_WORK/vendor.dirs"

CONF=$T/soc-autoconf.h
test -s "$CONF"

BASE_INC="-nostdinc -I$T/inc -I$S/include -I$S/include/uapi -I$S/drivers/pinctrl/qcom -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include/uapi -I$MEDIA_SRC/vendor/qcom/opensource/synx-kernel/include/uapi/synx/media -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/hw_fence/include -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/sync_fence/include -I$MEDIA_SRC/vendor/qcom/opensource/mm-drivers/msm_ext_display/include -I$MEDIA_SRC/vendor/qcom/opensource/dsp-kernel/include -I$MEDIA_SRC/vendor/qcom/opensource/mmrm-driver/include -I$MEDIA_SRC/vendor/qcom/opensource/securemsm-kernel -I$MEDIA_SRC/vendor/qcom/opensource/securemsm-kernel/include -I$MEDIA_SRC/vendor/qcom/opensource/securemsm-kernel/include/linux -idirafter $T/inc8750 -idirafter $C -idirafter $S"

SPECS=(
    "late|bzl|leds-qcom-flash|late_soc||"
    "late|bzl|leds-qti-flash|late_soc||"
    "late|bzl|qcom-hv-haptics|late_soc||"
    # External pdr_interface.ko supplies the lookup functions used by audio_pdr.c.
    "audio|bzl|q6_pdr_dlkm|vendor/qcom/opensource/audio-kernel||-DCONFIG_QCOM_PDR_HELPERS_MODULE=1"
    "audio|bzl|q6_notifier_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|snd_event_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|gpr_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|spf_core_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|adsp_loader_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_daemon|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|audpkt_ion_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|audio_pkt_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|audio_prm_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|swr_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|hdmi_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|swr_ctrl_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd_core_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_bt_swr_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_rx_macro_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_tx_macro_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_va_macro_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_wsa2_macro_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|lpass_cdc_wsa_macro_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd939x_slave_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd9xxx_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|mbhc_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd939x_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wsa883x_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wsa884x_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|sdca_registers_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd9378_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_extend|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_pa_manager|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_netlink|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_sipa|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|machine_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_aw87xxx|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_aw882xx|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_sipa_tuning|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|oplus_audio_tfa98xx_v6|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|pinctrl_lpi_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|q6_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|qmp_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|stub_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|swr_dmic_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|swr_haptics_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd9378_slave_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd938x_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|wcd938x_slave_dlkm|vendor/qcom/opensource/audio-kernel||"
    "audio|bzl|btfmcodec|vendor/qcom/opensource/bt-kernel||"
    "audio|bzl|btfm_slim_codec|vendor/qcom/opensource/bt-kernel||"
    "audio|bzl|bt_fm_swr|vendor/qcom/opensource/bt-kernel||"
    "audio|bzl|radio_i2c_rtc6226_qca|vendor/qcom/opensource/bt-kernel||"
    "cam|mk|oplus_camera_aw37004|msm8750/drivers/regulator/camera_aw37004|CONFIG_OPLUS_CAMERA_AW37004=m|-DCONFIG_OPLUS_CAMERA_AW37004_MODULE=1"
    "cam|bzl|camera|vendor/qcom/opensource/camera-kernel||"
    "cam|bzl|camera_extension|vendor/oplus/kernel/camera||"
    "rmnet|bzl|rmnet_aps|vendor/qcom/opensource/datarmnet-ext/aps||"
    "rmnet|bzl|rmnet_offload|vendor/qcom/opensource/datarmnet-ext/offload||"
    "rmnet|bzl|rmnet_perf|vendor/qcom/opensource/datarmnet-ext/perf||"
    "rmnet|bzl|rmnet_perf_tether|vendor/qcom/opensource/datarmnet-ext/perf_tether||"
    "rmnet|bzl|rmnet_sch|vendor/qcom/opensource/datarmnet-ext/sch||"
    "rmnet|bzl|rmnet_shs|vendor/qcom/opensource/datarmnet-ext/shs||"
    "rmnet|bzl|rmnet_wlan|vendor/qcom/opensource/datarmnet-ext/wlan||"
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
        AUDCAM_TREE="$T" MEDIA_SRC="$MEDIA_SRC" CONFIG_ARCH_SUN=y \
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
