# 麦芒 6（RNE-AL00）KPM/SUSFS 4.4 内核加固、可复现构建包与 Android 8 虚拟机测试

- 时间：2027-01-02 16:30（CST）
- 设备目标：HUAWEI 麦芒 6 `RNE-AL00`（hi6250 / Linux 4.4.23 / Android 8.0 / EMUI 8）
- 本轮边界：**没有刷机、没有写手机**。只做构建、加固、静态校验、可复现打包、回滚材料和 Instabox 上的 Android 8.1 虚拟机测试。
- 版本：本轮修改了 KernelPatch 4.4 兼容补丁（源码），按每轮改源码 +0.0.1 规则将 `tools/camellian-susfs/VERSION` 从 `0.0.8` 升到 `0.0.9`；管理器 APK 仍为 `camellian-susfs-v0.0.7`（41261）。

## 一、KernelPatch 4.4 初始化加固

- 审计 `patch/patch.c` 调用的 KP 初始化路径后确认：4.4 内核被 kptools 把 `copy_process` 解析成拆分变体 `copy_process.isra.62.part.63`，`task_observer` 等 KP 可选初始化在 4.4 上存在启动风险；而 KPM 超级调用回退到 `do_ni_syscall(struct pt_regs*)` 本身与 SukiSU `sukisu_kpm_bridge` 的魔数、ABI 2 和 EL1h `pt_regs` 构造一致，`before_supercall` 会拒绝正常 EL0 invalid syscall，不会误拦用户态。
- 修改 KernelPatch `kernel/patch/patch.c`：在 `sukisu_kpm_supercall_install()` 之后增加 `kver < VERSION(4, 5, 0)` 判断，4.4 上安装完 KPM 超级调用后记录 `legacy 4.4 kernel: KPM supercall ready` 并直接返回，跳过 `hotpatch_init/bypass_kcfi/syscall_dispatch_init/resolve_struct/task_observer/kstorage_init/selinux_sepolicy_boot_init/resolve_pt_regs/android_sepolicy_flags_fix` 等 KP 可选初始化。
- 重新编译 kpimg（新 SHA-256 `25092021b65ab35f11372a470cc569984a2b9480eb428fe3e3be3fa54ab904e6`，compile_time `15:18:47 Jan 2 2027`），重新注入并打包最终 kernel 镜像。

## 二、可复现构建包

位置：云主机 `/home/user/rne/artifacts/repro/`；仓库镜像入口：`tools/rne-4.4-kpm-susfs/`（不包含大镜像与 APK，二进制品按仓库规则不入 git）。

- 源码完整补丁 `patches/hi6250-4.4.23-sukisu-kpm-susfs.patch`（1,212,942 B，SHA-256 `a456ace8c74d73ca52d62dceae91363ad4e9492dbafb836b2bade094a440508b`）：相对原始 4.4 源码树的 29 个修改文件 + 179 个新增文件；`patch -p1 --dry-run` 全部通过。
- KernelPatch 补丁 `patches/kp-sukisu-4.4-compat.patch`（6,509 B，SHA-256 `35c0043ab6e4cdb0709ce8d8905d24decdb1b71ecd7f9065a00eae7238336d07`）。
- 最终配置 `config/final.config`（SHA-256 `914bf1bf9ebc76ea26bac6c511a09776b49442ccccb167643b03532088946e63`）与原厂基线 `config/device_kernel.config`（`6731b06a...`）。
- `scripts/build_kernel.sh`：源码补丁 → GCC 4.9 工具链 → 编译 KernelPatch kpimg/kptools → 编译内核 Image → 配置自检 → 注入 KP → 打包 kernel 分区镜像；本轮给 GitHub 克隆增加了 3 次重试与固定完整 commit `1c5b608916357ac86a94cc736e235db1fac4a29d`。
- `scripts/verify.sh`：校验镜像 25,165,824 B、gzip 解压后 37,138,000 B、kptools `patched=true`、镜像内含 `legacy 4.4 kernel: KPM supercall ready` 与 `sukisu_kpm_supercall_install done`。
- `kpm/dev-hello/hello.kpm`：最小 KPM 测试模块（16,272 B，SHA-256 `040e1e229dfb440c6cb041d0bb7bfb7cad20d494f3472bfa68b6facf4be1298b`），旧 GCC 4.9 使用 `-std=gnu11 -fno-builtin -mgeneral-regs-only -ffixed-x18 -fno-pic -fno-pie -fvisibility=hidden` 与 `gcc -r -nostdlib` 链接生成。

