#!/usr/bin/env python3
"""Report OP13 module evidence from one saved boot log, as TSV on stdout.

    python3 scripts/report_modload_7311.py dmesg.txt [--rd rd/lib/modules]
        [--proc-modules proc-modules.txt] [--trace-held trace-held.txt]

Use matching build manifests and a saved /proc/modules from the same boot.
Counts refer to log lines. Concurrent finit_module callers can share a result.
With op13_modload_tolerate=1, stock callers still get legacy success for
some failures, including -ENOEXEC without a separate 'answered as loaded'
line. Older kernels also masked batch failures. On updated kernels a
k618_umh errno line and a batch refusal can describe the same attempt.
The reported batch summary is quoted verbatim, never inferred from those lines.
An attempt, a legacy 'Loaded' message or a later snapshot cannot establish
that a provider was live at the time of a CRC failure. A missing manifest
entry only establishes absence under that name in those manifests.
"""
import argparse
from collections import Counter, defaultdict
import csv
from pathlib import Path
import re
import sys


DEVICE = Path(__file__).resolve().parents[1] / 'device' / 'op13'
LAYOUT = re.compile(r'(?<![\w.-])([\w.-]+): disagrees about version of symbol module_layout\s*$')
REQUEST = re.compile(r'(?:init|modprobe): Loading module /((?:vendor|system)(?:_dlkm)?/|lib/)'
                     r'(?:lib/)?modules/(\S+\.ko(?:\.(?:zst|xz|gz))?)(?=\s|$)')
BATCH = re.compile(r'k618_load: \d+/\d+ (\S+): (trying|refused|FAULTED|no loader|no memory|could not run)')
BATCH_DONE = re.compile(r'k618_load: done: \d+ loaded, \d+ refused, \d+ died, \d+ not tried of \d+, at \d+ ms')
ERROR = re.compile(r'op13: (\S+) did not load \((-\d+)\), (answered as loaded|caller k618_umh)\s*$')
# Hints only. In particular, shared rndis_* exports do not establish USB
# function compatibility. Sideband also needs CONFIG_USB_XHCI_SIDEBAND.
CANDIDATES = {
    'oplus_ss_sleep_monitor': 'oplus_subsys_sleep_monitor',
    'usb_f_rndis': 'usb_f_gsi',
    'xhci_sideband': 'xhci_hcd',
}


def canon(path):
    return re.sub(r'\.ko(?:\.(?:zst|xz|gz))?$', '', Path(path).name).replace('-', '_')


def lines(path):
    with path.open(encoding='utf-8-sig', errors='replace') as stream:
        for line in stream:
            line = line.partition('#')[0].strip()
            if line:
                yield line


def inventory(args):
    evidence = defaultdict(set)
    if args.rd:
        for line in lines(args.rd / 'modules.dep'):
            path, sep, _ = line.partition(':')
            if not sep:
                raise ValueError(f'invalid modules.dep entry: {line}')
            evidence[canon(path)].add('staged')
        for filename, tag in [('modules.builtin', 'builtin'), ('modules.load', 'first-list'),
                              ('k618_batch.load', 'batch-list')]:
            for line in lines(args.rd / filename):
                evidence[canon(line)].add(tag)
        if not any('staged' in tags for tags in evidence.values()):
            raise ValueError('empty OP13 modules.dep')
        if not any('builtin' in tags for tags in evidence.values()):
            raise ValueError('empty OP13 modules.builtin')
    if args.proc_modules:
        for line in lines(args.proc_modules):
            fields = line.split()
            if len(fields) < 5 or fields[4] not in {'Live', 'Loading', 'Unloading'}:
                raise ValueError('expected a saved /proc/modules file')
            evidence[fields[0]].add('snapshot-' + fields[4].lower())
    return evidence


