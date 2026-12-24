#!/bin/bash
# fetch.sh: every source input at a pinned revision (shallow), into src/ and ref_8550/. Idempotent.
set -e
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

# Every input follows its latest commit, resolved when the build starts (resolve below; the commits a
# build used are in src/pins.lock, which the workflow keeps with the logs). Ported from
# walunt236/op13_kernel_6.18 (opt/pins.py, opt/pins.conf). How each one follows:
#   commit:<id>          that commit, pinned: the kernel itself (every upstream merge brings hundreds
#                        of changes; it moves only when its pin does)
#   branch:<name>        the branch's latest commit
#   tag:<pattern>        the highest version among the matching tags
#   ref8550:<file>:<key> the commit the reference port (ref_8550, resolved first) records in its
#                        provenance: its 6.18 fixes are written against that tree (src/soc must come
#                        out as exactly the tree it records), so these follow it, not their branches
# path | url | how [| mirror: the same repository elsewhere, tried when url does not answer]
REF_INPUT="ref_8550|https://github.com/JiaqiLi404/android_kernel_618_for_sm8550.git|branch:main"
# ACK android17-6.18-lts (6.18.70) + latest android17-6.18 + Linux 6.18.71 mainline (upstream-linux-6.18.y)
COMMON_URL="https://android.googlesource.com/kernel/common"
COMMON_LTS_REV="8591b9b10dc02509971fa67932853ada7342e29a"
COMMON_ACK_REV="ed4eb7cd878201429937953707f7c1aa637a8fbc"
COMMON_MAINLINE_REV="68322516d3972657bbf338e17fd1dcad276aa2ad"
INPUTS=(
	"src/soc|https://github.com/OnePlusOSS/android_kernel_oneplus_sm8850.git|ref8550:provenance/soc-baseline.json:upstream_revision"
	"src/mods8850|https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8850.git|ref8550:provenance/upstreams.json:qualcomm-modules"
	"src/mods8750|https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8750.git|branch:oneplus/sm8750_b_16.0.0_oneplus_13"
	"src/mkbootimg|https://android.googlesource.com/platform/system/tools/mkbootimg|branch:main-kernel-build-2024"
	# HMBird II, OnePlus' sched_ext scheduler driver (GPL-2.0): OnePlus' own release of it (the OnePlus
	# 15's oplus_bsp_sched_ext, OnePlusOSS) ported to 6.18 and ColorOS 17 by Shaosu, with its two GKI
	# patches (tools/prep_common.sh) and its WALT / sched_assist fixes (scripts/walt_fix.py,
	# scripts/oplus_fix.py). Kernel side only: the scheduler itself is OnePlus' user-space plugin
	# (libhmbirdm.so), which is not part of this kernel and not distributed with it
	"src/hmbird|https://github.com/JlANBA/op13_hmbird_II_6.18.git|branch:main"
	# fgetpriority (aerath-stuff/fgetpriority, GPL-2.0), built in (tools/prep_common.sh: drivers/fgetpriority):
	# apps can no longer probe other apps' UIDs with getpriority/setpriority/ioprio_get/ioprio_set
	"src/fgetpriority|https://github.com/aerath-stuff/fgetpriority.git|branch:master"
	# AnyKernel3 (osm0sis): the flashable zip (scripts/build_ak3.sh). master's scripts, and the arm64-tools
	# branch's tools (magiskboot, busybox, ...: master's are 32-bit ARM)
	"src/AnyKernel3|https://github.com/osm0sis/AnyKernel3.git|branch:master"
	"src/AnyKernel3-arm64|https://github.com/osm0sis/AnyKernel3.git|branch:arm64-tools"
	# Qualcomm's touch-drivers techpack, which OnePlus' release leaves out (qts, st_fts, focaltech_fts,
	# Qualcomm's goodix_ts and atmel_mxt_ts): the latest SM8750 release tag. CodeLinaro was unreachable
	# for hours once (2026-12-10): then the tags of a GitHub repository that merged touch-drivers with
	# its history, and failing that its commit of LA.VENDOR.15.4.0.r1-21700-pakala.QSSI16.0
	"src/touch-drivers|https://git.codelinaro.org/clo/la/platform/vendor/opensource/touch-drivers.git|tag:LA.VENDOR.15.4.0.r1-*-pakala.QSSI*|https://github.com/Crisp-los/android_kernel_xiaomi_sm8750-modules.git"
)
TOUCH_FALLBACK=f76c4b66c30efea9b43a604143bbbec6b75089c4
LOCK=$ROOT/src/pins.lock
mkdir -p src && : > "$LOCK"

