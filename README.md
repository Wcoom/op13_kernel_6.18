# 一加 13（SM8750 / PJZ110）· Linux 7.3.11 ACK 定制内核

本仓库基于 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3) 的 `v7.3.11-bushi.love-r5-fix2`，合入 11 笔 ACK 提交与 38 笔稳定候选补丁。发布内核版本字符串仍为 `7.3.11-bushi.love`。

## 源码基线

`scripts/prepare_gki_7311.sh` 先合并内核与 ACK 起点，应用已审阅的冲突修复和 interconnect debugfs 修复，再依次合入 ACK 提交与锁定的稳定候选队列。

| 项目或阶段 | 固定基线与变更 | 应用后的 `HEAD^{tree}` |
| --- | --- | --- |
| 上游参考 | `v7.3.11-bushi.love-r5-fix2`（`281acb7`） | — |
| 内核与 ACK 起点 | Linux `v7.3.11`（`5e357b17c0`）+ `android18-7.3-lts`（`eeb97cbfb6`）及上述修复 | `02acd9f48d89ea3de6ece4e01214f010626d5622` |
| ACK 前 5 笔，至 `a382fd8665` | pKVM MMIO 回退、Pixel 符号表、`count_shadow_nodes` 钩子、同步 swap 读写标志拆分、`swapon()` 钩子 | `bd74e0225639a48df0bbb7dd7ce2ca0e0818f0c9` |
| ACK 新增 6 笔，至 `af63e34758` | `android18-7.3` 全部 11 笔完成；新增固件搜索路径、rwsem、空闲负载均衡、kvmalloc、slab 和 nanosleep 钩子 | `4788aa775571eec24e297525193cf89fd848d262` |
| 稳定候选队列 | `stable-queue.git`（`a30cc9c96d`）`queue-7.3` 全部 38 笔，固化于 [队列补丁](scripts/ack-7311-stable-queue.patch) | `58100c8ee9f03e1b92dc2a0473f8d450d528aa9d` |
| KernelSU | `tiann/KernelSU`（`747fc27a73`），`KSU_VERSION=32787` | — |
| OP13 设备补丁 | 默认 24 份，含新增 `oryon-tune`、`ramoops-dt`、`mthp-64k` | — |

稳定候选队列一行是应用设备补丁前的 `src/common` 基线。默认的 `scripts/prepare_op13_gki_7311.sh` 在独立的 `src/common-test4-mc` 工作树中依次应用 24 份设备补丁（含 KernelSU 与 NoMount），保留本地改动供构建使用。

## 上游修复与本地配置

