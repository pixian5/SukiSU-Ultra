# 麦芒 6（RNE-AL00）刷写与回滚清单

> 本目录只保存镜像与 APK 文件，**本包不会自动刷写手机**。所有写入手机的操作必须由用户在明确授权后手动执行。当前手机使用的已知可启动内核是 `kernel_sukisu_4.4.23-qtaguid.img`；本轮新镜像 `kernel_sukisu_4.4.23-kpm-susfs.img` **尚未经过真机启动验证**。

## 一、文件与校验值

| 文件 | 大小（字节） | SHA-256 | 用途 |
| --- | ---: | --- | --- |
| `kernel_sukisu_4.4.23-kpm-susfs.img` | 25,165,824 | `aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2` | 本轮最终 kernel 分区镜像（KernelPatch 4.4 加固版：SukiSU + KPM + SUSFS + QTAGUID + Bastet） |
| `Image-kp` | 37,138,000 | `135ea71b1115e5478aa3ded0302bf7ac6edbf33dbaaacf7e84a12a2c102f6d4f` | 注入 KernelPatch 后的裸内核 `Image`（调试/重新打包用） |
| `kernel_sukisu_4.4.23-qtaguid.img` | 25,165,824 | `5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce` | **已知可启动基线**，用于回滚；仅 QTAGUID 修复、无 KPM/SUSFS |
| `kernel_stock.img` | 25,165,824 | `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056` | 原厂 kernel 分区镜像（最终回退） |
| `SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk` | 11,002,540 | `4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d` | 自编 Android 8 管理器 APK（包名 `com.sukisu.ultra.a8`，versionCode 41261） |

校验命令：

```bash
cd rollback
shasum -a 256 kernel_sukisu_4.4.23-kpm-susfs.img Image-kp kernel_sukisu_4.4.23-qtaguid.img kernel_stock.img SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk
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
- 该机型 `fastboot flash` 返回 `Command not allowed`，原厂 recovery 的 adbd 也是禁用状态，**没有可用的 fastboot/recovery adb 刷写通道**。如果新内核无法启动且系统连 adb 都起不来，就无法通过本脚本做软件回滚，只能走已备份的恢复工具包/线下救砖流程。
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

### 方式 B：手动命令（与上轮验收流程一致）

```bash
ADB="$HOME/Library/Android/sdk/platform-tools/adb"
PART="/dev/block/platform/hi_mci.0/by-name/kernel"
IMG="$HOME/rne-rebuild-flash/kernel_sukisu_4.4.23-kpm-susfs.img"
EXPECT="aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2"
rsh() { "$ADB" shell "su -c '$1'"; }

shasum -a 256 "$IMG"                       # 必须等于 $EXPECT
"$ADB" shell id                            # 普通 adb shell 可用
rsh id                                     # 输出 uid=0(root)
rsh "readlink -f $PART"                    # /dev/block/mmcblk0p30
rsh "cat /sys/block/mmcblk0p30/size"       # 49152

# 1) 再备份一次当前内核
rsh "dd if=$PART of=/data/local/tmp/kernel_before_kpm.img bs=65536 && chmod 644 /data/local/tmp/kernel_before_kpm.img"
"$ADB" pull /data/local/tmp/kernel_before_kpm.img "$HOME/rne-rebuild-flash/kernel_before_kpm.img"
shasum -a 256 "$HOME/rne-rebuild-flash/kernel_before_kpm.img"

# 2) 推送并验证手机端哈希
"$ADB" push "$IMG" /data/local/tmp/kernel_sukisu_4.4.23-kpm-susfs.img
rsh "sha256sum /data/local/tmp/kernel_sukisu_4.4.23-kpm-susfs.img"   # 必须等于 $EXPECT

# 3) 写入并回读
rsh "dd if=/data/local/tmp/kernel_sukisu_4.4.23-kpm-susfs.img of=$PART bs=65536"
rsh "sync"
rsh "dd if=$PART of=/data/local/tmp/k_readback_kpm.img bs=65536 && chmod 644 /data/local/tmp/k_readback_kpm.img"
"$ADB" pull /data/local/tmp/k_readback_kpm.img "$HOME/rne-rebuild-flash/k_readback_kpm.img"
shasum -a 256 "$HOME/rne-rebuild-flash/k_readback_kpm.img"          # 必须等于 $EXPECT

# 4) 只有回读哈希一致才重启
"$ADB" reboot
```

## 四、刷入后的验收与诊断

重启后等待 `sys.boot_completed=1`，可先跑自动只读验收脚本（报告保存到 `~/rne-rebuild-flash/postflash_<时间>.txt`；加 `--with-hello` 会额外推送并加载 `hello.kpm` 做 KPM 冒烟）：

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs/scripts
./postflash_check_rne.sh --with-hello
```

也可以手工依次执行：

```bash
ADB="$HOME/Library/Android/sdk/platform-tools/adb"
"$ADB" shell getprop sys.boot_completed
"$ADB" shell uname -a
# 预期包含: 4.4.23 #1 SMP PREEMPT Sat Jan 2 13:47:57 +08 2027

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

在能开机且有 root 通道的情况下，用相同脚本刷回已知可启动的 qtaguid 基线（或原厂）：

```bash
cd /Users/x/code/SukiSU-Ultra/tools/rne-4.4-kpm-susfs/scripts
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-qtaguid.img \
  5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce
# 脚本回读校验通过后
adb reboot
```

如需刷回原厂内核：

```bash
./flash_kernel_rne.sh /Users/x/rne-rebuild-flash/kernel_stock.img \
  a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056
```

（`kernel_stock.img` 与 `~/rne-al00-recovery-kit/stock/nv_backup_rne_al00/kernel.img` 是同一份原厂镜像。）

刷回 qtaguid 后验收：`net.qtaguid_enabled=1`、根目录 `/proc/net/xt_qtaguid` 恢复、无开机 system ANR、root 与动态管理器正常、管理器显示「工作中」。

### 场景 2：新内核卡开机/无法启动

- 若 adb 仍在线且 `su -c` 可用，可趁系统未完全崩溃时按场景 1 刷回 qtaguid；`flash_kernel_rne.sh` 要求 `sys.boot_completed=1`，卡开机场景需手动用 `rsh dd` 写回，或先等系统完成启动。
- 若系统连 adb 都起不来：本机没有 fastboot 刷写权限、原厂 recovery adbd 为 disabled，**脚本无法远程回滚**；使用此前固化的恢复工具包/线下救砖流程恢复原厂 `kernel_stock.img`（SHA-256 `a673eb2f...`），然后可重新尝试已验证的 qtaguid 镜像。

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