**复现验证记录（2027-01-02 17:40 更新）**：

- 修正 `scripts/build_kernel.sh`：`signkernel` 占位路径改为相对源码树 `../../build/tools/signkernel` 解析；KernelPatch 克隆 3 次重试并固定 commit；`kpimg` 的 clean 目标补传 `TARGET_COMPILE`；新增 `RESUME=1` 断点续编开关。
- 固定可复现时间参数：kpimg 编译宏 `-D__TIME__='"15:18:47"' -D__DATE__='"Jan  2 2027"'`；内核 banner 固定 `KBUILD_BUILD_VERSION=1`、`KBUILD_BUILD_USER=user`、`KBUILD_BUILD_HOST=vefaas-xagd2x3c-kcus50ir5x-dcs5f1020mbuvriokapg-sandbox`、`KBUILD_BUILD_TIMESTAMP='Sat Jan 2 13:47:57 +08 2027'`。
- 实测按固定宏重建 `kpimg`，SHA-256 回到 `25092021b65ab35f11372a470cc569984a2b9480eb428fe3e3be3fa54ab904e6`；用原已编译裸 `Image`（SHA-256 `e9c681...`）执行步骤 5–7，重建得到 `Image-kp` SHA-256 `135ea71b...`、kernel 镜像 SHA-256 `aefdb584...`，与发布件逐字节一致，`scripts/verify.sh` 通过。
- 诚实说明：`build_kernel.sh` 从零全量 `make Image` 在云主机上跑到 `kernel/`、`mm/` 阶段时被当前执行窗口回收（已产出 171 个 `.o`，未得到完整 `BUILD_OK`）；干净全量编译仍需在无进程回收限制的机器跑完，或多次以 `RESUME=1` 续编。补丁 dry-run、配置自检全部通过，`SHA256SUMS` 已更新为全量 25 个文件并校验通过。

## 三、最终镜像关键校验值

| 文件 | 大小 | SHA-256 |
| --- | ---: | --- |
| `kernel_sukisu_4.4.23-kpm-susfs.img` | 25,165,824 B | `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2` |
| `Image-kp`（注入 KP 后裸内核） | 37,138,000 B | `135ea71b1115e5478aa3ded0302bf7ac6edbf33dbaaacf7e84a12a2c102f6d4f` |
| 未注入 KP 裸 Image | — | `e9c681b82052670924d91bf2e0bc12ea2a47093327641eb4eaadd571ac72803e` |
| 已知可启动 qtaguid 基线 | 25,165,824 B | `5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce` |
| 原厂 kernel | 25,165,824 B | `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056` |
| 管理器 APK v0.0.7 (41261) | 11,002,540 B | `4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d` |

## 四、刷入与回滚材料

- `scripts/flash_kernel_rne.sh`：安全写入脚本；预检机型/启动完成/root 通道/kernel 分区 49152 扇区 → 备份当前 kernel 到本地 → push 新镜像并核对手机端 SHA-256 → `dd bs=65536` 写入 + `sync` → 回读校验；**不自动重启**。
- `rollback/README.md`：文件校验表、风险说明、手动刷入命令、刷后验收与诊断命令、三个回滚场景（能开机时刷回 qtaguid/原厂；无法开机时的边界；重装 APK 与动态管理器白名单重登）。
- 关键限制：该机 `fastboot flash` 不可用、原厂 recovery adbd 禁用；若新内核无法启动且 adb 不可用，脚本无法远程回滚，只能用恢复工具包/线下救砖流程。**本轮按要求没有刷入手机，新镜像尚未真机验证。**

