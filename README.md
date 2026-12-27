# OnePlus 13 (SM8750 / PJZ110) · Linux 7.3.11 ACK 定制内核

基于 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3)（`v7.3.11-bushi.love-r4`）下游移植并定制的一加 13（`SM8750 / PJZ110`）**Android Common Kernel 7.3.11** 纯净内核仓库。

## 定制变更与核心特性

1. **最新 7.3 ACK 基线合并**
   - 在 `android18-7.3-lts`（`eeb97cbfb6`）+ Linux 稳定版 `v7.3.11`（`5e357b17c0`）三方合并基础上，通过 `scripts/prepare_gki_7311.sh` 额外合入上游 `android18-7.3`（`a382fd8665`）最新 5 笔 ACK 提交（含 pKVM MMIO fallback、`count_shadow_nodes` hook、`SWP_SYNCHRONOUS_IO` 读写拆分、`swapon()` vendor hook 等）。
   - 使用 LLVM/Clang 22.1.8 + LLD + Rust 1.98.1 构建，保留原生 **Rust Binder**、**Rust Ashmem**、**KernelSU (32778)**、**NoMount**、**PTShare**、**EEVDF + BORE 7.0.6**、**AutoFDO**、**8 个一加/WALT/HMBird II 调度模块**与 **HANS (`oplus_sys_hans.ko`)**。
2. **`memcomp` ZSTD + Swap 冷页换出模式（`scripts/ack-7311-op13-memcomp-swap.patch`）**
   - 启用 `CONFIG_SWAP=y`、`CONFIG_MEMCOMP=y`、`CONFIG_MEMCOMP_DEFAULT_COMPRESSOR="zstd"`、`CONFIG_ZSMALLOC=y`、`CONFIG_CRYPTO_ZSTD=y`，关闭 `CONFIG_ZRAM` 与 `CONFIG_ZSWAP`。
   - 移植并适配 `nakixii/memcomp` `v1-0007` 冷页换出（writeback to real swap）至 Linux 7.3 交换槽位与异步 I/O 接口（`folio_alloc_swap` / `folio_dup_swap` / `swap_io_ctx` / `swap_read_folio_memcomp` / `zs_obj_read_begin`），支持内存压力下将 `memcomp` 冷压缩页写回真实 swap 设备并在缺页时回读。
3. **纯内核空间自动开启 ColorOS 双层加密 Swap（`scripts/ack-7311-op13-autoswap.patch`）**
   - 启用 `CONFIG_OP13_AUTOSWAP=y`，无需任何用户态脚本、Magisk/KernelSU 模块或 `init.rc` 改动，由内核 `op13_autoswap` 线程在 ColorOS 完成开机加密准备后纯内核态自动激活双层 Swap（默认共 `13 GiB`）：
     - **高优先级层（`prio=100`，`1 GiB`）**：自动格式化并挂载 ColorOS 专用硬件内联加密块设备 `/dev/block/mapper/hybridswap_crypto`（基于 `sda13` `PARTNAME=hybridswap` 的 `dm-default-key` `aes-xts-plain64`，启用 `SWAP_FLAG_DISCARD`）。
     - **低优先级层（`prio=10`，默认 `12 GiB / 12288 MiB`）**：在 ColorOS 每次开机自动重建的 `per_boot_ref` 加密目录 `/data/nandswap/swapfile` 中，纯内核态执行 F2FS `FI_PIN_FILE` 钉住块区、256 MiB 分块 `fallocate` 预分配、4 KiB `LO_FLAGS_DIRECT_IO` 直通 `loop` 绑定与 `swapon`（禁用 loop discard 以避免对 F2FS pinned 区间打洞；当 `/data` 剩余空间低于阈值时自动降档至 `8 GiB / 4 GiB` 或安全跳过）。
   - 支持通过 `/sys/module/op13_autoswap/parameters/` 查看实时状态（`part_active`、`file_active`、`active_file_mb`、`loop_idx`）或通过内核 cmdline（`op13_autoswap.file_mb=` 等）调整参数。
