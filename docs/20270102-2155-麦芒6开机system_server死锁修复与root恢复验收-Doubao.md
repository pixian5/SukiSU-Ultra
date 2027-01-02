# 麦芒 6（RNE-AL00）开机 system_server 卡死修复与 root 恢复验收

- 时间：2027-01-02 21:55（CST）
- 设备：HUAWEI 麦芒 6 `RNE-AL00`（hi6250 / Android 8.0.0 / 内核 `4.4.23`）
- 结论：**已恢复进入系统并连续两次重启验证通过**；root、动态管理器白名单、`.allowlist` 与 qtaguid 均正常。
- 当前运行内核：`kernel_sukisu_4.4.23-qtaguid-nofallback.img`（25,165,824 B，SHA-256 `a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6`），是在已知可启动的 qtaguid 基线内核（`5abcdad0...d3bce`）上**仅做 4 字节二进制修补**得到的应急恢复内核。
- 仓库源码已同步根治修复并升级版本到 `0.0.12`；正式修复版内核仍需在快速编译环境重编后再替换当前应急内核。

## 一、工厂重置后的 root 环境恢复

工厂数据重置清空了 `/data`，恢复后按以下步骤重新建立 root 环境：

1. 重装 `SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk`（包名 `com.sukisu.ultra.a8`，UID 10130，证书大小 781，SHA-256 `fe8121f7...9612957`）。
2. 发现重装后 A8 管理器提示「内核上未检测到 SukiSU 驱动程序 / 不支持」：原因是 `/data/adb/ksu/.dynamic_managers` 被工厂重置清空，而 A8 管理器不走内核内置官方证书校验，必须依赖动态管理器白名单。
3. 临时刷回**原厂内核**（`kernel_stock.img`，SHA-256 `a673eb2f...a056`），用备份的 GhostLock PoC 对原厂 B378 内核取得临时 root shell（完整运行成功输出 `[+] ROOT OK (uid=0)` 并自动清理，`RC=0`）。注意：GhostLock `-t` 不能用短 `timeout` 中途杀掉，否则设备会重启。
4. 通过 GhostLock 临时 root shell 写入：
   - `/data/adb/ksu/.dynamic_managers`：3280 B，`root:root 0644`，内容为 A8 单条白名单（`enabled: true`，cert_size 781，hash `fe8121f79c3dda5ca790ad11451aca673cf97fd6f7207db10a8cf65c49612957`，uid/appId 10130）。
   - `/data/adb/ksud`：替换为 `ksud 4.3.0-r2 (uapi: 6)`，6,102,016 B，`root:root 0755`。
5. 通过裸 fastboot 协议（`/tmp/fb_do.py`：`download` + `flash:kernel`）写回 qtaguid 基线内核 `5abcdad0...d3bce`，重启进入系统。
6. 在 A8 管理器「超级用户」列表把 `Shell (com.android.shell, uid 2000)` 从 `UMOUNT` 切到 `ROOT`。首次切换后 `/data/adb/ksu/.allowlist` 为 0 字节且 dmesg 有 `save_allow_list create file failed: -126`；再次开关一次后内核成功写回 792 B（`root:root 0644`），重启日志出现 `allowlist version: 4`、`load_allow_uid, name: com.android.shell, uid: 2000, allow: 1`，`su -c id` 返回 `uid=0(root) ... context=u:r:ksu:s0`。
7. 清理临时文件与调试用官方管理器，仅保留 `com.sukisu.ultra.a8`；`.dynamic_managers` 只保留 A8 一条。

## 二、重启后 system_server 卡死（F2FS 内联目录自死锁）

完成上述恢复后第一次正常 `reboot`，设备停在开机动画，`sys.boot_completed` 始终为空，但早期 adbd 已上线、`su -c id` 可用。`ps` 显示 `system_server` 处于 `D` 状态，`window` 服务不存在，`dusrg`/桌面均未启动。