## 五、Instabox Android 8 虚拟机测试

测试环境：Instabox 沙箱（Debian 13，4 vCPU / 8 GiB，QEMU 10.0.13 纯 TCG，无 KVM）内安装 Android-x86 64-bit 8.1-r6；虚拟磁盘 3G qcow2，QEMU 参数 `-machine pc -accel tcg,thread=multi -cpu max -smp 4 -m 3072 -usb -device usb-tablet -vnc 127.0.0.1:1 -monitor unix:...`；adb 通过 `hostfwd tcp:127.0.0.1:5555-:5555` 连接。开机向导已关闭 SetupWizard，系统为 `userdebug` Android 8.1.0（SDK 27，x86_64）。

**实测结果（2027-01-02 17:40 更新）**：

- 首次冷启动约 6 分钟进入 SetupWizard；连接 `VirtWifi` 后 `adb connect 127.0.0.1:5555` 在线（`sys.boot_completed=1`），完成 `device_provisioned`/`user_setup_complete`、禁用 `com.google.android.setupwizard` 并设为默认 `Launcher3`。
- APK 安装：`adb push` 到 `/data/local/tmp/sukisu.apk`（SHA-256 `4a9f9575...`），先关闭包校验（`package_verifier_enable=0`、`verifier_verify_adb_installs=0`）后执行 `pm install -r` 返回 `Success`（`PM_RC=0`），`pm list packages -3` 可见 `com.sukisu.ultra.a8`。
- 启动验证：`am start -W -n com.sukisu.ultra.a8/com.sukisu.ultra.ui.MainActivityAliasDefaultStatic` 成功；Android-x86 内置 Superuser 弹窗（SukiSU A8 is requesting Superuser access）点 Allow 后，管理器主界面正常显示：标题 `SukiSU A8`、`No SukiSU driver detected on your kernel, wrong kernel? Unsupported`、Manager version `camellian-susfs-v0.0.7 (41261-6)`、Kernel version `4.19.195-android-x86_64-22805-g0676905e8791`、Device model `QEMU Android-x86 Standard PC (i440FX + PIIX, 1996)`、SELinux Permissive、Seccomp Disabled。`pidof com.sukisu.ultra.a8` 持续存活（pid 4273），logcat 无 `FATAL EXCEPTION`、无 `ANR in com.sukisu`。TCG 下首帧约 39 秒属于纯软件虚拟化慢，不是崩溃。
- 踩坑：包校验器未关闭时 `adb install` / `pm install` 会卡在 PackageManager 会话（`/data/app/vmdl*.tmp`）；关闭校验后立即成功。Instabox 沙箱约每小时会被平台重启一次并杀死 QEMU，虚拟机测试需在同一次启动内完成。

**测试边界**：虚拟机运行的是 Android-x86 8.1 的 x86_64 内核，不含 SukiSU/KernelPatch 驱动，因此只能验证管理器 APK 在 Android 8（API 27）上的启动/界面稳定性，不能验证 root 授权、KPM 加载、SUSFS 隐藏或 4.4 ARM64 内核启动；那些项必须在麦芒 6 真机刷入后用 `rollback/README.md` 的验收命令逐项确认。

## 六、遗留项

- 新镜像尚未刷入手机；需用户明确授权后按 `rollback/README.md` 先备份、推送校验、写入回读、再重启验收。
- KPM `hello.kpm` 加载、SUSFS 状态/隐藏效果、相机实际拍照、蓝牙配对、音频播放等真机功能尚未实测。
- 4.4 华为 sdcardfs 的 SUS_PATH lower_inode 专用标记仍未移植（`fs/susfs.c` 保留 else 分支，不影响其他 SUS_PATH 路径）。
