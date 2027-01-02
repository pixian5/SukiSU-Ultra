# 麦芒 6 回锁 bootloader 成功记录（2027-01-03 01:59）

## 结论

- 手机已从解锁状态（`ro.boot.flash.locked=0` / `verifiedbootstate=ORANGE`）回锁成功：
  - `sys.boot_completed=1`
  - `ro.boot.flash.locked=1`
  - `ro.boot.verifiedbootstate=GREEN`
  - `ro.boot.vbmeta.device_state=locked`
  - `ro.userlock=relocked`
- 当前运行原厂内核：`Linux version 4.4.23+ #1 SMP PREEMPT Wed Nov 9 18:08:35 CST 2022 aarch64`。
- 已清除 root/自定义环境：`su` 不存在、`/data/adb` 不存在、无 SukiSU 管理器包；手机可正常启动进入系统。

## 过程摘要

1. 新候选 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`（`bbd3bcec...`）在修正配置后手动重启验证仍未能进入系统，主机侧无 ADB/USB 枚举；随后在 fastboot 下写回正式修复版 `7d8ac540...` 恢复原系统。
2. 按用户要求准备回锁：确认原厂系统恢复、`kernel` 分区写入原厂 `kernel_stock.img`（SHA-256 `a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056`），经回读与重启确认原厂内核启动（`4.4.23+ ... Wed Nov 9 18:08:35 CST 2022`），`/data/adb` 不存在、无 `su`、无 SukiSU 残留。
3. 该机型中国版开发者选项中没有看到「OEM 解锁」开关；只读属性为 `ro.oem_unlock_supported=1`、`ro.boot.flash.locked=0`、`ro.userlock=unlocked`。进入 fastboot 后通过裸 fastboot 协议只读读取：
   - `oem get-bootinfo`：`INFO unlocked`
   - `oem lock-state info`：`FB LockState: LOCKED`、`USER LockState: UNLOCKED`
   - `oem check-rootinfo`：`current status: SAFE`、`old status: SAFE`，各项检查 `SAFE`（`userlock: unlocked` 与当前解锁状态一致）
4. 最后通过裸 fastboot 协议发送 `oem relock` 并在手机屏幕确认；设备自动 factory reset 后重启，ADB 可用，开机验收全部通过。
5. 解锁码未在文档、日志或回复中输出；NVME `USRKEY` 未改动，以后仍可用同一 16 位解锁码 `fastboot oem unlock <码>` 解锁（会清空数据）。

## 经验与边界

- AOSP `fastboot oem ...` 在受限 LK 上会卡住，本轮只读查询与回锁走的是 pyusb 裸 fastboot 协议（本地辅助脚本 `/Users/x/rne-rebuild-flash/relock_rne_raw.py`，不打印解锁码）。
- `oem check-rootinfo` 的顶级 `status: RISK` 是该解锁状态机下的常见输出；判断干净与否应结合 `current status: SAFE`、`old status: SAFE`、各 item 与 `oem lock-state info` 的 `USER LockState: UNLOCKED` 一并看。
- `kpm-susfs` 配置修正版候选仍未能启动，根因尚未定位；当前已回锁并运行原厂内核，后续若再开发 root/SUSHI 需重新解锁并清数据，不能盲目刷未验证镜像。
- 回锁时开发者选项没有「OEM 解锁」开关不必然阻止回锁；本次实际可回锁，但必须确认原厂 kernel、数据干净、`USER LockState: UNLOCKED`、`current status: SAFE`。