# resolve <url> <how> [mirror]: the commit to fetch (empty when nothing answers)
resolve() {
	local url=$1 how=$2 mirror=$3 kind=${2%%:*} arg=${2#*:} u sha
	case $kind in
	commit)
		sha=$arg ;;
	branch)
		for u in "$url" $mirror; do
			sha=$(timeout 90 git ls-remote "$u" "refs/heads/$arg" 2> /dev/null | cut -f1)
			[ -n "$sha" ] && break
		done ;;
	tag)
		for u in "$url" $mirror; do
			sha=$(timeout 90 git ls-remote --tags "$u" "refs/tags/$arg" 2> /dev/null | python3 -I -c '
import re, sys
c = {}
for line in sys.stdin:
	sha, ref = line.split()
	name = ref[len("refs/tags/"):]
	if name.endswith("^{}"):
		c[name[:-3]] = sha	# an annotated tag: the commit it points to
	else:
		c.setdefault(name, sha)
key = lambda s: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", s)]
print(c[max(c, key=key)] if c else "")')
			[ -n "$sha" ] && break
		done ;;
	ref8550)
		sha=$(python3 -I - "$ROOT/ref_8550/${arg%%:*}" "${arg#*:}" <<'PY2'
import json, sys
d = json.load(open(sys.argv[1]))
k = sys.argv[2]
if isinstance(d, dict) and isinstance(d.get(k), str):
	print(d[k])
else:
	items = d if isinstance(d, list) else next((v for v in d.values() if isinstance(v, list)), [])
	print(next((i.get("revision", "") for i in items if isinstance(i, dict) and i.get("component") == k), ""))
PY2
) ;;
	esac
	echo "$sha"
}

fetch() {
	local path=$1 url=$2 rev=$3 mirror=$4
	# (src/soc: the reference's integration is committed on top of it)
	if git -C "$path" merge-base --is-ancestor "$rev" HEAD 2> /dev/null; then
		echo "$path: present ($(git -C "$path" rev-parse --short HEAD))"
		return
	fi
	rm -rf "$path"
	mkdir -p "$path"
	git -C "$path" init -q
	git -C "$path" remote add origin "$url" 2> /dev/null || true
	if [ -z "$mirror" ]; then
		git -C "$path" fetch -q --depth 1 --no-tags origin "$rev"
	elif ! timeout 90 git -C "$path" fetch -q --depth 1 --no-tags origin "$rev"; then
		echo "$path: $url did not answer, from $mirror"
		git -C "$path" fetch -q --depth 1 --no-tags "$mirror" "$rev"
	fi
	git -C "$path" -c advice.detachedHead=false checkout -q FETCH_HEAD
	[ "$(git -C "$path" rev-parse HEAD)" = "$rev" ] || { echo "$path: got $(git -C "$path" rev-parse HEAD), not $rev"; exit 1; }
	echo "$path: $(git -C "$path" rev-parse --short HEAD)"
}

# pin <path> <url> <how> [mirror]: resolve, record in src/pins.lock, print the commit; stops when nothing
# answers (touch-drivers: its last known release commit then)
pin() {
	local sha
	sha=$(resolve "$2" "$3" "$4")
	if [ -z "$sha" ] && [ "$1" = src/touch-drivers ]; then
		sha=$TOUCH_FALLBACK
		echo "fetch: $1: no tag resolved, its last known release ($sha)" >&2
	fi
	[ -n "$sha" ] || { echo "fetch: $1: $3 did not resolve ($2)" >&2; exit 1; }
	printf '%s\t%s\t%s\n' "$1" "$3" "$sha" >> "$LOCK"
	echo "$sha"
}

# the reference port first: src/soc and src/mods8850 follow its provenance
IFS='|' read -r path url how mirror <<< "$REF_INPUT"
rev=$(pin "$path" "$url" "$how")
fetch "$path" "$url" "$rev" ""

