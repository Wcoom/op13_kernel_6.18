#!/usr/bin/env python3
"""Verify the 56 OP13 PJZ110 test3 vendor modules, key symbols, and manifest integrity."""
import csv
from pathlib import Path
import os
import subprocess
import sys

work = Path(sys.argv[1]).resolve()
media_work = Path(sys.argv[2]).resolve()
variant = os.environ.get('VARIANT', 'test2')
rel = '7.3.11-bushi.love' if variant == 'release' else f'7.3.11-bushi.love-{variant}'
stage = work / f'stage/lib/modules/{rel}/updates'


def check(ok, detail):
    if not ok:
        raise SystemExit(detail)


with (work / 'verified.tsv').open() as f:
    rows = {r['module']: r for r in csv.DictReader(f, delimiter='\t')}
with (media_work / 'verified.tsv').open() as f:
    prev = {r['module'] for r in csv.DictReader(f, delimiter='\t')}

added = set(rows) - prev
listed = set((work / 'vendor.list').read_text().splitlines())
check(len(prev) == 284 and len(added) == 59 and added == listed and prev < set(rows),
      f'Unexpected vendor module set: prev={len(prev)} added={len(added)} listed={len(listed)}')

required_imports = {
    'oplus_mdmfeature.ko': {'qcom_smem_get'},
    'oplus_cfg.ko': {'public_key_verify_signature'},
    'oplus_chg_v2.ko': {'alarm_start_timer', 'iio_channel_get', 'public_key_verify_signature',
                        'oplus_cfg_register', 'ufcs_get_ufcs_device'},
    'oplus_bsp_tri_key.ko': {'oplus_kevent_fb'},
    'oplus_bsp_uff_fp_driver.ko': {'panel_event_notifier_register'},
    'ipam.ko': {'kernel_connect', 'gsi_alloc_channel'},
    'rmnet_core.ko': {'ipa_register_ipa_ready_cb'},
    'cnss2.ko': {'thermal_of_cooling_device_register', 'kernel_connect', 'cnss_initialize_prealloc_pool'},
    'qca_cld3_peach_v2.ko': {'cnss_wlan_register_driver', 'cfg80211_connect_done', 'aes_prepareenckey', 'aes_encrypt', 'mac_pton'},
    'msm_video.ko': {'mmrm_client_register'},
    'msm_eva.ko': {'synx_initialize', 'mmrm_client_register'},
}

for name, req in required_imports.items():
    check(name in rows, f'Missing key module {name}')
    imports = subprocess.check_output(['modprobe', '--show-modversions', stage / name], text=True)
    have = {line.split()[1] for line in imports.splitlines()}
    missing = req - have
    check(not missing, f'{name}: missing required versioned imports {missing}')
    print(f'{name}: {rows[name]["imports"]} imports OK')

print(f'59 vendor modules verified ({sum(int(rows[n]["imports"]) for n in added)} new imports, '
      f'{len(rows)} total external modules)')
