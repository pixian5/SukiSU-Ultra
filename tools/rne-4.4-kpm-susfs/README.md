# 麦芒 6（RNE-AL00 / hi6250 / Linux 4.4.23）SukiSU-Ultra + KPM + SUSFS 复现构建包

本目录是 2027-01-02 在云主机上完成的内核构建可复现包。目标设备为 HUAWEI 麦芒 6 RNE-AL00（Android 8.0 / EMUI 8 / hi6250 / Linux 4.4.23），**本包只负责生成镜像，不包含任何手机会写操作**。

## 目录

| 路径 | 说明 |
| --- | --- |
| `patches/hi6250-4.4.23-sukisu-kpm-susfs.patch` | 相对原始 hi6250 4.4 源码树的完整补丁：内置 SukiSU、KPM、SUSFS v2.4.0 4.4 适配、QTAGUID/Bastet、所有 4.4 兼容修改 |
| `patches/kp-sukisu-4.4-compat.patch` | KernelPatch fork（`SukiSU-Nova/SukiSU_KernelPatch_patch` commit `1c5b608`）上的 4.4 兼容补丁：旧 GCC 编译、`do_ni_syscall` 回退、4.4 只保留 KPM 超级调用通道 |
| `config/final.config` | 最终内核 `.config`（已确认全部 KCONFIG 符号） |
| `config/device_kernel.config` | 原厂配置基线 |
| `scripts/build_kernel.sh` | 构建：源码补丁与完整性门禁 → 编译内核 → 编译 kpimg/kptools → 注入 KP → 打包 kernel.img |
| `scripts/check_patch_tree.sh` | 独立补丁完整性门禁；核对补丁 SHA-256、关键函数/变量与 `.rej/.orig` |
| `scripts/verify.sh` | 最终镜像静态自检：大小、gzip 解压、kptools `patched=true`、4.4 legacy 字符串 |
| `scripts/pack_kernel_rne.py` | 复用原厂 `ANDROID!` 头/AVB0 块的 kernel 分区镜像打包脚本 |
| `scripts/flash_kernel_rne.sh` | 麦芒 6 kernel 分区安全写入脚本：预检、确认 `adb_root` 未启用、备份当前 kernel、push 后手机端哈希校验、dd 写入、回读校验；不自动重启 |
| `scripts/fastboot_recover_rne.py` | 麦芒 6 裸 fastboot 恢复工具（pyusb 原始协议 `download:<size>` + `flash:kernel`，绕过受限 LK 对 `partition-size` 的拒绝）：只允许写 `kernel`、强制 24 MiB 与 SHA-256 校验、默认不自动重启；支持 `targets`、`probe`、`recover --target fixedsrc|emergency|stock`、`flash --image ... --sha256 ...`；真机实测返回 `OKAY471859200\x00`（十进制）、`DATA01800000\x00`、`OKAY\x00` |
| `scripts/hardware_check_rne.sh` | 麦芒 6 只读硬件/基础功能巡检：读取机型/启动状态、相机设备枚举与相机包、蓝牙服务与开关状态、AudioService 音量流、Wi-Fi 连接/路由/VALIDATED、qtaguid 非零流量计数、SIM 状态与电池；不修改设置、不推文件、不启动界面；实际拍照/蓝牙配对/扬声器出声/SIM 通话等人工项以 WARN 标明；报告落盘 `$OUT_DIR/hardware_<TS>.txt` |
| `scripts/preflight_rne.sh` | 刷前只读预检（本地材料哈希/大小 + 真机机型/root/qtaguid/`adb_root`/分区/动态管理器检查）并用 `adb exec-out` 流式备份当前 kernel 到 `$OUT_DIR/kernel_preflight_<TS>.img`；只有分区解析严格等于 `/dev/block/mmcblk0p30` 且扇区数为 49152 才备份；qtaguid 属性为 1、ctrl 节点存在且备份 SHA-256 等于正式修复版 `7d8ac540...` 或应急版 `a596708f...` 才可能输出 `PREFLIGHT_OK` |
| `scripts/postflash_check_rne.sh` | 默认只读验收（当前正式版默认 banner `Sat Jan 2 22:34:40 CST 2027`、root 上下文、qtaguid、KPM/SUSFS 状态、ANR 计数；非 SUSFS 基线对 SUSFS 检查只告警不失败），只查询设备并在本地生成报告；`--with-hello` 为写手机模式，会推送、加载、卸载 `hello.kpm` 并验证卸载结果；报告落盘到 `$OUT_DIR/postflash_<TS>.txt` |
| `tests/test_rne_scripts.sh` + `tests/mock_adb.sh` | 不接触真机的 mock adb 回归测试（23 项：预检/刷写/回读不一致/刷后验收/`adb_root` 拦截/分区路径与 qtaguid 硬门禁/hello 加载卸载失败/非 SUSFS 基线只告警/`verify.sh` macOS 兼容/配置与补丁完整性门禁等） |
| `tests/test_fastboot_recover.py` | 裸 fastboot 恢复脚本离线单元测试（10 项：镜像大小/SHA 校验、响应解析含真机十进制 `OKAY471859200\x00`、首包重试、错误分区/短镜像/拒绝 flash 防护、CLI dry-run） |
| `tools/` | `bc` 占位（HZ=100 预生成 timeconst）、signkernel 占位证书与脚本 |
| `kpm/dev-hello/` | 最小 KPM 测试模块源码与已编译 `hello.kpm`（16 KB，SHA-256 `040e1e22...`） |
| `rollback/` | 已知可启动 qtaguid 镜像、原厂 stock、本轮新镜像、Image-kp、SukiSU 管理器 APK，以及刷入/验收/回滚说明 `rollback/README.md`（大文件不提交 git 仓库，仅在本地产物包内） |

