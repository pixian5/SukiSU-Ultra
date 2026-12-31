# 麦芒 6（RNE-AL00）SukiSU-Ultra 刷入成功记录与 Android 8 兼容问题

> 时间：2027-01-01 02:16（GMT+8）
> 撰写模型：Doubao
> 设备：HUAWEI 麦芒 6 `RNE-AL00`（hi6250 / Kirin 659，Android 8.0 EMUI 8，内核 4.4.23），USB 序列号 `68UDU17A20011238`
> 结论：**SukiSU-Ultra 已在这台机器上跑起来（自编内核 builtin 手动挂钩 + 官方签名旧版管理器 v4.2.1）。** 重启后 `sys.boot_completed=1`，管理器首页显示「工作中 / 版本 13000-6 / 钩子类型 Manual Hook」；但管理器部分页面在 Android 8 上会崩或空白，普通应用的授权流程还没走通。

---

## 0. 结果（先说）

| 项 | 状态 |
| --- | --- |
| 自编内核（4.4.23 + CONFIG_KSU=y，builtin，Manual Hook） | 已刷入 `kernel` 分区并正常开机（重启一次验证：约 50 秒到 `boot_completed=1`） |
| `ramdisk` 分区 | 原厂 `ramdisk.img`（恢复出厂后 Magisk 完全不在） |
| SukiSU 管理器 | `com.sukisu.ultra` v4.2.1 (40994-5)，官方签名（与内核 `KSU_EXPECTED_HASH` 一致），运行正常 |
| root 生效 | 管理器自身的 root 服务以 uid 0 成功执行 `ksud`：`Debug Su`、`Module List`、`Susfs Status` 等在 logcat 里可见 |
| `adb shell su` | **不可用**（`su: not found`），`allow_shell` 内核参数默认 false，见 §4 |
| `adb root` | 不可用（`adbd cannot run as root in production builds`，`ro.debuggable=0`） |
| 给普通 App 授权 | **没走通**：管理器「超级用户」列表能打开，但点 App 项进入详情页就崩溃（`getLongVersionCode` 在 API 26 不存在） |
| 首页红条「需要更新管理器」 | 只是提示（内核按 4.3.0-r2 的版本号要求管理器 ≥ 41150），不影响 root，见 §3 |

---

## 1. 时间线（从上次「恢复出厂」之后开始）

1. 恢复出厂设置清掉旧 `/data` 后，新内核启动正常：`sys.boot_completed=1`、`ro.build.version.release=8.0.0`、`uname` 显示 `4.4.23 #2 SMP PREEMPT Fri Jan 1 00:57:18 CST 2027 gcc 12.3.1 openEuler`、`system_server` 状态为 `S`。**之前卡在 `boot_progress_pms_scan_end` 的根因就是旧 `/data`（Magisk 时代的数据）与 SukiSU 内核混在一起。**
2. 恢复出厂把 USB 调试关了，用户手动打开开发者选项 + USB 调试后 adb 重新上线。
3. 装官方最新管理器 `SukiSU_v4.3.0-r2_41150-release.apk`（包名 `com.sukisu.ultra`，签名与内核 EXPECTED_HASH `947ae944…99eef` 一致）→ 启动即崩：
   `Resources$NotFoundException: Drawable com.sukisu.ultra:drawable/ic_launcher_splash`，根因 `RuntimeException: Unknown animator name: pathInterpolator`。源码 `manager/app/src/main/res/animator/anim_splash_main.xml` 在 `objectAnimator` 里内嵌 `<pathInterpolator>`，API 26 的 `AnimatorInflater` 不支持。
4. 试 `SukiSU-Nova v3.0.0 (35000)`（包名 `com.sukisu.nova`，同一证书签名）→ 启动即崩：
   `NoSuchMethodError: No virtual method setNavigationBarContrastEnforced(Z)V in class Landroid/view/Window`（高版本 AndroidX/Compose 在 API < 29 调新方法）。卸载。
5. 从 `lhy660/hlk-al00-research` release `1.5` 取到 `SukiSU_v4.2.1_40994-release.apk`（17,173,205 字节）→ 校验包名 `com.sukisu.ultra`、versionCode 40994、证书 SHA-256 `947ae944…` 与内核一致 → 安装启动成功，界面「工作中」，root 生效。

> 备注：内核的 `extension/dynamic_sig_fallback.c` 允许「任意包名 + 同一官方证书签名」的 APK 当管理器，但**不能用自签证书**；本仓库没有官方 keystore，所以只能找官方签名的历史版本 APK，不能自己改管理器代码重签。

## 2. 验证记录（重启后）

- `adb reboot` 后等约 50 秒 `getprop sys.boot_completed` = `1`；`uname -a` → `Linux localhost 4.4.23 #2 SMP PREEMPT Fri Jan 1 00:57:18 CST 2027 aarch64`。
- 打开 SukiSU：pid 存活；logcat 出现 `KernelSU: ksud::cli: command: Debug { command: Su ... }`、`Module { command: List }`、`Susfs { command: Status }`，全部由管理器 root 服务发起。
- 截图（重启后）管理器首页：「工作中」「版本：13000-6」「管理器版本 v4.2.1 (40994-5)」「内核版本 4.4.23」「内核完整版本 v4.2.1-SukiSU-Ultra-unknown@unknown」「钩子类型 Manual Hook」「Zygisk 实现 未安装」「设备型号 MAIMANG 6」「系统指纹 HUAWEI/RNE-AL00/HWRNE:8.0.0/…」「SELinux 强制执行」「Seccomp 未启用」。
- 重启后第一次开机 60 秒左右出现过一次「system 进程无响应」弹窗（选「等待」后消失，`system_server` 状态 `S<L`，不再复现）——疑似恢复出厂后首次开机重排 dex 导致，未再出现。

