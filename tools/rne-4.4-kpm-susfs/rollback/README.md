# 麦芒 6（RNE-AL00）刷写与回滚清单

> 本目录只保存镜像与 APK 文件，**本包不会自动刷写手机**。所有写入手机的操作必须由用户在明确授权后手动执行。当前手机运行且已连续两次重启验证的是源码修复正式版 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（SHA-256 `7d8ac540...`）；`kernel_sukisu_4.4.23-kpm-susfs.img` 仍为**已证实启动失败**的实验镜像。
>
> **2027-01-02 22:40 更新**：在华为云 AI 开发者空间（8 核）用已修复源码重编并打包正式修复版 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（25,165,824 B，SHA-256 `7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6`，位于 `/Users/x/rne-rebuild-flash/`），已备份并刷入 `mmcblk0p30`，回读一致；连续两次重启 `sys.boot_completed=1`、`system_server` 正常、签名回退扫描已注册且不再死锁、root/qtaguid/A8 动态管理器正常。原应急版 `kernel_sukisu_4.4.23-qtaguid-nofallback.img`（`a596708f...`）仍可作为备用回退。`kernel_sukisu_4.4.23-kpm-susfs.img`（`aefdb584...`）已真机验证启动失败（无 USB/ADB、落 eRecovery），未定位根因前不要再次刷入；`kernel_sukisu_4.4.23-qtaguid.img`（`5abcdad0...`）在小 `/data/app` F2FS 内联目录上会触发 `fb_actor → is_manager_apk` 自死锁导致开机卡死，不再作为首选回退。裸 fastboot 协议 `download` + `flash:kernel` 已验证可写 `kernel` 分区，见 `docs/20270102-2102-*`。

## 一、文件与校验值

| 文件 | 大小（字节） | SHA-256 | 用途 |
| --- | ---: | --- | --- |
| `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img` | 25,165,824 | `7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6` | **当前正式修复版**（8 核华为云重编，源码修复 F2FS 内联目录死锁，保留签名回退扫描；裸 Image SHA-256 `e84ed3df...`） |
| `kernel_sukisu_4.4.23-qtaguid-nofallback.img` | 25,165,824 | `a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6` | 应急 4 字节修补备用回退版（可启动，禁用签名回退扫描） |
| `kernel_sukisu_4.4.23-kpm-susfs.img` | 25,165,824 | `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2` | 已证实真机启动失败的实验镜像（未定位根因前不要再刷） |
| `Image-kp` | 37,138,000 | `135ea71b1115e5478aa3ded0302bf7ac6edbf33dbaaacf7e84a12a2c102f6d4f` | 注入 KernelPatch 后的裸内核 `Image`（调试/重新打包用） |
| `kernel_sukisu_4.4.23-qtaguid.img` | 25,165,824 | `5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce` | 旧 qtaguid 基线（小 `/data/app` 会触发已修复死锁，不建议再用于回滚） |
| `kernel_stock.img` | 25,165,824 | `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056` | 原厂 kernel 分区镜像（最终回退） |
| `SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk` | 11,002,540 | `4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d` | 自编 Android 8 管理器 APK（包名 `com.sukisu.ultra.a8`，versionCode 41261） |

校验命令：

```bash
cd rollback
shasum -a 256 kernel_sukisu_4.4.23-qtaguid-fixedsrc.img kernel_sukisu_4.4.23-qtaguid-nofallback.img kernel_sukisu_4.4.23-kpm-susfs.img kernel_sukisu_4.4.23-qtaguid.img kernel_stock.img SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk
```

新镜像结构静态校验：

```bash
bash ../scripts/verify.sh rollback/kernel_sukisu_4.4.23-kpm-susfs.img
```