## 一键构建

前提：存在以下本机文件（未放本包里的 160 MB 原始源码与 29 MB 工具链）：

- `/home/user/rne/hi6250-src.tar.gz`（原始 hi6250 源码，原始目录名 `android_kernel_huawei_hi6250-8-lineage-20/`）
- `/home/user/rne/toolchain.tar.gz`（GCC 4.9 `aarch64-linux-android-`）
- `/home/user/rne/pack/kernel_stock.img`（原厂 kernel 分区镜像，SHA-256 `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056`，本包 `rollback/kernel_stock.img` 已有副本）

```bash
DOWNLOADS=/home/user/rne/repro-downloads
mkdir -p "$DOWNLOADS"
# 若当前目录没有上述大文件，可手动设置 SRC_TAR / TC_TAR / STOCK_IMG 路径
WORK=/home/user/rne/repro-work SRC_TAR=/home/user/rne/hi6250-src.tar.gz \
  TC_TAR=/home/user/rne/toolchain.tar.gz STOCK_IMG=/home/user/rne/pack/kernel_stock.img \
  bash scripts/build_kernel.sh
```

输出位于 `$WORK/out/`：`arch/arm64/boot/Image`、`Image-kp`、`kernel_sukisu_4.4.23-kpm-susfs.img`、`kptools-info.txt`、`pack-info.txt`。完成后运行：

```bash
bash scripts/verify.sh "$WORK/out/kernel_sukisu_4.4.23-kpm-susfs.img"
```

## 关键构建事实

- 当前真机验证可启动基线：正式修复版 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（25,165,824 B，SHA-256 `7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6`，已连续两次重启通过；应急版 `a596708f...` 保留作备用）；旧 `kernel_sukisu_4.4.23-qtaguid.img`（`5abcdad0...`）在小 `/data/app` 内联目录上存在已修复的死锁，不再作为首选回退。
- 本轮最终镜像：`kernel_sukisu_4.4.23-kpm-susfs.img`，25,165,824 B，SHA-256 `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2`；裸 `Image-kp` SHA-256 `135ea71b1115e5478aa3ded0302bf7ac6edbf33dbaaacf7e84a12a2c102f6d4f`。
- 未注入 KP 的裸 Image：`e9c681b82052670924d91bf2e0bc12ea2a47093327641eb4eaadd571ac72803e`。
- 最终配置确认：`CONFIG_KSU=y`、`CONFIG_KPM=y`、`CONFIG_KSU_SUSFS=y` 及 SUSFS 全部 11 项（SUS_PATH/SUS_MOUNT/SUS_KSTAT/SPOOF_UNAME/ENABLE_LOG/HIDE_KSU_SUSFS_SYMBOLS/SPOOF_CMDLINE_OR_BOOTCONFIG/OPEN_REDIRECT/PRIORITY_UID_FILTER/SUS_MAP），`CONFIG_NETFILTER_XT_MATCH_QTAGUID=y`、`CONFIG_HUAWEI_BASTET=y`；`CONFIG_KSU_DEBUG=n`、`CONFIG_KSU_FEATURE_ADBROOT=n`。