内核 `khungtaskd` 在 60 秒报出的 `system_server` 栈（关键部分）：

```text
__lock_page
pagecache_get_page
__get_node_page
get_node_page
f2fs_getxattr
__f2fs_get_acl
f2fs_get_acl
get_acl
generic_permission
inode_permission
link_path_walk
kern_path
is_manager_apk
fb_actor
f2fs_fill_dentries
f2fs_read_inline_dir
f2fs_readdir
iterate_dir
fb_crown_by_signature
track_throne
ksu_track_throne_tw_func
task_work_run
do_notify_resume
```

根因：

- `track_throne()` 在开机早期由 `packages.list` 的 fsnotify 事件通过 `task_work` 在 `system_server` 上下文触发；因为官方包 `com.sukisu.ultra` 不在 `packages.list`，会调用签名回退 `fb_crown_by_signature()` 扫描 `/data/app`，寻找任意包名的官方签名管理器。
- 工厂重置后 `/data/app` 仅剩 A8 一个应用目录，目录体很小，F2FS 将其存为**内联目录**；`f2fs_read_inline_dir()` 在调用 `filldir` 回调（`fb_actor`）期间一直持有该目录的 inline-data node page 锁。
- `dynamic_sig_fallback.c` 的 `fb_actor()` 在 readdir 回调里直接调用了 `is_manager_apk(dirpath)`；`is_manager_apk()` 内部做路径查找，对同一目录调用 `f2fs_get_acl()` → `f2fs_getxattr()` → `get_node_page()` → `__lock_page()`，试图再次获取本线程已持有的同一个 page 锁，形成**自死锁**。
- 之前 `/data/app` 应用较多、目录不是内联目录时不会触发；工厂重置后只剩 A8，使该问题在每次重启时稳定复现（连续两次重启均卡死）。`khungtaskd` 只负责报警，处于 `D` 状态的自死锁线程无法被杀死；访问 `/data/app` 的任何命令也会被同一 page 锁阻塞。

## 三、修复方案

### 1. 源码根治修复（已入库）

修改 `kernel/extension/dynamic_sig_fallback.c` 与 `tools/rne-4.4-kpm-susfs/patches/hi6250-4.4.23-sukisu-kpm-susfs.patch`：

- `struct fb_dir_ctx` 去掉 `bool matched`，增加 `char candidate_path[DATA_PATH_LEN]`。
- `fb_actor()` 遇到 `base.apk` 时不再调用 `is_manager_apk()`，只把完整路径记录到 `ctx.candidate_path` 并返回 `FILLDIR_ACTOR_STOP`，确保 `iterate_dir()` 尽快返回释放目录锁。
- `fb_crown_by_signature()` 在 `iterate_dir()` 和 `filp_close()` 都返回之后，再对 `ctx.candidate_path` 调用 `is_manager_apk()`；验证通过后再由包目录名调用 `fb_crown_by_pkg()`。

验证：

- 在云主机的原始源码树上对更新后的完整补丁执行 `patch -p1 --dry-run`：`rc=0`，全部文件通过。
- 在云主机用 GCC 4.9 工具链编译包含该文件的 `drivers/kernelsu/ksu_main.o`（`CONFIG_KPM=y`、`CONFIG_KSU_SUSFS=y` 配置）：编译成功（exit 0），仅有既有无关告警。
- `tools/camellian-susfs/VERSION` 由 `0.0.11` 升到 `0.0.12`。

### 2. 真机应急恢复（当前手机运行的内核）

云主机只有 2 核，重新全量编译约需数小时（实测 107 秒只编 47 个编译单元），无法等待。因此对**已验证可启动的 qtaguid 基线镜像**做最小二进制修补：

