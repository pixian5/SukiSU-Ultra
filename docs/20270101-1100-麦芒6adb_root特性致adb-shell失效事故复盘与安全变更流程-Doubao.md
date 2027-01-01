# 麦芒 6（RNE-AL00）adb_root 特性致 adb-shell 失效事故复盘与安全变更流程

> 时间：2027-01-01 11:00（GMT+8）
> 撰写模型：Doubao
> 设备：HUAWEI 麦芒 6 `RNE-AL00`（hi6250 / Kirin 659，Android 8.0 EMUI 8，内核 4.4.23），USB 序列号 `68UDU17A20011238`
> 事故：启用 SukiSU-Ultra 内核特性 `adb_root` 后，adb shell 全体不可用（动态链接器加载 LD_PRELOAD 库失败），重启后依旧；需物理进安全模式或恢复出厂才能恢复。

---

## 一、一句话结论

**在唯一的日常控制通道（adb shell）上，做了一个会破坏该通道的改动，且事前没有准备任何不依赖 adb shell 的带外恢复手段。**

---

## 二、事故链路复盘

| 步 | 做了什么 | 当时的想法 | 埋下的雷 / 引爆点 |
|---|---|---|---|
| 1 | 通过旧管理器 v4.2.1 的 `selected_main_page` extra + Umount 路径命令注入拿到 root shell，写 allowlist（shell uid 2000 allow_su=1），重启后 `adb shell su -c id` 生效 | 重大突破 | 体系是非标准组合：内核 UAPI6 + 管理器 v4.2.1(UAPI5) + 手工 install 的官方 v4.3.0-r2 ksud；本来就不稳 |
| 2 | 出现异常：`su -c` 子进程域偶发变成 `u:r:shell:s0`、`/data/adb` 偶发 Permission denied | 以为是瞬态 | **风险信号被忽略**，没定性就继续叠加变更 |
| 3 | 执行 `ksud43 install --libadbroot ... --data-path ...`，装出 `/data/adb/ksud`、`/data/adb/ksu/bin/*`、`/data/adb/ksu/lib/libadbroot.so` | 补齐 UAPI6 用户态 | umask 导致 `/data/adb/ksu` 为 `drwx------ root root`（0700），`adb_root` 的库对非 root 目标域不可读 |
| 4 | `ksud feature check adb_root` → `supported` | 以为"可用" | 只代表内核注册了该特性，**不代表本机权限链/构建属性满足** |
| 5 | `feature set adb_root 1` + `feature save` | 顺手开启 | `save` 把状态写进 `/data/adb/ksu/.feature_config` → **持久化**，每次开机重放 |
| 6 | `su -c 'setprop ctl.restart adbd'` | 重启 adbd 让它生效 | 内核 execve hook 对文件名以 `/adbd` 结尾的 exec 注入 `LD_PRELOAD=/data/adb/ksu/lib/libadbroot.so` + `LD_LIBRARY_PATH=/data/adb/ksu/lib`；adbd 本身没被成功提权，但它 spawn 的 `/system/bin/sh` **继承了该环境变量** → 链接器报 `CANNOT LINK EXECUTABLE "/system/bin/sh": library ".../libadbroot.so" not found` → 所有 adb shell 命令当场死光 |
| 7 | 试 `adb root` / `adb pull` / `adb push` 进 /data/adb/ksu | 找后门 | `adbd cannot run as root in production builds`；sync 读写 /data/adb/ksu 全 Permission denied；无路 |
| 8 | 直接 `adb reboot` 赌重启复位 | 重启也许就好 | **错**：ksud 的 post-fs-data（被内核注入进 init.rc）在 adbd 启动前执行 `feature::init_features()`，读 `.feature_config` 重新启用 `adb_root` → adbd 再次被注入 → 死循环。重启前没读启动链 |
| 9 | 事后才写回滚脚本 `r.sh` 推到 `/data/local/tmp/r.sh`、`/sdcard/r`；设计物理安全模式（音量下 ×3）恢复 | 补救 | 预案本该在动手前就有 |

---

## 三、根因分层

### 3.1 直接原因（机制层）

