#!/bin/bash
# config_gki.sh <kernel src> <out dir> [make args...]: gki_defconfig plus what the OP13 port needs.
set -e
C=$(cd "$1" && pwd); O=$2; shift 2
mkdir -p "$O"; O=$(cd "$O" && pwd)
J=${JOBS:-$(nproc)}
M="make -j$J -C $C O=$O ARCH=arm64 CC=clang HOSTCC=clang HOSTCXX=clang++ LD=ld.lld LLVM=1 LLVM_IAS=1 $*"
$M gki_defconfig > "$O/../gki-config.log" 2>&1
# kernel-own modules the stock second stage loads that gki_defconfig lacks (as the reference;
# STM_PROTO_BASIC left out: it needs STM, which is a vendor module here)
# the kernel's official ACK GKI name: 6.18.<n>-android17-6-4k (BRANCH=android17-6.18, KMI_GENERATION=6,
# gki_defconfig's -4k; scripts/env.sh passes LOCALVERSION= so setlocalversion appends nothing)
KNAME=-android17-6-4k
GKI_MODS="MTD MTD_BLKDEVS MTD_BLOCK MTD_OOPS MTD_BLOCK2MTD MTD_OF_PARTS QCOM_PMIC_GLINK
	  UCSI_PMIC_GLINK USB_EHSET_TEST_FIXTURE IR_SPI IIO_BUFFER_CB
	  TLS PTP_1588_CLOCK_KVM DRM_LONTIUM_LT9611UXC COMMON_CLK_SCMI"
