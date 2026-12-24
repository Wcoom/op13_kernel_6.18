#!/bin/bash
# build_gki.sh: ACK 6.18 with the port's edits and config -> out/gki (Image, in-tree modules), and
# the in-tree modules installed (stripped) under out/gki-staging.
set -e
. "$(dirname "$0")/env.sh"
if [ "${OP13_PERF:-1}" = 1 ] && [ ! -f "$AFDO_PROFILE" ]; then
	echo "build_gki: Google AutoFDO profile missing: $AFDO_PROFILE" >&2
	exit 1
fi
echo "build_gki: compiler=$(clang --version | head -1), jobs=$J, tmpdir=${TMPDIR:-/tmp}${AFDO_PROFILE:+, afdo=$AFDO_PROFILE ($(du -h "$AFDO_PROFILE" | cut -f1))}"
bash "$ROOT/tools/prep_common.sh"
bash "$ROOT/tools/config_gki.sh" "$C" "$O"
start=$(date +%s)
# KernelSU (drivers/kernelsu, built in) includes SELinux's generated headers (flask.h, av_permissions.h)
# and UAPI headers (for its preinit runner) from the object tree: made first, so they are there for it
{ "${KMAKE_J[@]}" headers_install INSTALL_HDR_PATH="$O/usr" && "${KMAKE_J[@]}" "${AFDO[@]}" security/selinux/ && "${KMAKE_J[@]}" "${AFDO[@]}" Image modules; } > "$ROOT/out/gki-build.log" 2>&1 || {
	grep -E ': (fatal )?error: |\*\*\* ' "$ROOT/out/gki-build.log" | head -30
	echo "build_gki: FAILED after $(( $(date +%s) - start )) s"
	exit 1
}
rm -rf "$ROOT/out/gki-staging"
"${KMAKE_J[@]}" INSTALL_MOD_PATH="$ROOT/out/gki-staging" INSTALL_MOD_STRIP=1 modules_install > /dev/null
# the build/ and source/ links lead back into the tree (the artifact upload would follow them)
rm -f "$ROOT"/out/gki-staging/lib/modules/*/build "$ROOT"/out/gki-staging/lib/modules/*/source
grep -qE '^6\.18\.[0-9]+-android17-6-4k$' "$O/include/config/kernel.release" \
	|| { echo "build_gki: kernel release is $(cat "$O/include/config/kernel.release")"; exit 1; }
echo "build_gki: built in $(( $(date +%s) - start )) s: $(cat "$O/include/config/kernel.release"), \
$(find "$ROOT/out/gki-staging" -name '*.ko' | wc -l) modules, $(grep -c ' warning: ' "$ROOT/out/gki-build.log") warnings"
