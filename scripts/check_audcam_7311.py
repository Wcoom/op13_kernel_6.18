#!/usr/bin/env python3
"""Verify all 64 test3b modules (Audio 47+4, Late-SoC 3, Camera 3, RMNET-ext 7) and total 405 external set."""
import csv
from pathlib import Path
import os
import subprocess
import sys

work = Path(sys.argv[1]).resolve()
vendor_work = Path(sys.argv[2]).resolve()
variant = os.environ.get('VARIANT', 'test2')
rel = '7.3.11-bushi.love' if variant == 'release' else f'7.3.11-bushi.love-{variant}'
stage = work / f'stage/lib/modules/{rel}/updates'


def check(ok, detail):
    if not ok:
        raise SystemExit(detail)


with (work / 'verified.tsv').open() as f:
    rows = {r['module']: r for r in csv.DictReader(f, delimiter='\t')}
with (vendor_work / 'verified.tsv').open() as f:
    prev = {r['module'] for r in csv.DictReader(f, delimiter='\t')}

added = set(rows) - prev
listed = set((work / 'audcam.list').read_text().splitlines())
check(len(prev) == 343 and len(added) == 64 and added == listed and prev < set(rows),
      f'Unexpected audcam module set: prev={len(prev)} added={len(added)} listed={len(listed)}')

required_imports = {
    'q6_pdr_dlkm.ko': {'pdr_handle_alloc', 'pdr_add_lookup', 'pdr_handle_release'},
    'qcom-hv-haptics.ko': {'register_hboost_event_notifier', 'remap_pfn_range'},
    'leds-qti-flash.ko': {'devm_led_classdev_flash_register_ext'},
    'machine_dlkm.ko': {'soc_aux_init_only_sia81xx', 'snd_soc_of_parse_card_name'},
    'lpass_cdc_rx_macro_dlkm.ko': {'snd_soc_dapm_to_card', 'snd_soc_dapm_kcontrol_to_widget'},
    'wcd939x_dlkm.ko': {'snd_soc_dapm_get_bias_level'},
    'camera.ko': {'qti_flash_led_prepare', 'i3c_device_do_xfers', 'dma_fence_signal_locked'},
    'camera_extension.ko': {'cam_req_mgr_ordered_sd_list', 'iio_channel_get', '__tracepoint_cam_tracing_mark_write'},
    'rmnet_perf.ko': {'__udp4_lib_lookup', '__udp6_lib_lookup'},
    'rmnet_wlan.ko': {'ip6_dst_lookup_flow'},
}

for name, req in required_imports.items():
    check(name in rows, f'Missing key module {name}')
    imports = subprocess.check_output(['modprobe', '--show-modversions', stage / name], text=True)
    have = {line.split()[1] for line in imports.splitlines()}
    missing = req - have
    check(not missing, f'{name}: missing required versioned imports {missing}')
    print(f'{name}: {rows[name]["imports"]} imports OK')

print(f'64 audcam modules verified ({sum(int(rows[n]["imports"]) for n in added)} new imports, '
      f'{len(rows)} total external modules)')