def references(trace_held):
    refs = defaultdict(set)
    for filename in ('stock/vendor_dlkm.load', 'stock/system_dlkm.load', 'mods-drop.txt',
                     'bringup-hold.txt', 'no-source.txt'):
        for line in lines(DEVICE / filename):
            refs[canon(line)].add(Path(filename).stem)
    for line in lines(DEVICE / 'stock/modules.blocklist'):
        if line.startswith('blocklist '):
            refs[canon(line.split()[1])].add('blocklist')
    if trace_held:
        for line in lines(trace_held):
            refs[canon(line)].add('trace-held')
    return refs


def report(args):
    evidence = inventory(args)
    refs = references(args.trace_held)
    warnings = Counter()
    after_init = Counter()
    requests = defaultdict(Counter)
    failures = defaultdict(Counter)
    second_stage = False
    with args.dmesg.open(encoding='utf-8-sig', errors='replace') as stream:
        for line in stream:
            if 'op13|' in line:  # boot deadline watchdog replay
                continue
            if 'init: init second stage started!' in line:
                second_stage = True
            if match := LAYOUT.search(line):
                name = match[1]  # the kernel prints info->name, not a filename
                warnings[name] += 1
                if second_stage:
                    after_init[name] += 1
            elif match := REQUEST.search(line):
                source = match[1].rstrip('/')
                requests[canon(match[2])][source] += 1
            elif match := BATCH.search(line):
                name = canon(match[1])
                if match[2] == 'trying':
                    requests[name]['batch'] += 1
                else:
                    failures[name]['batch-' + match[2]] += 1
            elif match := BATCH_DONE.search(line):
                print('reported', match[0], file=sys.stderr)
            elif match := ERROR.search(line):
                name = '<anonymous>' if match[1] == 'init_module' else canon(match[1])
                source = 'masked' if match[3] == 'answered as loaded' else 'k618_umh'
                failures[name][f'{source}({match[2]})'] += 1

    def availability(name):
        tags = evidence[name].copy()
        if args.rd and tags.isdisjoint({'staged', 'builtin'}):
            tags.add('absent-from-manifests')
        if requests[name]['lib'] or requests[name]['batch']:
            tags.add('preload-attempt')
        return ','.join(sorted(tags)) or 'unknown'

    def counts(values):
        return ','.join(f'{key}={value}' for key, value in sorted(values.items())) or '-'

    total = sum(warnings.values())
    print(f'module_layout lines={total} names={len(warnings)} repeats={total - len(warnings)} '
          f'after_second_stage={sum(after_init.values()) if second_stage else "unknown"}', file=sys.stderr)
    writer = csv.writer(sys.stdout, delimiter='\t', lineterminator='\n')
    writer.writerow(('name', 'layout', 'repeats', 'after_second_stage', 'request_lines', 'failure_lines',
                     'same_name_evidence', 'reference_lists', 'candidate_only'))
    # Also show stock requests without CRC warnings, and failed preloads
    # such as ptp_kvm that may have no subsequent stock request at all.
    stock = {n for n, req in requests.items() if req.keys() - {'lib', 'batch'}}
    for name in sorted(stock | warnings.keys() | failures.keys(), key=lambda n: (-warnings[n], n)):
        alt = CANDIDATES.get(name)
        writer.writerow((name, warnings[name], max(0, warnings[name] - 1),
                         after_init[name] if second_stage else '?',
                         counts(requests[name]), counts(failures[name]),
                         availability(name) if name != '<anonymous>' else 'unknown',
                         ','.join(sorted(refs[name])) or '-',
                         f'{alt} ({availability(alt)})' if alt else '-'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('dmesg', type=Path)
    parser.add_argument('--rd', type=Path, help='matching ramdisk lib/modules with depmod and load lists')
    parser.add_argument('--proc-modules', type=Path, help='saved /proc/modules snapshot')
    parser.add_argument('--trace-held', type=Path, help='matching trace-held.txt from hold_trace_7311.py')
    try:
        report(parser.parse_args())
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
