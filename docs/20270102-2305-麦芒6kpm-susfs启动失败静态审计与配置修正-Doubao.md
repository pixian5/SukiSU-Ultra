# 麦芒 6 kpm-susfs 启动失败静态审计与配置修正（2027-01-02 23:05）

## 结论与边界

- 未对手机执行任何刷写、启动或分区写入操作；手机继续运行正式修复版 `kernel_sukisu_4.4.23-qtaguid-fixedsrc.img`。
- 通过读取手机当前 `/proc/config.gz`（正式修复版实际运行配置）与 `tools/rne-4.4-kpm-susfs/config/final.config`（已证实启动失败的 kpm-susfs 镜像配置）逐项对比，发现 kpm-susfs 配置存在一处与可启动基线不一致的关键差异：**`CONFIG_MODULE_SIG=y`、`CONFIG_MODULE_SIG_FORCE=y`、`CONFIG_MODULE_SIG_ALL=y`、`CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"` 与 `CONFIG_SYSTEM_DATA_VERIFICATION=y` 处于开启状态**，而当前可启动的正式修复版内核这两项均关闭。
- 进一步检查云主机构建产物：kpm-susfs 镜像内嵌的 `certs/signing_key.x509` 实际来自 `tools/signkernel/signing_key.x509` 的**本地占位 PEM 证书**（CN=`rne-local-build`，而该文件在 `certs/Makefile` 的华为分支里被直接 `cp` 成 PEM；内核期望 DER 证书），配合 `CONFIG_MODULE_SIG_FORCE=y` 会导致 stock vendor 模块无法通过模块签名校验；`/vendor/lib/modules/pn547.ko` 会在 `post-fs` 阶段加载失败。
- **诚实说明**：上述配置差异是已证实的构建缺陷和需要修正的构建漂移，但**尚不能证明它是「无 USB/ADB、落 eRecovery」的唯一根因**（当前可启动内核同样存在 pn547.ko 的 `module_layout` CRC 不匹配，启动仍成功）。KernelPatch 4.4 早期引导（kpimg 注入后的 `start`/`paging_init` hook 与 `rest_init` hook）仍是待验证方向；在重新构建并在备用时段验证前，`kernel_sukisu_4.4.23-kpm-susfs.img` 继续禁刷。
- 已将仓库里的 kpm-susfs 构建配置对齐到可启动基线：关闭 `CONFIG_MODULE_SIG` 与 `CONFIG_SYSTEM_DATA_VERIFICATION`，并在 `build_kernel.sh` 配置自检中加入硬门禁；新增 shell 回归测试 1 项（总计 `PASS=22 FAIL=0`）。

## 对比证据

### 手机当前可启动配置（`/proc/config.gz`，总行数 5007）

```text
# CONFIG_SYSTEM_DATA_VERIFICATION is not set
# CONFIG_MODULE_SIG is not set
CONFIG_SYSTEM_TRUSTED_KEYRING=y
CONFIG_SYSTEM_TRUSTED_KEYS=""
```

### kpm-susfs 构建配置（`config/final.config`，修正前 5027 行）

```text
CONFIG_SYSTEM_DATA_VERIFICATION=y
CONFIG_MODULE_SIG=y
CONFIG_MODULE_SIG_FORCE=y
CONFIG_MODULE_SIG_ALL=y
CONFIG_MODULE_SIG_SHA512=y
CONFIG_MODULE_SIG_HASH="sha512"
CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"
CONFIG_SYSTEM_TRUSTED_KEYRING=y
CONFIG_SYSTEM_TRUSTED_KEYS=""
```

除上述模块签名/系统数据验证项和 `CONFIG_KPM`/`CONFIG_KSU_SUSFS` 系列外，两套配置的其余 26 项差异均为这两组开关（`diff -u` 过滤 `KSU_SUSFS` 后剩 11 项 MODULE_SIG/SYSTEM_DATA_VERIFICATION 差异与 `CONFIG_KPM`）。

### 镜像内嵌证书与 vendor 模块