## 4.4 兼容与安全边界（重要）

- KernelPatch 在 4.4 上没有 `__arm64_sys_truncate` 完整 wrapper，KPM 超级调用回退挂到全局 `do_ni_syscall(struct pt_regs*)`；`sukisu_kpm_bridge()` 构造 EL1h `pt_regs`、双方魔数与 ABI 版本一致（MAGIC `0x53554b504d000002`、MAGIC2 `0x4b504d4252494447`、MAGIC3 `0x53554b494e544552`、ABI_VERSION 2）。
- 4.4 上 `before_rest_init()` 安装完 KPM 超级调用后直接跳过 KP 的可选初始化（`hotpatch_init/bypass_kcfi/syscall_dispatch_init/resolve_struct/task_observer/selinux_sepolicy_boot_init/resolve_pt_regs`），避免 `copy_process.isra.62.part.63` 等拆分符号 hook 带来的启动风险；SukiSU 自身的 root、授权、SUSFS 不依赖这些 KP 可选功能。
- 4.4 华为 sdcardfs 无 `SDCARDFS_I()`/`sdcardfs_lower_inode()`，`fs/susfs.c` 跳过 sdcardfs lower inode 的 SUS_PATH 专用标记（保留 else 分支），不影响其他 SUS_PATH 路径。
- 以上仅为静态检查与镜像结构验证；**KPM/SUSFS 的真机启动与功能需要在手机刷入后验证**。未授权不刷机。

## 可复现性固定参数与验证记录（2027-01-02）

- KernelPatch 固定到 commit `1c5b608916357ac86a94cc736e235db1fac4a29d`，脚本对 `git clone` 做 3 次重试并应用 `patches/kp-sukisu-4.4-compat.patch`。
- `kpimg` 的 `setup.c` 使用 `__TIME__`/`__DATE__`，脚本固定编译宏为 `-D__TIME__='"15:18:47"' -D__DATE__='"Jan  2 2027"'`，重建出的 `kpimg` SHA-256 为 `25092021b65ab35f11372a470cc569984a2b9480eb428fe3e3be3fa54ab904e6`，与发布镜像内注入的 kpimg 一致（`compile_time=15:18:47 Jan 2 2027`）。
- 内核 banner 由 `scripts/mkcompile_h` 生成，脚本固定 `KBUILD_BUILD_VERSION=1`、`KBUILD_BUILD_USER=user`、`KBUILD_BUILD_HOST=vefaas-xagd2x3c-kcus50ir5x-dcs5f1020mbuvriokapg-sandbox`、`KBUILD_BUILD_TIMESTAMP='Sat Jan 2 13:47:57 +08 2027'`，对应裸 `Image` SHA-256 `e9c681b82052670924d91bf2e0bc12ea2a47093327641eb4eaadd571ac72803e`。
- 2027-01-02 验证结果：对原始已编译 `out/`（裸 Image 哈希 `e9c681...`）执行步骤 5–7，得到 `Image-kp` SHA-256 `135ea71b1115e5478aa3ded0302bf7ac6edbf33dbaaacf7e84a12a2c102f6d4f`、kernel 分区镜像 SHA-256 `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2`，与发布产物逐字节一致；`scripts/verify.sh` 通过（`patched=true`、镜像 25,165,824 B、gzip raw 37,138,000 B）。
- 说明：`build_kernel.sh` 默认从干净 `$WORK` 全量编译；云主机当前执行窗口会在数分钟内回收长进程，本次从零 `make Image` 在 `kernel/`、`mm/` 阶段被中断（已产出 171 个 `.o`，未得到完整 `BUILD_OK`）。脚本已加入 `RESUME=1` 保留 `$OUT` 断点续编；全量干净编译需要在无进程回收限制的机器上跑完，或反复以 `RESUME=1` 续编。补丁 dry-run 全部通过、配置自检全部命中。

## KPM 刷机后验收材料

