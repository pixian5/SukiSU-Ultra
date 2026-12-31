# 麦芒 6（RNE-AL00）把 root 换成 SukiSU-Ultra：可行性与路线分析

> 分析时间：2026-12-31 23:03（GMT+8）
> 撰写模型：Doubao
> 依据：本仓库 `README.md`、`docs/guide/how-to-integrate.md`、camellian 兼容性评估与复跑手册、`经验/05-SukiSU集成与用户态链路.md`；麦芒 6 实机只读采集（adb + root 读 `/proc/config.gz` 等）；解锁前后分区备份；公开资料（hi6250 EMUI 8 内核源码、Siberia 内核 XDA 帖、Coconutat hi6250 KernelSU 仓库、KernelSU 非 GKI 官方文档、KernelSU_on_Huawei 支持列表）。
> 边界：**只读分析，本轮没有写手机任何分区**。

---

## 0. 结论（先说）

- **能换，但没有现成包可刷。** SukiSU-Ultra 在非 GKI 设备上只有一条路：拿厂商开源内核查改（`builtin` 分支手动挂钩）→ 自己编内核 → 刷 `kernel` 分区 → 把 `ramdisk` 恢复原厂（去掉 Magisk）→ 装 SukiSU-Ultra 管理器。
- 本机内核是 **4.4.23**，SukiSU 上游与 KernelSU 官方都写明非 GKI 最低支持 **4.14**，4.4 属于「要自己反向移植」的级别，比 camellia（4.14）多一层功课。
- 但不是死路：hi6250 / EMUI 8 的 4.4 源码公开且有社区移植先例（Coconutat 的 `android_kernel_huawei_hi6250-8_Exp` 就是 4.4 + KernelSU + 自带 aarch64-linux-android-4.9 工具链）；本仓库 `builtin` 分支里也有 `< 4.10` 的分支适配（两参数 `security_add_hooks`、`key_permission` hook 等）。
- 退路充足：现有 Magisk Alpha 31100 只在 ramdisk 上，`kernel` 分区仍是原厂；原厂 `kernel.img` / `ramdisk.img` 与 Magisk Alpha 补丁 ramdisk 镜像都已在本机备份，随时 `su dd` 写回。
- 建议的第一步**不碰手机**：在云主机上先把「原厂 4.4 源码编出可开机内核」这一步跑通，再谈 SukiSU 挂钩。

---

## 1. 本机现状（只读采集）

| 项目 | 值 |
| --- | --- |
| 机型 | HUAWEI 麦芒 6 `RNE-AL00`，SoC `hi6250`（Kirin 659，`ro.boot.hardware=hi6250`） |
| 系统 | EMUI 8.0.0（Android 8.0 / SDK 26），`ro.build.description` 为 `RNE-AL00-user 8.0.0 ... 383(C00)`，fingerprint 写 378(C00) |
| 内核 | `4.4.23+ #1 SMP PREEMPT Wed Nov 9 18:08:35 CST 2022 aarch64`，编译器 gcc 4.9.x 20150123 |
| 启动锁 | `userlock=unlocked bootlock=unlocked`，`ro.boot.verifiedbootstate=ORANGE`（已解锁） |
| 刷写通道 | **fastboot 不能刷**：之前实测 `fastboot flash ramdisk` 返回 `Command not allowed`（FRP 状态非 1，只放行白名单命令）；改分区只能靠 root 的 `su dd` |
| 分区 | `kernel` = mmcblk0p30（24 MB，**Android bootimg 头，只含 kernel，ramdisk_size=0**，kernel_addr 0x480000，page 2048，kernel 11,757,453 字节）；`ramdisk` = p31（16 MB）；另有 `dts` p34 / `dto` p35 / `vbmeta` p41 等 |
| 当前 root | **Magisk Alpha `0972f67d-alpha` (31100)**：改的是 `ramdisk` 分区（magiskinit），`kernel` 分区未动，`su` 可用、SELinux Enforcing |
| 内核配置（`/proc/config.gz`） | `CONFIG_KPROBES` **未开**；`KALLSYMS=y`、`KALLSYMS_ALL=y`、`MODULES=y`、`DEBUG_RODATA=y`；`SECURITY_SELINUX=y` 默认 SELinux；`/system/lib/modules` 不存在 |

