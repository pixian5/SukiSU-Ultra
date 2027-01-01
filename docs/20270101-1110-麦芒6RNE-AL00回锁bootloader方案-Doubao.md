# 麦芒 6（RNE-AL00）回锁 bootloader 方案（仅方案，未执行）

> 时间：2027-01-01 11:10（GMT+8）
> 撰写模型：Doubao
> 设备：HUAWEI 麦芒 6 `RNE-AL00`（hi6250 / Kirin 659，Android 8.0 EMUI 8，内核 4.4.23），USB 序列号 `68UDU17A20011238`
> 状态：**只制定方案，未对手机执行任何操作**（用户原话「先别给解锁，只是制定方案」）。
> 目标：把当前 **已解锁（unlocked / ORANGE）** 的 bootloader 安全回锁成 **relocked** 状态（原厂内核、无 root、干净数据），同时**保留以后随时能再用自选解锁码解开**的能力。

---

## 0. 现状事实（方案依据）

| 项 | 当前状态 / 事实 | 来源 |
| --- | --- | --- |
| 启动锁 | `userlock=unlocked bootlock=unlocked`，`ro.boot.verifiedbootstate=ORANGE`（已解锁） | 轨迹实测 + 可行性与成功记录两文 |
| 解锁方式 | 当初走 GhostLock 路线：改 NVME `mmcblk0p7` 7 副本的 `USRKEY` 为**自选 16 位码**的 `SHA256(code,16)` → `fastboot oem unlock <码>` 成功（`OKAY`）→ factory reset | `docs/20261231-2303-…`、轨迹 |
| 解锁码 | 自选 16 位码（`RNEAL…` 那个）。**明文不入库**，只在本地密码管理器/离线文件；nvme 里的 `USRKEY` 只是它的 SHA256 | 同上 |
| kernel 分区 | `mmcblk0p30`（24 MiB），当前是自编 SukiSU 内核（`kernel_sukisu_4.4.23.img`，sha256 `5a1bac55…ade5`） | `docs/20270101-0216-…` |
| 其它分区 | `ramdisk`(p31)、`recovery_ramdisk`(p32)、`recovery_vbmeta`(p37)、`vbmeta`(p38)、system/vendor 等均为原厂；解锁时只动过 nvme/oeminfo 锁状态与之后 dd 的 kernel | 备份 + 轨迹 |
| fastboot flash | 实测 `fastboot flash …` 返回 `FAILED (remote: 'Command not allowed')`；改分区只能靠 root 的 `su dd` | 轨迹（可行性文档） |
| 原厂备份 | `/Users/x/Doubao/chats/2026-12-31/new-chat-1/nv_backup_rne_al00/`（24 分区 img + `SHA256SUMS.txt` + `by_name.txt`）：`kernel.img` sha256 `a673eb2f…`、`ramdisk.img` `215d973c…`、`vbmeta.img` `5ea69104…`、`recovery_ramdisk.img` `6e539be5…`、`recovery_vbmeta.img` `797a35eb…`、`fastboot.img` `44dff94c…` | 备份目录 |
| `fastboot.img` 回锁实现（字符串初判） | 命令表含 `oem relock` / `flashing lock`；有 `FAILpassword not match`、`FAILcheck password failed!`、`You choose not to lock the phone`、`INFOThe device will reboot and do factory reset...`、`PHONE Relocked`、`userlock=relocked`/`bootlock=relocked`、`seclock: relocked`；错 5 次码 `device will reboot after 30S due to 5 times of wrong key`；另有 `FAILroot type is risk` / `FAILstat not match` 失败分支 | 对 `nv_backup_rne_al00/fastboot.img` 做 `strings`（离线，未动手机） |
| 当前遗留状态 | 上一轮开启 `adb_root` 特性导致 **adb shell 目前不可用**（所有 `adb shell` 子在动态链接阶段就死）；已备好 `/data/local/tmp/r.sh`、`/sdcard/r`，待用户按「音量下 ×3」进安全模式后执行一条 `su -c 'sh /data/local/tmp/r.sh'` 恢复 | 上一轮复盘 |