# the OnePlus 13's own 6.6 vendor kernel (PJZ110 16.0.9, branch oneplus/sm8750_b_16.0.0_oneplus_13):
# drivers the phone loads that neither the SM8850 SoC repo nor the modules release has (fan, LED and
# camera regulator chips, the DCVS/SCMI helpers, the other chipsets' clocks ...), and its headers.
# Only those directories (sparse; the whole tree is 2 GB).
MSM8750_DIRS="include drivers/soc/qcom/dcvs drivers/leds/fan drivers/leds/aw210xx
	drivers/regulator/camera_aw37004 drivers/thermal/qcom drivers/clk/qcom drivers/pinctrl/qcom
	drivers/interconnect/qcom drivers/phy/qualcomm drivers/firmware/arm_scmi drivers/clk/clk.h kernel/sched/walt"
fetch_sparse() {
	local path=$1 url=$2 rev=$3
	if [ "$(git -C "$path" rev-parse -q --verify HEAD 2> /dev/null)" = "$rev" ]; then
		echo "$path: present ($(git -C "$path" rev-parse --short HEAD))"
		return
	fi
	rm -rf "$path"
	mkdir -p "$path"
	git -C "$path" init -q
	git -C "$path" remote add origin "$url" 2> /dev/null || true
	git -C "$path" sparse-checkout set --no-cone $(for d in $MSM8750_DIRS; do echo "/$d"; done)
	git -C "$path" fetch -q --depth 1 --no-tags --filter=blob:none origin "$rev"
	git -C "$path" -c advice.detachedHead=false checkout -q FETCH_HEAD
	echo "$path: $(git -C "$path" rev-parse --short HEAD) (sparse)"
}
MSM_URL=https://github.com/OnePlusOSS/android_kernel_oneplus_sm8750.git
MSM_REV=$(pin src/msm8750 "$MSM_URL" branch:oneplus/sm8750_b_16.0.0_oneplus_13)
fetch_sparse src/msm8750 "$MSM_URL" "$MSM_REV" &
msm_pid=$!

# KernelSU: the official one (tiann/KernelSU), built into the kernel (tools/prep_common.sh).
# Uses configs/kernelsu.pin when present (auto-updated by .github/workflows/watch-kernelsu.yml) for
# reproducible cloud builds, or follows branch:main when KSU_FOLLOW_LATEST=1. Whole history/tags
# (blobless) are kept so Kbuild computes the exact version code from `git rev-list --count HEAD`.
KSU_URL=https://github.com/tiann/KernelSU.git
KSU_HOW="branch:main"
if [ "${KSU_FOLLOW_LATEST:-0}" != 1 ] && [ -f "$ROOT/configs/kernelsu.pin" ]; then
	_ksu_pin_rev=$(sed -n 's/^KSU_REV=//p' "$ROOT/configs/kernelsu.pin" | tr -d '[:space:]')
	[ -n "$_ksu_pin_rev" ] && KSU_HOW="commit:$_ksu_pin_rev"
fi
KSU_REV=$(pin src/KernelSU-LKM "$KSU_URL" "$KSU_HOW")
fetch_ksu() {
	local path=src/KernelSU-LKM
	if [ "$(git -C "$path" rev-parse -q --verify HEAD 2> /dev/null)" = "$KSU_REV" ]; then
		echo "$path: present ($(git -C "$path" rev-parse --short HEAD))"
		return
	fi
	if [ ! -d "$path/.git" ]; then
		git clone -q --filter=blob:none --no-checkout "$KSU_URL" "$path"
	else
		git -C "$path" fetch -q --tags --filter=blob:none origin
	fi
	git -C "$path" fetch -q --filter=blob:none origin "$KSU_REV" 2> /dev/null || true
	git -C "$path" -c advice.detachedHead=false checkout -q "$KSU_REV"
	echo "$path: $(git -C "$path" rev-parse --short HEAD) ($(git -C "$path" describe --tags))"
}
fetch_ksu &
ksu_pid=$!