---

## 2. 为什么不能「像 Magisk 那样直接装」

1. **非 GKI 没有 LKM 可加载**：SukiSU 的「管理器直接安装 / 内核模块（LKM）」只面向 GKI（5.10+）设备；本机是 4.4 非 GKI，只能把 SukiSU 编进内核。上游文档也说明：非 GKI 碎片化严重，**不提供现成 boot 镜像**，前提是「有开源、能开机的内核源码」。
2. **`main` 分支（kprobe 运行时挂钩）走不通**：它要求 `CONFIG_KPROBES=y`，而本机内核配置里 `# CONFIG_KPROBES is not set`——要么改配置重编内核打开它，要么走 `builtin` 分支的手动挂钩。`builtin` 更贴合 camellia 的成熟经验。
3. **与 Magisk 不共存**：Magisk 改 ramdisk 的 magiskinit、KernelSU 系改内核 hook，两套 root 同时开会打架。换过去意味着：`ramdisk` 恢复原厂、卸载 Magisk（包括 `/data/adb/magisk` 等环境）；管理器也要换成 **SukiSU-Ultra 管理器**，且内核编译时会写死管理器证书哈希，**内核与管理器必须配套**。

---

## 3. 可行性的三个支点（公开资料）

| 支点 | 内容 | 对本机的意义 |
| --- | --- | --- |
| hi6250 EMUI 8 源码公开 | `hisi-oss/android_kernel_huawei_hi6250-8`（EMUI 8 的 4.4 内核源码镜像）；社区还有 Siberia kernel（4.4.302，XDA 帖列了 RNE-L03、PRA、BLN 等 hi6250 EMUI 8 机型实测可跑） | 有源码可编。XDA 帖特别提醒「某些 RNE 机型需要低版本 EMUI，否则 WiFi 会坏」——选源码/底包时要核对 |
| hi6250 4.4 有 KernelSU 先例 | `Coconutat/android_kernel_huawei_hi6250-8_Exp`：「4.4 Kernel for hi6250 devices (EMUI 8)」+ KernelSU 分支 + `aarch64-linux-android-4.9` 工具链 + `build_Kernel.sh`；作者说支持 KernelSU、开启 PTRACE | 证明 4.4 上 KernelSU 系能挂上，可当**参考实现**用；但它是老 KernelSU 时代、无 Release，不是可刷包 |
| SukiSU `builtin` 自身向下兼容 | `kernel/hook/lsm_hook.c` 对 `LINUX_VERSION_CODE < 4.10` 用两参数 `security_add_hooks`、并挂 `key_permission`；`include/util.h`、`infra/file_wrapper.c` 等有 `< 4.4/4.7/4.10` 条件分支 | 4.4 不是完全没考虑过，但官方口风仍是「最低 4.14，更低自行反向移植」，编译报错要自己修 |

另外查过 `xixiaobei-bei/KernelSU_on_Huawei`（多款华为机型的 KernelSU/SukiSU-Nova/RKSU 内核发布）：**支持列表里没有 RNE / hi6250**，且明确「内核至少得是 4.9 版本」，不能直接拿来用。

---

## 4. 换成 SukiSU-Ultra 的步骤（草案）

### 阶段 0：留退路（已完成，只读）

- 已有备份：`nv_backup_rne_al00/kernel.img`（原厂 kernel 分区）、`nv_backup_rne_al00/ramdisk.img`（原厂 ramdisk）、`work/magisk_alpha_31100_ramdisk.img`（Magisk Alpha 补丁 ramdisk）、`work/magisk_patched_ramdisk_v2.img`（官方 26.4 补丁 ramdisk）。
- 刷写靠 `su dd`，**一旦新内核起不来就没有 fastboot 兜底**（`fastboot flash` 被拒；`getvar` 还会挂死 USB）。所以每一步都要单变量、先验证再前进。

### 阶段 1：云主机上先把「原厂内核源码」编出来（不碰手机）

