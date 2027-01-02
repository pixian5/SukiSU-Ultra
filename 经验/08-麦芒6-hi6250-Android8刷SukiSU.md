# 麦芒 6（hi6250 / 4.4.23 / Android 8）刷 SukiSU-Ultra 的避坑经验

## 补丁缓存门禁与构建可复现性（2027-01-03）

- `.repro_ready` 只能表示源码准备流程完成，不能代替每轮补丁完整性验证。缓存要保存当前补丁 SHA-256；无指纹或指纹不一致时停止并要求清理源码缓存，避免静默复用旧树。
- `find` 命令的遍历错误必须单独检查退出码，不能通过 `find | grep -q` 把失败当作“没有匹配项”。测试时把假 `find` 放在 `PATH` 前部，可覆盖这个失败分支。
- 候选镜像和仓库默认构建条件必须分开陈述。该候选由 DevStation aarch64 openEuler 容器的系统 GCC 12.3.1 手动 `make` 构建；仓库脚本默认 GCC 4.9 且 KBUILD 固定值不同，默认脚本不能直接证明复现候选哈希。未知的原始命令参数应明确标记未记录，不要补造。

## 设备与路线

- 机型 HUAWEI 麦芒 6 `RNE-AL00`：hi6250（Kirin 659）、EMUI 8.0 / Android 8.0（SDK 26）、内核 `4.4.23`。
- 没有现成包，只能自编 4.4 内核走 `builtin` 手动挂钩（参考上一轮可行性文档）。刷的是 `kernel` 分区（`mmcblk0p30`，24 MiB），`ramdisk`（`mmcblk0p31`）用原厂、`recovery_ramdisk`（`p32`）不动。
- 这台机器 `fastboot flash` 返回 `Command not allowed`，且原厂 recovery 内 adbd 是 disabled、USB 只枚举 `0x107E` 无 adb —— **没有刷写/救砖通道**，每一步都要先备份。

## 最大坑：旧 `/data` 会让新内核卡开机

- 现象：换内核后 `adb` 在线，但 `system_server` 停在 D 状态、events 停在 `boot_progress_pms_scan_end`、`packages.xml`/`packages.list` 写完后不再推进（`/data/system/users/0` mtime 不变），屏幕停在「Your device is booting now...」。
- 「清除 cache」无效；**恢复出厂设置（清 `/data`）后立刻正常开机**。
- 结论：从 Magisk 时代带过来的 `/data` 不能给 SukiSU 内核复用，换内核时若一直卡在 pms scan 阶段，直接恢复出厂比在 recovery 里折腾快。

## 管理器在 Android 8（API 26）的兼容性

| 管理器版本 | 结果 | 原因 |
| --- | --- | --- |
| v4.3.0-r2 (41150，官方最新) | 启动即崩 | `res/animator/anim_splash_main.xml` 在 `objectAnimator` 内嵌 `<pathInterpolator>`，API 26 的 `AnimatorInflater` 报 `Unknown animator name: pathInterpolator` → `Resources$NotFoundException: drawable/ic_launcher_splash` |
| SukiSU-Nova v3.0.0 (35000，包名 `com.sukisu.nova`) | 启动即崩 | `NoSuchMethodError: setNavigationBarContrastEnforced(Z)V in Landroid/view/Window`（高版本 AndroidX/Compose 在 API < 29 调高版本方法） |
| **SukiSU v4.2.1 (40994，`lhy660/hlk-al00-research` release 1.5)** | **可用** | 证书 SHA-256 `947ae944…99eef` 与内核 `KSU_EXPECTED_HASH` 一致，包名 `com.sukisu.ultra`；首页/状态/安装页/超级用户列表正常，root 生效 |

其余注意：

- 内核只认**官方证书**签名（`KSU_EXPECTED_SIZE=0x35c` / `KSU_EXPECTED_HASH` 写死在 Kbuild；`dynamic_sig_fallback` 也只是「官方证书 + 任意包名」）。**不要试图重签自编管理器**，仓库里也没有官方 keystore。
- 首页红条「需要更新管理器」不是故障：内核版本 13000 按 41150（4.3.0-r2）要求管理器 versionCode，40994 低于它就会一直红着；可用的 4.3.0-r2 与 Nova 在 API 26 都崩，只能忽略这条。
- v4.2.1 在 API 26 的坑：
  - 点超级用户列表里的 App 进详情页 → 闪退：`NoSuchMethodError: PackageInfo.getLongVersionCode()J`（API 28 才有）。
  - App 申请 root 时管理器被拉起后停空白页：logcat 有 `KsuService: NoSuchMethodException: getAliveUsers []`。
  - 因此「给普通 App 授权」还没走通；日志页、安装页、超级用户列表可用。

## `allow_shell` / `adb root` 别抱期望

- `kernel/core/init.c`：`CONFIG_KSU_DEBUG` 决定 `allow_shell` 默认值（没开则 false），权限 0 的 `module_param`，**运行期改不了**。
- 管理器「安装 → 高级选项 → 总是给 shell 授予 Root 权限」只是 `InstallScreen.kt` 的本地状态，用于之后修补镜像时写 `allow_shell=1`，对已运行内核无效。
- 没开 `CONFIG_KSU_DEBUG` 时 `adb shell su` = `su: not found`；`adb root` 因为 `ro.debuggable=0` 直接拒绝（SukiSU 的 `adb_root` 特性要 `LD_PRELOAD=/data/adb/ksu/lib/libadbroot.so`，实测 `setprop service.adb.root 1` 后 adbd 仍是 uid 2000）。
- 也就是说：**没有 shell root 之前，能拿到 root 的只有管理器自己**（它的 root 服务以 uid 0 跑 `ksud`）。