> 结论：**回锁在原理上可行且可逆**——回锁不碰 NVME，`USRKEY` 还在，所以以后 `fastboot oem unlock <同一个 16 位码>` 仍然有效（每次解锁会先 factory reset 清数据）。风险集中在「回锁前系统/分区是否完全原厂干净」和「错误重试把状态搞乱」。

---

## 1. 方案选型

| 方案 | 内容 | 评价 |
| --- | --- | --- |
| **A（推荐，即用户要的「重新锁上」）** | 恢复原厂 kernel → 恢复出厂 → `fastboot oem relock <16位码>` → 验收 | 满足「锁回原厂状态 + 以后能解锁」。一次性清数据；失败可用解锁码兜底 |
| **B（只去 root，不回锁）** | 仅恢复原厂 kernel + 恢复出厂，BL 保持 unlocked | 零锁死风险、随时可 root；但开机仍有「设备已解锁」警告、安全类 App 可能仍判不安全。若用户真正想要的是「干净无 root」而非「锁状态」，选这个更省事 |
| **C（禁止）** | 第三方回锁工具 / 手刷 `oeminfo`、`nvme`、`fastboot`、`xloader` | 高概率变砖、丢失解锁能力，直接排除 |

> 本方案按 **方案 A** 展开；如果用户拍板只要 B，跳过阶段 E 即可。

---

## 2. 回锁前必须成立的 8 条前提（缺一不可，全部打勾才能进阶段 E）

- **P1 控制通道恢复**：adb shell 已通过安全模式恢复，`adb shell id`=2000 且 `adb shell su -c id`=root（`u:r:ksu:s0`）连续稳定；`adb_root` 特性 config=0。
- **P2 解锁码在手且双备份**：16 位自选码写在密码管理器 + 纸质各一份；**绝不写进 git 仓库/公开文档**（本仓库是公开分叉）。可用 `SHA256(code,16)` 与备份 `nvme.img` 里的 `USRKEY` 对照验算，确认没记错。
- **P3 原厂镜像校验通过**：`nv_backup_rne_al00/` 下 `shasum -a 256 -c SHA256SUMS.txt` 全 OK；重点 `kernel.img`=`a673eb2f…`、`ramdisk.img`=`215d973c…`、`vbmeta.img`=`5ea69104…`，备份文件别被改动/丢失。
- **P4 fastboot 只读基线**（进 fastboot 后只读，安全）：记录 `fastboot oem get-bootinfo`（应显示 `PHONE Unlocked` + `FRP Unlock`）、`fastboot oem lock-state info`、`fastboot oem check-rootinfo` 的原始输出并存档。
- **P5 数据备份 & 拔卡**：回锁会 factory reset，照片/联系人/微信等用户自备；拔掉外部 SD 卡（避免卡里遗留 root 工具包被判定环境不干净）。
- **P6 环境就绪**：电量 ≥50%，USB 线直连 Mac（不经 hub），`~/Library/Android/sdk/platform-tools/fastboot` 可用；手边能按手机音量键/电源键做屏幕确认。
- **P7 分区对表确认「除 kernel 外全原厂」**：解锁态 + root 下逐项 `sha256sum` 回读 `ramdisk`、`recovery_ramdisk`、`recovery_vbmeta`、`vbmeta` 与原厂一致；`kernel` 当前是自定义（预期 `5a1bac55…`）→ 阶段 C 换回原厂。
- **P8 纪律**：`oem relock` **只执行一次**；任何 `FAIL…` 都不连试（错 5 次码会强制 30 秒后重启并计数风险）；失败先停下来对错误再决定。

---

## 3. 执行步骤（分阶段，带判据与失败分支）