1. 取源码：`hisi-oss/android_kernel_huawei_hi6250-8`（EMUI 8 的 4.4 源码；选本机底包对应的 defconfig）；参考 `Coconutat/android_kernel_huawei_hi6250-8_Exp` 的 `build_Kernel.sh`（含它自带的 `aarch64-linux-android-4.9` 工具链——与原厂 `gcc 4.9.x 20150123` 同一代）。
2. 环境：云主机 Linux x86_64（区分大小写文件系统），`ARCH=arm64`、`CROSS_COMPILE=...-`，产出 `arch/arm64/boot/Image`。
3. 打包：`kernel` 分区是标准 bootimg 头（`ANDROID!`，kernel_addr 0x480000、page 2048、cmdline 沿用原厂、ramdisk_size=0）。用 `unpackbootimg/mkbootimg` 或 camellia 的 `pack_boot.py` 思路：**以原厂 `kernel.img` 为基线，只替换 kernel 字段**，修改后的 bootimg 校验字段一并重算。
4. 不动的分区：`dts` / `dto`（bootloader 对 DTS 镜像格式有校验，换格式会被拒）、`vbmeta`（解锁状态，Magisk 已改 ramdisk 也未动 vbmeta 一样能开机）。
5. 验收：打包产物先在本地核对（大小、头、cmdline、`strings` 里 `Linux version 4.4.23` 等）。

### 阶段 2：把 SukiSU `builtin` 挂进 4.4 内核（工作量最大）

- 在源码根跑 `bash kernel/setup.sh builtin`（把内核侧代码挂到 `drivers/kernelsu`，改 `drivers/Makefile`、`drivers/Kconfig`）；defconfig 打开 `CONFIG_KSU=y`；**第一版先关** `CONFIG_KSU_SUSFS`、`CONFIG_KPM`（SUSFS 在 camellia 上是自研 4.14 兼容层才通的，先不碰）。
- 手动挂钩落点（对照 camellia 4.14 的集成经验 + KernelSU_on_Huawei 的改法）：
  - `fs/exec.c`：`do_execveat_common`（execve）
  - `fs/open.c`：`faccessat`
  - `fs/stat.c`：`vfs_fstatat`
  - `fs/read_write.c`：`vfs_read`
  - `kernel/reboot.c`：`SYSCALL_DEFINE4(reboot)` → `ksu_handle_sys_reboot`（**缺了它 ksud 拿不到驱动 fd**，camellia 踩过）
  - `kernel/sys.c`：`setresuid`（SUSFS 下用来关 seccomp / umount）
  - `security/selinux/hooks.c`：`check_nnp_nosuid` 等
  - `fs/namespace.c`：`path_umount`；`drivers/input/input.c`：`input_handle_event`（安全模式）
  - LSM hook 注册：4.4 用两参数 `security_add_hooks`（`builtin` 已有 `<4.10` 分支）
- 4.4 相对 4.14 预计要多做的兼容（现实预期）：
  - `kernel_read` / `kernel_write` 在 4.4 不存在（4.14 才有），要反向移植（社区有 ≤4.9 的 KernelSU backport 补丁可参考）；
  - camellia 在 4.14 上打过的 5 类兼容补丁（见 `tools/camellian/patches/sukisu-kernel.patch`）逐条对照；4.4 的 `struct path`、`kstrdup`、`vfs_*` 接口差异可能再冒出一批编译错；
  - 逐条修到 `make` 通过为止，再用 `llvm-nm` 之类看 `ksu_` 符号有没有进 Image。
- 备选路线（先不首选）：编内核时打开 `CONFIG_KPROBES=y`，试 `main` 分支的 kprobe 挂钩（不改挂钩源码，省手改）；但 `main` 主要面向 GKI，4.4 上能否编过、kprobe 是否正常未知。

### 阶段 3：编、打包、核对

- 编译命令参照 camellia `build.sh`（`ARCH=arm64`、`CROSS_COMPILE` 指向 4.9 工具链，`-j4`）。
- 核对：Image 体积是否放得下（原 kernel 11.75 MB，分区 24 MB）；打包后结构校验（照 camellia 的 12 项校验思路）。
- 复用资产：`tools/camellian/scripts/pack_boot.py`、`integrate.py`（挂钩接入脚本，需改造成 4.4 的落点）、`verify_manager_apk.py` 等。