## 产物与判据

- 在跑内核 `/Users/x/Doubao/chats/2026-12-31/new-chat-1/work/kernel_sukisu_4.4.23.img`（sha256 `5a1bac55…29ade5`，25,165,824 字节），`backup/rne-al00/` 有副本 + `SHA256SUMS.txt`。
- 可用管理器 APK 同样存 `backup/rne-al00/SukiSU_v4.2.1_40994-release.apk`（sha256 `c7f69280…5f40ed`）。
- 成功判据：重启后 `getprop sys.boot_completed=1`；管理器首页「工作中 / 版本 13000-6 / 钩子类型 Manual Hook」；logcat 有 `KernelSU: ksud::cli: command: Debug { command: Su ... }`、`Module { command: List }`。**不要用 `adb shell su` 判断成败**（见上）。

## 2027-01-01 晚更新：新内核验收与动态管理器白名单

- 华为云编译的新 `4.4.23` SukiSU-Ultra `builtin` 内核（`#1 SMP PREEMPT Fri Jan 1 16:39:10 CST 2027`）刷入 `mmcblk0p30` 后可正常开机；普通 adb shell 为 uid 2000 且 `LD_PRELOAD` 为空，`su -c id` 返回 uid 0 / `u:r:ksu:s0`（旧内核没有 shell root，此条以新内核为准）。
- 新内核上管理器首次打开显示「内核上未检测到 SukiSU 驱动程序 / 不支持」，logcat 里 `ksud feature check/get` 报 `ksuctl failed: Operation not permitted (os error 1)`。内核日志为每次开机扫描管理器时反复出现 `open /data/app/com.sukisu.ultra-.../base.apk error.` + `Manager APK signature verification failed`；但 `ksud debug get-sign` 得到的 size=860、hash=`947ae944...99eef` 与 `kernel/Kbuild` 的 `KSU_EXPECTED_SIZE/HASH` 完全一致，**不要误判成证书或签名不匹配**，实际是内核 `ksu_filp_open_nonotify()`（提交 `609b7f7d` 引入）在 4.4 上打不开 APK。
- 绕过办法：用动态管理器白名单登记官方证书，写入 `/data/adb/ksu/.dynamic_managers`（无需改源码、无需重签 APK）：

```sh
su -c '/data/adb/ksud manager add com.sukisu.ultra 860 947ae944f3de4ed4c21a7e4f7953ecf351bfa2b36239da37a34111ad29993eef'
su -c '/data/adb/ksud manager set-enabled true'
su -c '/data/adb/ksud manager list'
```

  执行后强停重启管理器，首页恢复「工作中 / 版本 13000-6 / 1 超级用户 / 0 模块」，整机重启后仍「工作中」，且 `ksud feature check/get` 不再 EPERM。若清了 `/data` 或管理器包变化，需要重新登记。
- `Kpm Version` 报 `Not a typewriter (os error 25)` 是 `CONFIG_KPM=n` 的预期结果，不是故障；`adb_root` 仍保持关闭（`.feature_config` 中为 0），别为了 adb root 再开它。
- 每次重启后开机阶段会弹一次「system 进程无响应」，点「等待」即可恢复。**根因已定位（2027-01-01 21:20）：自编内核缺 `CONFIG_NETFILTER_XT_MATCH_QTAGUID` 和 `CONFIG_HW_QTAGUID_PID`，不是系统慢或 SukiSU 驱动问题。** 原厂内核配置有这两项，Magisk 用原厂内核所以无此弹窗；当前源树 `net/netfilter/Kconfig`/`Makefile` 没写 QTAGUID 入口，`make olddefconfig` 直接丢掉。开机日志 `Set property "net.qtaguid_enabled" to "0"`、`NetworkStats/NetworkPolicy: bandwidth controls disabled`，`/proc/net/xt_qtaguid` 不存在；Android 8 的 `NetworkPolicyManagerService.initService()` 在 `!isBandwidthControlEnabled()` 时提前 return 不执行 `countDown()`，`systemReady()` 等满 30 秒触发 ANR。副作用是流量统计/网络策略失效。重编时需补 Kconfig/Makefile 入口、以原厂 `device_kernel.config` 为基线；原厂配置还有相机 `CONFIG_HISI_CAMERA_SY7804`、充电 `CONFIG_RT9471_CHARGER`、`CONFIG_CONNECTIVITY_HI110X_HI6250` 等 49 项被丢，也要一并恢复。
- 超级用户列表页可用（显示「已授权 1 / 5 个应用」，Shell 为 ROOT，其余 UMOUNT）；v4.2.1 实测：点 Shell 详情页立即崩溃 `NoSuchMethodError: getLongVersionCode()J`（API 28 方法在 API 26 不存在）；自建 `com.test.rootreq` 执行 `/system/bin/su -c id` 报 `error=2 No such file or directory`，`run-as` 下也看不到 `/system/bin/su`（`sucompat` 只对已授权 uid/manager/shell 重定向），应用在管理器中显示 `UMOUNT` 但没有授权弹窗，点详情页同样崩溃 → 普通第三方 App 授权目前不可用。`KsuService: getAliveUsers reflection failed` 已被 catch 回退，不是阻塞点。