### 阶段 A：恢复控制通道（上一轮遗留，先做）
1. 用户配合：重启手机，黑屏后/华为 logo 出现时**连续按音量下键 ≥3 次**进入内核安全模式（屏幕左下角显示「安全模式」）。
2. ksud 跳过特性配置 → adbd 恢复正常 → 执行：`adb shell su -c 'sh /data/local/tmp/r.sh'`（脚本已推到手机，内容：`feature set adb_root 0` → `feature save` → 校验 config=0 → `chmod` → `setprop ctl.restart adbd`）。
3. 看 `/data/local/tmp/fix_root.log`；`adb shell id`=2000；`adb shell su -c id`=root/ksu；10 次连续 `su -c 'cat /proc/self/attr/current'` 稳定 `u:r:ksu:s0`。
4. 正常重启（非安全模式），复验黄金三连 + `feature get adb_root --config`=0。
- **判据**：`su` 可用且稳定；`adb_root` 已关。失败 → 停止，先解决通道问题，不进后续阶段。

### 阶段 B：只读预检（不动数据）
```sh
# B1 校验本机备份
cd "/Users/x/Doubao/chats/2026-12-31/new-chat-1/nv_backup_rne_al00" && shasum -a 256 -c SHA256SUMS.txt
# B2 手机当前分区回读（解锁态+root）
adb shell su -c 'for p in kernel ramdisk recovery_ramdisk recovery_vbmeta vbmeta; do echo -n "$p "; sha256sum /dev/block/bootdevice/by-name/$p; done'
# B3 进 fastboot 只读采集（关机→按住音量下+插 USB）
fastboot devices
fastboot oem get-bootinfo
fastboot oem lock-state info
fastboot oem check-rootinfo
```
- 期望：B2 里 ramdisk/recovery_*/vbmeta 与原厂备份一致，kernel 是自定义 `5a1bac55…`；B3 显示 `PHONE Unlocked`、`FRP Unlock`。
- （可选）离线反汇编复核 `oem relock`（本方案已用 strings 初判）：确认它复用 USRKEY 校验、需屏幕确认、会 wipe_data、是否额外查 `rootinfo`/`FRP`（`FAILroot type is risk`、`FAILstat not match` 提示要干净原厂）。
- **判据**：全部符合预期；任何一项不符先记录并停手分析。

### 阶段 C：还原原厂 kernel（趁还有 root）
```sh
# C1 推送并核对
adb push "/Users/x/Doubao/chats/2026-12-31/new-chat-1/nv_backup_rne_al00/kernel.img" /data/local/tmp/stock_kernel.img
adb shell su -c 'sha256sum /data/local/tmp/stock_kernel.img'   # 必须 == a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056
# C2 写入 kernel 分区（by-name/kernel → mmcblk0p30，24 MiB；写前确认路径！）
adb shell su -c 'dd if=/data/local/tmp/stock_kernel.img of=/dev/block/bootdevice/by-name/kernel bs=4096 conv=fsync'
# C3 回读校验
adb shell su -c 'sha256sum /dev/block/bootdevice/by-name/kernel'  # 必须 == a673eb2f…
# C4 重启
adb reboot
```
- **判据**：重启后正常进系统，`uname -a` 是原厂 4.4.23 串；无 root（`adb shell su` 不可用）、无 SukiSU 管理器效果；`ro.boot.verifiedbootstate`=ORANGE（BL 仍解锁，正常）。
- **失败**：dd 报错/校验不一致/开不了机 → 别慌，进 fastboot 用解锁码重解锁一次（见阶段 G）再排查；bootloader 仍 unlocked，可用性不受影响。

### 阶段 D：恢复出厂，清干净 /data
1. 拔掉 SD 卡；在系统里走「设置 → 恢复出厂设置」（或 Recovery 三键清 userdata；**不要**回锁后再清）。
2. 过开机向导；进「开发者选项」确认 **OEM 解锁 开关 = 开**（对应 fastboot 的 `FRP Unlock` 状态，回锁 `stat not match` 常见诱因就是它关了）；可顺手打开 USB 调试方便只读查状态。
3. 复核干净：`adb shell getprop ro.boot.verifiedbootstate`=orange；`adb shell ls /data/adb` 不存在；无 SukiSU/残留 APK；无 su。
- **判据**：原厂系统全新可用、无 root 痕迹、OEM 解锁开关开着。

