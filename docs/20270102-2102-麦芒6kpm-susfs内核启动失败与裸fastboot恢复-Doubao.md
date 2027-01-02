# 麦芒 6 kpm-susfs 内核启动失败与裸 fastboot 恢复记录（2027-01-02 21:02）

## 结论

- `kernel_sukisu_4.4.23-kpm-susfs.img`（SHA-256 `aefdb584...f44b59f2`）已通过预检并成功写入 kernel 分区、回读哈希一致，但**首次真机启动失败**：重启后手机不再枚举 USB，等待数分钟无 ADB，随后进入华为 eRecovery。
- eRecovery 的「工厂数据重置」已执行，**仍无法启动新内核**；eRecovery 在线下载被华为服务器停止旧版本固件下载阻断，未继续走完整刷机包路线。
- 通过音量下 + 电源进入 **fastboot 模式**，使用 **Python + libusb 直接发送 fastboot 原始协议**（绕过 AOSP fastboot 的 getvar 查询），成功写回备份的 qtaguid 基线内核并重启，手机恢复进入系统。
- 恢复后已确认：`sys.boot_completed=1`，系统 `RNE-AL00 8.0.0.378(C00)` / Android 8.0.0，BL `flash.locked=0`、`verifiedbootstate=ORANGE`，`net.qtaguid_enabled=1`，`/proc/net/xt_qtaguid/ctrl` 存在，内核版本 `4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027`（qtaguid 基线）。

## 故障与恢复过程

1. **刷入新内核（2027-01-02 20:08 左右）**
   - `preflight_rne.sh`：`PREFLIGHT_OK`（`FAIL=0 WARN=0`），流式备份当前 kernel：
     - `/Users/x/rne-rebuild-flash/kernel_preflight_20270102-200841.img`
     - `/Users/x/rne-rebuild-flash/kernel_before_20270102-200846.img`（SHA-256 `5abcdad0...d3bce`）
   - `flash_kernel_rne.sh` 写入 `kernel_sukisu_4.4.23-kpm-susfs.img`，手机端写入和回读 SHA-256 均为 `aefdb584...f44b59f2`。
2. **重启后启动失败**
   - `adb reboot` 后 USB 消失，长时间无 ADB/USB 枚举；用户随后看到华为 eRecovery「严重的问题，建议工厂数据重置」界面。
   - 执行 eRecovery「工厂数据重置」并重启后仍无 ADB/USB 枚举；判断新内核在启动早期失败，工厂重置无效。
3. **fastboot 模式恢复**
   - 用户按住音量下 + 电源进入 fastboot；Mac `fastboot devices` 识别为 `68UDU17A20011238 fastboot`，USB 设备为 `Fastboot2.0`（`0x18D1:0xD00D`）。
   - AOSP fastboot（37.0.3 / 29.0.6）执行 `fastboot flash kernel` 均卡死；原因：华为 LK 只回答 `getvar:max-download-size`（`471859200`），其他 `getvar`（version/product/partition-size/partition-type/unlocked）均返回 `FAILCommand not allowed`，而 fastboot 客户端在刷写前会查询 `partition-size`。
   - 使用 `pyusb` + `libusb` 直接操作 USB bulk 端点，并处理「重连首包丢失」重试后：
     - 发送 `download:01800000` → 设备回 `DATA01800000`；
     - 分块发送 25,165,824 字节的 `kernel_before_20270102-200846.img` → 设备回 `OKAY`；
     - 发送 `flash:kernel` → 设备回 `OKAY`（`FLASH_OKAY`）；
     - 发送 `reboot`，等待首次开机初始化。
   - 重启后 USB 重新枚举 `RNE-AL00` 复合接口；工厂重置清掉了 USB 调试开关与授权，用户重新打开 USB 调试并选择「传输文件」后，`adb devices` 显示 `68UDU17A20011238 device`。

## 重要发现

- **AOSP fastboot 不可用 ≠ LK 不可写**：之前记录“fastboot flash 返回 Command not allowed”是标准客户端在受限 LK 上的表现/查询路径问题；原始协议直接 `download` + `flash:kernel` 在本机返回 `OKAY` 且重启后成功恢复，说明至少 `kernel` 分区可通过这条路径写入。后续应把该恢复方式整理成脚本，并在刷实验内核前备好。
- `getvar:partition-size:kernel` 等只读查询被 LK 拒绝时，AOSP fastboot 会挂起；诊断时不能只把挂起当作设备拒绝写入。
- 工厂重置会清空 `/data`、SukiSU 管理器 APK 与 USB 调试授权；恢复后需重新安装管理器/授权 ADB。当前 qtaguid 内核虽可启动，但 `/data/adb/ksu` 因无 root 权限不可读，管理器与 qtaguid 授权状态待重新验证。
- 新 `kpm-susfs` 内核仍**未通过真机启动验证**；在定位其早期启动失败原因前不要再直接刷入日常机。

## 当前设备状态（已验收）

| 项目 | 值 |
|---|---|
| ADB 序列号 | `68UDU17A20011238` |
| `sys.boot_completed` | `1` |
| 系统版本 | `RNE-AL00 8.0.0.378(C00)` / Android `8.0.0` |
| BL 状态 | `ro.boot.flash.locked=0` / `verifiedbootstate=ORANGE` |
| qtaguid | `net.qtaguid_enabled=1`，`/proc/net/xt_qtaguid/ctrl` 存在 |
| 当前内核 | `4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027`（qtaguid 基线） |
| 数据 | 已经 eRecovery 工厂数据重置清空；SukiSU 管理器 APK 与 USB 调试授权被清掉，随后重新开启 USB 调试 |
