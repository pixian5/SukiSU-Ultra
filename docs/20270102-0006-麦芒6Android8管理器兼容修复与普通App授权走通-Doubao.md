# 麦芒 6（RNE-AL00）Android 8 管理器兼容修复与普通 App root 授权走通

- 时间：2027-01-02 00:06（CST）
- 设备：HUAWEI 麦芒 6 `RNE-AL00`，Android 8.0.0 / EMUI 8，内核 `4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027`（已刷 QTAGUID 修复内核）
- 自定义管理器：包名 `com.sukisu.ultra.a8`，UID `10130`，动态管理器白名单条目保持有效
- 结论：**Android 8 详情页闪退已在自编管理器中修复；普通第三方 App `com.test.rootreq` 经管理器手动开启「超级用户」后可正常执行 `su` 获得 `uid=0(root)`；授权记录已实测跨两次重启持久化生效。**

## 一、本轮源码与构建修复

### 1. Android 8 启动崩溃（前一轮已完成，本轮一并提交）

- `manager/app/src/main/res/animator/anim_splash_main.xml`：删除 3 个内嵌 `<pathInterpolator>`，改为 `@android:anim/decelerate_interpolator`。
- `manager/app/src/main/res/animator/anim_splash_accent.xml`：插值器由 `@android:interpolator/fast_out_slow_in` 改为 `@android:anim/decelerate_interpolator`。
- 原因：Android 8 的 `AnimatorInflater` 不认识 `<pathInterpolator>`，启动时抛 `Unknown animator name: pathInterpolator`。

### 2. 自定义 APK 缺少 `libksud.so`（本轮定位并修复）

- 现象：在自定义管理器 `App Profile` 页切换「超级用户」开关时弹出 **「为 `com.test.rootreq` 更新 App Profile 失败！」**，没有 ksud 日志；logcat 只有 `getAppProfile` 相关路径。
- 根因：`KsuCli.getKsuDaemonPath()` 返回应用 `nativeLibraryDir/libksud.so`，但本地用 Gradle 构建时 `jniLibs` 只有 `libadbroot.so / libkernelsu.so / libkptools.so`，**没有 `libksud.so`**（该文件在 `.gitignore` 中，需要构建前由 CI/用户态编译产物放入）。因此 `TemporaryRoot.saveProfile()` 调用的内嵌 ksud 根本不存在。
- 修复：从手机 `/data/adb/ksud` 导出 `ksud 4.3.0-r2 (uapi: 6)`（6,102,016 B，SHA-256 `8dc3523b332104edddc3aeb56011369b96525e7272f34b5edfc955a5897d47ca`），放入：
  - `manager/app/src/main/jniLibs/arm64-v8a/libksud.so`
- 重新执行原有 Gradle 命令构建（仅 6 秒增量成功，日志 `~/rne-rebuild-flash/manager-build/build-release6.log`），APK 大小由 6,461,070 B 变为 11,002,540 B；`unzip -l` 确认包含 `lib/arm64-v8a/libksud.so`。
- 安装：`pm install -r` 成功（应用目录变为 `com.sukisu.ultra.a8-LkX3NSBsBJhiyxPoCxtNAQ==`，UID 仍为 10130，证书哈希不变，动态管理器条目无需重加）；设备解压出的 `lib/arm64-v8a/libksud.so` 正常存在。

## 二、实测结果：普通 App root 授权流程

1. 管理器里点底部「超级用户」→ 点 `RootReqTest`（`com.test.rootreq`，UID `10131`）→ 点「超级用户」开关。
2. 切换后 logcat 出现：
   - `ksud::cli: command: TemporaryRoot { command: Apply { manager: 10130, lease: "permanent", expected_root: false, json: "{\"name\":\"com.test.rootreq\",\"currentUid\":10131,\"allowSu\":true,...}" } }`
3. 启动 `com.test.rootreq/.MainActivity`，界面显示 `su -c id` 输出：
   - `uid=0(root) gid=0(root) groups=0(root) context=u:r:ksu:s0 EXIT: 0`
4. 关闭再开启「超级用户」开关、启动 App 均成功；截图：
   - `/Users/x/rne-rebuild-flash/checks/mgr_v2_toggle_off.png`
   - `/Users/x/rne-rebuild-flash/checks/rootreq_via_mgr_toggle.png`
   - `/Users/x/rne-rebuild-flash/checks/final_reboot_rootreq.png`

### 关于「授权弹窗」

本分支（SukiSU-Ultra 4.3.0-r2 管理器 + 13000-6 UAPI）的授权模型是**白名单 + 管理器手动开关**：未授权 UID 执行 `/system/bin/su` 时，内核 `sucompat` 直接走原始 syscall，因为系统分区本来没有 `/system/bin/su`，所以返回 `ENOENT`，不会自动拉起授权弹窗。正确用法是先在「超级用户」列表里点开目标 App 的开关（或临时 Root），再让 App 执行 `su`。因此之前测试 App 报 `/system/bin/su: No such file or directory` 不是内核 sucompat 失效，而是尚未授权。