1. **注入方式有污染性**：`kernel/feature/adb_root.c` 的 `setup_ld_preload()` 往 adbd 的 envp 里塞 `LD_PRELOAD`/`LD_LIBRARY_PATH`；这个环境变量会被 adbd 的所有子进程（包括每条 `adb shell` 的 `/system/bin/sh`）继承。只要目标进程读不到那个 .so，**所有 adb shell 命令都会死在动态链接阶段**，连 `su` 都进不去。
2. **库可读性前提不成立**：`is_libadbroot_ok()` 只做 `kern_path` 存在性检查，不检查权限；实际 `/data/adb/ksu` 为 0700 root:root，SELinux Enforcing 下 shell 域也没有读 `ksu_file` 的保证 → ld.so 打不开库。
3. **持久化重放**：`feature save` 写 `/data/adb/ksu/.feature_config`；开机时 ksud post-fs-data 会在 adbd 启动前 `init_features()` 重放（只有 safe mode 才跳过）→ **reboot 不是回滚**。
4. **构建前提不满足**：`ro.debuggable=0` 的生产版 adbd，`adb_root` 本来是给 debug 场景用的特性；在 Android 8 华为 ROM + manual hook 内核上兼容性未验证就开了。

### 3.2 深层原因（流程层）

1. **管理平面 = 实验平面（单点依赖）**：唯一日常通道 adb shell 同时是实验对象 adbd。没有带外通道。
2. **恢复 UI 通道也间接依赖 adb shell**：管理器 v4.2.1(UAPI5) 与内核 UAPI6 不匹配 → `isFullFeatured=false` → 无底栏、不能横滑；所有页面只能靠 `am start --ei selected_main_page N` 跳，而 `am` 又是 adb shell 的子命令 → 事故后管理器这条恢复路也断了。
3. **没有危险变更准入闸门**：必要性评估 / 源码走查 / 前置条件验证 / 快照 / 回滚脚本 / 看门狗 / 单变量复测 / 重启预测 —— 八项全缺。
4. **异常信号未止血就继续叠加变更**：su 域漂移、权限间歇拒绝还没定性，就上了更底层的内核特性。
5. **用重启当赌注**：没预演启动链就 reboot。

---

## 四、这些步骤本应怎么做（正确示范）

### 0. 必要性闸门（最先问）
- `su -c` 已经能执行任意 root 命令；模块安装、授权等都不需要 `adb_root`。
- `adb_root` 的收益只是让 adbd 自身 root、`adb shell` 免 `su` 前缀 —— **收益小、风险大 → 直接不做**。
- 若坚持要做，必须走完下面 1~7。

### 1. 源码走查（本地 repo 直接 `git show v4.3.0-r2:<path>`）
- `kernel/feature/adb_root.c`：`is_exec_adbd` 按后缀 `/adbd` 匹配；`is_libadbroot_ok` 只查存在；`setup_ld_preload` 注入两个环境变量（会被子进程继承）。
- `userspace/ksud/src/feature.rs`：配置路径 `WORKING_DIR/.feature_config`（即 `/data/adb/ksu/.feature_config`）。
- `userspace/ksud/src/init_event.rs`：post-fs-data 中先判断 `is_safe_mode()`，safe mode 直接 early return（跳过 `init_features()` / 模块脚本）。
- `userspace/ksud/src/utils.rs`：`is_safe_mode()` = `persist.sys.safemode=1` / `ro.sys.safemode=1` / 内核安全模式。
- `kernel/runtime/ksud_integration.c`：内核安全模式 = 开机时音量下键按下 ≥3 次（`ksu_handle_input_handle_event`）。
- `kernel/core/init.c` & `kernel/runtime/boot_event.c`：allowlist 由内核侧加载（不受 ksud 安全模式影响）→ 安全模式下 `su -c` 大概率仍可用。

### 2. 前置条件验证（启用前，一票否决）
```sh
su -c 'ls -laZ /data/adb /data/adb/ksu /data/adb/ksu/lib'          # 0700 即不满足
su -Z u:r:shell:s0 -c 'head -c 4 /data/adb/ksu/lib/libadbroot.so | wc -c'  # 模拟 shell 域读库，须=4
su -c 'dmesg | grep -i "avc.*denied" | tail'                        # 看 SELinux 拒绝
getprop ro.debuggable                                               # 生产版=0 要重点评估
```
任何一项不过 → **不开**。

### 3. 先回滚、后执行：三件套
- **快照**：`su -c '/data/adb/ksu/bin/busybox tar czf /sdcard/ksu_golden.tgz -C /data/adb ksu ksud'`，`adb pull` 回 Mac；记下 allowlist sha256、ksud md5。
- **回滚脚本先写好并干跑**：`/data/local/tmp/r.sh`（`feature set adb_root 0` → `feature save` → `feature get --config` 校验 0 → chmod → `setprop ctl.restart adbd`），先把 setprop 注释掉跑一遍确认前半段正常。
- **死手看门狗（关键）**：变更前用 `su -c` 起后台定时器，N 秒内没看到心跳文件就自动回滚；它跑在 root/ksu 域，**不依赖 adb shell 存活**：
```sh
su -c 'rm -f /data/local/tmp/keepok; setsid sh -c "sleep 60; [ -f /data/local/tmp/keepok ] || { /data/adb/ksud feature set adb_root 0; /data/adb/ksud feature save; setprop ctl.restart adbd; }" >/dev/null 2>&1 </dev/null &'
```

