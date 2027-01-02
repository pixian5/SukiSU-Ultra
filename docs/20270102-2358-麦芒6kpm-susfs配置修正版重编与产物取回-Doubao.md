# 麦芒 6 kpm-susfs 配置修正版重编与产物取回（2027-01-02 23:58）

## 结论与安全边界

- **本轮未对手机执行任何重启、关机、刷写或分区写入操作**；手机保持正常开机，继续运行正式修复版 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`（SHA-256 `7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6`）。
- 在华为云 AI 开发者空间（DevStation）8 核 aarch64 openEuler 容器中，使用上一轮已修正的 `tools/rne-4.4-kpm-susfs/config/final.config` 完成 hi6250 4.4.23 内核 `Image` 编译、KernelPatch 注入与 `kernel` 分区镜像打包。
- 新候选镜像 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` 已取回 Mac 并完成本地 SHA-256 校验；**尚未刷入、尚未经过真机启动验证，不能直接当成可启动版本**；旧失败 kpm-susfs 镜像 `kernel_sukisu_4.4.23-kpm-susfs.img`（`aefdb584...`）继续禁刷。

## 构建产物与校验

| 产物 | 大小 | SHA-256 |
| --- | --- | --- |
| 裸 `Image` | 39,529,792 B（容器内 `arch/arm64/boot/Image`） | `a975b6ea1eb3dfc6abca03c30ee6ef70a98c0feee542eca225c4846abc366e4f` |
| 注入后 `Image-kp` | 39,759,440 B | `7054f7fb3dc4aa2a67fc0526377541f44df902e7be905f7d0a8e7112743ec480` |
| 最终 `kernel_sukisu_4.4.23-kpm-susfs-sigfix.img` | 25,165,824 B（24 MiB） | `bbd3bcec9b7faec57d4705753077db429b307c209fa3622b8547713f6cdbb498` |

- 内核 banner：`Linux version 4.4.23 (root@dedeac14b90c49968c603f0e4965889a) (gcc version 12.3.1 (openEuler 12.3.1-30.oe2403) (GCC)) #2 SMP PREEMPT Sat Jan 2 23:38:26 CST 2027`。
- `kptools -l -i Image-kp`：`patched=true`、`kpimg`、`version=0xe00`、`compile_time=15:18:47 Jan 2 2027`、`config=android,release`、`arch=arm64`、`extras=0`；注入命令为 `kptools -p -i arch/arm64/boot/Image -k /root/rne/kpm-fix/kpimg -s sukisu-rne-4.4.23-kpm-2027 -o Image-kp`。
- 打包命令：`python3 /root/rne/kpm-fix/pack_kernel_rne.py /root/rne/files/kernel_stock.img Image-kp kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`，`PACK_RC=0`；输出大小 25,165,824 B。
- 容器内校验文件保存于 `/root/workspace/kpm-sigfix-SHA256SUMS.txt`、`/root/workspace/kpm-sigfix-kptools-info.txt` 与 `/root/workspace/kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`。

## 配置与构建过程

- 使用上一轮修正后的 `final.config`（`CONFIG_KSU=y`、`CONFIG_KPM=y`、`CONFIG_KSU_SUSFS=y`，`# CONFIG_MODULE_SIG is not set`、`# CONFIG_SYSTEM_DATA_VERIFICATION is not set`）；容器内 `make O=/root/rne/kpm-out ARCH=arm64 olddefconfig` 成功，保留 5018 行配置。
- 源码目录 `/root/rne/kpm-src` 由 `/root/rne/files/hi6250-src.tar.gz` 解压并应用 `kpm.patch`；构建前去除 Makefile 中的 `-Werror` 避免 GCC 12 告警升级为错误；`make O=/root/rne/kpm-out ARCH=arm64 KCFLAGS=-fcommon -j8 Image` 最终 `BUILD_RC=0`。
- **补丁一致性备注**：容器内 `drivers/kernelsu/extension/dynamic_sig_fallback.c` 在首次链接时缺少仓库补丁里存在的 `ksu_sig_fallback_init()` 与 `ksu_sig_fallback_exit()` 定义，已在容器内手工追加这两个函数（`ksu_sig_fallback_register(fb_crown_by_signature)` / `ksu_sig_fallback_unregister()`）后编译通过；仓库 `patches/hi6250-4.4.23-sukisu-kpm-susfs.patch` 本身包含这两个定义（2119/2124 行附近）。后续若要宣称一键可复现，需先复核容器补丁上传/应用链路，避免再次出现漏应用 hunk。
- **原生 kptools 构建备注**：上传的 KernelPatch 源码 tar 内自带旧 x86_64 的 `.o` 与 `kptools`，首次 `make` 因时间戳显示 `Nothing to be done` 而留下 x86_64 二进制，在 aarch64 容器报 `Exec format error`；正确做法是 `make -C tools clean`，安装 `zlib-devel` 后 `make CC=gcc -j8` 原生重编，产出 `ARM aarch64` 静态可执行文件后才完成注入。

## 产物取回与校验

- DevStation 资源管理器的 `/api/files/content` 接口会对二进制按 UTF-8 文本返回（25,165,824 B 镜像被读成 37,172,795 B 且 SHA-256 不匹配），不能直接用该接口取回 `.img`。
- 本轮改为在容器内 `gzip -c -9 ... | base64 -w0` 生成文本，再按 4 MiB 分片（`kpm-sigfix.part-00..04`）通过同源文本接口下载到 Mac，合并后 `base64 -D | gunzip` 还原为 25,165,824 B 镜像；本地 `shasum -a 256` 与容器内完全一致：`bbd3bcec9b7faec57d4705753077db429b307c209fa3622b8547713f6cdbb498`。
- 本地保存位置：
  - `/Users/x/rne-rebuild-flash/kernel_sukisu_4.4.23-kpm-susfs-sigfix.img`
  - `/Users/x/rne-rebuild-flash/kpm-sigfix-SHA256SUMS.txt`
  - `/Users/x/rne-rebuild-flash/kpm-sigfix-kptools-info.txt`

## 版本与后续

- `tools/camellian-susfs/VERSION`：`0.0.16` → `0.0.17`。
- 同步更新 `README.md`、`文档索引.md`、`tools/rne-4.4-kpm-susfs/README.md`、`tools/rne-4.4-kpm-susfs/SHA256SUMS`、`经验/08-麦芒6-hi6250-Android8刷SukiSU.md`。
- 下一步只有在用户明确允许的安全窗口内，才考虑按既有备份/预检/回滚流程验证新候选；若新候选仍无法启动，需走串口/pstore 或二分构建定位 KernelPatch 4.4 早期引导问题，不要盲刷。
