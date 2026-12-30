#!/bin/bash
set -euo pipefail
cd /home/bushi/kernel/build-7.3.11/kernel
rm -rf out/${VARIANT}-check-*
export VARIANT=${VARIANT:-test4} JOBS=${JOBS:-10}
GKI_STAGE=${1:-/home/bushi/kernel/build-7.3.11/kernel/out/modules-7311.cv6fDZ}

echo "=== [1/4] test4 SoC (248) ==="
bash scripts/test_soc_7311.sh "$GKI_STAGE" | tee out/${VARIANT}-soc.log
SOC_WORK=$(sed -n 's/^SoC work: //p' out/${VARIANT}-soc.log | tail -1)
echo "SOC_WORK=$SOC_WORK"

echo "=== [2/4] test4 Media (36) ==="
bash scripts/test_media_7311.sh "$SOC_WORK" | tee out/${VARIANT}-media.log
MEDIA_WORK=$(sed -n 's/^Media work: //p' out/${VARIANT}-media.log | tail -1)
echo "MEDIA_WORK=$MEDIA_WORK"

echo "=== [3/4] test4 Vendor (56) ==="
bash scripts/test_vendor_7311.sh "$SOC_WORK" "$MEDIA_WORK" | tee out/${VARIANT}-vendor.log
VENDOR_WORK=$(sed -n 's/^Vendor work: //p' out/${VARIANT}-vendor.log | tail -1)
echo "VENDOR_WORK=$VENDOR_WORK"

echo "=== [4/4] test4 Audcam (64) ==="
bash scripts/test_audcam_7311.sh "$SOC_WORK" "$VENDOR_WORK" | tee out/${VARIANT}-audcam.log
AUDCAM_WORK=$(sed -n 's/^Audcam work: //p' out/${VARIANT}-audcam.log | tail -1)
echo "AUDCAM_WORK=$AUDCAM_WORK"
echo "ALL_405_OK"