### 4. 单变量 + 立即复测
- 一次只改一个开关。
- 改完立刻**新开** adb shell 跑黄金三连（见第六节）；异常立即回滚，不解释、不重启。

### 5. 重启预测规则
- 重启前把"开机早期会重放的状态"全部列出并确认已恢复中立：`.feature_config`、模块脚本、init rc 注入、已安装的 extra 特性。
- 有持久化未回滚 → **绝不重启**。

### 6. 带外通道先验证再用
- 本机独立于 adb shell 的恢复手段只有：**物理按键安全模式（音量下 ×3 开机）**、**恢复出厂**、**fastboot/recovery**（本机 fastboot flash 被拒 Command not allowed、recovery 无 adb → 不可用）。
- 依赖 adb shell 的"恢复入口"（`am start` 打开管理器隐藏页）不算带外。

---

## 五、通用安全变更 SOP（红线 + 变更单）

### 五条红线
- **R1** 不在唯一控制通道上做可能破坏它的变更；除非带外恢复通道已验证可用。
- **R2** 危险变更必须「先回滚、后执行」：快照 + 回滚脚本 + 看门狗三件套齐了才动手。
- **R3** 一次只改一个变量；改完 30 秒内新会话验证黄金三连，异常立即回滚。
- **R4** 重启不是回滚；重启前预演启动链（post-fs-data → init services → adbd），确认无持久化状态重放。
- **R5** 出现无法解释的异常（域漂移、权限时好时坏）→ 先定性止血，不叠加变更。

### 变更单模板（动手前填）
1. 变更目的 / 必要性；不改的替代方案
2. 涉及源码路径与关键函数（已读）
3. 前置条件验证命令与结果（全绿才继续）
4. 预期效果与失败模式
5. 回滚命令（已验证）
6. 带外恢复通道（当前是否可用）
7. 看门狗命令（已启动）
8. 验证通过标准（黄金三连输出）

---

## 六、麦芒 6 黄金状态基线（以后每次改完对照）

| 项 | 期望值 |
|---|---|
| `adb shell id` | `uid=2000(shell) ...` |
| `adb shell su -c id` | `uid=0(root) gid=0(root) groups=0(root) context=u:r:ksu:s0` |
| `adb shell su -c cat /proc/self/attr/current` | `u:r:ksu:s0`（连续 10 次稳定，不漂移） |
| allowlist | `/data/adb/ksu/.allowlist` 792 B，sha256 `b5e1bcd3064d1f1d03f25301531ac7224a3bffec98a2d3c031f1c8448e73f44a` |
| ksud | `/data/adb/ksud --version` → `ksud 4.3.0-r2 (uapi: 6)`，md5 `87aadb73bf50bd34e64056e38458c54b` |
| adb_root 特性 | get = 0 且 `--config` = 0（**永不再开**） |
| 目录权限 | `/data/adb/ksu` 至少 0755，`lib/libadbroot.so` 0644（纵深防御，不保证 SELinux 放行） |
| 管理器 | 官方 v4.2.1（40994）保持安装（crown 正常） |

任何一项漂移 → 停止加法，先回滚/复测。

---

## 七、事故后的恢复路径（已准备）

1. 手机重启时**连续按音量下键 ≥3 次**进内核安全模式（屏幕左下角显示「安全模式」为准）→ ksud post-fs-data early return，不加载 `.feature_config` → adbd 干净 → adb shell 恢复。
2. 回到 Mac 环境后执行：`adb shell su -c 'sh /data/local/tmp/r.sh'`（脚本已在手机；日志写 `/data/local/tmp/fix_root.log`）。
3. 验证：`adb shell id` = 2000；`adb shell su -c id` = root；`/data/local/tmp/fix_root.log` 中 `feature get adb_root --config` = 0。
4. 重启正常系统（非安全模式），再跑黄金三连 + config 校验。
5. 兜底：安全模式下若 `su` 也失效（概率极小）→ 恢复出厂 + 重走注入配方（步骤均有记录；内核 KSU 在 boot 分区不受清数据影响）；或尝试 `pm enable com.sukisu.ultra` 再走管理器 UI。

---

## 八、下次动手前的口头预告（对用户）

任何可能断 adb 的改动前，先跟用户说清三件事：改什么、成功标准是什么、失败时用户要做什么物理操作（例如：重启并按音量下 ×3 进安全模式）。用户的手机和时间是最后一道恢复通道，不能把用户蒙在鼓里赌。
