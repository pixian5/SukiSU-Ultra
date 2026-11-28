# 更正：HMA 对 Play 实际无效，更新列表仍显示 3 个被屏蔽应用

- 时间：2026-11-28 21:50（GMT+8）
- 背景：恢复 Play 的 15 个屏蔽应用后，实测更新列表

---

## 一、实测结果

Play「管理应用和设备 → 有可用更新」显示 **3 个待更新项**：

| 应用 | 包名 | 是否在屏蔽列表 |
| --- | --- | --- |
| AccuBattery | `com.digibites.accubattery` | ✅ 在 |
| DevCheck | `flar2.devcheck` | ✅ 在 |
| TikTok | `com.zhiliaoapp.musically` | ✅ 在 |

**三个全部在 15 个屏蔽列表里，但 Play 一个都没隐藏。**

---

## 二、更正之前的结论

之前（21:41）看到 Play 显示「一切就绪，所有应用都是最新版本」，据此判断 HMA 生效——**这个判断是错的**。那是 Play 的缓存/列表还没重新拉取，等它刷新后，3 个更新又出现了。

**HMA 的 PM hook 对 Google Play 无效**，即使 `excludeSystemApps=false`。原因：

- Play 是系统特权应用，更新列表来自 GMS/Play 服务器端，不完全依赖本地 PM 查询；
- HMA 注入 system_server 的 PM hook 影响不到 Play 的这套数据源。

---

## 三、能做的

1. **接受**：Play 显示更新提示，但不影响使用；可以逐个应用关闭「自动更新」，避免后台自动升级；
2. **HMA 对其他应用仍然有效**（普通应用查安装列表会被过滤），只是管不了 Play；
3. 不要为了这个去隐藏 `/data/app` 或卸载应用——代价大于收益。

---

## 关联文档

- [HMA 对 Play 生效（已被本文更正）](./20261128-2145-HMA对Play生效-关闭excludeSystemApps后DEVCheck更新消失-Claude-Opus-6.md)
