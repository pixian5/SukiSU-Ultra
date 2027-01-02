# 麦芒 6 kpm-susfs 补丁 hunk 计数修复与构建门禁（2027-01-03 00:17）

## 结论

- 上一轮候选镜像已通过 `verify.sh` 静态校验（`image_size=25165824`、`comp_size=13821073`、`raw_size=39759440`、`VERIFY_OK`；因 macOS 无可用 kptools 打印 WARN，kptools 结果来自容器记录 `patched=true`）。
- 复核“容器应用补丁后 `dynamic_sig_fallback.c` 缺 `ksu_sig_fallback_init/exit`”问题时，定位到仓库补丁本身的缺陷：`patches/hi6250-4.4.23-sukisu-kpm-susfs.patch` 中 `+++ b/drivers/kernelsu/extension/dynamic_sig_fallback.c` 的 hunk 头为 `@@ -0,0 +1,256 @@`，但实际新增行有 265 行。GNU `patch` 按 hunk 头只消费前 256 行，末尾 9 行（含 `ksu_sig_fallback_init()` 与 `ksu_sig_fallback_exit()`）被截掉且不报错，导致干净源码树构建时链接失败。
- 已将 hunk 头修正为 `@@ -0,0 +1,265 @@`；在 DevStation 容器用**干净源码树**重新应用修正后的补丁：`PATCH_RC=0`、无 `.rej/.orig`，`dynamic_sig_fallback.c` 为 265 行，257 行 `void __init ksu_sig_fallback_init(void)`、262 行 `void __exit ksu_sig_fallback_exit(void)` 均存在。
- 同时纠正上一轮文档中的产物大小笔误：裸 `Image` 为 39,529,792 B，`Image-kp` 为 39,759,440 B（之前两个数字写反了）；最终镜像 `verify.sh` 解压 raw 大小 39,759,440 B 与 `Image-kp` 一致。
- 本轮未对手机执行重启、关机、刷写或分区写入操作；手机仍正常运行正式修复版 `7d8ac540...`（已只读核对 `sys.boot_completed=1`、`RNE-AL00 8.0.0.378(C00)`、内核 `4.4.23 #1 ... Sat Jan 2 22:34:40 CST 2027`）。

## 修改内容

- `tools/rne-4.4-kpm-susfs/patches/hi6250-4.4.23-sukisu-kpm-susfs.patch`：`dynamic_sig_fallback.c` 新文件 hunk 头 `+1,256` → `+1,265`。
- `tools/rne-4.4-kpm-susfs/scripts/build_kernel.sh`：应用补丁后新增强门禁：
  - 若源码树存在 `*.rej`/`*.orig` 直接失败；
  - 校验 `dynamic_sig_fallback.c` 含 `void __init ksu_sig_fallback_init(void)`、`void __exit ksu_sig_fallback_exit(void)` 与 `candidate_path`，缺失则 `PATCH GUARD FAILED`。
- `tools/rne-4.4-kpm-susfs/tests/test_rne_scripts.sh`：新增第 23 项回归测试，校验补丁中 `dynamic_sig_fallback.c` hunk 行数与实际 `+` 行一致（265）、含两个初始化函数，且 `build_kernel.sh` 存在补丁完整性门禁；实测 `PASS=23 FAIL=0`。
- 修正上一轮文档/工具 README 中 `Image` 与 `Image-kp` 大小笔误。
- `tools/camellian-susfs/VERSION`：`0.0.17` → `0.0.18`。

## 验证证据

- 本地补丁 SHA-256：`8a303866bfb8c602f723bf33eeacbb9333b8bc12110c5a05885e8ae3d7d72433`（修复前 `5bcf1643...cb3d`）。
- 容器内修正补丁 SHA-256 与本地一致：`8a303866...d72433`；干净源码树应用日志 `/root/rne/kpm-fix/patch-verify2.log`，末行 `PATCH_RC=0`；无 reject。
- 现有候选镜像 `/Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`（`bbd3bcec...`）未变，仍为**未刷入待验证**状态；本次修复解决的是仓库一键构建可复现性问题，不改变已取回镜像。

## 下一步

- 重新从干净源码树构建验证 `build_kernel.sh` 可一键产出（可选，需 4–5 分钟编译窗口；当前已有候选哈希不变）。
- 新候选真机启动验证仍需用户明确授权与安全窗口；若验证前需任何重启/刷写，必须遵守既有安全限制；旧 `aefdb584...` 镜像继续禁刷。

## 后续复核修正（2027-01-03 00:38）

- `build_kernel.sh` 原门禁只在首次展开源码时运行，已有 `.repro_ready` 可跳过检查；另 `find | grep -q` 会把 find 遍历失败误当作无 reject。现抽出 `scripts/check_patch_tree.sh`，每轮构建都验证 `.rej/.orig` 扫描成功、关键内容存在，并核对缓存 `.repro_patch_sha256`。缺指纹或与当前补丁不符时明确失败，提示删除 `$WORK/src` 后重跑；不自动覆盖缓存。
- `test_rne_scripts.sh` 增加行为覆盖，总计 `PASS=32 FAIL=0`，含缺少 init/exit、`.rej/.orig`、find 失败、合法缓存、`.repro_ready` 仍运行门禁和指纹不一致。
- 候选镜像实际使用 DevStation aarch64 openEuler 容器系统 GCC 12.3.1 手动 `make`；banner `#2 ... Sat Jan 2 23:38:26 CST 2027`，host `dedeac14b90c49968c603f0e4965889a`。`build_kernel.sh` 默认是 GCC 4.9 工具链与不同 KBUILD 固定值，不能默认声称可重现候选 hash。完整手动 argv/环境覆盖未归档，不推断缺失参数。