# NoMount (maxsteeel/nomount): KernelSU modules' files redirected in the VFS instead of mounted, built
# in (tools/prep_common.sh: fs/nomount), at master's latest (its fixes land there before a release
# tag). Its whole history (blobless): its Makefile reports `git rev-list --count HEAD` as the version.
NOMOUNT_URL=https://github.com/maxsteeel/nomount.git
NOMOUNT_REV=$(pin src/nomount "$NOMOUNT_URL" branch:master)
fetch_nomount() {
	local path=src/nomount
	if [ "$(git -C "$path" rev-parse -q --verify HEAD 2> /dev/null)" = "$NOMOUNT_REV" ]; then
		echo "$path: present ($(git -C "$path" rev-parse --short HEAD))"
		return
	fi
	if [ ! -d "$path/.git" ]; then
		git clone -q --filter=blob:none --no-checkout "$NOMOUNT_URL" "$path"
	else
		git -C "$path" fetch -q --tags --filter=blob:none origin
	fi
	git -C "$path" fetch -q --filter=blob:none origin "$NOMOUNT_REV" 2> /dev/null || true
	git -C "$path" -c advice.detachedHead=false checkout -q "$NOMOUNT_REV"
	echo "$path: $(git -C "$path" rev-parse --short HEAD) ($(git -C "$path" describe --tags))"
}
fetch_nomount &
nomount_pid=$!

# ACK android17-6.18-lts + latest android17-6.18 + Linux 6.18.71 mainline (upstream-linux-6.18.y)
printf 'src/common\tcommit:android17-6.18-lts\t%s\n' "$COMMON_LTS_REV" >> "$LOCK"
printf 'src/common\tcommit:android17-6.18\t%s\n' "$COMMON_ACK_REV" >> "$LOCK"
printf 'src/common\tcommit:upstream-linux-6.18.y\t%s\n' "$COMMON_MAINLINE_REV" >> "$LOCK"
fetch_common() {
	local path=src/common
	if git -C "$path" merge-base --is-ancestor "$COMMON_LTS_REV" HEAD 2> /dev/null \
		&& git -C "$path" merge-base --is-ancestor "$COMMON_ACK_REV" HEAD 2> /dev/null \
		&& git -C "$path" merge-base --is-ancestor "$COMMON_MAINLINE_REV" HEAD 2> /dev/null; then
		echo "$path: present ($(git -C "$path" rev-parse --short HEAD), Linux $(awk '/^VERSION|^PATCHLEVEL|^SUBLEVEL/{v=v (v?".":"") $3} END{print v}' "$path/Makefile"))"
		return
	fi
	rm -rf "$path"
	mkdir -p "$path"
	git -C "$path" init -q
	git -C "$path" remote add origin "$COMMON_URL"
	git -C "$path" fetch -q --no-tags --shallow-since="2026-12-15" origin \
		"$COMMON_LTS_REV" "$COMMON_ACK_REV" "$COMMON_MAINLINE_REV"
	git -C "$path" -c advice.detachedHead=false checkout -q "$COMMON_LTS_REV"
	git -C "$path" -c user.name=op13-port -c user.email=op13-port@localhost merge -q --no-edit "$COMMON_ACK_REV"
	if ! git -C "$path" -c user.name=op13-port -c user.email=op13-port@localhost merge -q --no-edit "$COMMON_MAINLINE_REV" 2> /dev/null; then
		# Resolve the 3 x86 pKVM guard conflicts cleanly so arm64 & x86 stay intact
		python3 -I - "$path" "$COMMON_MAINLINE_REV" <<'PY2'
import os, sys
root, rev = sys.argv[1], sys.argv[2]
def fix(rel, old, new):
	p = os.path.join(root, rel)
	t = open(p).read()
	assert old in t, f"fetch_common conflict anchor missing in {rel}"
	open(p, "w").write(t.replace(old, new, 1))
fix("arch/x86/kvm/cpuid.c",
    f"<<<<<<< HEAD\n\t}}\n#endif\n=======\n>>>>>>> {rev}\n",
    "#endif\n")
fix("arch/x86/kvm/lapic.c",
    f"<<<<<<< HEAD\n#ifndef __PKVM_HYP__\n=======\nstatic __always_inline unsigned int kvm_apic_get_lvtt_mode_mask(struct kvm_lapic *apic)\n{{\n\treturn BIT(17) |\n\t       (guest_cpu_cap_has(apic->vcpu, X86_FEATURE_TSC_DEADLINE_TIMER) ? BIT(18) : 0);\n}}\n\n>>>>>>> {rev}\n",
    "static __always_inline unsigned int kvm_apic_get_lvtt_mode_mask(struct kvm_lapic *apic)\n{\n\treturn BIT(17) |\n\t       (guest_cpu_cap_has(apic->vcpu, X86_FEATURE_TSC_DEADLINE_TIMER) ? BIT(18) : 0);\n}\n\n#ifndef __PKVM_HYP__\n")
fix("arch/x86/kvm/lapic.c",
    f"<<<<<<< HEAD\n#ifdef __PKVM_HYP__\n\t/*\n\t * If the apic page is not protected by the pKVM hypervisor, then it is\n\t * owned by the host and the host will reset it, so only reset for the\n\t * protected apic here.\n\t */\n\tif (!apic->guest_apic_protected)\n\t\treturn;\n#endif\n\n#ifndef __PKVM_HYP__\n\tkvm_lapic_reset_timer(apic);\n=======\n\tkvm_lapic_reset_timer(apic, true);\n>>>>>>> {rev}\n",
    "#ifdef __PKVM_HYP__\n\t/*\n\t * If the apic page is not protected by the pKVM hypervisor, then it is\n\t * owned by the host and the host will reset it, so only reset for the\n\t * protected apic here.\n\t */\n\tif (!apic->guest_apic_protected)\n\t\treturn;\n#endif\n\n#ifndef __PKVM_HYP__\n\tkvm_lapic_reset_timer(apic, true);\n")
fix("arch/x86/kvm/mmu/page_track.c",
    f"<<<<<<< HEAD\n\tif (enable_pkvm)\n\t\treturn -EOPNOTSUPP;\n\n\tmutex_lock(&kvm->slots_arch_lock);\n=======\n\tmutex_lock(&kvm->slots_lock);\n>>>>>>> {rev}\n",
    "\tif (enable_pkvm)\n\t\treturn -EOPNOTSUPP;\n\n\tmutex_lock(&kvm->slots_lock);\n")
PY2
		git -C "$path" add arch/x86/kvm/cpuid.c arch/x86/kvm/lapic.c arch/x86/kvm/mmu/page_track.c
		git -C "$path" -c user.name=op13-port -c user.email=op13-port@localhost commit -q -m "Merge Linux 6.18.71 into android17-6.18-lts + android17-6.18"
	fi
	echo "$path: $(git -C "$path" rev-parse --short HEAD) (Linux $(awk '/^VERSION|^PATCHLEVEL|^SUBLEVEL/{v=v (v?".":"") $3} END{print v}' "$path/Makefile"))"
}
fetch_common &
common_pid=$!