### 阶段 4：刷入与切换（建议分两步，每步单独验证）

| 步骤 | 做什么 | 目的 / 判据 |
| --- | --- | --- |
| 第 1 步：验证链路 | 用 `su dd` 把「**原样自编内核**」（不带 SukiSU）写进 `kernel` 分区，保留 Magisk ramdisk，重启 | 能开机 + `su` 仍在 + 内核版本串变成自编串 → 证明编译、打包、dd 全通。不行就 `su dd` 写回 `nv_backup/kernel.img` |
| 第 2 步：换 SukiSU | 用 `su` 先 `dd` 原厂 `ramdisk.img` 回 `ramdisk` 分区，**同时** `dd` 带 SukiSU 的内核镜像到 `kernel` 分区 → 重启 → 装配套的 SukiSU-Ultra 管理器 → 打开授权 | 管理器显示工作中、拿到 root |

- 顺序理由：ramdisk 一恢复原厂，Magisk 的 `su` 就没了，所以 SukiSU 内核必须**一次成功**。
- 第 2 步失败时的回退：系统还能开机就用 GhostLock 临时 root 再 `dd` 回原厂/Magisk 镜像；若直接 bootloop 就麻烦（fastboot 刷写被拒，只能指望 eRecovery 之类官方恢复手段——**这条没验证过**，是最大风险）。
- 回退镜像顺序：原厂 `kernel.img` + 原厂 `ramdisk.img` = 无 root 原厂；再要 Magisk 就写 `magisk_alpha_31100_ramdisk.img`。

### 阶段 5：收尾

- 装**配套版本**的 SukiSU-Ultra 管理器（内核编译写死管理器证书哈希，换签名/包名或版本错配会「管理器认不出 root」）。
- 验证按 camellia 的经验来：不只看 `adb shell su`，要看管理器状态、root 进程、内核日志；授权设「永久」而不是临时租约。
- 卸载 Magisk Alpha APP、清掉 `/data/adb/magisk` 遗留环境。

---

## 5. 工作量与风险估计

| 项 | 判断 |
| --- | --- |
| 总体难度 | 比 camellia（4.14，已跑通）**高一档**：4.14 → 4.4 多一层 API 反向移植 |
| 最大不确定性 | ① 4.4 上 SukiSU `builtin` 的编译报错量未知；② hi6250 4.4 源码与本机 EMUI 8.0.0.378/383 底包的匹配（WiFi 等驱动）；③ 新内核 bootloop 时 fastboot 刷不进、只能靠系统还能开机时补救 |
| 建议节奏 | 先做阶段 1（只编原厂内核、不碰手机）→ 再做阶段 2（集成 SukiSU，只编不刷）→ 阶段 4 第 1 步（原样内核）→ 最后才第 2 步（换 SukiSU） |
| 预期耗时 | 阶段 1 约 1 轮（下载源码 + 编译 + 打包）；阶段 2 视编译报错量，可能几轮；刷机阶段需用户明确写「刷机」授权 |

---

## 6. 参考

- 本仓库：`docs/guide/how-to-integrate.md`、`docs/20261106-2030-红米Note10-5G兼容性评估-Claude-Opus-6.md`、`docs/20261106-2314-云电脑资产固化与从零复跑手册-Claude-Opus-6.md`、`经验/05-SukiSU集成与用户态链路.md`
- KernelSU 非 GKI 集成文档：<https://kernelsu.org/zh_CN/guide/how-to-integrate-for-non-gki.html>
- hi6250 EMUI 8 内核源码：<https://github.com/hisi-oss/android_kernel_huawei_hi6250-8>
- Siberia kernel（EMUI 8 hi6250）：<http://www.shturl.cc/4b10fc9f0bac8b15bb5c8c2cc1aa3323>（XDA 帖）
- hi6250 4.4 + KernelSU 参考仓库：<https://github.com/Coconutat/android_kernel_huawei_hi6250-8_Exp>
- 华为机型 KernelSU 内核汇总（无 RNE/hi6250）：<https://github.com/xixiaobei-bei/KernelSU_on_Huawei>