## 三、重启持久化验证

- 内核 `do_persistent_allow_list()` 会把允许列表写入 `/data/adb/ksu/.allowlist`（文件头 `0x7f4b5355` + 版本 4，之后每条 `struct app_profile` 784 字节）。
- 首次用管理器切换后，因之前手动把 `.allowlist` 覆盖成 `shell:shell` 属主，内核日志出现 `KernelSU: save_allow_list create file failed: -126`（ENOKEY），文件未更新；执行 `chown root:root /data/adb/ksu/.allowlist` 后，再通过管理器开关，内核在数秒内成功写回（`-rw-r--r-- 1 root root ... u:object_r:adb_data_file:s0`）。
- 最终 `.allowlist` 含两条记录：`com.android.shell`（uid 2000，allow=1）、`com.test.rootreq`（uid 10131，allow=1）。
- 连续两次 `adb reboot` 后：
  - 内核启动日志：`KernelSU: allowlist version: 4`、`load_allow_uid, name: com.android.shell, uid: 2000, allow: 1`、`load_allow_uid, name: com.test.rootreq, uid: 10131, allow: 1`。
  - 动态管理器列表仍为 `enabled: true`，包含官方 `com.sukisu.ultra` 与自定义 `com.sukisu.ultra.a8`。
  - 启动 `com.test.rootreq` 依然输出 `uid=0(root) ... context=u:r:ksu:s0 EXIT: 0`。
  - 重启后 `am_anr` 事件计数为 0，不再出现「system 进程无响应」。
- 注意：不要用非 root 用户/`adb push` 直接覆盖 `.allowlist` 导致属主变成 `shell:shell`；若手工改过，务必 `chown root:root`。正常情况下管理器开关即可自动持久化。

## 四、当前管理器验证

- 首页显示「工作中 / 版本 13000-6 / 2 超级用户 / 0 模块 / 管理器版本 camellian-susfs-v0.0.7 (41261-6) / 内核 4.4.23」，无「需要更新管理器」红条。
- 点 Shell / RootReqTest 详情页不再因 `getLongVersionCode` 崩溃；详情页显示 Android `8.0.0 (26)`。
- 按仓库规则提交（标签 `camellian-susfs-v0.0.7`，提交计数 4076）后重新构建安装最终版：`versionName=camellian-susfs-v0.0.7`、`versionCode=41261`、UID 仍为 10130，动态管理器条目仍有效；重装后管理器首页仍显示「工作中 / 2 超级用户」，`com.test.rootreq` 仍输出 `uid=0(root)...EXIT: 0`（截图 `checks/final_v007_mgr_home.png`、`checks/final_v007_rootreq.png`）。
- KPM、SUSFS 仍按内核配置未启用，不影响 root 与日常授权。

## 五、产物位置

| 文件 | 说明 |
| --- | --- |
| `/Users/x/rne-rebuild-flash/SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk` | **最终 v0.0.7 自定义管理器 APK**，11,002,540 B，SHA-256 `4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d`，已安装到手机验证 |
| `/Users/x/code/SukiSU-Ultra/manager/app/build/outputs/apk/release/SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk` | 同上，Gradle 输出路径（构建日志 `~/rne-rebuild-flash/manager-build/build-release7.log`） |
| `/Users/x/code/SukiSU-Ultra/manager/app/build/outputs/apk/release/SukiSU_A8_camellian-susfs-v0.0.6_41260-release.apk` | 含 `libksud.so` 的第一版验证 APK（6,461,070 → 11,002,540 B）；其 v0.0.7 才带正式版本号 |
| `/Users/x/rne-rebuild-flash/manager-build/ksud/libksud.so` | 从手机导出的 ksud 4.3.0-r2（uapi 6）副本 |
| `/Users/x/rne-rebuild-flash/checks/final_reboot_rootreq.png`、`final_v007_rootreq.png` | 重启后及最终版安装后 RootReqTest 显示 root 的截图 |
| `/Users/x/rne-rebuild-flash/checks/mgr_v2_toggle_off.png`、`final_v007_mgr_home.png` | 新版管理器 App Profile 页与最终版首页截图 |

## 六、待后续处理

- 自编管理器依赖动态管理器白名单：若卸载重装导致 UID 变化，需要重新执行 `ksud manager add com.sukisu.ultra.a8 781 fe8121f79c3dda5ca790ad11451aca673cf97fd6f7207db10a8cf65c49612957`（包先安装再 add）。
- 内核日志中的 `save_allow_list create file failed: -126` 只在 `.allowlist` 属主异常时出现；如需彻底消除历史 `ksu_cred` 打开异常，可在下次内核重编时把 `do_persistent_allow_list()` 改为基于当前 init 凭据 `prepare_creds()` 并 `setup_selinux(KERNEL_SU_CONTEXT, cred)` 后打开（本轮未重编内核，仅记录为后续优化）。
