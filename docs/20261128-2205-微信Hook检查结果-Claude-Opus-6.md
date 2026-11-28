# 微信 Hook 检查：当前没有任何模块作用于微信

- 时间：2026-11-28 22:05（GMT+8）
- 检查对象：`com.tencent.mm`（微信）
- 方法：读 LSPosed/Vector 的模块作用域数据库、模块目录、HMA 配置

## 一、LSPosed/Vector 作用域

`scope` 表里配了微信的模块共 6 个，但**全部处于禁用状态**（`enabled=0`）：

| 模块包名 | 状态 |
| --- | --- |
| `com.asdf51.friend` | 禁用 |
| `miko.client` | 禁用 |
| `im.mingxi.miko` | 禁用 |
| `com.padi.hook.hookqq` | 禁用 |
| `com.xchat` | 禁用 |
| `me.hd.wauxv` | 禁用 |

## 二、Zygisk 模块

`/data/adb/modules/zygisk-module-xfingerprint-pay-wechat`（微信指纹支付 v6.1.0）**存在 `disable` 文件，已禁用**。

## 三、HMA

HMA 的 `config.json` 里没有任何 `com.tencent.mm` 的条目，未对微信生效。

## 四、结论

**当前没有插件 Hook 微信**：

- 6 个 Xposed 模块虽然配了微信作用域，但都关了；
- 微信指纹支付模块也处于禁用状态；
- HMA 没有对微信做任何处理。

微信进程在运行（pid 12965），但没有模块注入。

## 关联文档

- [Ruru 全部隐藏手段无效：最终结论](./20261120-1255-Ruru全部隐藏手段无效-最终结论-Claude-Opus-6.md)
