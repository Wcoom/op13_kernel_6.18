# 一加 13（SM8750 / PJZ110）· Linux 7.3.11 ACK 定制内核

本仓库基于 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3) 的 `v7.3.11-bushi.love-r5-fix2`（`281acb7`），合入 `android18-7.3` 截至 `af63e347589d` 的 11 笔 ACK 提交。发布内核版本字符串仍为 `7.3.11-bushi.love`。

## 源码基线

`scripts/prepare_gki_7311.sh` 将 `android18-7.3-lts`（`eeb97cbfb6`）与 Linux `v7.3.11`（`5e357b17c0`）合并，应用已审阅的冲突修复和 interconnect debugfs 修复，再按以下顺序移植 ACK 提交。

| 批次 | 变更 | 应用后的 `HEAD^{tree}` |
| --- | --- | --- |
| 前 5 笔，至 `a382fd8665` | pKVM MMIO 回退、Pixel 符号表、`count_shadow_nodes` 钩子、同步 swap 读写标志拆分、`swapon()` 钩子 | `bd74e0225639a48df0bbb7dd7ce2ca0e0818f0c9` |
| 新增 6 笔，至 `af63e3475` | 多个固件搜索路径、rwsem 读锁尝试失败、空闲负载均衡 CPU 选择、kvmalloc 标志、slab 页分配和 nanosleep 钩子 | `4788aa775571eec24e297525193cf89fd848d262` |

第二行是应用设备补丁前的 `src/common` 基线。默认的 `scripts/prepare_op13_gki_7311.sh` 在独立的 `src/common-test4-mc` 工作树中依次应用 21 个补丁，保留本地改动供构建使用。

## 上游修复与本地配置

- **调度与 Binder**。保留 EEVDF + BORE 7.0.6、WALT、HMBird II、FrameBoost、SchedAssist 和 HANS。Rust Binder 支持异步事务 UX 继承与撤销。WALT 复用 ACK 的 `android_rvh_find_new_ilb` 钩子，在筛选空闲 CPU 和 housekeeping 掩码后调用一次。
- **驱动与模块加载**。合入 SCMI 收发长度和协议版本、Memlat 采样与 CPUCP 回退、UART 初始化和设备同步修复。模块加载时识别已注册的内置同名模块，`/k618_umh` 获得真实的文件模块加载错误码。可用 `python3 scripts/report_modload_7311.py dmesg.txt` 分析保存的启动日志。
- **内存压缩与写回**。启用 `CONFIG_SWAP=y`、`CONFIG_MEMCOMP=y`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_ZSTD=y`，关闭 ZRAM 和 ZSWAP。默认 `CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="zstd"`，内置算法可用时在内核初始化阶段立即启用。可通过 `memcomp.compressor=` 覆盖。直接 LZ4 路径包含 r5-fix2 的去重哈希、引用计数与重压缩工作队列修复。移植自 `nakixii/memcomp` 的冷页写回支持在内存压力下将符合条件的压缩页写入真实 swap 设备，缺页时再回读。
- **ColorOS 双层加密 swap**。启用 `CONFIG_OP13_AUTOSWAP=y`。内核会格式化并启用专用映射设备 `/dev/block/mapper/hybridswap_crypto`（优先级 100，约 1 GiB），并通过 F2FS 固定区间和直接 I/O loop 设备启用 `/data/nandswap/swapfile`（优先级 10，默认 12 GiB）。空间不足时文件层降至 8 或 4 GiB，或跳过。可在 `/sys/module/op13_autoswap/parameters/` 查看状态，使用 `op13_autoswap.file_mb=` 调整文件大小。
- **网络**。内置 BBRv3 和 FQ，默认 `CONFIG_DEFAULT_TCP_CONG="bbr"`、`CONFIG_DEFAULT_NET_SCH="fq"`。启用 `CONFIG_NET_SCH_FQ_GUARD=y` 以保持 FQ 队列和 BBRv3 pacing。
- **构建**。使用 LLVM/Clang 22、LLD 和 Rust 1.98.1，保留 Rust Ashmem、KernelSU 32778、NoMount、PTShare、AutoFDO 和模块版本检查。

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

发布脚本检查配置，构建 GKI 和签名模块，依次处理 SoC、Media、Vendor、Audcam、8 个调度模块和 HANS。通过严格的模块 CRC 校验后，脚本将 KernelSU、NoMount 和 ZSTD initramfs 链入最终镜像，打包并校验 AnyKernel3。输出位于 `out/boot-release/`。

| 文件 | 用途 |
| --- | --- |
| `AnyKernel3-OP13-7.3.11-bushi.love.zip` | 刷机包。重打包时清除旧 boot header 中针对高通串口初始化的黑名单参数 |
| `boot-fasttest.img` | 未填充的 header v4 临时启动镜像，供 `fastboot boot` 测试 |
| `boot-full.img` | 96 MiB 的 header v4 镜像，包含使用测试密钥生成的 AVB SHA256_RSA4096 footer |

临时启动也会运行自动 swap 逻辑。测试前请确认固件的加密设备映射和文件系统布局与目标机型一致。

## 来源与许可

感谢 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3)、[palazik/op13_kernel_6.18](https://github.com/palazik/op13_kernel_6.18)、[JiaqiLi404/android_kernel_618_for_sm8550](https://github.com/JiaqiLi404/android_kernel_618_for_sm8550)、[nakixii/memcomp](https://github.com/nakixii/memcomp)、[Wcoom/oneplus_sm8750_kernel](https://github.com/Wcoom/oneplus_sm8750_kernel)、[OnePlusOSS](https://github.com/OnePlusOSS) 与 [Android Common Kernel](https://android.googlesource.com/kernel/common)。

本项目遵循 [GPL-2.0](LICENSE)。第三方组件遵循各自的许可证，原始版权和补丁署名归相应作者所有。