## 3. 管理器在 Android 8 上的已知问题（v4.2.1 / 40994）

| 页面 | 现象 | 根因（logcat） |
| --- | --- | --- |
| 超级用户列表 | 正常显示（4 个待授权项：手机淘宝、Shell、UC 浏览器、WebView Zygote） | — |
| 点某个 App 项进详情页 | 管理器直接闪退回桌面 | `java.lang.NoSuchMethodError: No virtual method getLongVersionCode()J in class Landroid/content/pm/PackageInfo`（API 28 才有的方法） |
| 3 个竖点菜单/日志入口 | 可打开「SU 日志」页 | — |
| 首页卡片 →「安装」页 →「高级选项」 | 正常显示 4 个勾选项：总是给 shell 授予 Root 权限 / 启动时强制启用 ADB 调试 / 屏蔽内核模块 / 内核版本伪装 | 这些勾选项只是「修补镜像时的配置」，**不会改当前运行中的内核**（见 §4） |
| App 申请 root 时（用 UC 浏览器触发） | 管理器被拉起后停在空白页（只有左上角返回箭头，UI 树里只剩一个「搜索」节点），无法点允许/拒绝 | `KsuService: java.lang.NoSuchMethodException: getAliveUsers []`，页面加载失败 |
| 首页红条「需要更新管理器」 | 常驻 | 内核版本 13000 要求管理器 versionCode ≥ 41150（4.3.0-r2），当前 40994 低于它；4.3.0-r2 与 Nova 在 Android 8 都崩，所以这条只能留着 |

## 4. 为什么 adb shell 拿不到 root（`allow_shell`）

- 内核里 `kernel/core/init.c`：`#ifdef CONFIG_KSU_DEBUG bool allow_shell = true; #else bool allow_shell = false; #endif`，再 `module_param(allow_shell, bool, 0)`——它是**内核模块参数**，只能启动时由 cmdline 传入，权限 0 也不能运行期 sysfs 改。
- 我们这版内核没开 `CONFIG_KSU_DEBUG` → `allow_shell=false`，所以 `adb shell su` 报 `su: not found`（su 兼容层的 execve 重定向只对已授权 uid 生效）。
- 管理器「安装 → 高级选项 → 总是给 shell 授予 Root 权限」在源码 `InstallScreen.kt` 里只是 `allowShell` 本地状态，用于稍后修补 boot 镜像时写 `allow_shell=1` 到 ramdisk 配置，对当前已运行内核无效。
- 试过 `adb root`：`adbd cannot run as root in production builds`（`ro.debuggable=0`）。SukiSU 的 `adb_root` 特性走 `LD_PRELOAD=/data/adb/ksu/lib/libadbroot.so`（内核 `feature/adb_root.c`），需要 ksud 安装时部署该 so 且 adbd 经其 execve；实测 `setprop service.adb.root 1` 后仍为 uid 2000（已复位为 0），未深入。
- 结论：**当前唯一以 root 运行的通道是管理器自身**；普通 App 授权、shell root 都还没打通。

## 5. 下一步建议（按性价比排序）

1. **找一个能完整支持 Android 8 的官方签名管理器旧版**（比 4.2.1 更早的 SukiSU Ultra v3.x/v2.x，或确认 4.3.0-r2 是否只是 splash 的 `pathInterpolator` 一处问题、有无 CI 构建的修复版）。只要能打开 App 详情页 + 授权弹窗即可授权普通 App。
2. 若要做 shell root / 默认授权：需要重编内核开 `CONFIG_KSU_DEBUG=y`（会让 allow_shell 默认 true，并打印 DEBUG 警告），或改 boot ramdisk 配置 `allow_shell=1`；但**目前没有 shell root，无法 `dd` 重刷 `kernel`**，重刷通道要先确认（例如管理器支持的 AnyKernel3/镜像刷写入口，未实测）。
3. 如要回退原厂：原厂 `kernel.img`（sha256 a673eb2f…）与 `ramdisk.img`（sha256 215d973c…）在 `nv_backup_rne_al00/` 备份齐全；恢复出厂后 `/data` 已无 Magisk，回退内核即可回到「无 root 官方系统」状态。

## 6. 产物与路径

- 在跑的内核镜像：`/Users/x/Doubao/chats/2026-12-31/new-chat-1/work/kernel_sukisu_4.4.23.img`（25,165,824 字节，sha256 `5a1bac55d1111dffd4663535ae77d4fae0d4af7558e1b10c6a5cf45dab29ade5`）；本仓库 `backup/rne-al00/` 也存了一份。
- 可用管理器 APK：`SukiSU_v4.2.1_40994-release.apk`（源 `lhy660/hlk-al00-research` release 1.5，sha256 见 `backup/rne-al00/SHA256SUMS.txt`），已存 `backup/rne-al00/`。
- 不能用：`backup/SukiSU_v4.3.0-r2_41150-release.apk`（Android 8 启动崩）、`SukiSU_Nova_v3.0.0`（Android 8 启动崩）。
- 备份：`/Users/x/Doubao/chats/2026-12-31/new-chat-1/nv_backup_rne_al00/`（kernel / ramdisk / recovery_ramdisk / erecovery / SHA256SUMS / getprop）。
- 参考：`docs/20261231-2303-麦芒6RNE-AL00切换SukiSU-Ultra可行性与路线分析-Doubao.md`（上一轮可行性分析，当时尚未刷机）。