1. 从 `/home/user/rne/artifacts/repro/rollback/kernel_sukisu_4.4.23-qtaguid.img` 解包出 gzip 压缩的裸 `Image`（39,462,016 B，SHA-256 `3e1faa7073e4306544c284aee60a11feae5c56eb1ee31facc8dcb0b5492678e`）。
2. 用 `vmlinux-to-elf` 从裸内核恢复符号表，定位 `ksu_sig_fallback_init` 位于虚拟地址 `0xffffff8009b776d8`（对应裸 Image 文件偏移 `0x1af76d8`）。
3. `ksu_sig_fallback_init()` 的原始机器码只做一件事：把 `fb_crown_by_signature` 注册进 `ksu_sig_fallback_register()`。把函数入口第一条指令 `stp x29, x30, [sp, #-16]!`（`a9bf7bfd`，小端字节 `fd 7b bf a9`）替换为 `ret`（`c0 03 5f d6`），整个函数直接返回，**不再注册签名回退回调**；`ksu_sig_fallback_key` 静态键保持关闭，`ksu_sig_fallback_run()` 自然返回 false，不再扫描 `/data/app`。
4. 修补后裸 Image 仅 4 字节不同，SHA-256 变为 `36fdc95a16254456089513dee669db3221f5d7490bb79e36ac97f63b7c028d22`。
5. 用 `tools/rne-4.4-kpm-susfs/scripts/pack_kernel_rne.py` 以原厂 `kernel_stock.img` 头封装为 `kernel_sukisu_4.4.23-qtaguid-nofallback.img`（25,165,824 B，SHA-256 `a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6`）。
6. 通过早期 adb root 通道（`su -c dd`，无需再进 fastboot）将镜像写入 `/dev/block/mmcblk0p30`（49152 扇区，写入前确认分区大小一致、手机端 `sha256sum` 一致；写入后回读手机端哈希一致），重启成功。

### 3. 应急内核的功能取舍

- 该应急内核**禁用了官方证书签名回退扫描**（`fb_crown_by_signature`）；`com.sukisu.ultra` 官方包管理器仍可走 `track_throne()` 的原生 `KSU_PACKAGE_NAME` 搜索路径，不受影响。
- 当前使用的自编管理器 `com.sukisu.ultra.a8` 使用非内置证书，本来就依赖 `/data/adb/ksu/.dynamic_managers` 动态白名单授权，不依赖签名回退（其证书哈希不在内核内置证书中，回退扫描也不会把它判为管理器）。实测禁用回退后 A8 管理器仍正常显示「工作中」。
- 因此这是安全的应急方案；正式修复版内核重编后应恢复签名回退，以保留「任意包名的官方签名管理器」能力。

## 四、恢复后验收（连续两次重启）

| 项目 | 结果 |
| --- | --- |
| 启动完成 | 两次重启均 `sys.boot_completed=1`、`init.svc.bootanim=stopped`，`system_server` 状态 `S` |
| 当前桌面 | `com.huawei.android.launcher/.unihome.UniHomeLauncher` 正常 resumed |
| 内核 | `4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027 aarch64`（banner 与实际分区哈希均为修补版 `a596708f...`） |
| Root | `su -c id` → `uid=0(root) gid=0(root) groups=0(root) context=u:r:ksu:s0` |
| ksud | `ksud 4.3.0-r2 (uapi: 6)` |
| 动态管理器白名单 | `ksud manager list`：`enabled: true`；`com.sukisu.ultra.a8 781 fe8121... 10130`；文件 3280 B |
| allowlist | `/data/adb/ksu/.allowlist` 792 B；dmesg `allowlist version: 4`、`load_allow_uid, name: com.android.shell, uid: 2000, allow: 1` |
| A8 管理器 | 首页显示「工作中 / 版本：13000-6 / 1 超级用户 / 0 模块 / camellian-susfs-v0.0.7 (41261-6)」，底部导航正常 |
| qtaguid | `net.qtaguid_enabled=1`；`/proc/net/xt_qtaguid/ctrl` 存在可读 |
| 内核日志 | 无 `blocked for more`、无 `save_allow_list create file failed`、无 `sig_fallback` 扫描记录 |
| ANR | `logcat -b events` 中 `am_anr` 计数为 0 |
| Bootloader | `ro.boot.flash.locked=0`，`verifiedbootstate=ORANGE` |
| 基础服务快照 | `phone`/`phone_huawei`/`wifi`/`camera`/`media.audio` 等服务存在；`wlan0` 存在；电池 `level=100%`、`health=2`、`temperature=200`；`gsm.sim.state=READY,ABSENT`（未插入 SIM 卡）；仅安装 `com.sukisu.ultra.a8` |
| 手机清理 | 已删除 `/data/local/tmp/kernel_fix.img` 与回读文件 |