## 2027-01-02 更新：Android 8 管理器收尾与普通 App 授权

- 本地 Gradle 构建管理器 APK 前必须在 `manager/app/src/main/jniLibs/arm64-v8a/libksud.so` 放一份 uapi 6 的 ksud 二进制（该文件被 `.gitignore` 忽略，官方 CI 会从 userspace 构建后拷入；本次直接从设备 `/data/adb/ksud` 导出 ksud 4.3.0-r2）。缺它时管理器还能显示「工作中」，但 `App Profile` 页切换超级用户会弹「更新 App Profile 失败！」且 logcat 没有 ksud 日志；`ksud::cli: command: Profile { GetSepolicy }` 也会报 ENOENT。
- 本分支没有自动 root 授权弹窗：未授权 UID 执行 `/system/bin/su` 由 `sucompat` 直接放行到原始 syscall，因系统本来无该文件而返回 `ENOENT`。正确流程是在管理器「超级用户」列表点开目标 App 的「超级用户」（或临时 Root）开关手动授权，授权后 `su -c id` 立即得到 `uid=0(root) context=u:r:ksu:s0`。
- 授权持久化文件 `/data/adb/ksu/.allowlist` 属主必须是 `root:root`（`u:object_r:adb_data_file:s0`，644）。手动 `adb push` / `cp` 方式覆盖后属主变成 `shell:shell`，内核 `save_allow_list create file failed: -126`（ENOKEY）写回失败；`chown root:root` 后管理器切换开关会在数秒内由内核成功写回（文件含 `com.android.shell` 与目标 App 两条 784 字节记录）；重启日志出现 `load_allow_uid, name: ..., allow: 1` 且 App 继续拿到 root。


## 2027-01-02 16:30 更新：4.4 KernelPatch 加固、KPM/SUSFS 复现包与 Android 8 虚拟机测试

- **4.4 上不要保留 KP 可选初始化**：KernelPatch 的 `before_rest_init()` 在 4.4 上安装完 KPM 超级调用后应直接返回（`kver < VERSION(4, 5, 0)`），跳过 `hotpatch_init/bypass_kcfi/syscall_dispatch_init/resolve_struct/task_observer/kstorage_init/selinux_sepolicy_boot_init/resolve_pt_regs/android_sepolicy_flags_fix`；因为 kptools 会把 4.4 的 `copy_process` 解析为拆分符号 `copy_process.isra.62.part.63`，继续 hook 可选初始化会给启动带来风险。KPM 超级调用回退到 `do_ni_syscall(struct pt_regs*)` 与 SukiSU 桥接 ABI 2 匹配，可保留。
- **复现包位置**：`tools/rne-4.4-kpm-susfs/`（完整源码补丁 29 修改 + 179 新增、KP 兼容补丁、最终配置、一键构建/校验/安全刷写脚本、`kpm/dev-hello/hello.kpm`、`rollback/README.md`）；大镜像和 APK 不入 git。最终镜像 `kernel_sukisu_4.4.23-kpm-susfs.img` SHA-256 `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2`，尚未刷手机验证。
- **刷写安全**：`scripts/flash_kernel_rne.sh` 只做预检/备份当前 kernel/推送手机端校验/dd 写入/回读校验，不自动重启；该机无 fastboot 刷写权限且原厂 recovery adbd 禁用，刷入未知内核前必须接受无法远程回滚的风险。
- **Android 8 管理器测试在 Instabox 上做**：在 Instabox 沙箱用 QEMU 纯 TCG 安装 Android-x86 64-bit 8.1-r6，通过 `hostfwd 5555` 连 adb；QEMU 加 `-usb -device usb-tablet`，VNC 控制需完成完整 RFB 握手（SetPixelFormat/SetEncodings/FramebufferUpdateRequest）鼠标坐标才准确。Android-x86 无 KVM 时冷启动约 4–5 分钟。Instabox 容器被平台重启后 QEMU 进程会消失，`data.img` 可能带脏 journal 导致启动落入 `x86_64:/ #` 维护 shell：用 `qemu-img convert -O raw -S 4k` 转 raw，`losetup -o 1048576`（MBR 分区起点）后 `e2fsck -fy`，再转回 qcow2 即可恢复，无需重装。该虚拟机不含 SukiSU/KernelPatch x86_64 驱动，只能测管理器 UI/API 27 兼容性，不能替代真机 root/KPM/SUSFS 验证。


## 2027-01-02 17:40 更新：虚拟机实测结果与可复现构建固定参数