`kpm/dev-hello/hello.kpm` 是使用本项目 KernelPatch 示例编译的最小 KPM 测试模块（`KPM_NAME("kpm-hello-demo")`，16 KB，aarch64 relocatable ELF）。刷入并确认手机开机、管理器显示「工作中」后，在管理器 KPM 页面或通过对应加载入口加载 `hello.kpm`；预期 dmesg 出现 `kpm hello init`，模块列表可见 `kpm-hello-demo`。若加载失败，记录管理器报错和 `dmesg | grep -i -E 'kpm|kernelpatch|sukisu'`。


## 刷入、验收与回滚

手机无法开机但能进入 fastboot（音量下 + 电源）时，使用项目根目录虚拟环境运行裸 fastboot 恢复工具（默认不在 Mac 本机装包，不依赖 AOSP fastboot）：

```bash
cd /Users/x/code/SukiSU-Ultra
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py probe
# 确认输出 PROBE_OK max_download_size=471859200 后，按白名单目标恢复 kernel 并重启
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py recover --target fixedsrc --reboot
# 或刷应急版：--target emergency；刷原厂：--target stock；不加 --reboot 时写完不自动重启
```

`preflight_rne.sh` 将 kernel 解析路径必须严格等于 `/dev/block/mmcblk0p30`、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 存在，以及备份哈希等于正式修复版 `7d8ac540...` 或应急版 `a596708f...` 作为硬门禁；任何一项不满足均输出 `PREFLIGHT_FAIL` 并退出，不应继续刷写。`postflash_check_rne.sh` 不带参数是默认只读模式；`--with-hello` 会对手机执行 push/load/unload，不属于只读操作。

完整步骤、校验值、刷后诊断命令与三个回滚场景见 [rollback/README.md](rollback/README.md)。核心边界：

- 当前手机已知可启动基线为 `rollback/kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（已真机两次重启验证）；`rollback/kernel_sukisu_4.4.23-kpm-susfs.img` **已证实真机启动失败，未定位根因前勿刷**。
- 所有写入手机的操作必须由用户明确授权；`scripts/flash_kernel_rne.sh` 只负责在已开机系统上通过 root 通道写入 kernel 分区，写完不自动重启。
- 若新内核无法启动且 adb 不可用：标准 `fastboot flash` 会被受限 LK 卡住，但按上文用 `scripts/fastboot_recover_rne.py` 走裸 fastboot 协议可恢复 `kernel`（已真机验证 `probe` 与 `recover --target fixedsrc --reboot`）；若连 fastboot 也进不去，再走既有恢复工具包/线下救砖流程恢复原厂 `kernel_stock.img`。

## 2027-01-02 23:05 kpm-susfs 配置审计修正

- 对照手机当前运行的正式修复版 `/proc/config.gz`，发现旧 `config/final.config` 开启了 `CONFIG_MODULE_SIG=y/FORCE/ALL`、`CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"` 与 `CONFIG_SYSTEM_DATA_VERIFICATION=y`，且 `tools/signkernel/signing_key.x509` 是 `CN=rne-local-build` 的 PEM 占位证书；这会导致 stock vendor 模块被拒。现已将 `final.config` 对齐为 `# CONFIG_MODULE_SIG is not set`、`# CONFIG_SYSTEM_DATA_VERIFICATION is not set`，并在 `scripts/build_kernel.sh` 配置自检加入硬门禁，回归测试增至 22 项（`PASS=22 FAIL=0`）。
- 该差异是已证实的构建配置漂移，但尚不能证明是 kpm-susfs 启动失败的唯一根因；未重新编译/刷入旧 `kernel_sukisu_4.4.23-kpm-susfs.img`（`aefdb584...`），它继续禁刷。重编时必须用修正后的 `config/final.config` 从干净输出目录构建并核对配置自检。


## 2027-01-02 23:58 kpm-susfs 配置修正版重编结果（未刷入）