# (clk-scmi: the kernel's own, stock loads it from vendor_dlkm and coresight's atclk is an SCMI
# clock -- the SoC repo's copy does not build for 6.18, without it coresight defers for ever, test-40)
# (atmel_mxt_ts and goodix_ts: the phone's are Qualcomm's touch-drivers techpack ones, build_vendor.sh)
# and the ones only a selector reaches: snd-soc-hdmi-codec (the LT9611UXC bridge above) -- y or m.
# Not usb_f_rndis: with the gadget configfs built in it can only be built in too, and Qualcomm's
# usb_f_gsi (USB, adb) exports the same rndis_* functions -- modpost refused it and with it the whole
# SoC build (run 45217710500). usb_f_gsi's RNDIS is the one this phone uses.
GKI_SELECTED="SND_SOC_HDMI_CODEC"
args=""
for c in $GKI_MODS; do args="$args -m $c"; done
# STATIC_USERMODEHELPER off: the reference's batch module loader is a usermode helper.
# MEMCG_V1: ColorOS mounts the v1 memory cgroup (test-45: "cgroup: Unknown subsys name 'memory'"),
# as the stock 6.6 kernel offers it; 6.18 has it behind its own option, off in gki_defconfig.
# Debug info and BTF as gki_defconfig and the stock kernel have them (DWARF5, zstd-compressed,
# DEBUG_INFO_BTF): BPF programs and tools read the kernel's types from /sys/kernel/btf/vmlinux.
# Symbol CRCs from DWARF (gendwarfksyms), as gki_defconfig has them: Rust needs it with MODVERSIONS
# (init/Kconfig), and with Rust go ashmem -- Android's, in Rust since 6.12 -- and the Rust binder
# module; genksyms here had turned all three off (olddefconfig, silently). SHA-256 module
# signatures: hosts with a strict crypto policy (RHEL 9) refuse to make SHA-1 ones.
# KernelSU built in (tools/prep_common.sh: drivers/kernelsu, the official one).
# fgetpriority built in (tools/prep_common.sh: drivers/fgetpriority).
# NoMount built in (tools/prep_common.sh), and tmpfs with extended attributes and ACLs: KernelSU's
# meta modules build their overlays on tmpfs (both off in gki_defconfig and on the stock kernel).
# CMDLINE_EXTEND: gki_defconfig's own command line (kvm-arm.mode=protected, bootconfig, ...) stays,
# with the boot image's and the bootloader's after it; otherwise the bootloader's replaced it, and a
# flashed image lost it (JlANBA/op13_kernel_6.18, 5bfd0de).
# HWMON and CORESIGHT off, PID_IN_CONTEXTIDR on, as 6.18.32's gki_defconfig had them and the
# stock 6.6 kernel does: the hardware-monitoring core and Qualcomm's CoreSight drivers are SoC
# modules here (hwmon.ko, coresight*.ko: the phone's vendor_dlkm list loads them, scripts/soc_fix.py
# builds hwmon.c). android17-6.18-lts' gki_defconfig builds HWMON in and the kernel's CoreSight as
# modules: duplicate exports for the SoC's hwmon and two coresight.ko.
# Netfilter features GKI leaves out (walunt236/op13_kernel_6.18, 03d5bc4), built in; none acts until a
# rule uses it: TTL / hop-limit rewriting (carriers that tell tethered traffic by its TTL), "-m
# addrtype" (transparent proxies, firewall scripts), IPv6 NAT and MASQUERADE (IPv6 tethering and
# forwarding; IPv4's is in GKI), ipset with "-m set" (one set instead of thousands of rules)
NF_SW="IP_NF_TARGET_TTL IP6_NF_TARGET_HL NETFILTER_XT_MATCH_ADDRTYPE IP6_NF_NAT IP6_NF_TARGET_MASQUERADE IP_SET IP_SET_HASH_IP IP_SET_HASH_NET IP_SET_HASH_IPPORT IP_SET_HASH_NETPORT IP_SET_LIST_SET NETFILTER_XT_SET"
# Full gamepad force-feedback / vibration support (JlANBA af29b03)
FF_SW="JOYSTICK_XPAD_FF JOYSTICK_XPAD_LEDS HID_PID LOGITECH_FF LOGIRUMBLEPAD2_FF HID_BETOP_FF STEAM_FF HID_GOOGLE_STADIA_FF"
# BBRv3 + fq as default TCP congestion control / qdisc, ALL block I/O schedulers disabled (default: none),
# plus zero-hardening-loss power efficiency (KFENCE_DEFERRABLE stops 2Hz non-deferrable idle wakeups
# while keeping 100% KFENCE protection; RCU_LAZY enabled by default; WQ_POWER_EFFICIENT_DEFAULT;
# PREEMPT_LAZY keeps RT/DL/UX immediate preemption while cutting fair-task thrashing; SCHED_PROXY_EXEC=n).
$C/scripts/config --file "$O/.config" $args -d STATIC_USERMODEHELPER \
	-e DEBUG_INFO_BTF -e MODULE_ALLOW_BTF_MISMATCH -e MEMCG_V1 \
	-e RUST -e GENDWARFKSYMS -d MODULE_SIG_SHA1 -e MODULE_SIG_SHA256 --set-val LOG_BUF_SHIFT 18 \
	-d HWMON -d CORESIGHT -e PID_IN_CONTEXTIDR -e CMDLINE_EXTEND -e KSU -e NOMOUNT -e FGETPRIORITY -e TMPFS_XATTR -e TMPFS_POSIX_ACL \
	-e KFENCE_DEFERRABLE -e RCU_LAZY -d RCU_LAZY_DEFAULT_OFF -e RCU_NOCB_CPU_DEFAULT_ALL \
	-e WQ_POWER_EFFICIENT_DEFAULT -d SCHED_PROXY_EXEC -d PREEMPT -e PREEMPT_LAZY \
	$(printf -- '-e %s ' $NF_SW $FF_SW) \
	-e TCP_CONG_ADVANCED -e TCP_CONG_BBR -d DEFAULT_CUBIC -e DEFAULT_BBR --set-str DEFAULT_TCP_CONG bbr \
	-e NET_SCH_DEFAULT -e NET_SCH_FQ -e NET_SCH_FQ_CODEL -e DEFAULT_FQ --set-str DEFAULT_NET_SCH fq \
	-e INET_DIAG -e INET_TCP_DIAG \
	-d MQ_IOSCHED_DEADLINE -d MQ_IOSCHED_KYBER -d IOSCHED_BFQ -d BFQ_GROUP_IOSCHED \
	-d MQ_IOSCHED_ADIOS -d MQ_IOSCHED_DEFAULT_ADIOS \
	--set-str LOCALVERSION "$KNAME" -d LOCALVERSION_AUTO