- Instabox Android-x86 8.1-r6（API 27）实测通过：冷启动约 6 分钟进 SetupWizard → 选 `VirtWifi` → `adb connect 127.0.0.1:5555` 上线（`adb devices` 不会自动列出，必须手动 connect）→ 设置 `device_provisioned`/`user_setup_complete` 并禁用 SetupWizard → 选 Launcher3 默认桌面。
- SukiSU 管理器 APK 安装前必须先关闭包校验：`settings put global package_verifier_enable 0`、`settings put global verifier_verify_adb_installs 0`、`settings put global upload_apk_enable 0`，否则 `adb install`/`pm install` 会卡在 PackageManager 会话（`/data/app/vmdl*.tmp`，defcontainer 不返回）。关闭后 `adb push` 到 `/data/local/tmp` 再 `pm install -r` 立即成功。
- 启动管理器 `com.sukisu.ultra.a8/com.sukisu.ultra.ui.MainActivityAliasDefaultStatic` 时会先弹 Android-x86 内置 Superuser 授权（`com.android.settings/.cyanogenmod.superuser.MultitaskSuRequestActivity`）；点 Allow 后主界面正常显示，显示 `No SukiSU driver detected on your kernel, wrong kernel? Unsupported` 属预期（Android-x86 内核 4.19 无 SukiSU 驱动）；logcat 无 FATAL EXCEPTION/ANR。TCG 下首帧约 40 秒是慢，不是卡死。
- Instabox 沙箱约每小时被平台重启一次，QEMU 会被杀；测试需在同一次启动内完成，`data.img` 若留下脏状态可用 raw+`e2fsck` 修复，严重时清空 `/android-8.1-r6/data` 重新首次启动。
- 可复现构建固定参数：kpimg 用 `-D__TIME__='"15:18:47"' -D__DATE__='"Jan  2 2027"'` 可重建出与发布一致的 kpimg（SHA-256 `25092021...`）；内核用 `KBUILD_BUILD_VERSION=1`、`KBUILD_BUILD_USER=user`、`KBUILD_BUILD_HOST=vefaas-xagd2x3c-kcus50ir5x-dcs5f1020mbuvriokapg-sandbox`、`KBUILD_BUILD_TIMESTAMP='Sat Jan 2 13:47:57 +08 2027'` 可复现同一 banner；`scripts/build_kernel.sh` 的 `signkernel` 路径为 `$(cd "$SRC/../.." && pwd)/build/tools/signkernel`，KP kernel 的 `clean` 目标也必须传 `TARGET_COMPILE` 才会真正清理 `.o`。
- 云主机当前会话会回收数分钟级的长构建进程；`build_kernel.sh` 加 `RESUME=1` 可保留 `out` 断点续编，从零全量编译需在无回收限制环境执行。


## 2027-01-02 18:15 更新：刷机前预检/验收脚本与准备经验

- 刷机前先跑 `scripts/preflight_rne.sh`（只读检查 + `adb exec-out su -c 'dd if=... bs=65536'` 流式备份当前 kernel 到 `$OUT_DIR/kernel_preflight_<TS>.img` + `.sha256`），脚本会校验本地 4 个材料的 SHA-256 与大小、普通 shell 必须 uid 2000 且 `LD_PRELOAD` 为空、root 上下文 `u:r:ksu:s0`、`adb_root --config` 不得启用、`net.qtaguid_enabled=1` 且 `/proc/net/xt_qtaguid/ctrl` 存在、kernel 分区 `mmcblk0p30` 49152 扇区、A8 包与动态管理器证书哈希匹配；看到 `PREFLIGHT_OK` 再考虑写入。
- `flash_kernel_rne.sh` 已加 `adb_root` 持久配置检查：`Status: enabled` 或 `Value: 1` 立即 `die` 拒绝写入；读不到配置只 WARN。不能只在文档里提醒，脚本级阻断可防止重演 adb shell 被 `LD_PRELOAD` 污染的事故。
- `postflash_check_rne.sh` 刷后只读验收报告落盘；`--with-hello` 才 push/加载/卸载 `hello.kpm`（SHA-256 `040e1e22...`，检查 `kpm-hello-demo` 与 dmesg `kpm hello init`）。默认 banner 断言 `Sat Jan 2 13:47:57 +08 2027`，可用 `EXPECT_BANNER` 覆盖或置空跳过，刷其他构建时必须显式覆盖或跳过，否则会按旧 banner 误判。
- 无手机的回归测试用 `tests/mock_adb.sh` + `tests/test_rne_scripts.sh`（11 项，全部 `PASS=11 FAIL=0`），覆盖 preflight 成功/`adb_root` 拦截/`LD_PRELOAD` 拦截、flash 成功/回读不一致中止/期望哈希不符中止、postflash 只读/`--with-hello`/旧 banner 失败、flash 直接拦截 `adb_root`、`verify.sh` 无 kptools 的 macOS 兼容模式。`verify.sh` 在 Mac 上不要强依赖 Linux `kptools`，找不到时打印 WARN 跳过 `patched=true`，仍验证镜像大小、gzip 与 legacy 字符串。
- `ksud manager add <package> <cert_size> <hash>` 的 `781` 是证书大小 `cert_size`，不是 UID；`ksud` 会从 `/data/system/packages.list` 自动查当前 UID。卸载重装后只要重跑 `manager add com.sukisu.ultra.a8 781 fe8121...` 即可，不要手工把 781 当 UID 写错。
- 原厂回滚 stock 在 Mac 的路径是 `~/rne-rebuild-flash/kernel_stock.img`（与 `~/rne-al00-recovery-kit/stock/nv_backup_rne_al00/kernel.img` 相同），`rollback/README.md` 原写成 `~/rne-rebuild-flash/stock/nv_backup_rne_al00/kernel.img` 是错的，已修；执行单里给 `shasum -a 256 -c SHA256SUMS-rne-flash.txt` 一键校验 6 个材料。
- A8 管理器签名 keystore `~/rne-rebuild-flash/manager-build/sukisu-a8.jks` 存在但口令未知：不影响已签名 APK 安装与刷机，但未来重签更新 APK 需找回口令或重建 keystore 并重新登记动态管理器白名单。
- Instabox Android-x86 8.1 虚拟机的 A8 管理器首页只有 `Unsupported` 状态卡和 Support Us 区域，当前没有可进入的驱动/KPM/SUSFS 页面；点击状态卡/左上角都不闪退、无 FATAL/ANR，但驱动相关功能不能靠该 VM 验证，只能验证 UI/API 27 兼容性。
- 刷机前本地准备清单：`~/rne-rebuild-flash/刷机执行单.md`（含预检、刷写、首次重启、`postflash_check_rne.sh --with-hello`、管理器重装、三类回滚和打勾清单）、`SHA256SUMS-rne-flash.txt`、`apk-info.txt`、`hello.kpm` 副本；恢复工具包 `verify_kit.sh` 全过（83 个清单文件、24 个原厂分区镜像）。

