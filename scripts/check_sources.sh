#!/bin/bash
# Lightweight checks for pushes and pull requests. No kernel source downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
for file in scripts/*.sh tools/*.sh; do bash -n "$file"; done
python3 -I - <<'PY'
from pathlib import Path
import re

for directory in ("scripts", "tools"):
    for path in Path(directory).glob("*.py"):
        compile(path.read_bytes(), str(path), "exec")

pins = {}
for line in Path("configs/sources.lock").read_text().splitlines():
    name, selector, sha = line.split("\t")
    if name in pins or not re.fullmatch("[0-9a-f]{40}", sha):
        raise SystemExit(f"Invalid or duplicate source revision for {name}")
    if selector.startswith("commit:") and selector[7:] != sha:
        raise SystemExit(f"Inconsistent commit for {name}")
    pins[name] = sha
fetch = Path("scripts/fetch.sh").read_text()
sources = set(re.findall(r'"((?:src/[^|"]+|ref_8550))\|https://', fetch))
sources.update(re.findall(r'\$\(pin (src/[^ ]+) ', fetch))
if sources != pins.keys():
    raise SystemExit(f"Mismatch between sources and lock: {sources ^ pins.keys()}")
print(f"Script syntax OK, {len(pins)} locked source revisions")
PY
for patch in scripts/*7311*.patch perf/exp1/*.patch; do git apply --numstat "$patch" >/dev/null; done
