# SukiSU Ultra（camellia 适配分支）

本仓库是 [SukiSU-Ultra/SukiSU-Ultra](https://github.com/SukiSU-Ultra/SukiSU-Ultra) 的分叉，由 `pixian5` 维护。当前主要工作不是改动项目本体，而是把 SukiSU Ultra 移植到 **红米 Note 10 5G（代号 camellia，联发科 4.14 非 GKI 内核）**，并完整记录设备核对、内核编译、镜像打包、刷机与回退过程。

- `origin`：`https://github.com/pixian5/SukiSU-Ultra`（可写分叉）
- `upstream`：`https://github.com/SukiSU-Ultra/SukiSU-Ultra`（只读上游）
- 项目本体说明：[docs/README.md](docs/README.md)（English） / [docs/zh/README.md](docs/zh/README.md)（简体中文）

## 【当前开发进度】

> 2027-01-03 01:59 更新（麦芒 6 回锁 bootloader 成功）：原厂 `kernel_stock.img`（`a673eb2f...`）已写入并确认启动原厂内核 `4.4.23+ #1 ... Wed Nov 9 18:08:35 CST 2022`。通过裸 fastboot 发送 `oem relock` 并屏幕确认后，手机自动清除数据重启；验收 `ro.boot.flash.locked=1`、`ro.boot.verifiedbootstate=GREEN`、`ro.boot.vbmeta.device_state=locked`、`ro.userlock=relocked`、`sys.boot_completed=1`，`su`/`/data/adb`/SukiSU 包均不存在。此前 `kpm-susfs-sigfix.img`（`bbd3bcec...`）手动重启后仍无 ADB/USB 枚举，确认为早期启动失败，根因待定位；当前手机已回到已回锁的原厂状态。详见 [回锁记录](docs/20270103-0159-麦芒6回锁bootloader成功-Doubao.md)、[当前开发进度](docs/20270103-0159-当前开发进度-Doubao.md)、[下一步待实现](docs/20270103-0159-下一步待实现-Doubao.md)。

> 2027-01-03 00:38 更新（麦芒 6 补丁门禁缓存修复与回归）：新增独立门禁，每次构建（包括 `.repro_ready` 缓存）均检查 `.rej/.orig` 遍历状态、`ksu_sig_fallback_init/exit`、`candidate_path`，并要求缓存补丁 SHA-256 指纹与当前补丁一致；旧缓存缺指纹/不一致时明确要求删除 `WORK/src` 重建。门禁行为测试总计 `PASS=32 FAIL=0`。同时明确上一轮候选由 DevStation aarch64 openEuler 系统 GCC 12.3.1 手动 `make` 构建（banner `#2 ... Sat Jan 2 23:38:26 CST 2027`，host `dedeac14b90c49968c603f0e4965889a`），不同于默认 GCC 4.9/KBUILD 条件，不能宣称默认脚本复现该 hash；函数实测行号为 257/262，`VERSION` 升至 `0.0.19`。候选仍未刷入、未真机验证，旧 `aefdb584...` 继续禁刷。详见 [本轮记录](docs/20270103-0038-麦芒6补丁门禁缓存修复与复核-Codex.md)、[当前开发进度](docs/20270103-0038-当前开发进度-Codex.md)、[下一步待实现](docs/20270103-0038-下一步待实现-Codex.md)。

> 2027-01-02 23:58 更新（麦芒 6 kpm-susfs 配置修正版重编与产物取回）：在华为云 DevStation 8 核 aarch64 容器用修正后的 `final.config`（`CONFIG_MODULE_SIG` 与 `CONFIG_SYSTEM_DATA_VERIFICATION` 关闭）完成 hi6250 4.4.23 内核 `Image` 编译、KernelPatch 注入与 `kernel` 分区镜像打包，banner `Sat Jan 2 23:38:26 CST 2027`，`kptools -l` 确认 `patched=true`。新候选 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`（25,165,824 B，SHA-256 `bbd3bcec9b7faec57d4705753077db429b307c209fa3622b8547713f6cdbb498`；裸 Image `a975b6ea...`，Image-kp `7054f7fb...`）已取回 `/Users/x/rne-rebuild-flash/` 并完成本地哈希校验。**本轮未重启、未关机、未刷入手机**；新候选尚未验证，旧 `aefdb584...` 镜像继续禁刷。`VERSION` 升至 `0.0.17`。详见 [重编记录](docs/20270102-2358-麦芒6kpm-susfs配置修正版重编与产物取回-Doubao.md)、[当前开发进度](docs/20270102-2358-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2358-下一步待实现-Doubao.md)。

> 2027-01-02 23:05 更新（麦芒 6 kpm-susfs 启动失败静态审计与配置修正）：对比手机 `/proc/config.gz` 与 `tools/rne-4.4-kpm-susfs/config/final.config`，发现已失败的 kpm-susfs 镜像开启了 `CONFIG_MODULE_SIG=y/FORCE/ALL`、`CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"` 与 `CONFIG_SYSTEM_DATA_VERIFICATION=y`，而当前可启动正式修复版基线均关闭；云主机产物内嵌的是 `rne-local-build` 本地占位 PEM 证书，配合 `MODULE_SIG_FORCE=y` 会拒绝 stock vendor 模块。已将 `final.config` 对齐关闭两项并在 `build_kernel.sh` 增加配置硬门禁，shell 回归增至 `PASS=22 FAIL=0`，`VERSION` 升至 `0.0.16`。该差异是已证实构建缺陷，但尚不能证明是 kpm-susfs 启动早期失败的唯一根因（当前基线 `pn547.ko` 也 CRC 不匹配但可启动）；未重新编译/刷入 kpm-susfs，旧 `aefdb584...` 镜像继续禁刷。详见 [审计记录](docs/20270102-2305-麦芒6kpm-susfs启动失败静态审计与配置修正-Doubao.md)、[当前开发进度](docs/20270102-2305-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2305-下一步待实现-Doubao.md)。

> 2027-01-02 22:55 更新（麦芒 6 硬件只读巡检脚本与真机结果）：新增 `tools/rne-4.4-kpm-susfs/scripts/hardware_check_rne.sh`，只读检查相机枚举、蓝牙服务、AudioService/音频流、Wi-Fi 连接与 VALIDATED、qtaguid 流量计数、SIM 与电池；真机输出 `HARDWARE_CHECK_OK`（`FAIL=0 WARN=4`），报告 `/Users/x/rne-rebuild-flash/hardware_20270102-225511.txt`。已确认 2 个摄像头设备（前/后）与华为相机包、蓝牙服务与系统包、`STREAM_MUSIC`/`STREAM_VOICE_CALL` 可读、Wi-Fi 已连 `wlan0` 且有 IPv4/IPv6/默认路由/VALIDATED、qtaguid 启用且 wlan0 有非零统计、电池 100%；WARN 为实际拍照、蓝牙配对/输出、扬声器出声与 SIM 未插（`READY,ABSENT`）的人工项。`VERSION` 升至 `0.0.15`。详见 [本轮记录](docs/20270102-2255-麦芒6硬件只读巡检脚本与真机结果-Doubao.md)、[当前开发进度](docs/20270102-2255-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2255-下一步待实现-Doubao.md)。

> 2027-01-02 22:49 更新（麦芒 6 裸 fastboot 恢复脚本固化与真机验证）：新增 `tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py`，用 pyusb 原始协议 `download:<size>` + `flash:kernel` 恢复 `kernel` 分区，强制 24 MiB 与 SHA-256 校验、内置 `fixedsrc`/`emergency`/`stock` 白名单、默认写完不自动重启；真机进入 fastboot 后实测 `probe` 得到 `max_download_size=471859200`（真实响应为十进制 `OKAY471859200\x00`，已兼容），`recover --target fixedsrc --reboot` 完成刷写并正常启动，`mmcblk0p30` 回读仍为 `7d8ac540...`，第三次启动验收通过。新增 10 项 Python 离线测试全过（原 21 项 shell mock 回归仍全过），项目根目录 `.venv` 安装 pyusb 1.3.1 并加入 `.gitignore`，`VERSION` 升至 `0.0.14`。详见 [本轮记录](docs/20270102-2249-麦芒6裸fastboot恢复脚本固化与真机验证-Doubao.md)、[当前开发进度](docs/20270102-2249-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2249-下一步待实现-Doubao.md)。

> 2027-01-02 22:40 更新（麦芒 6 正式修复版内核华为云编译、刷入与两次重启验收）：在华为云 AI 开发者空间（DevStation）8 核容器用修复后的源码完整编译并打包成功（`BUILD_OK rc=0 time=264s`），产出 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（25,165,824 B，SHA-256 `7d8ac540...`；裸 Image `e84ed3df...`，banner `Sat Jan 2 22:34:40 CST 2027`）。已备份当前应急内核并刷入 `mmcblk0p30`，回读哈希一致；连续两次重启均在约 46–48 秒完成开机，`sys.boot_completed=1`、`system_server` 正常、`net.qtaguid_enabled=1`、`su -c id` root、A8 动态管理器启用，dmesg 出现 `sig_fallback: registered` 与签名校验失败日志（证明修复后的回退扫描实际执行且不再死锁），`boot_anr_count=0`。同步更新 `preflight_rne.sh`（门禁改为正式修复版 `7d8ac540...` / 应急版 `a596708f...`）、`postflash_check_rne.sh`（默认 banner 22:34:40、非 SUSFS 基线只告警）、修复 macOS Bash 3.2 中文标点解析，mock 回归 `PASS=21 FAIL=0`，`VERSION` 升至 `0.0.13`；真机预检 `PREFLIGHT_OK`、验收 `POSTFLASH_OK`。详见 [本轮记录](docs/20270102-2240-麦芒6正式修复版内核华为云编译刷入验收-Doubao.md)、[当前开发进度](docs/20270102-2240-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2240-下一步待实现-Doubao.md)。

> 2027-01-02 21:55 更新（麦芒 6 开机死锁修复与 root 恢复）：完成工厂重置后的 root 环境恢复（A8 管理器 + `.dynamic_managers` 单条白名单 + `ksud 4.3.0-r2` + Shell 授权 792 B），并在下一次重启时定位到新死锁：`dynamic_sig_fallback.c` 的 `fb_actor` 在 F2FS 内联目录 `readdir` 回调内调用 `is_manager_apk()`，嵌套路径查找重入同一 page 锁导致 `system_server` 卡死。仓库源码与完整构建补丁已修复（退出 `iterate_dir()` 后再校验候选 APK），补丁 dry-run 与 `ksu_main.o` 编译通过，`VERSION` 升到 `0.0.12`。因云主机 2 核全量编译过慢，对已知可启动 qtaguid 基线内核做 4 字节二进制修补（禁用签名回退扫描），产出 `kernel_sukisu_4.4.23-qtaguid-nofallback.img`（SHA-256 `a596708f...e9b2c6`）并写入 `mmcblk0p30`，连续两次重启验收通过：`sys.boot_completed=1`、`system_server` 正常、`su -c id` root、A8 管理器「工作中 / 版本 13000-6 / 1 超级用户」、动态白名单与 `.allowlist` 跨重启保持、`net.qtaguid_enabled=1`、`am_anr=0`。应急内核禁用官方签名回退扫描，待快速环境重编正式修复版替换。详见 [本轮记录](docs/20270102-2155-麦芒6开机system_server死锁修复与root恢复验收-Doubao.md)、[当前开发进度](docs/20270102-2155-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2155-下一步待实现-Doubao.md)。

> 2027-01-02 21:02 更新（麦芒 6 真机刷机与恢复）：已按授权真机刷入 `kernel_sukisu_4.4.23-kpm-susfs.img` 并回读哈希一致，但新内核启动早期失败（无 USB/ADB，进入 eRecovery），工厂数据重置无效。随后通过音量下 + 电源进入 fastboot，在 Mac 上用 `pyusb` 直接发送原始 fastboot `download` + `flash:kernel`（绕过 AOSP fastboot 被受限 LK 的 getvar 卡住的问题），写回 `5abcdad0...d3bce` qtaguid 基线内核并重启成功进入系统。恢复后验收：`sys.boot_completed=1`、`RNE-AL00 8.0.0.378(C00)`、`flash.locked=0`/`ORANGE`、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 存在、内核 `4.4.23 #3 ... Jan 1 22:46:35 CST 2027`。工厂重置清空了 `/data`、SukiSU 管理器和 USB 调试授权，ADB 已重新连接。新内核根因待排查。详见 [本轮记录](docs/20270102-2102-麦芒6kpm-susfs内核启动失败与裸fastboot恢复-Doubao.md)、[当前开发进度](docs/20270102-2102-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-2102-下一步待实现-Doubao.md)。

> 2027-01-02 19:44 更新（麦芒 6 刷机脚本门禁加固）：在云主机用 Codex CLI 对 `tools/rne-4.4-kpm-susfs/` 完成只读审查并让它实施优化：flash/preflight 增加 kernel 分区路径严格等于 `/dev/block/mmcblk0p30` 的硬校验；preflight 将 qtaguid 属性/ctrl 节点/备份哈希等于 qtaguid 基线改为硬门禁；postflash `--with-hello` 检查 load/unload 返回码并复查卸载后列表；回滚文档删除手动 `dd` 写入/重启路径；补 mock 故障注入用例并修复 Linux 云主机 `stat` 兼容问题。回归测试 20 项全部通过（`PASS=20 FAIL=0`），`VERSION` 升到 `0.0.11`，`SHA256SUMS` 已同步。**本轮未连接手机、未刷机、未写手机分区**。详见 [本轮记录](docs/20270102-1944-麦芒6刷机脚本门禁加固与Codex审查修复-Doubao.md)、[当前开发进度](docs/20270102-1944-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-1944-下一步待实现-Doubao.md)。

> 2027-01-02 18:15 更新（麦芒 6 刷机前只读预检与准备）：新增 `preflight_rne.sh`（刷前只读检查 + 流式备份当前 kernel，输出 `PREFLIGHT_OK/FAIL`）与 `postflash_check_rne.sh`（刷后只读验收，`--with-hello` 可加载/卸载 `hello.kpm`）；`flash_kernel_rne.sh` 新增 `adb_root` 启用拦截；`verify.sh` 兼容 macOS 无 kptools；新增 mock adb 回归测试 11 项全部通过（`PASS=11 FAIL=0`）。本地生成 `/Users/x/rne-rebuild-flash/刷机执行单.md`、`SHA256SUMS-rne-flash.txt`、`apk-info.txt`，恢复工具包 83 个文件校验通过；Instabox Android 8 虚拟机补充点击不闪退但仍显示 Unsupported，无法验证驱动；云主机后台全量续编仍在进行。**本轮未刷手机、未写手机分区**；需用户连接手机授权后先跑 `preflight_rne.sh`。详见 [本轮记录](docs/20270102-1815-麦芒6刷机前只读预检验收脚本与执行清单-Doubao.md)、[当前开发进度](docs/20270102-1815-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-1815-下一步待实现-Doubao.md)。

> 2027-01-02 17:40 更新（麦芒 6 4.4 KPM/SUSFS 内核加固与 Android 8 虚拟机测试）：完成 KernelPatch 4.4 初始化加固（4.4 仅保留 KPM 超级调用通道，跳过会 hook 到 `copy_process.isra.62.part.63` 等拆分符号的 KP 可选初始化），重新注入打包 `kernel_sukisu_4.4.23-kpm-susfs.img`（25,165,824 B，SHA-256 `aefdb584...f44b59f2`，`verify.sh` 静态校验通过），并整理可复现构建包 `tools/rne-4.4-kpm-susfs/`（完整源码补丁、KP 兼容补丁、配置、一键构建/校验/安全刷写脚本、KPM 测试模块与 rollback 清单）。2027-01-02 17:40 复现包已同步 `tools/rne-4.4-kpm-susfs/`，`SHA256SUMS` 25 个文件校验通过；固定 kpimg 时间宏与 `KBUILD_BUILD_*` 后，用已有裸 `Image`（`e9c681...`）执行步骤 5–7 重建出逐字节一致的 `Image-kp`（`135ea...`）和 kernel 镜像（`aefdb584...`）；从零全量编译受云主机执行窗口限制未跑完（到 kernel/mm，171 个 `.o`，支持 `RESUME=1` 续编）。 在 Instabox 沙箱安装 Android-x86 64-bit 8.1-r6（API 27）虚拟机并完成测试：Android-x86 8.1-r6（API 27）已成功启动并连上 adb；安装 `com.sukisu.ultra.a8`（v0.0.7）后启动管理器，弹出内置 Superuser 授权、允许后主界面正常显示，无闪退；因虚拟机内核无 SukiSU 驱动，界面显示 Unsupported，root/KPM/SUSFS/App 详情页等驱动相关功能未在 VM 验证。 **本轮未刷手机**；新镜像仍需用户授权后按 `rollback/README.md` 刷入真机验证 KPM/SUSFS。详见 [本轮记录](docs/20270102-1630-麦芒6KPM-SUSFS复现包与Android8虚拟机测试-Doubao.md)、[当前开发进度](docs/20270102-1630-当前开发进度-Doubao.md)、[下一步待实现](docs/20270102-1630-下一步待实现-Doubao.md)。

> 2027-01-02 00:06 更新（麦芒 6 Android 8 管理器修复落地）：自编管理器补齐缺失的 `arm64-v8a/libksud.so`（ksud 4.3.0-r2 / uapi 6）后，App Profile 页切换「超级用户」不再报「更新 App Profile 失败」；测试 App `com.test.rootreq` 在管理器手动开启开关后 `su -c id` 输出 `uid=0(root) ... context=u:r:ksu:s0`，授权记录写入 `/data/adb/ksu/.allowlist` 并连续跨两次重启生效，开机 `am_anr` 为 0。注意本分支无自动授权弹窗，需在管理器「超级用户」列表手动授权（未授权 App 执行 `/system/bin/su` 仍返回 ENOENT）。详见 [本轮修复记录](docs/20270102-0006-麦芒6Android8管理器兼容修复与普通App授权走通-Doubao.md)、[当前开发进度](docs/20270102-0006-当前开发进度-Doubao.md)。

真机 root **已可用并验证通过**：自编 4.14 内核刷入 `boot_b` 后正常开机，管理器显示「工作中」，授权成功；12 个分区只读备份与精确回退件均已就位。

另一台设备麦芒 6（RNE-AL00，hi6250 / 4.4.23 / Android 8）也已切换为 SukiSU-Ultra：恢复出厂清掉旧 `/data` 后自编内核正常开机，官方签名旧版管理器 v4.2.1 (40994) 显示「工作中」、root 生效；v4.3.0-r2 与 Nova 在 Android 8 会崩、v4.2.1 的 App 详情页/授权弹窗也不可用（`getLongVersionCode`、`getAliveUsers`），普通 App 授权还没走通，详见 [麦芒 6 成功记录](docs/20270101-0216-麦芒6RNE-AL00刷入SukiSU-Ultra成功与Android8管理兼容问题-Doubao.md)。

> 2027-01-01 晚更新：华为云编译的新 `4.4.23` SukiSU-Ultra `builtin` 内核已刷入并完成详细验收：普通 adb shell（uid 2000、`LD_PRELOAD` 为空）、`su -c id`（uid 0、`u:r:ksu:s0`）、`ksud 4.3.0-r2`、无 Magisk 残留均通过；管理器因开机扫描 APK 失败一度显示「不支持」（证书哈希其实一致），已用 `/data/adb/ksu/.dynamic_managers`（`ksud manager add com.sukisu.ultra 860 947ae944...` + `set-enabled true`）绕过，重启后仍显示「工作中 / 版本 13000-6 / 1 超级用户 / 0 模块」。**后续复核定位**：每次重启的「system 进程无响应」是自编内核配置缺 `CONFIG_NETFILTER_XT_MATCH_QTAGUID`/`CONFIG_HW_QTAGUID_PID`（`net.qtaguid_enabled=0`、无 `/proc/net/xt_qtaguid`，NetworkPolicyManager 的 30 秒 `initCompleteSignal.await` 被 ANR；Magisk 用原厂内核自带 QTAGUID 所以没有此问题；新内核还缺相机/充电等 49 项原厂配置，需按原厂 `device_kernel.config` 重编修复）；实测 v4.2.1 点 Shell 详情页即 `getLongVersionCode` 闪退，普通 App 执行 `/system/bin/su` 报 ENOENT 且无授权弹窗，第三方 App root 授权暂不可用；KPM/SUSFS 未启用不影响基本 root，仅少 KPM 与 SUSFS 增强隐藏；模块与相机/蓝牙/移动网络等未测。详见 [详细验收记录](docs/20270101-2058-麦芒6新内核详细功能验收与动态管理器授权修复-Doubao.md)。另：此前 `adb_root` 事故已通过安全模式恢复，回锁方案和恢复工具包未改动（仍 `flash.locked=0`）；再解锁材料仍在 `~/rne-al00-recovery-kit/` 及本机/S3 加密归档中。详见 [事故复盘](docs/20270101-1100-麦芒6adb_root特性致adb-shell失效事故复盘与安全变更流程-Doubao.md)、[回锁方案](docs/20270101-1110-麦芒6RNE-AL00回锁bootloader方案-Doubao.md)、[恢复工具包备份固化](docs/20270101-1120-麦芒6解锁恢复工具包备份固化-Doubao.md)。

> 2027-01-01 22:52 更新：QTAGUID 修复内核已在华为云临时容器中完整编出（`BUILD_OK rc=0`，272 秒），配置含 `CONFIG_NETFILTER_XT_MATCH_QTAGUID=y`、`CONFIG_NETFILTER_XT_MATCH_QUOTA2=y`、`CONFIG_HW_QTAGUID_PID=y`；打包镜像 `kernel_sukisu_4.4.23-qtaguid.img` 为 25,165,824 字节，SHA-256 `5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce`，已导出到本机 `/Users/x/rne-rebuild-flash/` 和豆包 CDN。详细修复项（缺 `xt_qtaguid_print.h`、bastet 占位函数重复定义、susfs 空桩、DDEBUG、关闭签名密钥环）与校验值见 [编译成功记录](docs/20270101-2252-麦芒6QTAGUID内核华为云编译成功-Doubao.md)。**22:57 已按预检→备份旧内核→写入→回读校验→重启流程刷入新内核并验收**：旧内核备份为 `kernel_before_qtaguid.img`（SHA-256 `0fcae7f2...`）；重启后新内核 `4.4.23 #3 PREEMPT Fri Jan 1 22:46:35 CST 2027` 正常开机，`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 与 stats 恢复、无 `am_anr`/“system 进程无响应”、管理器显示「工作中」、root 正常。详见 [刷机与开机验收记录](docs/20270101-2259-麦芒6QTAGUID修复内核刷入与开机验收-Doubao.md)。

本轮（2026-11-08 起）做了九件事：

1. 把两处关键授权修复固化进仓库（厂商内核 `kernel/reboot.c` 钩子、模块侧 `dispatch.c` 默认 profile 回退），并接入 `integrate.py` 第 8、9 步；
2. **把 SuSFS 接入 4.14 内核并完整编译通过**：上游 v1.5.5 的 4.14 原生核心 + 自写 v2.3.0 ABI 翻译层。这在 [tools/camellian-susfs](tools/camellian-susfs/) 里，配套一键接入与校验脚本。
3. **用出厂配置 + LTO/CFI 打出可刷镜像**：`dist/boot-sukisu-susfs-lto-stockdtb.img`，67,108,864 字节，MD5 `322fd6381c8b6d546b0298fbd1b7736f`，10/10 结构校验通过。内核 `4.14.186-perf-gf4e416aea-dirty`，52 个 susfs 符号，版本串 `v2.3.0`。已发布到 [Release camellian-susfs-v0.0.4](https://github.com/pixian5/SukiSU-Ultra/releases/tag/camellian-susfs-v0.0.4)（pre-release，含 SHA256SUMS）。
4. **按交接文档改用 vanilla SuSFS 1.4.2 重编**：执行中发现交接文档的关键判断有误（1.4.2 不含 SukiSU 扩展 UAPI），因此在其核心上自研 4.14 兼容层。新镜像 67,108,864 字节，MD5 `95352fe103f84e1fe07e4d5a2633d461`，12/12 结构校验通过，311 个 `ksu_`/`susfs_` 符号，版本串 `1.4.2` / `NON-GKI`。已发布到 [Release camellian-susfs-v0.0.5](https://github.com/pixian5/SukiSU-Ultra/releases/tag/camellian-susfs-v0.0.5)（pre-release，含 SHA256SUMS），详见 [编译完成记录](docs/20261108-0350-SuSFS隐藏方案编译完成记录-Kimi-K3.md)。
5. **阶段 1：把四条「假支持」命令改成明确不支持**（v2.3.0 路线）：`sus_path_loop`、`sus_map`、`avc_log_spoofing`、`priority_uid_filter` 在 ABI 层直接返回 `-EOPNOTSUPP`，`sus_map` 撤出特性列表。新镜像 67,108,864 字节，MD5 `3248b6a178b2aa91e423d95feab292ad`，10/10 结构校验通过，53 个 susfs 符号，版本串 `v2.3.0`。已发布到 [Release camellian-susfs-v0.0.6](https://github.com/pixian5/SukiSU-Ultra/releases/tag/camellian-susfs-v0.0.6)（pre-release，含 SHA256SUMS）。

6. **修复错误、统一镜像来源并合并并行版本**：另一台并行工作的云电脑先发布了 v0.0.6（在接口层把四条空壳命令改成明确报错，方式比在命令分发处拒绝更贴合用户态协议），本机把它定为主线并补齐 GitCode 资产、刷后判据与来源说明；同时逐份实测更正发布说明里写反的小米模块配置、更正交接文档、补齐真机验证清单、把厂商内核树与 SukiSU 树的全部源码改动导出成补丁入库、归档两份来路不明的镜像。本机另编译了一份「关掉全量符号暴露开关」的实验变体，**仅存档，不作为刷机候选**。详见 [修复与重编译记录](docs/20261108-0428-SuSFS错误修复与v0.0.6重编译-Claude-Opus-6.md)。

7. **v0.0.5 源码结案、公开实现编译验证与挂载兼容层补齐**：确认那份私有兼容层不可恢复后，把公开的 4.14 扩展接口实现固化入库并附不依赖任何特定机器的重建任务书；随后更正「缺 7 个符号」的误判（实际只缺 2 个），从公开内核树取回两个挂载编号函数的真实实现写成 `mnt_compat.c`，验证脚本改为「先单文件、后全量」两段式；按规则把 `tools/camellian-susfs/VERSION` 升到 `0.0.7`（只代表工具包迭代，不替换主线 v0.0.6）。详见 [结案报告](docs/20261108-0930-v0.0.5源码缺失结案与公开替代实现-Claude-Opus-6.md)、[编译验证（含更正）](docs/20261108-1022-公开4.14扩展接口编译验证-Claude-Opus-6.md)、[本轮记录](docs/20261108-1125-挂载兼容层补齐与完整内核编译-Claude-Opus-6.md)。

8. **定位 Google Play 崩溃弹窗（2026-11-15，只读）**：崩溃进程是 Google 服务的完整性检测沙盒 `com.google.android.gms.unstable`，报错为 `android.os.Build` 里找不到指定字段而直接 abort；堆栈指向 PlayIntegrityFix 模块，Play 商店 17:21 自动更新后崩溃变密集。结论是模块按旧字段偏移写系统身份信息导致，**与内核、SukiSU、SuSFS 无关**，不要为此重刷内核。详见 [定位报告](docs/20261115-1808-GooglePlay崩溃弹窗定位-Claude-Opus-6.md)。

9. **定位 root 授权自动消失（2026-11-19，已实测定位并修复）**：借临时 Shell 授权只读读到真实授权文件，确认是**授权记录的包名为空**——内核按已安装清单清理时要求「uid + 包名」精确匹配，空包名永远匹配不上，所以每次安装/更新应用就把授权删掉（`com.rosan.installer.x` 本身就是安装器）。根因是 11-07 默认配置修复的回归：内核返回的默认配置不带包名，JNI 覆盖了调用方传入的包名，管理器再把空包名写回。已改 JNI 补回包名、内核清理跳过空包名，版本升到 `0.0.8`；需重编管理器 / 内核才生效。详见 [实测报告](docs/20261119-2005-授权被清空的真实原因与修复-Claude-Opus-6.md)。

> 注意：所有 SuSFS 镜像**尚未在真机上验证**；刷机需你明确授权并执行，回退件 `boot_b-before.img` 仍在。
> **镜像来源**：只认 GitHub Release 资产 + 校验值。对象存储里 `camellian/boot-sukisu-susfs-lto-stockdtb.img` 这个固定名字在 11 月 8 日凌晨被多台并行云电脑覆盖过多次，**不要按这个名字取「最新」**，见 `backup/camellian/SOURCES.txt`。

详细进度：[docs/20261108-0101-当前开发进度-DeepSeek-V4.1-Flash.md](docs/20261108-0101-当前开发进度-DeepSeek-V4.1-Flash.md)、[SUSFS 移植与验证报告](docs/20261108-0210-SUSFS-v2.3.0移植与编译验证-DeepSeek-V4.1-Flash.md)、[可刷镜像构建与产物](docs/20261108-0250-SUSFS可刷镜像构建与产物-DeepSeek-V4.1-Flash.md)

## 【下一步待实现】

> 2027-01-03 01:59 更新：麦芒 6 已回锁 bootloader 并运行原厂内核，`flash.locked=1`、`verifiedbootstate=GREEN`、`userlock=relocked`，`su`/`/data/adb`/SukiSU 残留均已清空。后续保持原厂回锁状态；如再继续 SukiSU/KPM/SUSFS 开发，需先用同一解锁码重新解锁（会清数据），并对 `bbd3bcec...` 候选早期启动失败做串口/pstore 或最小化二分定位，不要盲刷。详见 [下一步待实现](docs/20270103-0159-下一步待实现-Doubao.md)。

> 2027-01-03 00:38 更新：本轮只修复源码缓存补丁门禁并完成离线回归（`PASS=32 FAIL=0`），未触碰候选镜像或设备；候选构建使用手动 GCC 12.3.1，与仓库默认 GCC 4.9 构建条件不同且缺少完整历史 argv/环境记录，因此不能由默认脚本直接宣称复现候选 SHA-256。后续优先补齐可审计的候选构建环境/命令记录或另行产出明确标注条件的新构建，再由用户决定是否进行设备验证。详见 [下一步记录](docs/20270103-0038-下一步待实现-Codex.md)。

> 2027-01-03 00:17 更新：kpm-susfs 补丁 hunk 截断已修复并加入构建完整性门禁（`PASS=23 FAIL=0`），上一轮候选 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`（`bbd3bcec...`）静态校验通过但尚未刷入验证；下一步由用户决定是否在安全窗口按既有流程真机验证，或先在 DevStation 用干净源码树复跑一次完整 `build_kernel.sh` 确认一键复现。详见 [下一步待实现](docs/20270103-0017-下一步待实现-Doubao.md)。

> 2027-01-02 23:58 更新：kpm-susfs 配置修正版候选已编出并取回本机（`kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`，`bbd3bcec...`），**尚未刷入验证**；下一步由用户决定是否在安全窗口按既有备份/预检/回滚流程验证，同时复核容器补丁应用漏 `ksu_sig_fallback_init/exit` 定义的问题以保证一键复现；若新候选仍失败，转串口/pstore 或二分构建定位根因。旧 `aefdb584...` 继续禁刷。详见 [下一步待实现](docs/20270102-2358-下一步待实现-Doubao.md)。

> 2027-01-02 23:05 更新：已定位 kpm-susfs 配置与可启动基线的模块签名差异并修正配置/加硬门禁（`VERSION 0.0.16`）。下一步在快速环境用修正配置重编 kpm-susfs 候选，并继续做根因二分/日志定位；旧 `aefdb584...` 镜像禁刷。用户已确认硬件人工项「这些都可以」。详见 [下一步待实现](docs/20270102-2305-下一步待实现-Doubao.md)。

> 2027-01-02 22:55 更新：硬件只读巡检脚本已完成并在真机通过（`FAIL=0 WARN=4`）。下一步由人工完成相机成片、蓝牙配对、扬声器出声和插卡蜂窝验证，继续排查 `kpm-susfs` 启动失败根因并清理 A8 列表残留行。详见 [下一步待实现](docs/20270102-2255-下一步待实现-Doubao.md)。

> 2027-01-02 22:49 更新：裸 fastboot 恢复脚本已固化并真机验证通过，手机当前稳定运行正式修复版。下一步继续排查 `kpm-susfs` 启动失败根因，逐项实测相机/蓝牙/音频/Wi-Fi/SIM，复核多次启动稳定性并清理 A8 超级用户列表残留行。详见 [下一步待实现](docs/20270102-2249-下一步待实现-Doubao.md)。

> 2027-01-02 22:40 更新：正式修复版内核已编译、刷入并连续两次重启验收通过。下一步优先把裸 fastboot `download` + `flash:kernel` 流程固化成带校验的恢复脚本，继续排查 `kpm-susfs` 启动失败根因，逐项实测相机/蓝牙/音频/Wi-Fi/SIM 等硬件，并观察多次重启稳定性与清理 A8 超级用户列表残留行。详见 [下一步待实现](docs/20270102-2240-下一步待实现-Doubao.md)。

> 2027-01-02 21:55 更新：手机已用 4 字节修补的 qtaguid 基线恢复并连续两次重启通过；下一步先在快速环境重编含源码修复的正式内核并替换应急内核，更新回滚清单/预检门禁/`postflash_check_rne.sh` banner 说明，整理裸 fastboot 恢复脚本，继续排查 kpm-susfs 启动失败并补硬件实测。详见 [下一步待实现](docs/20270102-2155-下一步待实现-Doubao.md)。

> 2027-01-02 21:02 更新：手机已恢复进入 qtaguid 基线系统；下一步先重新安装 SukiSU A8 管理器并验证授权，再排查 `kpm-susfs` 内核启动早期失败根因，并把已验证的 `pyusb` 裸 fastboot `download` + `flash:kernel` 恢复流程整理成带校验的安全脚本。详见 [下一步待实现](docs/20270102-2102-下一步待实现-Doubao.md)。

> 2027-01-02 19:44 更新：刷机脚本门禁已加固并通过 20 项 mock 回归测试；下一步需用户连接手机后先确认当前 kernel 仍是指定 qtaguid 基线并跑 `preflight_rne.sh` 取得 `PREFLIGHT_OK` 与备份，再在明确授权后按 `rollback/README.md` 刷写并执行默认只读/`--with-hello` 两阶段验收；清单见 [下一步待实现](docs/20270102-1944-下一步待实现-Doubao.md)。

> 2027-01-02 18:15 更新：麦芒 6 刷机前准备已补齐（预检/刷后验收脚本、11 项 mock 测试、执行单与 SHA256 清单）；下一步需用户连接手机后先跑 `preflight_rne.sh` 取得 `PREFLIGHT_OK` 与 kernel 备份，再在明确授权后按 `/Users/x/rne-rebuild-flash/刷机执行单.md` 刷入新内核并用 `postflash_check_rne.sh --with-hello` 验收；清单见 [下一步待实现](docs/20270102-1815-下一步待实现-Doubao.md)。

> 2027-01-02 16:30 更新：麦芒 6 新内核 `kernel_sukisu_4.4.23-kpm-susfs.img` 已产出但**尚未刷入手机**；需用户明确授权后先按 `tools/rne-4.4-kpm-susfs/rollback/README.md` 备份并写入（脚本写完不自动重启），再验收 KPM `hello.kpm` 加载、SUSFS 状态、root 与 QTAGUID/ANR 项。本轮清单见 [下一步待实现](docs/20270102-1630-下一步待实现-Doubao.md)。

> 2027-01-02 更新：按规则将本轮管理器源码修改归档为 `camellian-susfs-v0.0.7`（versionName `camellian-susfs-v0.0.7`、versionCode 41261），最终 APK 回填校验值；麦芒 6 剩余待办（KPM/SUSFS、硬件逐项实测、回锁未执行、可选的内核 `do_persistent_allow_list()` 稳健化）见 [下一步待实现清单](docs/20270102-0006-下一步待实现-Doubao.md)。本轮已确认：管理器 Android 8 详情页不再崩溃、普通 App 手动授权与重启持久化已走通。

1. **刷机并真机验证（需用户明确说「刷机」）**：以 `camellian-susfs-v0.0.6` 发布页资产为准（先核对校验值）→ 确认管理器「工作中」、后台有 root 子进程、内核日志出现 `susfs is initialized! version: v2.3.0`、`ksud susfs status` 显示 `v2.3.0 / NON-GKI`、特性列表不再出现 `CONFIG_KSU_SUSFS_SUS_MAP`、四条不支持的命令明确报错，再用 Momo 复测隐藏效果。**不要用 `adb shell su` 判断成败**。若改刷 v0.0.5 的 1.4.2 路线，判据相应改为 `1.4.2 / NON-GKI`；
2. **复现闭环**：已完成——`tools/camellian-susfs/patches/` 里有厂商内核树补丁、SukiSU 树补丁与编译配置快照，`config/ikconfig-v0.0.6-mainline.txt` 是从主线镜像里提取的出厂配置；实验变体源码单独放在 `patches/experimental-kallsyms-off/`。v0.0.5 那条路线的私有源码确认不可恢复，已结案并从候选除名；公开的等价 4.14 扩展接口实现已固化在 `tools/camellian-susfs/reference/4.14-extension-uapi/`，详见 [结案报告](docs/20261108-0930-v0.0.5源码缺失结案与公开替代实现-Claude-Opus-6.md)；
3. **资产安全**：给回退件与可用镜像做异地备份；
4. **仓库同步**：合并上游 8 个提交（多为管理器界面改动，与内核无关）；
5. **真机收尾**：重启验证 Zygisk Next、逐个启用模块、核对授权列表。
6. **挂载兼容层补齐与完整内核编译验证（已完成）**：更正上一轮「缺 7 个符号」的误判（实际只缺 2 个），从公开 4.14 内核树取回两个挂载编号函数的真实实现写成 `mnt_compat.c`；两段式验证里单文件编译返回 0，完整内核编译在 `fs/stat.c` 报 2 个旧宏未定义的错误而停止——内核树里 7 个文件仍带另一条路线的旧钩子（共 273 行），与新头文件不兼容。要真正移植需重写/回滚这些钩子，本轮到此为止；按规则 `VERSION` 升到 `0.0.7`（不代表主线换版）。内核树已按 MD5 还原，只验证、不发布候选、不刷机，详见 [本轮记录](docs/20261108-1125-挂载兼容层补齐与完整内核编译-Claude-Opus-6.md) 与 [已加更正的上轮记录](docs/20261108-1022-公开4.14扩展接口编译验证-Claude-Opus-6.md)。

7. **处理 Google Play 崩溃弹窗（需授权）**：先在 root 管理器里禁用 PlayIntegrityFix 模块并重启，观察弹窗是否消失（完全可逆）；确认后再决定是否升级到支持当前 Google 服务版本的新版模块。禁用/升级都要写手机，需你明确授权；报告见 [定位记录](docs/20261115-1808-GooglePlay崩溃弹窗定位-Claude-Opus-6.md)。

8. **把 root 授权改成永久（需授权）**：在管理器应用详情页先关掉「临时 root」开关并保存一次，再打开 root 开关保存；用 `ksud temporary-root status <uid>` 验证返回 `permanent` / `none`。这属于写手机，需你明确授权。原因见 [分析报告](docs/20261119-1915-root授权自动消失原因分析-Claude-Opus-6.md)。

9. **麦芒 6（RNE-AL00）配置修复与管理器兼容收尾**：① 优先按原厂 `device_kernel.config` 重编内核，在源树补回 `NETFILTER_XT_MATCH_QTAGUID` 的 Kconfig/Makefile 入口并启用 `CONFIG_NETFILTER_XT_MATCH_QTAGUID=y`/`CONFIG_HW_QTAGUID_PID=y`，顺带恢复相机 `SY7804`、充电 `RT9471` 等原厂选项，备份后重刷以根治开机 system ANR、恢复流量统计/网络策略；② v4.2.1 详情页 `getLongVersionCode` 闪退、普通 App 看不到 `/system/bin/su` 且无授权弹窗，第三方 App root 授权暂不可用（`getAliveUsers` 只是可捕获日志）；③ 内核开机扫描 APK 失败（`ksu_filp_open_nonotify` 的 errno）待重编时定位；④ KPM/SUSFS 未启用不影响基本 root，仅少 KPM 扩展与 SUSFS 增强隐藏。详见 [麦芒 6 新内核详细功能验收](docs/20270101-2058-麦芒6新内核详细功能验收与动态管理器授权修复-Doubao.md) 与 [成功记录](docs/20270101-0216-麦芒6RNE-AL00刷入SukiSU-Ultra成功与Android8管理兼容问题-Doubao.md)。**（2027-01-01 22:59 更新：QTAGUID 修复内核已在华为云编译完成并刷入手机验收通过：新内核正常开机、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid` 与流量统计恢复、无开机 system ANR、root 与动态管理器「工作中」；管理器 Android 8 详情页闪退与普通 App 授权仍待处理，见 [编译成功记录](docs/20270101-2252-麦芒6QTAGUID内核华为云编译成功-Doubao.md) 与 [刷机验收记录](docs/20270101-2259-麦芒6QTAGUID修复内核刷入与开机验收-Doubao.md)。）**

10. **麦芒 6 收尾（2027-01-01，均待用户操作/拍板）**：① 待用户按音量下×3 进安全模式后执行 `adb shell su -c 'sh /data/local/tmp/r.sh'` 恢复 adb shell 并复验黄金基线；② 待用户拍板是否按[回锁 bootloader 方案](docs/20270101-1110-麦芒6RNE-AL00回锁bootloader方案-Doubao.md)执行（方案 A 回锁 / 方案 B 只去 root 不回锁）；未拍板前不动机器；③ 再解锁材料已固化到本机 `~/rne-al00-recovery-kit/`（`verify_kit.sh` 全过，见[备份固化记录](docs/20270101-1120-麦芒6解锁恢复工具包备份固化-Doubao.md)），并已做本机 + S3（`cst:xbz/rne-al00-recovery-kit/`）两份加密归档副本（回读 SHA256 一致、口令单独存本机 `~/rne-al00-backup-passphrase.txt`）。

详细清单与验收标准：[docs/20261108-0101-下一步待实现-DeepSeek-V4.1-Flash.md](docs/20261108-0101-下一步待实现-DeepSeek-V4.1-Flash.md)

## 文档导航

- [文档索引.md](文档索引.md)：`docs/` 下每份文档的一句话说明。
- [经验/](经验/)：按类别整理的项目经验与避坑清单，供快速上手。
- [tools/rne-4.4-kpm-susfs/](tools/rne-4.4-kpm-susfs/)：麦芒 6（hi6250 / 4.4.23）KPM+SUSFS 可复现构建包、KPM 测试模块、安全刷写脚本与回滚说明（大镜像/APK 不入库）。
- [docs/README.md](docs/README.md)：上游项目说明与全部分析报告索引。

## 当前设备状态速查

| 项目 | 值 |
| --- | --- |
| 设备 | `M2103K19C`（camellia），MIUI `V14.0.4.0.TKSEUXM` |
| 槽位 | `b`（虚拟 A/B），只写过 `boot_b` |
| 内核 | `4.14.186-perf-gf4e416aea-dirty` #11，手动挂钩 |
| 当前镜像 | `backup/camellian/boot-sukisu-final3-lto-stockdtb.img`（MD5 `3f687ecbc07f24ac0ecfbea56ebe14f5`） |
| 回退镜像 | `backup/camellian/boot_b-before.img`（MD5 `531c534bcc8d3172e03b12a2f6dd135d`） |
| 管理器 | `v4.3.0-r2`（41150） |
| 调试模式 | 关闭（`adb shell su` 不可用属正常安全设计） |

> `backup/` 已被 `.gitignore` 排除，仅保存在本机。刷机与回退前必须核对校验值。

## 安全与操作边界

- 未经明确授权，不写手机任何分区、不重启、不切槽、不推文件、不装应用。
- 不使用 `flash_all_lock.sh`（会重新锁启动锁，自编内核无法启动）。
- 判断 root 是否成功不要用 `adb shell su`；以管理器「工作中」、`com.sukisu.ultra:root:0` 进程和内核日志 `is_manager: 1` 为准。
- 管理器「隐藏应用」会禁用自身入口，恢复需电脑覆盖重装，建议保持关闭。

## 许可证

沿用上游分层：`kernel/` 为 GPL-2.0-only，带角色的图标有单独许可，其余为 GPL-3.0-or-later。详见 [LICENSE](LICENSE)、[LICENSE_icon_English](LICENSE_icon_English)、[LICENSE_icon_SC](LICENSE_icon_SC)。