- **架构与指令集优化**。C/Rust 全局启用 Oryon-1 调优（`-mcpu=oryon-1` / `-Ctarget-cpu=oryon-1`），两者均禁用 SPE。使用 `CONFIG_FUNCTION_ALIGNMENT=16` 实现 16 字节函数对齐，补齐 Oryon-1 支持的 ARMv8 加密加速，内置 AES-CCM、SHA3、SM3、SM4-CE、CRC32/CRC32C 等全部 22 项加密/架构加速配置；显式关闭 `ARM64_SVE`、`ARM64_SME`、`ARM_SPE_PMU`。
- **调度与 Binder**。保留 EEVDF + BORE 7.0.6、WALT、HMBird II、FrameBoost、SchedAssist 和 HANS。Rust Binder 支持异步事务 UX 继承与撤销。WALT 复用 ACK 的 `android_rvh_find_new_ilb` 钩子，在筛选空闲 CPU 和 housekeeping 掩码后调用一次。
- **SM8750 MPAM**。实测 SM8750（Oryon-1）的硬件或 Hypervisor 未向 EL1 开放 CPU MPAM。`cpu_mpam.ko` 已加载，但驱动探测在配置 CPU 分区和注册调度钩子前即返回 `-ENODEV`，设备未绑定。系统级缓存（SLC）的 MPAM 能力由 `slc_mpam` 和 `platform_mpam` 通过固件通道提供。
- **调度、功耗与内存安全**。启用 `CONFIG_PREEMPT_LAZY=y`、`CONFIG_RCU_LAZY=y`、`CONFIG_RCU_NOCB_CPU_DEFAULT_ALL=y`，关闭 `RCU_LAZY_DEFAULT_OFF`；启用 `CONFIG_KFENCE=y` 与 `CONFIG_KFENCE_DEFERRABLE=y`（采样间隔 500 ms，63 个对象），以及 `CONFIG_WQ_POWER_EFFICIENT_DEFAULT=y`。
- **可选功能裁剪**。关闭 `IOSCHED_BFQ`、`BLK_DEBUG_FS`、`BLK_WBT`、`BLK_CGROUP_IOCOST`、`F2FS_IOSTAT`、`SLUB_DEBUG`、`MEM_ALLOC_PROFILING`、`DEBUG_MEMORY_INIT`、`RCU_TRACE`、`KUNIT`、`DAMON`、`SCHED_SMT`、`SCHED_PROXY_EXEC`；保留 BTF、Ftrace、Kprobes、BPF 等关键能力。
- **驱动与模块加载**。合入 SCMI 收发长度和协议版本、Memlat 采样与 CPUCP 回退、UART 初始化和设备同步修复。模块加载时识别已注册的内置同名模块，`/k618_umh` 获得真实的文件模块加载错误码。可用 `python3 scripts/report_modload_7311.py dmesg.txt` 分析保存的启动日志。
- **UFS 4.1 温度监测**。GKI 内置 `CONFIG_HWMON=y` 和 `CONFIG_SCSI_UFS_HWMON=y`，SoC 树外模块不再重复构建 `hwmon.ko`。`ufs-qcom` 启用 `UFSHCD_CAP_TEMP_NOTIF`，通过标准 `hwmon` 接口提供闪存实时温度、高低温阈值和越界事件通知。
- **内存压缩与写回**。启用 `CONFIG_SWAP=y`、`CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_ZSTD=y`，关闭 ZRAM 和 ZSWAP。默认 `CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="zstd"`，内置算法可用时在内核初始化阶段立即启用。可通过 `memcomp.compressor=` 覆盖。直接 LZ4 路径包含 r5-fix2 的去重哈希、引用计数与重压缩工作队列修复。移植自 `nakixii/memcomp` 的冷页写回支持在内存压力下将符合条件的压缩页写入真实 swap 设备，缺页时再回读。
- **64 KiB mTHP 与共享内存大页**。默认对 `MADV_HUGEPAGE` 匿名映射启用 64 KiB（order-4 / `CONT_PTE`）mTHP，其独立的 `madvise` 策略不受 ColorOS 全局 `never` 策略限制。2 MiB 仍为 `inherit`，保留 `thp_anon=` 启动参数覆盖。启用 `CONFIG_TRANSPARENT_HUGEPAGE_SHMEM_HUGE_ADVISE=y`，`shmem_enabled` 默认为 `[advise]`，允许标记了 `MADV_HUGEPAGE` 的共享内存映射使用大页。
- **原生 DT PANIC 日志**。内置 `fs/pstore/ram.c` 原生绑定 `qcom,ramoops`，通过 `memory-region` 获取动态保留区，适配 12/16/24 GB 内存布局；使用 Normal NC 映射避免 ARM64 `no-map` 区域的对齐异常。原厂 2.25 MiB 保留区分配为 256 KiB `console-ramoops-0`（兼容 ColorOS `last_kmsg.txt` / `SYSTEM_LAST_KMSG.txt`）、1 MiB `pmsg-ramoops-0` 和 4×256 KiB `dmesg-ramoops-*`（`KMSG_DUMP_OOPS`，覆盖 Oops 与 Panic），保留命令行诊断模式优先权与 `panic=5`。
- **原生 ColorOS 17 ZRAM / HybridSwap / Swappiness 桥接**。启用 `CONFIG_OP13_AUTOSWAP=y`，在 `/sys/devices/virtual/block/zram0` 下提供 14 项属性，自动匹配原厂 `sysfs_zram` SELinux 标签。`/sys/block/zram0` 为符号链接，不创建块设备。
  - `hybridswap_swapd_pause` 可暂停和恢复 `memcomp` 的后台压力写回、回收路径外的 `drain` / `defrag`、`pool_compact` 以及直接 LZ4 路径的冷页重压缩和去重。
  - `hybridswap_meminfo`、`hybridswap_stat_snap`、`mm_stat` 等统计对接 `memcomp` 与 `si_swapinfo`，`use_dedup` 直连去重状态。写回受 UFS 寿命（`hybridswap_dev_life`）和每日配额（`hybridswap_quota_day`）限制。
  - 通过 `/proc/oplus_mem/{swappiness_para,dynamic_swappiness,dynamic_direct_swappiness}` 与 `/proc/oplus_healthinfo/swappiness_para` 接入 `memcomp` 动态 swappiness。
- **按设置激活双层加密 swap**。以 `hybridswap_enable` 握手事件触发的独立隔离 kthread，取代旧的 180 秒、固定 12 GiB 轮询激活；解析 `/data/property/persistent_properties`，按用户开关、1–64 GiB 总档位与空间下限决定激活。分区层使用 `/dev/block/mapper/hybridswap_crypto`（优先级 100，约 1 GiB）；文件层通过 F2FS 固定区间与直接 I/O loop 设备启用 `/data/nandswap/swapfile`（优先级 10），容量按总档位扣除分区层计算。空间不足时尝试 8 或 4 GiB 总档位，或跳过文件层。保留 `op13_autoswap.file_mb=` 手动覆盖，可在 `/sys/module/op13_autoswap/parameters/` 查看状态。
- **网络**。内置 BBRv3 和 FQ，默认 `CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_DEFAULT_NET_SCH="fq"`。启用 `CONFIG_NET_SCH_FQ_GUARD=y` 以保持 FQ 队列和 BBRv3 pacing。
- **非特权 eBPF**。启用 `CONFIG_BPF_UNPRIV_DEFAULT_OFF=y`，`kernel.unprivileged_bpf_disabled` 的内核初值为 `2`。实测 Android 17 启动时，`netbpfload` 为兼容系统网络与 BPF 功能将其改写为 `0`，解除该 sysctl 的限制。
- **构建**。使用 LLVM/Clang 22、LLD 和 Rust 1.98.1，保留 Rust Ashmem、KernelSU 32787、NoMount、PTShare、AutoFDO 和模块版本检查。

