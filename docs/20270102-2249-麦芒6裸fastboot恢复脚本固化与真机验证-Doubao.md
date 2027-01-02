# 麦芒 6 裸 fastboot 恢复脚本固化与真机验证（2027-01-02 22:49）

## 结论

- 已将此前救砖验证过的 `pyusb` 原始 fastboot `download:<size>` + `flash:kernel` 流程固化为仓库脚本 `tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py`。
- 脚本只允许写 `kernel` 分区，强制校验镜像大小严格 24 MiB（25,165,824 B）和 SHA-256；内置 `fixedsrc` / `emergency` / `stock` 三个白名单目标；默认写完不自动重启；支持 `probe`、`targets`、`recover`、`flash`、`reboot` 与 `--dry-run`。
- 已补 10 项不依赖真机与 pyusb 的离线单元测试（`tests/test_fastboot_recover.py`），并将 pyusb 安装到项目根目录虚拟环境 `.venv`（`.gitignore` 已忽略 `.venv/`）。
- 已真机完整验证：`adb reboot bootloader` 进入 fastboot 后，`probe` 得到 `max_download_size=471859200`，`recover --target fixedsrc --reboot` 实际完成 `download:01800000 → 25,165,824 字节传输 → flash:kernel → reboot`，手机正常重启进系统，分区回读 SHA-256 仍为 `7d8ac540...`。

## 真机实测记录

1. 22:47:55 执行 `adb reboot bootloader`，约 10 秒后 USB 出现 `18d1:d00d` fastboot 设备，ADB 设备数变为 0。
2. 第一次 `probe` 发现真实 LK 返回 `b'OKAY471859200\x00'`（十进制字符串，末尾带 `\x00`），初版解析只兼容 `0x...` 十六进制而报错；已修复为同时兼容十进制、`0x` 十六进制与 8 位裸十六进制，并补入单元测试。
3. 修复后实测输出：
   - `PROBE_OK max_download_size=471859200 (471859200 bytes)`
   - `getvar:max-download-size` → `b'OKAY471859200\x00'`
   - `download:01800000` → `b'DATA01800000\x00'`
   - 分 64 KiB 块发送 25,165,824 字节，耗时约 0.7 秒
   - 数据完成响应 `b'OKAY\x00'` → `FLASH_OKAY partition=kernel size=25165824`
   - `flash:kernel` → `b'OKAY\x00'`
   - `reboot` → `b'OKAY\x00'`，`FASTBOOT_RECOVER_OK part=kernel`，退出码 0
4. 重启与开机验收：22:48:41 ADB 上线，22:48:58 `sys.boot_completed=1`；`uname -a` 为 `4.4.23 #1 SMP PREEMPT Sat Jan 2 22:34:40 CST 2027`；`net.qtaguid_enabled=1`；`su -c id` 为 `uid=0(root) ... context=u:r:ksu:s0`；`system_server` 为 `S` 状态；dmesg 出现 `sig_fallback: registered ffffff9f841d40e0` 与 `Manager APK signature verification failed`（`system_server`、`StorageManagerS`），无死锁。
5. 开机后通过 `adb` 从 `mmcblk0p30` 回读分区：SHA-256 为 `7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6`，与烧写前镜像一致。

## 脚本与测试

- 新增 `tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py`：
  - `probe`：仅读取 `getvar:max-download-size`，不写设备；
  - `recover --target fixedsrc|emergency|stock [--root-dir ~/rne-rebuild-flash] [--reboot] [--dry-run]`：按内置文件名与 SHA-256 白名单恢复 `kernel`；
  - `flash --image <path> --sha256 <hex> [--part kernel] [--reboot] [--dry-run]`：通用单镜像入口，仍强制只允许 `kernel` 与 24 MiB；
  - `reboot`：发送 fastboot `reboot`；
  - 首包丢包重试、短写检查、DATA 分配大小校验、拒绝非 `kernel` 分区、镜像超过 `max-download-size` 拒绝、默认不自动重启。
- 新增 `tools/rne-4.4-kpm-susfs/tests/test_fastboot_recover.py`：10 项离线测试全部通过（`Ran 10 tests ... OK`）；原有 shell mock 回归仍为 `PASS=21 FAIL=0`。
- 项目根目录新增 `.venv`（Python 3.14.7 + pyusb 1.3.1）并已在 `.gitignore` 忽略；运行真机脚本使用 `.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py ...`。
- `tools/camellian-susfs/VERSION`：`0.0.13` → `0.0.14`。

## 使用方式（手机进 fastboot：音量下 + 电源）

```bash
cd /Users/x/code/SukiSU-Ultra
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py probe
.venv/bin/python tools/rne-4.4-kpm-susfs/scripts/fastboot_recover_rne.py recover --target fixedsrc --reboot
# 可选目标：emergency（应急版）、stock（原厂）；不加 --reboot 则写完不重启
```

## 遗留

- 脚本不含 fastboot 下读回校验（LK 不支持简单的读回命令），刷写后依赖重启进系统再用 `adb` 回读或 `preflight_rne.sh` 验证；已在真机验证中完成该闭环。
- `kpm-susfs` 启动失败根因仍未定位，继续不要刷；硬件逐项实测与 A8 列表残留行清理仍在待办。
