#!/bin/bash
# build_bootimg_7311.sh <verified test4 audcam work dir>:
# Package 7.3.11-bushi.love-test4 boot-full.img (header v4, ZSTD embedded initramfs_last
# module layer, OP13_LOGGER=1 ramoops/deadline/hold_reboot cmdline, AVB hash footer).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
AUDCAM_WORK=$(realpath "${1:?supply verified test4 audcam work directory}")
VARIANT=${VARIANT:-test4}
REL=7.3.11-bushi.love-$VARIANT
C=$ROOT/src/common-test4
O=$ROOT/out/gki-7311-$VARIANT
B=$ROOT/out/boot-$VARIANT
T=$B/stage
ST=$ROOT/device/op13/stock
LOGGER=${OP13_LOGGER:-1}
JOBS=${JOBS:-10}

export PATH="/usr/lib/llvm-22/bin:${HOME}/.cargo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C.UTF-8 RUSTUP_TOOLCHAIN=1.98.1 LIBCLANG_PATH=/usr/lib/llvm-22/lib
export KBUILD_KCONFIG="$O/Kconfig.pjz110"
export KBUILD_BUILD_HOST=build-host KBUILD_BUILD_USER=build-user KBUILD_BUILD_VERSION=1
export KBUILD_BUILD_TIMESTAMP="$(git -C "$ROOT/src/common" show -s --format=%cD stable-tip)"

KMAKE=(make -C "$C" O="$O" ARCH=arm64 LLVM=1 LLVM_IAS=1 LOCALVERSION= KCPPFLAGS=-D__ANDROID_COMMON_KERNEL__)

test "$(head -1 "$O/include/config/kernel.release")" = "$REL"
test -s "$AUDCAM_WORK/verified.tsv"
MOD_SRC=$AUDCAM_WORK/stage/lib/modules/$REL
test -d "$MOD_SRC/updates" && test -d "$MOD_SRC/kernel"

RAMOOPS_ADDR=${RAMOOPS_ADDR:-0xdffdbf000}
RAMOOPS="op13_ramoops=0x240000@${RAMOOPS_ADDR} ramoops.mem_address=${RAMOOPS_ADDR} ramoops.mem_size=0x240000 ramoops.console_size=0x40000 ramoops.pmsg_size=0x200000 ramoops.record_size=0 ramoops.ftrace_size=0 ramoops.mem_type=0 ramoops.ecc=0 loglevel=7 ramoops.console_pin=98304"
BASE="printk.devkmsg=on log_buf_len=16M sysctl.kernel.panic_on_oops=0 panic=5 initcall_blacklist=qcom_geni_serial_init android_arch_task_struct_size=512 sched_proxy_exec=0 erofs.reserved_pages=64 restrict_cma_redirect=false sysctl.kernel.sched_util_clamp_min_rt_default=0 fw_devlink=on"
[ "$LOGGER" = 1 ] && BASE="$BASE $RAMOOPS"
FULL="op13_modload_tolerate=1 driver_async_probe=synaptics_tcm_spi,synaptics_tcm_hbp oplus_bsp_synaptics_tcm2.async_probe=1 msm_drm.k618_bl_level=1433 $BASE"
[ "$LOGGER" = 1 ] && FULL="op13_deadline=60 op13_hold_reboot=1 $FULL panic=0"
CMDLINE=${CMDLINE:-$FULL}

echo "build_bootimg_7311: release=$REL logger=$LOGGER"
rm -rf "$B" && mkdir -p "$T/rd/lib/modules" "$T/mods/lib/modules/$REL/kernel" "$B/helpers" "$B/tango32"

# 1. Build k618_load.ko, tango32.ko, and static ARM64 /k618_umh
cp "$ROOT/modules/k618_load.c" "$B/helpers/"
echo "obj-m += k618_load.o" > "$B/helpers/Kbuild"
"${KMAKE[@]}" M="$B/helpers" modules > "$B/helpers/build.log" 2>&1 || { tail -30 "$B/helpers/build.log"; exit 1; }
test -s "$B/helpers/k618_load.ko"