注：相机、蓝牙、音频、实际 Wi-Fi 联网与 SIM 通话等硬件功能只确认了服务/属性存在，未做交互式实测，仍列入待办。

## 五、本轮文件与校验值

| 文件 | 大小（字节） | SHA-256 | 说明 |
| --- | ---: | --- | --- |
| `/Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-qtaguid-nofallback.img` | 25,165,824 | `a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6` | **当前手机运行内核**（qtaguid 基线 4 字节修补版，禁用签名回退扫描） |
| 从该镜像解压出的裸 Image | 39,462,016 | `36fdc95a16254456089513dee669db3221f5d7490bb79e36ac97f63b7c028d22` | 修补后裸 Image，仅偏移 `0x1af76d8` 处 4 字节不同 |
| qtaguid 基线原版（回退件） | 25,165,824 | `5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce` | 已知可启动但重启会触发本死锁的原版基线 |
| 原厂 `kernel_stock.img` | 25,165,824 | `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056` | 最终原厂回退件 |
| A8 管理器 APK | 11,002,540 | `4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d` | `camellian-susfs-v0.0.7`（41261） |
| 动态白名单当前导出 | 3280 | `c4154217f27a31d587215c3b9399115b660fd663b4524d8cc77c981cf6a1380f` | `/Users/x/rne-rebuild-flash/dynamic_managers_current.bin`（仅 A8 一条） |

云主机侧副本：`/home/user/rne/fix-out/kernel_sukisu_4.4.23-qtaguid-nofallback.img`（同哈希）；裸修补 Image 在 `/tmp/qtaguid-fix.Image`。CDN 临时副本：<https://aka.doubaocdn.com/s/t18tuQvb78>。

## 六、注意事项 / 遗留

1. **不要在未确认前把 `preflight_rne.sh` 直接用于当前机器**：该脚本硬门禁要求当前 kernel 备份哈希等于 `5abcdad0...`，现在手机实际是 `a596708f...`；脚本会按设计拒绝，属于预期保护，不是故障。后续应把新应急镜像纳入清单并更新门禁匹配。
2. `postflash_check_rne.sh` 默认 banner 期望是 `Sat Jan 2 13:47:57 +08 2027`（kpm-susfs），对当前 `Jan 1 22:46:35 CST 2027` 基线不适用，需显式覆盖 `EXPECT_BANNER` 或置空。
3. 当前应急内核禁用了签名回退扫描；待快速编译环境可用时，用仓库已修复的源码重编正式 qtaguid 基线（KPM/SUSFS/模块签名关闭、qtaguid/Bastet 开启），验证后替换。
4. `kpm-susfs` 真机启动失败根因仍未定位，未定位前不要再次刷入。
5. A8 管理器超级用户列表里仍残留一条已卸载官方管理器 `SukiSU / com.sukisu.ultra` 的展示行；实际授权只有 Shell 为 ROOT，不影响使用。
6. 在禁用 `CONFIG_KSU_SUSFS` 的基线配置下重新编译时，`pkg_observer.c` 的 `susfs_parse_priority_app_strings()` 空桩定义在调用点之后，会触发 `-Werror=implicit-function-declaration`；下次正式重编基线内核时需在调用前补前向声明（本轮未改该文件）。