pids=()
for item in "${INPUTS[@]}"; do
	IFS='|' read -r path url how mirror <<< "$item"
	rev=$(pin "$path" "$url" "$how" "$mirror")
	fetch "$path" "$url" "$rev" "$mirror" &
	pids+=($!)
done
for p in "${pids[@]}" "$common_pid" "$msm_pid" "$ksu_pid" "$nomount_pid"; do wait "$p"; done

# the reference's 6.18 SoC integration (6.12 -> 6.18 fixes, plus kalama, which sun does not use)
SOC=src/soc
want=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["target_tree"])' ref_8550/provenance/soc-baseline.json)
if [ "$(git -C $SOC log -1 --format=%s)" != "Apply reference 6.18 SoC integration" ]; then
	git -C $SOC apply --index --whitespace=nowarn "$ROOT/ref_8550/patches/soc-sm8550.patch"
	[ "$(git -C $SOC write-tree)" = "$want" ] || { echo "fetch: SoC tree differs from the reference"; exit 1; }
	git -C $SOC -c user.name=op13-port -c user.email=op13-port@localhost commit -q -m "Apply reference 6.18 SoC integration"
fi
echo "src/soc: reference integration $(git -C $SOC rev-parse --short HEAD) (tree $want)"

# The SoC repo's include/ has links into OnePlus' tree by OnePlus' layout (vendor/oplus beside the
# kernel: include/linux/sa_common.h -> ../../../../vendor/oplus/kernel/cpu/sched/...), 28 of them
# (scheduler, frame boost, hybridswap, mm, device info): vendor/oplus here, OnePlus' 6.12 release's
# -- the SoC repo's own
mkdir -p vendor && ln -sfn ../src/mods8850/vendor/oplus vendor/oplus
echo "vendor/oplus -> $(readlink vendor/oplus): $(find src/soc -xtype l | wc -l) SoC repo links still dangling"