刷机前一键只读预检与脚本回归（均在 Mac 上执行；预检只读手机并流式备份当前 kernel，不写分区）：

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs
bash tests/test_rne_scripts.sh          # mock 回归测试，不连接手机
cd scripts
./preflight_rne.sh                      # 连接手机后：本地材料校验 + 设备/root/QTAGUID/adb_root/分区检查 + kernel 备份
```

## 二、刷入前必须接受的风险

- 目标分区：`/dev/block/platform/hi_mci.0/by-name/kernel` → `/dev/block/mmcblk0p30`（49152 扇区 = 25,165,824 字节）。
- 该机型标准 `fastboot` 客户端在 `flash` 前查询 `getvar:partition-size` 会被受限 LK 卡住，因此 `fastboot flash` 表面返回 `Command not allowed`；实际可用 `pyusb` 走裸 fastboot USB 协议 `download:<size>` + `flash:kernel` 写 `kernel` 分区。该流程已固化为 `../scripts/fastboot_recover_rne.py`，并于 2027-01-02 22:48 真机从 fastboot 实际刷回正式修复版并成功重启验证（详见 `docs/20270102-2249-*`）。原厂 recovery 的 adbd 仍为禁用状态；若系统连 adb 都起不来，可进入 fastboot 使用该脚本，或走恢复工具包/线下救砖流程。
- 因此刷入前先在已开机的旧内核里再次备份当前 `kernel` 分区，并确认回读校验通过后才能重启。
- 刷机前如 `adb_root` 特性开启过，确认 `.feature_config` 里 `adb_root` 为禁用，避免 `adb shell` 被 `LD_PRELOAD` 污染。
- 未获用户明确授权前**不执行**本节命令。

## 三、刷入新镜像（在已开机系统上执行）

### 方式 A：使用安全脚本（推荐）

在 Mac 上执行（需要已连接手机且 `adb shell` 可用）：

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs/scripts
# 先确认手机已授权 root 通道、并且镜像哈希与上表一致
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-kpm-susfs.img \
  aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2
```

脚本流程：设备/机型/启动状态检查 → root 通道检查 → 确认 `adb_root` 持久配置未启用 → 备份当前 `kernel` 到 `~/rne-rebuild-flash/kernel_before_<时间>.img` → push 新镜像并在手机端 `sha256sum` 校验 → `dd bs=65536` 写入 + `sync` → 回读分区并校验 SHA-256。**脚本最后不会自动重启**；确认回读哈希等于期望值后再手动 `adb reboot`。

不提供手动 `dd` 写入或重启命令，避免复制命令时绕过大小、哈希和分区路径硬校验。只使用上面的 `flash_kernel_rne.sh`；脚本失败或回读校验未通过时，停止操作并使用已保存的恢复方案，不要重启。

## 四、刷入后的验收与诊断

`preflight_rne.sh` 将 kernel 解析路径必须严格等于 `/dev/block/mmcblk0p30`、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 存在，以及备份 SHA-256 等于已知可启动基线（正式修复版 `7d8ac540...` 或应急版 `a596708f...`）作为硬门禁；任何一项不满足均输出 `PREFLIGHT_FAIL` 并退出，不应继续刷写。`postflash_check_rne.sh` 不带参数是默认只读模式（默认 banner `Sat Jan 2 22:34:40 CST 2027`，非 SUSFS 基线对 SUSFS 检查只告警不失败）；`--with-hello` 会对手机执行 push/load/unload，不属于只读操作。

重启后等待 `sys.boot_completed=1`，默认执行只读验收（仅查询设备并在本地生成报告，不向手机推送或加载模块）。`--with-hello` 是有手机写操作的 KPM 冒烟模式：会推送 `hello.kpm`、加载并卸载模块，且检查卸载命令返回码和卸载后列表；任一失败或模块残留都会使验收失败。报告保存到 `~/rne-rebuild-flash/postflash_<时间>.txt`。

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs/scripts
./postflash_check_rne.sh --with-hello
```

也可以手工依次执行：

```bash
ADB="$HOME/Library/Android/sdk/platform-tools/adb"
"$ADB" shell getprop sys.boot_completed
"$ADB" shell uname -a
# 预期包含: 4.4.23 #1 SMP PREEMPT Sat Jan 2 22:34:40 CST 2027

"$ADB" shell "su -c id"
"$ADB" shell "su -c 'cat /proc/self/attr/current'"
# 预期 uid=0(root) ... context=u:r:ksu:s0

"$ADB" shell getprop net.qtaguid_enabled
"$ADB" shell "su -c 'ls -l /proc/net/xt_qtaguid/'"
# 预期 qtaguid_enabled=1，ctrl/stats/iface_stat_fmt 存在

