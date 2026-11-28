# MIUI 短信通知「不能完全展开」的真相：需要两级展开

- 时间：2026-11-28 22:55（GMT+8）
- 设备：Redmi Note 10 5G，MIUI/HyperOS，信息应用为 Google Messages（`com.google.android.apps.messaging`）

## 一、原因

1. **分组通知**：Google Messages 把同一会话的多条短信合并成一组（`groupKey=incoming_message_group_key`），卡片默认只显示摘要；
2. **MIUI 通知样式**：原为「经典样式」（`status_bar_notification_style=0`），只显示一行、不支持展开；
3. 两者叠加，看起来就是「怎么点都展不开」。

## 二、处理

1. 通知样式改为「原生样式」：
   ```
   settings put secure status_bar_notification_style 1
   ```
   也可在 设置 → 通知与控制中心 → 通知显示设置 → 选择「原生样式」。
2. 改完重启 SystemUI 生效。

## 三、展开方法（两级）

1. **第一步**：点通知卡片右上角的箭头（▼），展开分组，显示组内每一条短信的摘要（两行）；
2. **第二步**：点**每条短信右侧的小箭头**（▼），展开该条的全文。

实测第一条短信展开后完整显示了两段验证码内容，并出现「标记为已读」「回复」按钮。

## 四、锁屏的限制

MIUI 对「收到的信息」渠道的锁屏规则只有两项：

- 显示通知，但隐藏内容
- 完全不显示通知

**没有「显示全部内容」**。已把全局 `lock_screen_allow_private_notifications` 改为 1，但该渠道仍受 MIUI 限制；锁屏要看全文需要第三方模块，系统设置做不到。

## 关联文档

- [微信 Hook 检查结果](./20261128-2205-微信Hook检查结果-Claude-Opus-6.md)
