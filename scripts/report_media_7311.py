#!/usr/bin/env python3
"""Reconcile the failed full run with a complete virt-compatible run."""
import csv
from pathlib import Path
import re
import sys

work, full, virt = map(Path, sys.argv[1:])
with (work / 'verified.tsv').open() as source:
    expected = {row['module'] for row in csv.DictReader(source, delimiter='\t')}
extra = set((work / 'media.list').read_text().splitlines())
skip = {'boot_stats.ko', 'ipclite_test.ko'}
release = '7.3.11-bushi.love-test2'
bad = r'Kernel panic|BUG: |Oops:|WARNING:|Unknown symbol|disagrees about version|BTF: .*Invalid|module verification failed|CFI failure'


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def verify(path, excluded, failures):
    serial = path.read_text(errors='replace')
    check(release in serial and 'Power down' in serial and not re.search(bad, serial), f'{path}: kernel')
    for token in ('PJZ110 bitmap and DMA fence tests passed', 'ICC debugfs string read/write OK',
                  'tcp_bbr inserted and removed', 'QRTR datagram OK'):
        check(token in serial, f'{path}: {token}')
    for name in ('binder', 'hwbinder', 'vndbinder'):
        check(f'/dev/binderfs/{name} protocol 8' in serial, f'{path}: {name}')
    for action, wanted in [('loading', expected - excluded), ('failed', failures),
                           ('loaded', expected - excluded - failures)]:
        names = re.findall(rf'^SOC {action} (\S+)$', serial, re.M)
        check(set(names) == wanted and len(names) == len(wanted),
              f'{path}: {action} mismatch {set(names) ^ wanted}')
    state = 'FAIL' if failures else 'PASS'
    check(set(re.findall(r'^GKI7311: (\w+)$', serial, re.M)) == {state}, f'{path}: {state}')
    if failures:
        check("'/soc/boot_stats.ko': No such device" in serial, 'Unexpected boot_stats failure')
        check('Unable to load global partition information' in serial and
              "'/soc/ipclite_test.ko': Invalid argument" in serial, 'Unexpected IPCLite failure')
    print(f'{path.name}: {len(expected - excluded - failures)}/{len(expected - excluded)} loaded, guest {state}')


check(len(expected) == 284 and len(extra) == 36 and extra <= expected, 'Unexpected module manifest')
verify(full, set(), skip)
verify(virt, skip, set())
rows = ['module\tgroup\tall\tvirt']
for name in sorted(expected):
    group = 'media-board-touch' if name in extra else 'soc'
    status = 'failed\texcluded' if name in skip else 'loaded\tloaded'
    rows.append(f'{name}\t{group}\t{status}')
(work / 'load-results.tsv').write_text('\n'.join(rows) + '\n')
print('Load results reconciled. This does not test hardware probe or Android userspace.')