4. **默认内置 BBRv3 + FQ + FQ Guard（`scripts/ack-7311-op13-fq-guard.patch`）**
   - `CONFIG_TCP_CONG_BBR=y`、`CONFIG_DEFAULT_BBR=y`、`CONFIG_DEFAULT_TCP_CONG="bbr"`（内置默认，关闭 `DEFAULT_CUBIC`）。
   - `CONFIG_NET_SCH_FQ=y`、`CONFIG_NET_SCH_DEFAULT=y`、`CONFIG_DEFAULT_FQ=y`、`CONFIG_DEFAULT_NET_SCH="fq"`。
   - 从 [Wcoom/oneplus_sm8750_kernel](https://github.com/Wcoom/oneplus_sm8750_kernel) 引入 `net/sched/fq_guard.c` 并适配 Linux 7.3（`qdisc_create_by_kind`、`dev_deactivate(dev, false)`、`new->depth = 0`），启用 `CONFIG_NET_SCH_FQ_GUARD=y`，防止用户态队列规则配置把默认 `fq` qdisc 替换掉而导致 BBRv3 pacing 失效。
5. **移除恒压快充、A1 2800mV 与 `bushi_addon` 附加模块**
   - 完全移除 `cvchg`（恒压快充）、`uvctl`（默认 A1 2800mV 电池解容）、`bushi_power` 与 `bushi_addon-v1.0.0-7.3.11-bushi.love.zip` 及其全部构建/校验脚本，仅输出纯净内核镜像与 AnyKernel3 刷机包。

---

## 核心补丁索引

- **GKI 核心补丁（`scripts/ack-7311-*.patch`）**：
  - `ack-7311-merge.patch` / `ack-7311-icc.patch`：ACK 7.3 与 Linux `v7.3.11` 合并消解及 `interconnect` debugfs 修复。
  - `ack-7311-op13-boot.patch` / `ack-7311-op13-nvmem.patch` / `ack-7311-op13-ucsi.patch`：OP13 启动适配、NVMEM 畸形 DT cell 容错与 UCSI 快充握手修复。
  - `ack-7311-op13-memcomp.patch` / `ack-7311-op13-memcomp-fix.patch` / `ack-7311-op13-memcomp-swap.patch` / `ack-7311-op13-autoswap.patch`：`memcomp` 核心、dedup/recomp 修复、ZSTD + swap 冷页写回 7.3 移植与纯内核态 ColorOS 双层加密 Swap 自动开启。
  - `ack-7311-op13-bbr3.patch` / `ack-7311-op13-fq-guard.patch`：BBRv3 与 Linux 7.3 适配版 FQ Guard。
  - `ack-7311-op13-ksu.patch` / `ack-7311-op13-nomount.patch` / `ack-7311-op13-bore.patch` / `ack-7311-op13-rust-binder.patch` / `ack-7311-op13-f2fs-ptshare.patch` / `ack-7311-op13-mm-arm64-backports.patch` / `ack-7311-op13-fs-gpio-fixes.patch` / `ack-7311-op13-modload-order.patch` / `ack-7311-op13-autofdo.patch` / `ack-7311-op13-ptshare.patch` / `ack-7311-op13-hans.patch` / `ack-7311-op13-sched.patch`。
- **SM8750 / OPLUS 树外驱动补丁**：
  - `soc-7311.patch`、`media-7311.patch`、`media-7311-drm.patch`、`media-7311-r3.patch`、`vendor-7311.patch`、`audcam-7311.patch`、`sched-7311.patch`。

---

## 构建与校验流程

1. **拉取锁定源码与准备 7.3.11 GKI 源码树**：
   ```bash
   bash scripts/fetch.sh
   bash scripts/prepare_gki_7311.sh          # 合并 ACK 7.3 最新提交 + Linux v7.3.11 -> src/common
   bash scripts/prepare_op13_gki_7311.sh     # 按序应用全部 OP13 补丁（含 memcomp-swap、autoswap 与 fq-guard）-> src/common-test4-mc
   ```
2. **全量构建与打包**（准备好 `port/{soc,media,vendor,audcam}` 后）：
   ```bash
   bash scripts/build_release_7311.sh
   ```
   依次完成：
   - 构建并校验 `7.3.11-bushi.love` 内核与 GKI 签名模块（`verify_gki_7311.py`）。
   - 分阶段编译、签名并校验 408 个外部驱动：`test_soc_7311.sh`（249）→ `test_media_7311.sh`（36）→ `test_vendor_7311.sh`（59）→ `test_audcam_7311.sh`（64）。
   - 编译并校验 8 个调度模块（`build_sched_7311.sh`）与 `oplus_sys_hans.ko`（`build_hans_7311.sh`）。
   - 执行全量严格 CRC 校验（`k618_stage_crc.py --strict`，536 模块 / 30,457 项版本化符号导入 0 差异）与最终 `Image` 重链（内置 KernelSU + NoMount + ZSTD initramfs）。
   - 打包并验证 `boot-fasttest.img`、`boot-full.img`（96 MiB + AVB SHA256_RSA4096）与 `AnyKernel3-OP13-7.3.11-bushi.love.zip`（`test_ak3.sh`）。
3. **语法与补丁自检**：
   ```bash
   bash scripts/check_sources.sh
   ```

---

## 交付产物（`out/boot-release/`）

| 文件 | 说明 |
| --- | --- |
| `AnyKernel3-OP13-7.3.11-bushi.love.zip` | 纯净 AK3 刷机包（内置生产 cmdline 与 ZSTD initramfs 536 模块驱动层，保留原 `boot` header 与 AVB footer） |
| `boot-fasttest.img` | 未填充 header v4 临时启动镜像（仅用于 `fastboot boot` 临时测试，不改动分区） |
| `boot-full.img` | 96 MiB 完整 header v4 `boot` 分区镜像（含原厂匹配 AVB 测试签名 footer） |
| `SHA256SUMS` | 交付产物的 SHA-256 校验表 |

## 来源与许可

感谢 [UserCrazyLove/op13_kernel_7.3](https://github.com/UserCrazyLove/op13_kernel_7.3)、[palazik/op13_kernel_6.18](https://github.com/palazik/op13_kernel_6.18)、[JiaqiLi404/android_kernel_618_for_sm8550](https://github.com/JiaqiLi404/android_kernel_618_for_sm8550)、[nakixii/memcomp](https://github.com/nakixii/memcomp)、[Wcoom/oneplus_sm8750_kernel](https://github.com/Wcoom/oneplus_sm8750_kernel)、[OnePlusOSS](https://github.com/OnePlusOSS) 与 [Android Common Kernel](https://android.googlesource.com/kernel/common)。

本项目遵循 [GPL-2.0](LICENSE)。第三方组件遵循各自的许可证，原始版权和补丁署名归相应作者所有。