### 阶段 E：执行回锁（单向门，P1–P8 + 阶段 B/C/D 全绿才做）
```sh
# E1 关机，按住音量下 + 插 USB 进 fastboot
fastboot devices
fastboot oem get-bootinfo          # 再确认 PHONE Unlocked + FRP Unlock；FRP Lock 就回系统开 OEM 解锁+恢复出厂再来
# E2 回锁（把 <code> 换成 16 位自选解锁码，明文不写进任何文档）
fastboot oem relock <code>
```
- 预期：手机屏幕弹确认（音量键选确认项、电源键确认）→ `INFOThe device will reboot and do factory reset...` → 重启，状态变为 `PHONE Relocked` / `bootlock=relocked` / `userlock=relocked`。
- **失败分支（任一都立即停手，不连续重试）**：

| 输出 | 含义 | 处理 |
| --- | --- | --- |
| `FAILpassword not match` / `FAILcheck password failed!` | 码错（脚本/记忆出错；错 5 次强制 30s 后重启） | 停止；用 `SHA256(code,16)` 与 `nvme.img` 的 USRKEY 本地验算核对码，确认无误且仅剩次数足够再试一次 |
| `FAILstat not match` | 状态不匹配（多见于 FRP Lock / OEM 解锁开关没开 / 系统不干净） | 回系统开「OEM 解锁」开关 + 恢复出厂后再来（社区同款报错处理） |
| `FAILroot type is risk` | root/篡改状态未清（kernel 还是非原厂 / 未恢复出厂 / 有残留） | 回阶段 C/D 检查：kernel 是否原厂 `a673eb2f…`、是否恢复出厂 |
| `Command not allowed` | 该 fastboot 不允许此命令（与字符串初判不符） | 停手汇报，不绕过 |

### 阶段 F：回锁验收
1. 首次开机：不应再出现橙色「设备已解锁」警告；正常过向导（如出现系统校验失败/进 eRecovery → 立刻走阶段 G 解锁兜底，不硬撑）。
2. 属性核对（开 USB 调试后 adb 只读或 fastboot 里看）：
   - `fastboot oem get-bootinfo` → `PHONE Relocked`
   - `adb shell getprop ro.boot.bootlock` → `locked`/`relocked`；`ro.boot.flash.locked` → `1`；`ro.boot.verifiedbootstate` → `green`
   - `adb shell su` 不存在；无 SukiSU 管理器；`/data/adb` 不存在
3. 功能自查：WiFi、通话、相机、指纹/传感器、充电正常（modem/persist 没动过，应无碍）。
4. 把上述输出/截图存档进 `docs/` 与本地方案记录。
- **判据**：全绿即完成回锁。

### 阶段 G：逃生 / 回滚（回锁后任何异常）
1. **主逃生门**：即使系统校验失败进不去，fastboot 分区没动过 → 关机后按住音量下 + 插 USB 进 fastboot → `fastboot oem unlock <同一个 16 位码>` → 手机确认 → 自动 factory reset → 回到 unlocked（ORANGE），系统重新可启动/可刷自定义内核。**回锁不改 NVME `USRKEY`，所以码永远有效。**
2. fastboot 不识别：换线/换 USB 口/重开终端重试 `fastboot devices`；Mac 用 SDK 里那把 fastboot。
3. 极端情况（本轮不会碰 fastboot/xloader 分区，理论上不会遇到）：拆机短接/COM1.0 重写 NVME（PotatoNV 类）——最后手段，不列入常规路径。
4. 回锁后校验失败时**不要反复重启、不要乱刷**，直接执行第 1 条解锁兜底。

### 阶段 H：把「以后容易解锁」固化下来（回锁后/回锁前做都行）
- **H1 解锁能力的唯一来源**：16 位自选码（`USRKEY=SHA256(code)` 在 NVME 的 7 份副本里）。所以：
  - 码存三处：密码管理器 + Mac 本地文本（`chmod 600`，放 `~/.config/` 之类，不进 git）+ 纸质；
  - **禁止**：刷 `fastboot`/`xloader`、手刷 `oeminfo`/`nvme`、用第三方回锁工具、升级 EMUI/OTA（EMUI 10 直接移除 user unlock，且 OTA 可能重写锁状态策略）；关闭系统自动更新。