## 准备与验证

在独立的 7.3.11 检出目录中运行，确保 `src/common` 与 `src/common-test4-mc` 尚不存在。已有工作树请先保存改动。`scripts/fetch.sh` 会把 6.18 参考内核放在同名的 `src/common`，需要用它准备外部依赖时请在另一检出目录中运行。

```bash
bash scripts/prepare_gki_7311.sh
git -C src/common rev-parse 'HEAD^{tree}'
bash scripts/prepare_op13_gki_7311.sh
bash scripts/check_sources.sh
```

- 补丁的实际顺序见 [设备源码准备脚本](scripts/prepare_op13_gki_7311.sh)。内存相关补丁按 `memcomp`、`memcomp-fix`、`memcomp-swap` 的顺序应用，`autoswap` 位于调度补丁之后。
- [源码自检脚本](scripts/check_sources.sh) 检查 Shell 和 Python 语法、源码锁定清单及补丁格式。补丁能否应用到具体源码树由准备脚本验证。

## 构建与产物

发布构建需要 [锁定版本](configs/sources.lock) 的外部源码（含 `src/KernelSU-LKM`、`src/nomount`、`src/mods8750`、`src/msm8750`、`src/hmbird`）、`port/{soc,media,vendor,audcam}`、打包工具以及已准备的 `out/gki-7311-release/.config` 和 `Kconfig.pjz110`。树外驱动测试脚本优先使用仓库内的 `port/`，也兼容相邻的 `../port/`。

```bash
bash scripts/build_release_7311.sh
```

发布脚本检查配置，构建 GKI 和签名模块，依次处理 SoC、Media、Vendor、Audcam、9 个调度模块（新增 `cpu_mpam.ko`）和 HANS。通过严格的模块 CRC 校验后，脚本将 KernelSU、NoMount 和 ZSTD initramfs 链入最终镜像，打包并校验 AnyKernel3。输出位于 `out/boot-release/`。

2026-12-30，`d8d6e75` 基线的 `build_release_7311.sh` 端到端构建通过（退出码 0）。共封装 494 个模块（已裁掉 KUnit 测试模块），29,220 项版本化导入 CRC 校验 0 差异、0 缺失。下列三项产物均已生成，AnyKernel3 包校验通过。

| 文件 | 用途 |
| --- | --- |
| `AnyKernel3-OP13-7.3.11-bushi.love.zip` | 刷机包。重打包时清除旧 boot header 中针对高通串口初始化的黑名单参数 |
| `boot-fasttest.img` | 未填充的 header v4 临时启动镜像，供 `fastboot boot` 测试 |
| `boot-full.img` | 96 MiB 的 header v4 镜像，包含使用测试密钥生成的 AVB SHA256_RSA4096 footer |

临时启动也会运行自动 swap 逻辑。测试前请确认固件的加密设备映射和文件系统布局与目标机型一致。

## 真机验证

已将 `d8d6e75` 基线镜像刷入 OnePlus 13（`PJZ110_17.0.0.103(CN01)` / Android 17 / SELinux Enforcing）。以下结果来自同一次开机后约 235 s 和 770 s 两个窗口的日志与状态采样。

- **稳定性**。两个窗口均未见 Panic、Oops、BUG、内核 WARNING 栈回溯或新增用户态崩溃。`ramoops` 已注册，`pstore` 已挂载。
- **模块加载**。`k618_load` 成功加载 347/349 个模块，`f_fs_ipc_log` 和 `ptp_kvm` 被拒绝。`/proc/modules` 共记录 457 个 `Live` 模块。
- **内存**。`PerformanceService` 未再报告 `hybridswap_swapd_pause` 节点缺失，相关 SELinux AVC 为 0。`memcomp` 的 ZSTD 压缩比约为 4.9×。共享内存的 `shmem_enabled=[advise]` 和 64 KiB 匿名 mTHP 的 `[madvise]` 策略均已生效。
- **存储**。`hwmon` 的 `ufs` 传感器实时上报温度，采样范围为 24–30 °C。

## 来源与许可

感谢 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3)、[palazik/op13_kernel_6.18](https://github.com/palazik/op13_kernel_6.18)、[JiaqiLi404/android_kernel_618_for_sm8550](https://github.com/JiaqiLi404/android_kernel_618_for_sm8550)、[nakixii/memcomp](https://github.com/nakixii/memcomp)、[Wcoom/oneplus_sm8750_kernel](https://github.com/Wcoom/oneplus_sm8750_kernel)、[OnePlusOSS](https://github.com/OnePlusOSS) 与 [Android Common Kernel](https://android.googlesource.com/kernel/common)。

本项目遵循 [GPL-2.0](LICENSE)。第三方组件遵循各自的许可证，原始版权和补丁署名归相应作者所有。
