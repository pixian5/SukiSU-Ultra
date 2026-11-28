# HMA 对 Play 生效：关闭 `excludeSystemApps` 后 DEVCheck 更新提示消失（**结论已被推翻，见 2150 文档**）

> ⚠️ **更正**：后续实测 Play 重新拉取列表后，AccuBattery、DevCheck、TikTok 三个被屏蔽应用仍显示更新；本文「生效」的结论是 Play 缓存造成的假象。HMA 对 Play 实际无效，详见 [20261128-2150-HMA对Play实际无效](./20261128-2150-HMA对Play实际无效-更新列表仍显示3个应用-Claude-Opus-6.md)。

- 时间：2026-11-28 21:45（GMT+8）
- 设备：Redmi Note 10 5G，HMA（`com.tsng.hidemyapplist`）+ Vector 框架
- 问题：在 HMA 里对 Google Play 隐藏了很多应用（含 DEVCheck），但 Play 仍显示 DEVCheck 的更新

---

## 一、排查

HMA 的 `config.json` 里，`com.android.vending`（Play）的配置是：

```
useWhitelist = false
excludeSystemApps = true     ← 关键
extraAppList = 15 个，包含 flar2.devcheck
```

DEVCheck **确实在隐藏列表里**，但 `excludeSystemApps = true` 让 HMA **不对系统应用注入**，而 Google Play 本身就是系统应用（`/system/priv-app`），所以这条配置对 Play 完全没生效。

---

## 二、修改

把 Play 的 `excludeSystemApps` 改为 `false`：

```json
"com.android.vending": {
  "useWhitelist": false,
  "excludeSystemApps": false,
  "extraAppList": [ ... 15 个，含 flar2.devcheck ]
}
```

写回后重启 Play。

---

## 三、结果

Play「管理应用和设备 → 有可用更新」列表变成：

> 一切就绪
> 您的所有应用都已经是最新版本了

**DEVCheck 的更新提示消失。**

对照验证：DEVCheck 的版本仍是 `5.05`，最后更新时间 `2025-04-30`，**没有被自动更新**。说明不是「更新完了所以不提示」，而是 **HMA 隐藏生效**。

---

## 四、注意

1. Play 的更新列表有一部分来自服务器端（Play 服务器知道设备装了什么）。HMA 过滤的是本地 PM 查询，**如果以后 DEVCheck 的更新提示再次出现，说明服务器端仍知道**，HMA 只能管本地这一层；
2. `excludeSystemApps = false` 会让 HMA 对 Play 这类系统应用也注入，可能有轻微兼容性风险；目前 Play 功能正常，先观察；
3. 同样的思路可以用于其他检测器：**如果目标应用是系统应用，必须关掉 `excludeSystemApps`**，否则配置不生效。

---

## 关联文档

- [HMA 已在 system_server 加载成功，待解锁复测](./20261120-1240-HMA已在system_server加载-待解锁复测-Claude-Opus-6.md)
- [SuSFS 配置后 Ruru 无变化：它检测的是包名，不是 /data/adb 路径](./20261120-1215-SuSFS配置后Ruru无变化-包名检测无法用sus_path解决-Claude-Opus-6.md)