cp "$ROOT/modules/tango32/tango32.c" "$ROOT/modules/tango32/tango32.h" "$B/tango32/"
echo "obj-m += tango32.o" > "$B/tango32/Kbuild"
"${KMAKE[@]}" M="$B/tango32" modules > "$B/tango32/build.log" 2>&1 || { tail -30 "$B/tango32/build.log"; exit 1; }
test -s "$B/tango32/tango32.ko"

clang --target=aarch64-linux-gnu -O2 -nostdlib -static -ffreestanding -fno-stack-protector \
    -fuse-ld=lld -Wl,--build-id=none -s -o "$T/rd/k618_umh" "$ROOT/modules/k618_umh.c"
chmod 755 "$T/rd/k618_umh"
echo "build_bootimg_7311: built k618_load.ko, tango32.ko, and /k618_umh ($(stat -c %s "$T/rd/k618_umh") bytes)"

# 2. Stage external modules + helpers (already stripped & signed in audcam stage; strip+sign helpers)
K=$T/mods/lib/modules/$REL/kernel
SIGN() { "$O/scripts/sign-file" sha256 "$O/certs/signing_key.pem" "$O/certs/signing_key.x509" "$1"; }
for f in "$MOD_SRC/updates/"*.ko; do
    cp "$f" "$K/$(basename "$f")"
done
for f in "$B/helpers/k618_load.ko" "$B/tango32/tango32.ko"; do
    llvm-strip --strip-debug -o "$K/$(basename "$f")" "$f"
    SIGN "$K/$(basename "$f")"
done

