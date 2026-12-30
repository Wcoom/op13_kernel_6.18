#!/usr/bin/env python3
"""Validate the exact external module set, dependencies, versions and signatures."""
import graphlib
import hashlib
from pathlib import Path
import subprocess
import sys
import os
import tempfile

work = Path(sys.argv[1]).resolve()
variant = os.environ.get('VARIANT', 'test1')
if variant not in ('test1', 'test2', 'test4', 'test4b', 'release'):
    raise SystemExit('Unknown kernel variant')
out = Path(__file__).resolve().parents[1] / (f'out/gki-7311-{variant}' if variant != 'test1' else 'out/gki-7311')
release = '7.3.11-bushi.love' if variant == 'release' else '7.3.11-bushi.love-' + variant
stage = work / 'stage/lib/modules' / release
soc = work / 'soc'
marker = b'~Module signature appended~\n'


def check(ok, detail):
    if not ok:
        raise SystemExit(detail)


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def expected(directory):
    return {str(Path(line).with_suffix('.ko')) for line in
            (directory / 'modules.order').read_text().splitlines()}


def norm(name):
    return Path(name).stem.replace('-', '_')


media = work / 'media'
vendor_dirs = work / 'vendor.dirs'
audcam_dirs = work / 'audcam.dirs'
tables = [out, soc]
if media.exists():
    tables.extend(media / d for d in (work / 'media.dirs').read_text().splitlines())
if vendor_dirs.exists():
    vendor_root = work / 'vendor_work' if (work / 'vendor_work').exists() else work
    tables.extend(vendor_root / d for d in vendor_dirs.read_text().splitlines())
if audcam_dirs.exists():
    tables.extend(work / d for d in audcam_dirs.read_text().splitlines())
symbols = {}
for table in tables:
    sym = table / 'Module.symvers'
    if not sym.exists():
        continue
    for line in sym.read_text().splitlines():
        crc, name, owner, *_ = line.split()
        check(name not in symbols, f'duplicate export {name}')
        symbols[name] = int(crc, 16), owner

all_paths = {str(p.relative_to(stage)) for p in stage.rglob('*.ko')}
vendor = expected(soc)
check(len(vendor) == 248, 'Unexpected SoC set size')
media_tables = [media / d for d in (work / 'media.dirs').read_text().splitlines()] if media.exists() else []
if media.exists():
    for table in media_tables:
        for path in expected(table):
            name = Path(path).name
            check(name not in vendor, f'Duplicate media module {name}')
            vendor.add(name)
    check({'msm_drm.ko', 'msm_kgsl.ko', 'oplus_bsp_boot_projectinfo.ko'} <= vendor,
          'Missing display, GPU or project info')
if (work / 'vendor.list').exists():
    for name in (work / 'vendor.list').read_text().splitlines():
        check(name not in vendor, f'Duplicate vendor module {name}')
        vendor.add(name)
if (work / 'audcam.list').exists():
    for name in (work / 'audcam.list').read_text().splitlines():
        check(name not in vendor, f'Duplicate audcam module {name}')
        vendor.add(name)
check(all_paths == ({'updates/' + name for name in vendor} |
                    {'kernel/' + name for name in expected(out)}), 'Staged files mismatch')
builtin = (out / 'modules.builtin').read_text().splitlines()
names = {norm(name) for name in all_paths}
check(len(names) == len(all_paths), 'Normalized module names collide')
check(not names.intersection(map(norm, builtin)), 'Module overlaps a built-in')
graph = {}
for line in (stage / 'modules.dep').read_text().splitlines():
    name, children = line.split(':')
    graph[name] = children.split()
check(set(graph) == all_paths, 'depmod omitted or added a module')
order = list(graphlib.TopologicalSorter(graph).static_order())
check(set(order) == all_paths, 'Missing dependency')
closure = {}
for rel in order:
    deps = run('modinfo', '-F', 'depends', stage / rel)
    direct = {name.replace('-', '_') for name in deps.split(',') if name}
    full = direct.copy()
    for dep in direct:
        full.update(closure[dep])
    check(full == set(map(norm, graph[rel])), f'{rel} depmod closure mismatch')
    closure[norm(rel)] = full
count = 0
report = ['module\timports\tsha256\tdependencies']
with tempfile.TemporaryDirectory() as tmp:
    temp = Path(tmp)
    cert = temp / 'cert.pem'
    subprocess.run(['openssl', 'x509', '-inform', 'DER', '-in', out / 'certs/signing_key.x509',
                    '-out', cert], check=True)
    for name in sorted(vendor):
        rel = 'updates/' + name
        path = stage / rel
        data = path.read_bytes()
        check(data[:6] == b'\x7fELF\x02\x01' and data[18:20] == b'\xb7\0', name)
        check(f'vermagic={release} '.encode() in data, f'{name} vermagic')
        check(run('modinfo', '-F', 'name', path) == norm(name), f'{name} module name')
        check(data.endswith(marker), f'{name} missing signature')
        end = len(data) - len(marker) - 12
        size = int.from_bytes(data[end + 8:end + 12], 'big')
        check(0 < size < end and data[end + 2] == 2, f'{name} signature format')
        (temp / 'signature').write_bytes(data[end - size:end])
        (temp / 'payload').write_bytes(data[:end - size])
        verify = subprocess.run(['openssl', 'cms', '-verify', '-binary', '-inform', 'DER',
                                 '-nointern', '-noverify', '-certfile', cert,
                                 '-in', temp / 'signature', '-content', temp / 'payload',
                                 '-out', '/dev/null'], capture_output=True)
        check(not verify.returncode, f'{name} signature: {verify.stderr!r}')
        imports = run('modprobe', '--show-modversions', path).splitlines()
        check(imports, f'{name} no versioned imports')
        providers = set()
        for line in imports:
            crc, symbol = line.split()
            check(symbol in symbols and symbols[symbol][0] == int(crc, 16), f'{name}: {symbol}')
            owner = symbols[symbol][1]
            if owner != 'vmlinux':
                providers.add(norm(owner))
        direct = {n.replace('-', '_') for n in run('modinfo', '-F', 'depends', path).split(',') if n}
        check(providers == direct, f'{name} dependencies: {providers} {direct}')
        count += len(imports)
        report.append(f'{name}\t{len(imports)}\t{hashlib.sha256(data).hexdigest()}\t' +
                      ','.join(sorted(providers)))
(work / 'verified.tsv').write_text('\n'.join(report) + '\n')
print(f'{len(vendor)} ARM64 external modules verified with GKI signing certificate')
print(f'{count} matching versioned imports, {len(order)} modules in acyclic depmod graph')