- **H2 固定恢复工具包目录**（建议 `~/rne-al00-recovery-kit/`）：
  - `unlock_code.txt`（明文码，git 忽略）
  - `stock/`：`kernel.img`、`ramdisk.img`、`vbmeta.img`、`recovery_ramdisk.img`、`recovery_vbmeta.img`、`SHA256SUMS.txt`
  - `custom/`：`kernel_sukisu_4.4.23.img`、`magisk_patched_ramdisk_v2.img`
  - `nvme/`：`nvme.img`、`nvme_new.img`、`nvetool`、`nvetool.c`、`write1.cmds`
  - `scripts/`：`unlock.sh`、`relock.sh`（打印命令、要求手输码确认，非全自动）
  - `再解锁SOP.md`：一页纸流程（解锁 → 临时 root → dd kernel/ramdisk → 装管理器 → allowlist），照做 10 分钟能解 + 重新 root
  - 同套文件加密打包放云盘一份（异地）
- **H3 可选彩排（推荐）**：回锁验收通过后，择日做一次「解锁 → 再回锁」闭环演练（会清数据两次），把输出存档 → 把「以后容易解」从假设变实证。
- **H4 文档化**：本方案 + 实测输出 + 解锁步骤写进 `docs/`、`经验/`；`README` 进度与下一步同步。

---

## 4. 风险登记表

| 风险 | 概率 | 影响 | 缓解 | 触发后动作 |
| --- | --- | --- | --- | --- |
| 回锁后 verified boot 校验失败（有非原厂分区） | 中低 | 开不了机/进 eRecovery | 回锁前逐分区 sha256 对原厂 + kernel 回读校验 + 恢复出厂 | 阶段 G：fastboot 解锁重开，再排查 |
| `oem relock` 被拒（stat not match / root type risk） | 中 | 回锁失败，状态未变 | 恢复出厂 + OEM 解锁开关开 + 原厂 kernel；错误不连试 | 按错误分支表处理，最多一次重试 |
| 码记错触发 5 次限制 | 低 | 强制重启 30s，次数浪费 | 码三份备份 + 本地 SHA256 验算 | 停手核对，不硬试 |
| 回锁过程断电/掉线 | 低 | 状态不一致 | 电量 ≥50%、线直连、别动线 | 重新进 fastboot 看状态，必要时解锁兜底 |
| NVME/oeminfo 被误写 | 极低 | 变砖/丢解锁码 | 红线：绝不手刷这些分区，只信 `oem relock` | 拆机短接/COM1.0 最后手段 |
| 以后 OTA 到 EMUI9/10 | 中（若开了自动更新） | 解锁入口可能被移除 | 关闭系统更新/自动下载 | 未升级前保留解锁能力；升级后风险自担 |
| 截图/文档泄露解锁码 | 低 | 别人可解锁你手机（会清数据） | 码永不进 git/文档/截图 | 一旦泄露：重新解锁一次改 NVME USRKEY 换新码（走 GhostLock 写入流程） |
| 当前 adb 不可用 | 已发生 | 无法开始 | 阶段 A 安全模式恢复（已备脚本） | 按复盘文档执行 |

---

## 5. 明确不做（红线）

- 本次**只出方案，不动手机**；等用户明确说「开始/执行」再按阶段 A→H 走。
- 不把 16 位解锁码明文写进任何 git 文件、issue、聊天以外的公开处。
- 不手刷 `oeminfo` / `nvme` / `fastboot` / `xloader`；不用第三方回锁工具。
- 不在非原厂/非干净/FRP Lock 状态下反复尝试 `oem relock`。
- 回锁要在恢复原厂 kernel 并恢复出厂**之后**做，顺序不能反（先回锁再换内核会直接校验失败）。

---

## 6. 待用户确认的 3 件事

1. 选 **方案 A（回锁 bootloader，会清数据）** 还是 **方案 B（只去 root 不回锁）**；
2. 确认接受「回锁/解锁都会清空手机数据」，个人资料自行备份；
3. 约定执行时间（手机 + Mac 在手约 30 分钟，中途需要你在手机上按音量键确认 1~2 次，以及先做阶段 A 的「安全模式音量下×3」恢复 adb）。