## 2027-01-02 19:44 更新：刷机脚本门禁加固与 Codex 审查经验

- **分区路径和扇区数都要硬校验**：`readlink -f /dev/block/platform/hi_mci.0/by-name/kernel` 必须严格等于 `/dev/block/mmcblk0p30`，且该节点为 49152 扇区（24 MiB）；路径打印出来不等于校验，必须在任何备份/写入前用 `[ "$PART_REAL" = "$EXPECTED_PART" ]` 阻断。
- **预检的 `PREFLIGHT_OK` 必须与真实前置条件一致**：若执行流程要求手机当前处于已知可启动的 qtaguid 基线，则 `net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 存在、流式备份 SHA-256 等于 `5abcdad0...d3bce` 都应是 FAIL 门禁，不能只记 WARN；否则会把“非基线”误报成可刷。
- **回滚文档不要保留带注释式校验的手动 dd 块**：只写在注释里的“必须等于 `$EXPECT`”拦不住复制粘贴；应删除手动写入/重启路径，只保留带大小/哈希/分区路径硬校验的安全脚本，并保证卡开机说明不再暗示可手动 `rsh dd`。
- **`--with-hello` 验收必须验证卸载**：只检查 load 和 list 不够，还要检查 load/unload 返回码，并在卸载后重新 `kpm list` 确认 `kpm-hello-demo` 消失；否则模块残留也可能报 `POSTFLASH_OK`。
- **mock 回归要跑在 Linux 云主机时，脚本不能硬依赖 BSD `stat -f%z`**：统一用 `wc -c < file` 或跨平台封装；本轮 20 项 mock 用例全部通过（`PASS=20 FAIL=0`），覆盖错误/空分区路径、qtaguid 属性/ctrl/非基线哈希、hello load/unload 失败与卸载残留。
- **Codex 深度审查可发现脚本级门禁缺口**：让 Codex CLI 只读审查后按报告限定文件修改，主代理复核差异并补齐遗漏（例如上述 Linux 兼容与回滚章节残留），最后用 mock 测试和 `bash -n` 收口；不要把“脚本打印了检查结果”当成已经完成断言。

## 2027-01-02 21:02 更新：真机刷机失败与裸 fastboot 救机经验

- **静态校验 + 回读哈希通过 ≠ 能启动**：`kernel_sukisu_4.4.23-kpm-susfs.img` 预检、写入、回读 SHA-256 全对，但真机重启后 USB 完全不枚举并进入 eRecovery；实验内核首刷前必须准备好可用的恢复路径，不能只依赖 eRecovery 在线固件或 ADB。
- **eRecovery 在线下载不可靠**：华为已停止旧版本固件下载，且工厂数据重置只能清 `/data`，无法修复启动早期失败的内核；不要再反复点「下载最新版本和恢复」。
- **AOSP fastboot 卡死 ≠ LK 不可写**：这台 RNE-AL00 的 LK 只答 `getvar:max-download-size`（`471859200`），其余 `getvar` 返回 `FAILCommand not allowed`；AOSP fastboot（37.0.3 和 29.0.6 都一样）在 `flash` 前查询 `partition-size:kernel` 会一直挂住。**直接走 fastboot USB 原始协议**：`download:<8hex size>` → 等 `DATA<size>` → 分块发镜像 → 等 `OKAY` → 发 `flash:kernel`，实际返回 `OKAY` 并成功恢复启动；之前“fastboot flash 全被拒绝”的结论是标准客户端查询路径导致的误判。
- **重连首包丢失与重试**：新开 USB 连接后第一条 fastboot 命令可能无响应（`USBTimeoutError`），同一连接重发一次即可收到 `OKAY...`；写脚本时对无响应命令做重试，别立即判定设备不可用。
- **重启后 ADB 不出现先排查 USB 模式**：工厂重置会关闭 USB 调试并清除授权；恢复后如果 `RNE-AL00` 暴露的是虚拟光盘 + `ff/48/01`（HiSuite/HDB），说明 USB 模式还在 HiSuite；下拉通知栏选「传输文件」（MTP）+ 开启 USB 调试 + 允许调试授权后，才会出现 ADB 的 `ff/42/01` 接口。
- **恢复后验收基线**：`sys.boot_completed=1`、`RNE-AL00 8.0.0.378(C00)`、`ro.boot.flash.locked=0`、`verifiedbootstate=ORANGE`、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 存在、内核 banner `4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027` = qtaguid 基线；工厂重置会清掉 SukiSU 管理器 APK 与 manager 白名单，root 相关功能需重装后重验。

## 2027-01-02 21:55 更新：工厂重置后 root 恢复与 F2FS 内联目录死锁

- **工厂重置后 A8 显示「不支持」先查 `.dynamic_managers`**：A8 管理器使用非内置证书，不靠内核签名回退，而是靠 `/data/adb/ksu/.dynamic_managers` 动态白名单生效；`/data` 被清空后必须重新写入该文件（`ksud manager add com.sukisu.ultra.a8 781 fe8121f7...`，其中 `781` 是证书字节数，不是 UID），否则报未检测到驱动。
- **`.allowlist` 首次写回 0 字节 / `save_allow_list create file failed: -126`**：确认 `/data/adb/ksu/.allowlist` 已存在且属主为 `root:root`（`u:object_r:adb_data_file:s0`，0644），在管理器里把 Shell 的超级用户开关再切换一次，内核即写回 792 B；重启后核对 `allowlist version: 4` 与 `load_allow_uid ... allow: 1`。
- **F2FS 内联目录 + readdir 回调嵌套路径查找 = 自死锁**：工厂重置后 `/data/app` 仅剩一个应用，目录变成 F2FS inline dir；`f2fs_read_inline_dir()` 在 `filldir` 回调期间持有目录 page 锁，此时在回调 `fb_actor()` 内调用 `is_manager_apk()` 会再走 `f2fs_get_acl→f2fs_getxattr→get_node_page→__lock_page` 锁同一页，导致 `system_server` 永久 D 状态、开机卡死、`sys.boot_completed` 为空。根因栈特征：`is_manager_apk → fb_actor → f2fs_fill_dentries → f2fs_read_inline_dir → iterate_dir → fb_crown_by_signature → track_throne → task_work_run`。
  - 修复原则：readdir 回调里只做记录（遇到 `base.apk` 就 `strscpy` 路径并 `FILLDIR_ACTOR_STOP` 尽快返回），等 `iterate_dir()`/`filp_close()` 退出释放锁之后，再对记录的候选路径调用 `is_manager_apk()`。
  - 应急定位技巧：`vmlinux-to-elf` 可从裸 Image 恢复符号；在 `ksu_sig_fallback_init()` 入口把 `stp x29,x30,[sp,#-16]!`（`fd 7b bf a9`）改成 `ret`（`c0 03 5f d6`）即可让该初始化直接返回、不注册签名回退扫描（4 字节修补，重打包后与基线只差此 4 字节）。
- **应急修补版的取舍**：禁用签名回退扫描不影响 A8（它走 `.dynamic_managers` 动态白名单），但会失去「任意包名的官方签名管理器」回退能力；正式源码修复内核重编后应恢复。
- **本轮当前运行镜像**：`/Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-qtaguid-nofallback.img`，SHA-256 `a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6`；裸修补 Image SHA-256 `36fdc95a...c028d22`。原 qtaguid 基线 `5abcdad0...` 在小 `/data/app` inline 目录机器上重启必触发本死锁，不要当最终回退版。
- **门禁提醒**：`preflight_rne.sh` 当前硬编码要求备份哈希等于 `5abcdad0...`，对当前 `a596708f...` 会按设计报 FAIL；`postflash_check_rne.sh` 默认 banner 只适配 kpm-susfs 构建，当前基线需显式覆盖 `EXPECT_BANNER` 或置空。
- **`CONFIG_KSU_SUSFS=n` 重编基线时**：`pkg_observer.c:24` 调用 `susfs_parse_priority_app_strings()` 早于文件末尾的空桩定义，会报隐式声明错误，需将空桩原型前移。

## 2027-01-02 22:40 更新：华为云 DevStation 8 核重编正式修复版与刷入验收经验

- **华为云 AI 开发者空间（DevStation）临时容器重编 4.4 内核的完整阻塞清单**：需 `dnf install -y bison flex dtc cpio hostname openssl-devel`；旧树 `certs/Makefile` 的 `$(srctree)/../../build/tools/signkernel/extract-cert` 要替换为 `scripts/extract-cert`，手工 `gcc -O2 -o scripts/extract-cert scripts/extract-cert.c -lcrypto -lssl` 并复制到 `$OUT/scripts/extract-cert`；`device_kernel.config` 含 `CONFIG_MODULE_SIG=y` 会走华为签名分支报 `certs/signing_key.pem`，必须在 `$OUT/.config` 禁用 `MODULE_SIG`、`MODULE_SIG_ALL`、`MODULE_SIG_FORCE`、`MODULE_SIG_KEY` 后重跑 `olddefconfig`；编译命令 `make O="$OUT" ARCH=arm64 KCFLAGS=-fcommon -j8 Image`，本次耗时 264 秒。
- **DevStation 临时容器会话有时限**：本次约 3 小时倒计时；临时容器销毁后产物和源码都不可用，产物要尽早下载到本机并校验。资源管理器批量下载会生成 `~/Downloads/shell压缩包.zip`，解包后核对 `SHA256SUMS-fixedsrc`；下载中的 `.tmp` 未改名完成前不要当作完成。
- **toybox `dd` 不支持 `conv=fsync`**：手机上带 `conv=fsync` 会报 `dd: conv option disabled` 且返回非零；本次回读及时发现仍是旧哈希。正确写法是 `dd if=... of=/dev/block/mmcblk0p30 bs=4096 count=6144` 后单独 `sync`，再用 `dd` 回读整个分区比对 SHA-256。**写入后不核对回读绝不重启。**
- **修复后的 `fb_actor` 验证判据**：正式版 dmesg 应出现 `KernelSU: sig_fallback: registered <addr>` 与 `Manager APK signature verification failed for .../apk`，同时 `system_server` 保持 `S` 状态、`sys.boot_completed=1`；后者日志证明扫描在 F2FS 内联目录上退出 `iterate_dir()` 后正常完成了候选校验。
- **macOS Bash 3.2 中文标点变量陷阱**：`"$VAR（期望..."` 这类变量后紧跟全角括号/逗号的写法在 macOS 自带 Bash 3.2 下会把多字节字符并入变量名，报 `VAR?: unbound variable`；脚本里变量后接中文标点一律写 `${VAR}`。同时 `postflash_check_rne.sh` 对非 SUSFS 基线的 SUSFS 检查应只 WARN，不能硬失败；默认 `EXPECT_BANNER` 要随正式版更新为 `Sat Jan 2 22:34:40 CST 2027`。
- **当前正式基线**：`kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（SHA-256 `7d8ac540...`，裸 Image `e84ed3df...`）已连续两次重启验证并作为 `preflight_rne.sh` 默认接受基线（应急版 `a596708f...` 也接受）；`kernel_sukisu_4.4.23-qtaguid.img`（`5abcdad0...`）在小 `/data/app` 内联目录上必触发已修复的死锁，不要再作首选回退；`kpm-susfs` 仍禁刷。

## 2027-01-02 22:49 更新：裸 fastboot 恢复脚本固化经验

- **真机 LK 的原始响应格式与常见解析假设不同**：`getvar:max-download-size` 实测返回 `b'OKAY471859200\x00'`（十进制 ASCII，末尾带 NUL），不是 `OKAY0x...` 十六进制；`download:01800000` 返回 `b'DATA01800000\x00'`，数据发送完与 `flash:kernel` 返回 `b'OKAY\x00'`。解析 max-download-size 要同时兼容十进制、`0x` 十六进制并先按 NUL 截断。
- **`adb reboot bootloader` 可直接从系统进入 fastboot**（约 10 秒 USB 17d1:d00d 枚举，ADB 消失），不一定需要手动按音量下 + 电源；从 fastboot 恢复后用 `fastboot_recover_rne.py recover --target fixedsrc --reboot` 可自动返回系统。
- **裸 fastboot 恢复安全边界**：脚本只允许写 `kernel` 分区，镜像大小固定 24 MiB（25,165,824 B）且必须匹配 SHA-256；内置 `fixedsrc`/`emergency`/`stock` 目标并可 `--dry-run`；默认写完不自动重启，`--reboot` 才发送相应命令。fastboot 协议无法读回验证，启动后必须用 `adb dd` 回读 `mmcblk0p30` 哈希并做 `preflight_rne.sh` 验收。
- **真机验证记录**：22:47:55 进 fastboot → `probe` 得到 `max_download_size=471859200` → `recover --target fixedsrc --reboot` 传输 25,165,824 B（约 0.7s）→ `FLASH_OKAY` → 22:48:58 系统启动完成，`uname`/root/qtaguid/签名回退日志正常，开机后 `mmcblk0p30` 回读 `7d8ac540...`。
- **运行环境**：项目根目录已建 `.venv`（Python 3.14.7 + pyusb 1.3.1）并写入 `.gitignore`；以后运行 fastboot 脚本用 `.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py`，测试用 `.venv/bin/python tools/rne-4.4-kpm-susfs/tests/test_fastboot_recover.py`。

## 2027-01-02 22:55 更新：硬件只读巡检脚本经验

- **只读硬件巡检能确认的与不能替代的**：`dumpsys media.camera` 可确认 `Number of camera devices: 2` 与前/后 Facing；`dumpsys audio` 可确认 `STREAM_MUSIC`/`STREAM_VOICE_CALL` 音量流；`dumpsys connectivity` 的 WIFI `CONNECTED/CONNECTED` + `VALIDATED` 与 `ip addr show wlan0`/`ip route` 可确认 Wi-Fi 连接与路由；`/proc/net/xt_qtaguid/iface_stat_fmt` 的 `wlan0` 行可用 awk 取收发字节确认流量统计有非零计数。实际拍照成片、蓝牙配对输出、扬声器出声、插卡通话仍需人工验证，脚本应以 WARN 明确标出而不是假报 OK。
- **蓝牙/GPS 等读取开关状态**：`settings get global bluetooth_on` 只读可查开关，当前为 0、`dumpsys bluetooth_manager` 显示 `state: OFF`；不应在只读巡检脚本里自动 `svc bluetooth enable` 或启动 UI。
- **注意 `dumpsys` 管道退出码**：`adb shell 'dumpsys ... | grep ...'` 末尾 grep 无匹配会返回非零，可在脚本中统一用 `|| true` 避免干扰；与 Bash 3.2 的 `${VAR}` 规则一起注意，避免中文标点紧贴变量名导致 `unbound variable`。
- **当前脚本**：`tools/rne-4.4-kpm-susfs/scripts/hardware_check_rne.sh`，真机运行 `HARDWARE_CHECK_OK`（`FAIL=0 WARN=4`），报告 `/Users/x/rne-rebuild-flash/hardware_20270102-225511.txt`；版本 `0.0.15`。

## 2027-01-02 23:05 更新：kpm-susfs 模块签名配置漂移经验

- **先读手机当前 `/proc/config.gz` 做真实基线**：`CONFIG_IKCONFIG_PROC=y` 时可直接 `adb shell su -c 'cat /proc/config.gz' | gzip -dc` 拉出正在运行的可启动配置，比从旧文件推断可靠。本轮用它对比发现 kpm-susfs 的 `final.config` 仍带着 `CONFIG_MODULE_SIG=y/FORCE/ALL`、`CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"` 与 `CONFIG_SYSTEM_DATA_VERIFICATION=y`，而可启动的正式修复版这些项全部关闭（`CONFIG_SYSTEM_TRUSTED_KEYRING=y`、`CONFIG_SYSTEM_TRUSTED_KEYS=""` 保留）。
- **华为旧 `certs/Makefile` 的 `huawei_signing_key.pem` 分支直接 `cp` PEM 文件**：`tools/signkernel/signing_key.x509` 是 `CN=rne-local-build` 的 PEM 占位证书，不是 DER；配合 `CONFIG_MODULE_SIG_FORCE=y` 会让 stock vendor 模块被拒。自定义内核构建应关闭 `CONFIG_MODULE_SIG`（本项目 qtaguid 基线即如此），并在 `build_kernel.sh` 配置自检中硬性检查 `# CONFIG_MODULE_SIG is not set`。
- **不要把配置缺陷当唯一根因**：当前可启动内核里 `pn547.ko` 也因 `module_layout` CRC 不匹配加载失败却仍能开机，因此上述配置修复是必要卫生措施，但不能宣称已解决 kpm-susfs 「无 USB/ADB、落 eRecovery」的根因；在重编并验证前旧 `aefdb584...` 镜像继续禁刷。
- **静态反汇编小结论**：`Image` vs `Image-kp` 只有 Image 头首条 branch 与 image_size 字节变化，kpimg 追加在末尾；`paging_init` 在 4.4 编译后帧为 `stp x29,x30,[sp,#-144]!`（0x90），而 kpimg 的 `start()` 硬编码 0x280 恢复的是 kpimg 自身 `_paging_init` 的栈帧（不同函数），不要仅凭数字不同误判。后续若候选仍失败，用只开 KPM/只注入最小 kpimg 的二分构建或早期串口/pstore 日志定位。

## 2027-01-02 23:58 更新：kpm-susfs 配置修正版重编与 DevStation 取回经验

- **DevStation 是 aarch64 容器，但上传的 KernelPatch 源码 tar 自带 x86_64 对象与旧 `kptools`**：直接 `make` 会因时间戳显示 `Nothing to be done` 不重编，运行时 `Exec format error`。必须先 `make -C tools clean`，`dnf install -y zlib-devel` 后 `make CC=gcc -j8` 生成 `ARM aarch64` 静态二进制，再执行 `kptools -p` 注入。
- **DevStation 文件接口 `/api/files/content?path=...` 对二进制按 UTF-8 文本返回，会损坏文件**：25,165,824 B 的 `.img` 下回来变成 37,172,795 B 且哈希不匹配。可靠取回方式是容器内 `gzip -c -9 image.img | base64 -w0`，按 4 MiB 分成文本分片，`tab.download` 同源 API URL 下载各分片到 Mac 后拼接 `base64 -D | gunzip`，最后核对 SHA-256 与容器一致（`bbd3bcec...`）。
- **容器补丁应用需核对关键新增函数**：本次应用 `kpm.patch` 后 `drivers/kernelsu/extension/dynamic_sig_fallback.c` 缺 `ksu_sig_fallback_init/exit` 定义导致链接失败，手工追加后才编译通过；仓库 `patches/hi6250-4.4.23-sukisu-kpm-susfs.patch` 本身包含这两个函数，下次应从干净源码树复核补丁是否完整应用、把该一致性做成构建门禁。
- **本次产物基线**：`kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` 25,165,824 B、SHA-256 `bbd3bcec9b7faec57d4705753077db429b307c209fa3622b8547713f6cdbb498`（banner `Sat Jan 2 23:38:26 CST 2027`、`kptools patched=true`），已存 `/Users/x/rne-rebuild-flash/`；**未刷入**，仅作为待授权候选，旧 `aefdb584...` 仍禁刷。

## 2027-01-03 00:17 更新：补丁 hunk 行数截断与完整构建门禁

- **GNU patch 会静默截断 hunk 头行数小于实际内容的新文件 diff**：`hi6250-4.4.23-sukisu-kpm-susfs.patch` 的 `dynamic_sig_fallback.c` 新文件 hunk 头写成 `@@ -0,0 +1,256 @@`，实际有 265 行；`patch` 只写入前 256 行且返回 0、无 `.rej`，末尾 9 行（含 `ksu_sig_fallback_init/exit`）被截掉，干净源码树构建会报未定义符号。修复方法是将 hunk 头改为 `@@ -0,0 +1,265 @@`；修改后需用干净源码树重新 `patch` 并检查目标文件末尾函数存在、无 `.rej/.orig`。
- **构建脚本要加“补丁完整性门禁”而不是只看 patch 返回码**：`build_kernel.sh` 在 patch 后检查 `find "$SRC" \( -name '*.rej' -o -name '*.orig' \)`、`dynamic_sig_fallback.c` 含 `ksu_sig_fallback_init/exit` 与 `candidate_path`；测试新增 hunk 行数一致性断言（`PASS=23 FAIL=0`）。
- **候选静态校验**：`verify.sh` 对 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` 输出 `image_size=25165824 comp_size=13821073 raw_size=39759440 VERIFY_OK`；裸 `Image` 39,529,792 B、`Image-kp` 39,759,440 B（注意不要把两者大小写反，解压 raw 大小应与 `Image-kp` 一致）。