- 云主机 `/home/user/rne/repro-verify-out/.config` 与 `config/final.config` 一致；`Image-kp` 文件偏移 `25889797` 处可找到 `BEGIN CERTIFICATE`。
- 该证书来自 `tools/signkernel/signing_key.x509`（`openssl x509 -noout -subject` 为 `CN=rne-local-build`），而 `certs/Makefile` 对 `CONFIG_MODULE_SIG_KEY="huawei_signing_key.pem"` 分支直接 `cp -fp` 该 PEM 文件，未转换为 DER。
- 手机 `/vendor/etc/init/init.ko.rc` 在 `on post-fs` 执行 `modprobe -a -d /vendor/lib/modules pn547.ko`；`/vendor/lib/modules` 下有 `plat.ko`、`wifi.ko`、`pn547.ko`。开启 `MODULE_SIG_FORCE` 后，未用 `rne-local-build` 私钥签名的 stock vendor 模块会被拒绝加载。
- 当前正式修复版（关闭 `MODULE_SIG`）启动日志中 `pn547` 仍因 `disagrees about version of symbol module_layout` 加载失败，但系统可正常启动，说明单靠 pn547 失败不足以造成 eRecovery；因此该修正不等于已定位根因。

### kpimg 早期引导静态路径备注

- `Image` 与 `Image-kp` 对比显示 kptools 仅修改 Image 头部首条 `b` 指令（跳转到追加的 kpimg 入口）与 image_size，并追加 kpimg；`paging_init`/`rest_init` 在静态 Image 中保持原字节，由 kpimg 启动后在运行时打 hook。
- `kp-sukisu` 的 `start()` 采用硬编码 `_paging_init` 帧恢复（`add sp, x10, #0x280`）跳回调用者；该帧来自 kpimg 自身 `_paging_init` 编译布局，与手机内核的 `paging_init` 帧（本机反汇编为 `stp x29,x30,[sp,#-144]!`，非 0x290）不是同一个函数，未发现直接证据表明此处必然出错，但 4.4 上能否安全执行仍需真机串口/pstore 或备用验证。

## 本次修改

- `tools/rne-4.4-kpm-susfs/config/final.config`：
  - `CONFIG_SYSTEM_DATA_VERIFICATION=y` → `# CONFIG_SYSTEM_DATA_VERIFICATION is not set`
  - `CONFIG_MODULE_SIG=y/FORCE/ALL/SHA512/HASH/KEY` → `# CONFIG_MODULE_SIG is not set`（移除其余 MODULE_SIG 行）
  - 保留 `CONFIG_SYSTEM_TRUSTED_KEYRING=y`、`CONFIG_SYSTEM_TRUSTED_KEYS=""`，与当前可启动配置一致。
- `tools/rne-4.4-kpm-susfs/scripts/build_kernel.sh`：配置自检加入硬门禁，若 `CONFIG_MODULE_SIG` 或 `CONFIG_SYSTEM_DATA_VERIFICATION` 被重新开启则直接失败。
- `tools/rne-4.4-kpm-susfs/tests/test_rne_scripts.sh`：新增第 22 项回归测试，验证 `final.config` 保持关闭；实测 `PASS=22 FAIL=0`（原有 21 项 + 新增 1 项全部通过）。
- `tools/camellian-susfs/VERSION`：`0.0.15` → `0.0.16`。
- 已同步更新 `tools/rne-4.4-kpm-susfs/README.md`、`SHA256SUMS`、`README.md`、`文档索引.md`、`经验/08-*`。
- 未重新编译 kpm-susfs 镜像（云主机 2 核全量编译受执行窗口限制，且当前没有安全刷机验证窗口）；旧 `kernel_sukisu_4.4.23-kpm-susfs.img`（`aefdb584...`）仍为启动失败版本，继续禁刷。

## 后续验证前提

- 在具备快速编译环境时，用修正后的 `final.config` 从干净构建目录重编 `Image` → `Image-kp` → `kernel_sukisu_4.4.23-kpm-susfs.img`，核对 `kptools -l` 为 `patched=true` 且配置自检通过；新镜像生成后先保留旧镜像与回退件，再在用户允许的备用窗口测试，不要直接用旧 hash 镜像替换。
- 若新镜像仍失败，需要从串口日志、pstore 或内核早期调试（例如只启用 KPM 不启用 SUSFS、只注入最小 kpimg 等二分构建）定位，而不是继续盲刷。
