#!/usr/bin/env python3
"""Check the staged scheduler sources, or the nine newly signed module files."""
import re
import runpy
import sys
from pathlib import Path

NAMES = {
    "oplus_bsp_sched_assist", "oplus_bsp_frame_boost", "oplus_bsp_task_overload",
    "cpufreq_bouncing", "sched-walt", "cpu_mpam", "sched-penalty", "oplus_bsp_close_loop",
    "oplus_bsp_sched_ext",
}


def require(condition, message):
    if not condition:
        raise SystemExit(f"sched: {message}")


def check_sources(common, work):
    files = []
    targets = set()
    for path in work.rglob("Kbuild"):
        contents = path.read_text()
        obj = re.search(r"^obj-m \+= ([\w-]+)\.o$", contents, re.M)
        require(obj, f"missing module target in {path}")
        name = obj[1]
        require(name not in targets, f"duplicate {name}")
        targets.add(name)
        linked = re.search(rf"^{re.escape(name)}-y := (.*)$", contents, re.M)
        objects = linked[1].split() if linked else [name + ".o"]
        for entry in objects:
            src = path.parent / (entry.removesuffix(".o") + ".c")
            require(src.is_file(), f"missing {src}")
            files.append(src)
    require(targets == NAMES, f"unexpected module set {targets ^ NAMES}")

    def read(path):
        return (work / path).read_text()

    sa = "cpu/sched/sched_assist/"
    owner = read(sa + "sa_oemdata.c")
    require("sizeof(struct op13_task)" in owner and
            "memset(&task->scx, 0, sizeof(task->scx))" in owner and
            "EXPORT_SYMBOL_GPL(get_oplus_ext_entity)" in owner,
            "missing task extension lifetime handling")
    for header in ("hmbird/hmbird_common.h", sa + "hmbird_common.h"):
        entity = re.search(r"struct scx_entity \{.*?\n\};", read(header), re.S)
        require(entity, f"missing scx_entity in {header}")
        if header.startswith("hmbird/"):
            original = entity[0]
        else:
            require(original == entity[0], "two incompatible scx_entity layouts")
    for name, target in (("sa_common.h", sa + "sa_common.h"),
                         ("cpufreq_bouncing.h", "cpu/cpufreq_bouncing/cpufreq_bouncing.h"),
                         ("task_overload.h", "cpu/oplus_overload/task_overload.h")):
        require((work / "inc/linux" / name).samefile(work / target), f"wrong overlay {name}")
    for path, queue in (("walt/input-boost.c", "inputboost_wq"),
                        ("cpu/cpufreq_bouncing/cpufreq_bouncing.c", "cb_qos_wq")):
        call = re.search(rf'alloc_workqueue\(\s*"{queue}"\s*,\s*([^,]+),', read(path))
        require(call and {flag.strip() for flag in call[1].split("|")} == {"WQ_PERCPU", "WQ_HIGHPRI"},
                f"{queue} must explicitly request a high-priority per-CPU workqueue")
    walt = read("inc/linux/sched/walt.h")
    require("sizeof(struct walt_task_struct) <= OP13_TASK_VENDOR_BYTES" in walt and
            "android_task_vendor_data(&init_task)" in walt, "missing WALT storage checks")
    require("SCHED_BORE" in (common / "kernel/sched/fair.c").read_text(), "missing r3 BORE")
    patch = Path(__file__).with_name("ack-7311-op13-sched.patch").read_text()
    required = set(re.findall(r"^\+EXPORT_TRACEPOINT_SYMBOL_GPL\((\w+)\);", patch, re.M))
    require(required, "empty GKI hook set")
    gki = "\n".join((common / p).read_text() for p in
                    re.findall(r"^\+\+\+ b/(\S+)$", patch, re.M))
    modules = "\n".join(p.read_text() for p in files)
    for hook in sorted(required):
        require(f"HOOK({hook}," in gki and f"trace_{hook}(" in gki and
                f"EXPORT_TRACEPOINT_SYMBOL_GPL({hook})" in gki and hook in modules,
                f"incomplete declaration, call, export or consumer for {hook}")
    require("hb_bpf_find_user_dsq" in modules and "op13_scx_find_user_dsq" in gki,
            "missing native HMBird DSQ support")
    print(f"sched: {len(targets)} targets, {len(files)} C objects, {len(required)} new GKI hooks")


def check_modules(symvers, existing, signed):
    # The general release CRC report tolerates missing providers. Require a
    # unique versioned provider for each new scheduler import before staging.
    crc = runpy.run_path(str(Path(__file__).with_name("k618_stage_crc.py")))
    require({p.stem for p in signed.glob("*.ko")} == NAMES, "incomplete signed set")
    providers = {}
    for line in symvers.read_text().splitlines():
        value, sym, owner, *_ = line.split()
        if owner == "vmlinux":
            providers.setdefault(sym, []).append((owner, int(value, 16)))
    imports = {}
    for directory in (existing, signed):
        for path in directory.glob("*.ko"):
            data = path.read_bytes()
            sections, raw = crc["sections"](data)
            for sym, value in crc["exports"](data, sections, raw).items():
                providers.setdefault(sym, []).append((path.name, value))
            if directory == signed:
                imports[path.name] = crc["imports"](data, sections)
    # Without CONFIG_QTI_MPAM the vendor header provides no-op stubs.
    required = {"__tracepoint_android_vh_mpam_set", "android_task_vendor_data",
                "qcom_mpam_get_version", "qcom_mpam_get_cache_partition",
                "qcom_mpam_set_cache_partition", "qcom_mpam_config_monitor"}
    missing = required - imports["cpu_mpam.ko"].keys()
    require(not missing, f"cpu_mpam missing imports {sorted(missing)}")
    count = 0
    for name, symbols in imports.items():
        require(symbols, f"no modversions in {name}")
        for sym, expected in symbols.items():
            found = providers.get(sym, [])
            require(len(found) == 1 and found[0][1] == expected,
                    f"{name} needs {sym} CRC {expected:#010x}, found {found}")
            count += 1
    print(f"sched: {len(imports)} modules, {count} CRCs matched")


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--sources":
        check_sources(*map(Path, sys.argv[2:]))
    elif len(sys.argv) == 5 and sys.argv[1] == "--modules":
        check_modules(*map(Path, sys.argv[2:]))
    else:
        raise SystemExit("usage: check_sched_7311.py --sources C W | --modules Module.symvers K signed")
