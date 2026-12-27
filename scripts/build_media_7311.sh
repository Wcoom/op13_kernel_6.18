#!/bin/bash
# Build the local SM8750 snapshot. Only use exports from this 7.3 build.
set -euo pipefail
cd "$(dirname "$0")/.."
K=$PWD
case ${VARIANT:-test1} in
    test1) suffix= ; C=$K/src/common ;;
    test2) suffix=-test2 ; C=$K/src/common ;;
    test4) suffix=-test4 ; C=$K/src/common-test4 ;;
    test4b) suffix=-test4b ; C=$K/src/common-test4 ;;
    release) suffix=-release ; C=$K/src/common-test4-mc ;;
    *) exit 2 ;;
esac
O=$K/out/gki-7311$suffix
if [[ $suffix ]]; then export KBUILD_KCONFIG="$O/Kconfig.pjz110"; fi
T=$(realpath "${MEDIA_SRC:-$K/../port/media}")
V=$T/vendor/qcom/opensource
S=$(realpath "${SOC_WORK:?select verified SoC work}/soc")
L=${MEDIA_LOG:-$T/logs}
mkdir -p "$L"
: > "$L/dirs"
test -s "$S/Module.symvers"
export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib LC_ALL=C.UTF-8
unset KBUILD_MODPOST_WARN KBUILD_MODPOST_NOFINAL KBUILD_EXTRA_SYMBOLS
inc="-nostdinc -I$T -I$V -I$S/include -I$S/include/uapi"
for i in synx-kernel/{msm/synx,include,include/uapi,include/uapi/synx/media} \
    mm-drivers/{hw_fence/include,hfi_core/inc,msm_ext_display/include,sync_fence/include} \
    securemsm-kernel/{hdcp,include,include/linux} securemsm-kernel dsp-kernel/include; do
    inc+=" -I$V/$i"
done
declare -A dirs=([synx]=synx-kernel [graphics]=graphics-kernel [secure]=securemsm-kernel
    [sync]=mm-drivers/sync_fence [ext]=mm-drivers/msm_ext_display [hw]=mm-drivers/hw_fence
    [mmrm]=mmrm-driver [dsp]=dsp-kernel [hfi]=mm-drivers/hfi_core [board]=board [display]=display-drivers)
dirs[fw]=kernelFwUpdate
dirs[olc]=olc
dirs[custom]=oplus_touchscreen_v2
dirs[touch]=synaptics_hbp
# Build hw_fence before synx so synx-driver resolves real synx_hwfence_* inter-op symbols.
order=(hw synx graphics secure sync ext mmrm dsp hfi board display fw olc custom touch)
sym=$S/Module.symvers
failed=0
for n in "${order[@]}"; do
    d=$V/${dirs[$n]}
    case $n in
        board) d=$T/board ;;
        fw|olc|custom|touch) d=$T/touch/${dirs[$n]} ;;
    esac
    if (( $# )) && [[ " $* " != *" $n "* ]]; then
        if [[ -s $d/Module.symvers ]]; then sym+=" $d/Module.symvers"; fi
        continue
    fi
    opts=()
    extra="$inc"
    flags="-Wno-error -include $T/tp-autoconf.h"
    case $n in
        synx)
            opts=(SYNX_ROOT="$d" CONFIG_QTI_HW_FENCE=y)
            flags+=" -DTARGET_SYNX_ENABLE=1 -DCONFIG_QTI_HW_FENCE=1";;
        graphics)
            opts=(KGSL_PATH="$d" CONFIG_QCOM_KGSL=m CONFIG_QCOM_KGSL_IDLE_TIMEOUT=80
                CONFIG_QCOM_KGSL_SORT_POOL=y CONFIG_QCOM_KGSL_CONTEXT_DEBUG=y
                CONFIG_QCOM_KGSL_IOCOHERENCY_DEFAULT=y CONFIG_QCOM_KGSL_SYNX=y CONFIG_ARM_SMMU=y)
            extra+=" -I$C/drivers/devfreq"
            flags+=" -include $d/gki_sun_gpuconf.h -DCONFIG_ARM_SMMU=1 -DCONFIG_QTI_HW_FENCE=1";;
        secure) opts=(SSG_MODULE_ROOT="$d" CONFIG_DISABLE_TEST_MODULES=y CONFIG_HW_RANDOM_MSM_LEGACY=n);;
        sync) opts=(SYNC_FENCE_ROOT="$V/mm-drivers/");;
        ext) opts=(MSM_EXT_DISPLAY_ROOT="$V/mm-drivers/");;
        hw)
            opts=(MSM_HW_FENCE_ROOT="$V/mm-drivers/" CONFIG_QTI_HW_FENCE=y
                CONFIG_QTI_HW_FENCE_USE_SYNX=y CONFIG_QTI_ENABLE_HW_FENCE_DEFAULT=y)
            flags+=" -DCONFIG_QTI_HW_FENCE=1 -DCONFIG_QTI_HW_FENCE_USE_SYNX=1 -DCONFIG_QTI_ENABLE_HW_FENCE_DEFAULT=1";;
        mmrm) opts=(MMRM_ROOT="$d");;
        # PDR is supplied by the external SoC stage. Select its real API in pdr.h.
        dsp) opts=(DSP_ROOT="$d"); flags+=" -DCONFIG_QCOM_PDR_HELPERS_MODULE=1";;
        hfi) opts=(MSM_HFI_CORE_ROOT="$V/mm-drivers/");;
        board|fw|olc|custom|touch) extra="-I$T/inc $inc"; flags="-Wno-error -include $T/board/soc-autoconf.h";;
        display) opts=(DISPLAY_ROOT="$d" CONFIG_DRM_MSM=m); extra="-I$T/inc $inc";;
    esac
    echo "${d#"$T/"}" >> "$L/dirs"
    rc=0
    make -k -j"${JOBS:-9}" -C "$C" O="$O" M="$d" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
        LOCALVERSION= KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__ KERNEL_SRC="$C" KERNEL_ROOT="$C" \
        CONFIG_ARCH_SUN=y KBUILD_EXTRA_SYMBOLS="$sym" NOSTDINC_FLAGS="$extra" KCFLAGS="$flags" \
        "${opts[@]}" modules >"$L/$n.log" 2>&1 || rc=$?
    echo "$n rc=$rc"
    if ((rc)); then
        grep -m5 -E 'error:|^ERROR:|No rule|Error [0-9]' "$L/$n.log" |cut -c1-180 || :
        failed=1
    elif [[ -s $d/Module.symvers ]]; then
        sym+=" $d/Module.symvers"
    fi
done
exit "$failed"
