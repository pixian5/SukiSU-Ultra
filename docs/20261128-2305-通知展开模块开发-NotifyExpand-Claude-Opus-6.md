# 自研通知展开模块 NotifyExpand（LSPosed）

- 时间：2026-11-28 23:05（GMT+8）
- 目标：让 Android 13 / MIUI 的通知默认展开显示全文（Auto Expand 要求 Android 15，用不了）

## 一、实现

- 模块包名：`com.example.notifyexpand`
- Hook 点：`com.android.systemui.statusbar.notification.row.ExpandableNotificationRow`
  - `setSystemExpanded(boolean)` → 参数强制 `true`
  - `setUserExpanded(boolean, boolean)` → 第一个参数强制 `true`
- 入口：`assets/xposed_init` → `com.example.notifyexpand.MainHook`
- 清单：`xposedscope=com.android.systemui`、`xposedminversion=93`

## 二、编译方式

不依赖 Gradle，手工编译：

1. `javac --release 11` 编译桩类（`de.robv.android.xposed.*`、`callbacks.XC_LoadPackage`）和模块源码；
2. `d8` 转 dex；
3. `aapt2 link` 生成 APK；
4. 手工加入 `classes.dex` 与 `assets/xposed_init`；
5. `zipalign` + `apksigner` 签名。

**踩坑**：第一版把 `LoadPackageParam` 放在 `IXposedHookLoadPackage` 内部，与官方 API 的 `callbacks.XC_LoadPackage.LoadPackageParam` 不一致，LSPosed 报 `AbstractMethodError`；修正包结构后正常。

## 三、验证进展

- LSPosed/Vector 日志确认：

```
Loading legacy module com.example.notifyexpand
NotifyExpand: loaded in SystemUI
NotifyExpand: found com.android.systemui.statusbar.notification.row.ExpandableNotificationRow
NotifyExpand: hooks installed
```

- 模块已安装、启用，作用域为 `com.android.systemui`；
- 待解锁后实测通知是否默认展开（截图时手机处于锁屏，无法自动解锁）。

## 三·补充：第二轮调整

第一版只在 `ExpandableNotificationRow` 上 Hook，日志显示 MIUI 根本不会以 `false` 调用 `setSystemExpanded` / `setExpanded`，只调了 `setExpandable(false)`。于是追加：

- Hook `ExpandableNotificationRow.bind` 的 `after`，强制 `setExpanded(true)`；
- Hook `NotificationStackScrollLayout.updateChild` 的 `after`，对 child 调 `setExpanded(true)`；
- 继续保留 `setExpandable`、`setGroupExpanded` 的强制 true。

`NotificationStackScrollLayout` 类已确认存在（日志 `found stack`），Hook 安装成功。

## 四、可能的问题

- MIUI 的 SystemUI 如果重命名了 `ExpandableNotificationRow`，Hook 会失效，需要按日志调整类名；
- 分组通知（GroupSummary）可能需要额外 Hook `setGroupExpanded`；
- 如果展开后布局异常，可以只保留 `setSystemExpanded`。

## 五、产物

- 源码：`tools/notify-expand/`
- APK：`tools/notify-expand/NotifyExpand.apk`（13 KB）