# Zero-hardening-loss performance tuning configuration (perf/gki.conf, OP13_PERF=1 & OP13_HARDENED=1 by default)
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PERF=${OP13_PERF:-1}
HARDENED=${OP13_HARDENED:-1}
MEMCOMP=${OP13_MEMCOMP:-1}
# memcomp (OP13_MEMCOMP=1 by default, independent of OP13_PERF): replaces zram/zswap with in-memory
# compressed reclaim (nakixii/linux 0001-0015 incl. direct LZ4 fast path, default lz4). When OP13_PERF=1 too,
# strip perf/gki.conf's ZRAM_* switches so they don't collide with ZRAM=n.
PCONF=$ROOT/perf/gki.conf
if [ "$MEMCOMP" = 1 ] && [ "$PERF" = 1 ]; then
	PCONF=$O/../perf-gki.memcomp.conf
	grep -vE '^[[:space:]]*-[-a-z]+[[:space:]]+ZRAM_' "$ROOT/perf/gki.conf" > "$PCONF"
fi
PERF_SW=
[ "$PERF" = 1 ] && PERF_SW=$(grep -vE '^[[:space:]]*(#|$)' "$PCONF" | tr '\n' ' ')
[ -n "$PERF_SW" ] && $C/scripts/config --file "$O/.config" $PERF_SW
if [ "$MEMCOMP" = 1 ]; then
	MC_SW=$(grep -vE '^[[:space:]]*(#|$)' "$ROOT/perf/memcomp/gki.conf" | tr '\n' ' ')
	$C/scripts/config --file "$O/.config" $MC_SW
fi
$M olddefconfig >> "$O/../gki-config.log" 2>&1
CHECK="MEMCG_V1 RUST ASHMEM GENDWARFKSYMS DEBUG_INFO_DWARF5 DEBUG_INFO_BTF MODULE_ALLOW_BTF_MISMATCH MODULE_SIG_SHA256 CMDLINE_EXTEND KSU NOMOUNT FGETPRIORITY TMPFS_XATTR TMPFS_POSIX_ACL TCP_CONG_ADVANCED TCP_CONG_BBR DEFAULT_BBR NET_SCH_DEFAULT NET_SCH_FQ DEFAULT_FQ INET_DIAG INET_TCP_DIAG $NF_SW $FF_SW"
for c in $CHECK; do
	grep -q "^CONFIG_$c=y" "$O/.config" || { echo "config_gki: CONFIG_$c did not take"; exit 1; }
done
if [ "$MEMCOMP" = 1 ]; then
	for mc in MEMCOMP ZSMALLOC CRYPTO_LZ4; do
		grep -q "^CONFIG_$mc=y" "$O/.config" || { echo "config_gki: memcomp CONFIG_$mc did not take"; exit 1; }
	done
	grep -qx 'CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="lz4"' "$O/.config" \
		|| { echo "config_gki: MEMCOMP_DEFAULT_COMPRESSOR is not lz4"; exit 1; }
	grep -qx 'CONFIG_ZSMALLOC_CHAIN_SIZE=16' "$O/.config" \
		|| { echo "config_gki: ZSMALLOC_CHAIN_SIZE is not 16"; exit 1; }
	for z in ZRAM ZSWAP; do
		! grep -qE "^CONFIG_$z=[ym]" "$O/.config" || { echo "config_gki: CONFIG_$z must be off with memcomp"; exit 1; }
	done
fi
for pw in KFENCE_DEFERRABLE RCU_LAZY RCU_NOCB_CPU_DEFAULT_ALL WQ_POWER_EFFICIENT_DEFAULT PREEMPT_LAZY; do
	grep -q "^CONFIG_$pw=y" "$O/.config" || { echo "config_gki: power knob CONFIG_$pw did not take"; exit 1; }
done
for off in RCU_LAZY_DEFAULT_OFF SCHED_PROXY_EXEC; do
	! grep -qE "^CONFIG_$off=[ym]" "$O/.config" || { echo "config_gki: CONFIG_$off must be off"; exit 1; }
done
grep -qx "CONFIG_LOCALVERSION=\"$KNAME\"" "$O/.config" || { echo "config_gki: LOCALVERSION mismatch"; exit 1; }
grep -qx 'CONFIG_DEFAULT_TCP_CONG="bbr"' "$O/.config" || { echo "config_gki: DEFAULT_TCP_CONG is not bbr"; exit 1; }
grep -qx 'CONFIG_DEFAULT_NET_SCH="fq"' "$O/.config" || { echo "config_gki: DEFAULT_NET_SCH is not fq"; exit 1; }
for iosched in MQ_IOSCHED_DEADLINE MQ_IOSCHED_KYBER IOSCHED_BFQ BFQ_GROUP_IOSCHED MQ_IOSCHED_ADIOS MQ_IOSCHED_DEFAULT_ADIOS; do
	! grep -qE "^CONFIG_$iosched=[ym]" "$O/.config" || { echo "config_gki: I/O scheduler CONFIG_$iosched is still enabled"; exit 1; }
