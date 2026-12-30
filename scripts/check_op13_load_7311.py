#!/usr/bin/env python3
"""Validate OP13 scheduler and freezer loads after depmod and trace filtering."""
from pathlib import Path
import sys


def check_load_order(rd):
    first = set((rd / "modules.load").read_text().splitlines())
    batch = (rd / "k618_batch.load").read_text().splitlines()
    positions = {name: i for i, name in enumerate(batch)}
    deps = {}
    for line in (rd / "modules.dep").read_text().splitlines():
        path, required = line.split(":", 1)
        deps[Path(path).name] = {Path(p).name for p in required.split()}
    # The batch loader doesn't resolve dependencies. Android init does,
    # so include modules pulled in implicitly by the first stage.
    early = first.union(*(deps.get(name, set()) for name in first))
    scheduler = (
        "oplus_bsp_sched_assist.ko", "oplus_bsp_frame_boost.ko",
        "oplus_bsp_task_overload.ko", "cpufreq_bouncing.ko", "sched-walt.ko",
        "sched-penalty.ko", "oplus_bsp_close_loop.ko", "oplus_bsp_sched_ext.ko",
    )
    expected = scheduler + ("oplus_sys_hans.ko", "cpu_mpam.ko")
    for name in expected:
        if name in early or batch.count(name) != 1 or name not in deps or not (rd / name).is_file():
            raise SystemExit(f"OP13: expected one batch load with a depmod entry for {name}")
        for dep in deps[name] - early:
            if dep not in positions or positions[dep] >= positions[name]:
                raise SystemExit(f"OP13: {name} requires {dep} first")
    for provider in ("socinfo.ko", "minidump.ko"):
        if provider not in early:
            raise SystemExit(f"OP13: missing first-stage provider {provider}")
    if "mpam.ko" not in deps["cpu_mpam.ko"]:
        raise SystemExit("OP13: cpu_mpam.ko must depend on mpam.ko")
    if positions["cpu_mpam.ko"] <= positions["sched-walt.ko"]:
        raise SystemExit("OP13: sched-walt.ko must load before cpu_mpam.ko")
    for before, after in zip(scheduler, scheduler[1:]):
        if positions[before] >= positions[after]:
            raise SystemExit(f"OP13: {before} must load before {after}")
    print(f"OP13: verified dependencies and batch order for {len(expected)} modules")


if __name__ == "__main__":
    check_load_order(Path(sys.argv[1]))