# 3. Drop conflicting / bring-up-unsafe / non-OP13 modules
DROP="governor_msm_adreno_tz governor_gpubw_mon oplus_bsp_memleak_detect"
[ "$LOGGER" = 1 ] && DROP="$DROP qcom-dload-mode qcom_dynamic_ramoops qcom_wdt_core gh_virt_wdt"
mods_drop=$(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' "$ROOT/device/op13/mods-drop.txt")
n_drop=0; sz_drop=0
for d in $mods_drop; do
    for cand in "$K/$d.ko" "$K/${d//-/_}.ko" "$K/${d//_/-}.ko"; do
        if [ -f "$cand" ]; then
            n_drop=$((n_drop + 1))
            sz_drop=$((sz_drop + $(stat -c %s "$cand")))
            rm -f "$cand"
        fi
    done
done
for d in $DROP; do rm -f "$K/$d.ko" "$K/${d//-/_}.ko" "$K/${d//_/-}.ko"; done
echo "build_bootimg_7311: dropped $n_drop non-OP13 modules ($((sz_drop / 1048576)) MB) + safety drops ($DROP)"

# 4. Verify all 12 boot-critical modules exist
for m in smcinvoke_dlkm qseecom_dlkm si_core_module mem_object msm_drm msm_kgsl \
         qcom_ice ufshcd-crypto-qti oplus_mdmfeature dwc3-msm usb_f_gsi tango32; do
    [ -f "$K/$m.ko" ] || { echo "build_bootimg_7311: MISSING boot-critical module $m.ko"; exit 1; }
done
vendor_n=$(ls "$K"/*.ko | wc -l)

# 5. Stage GKI modules (skip any canonical-name collision with vendor or mods-drop)
canon() { basename "$1" .ko | tr '-' '_'; }
declare -A HAVE DROP_SET
for f in "$K"/*.ko; do HAVE[$(canon "$f")]=1; done
for d in $mods_drop $DROP; do DROP_SET[${d//-/_}]=1; done
gki_n=0
while read -r f; do
    c=$(canon "$f")
    [ -n "${HAVE[$c]:-}" ] && continue
    [ -n "${DROP_SET[$c]:-}" ] && continue
    cp "$f" "$K/"
    HAVE[$c]=1
    gki_n=$((gki_n + 1))
done < <(find "$MOD_SRC/kernel" -name '*.ko' | sort)
echo "build_bootimg_7311: staged $vendor_n external/vendor modules + $gki_n GKI modules"

# 6. depmod + mklists + strict 100% CRC check
cp "$O/modules.builtin" "$O/modules.builtin.modinfo" "$T/mods/lib/modules/$REL/"
depmod -b "$T/mods" -F "$O/System.map" -e "$REL" 2> "$B/depmod.err" || true
grep -v 'could not open modules.\(builtin\|order\)' "$B/depmod.err" | head -20 || true

M=$T/mods/lib/modules/$REL
cp "$K"/*.ko "$T/rd/lib/modules/"
sed -e 's|kernel/|/lib/modules/|g' "$M/modules.dep" > "$T/rd/lib/modules/modules.dep"
cp "$M/modules.alias" "$M/modules.softdep" "$M/modules.builtin" "$M/modules.builtin.modinfo" "$T/rd/lib/modules/"

# Peripheral/charging OnePlus extras loaded at end of batch with async_probe=1 so a probe hang
# cannot block display/ADB/zygote (tango32 & oplus_mdmfeature stay in first_stage!)
cat > "$B/late-extras.list" <<'EOF'
kernel_fb
oplus_mm_kevent
oplus_mm_kevent_fb
oplus_magcvr_notify
oplus_magnetic_cover
oplus_magcvr_ak09973
oplus_magcvr_mkh100a
oplus_magcvr_mxm1120
oplus_bsp_tri_key
oplus_ak09970
oplus_secure_common
oplus_bsp_uff_fp_driver
haptic_feedback
oplus_haptic
oplus_sensor_deviceinfo
oplus_sensor_feedback
oplus_sensor_interact
oplus_sensor_ir_core
oplus_sensor_kookong_ir_spi
oplus_nfc
nxp-nci
stm_nfc_i2c
stm_st54se_gpio
oplus_power_hook
oplus_rpmh_statics
oplus_standby_netlink
oplus_subsys_sleep_monitor
oplus_mdmrst
oplus_sync_fence
oplus_cfg
ufcs_class
test_kit
oplus_chg_v2
oplus_gauge_i2c_rst
oplus_wireless_pen
EOF

mkdir -p "$B/full"
python3 -I "$ROOT/scripts/mklists.py" "$T/rd/lib/modules" "$ST" "$B/full" "$B/late-extras.list"
# Preserve the unfiltered order for bisection. The PJZ110 test4b all1/all2
# boots reset before ADB. all3 boots with the eight trace modules held back.
if [[ $VARIANT == test4b && ${OP13_LOAD_TRACE:-0} != 1 ]]; then
    python3 -I "$ROOT/scripts/hold_trace_7311.py" "$T/rd/lib/modules" "$B/full"
fi
python3 -I "$ROOT/scripts/k618_stage_crc.py" "$O/Module.symvers" "$T/rd/lib/modules" > "$B/crc.txt"
tail -12 "$B/crc.txt"

# 7. Build initramfs-full.cpio and relink Image with ZSTD + built-in CMDLINE
(cd "$T/rd" && find lib k618_umh | sort | cpio -o -H newc -R 0:0 --quiet) > "$B/initramfs-full.cpio"
echo "build_bootimg_7311: initramfs-full.cpio $(du -h "$B/initramfs-full.cpio" | cut -f1) uncompressed"

cp "$O/Module.symvers" "$B/Module.symvers.before"
cp "$O/arch/arm64/boot/Image" "$B/Image.nolayer"
DIAG_CMD="op13_hold_reboot=1 $BASE panic=0"
python3 "$ROOT/tools/mkbootimg/mkbootimg.py" --header_version 4 --kernel "$B/Image.nolayer" \
    --cmdline "$DIAG_CMD" -o "$B/diag-nolayer.img"
echo "build_bootimg_7311: diag-nolayer.img $(stat -c %s "$B/diag-nolayer.img") bytes"

BOOT_PART=$((96 * 1024 * 1024))
GKI_CMDLINE=$(sed -n 's/^CONFIG_CMDLINE="\(.*\)"$/\1/p' "$O/.config")
GKI_CMDLINE=${GKI_CMDLINE%" $CMDLINE"}
[[ "$GKI_CMDLINE" == *kvm-arm.mode=protected*bootconfig* ]] \
    || { echo "build_bootimg_7311: gki_defconfig CMDLINE missing: $GKI_CMDLINE"; exit 1; }

restore_cfg() {
    "$C/scripts/config" --file "$O/.config" --set-str INITRAMFS_SOURCE "" --set-str CMDLINE "$GKI_CMDLINE"
    "${KMAKE[@]}" olddefconfig > /dev/null 2>&1 || true
}
trap restore_cfg EXIT

EMBED_CMDLINE=${EMBED_CMDLINE:-0}
if [ "$EMBED_CMDLINE" = 1 ]; then
    "$C/scripts/config" --file "$O/.config" \
        --set-str INITRAMFS_SOURCE "$B/initramfs-full.cpio" \
        -d INITRAMFS_FORCE \
        -e RD_ZSTD -e INITRAMFS_COMPRESSION_ZSTD \
        --set-str CMDLINE "$GKI_CMDLINE $CMDLINE"
else
    "$C/scripts/config" --file "$O/.config" \
        --set-str INITRAMFS_SOURCE "$B/initramfs-full.cpio" \
        -d INITRAMFS_FORCE \
        -e RD_ZSTD -e INITRAMFS_COMPRESSION_ZSTD \
        --set-str CMDLINE "$GKI_CMDLINE"
fi
"${KMAKE[@]}" olddefconfig > /dev/null
grep -qxF "CONFIG_INITRAMFS_COMPRESSION_ZSTD=y" "$O/.config" \
    || { echo "build_bootimg_7311: INITRAMFS_COMPRESSION_ZSTD did not take"; exit 1; }

"${KMAKE[@]}" -j"$JOBS" Image > "$B/relink.log" 2>&1 || { tail -30 "$B/relink.log"; exit 1; }
cmp -s <(awk -F'\t' '$3 == "vmlinux"' "$B/Module.symvers.before" | sort) <(sort "$O/vmlinux.symvers") \
    || { echo "build_bootimg_7311: relink changed vmlinux.symvers!"; exit 1; }

cp "$O/arch/arm64/boot/Image" "$B/Image.full"
python3 "$ROOT/tools/mkbootimg/mkbootimg.py" --header_version 4 --kernel "$B/Image.full" \
    --cmdline "$CMDLINE" -o "$B/boot-full.img"
raw_size=$(stat -c %s "$B/boot-full.img")
echo "build_bootimg_7311: boot-full.img raw $raw_size bytes ($((raw_size / 1048576)) MiB, limit 96 MiB)"
[ "$raw_size" -le "$BOOT_PART" ] || { echo "build_bootimg_7311: boot-full.img exceeds 96 MiB!"; exit 1; }

# 8. Optionally attach AVB hash footer matching stock boot properties (skipped for fastboot boot bring-up if SKIP_AVB=1)
if [ "${SKIP_AVB:-0}" != 1 ]; then
AVB=$ROOT/tools/avb
avb_prop() { sed -n "s/^$1=//p" "$ST/avb-boot.txt"; }
AVB_OSV=$(avb_prop os_version); AVB_SPL=$(avb_prop security_patch); AVB_FP=$(avb_prop fingerprint)
python3 -I "$AVB/avbtool.py" add_hash_footer --image "$B/boot-full.img" --partition_size "$BOOT_PART" \
    --partition_name boot --algorithm SHA256_RSA4096 --key "$AVB/testkey_rsa4096.pem" \
    --prop "com.android.build.boot.os_version:$AVB_OSV" \
    --prop "com.android.build.boot.fingerprint:$AVB_FP" \
    --prop "com.android.build.boot.security_patch:$AVB_SPL"
python3 -I "$AVB/avbtool.py" info_image --image "$B/boot-full.img" > "$B/boot-full.img.avb.txt"
grep -q "Image size: *$BOOT_PART bytes" "$B/boot-full.img.avb.txt"
grep -q "Partition Name: *boot" "$B/boot-full.img.avb.txt"
grep -qF "com.android.build.boot.os_version -> '$AVB_OSV'" "$B/boot-full.img.avb.txt"
grep -qF "com.android.build.boot.security_patch -> '$AVB_SPL'" "$B/boot-full.img.avb.txt"
[ "$(stat -c %s "$B/boot-full.img")" = "$BOOT_PART" ]
else
    echo "build_bootimg_7311: SKIP_AVB=1 (unpadded image for fastboot boot)"
fi

restore_cfg
trap - EXIT
echo "build_bootimg_7311: OK -> $B/boot-full.img ($REL, $(ls "$T"/rd/lib/modules/*.ko | wc -l) modules in layer)"