done
if [ "$HARDENED" = 1 ]; then
	for h in CFI FORTIFY_SOURCE STACKPROTECTOR_STRONG SHADOW_CALL_STACK UBSAN KFENCE KFENCE_DEFERRABLE KASAN_HW_TAGS HARDENED_USERCOPY BUG_ON_DATA_CORRUPTION LIST_HARDENED SLAB_FREELIST_HARDENED SLAB_FREELIST_RANDOM INIT_ON_ALLOC_DEFAULT_ON SHUFFLE_PAGE_ALLOCATOR; do
		grep -q "^CONFIG_$h=y" "$O/.config" || { echo "config_gki: official GKI hardening CONFIG_$h is off"; exit 1; }
	done
	grep -qE '^CONFIG_ANDROID_BINDER_IPC_RUST=[ym]' "$O/.config" \
		|| { echo "config_gki: CONFIG_ANDROID_BINDER_IPC_RUST is off"; exit 1; }
	! grep -q '^CONFIG_SLAB_MERGE_DEFAULT=y' "$O/.config" \
		|| { echo "config_gki: CONFIG_SLAB_MERGE_DEFAULT must be off under hardened mode"; exit 1; }
	! grep -qx 'CONFIG_KFENCE_SAMPLE_INTERVAL=0' "$O/.config" \
		|| { echo "config_gki: CONFIG_KFENCE_SAMPLE_INTERVAL must not be 0 under hardened mode"; exit 1; }
fi
if [ "$PERF" = 1 ]; then
	# every switch that did not take, then stop
	bad=$(grep -vE '^[[:space:]]*(#|$)' "$PCONF" | while read -r op name val; do
		case "$op" in
		-e) grep -q "^CONFIG_$name=y" "$O/.config" ;;
		-d) ! grep -qE "^CONFIG_$name=[ym]" "$O/.config" ;;
		--set-val) grep -qx "CONFIG_$name=$val" "$O/.config" ;;
		--set-str) grep -qx "CONFIG_$name=\"$val\"" "$O/.config" ;;
		esac || echo "$op $name $val ($(grep -E "^(# )?CONFIG_$name[= ]" "$O/.config" || echo "not in .config"))"
	done)
	[ -z "$bad" ] || { echo "config_gki: perf/gki.conf: did not take:"; echo "$bad"; exit 1; }
fi
grep -q '^CONFIG_CMDLINE=".*kvm-arm.mode=protected.*bootconfig' "$O/.config" \
	|| { echo "config_gki: gki_defconfig's command line is gone: $(grep '^CONFIG_CMDLINE=' "$O/.config")"; exit 1; }
for c in $GKI_MODS; do
	grep -q "^CONFIG_$c=m" "$O/.config" || { echo "config_gki: CONFIG_$c did not take"; exit 1; }
done
for c in $GKI_SELECTED; do
	grep -qE "^CONFIG_$c=[ym]" "$O/.config" || { echo "config_gki: CONFIG_$c did not take"; exit 1; }
done
grep -q '^# CONFIG_STATIC_USERMODEHELPER is not set' "$O/.config" || { echo "config_gki: STATIC_USERMODEHELPER still on"; exit 1; }
for c in HWMON CORESIGHT; do
	grep -q "^# CONFIG_$c is not set" "$O/.config" || { echo "config_gki: CONFIG_$c still on"; exit 1; }
done
grep -q '^CONFIG_PID_IN_CONTEXTIDR=y' "$O/.config" || { echo "config_gki: CONFIG_PID_IN_CONTEXTIDR did not take"; exit 1; }
echo "config_gki: ok ($(grep '^CONFIG_MODULE_SIG_HASH' "$O/.config")$([ "$PERF" = 1 ] && echo ", perf/gki.conf: $(grep -cvE '^[[:space:]]*(#|$)' "$ROOT/perf/gki.conf") switches")$([ "$MEMCOMP" = 1 ] && echo ", memcomp=lz4"))"