"$ADB" shell "su -c 'dmesg | grep -i -E \"kernelpatch|kpm|sukisu|susfs|legacy 4.4\" | tail -80'"
"$ADB" shell "su -c '/data/adb/ksud susfs status' 2>&1"

# 开机 ANR 统计；预期不出现 system 进程无响应
"$ADB" logcat -b events -d | grep -c 'am_anr'

# 管理器首页/KPM 页人工确认：显示「工作中」，KPM 页面可见并能加载 hello.kpm
# 加载 KPM 测试模块（若管理器 KPM 页面支持选择本地文件，则直接选 kpm/dev-hello/hello.kpm）
# 预期 dmesg 出现 kpm hello init，模块列表出现 kpm-hello-demo
```

KPM 测试模块：`kpm/dev-hello/hello.kpm`（16 KB，SHA-256 `040e1e229dfb440c6cb041d0bb7bfb7cad20d494f3472bfa68b6facf4be1298b`）。若加载失败，保存管理器报错与 `dmesg` 中 `kpm|kernelpatch|sukisu` 相关输出。

SUSFS 检查：管理器 SUSFS 页或 `ksud susfs status` 预期显示 v2.4.0 与已启用的 SUS_PATH/SUS_MOUNT/SUS_KSTAT/SPOOF_UNAME/SPOOF_CMDLINE_OR_BOOTCONFIG/OPEN_REDIRECT/PRIORITY_UID_FILTER/SUS_MAP 等特性（具体输出以实际内核实现为准；当前静态校验确认 `susfs_show_version` 等符号已编入）。

## 五、回滚步骤

### 场景 1：新内核能正常开机，但存在功能异常/验收失败

在能开机且有 root 通道的情况下，用相同脚本刷回当前已知可启动的正式修复版（或原厂）：

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs/scripts
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-qtaguid-fixedsrc.img \
  7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6
# 脚本回读校验通过后
adb reboot
```

若怀疑正式修复版自身异常，可改刷应急修补版（同样需过脚本回读校验）：

```bash
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-qtaguid-nofallback.img \
  a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6
```

如需刷回原厂内核：

```bash
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_stock.img \
  a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056
```

（`kernel_stock.img` 与 `~/rne-al00-recovery-kit/stock/nv_backup_rne_al00/kernel.img` 是同一份原厂镜像。）

刷回正式修复版后验收：`sys.boot_completed=1`、`net.qtaguid_enabled=1`、`/proc/net/xt_qtaguid/ctrl` 恢复、无开机 system ANR、root 与动态管理器正常、管理器显示「工作中」；建议连续重启两次确认不再出现 `system_server` 死锁。

### 场景 2：新内核卡开机/无法启动

- 若 adb 仍在线且 `su -c` 可用，先等待系统完成启动后按场景 1 执行安全脚本；本包不再提供绕过 `sys.boot_completed=1` 检查的手动 `dd` 写入命令。
- 若系统连 adb 都起不来、但能进入 fastboot（音量下 + 电源）：在 Mac 项目根目录用虚拟环境运行裸 fastboot 恢复工具（只写 `kernel`，强制 24 MiB 与 SHA-256 校验）：

```bash
cd /Users/x/code/SukiSU-Ultra
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py probe
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py recover --target fixedsrc --reboot
# 若需应急版/原厂：--target emergency / --target stock；不加 --reboot 时不自动重启
```

- 若 fastboot 也无法进入或 USB 不枚举：原厂 recovery adbd 为 disabled，使用此前固化的恢复工具包/线下救砖流程恢复原厂 `kernel_stock.img`（SHA-256 `a673eb2f...`），然后可重新尝试已验证的 qtaguid 镜像。

### 场景 3：只想恢复管理器 APK

```bash
adb install -r SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk
```

卸载重装导致 UID 变化时，需要用 root 通道重新登记动态管理器白名单（`781` 是签名证书大小 `cert_size`，不是 UID；`ksud manager add` 会自动从 `/data/system/packages.list` 查询当前包 UID）：

```bash
adb shell "su -c '/data/adb/ksud manager add com.sukisu.ultra.a8 781 fe8121f79c3dda5ca790ad11451aca673cf97fd6f7207db10a8cf65c49612957'"
adb shell "su -c '/data/adb/ksud manager set-enabled true'"
adb shell "su -c '/data/adb/ksud manager list'"
```
