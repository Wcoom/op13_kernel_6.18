#!/system/bin/sh
# OnePlus 13 (PJZ110) ColorOS ROM lacks libhmbirdm.so; on kernel 6.18,
# /system_ext/etc/init/oplusHmbirdBpfManager.rc starts oplusHmbirdBpfManager
# which crash-loops every 5s. Place in /data/adb/service.d/00-stop-hmbird-loop.sh
# (chmod 755). Only disables the service when libhmbirdm.so is absent so a future
# HMBird II module still works automatically.
(
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
    sleep 2
  done
  if [ ! -f /apex/vendor.oplus.hmbird/lib64/libhmbirdm.so ] && \
     [ ! -f /system_ext/lib64/libhmbirdm.so ] && \
     [ ! -f /vendor/lib64/libhmbirdm.so ]; then
    setprop sys.oplus.hmbird.manager.enable 0
    stop oplusHmbirdBpfManager 2>/dev/null || true
    log -t Op13HmbirdGuard "Disabled oplusHmbirdBpfManager (libhmbirdm.so absent)" 2>/dev/null || true
  fi
) >/dev/null 2>&1 &
exit 0