- 在华为云 DevStation 8 核 aarch64 openEuler 容器中用修正后的 `config/final.config` 重编成功：裸 `Image` 39,529,792 B，SHA-256 `a975b6ea1eb3dfc6abca03c30ee6ef70a98c0feee542eca225c4846abc366e4f`；`Image-kp` 39,759,440 B，SHA-256 `7054f7fb3dc4aa2a67fc0526377541f44df902e7be905f7d0a8e7112743ec480`；最终 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` 25,165,824 B，SHA-256 `bbd3bcec9b7faec57d4705753077db429b307c209fa3622b8547713f6cdbb498`；banner `Linux version 4.4.23 ... #2 SMP PREEMPT Sat Jan 2 23:38:26 CST 2027`；`kptools -l` 为 `patched=true`、`kpimg version=0xe00`。
- **候选构建条件与仓库默认脚本不同**：该候选是在 DevStation 的 aarch64 openEuler 容器中，使用系统 GCC 12.3.1 手动执行 `make` 构建（banner `#2 ... Sat Jan 2 23:38:26 CST 2027`，host `dedeac14b90c49968c603f0e4965889a`）。当时完整 shell argv/所有环境覆盖未留存，故这里只记录可确认的手动 `make` 操作，不补造未记录参数。`build_kernel.sh` 默认解压 GCC 4.9 工具链，并固定默认 KBUILD 版本/用户/主机/时间；默认构建条件并非候选实际条件，不能据此声称可复现候选 SHA-256。要复现该哈希，必须先记录并重建实际工具链、源码/输出状态、配置、环境变量与命令。
- 产物已取回 `/Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` 并核对 SHA-256；**尚未刷入手机、尚未真机验证**，不能视为可启动版本，也不要覆盖或混淆旧失败镜像 `kernel_sukisu_4.4.23-kpm-susfs.img`（`aefdb584...`）。
- 复现注意事项：补丁 hunk 已修正为 265 行。每次 `build_kernel.sh` 构建都会调用 `check_patch_tree.sh`，即使存在 `.repro_ready` 也会校验 `ksu_sig_fallback_init/exit`、`candidate_path` 与 `.rej/.orig`。源码缓存内的 `.repro_patch_sha256` 必须与当前补丁 SHA-256 一致；旧缓存缺少指纹或指纹不一致时明确失败，需手动删除 `WORK/src` 后重跑，不会静默复用或自动覆盖。DevStation 原生 kptools 须先 `make clean`、安装 `zlib-devel` 后用 `CC=gcc -j8` 重编；取回二进制需走 `gzip+base64` 文本分片，不能直接用按 UTF-8 返回的 `/api/files/content`。

## 2027-01-03 00:17 补丁 hunk 行数修复与构建门禁

- 复核发现 `patches/hi6250-4.4.23-sukisu-kpm-susfs.patch` 中 `dynamic_sig_fallback.c` 的新文件 hunk 头写为 `@@ -0,0 +1,256 @@`，实际新增行 265 行；GNU `patch` 只应用前 256 行，截掉末尾的 `ksu_sig_fallback_init/exit` 定义，导致干净源码树构建链接失败。已将 hunk 头修正为 `@@ -0,0 +1,265 @@`；在干净源码树复测 `PATCH_RC=0`、无 `.rej/.orig`、文件 265 行且含 257/262 行两个函数。
- `scripts/build_kernel.sh` 每次运行均调用 `scripts/check_patch_tree.sh`，扫描失败会报 `PATCH GUARD FAILED` 并退出；源码缓存记录当前补丁 SHA-256，缺少指纹或补丁变化时要求删除 `$WORK/src` 后重跑。回归测试增至 32 项，覆盖关键内容缺失、`.rej/.orig`、假 `find` 失败、合法缓存、`.repro_ready` 不绕过及指纹不一致。
- 上一轮候选镜像的构建不可与仓库默认构建混为一谈：候选由 DevStation aarch64 openEuler 容器的系统 GCC 12.3.1 手动 `make` 生成，banner `#2 ... Sat Jan 2 23:38:26 CST 2027`、host `dedeac14b90c49968c603f0e4965889a`；仓库默认脚本使用 GCC 4.9 工具链与不同固定 KBUILD 值，默认命令不能直接声称复现候选 hash。该次完整 argv/环境覆盖未归档，未知信息不作推断。
- 上一轮候选镜像 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`（`bbd3bcec...`）未改变、仍未刷入；`verify.sh` 静态校验通过（`VERIFY_OK`）。

> 仓库内 `SHA256SUMS` 仅覆盖随仓库提交的文件；`rollback/` 下的 `*.img`、`Image-kp`、`*.apk` 因体积不入 git，其 SHA-256 见 `rollback/README.md` 与本文件“最终镜像关键校验值”表（云主机原始包内 `SHA256SUMS` 覆盖全部 25 个文件）。
