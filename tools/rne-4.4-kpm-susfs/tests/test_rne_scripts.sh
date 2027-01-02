#!/usr/bin/env bash
# 麦芒 6 刷机前预检 / 刷入脚本 / 刷后验收脚本的本地 mock 回归测试。
# 不接触手机，不需要管理员权限；所有手机操作都落在临时目录里的 mock adb 状态。
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
MOCK="$HERE/mock_adb.sh"
PASS=0
FAIL=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
chmod +x "$MOCK" "$ROOT/scripts/preflight_rne.sh" "$ROOT/scripts/flash_kernel_rne.sh" \
    "$ROOT/scripts/postflash_check_rne.sh"

pass() { PASS=$((PASS + 1)); printf 'PASS %s\n' "$*"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
mk_sparse_img() {
    # 造一个 24 MiB 的占位镜像（非真实内核，只用于验证脚本流程和哈希逻辑）
    python3 - "$1" <<'PY'
import sys
p=sys.argv[1]
with open(p,'wb') as f:
    f.truncate(25165824)
    f.seek(0)
    f.write(b'MOCK-KERNEL-IMAGE')
PY
}
sha() { shasum -a 256 "$1" | awk '{print $1}'; }

# ---------------------------------------------------------------- 1. preflight 拦截非基线备份哈希
T="$TMP/preflight_ok"
mkdir -p "$T/out"
dd if=/dev/zero of="$T/mock_part" bs=65536 count=384 >/dev/null 2>&1
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" SKIP_LOCAL_CHECK=1 \
  bash "$ROOT/scripts/preflight_rne.sh" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q PREFLIGHT_FAIL "$T/out.txt" && \
   grep -q '当前 kernel 不是已知可启动基线' "$T/out.txt" && \
   ! grep -q PREFLIGHT_OK "$T/out.txt"; then
    pass "preflight 拦截非基线备份哈希"
else
    fail "preflight 未拦截非基线备份哈希 rc=$RC"; tail -40 "$T/out.txt"
fi

# ---------------------------------------------------------------- 2. preflight 拦截 adb_root 启用
T="$TMP/preflight_adbroot"
mkdir -p "$T/out"
cp "$TMP/preflight_ok/mock_part" "$T/mock_part"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" SKIP_LOCAL_CHECK=1 \
  MOCK_FEATURE_TEXT=$'Feature: adb_root (3)\nValue: 1\nStatus: enabled' \
  bash "$ROOT/scripts/preflight_rne.sh" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q PREFLIGHT_FAIL "$T/out.txt" && grep -q 'adb_root 持久配置处于启用状态' "$T/out.txt"; then
    pass "preflight 拦截 adb_root 启用"
else
    fail "preflight 未拦截 adb_root 启用 rc=$RC"; tail -30 "$T/out.txt"
fi

# ---------------------------------------------------------------- 3. preflight 拦截 LD_PRELOAD 污染
T="$TMP/preflight_preload"
mkdir -p "$T/out"
cp "$TMP/preflight_ok/mock_part" "$T/mock_part"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" SKIP_LOCAL_CHECK=1 MOCK_PRELOAD="/data/adb/ksu/lib/libadbroot.so" \
  bash "$ROOT/scripts/preflight_rne.sh" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q PREFLIGHT_FAIL "$T/out.txt" && grep -q 'LD_PRELOAD 污染' "$T/out.txt"; then
    pass "preflight 拦截 LD_PRELOAD 污染"
else
    fail "preflight 未拦截 LD_PRELOAD 污染 rc=$RC"; tail -30 "$T/out.txt"
fi

# ---------------------------------------------------------------- 4. flash 成功路径（mock）
T="$TMP/flash_ok"
mkdir -p "$T/out"
dd if=/dev/zero of="$T/mock_part" bs=65536 count=384 >/dev/null 2>&1
dd if=/dev/urandom of="$T/part_seed" bs=65536 count=384 >/dev/null 2>&1 || dd if=/dev/zero of="$T/part_seed" bs=65536 count=384 >/dev/null 2>&1
dd if=/dev/zero of="$T/state_tmp" bs=1 count=0 >/dev/null 2>&1
# 初始化 mock 状态：分区内容换成有辨识度的随机数据
mkdir -p "$T/state/phone_fs/data/local/tmp"
cp "$T/part_seed" "$T/state/kernel_partition.img"
mk_sparse_img "$T/target.img"
TARGET_SHA="$(sha "$T/target.img")"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" FORCE_UNKNOWN=1 \
  bash "$ROOT/scripts/flash_kernel_rne.sh" "$T/target.img" "$TARGET_SHA" > "$T/out.txt" 2>&1
RC=$?
BACKUP_BEFORE="$(ls "$T/out"/kernel_before_*.img 2>/dev/null | head -1)"
READBACK="$(ls "$T/out"/k_readback_*.img 2>/dev/null | head -1)"
if [ "$RC" -eq 0 ] && grep -q 'DONE: 写入并回读校验通过' "$T/out.txt" && \
   [ -n "$BACKUP_BEFORE" ] && [ "$(sha "$BACKUP_BEFORE")" = "$(sha "$T/part_seed")" ] && \
   [ "$(sha "$T/state/kernel_partition.img")" = "$TARGET_SHA" ] && \
   [ -n "$READBACK" ] && [ "$(sha "$READBACK")" = "$TARGET_SHA" ] && \
   ! grep -q ' reboot' "$T/adb.log"; then
    pass "flash 脚本 mock 成功路径（备份/推送校验/写入/回读，无自动重启）"
else
    fail "flash 脚本 mock 成功路径 rc=$RC"; tail -60 "$T/out.txt"; echo "---adb log---"; cat "$T/adb.log" 2>/dev/null | tail -30
fi

# ---------------------------------------------------------------- 5. flash 回读不一致必须中止
T="$TMP/flash_corrupt"
mkdir -p "$T/out" "$T/state/phone_fs/data/local/tmp"
cp "$TMP/flash_ok/part_seed" "$T/state/kernel_partition.img"
cp "$TMP/flash_ok/target.img" "$T/target.img"
TARGET_SHA="$(sha "$T/target.img")"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" FORCE_UNKNOWN=1 MOCK_CORRUPT_READBACK=1 \
  bash "$ROOT/scripts/flash_kernel_rne.sh" "$T/target.img" "$TARGET_SHA" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q '回读哈希不一致，禁止重启' "$T/out.txt"; then
    pass "flash 脚本回读不一致时中止"
else
    fail "flash 脚本未拦住回读不一致 rc=$RC"; tail -40 "$T/out.txt"
fi

# ---------------------------------------------------------------- 6. flash 期望哈希不符时本地即中止
T="$TMP/flash_badhash"
mkdir -p "$T/out" "$T/state/phone_fs/data/local/tmp"
cp "$TMP/flash_ok/part_seed" "$T/state/kernel_partition.img"
cp "$TMP/flash_ok/target.img" "$T/target.img"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" FORCE_UNKNOWN=1 \
  bash "$ROOT/scripts/flash_kernel_rne.sh" "$T/target.img" "0000000000000000000000000000000000000000000000000000000000000000" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q '本地镜像哈希不符' "$T/out.txt" && [ "$(sha "$T/state/kernel_partition.img")" = "$(sha "$TMP/flash_ok/part_seed")" ]; then
    pass "flash 脚本期望哈希不符时本地中止且未动分区"
else
    fail "flash 脚本未拦住本地哈希不符 rc=$RC"; tail -30 "$T/out.txt"
fi

# ---------------------------------------------------------------- 7. postflash 只读验收成功
T="$TMP/postflash_ok"
mkdir -p "$T/out"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" \
  bash "$ROOT/scripts/postflash_check_rne.sh" > "$T/out.txt" 2>&1
RC=$?
REPORT="$(ls "$T/out"/postflash_*.txt 2>/dev/null | head -1)"
if [ "$RC" -eq 0 ] && grep -q POSTFLASH_OK "$T/out.txt" && [ -s "$REPORT" ] && \
   grep -q 'legacy 4.4 kernel: KPM supercall ready' "$REPORT" && \
   grep -q 'SUSFS status: enabled' "$REPORT"; then
    pass "postflash 只读验收成功路径（报告落盘）"
else
    fail "postflash 只读验收成功路径 rc=$RC"; tail -50 "$T/out.txt"
fi

# ---------------------------------------------------------------- 8. postflash 加载 hello.kpm
T="$TMP/postflash_hello"
mkdir -p "$T/out"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" \
  bash "$ROOT/scripts/postflash_check_rne.sh" --with-hello > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q POSTFLASH_OK "$T/out.txt" && \
   grep -q 'KPM 模块列表出现 kpm-hello-demo' "$T/out.txt" && \
   grep -q 'dmesg 出现 kpm hello init' "$T/out.txt"; then
    pass "postflash --with-hello 推送/校验/加载/卸载 KPM 模块"
else
    fail "postflash --with-hello 失败 rc=$RC"; tail -60 "$T/out.txt"
fi

# ---------------------------------------------------------------- 9. postflash 识别错误内核 banner
T="$TMP/postflash_bad_banner"
mkdir -p "$T/out"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" \
  MOCK_UNAME="Linux localhost 4.4.23 #3 SMP PREEMPT Fri Jan 1 22:46:35 CST 2027 aarch64 GNU/Linux" \
  bash "$ROOT/scripts/postflash_check_rne.sh" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q '内核构建时间未匹配' "$T/out.txt"; then
    pass "postflash 识别旧内核 banner 并报失败"
else
    fail "postflash 未拦住旧内核 banner rc=$RC"; tail -40 "$T/out.txt"
fi

# ---------------------------------------------------------------- 10. flash 直接拦截 adb_root 启用
T="$TMP/flash_adbroot"
mkdir -p "$T/out" "$T/state/phone_fs/data/local/tmp"
cp "$TMP/flash_ok/part_seed" "$T/state/kernel_partition.img"
cp "$TMP/flash_ok/target.img" "$T/target.img"
TARGET_SHA="$(sha "$T/target.img")"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" FORCE_UNKNOWN=1 \
  MOCK_FEATURE_TEXT=$'Feature: adb_root (3)\nValue: 1\nStatus: enabled' \
  bash "$ROOT/scripts/flash_kernel_rne.sh" "$T/target.img" "$TARGET_SHA" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -ne 0 ] && grep -q 'adb_root 持久配置处于启用状态，拒绝刷写' "$T/out.txt" && \
   [ "$(sha "$T/state/kernel_partition.img")" = "$(sha "$TMP/flash_ok/part_seed")" ]; then
    pass "flash 脚本直接拦截 adb_root 启用且未写分区"
else
    fail "flash 脚本未拦住 adb_root 启用 rc=$RC"; tail -30 "$T/out.txt"
fi

# ---------------------------------------------------------------- 12. 分区路径硬门禁：flash 与 preflight 均不备份/写入
for PART_REAL in /dev/block/mmcblk0p31 __EMPTY__; do
    LABEL="$(echo "$PART_REAL" | tr '/' '_' )"
    T="$TMP/path_flash_$LABEL"
    mkdir -p "$T/out" "$T/state/phone_fs/data/local/tmp"
    cp "$TMP/flash_ok/part_seed" "$T/state/kernel_partition.img"
    cp "$TMP/flash_ok/target.img" "$T/target.img"
    TARGET_SHA="$(sha "$T/target.img")"
    MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" FORCE_UNKNOWN=1 MOCK_PART_REAL="$PART_REAL" \
      bash "$ROOT/scripts/flash_kernel_rne.sh" "$T/target.img" "$TARGET_SHA" > "$T/out.txt" 2>&1
    RC=$?
    if [ "$RC" -eq 0 ] || ! grep -q 'kernel 分区路径异常' "$T/out.txt" || \
       grep -q 'dd if=/dev/block/platform/hi_mci.0/by-name/kernel of=' "$T/adb.log" || \
       [ "$(sha "$T/state/kernel_partition.img")" != "$(sha "$TMP/flash_ok/part_seed")" ]; then
        fail "flash 未拦截分区路径 '$PART_REAL' rc=$RC"; tail -30 "$T/out.txt"
    else
        pass "flash 拦截分区路径 '$PART_REAL' 且未备份/写入"
    fi

    T="$TMP/path_preflight_$LABEL"
    mkdir -p "$T/out"
    cp "$TMP/preflight_ok/mock_part" "$T/mock_part"
    MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" SKIP_LOCAL_CHECK=1 MOCK_PART_REAL="$PART_REAL" \
      bash "$ROOT/scripts/preflight_rne.sh" > "$T/out.txt" 2>&1
    RC=$?
    if [ "$RC" -eq 0 ] || ! grep -q PREFLIGHT_FAIL "$T/out.txt" || \
       grep -q 'exec-out' "$T/adb.log" || ls "$T/out"/kernel_preflight_*.img >/dev/null 2>&1; then
        fail "preflight 未拦截分区路径 '$PART_REAL' 或仍尝试备份"; tail -30 "$T/out.txt"
    else
        pass "preflight 拦截分区路径 '$PART_REAL' 且跳过备份"
    fi
done

# ---------------------------------------------------------------- 13. preflight qtaguid 属性与 ctrl 节点硬失败
for CASE in property ctrl; do
    T="$TMP/preflight_qtaguid_$CASE"
    mkdir -p "$T/out"
    cp "$TMP/preflight_ok/mock_part" "$T/mock_part"
    if [ "$CASE" = "property" ]; then
        MOCK_QTAGUID=0
    else
        MOCK_QTAGUID=1
    fi
    MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" SKIP_LOCAL_CHECK=1 MOCK_QTAGUID="$MOCK_QTAGUID" \
      MOCK_QCTRL="$( [ "$CASE" = "ctrl" ] && echo no || echo yes )" \
      bash "$ROOT/scripts/preflight_rne.sh" > "$T/out.txt" 2>&1
    RC=$?
    if [ "$RC" -ne 0 ] && grep -q PREFLIGHT_FAIL "$T/out.txt" && ! grep -q PREFLIGHT_OK "$T/out.txt"; then
        pass "preflight qtaguid $CASE 硬失败"
    else
        fail "preflight 未拦截 qtaguid $CASE rc=$RC"; tail -30 "$T/out.txt"
    fi
done

# ---------------------------------------------------------------- 14. hello 加载/卸载错误与卸载后残留均失败
for CASE in load unload residual; do
    T="$TMP/postflash_hello_$CASE"
    mkdir -p "$T/out"
    case "$CASE" in
        load) MOCK_HELLO_LOAD_FAIL=1; MOCK_HELLO_UNLOAD_FAIL=0; MOCK_HELLO_UNLOAD_RESIDUAL=0 ;;
        unload) MOCK_HELLO_LOAD_FAIL=0; MOCK_HELLO_UNLOAD_FAIL=1; MOCK_HELLO_UNLOAD_RESIDUAL=0 ;;
        residual) MOCK_HELLO_LOAD_FAIL=0; MOCK_HELLO_UNLOAD_FAIL=0; MOCK_HELLO_UNLOAD_RESIDUAL=1 ;;
    esac
    MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" MOCK_HELLO_LOAD_FAIL="$MOCK_HELLO_LOAD_FAIL" \
      MOCK_HELLO_UNLOAD_FAIL="$MOCK_HELLO_UNLOAD_FAIL" MOCK_HELLO_UNLOAD_RESIDUAL="$MOCK_HELLO_UNLOAD_RESIDUAL" \
      bash "$ROOT/scripts/postflash_check_rne.sh" --with-hello > "$T/out.txt" 2>&1
    RC=$?
    if [ "$RC" -ne 0 ] && grep -q POSTFLASH_FAIL "$T/out.txt" && ! grep -q POSTFLASH_OK "$T/out.txt"; then
        pass "postflash hello $CASE 被验收门禁拦截"
    else
        fail "postflash hello $CASE 未被拦截 rc=$RC"; tail -45 "$T/out.txt"
    fi
done

# ---------------------------------------------------------------- 15. postflash 非 SUSFS 基线不误报失败
T="$TMP/postflash_no_susfs"
mkdir -p "$T/out"
MOCK_DIR="$T" ADB="$MOCK" OUT_DIR="$T/out" MOCK_BAD_SUSFS=1 \
  bash "$ROOT/scripts/postflash_check_rne.sh" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q POSTFLASH_OK "$T/out.txt" && \
   grep -q 'SUSFS 状态命令返回不可用（非 SUSFS 基线属预期）' "$T/out.txt"; then
    pass "postflash 非 SUSFS 基线只告警不失败"
else
    fail "postflash 非 SUSFS 基线被误判失败 rc=$RC"; tail -40 "$T/out.txt"
fi

# ---------------------------------------------------------------- 11. verify.sh 可在无 kptools 的 Mac 上静态校验
T="$TMP/verify_ok"
mkdir -p "$T"
python3 - "$T/fake_kernel.img" <<'PY'
import gzip, struct, sys
raw = b"legacy 4.4 kernel: KPM supercall ready\0sukisu_kpm_supercall_install done\0"
gz = gzip.compress(raw)
img = bytearray(25165824)
img[:8] = b"ANDROID!"
struct.pack_into("<I", img, 8, len(gz))
img[1976:1980] = struct.pack("<I", 2048)
img[1980:1984] = struct.pack("<I", len(gz))
img[2048:2048+len(gz)] = gz
with open(sys.argv[1], "wb") as f:
    f.write(img)
PY
KPTOOLS=/nonexistent bash "$ROOT/scripts/verify.sh" "$T/fake_kernel.img" > "$T/out.txt" 2>&1
RC=$?
if [ "$RC" -eq 0 ] && grep -q VERIFY_OK "$T/out.txt" && grep -q '跳过 kptools' "$T/out.txt"; then
    pass "verify.sh 在 macOS 兼容模式下校验镜像结构"
else
    fail "verify.sh 静态校验失败 rc=$RC"; cat "$T/out.txt"
fi

# ---------------------------------------------------------------- 16. kpm-susfs 配置关闭模块签名与系统数据验证
CFG="$ROOT/config/final.config"
if grep -qx '# CONFIG_MODULE_SIG is not set' "$CFG" && \
   grep -qx '# CONFIG_SYSTEM_DATA_VERIFICATION is not set' "$CFG" && \
   ! grep -Eq '^CONFIG_MODULE_SIG(_KEY|_FORCE|_ALL)?=' "$CFG"; then
    pass "kpm-susfs 配置与可启动基线一致（MODULE_SIG/SYSTEM_DATA_VERIFICATION 关闭）"
else
    fail "kpm-susfs 配置仍启用模块签名或系统数据验证"
fi

# ---------------------------------------------------------------- 17. build_kernel.sh 补丁完整性门禁
BUILD="$ROOT/scripts/build_kernel.sh"
GUARD="$ROOT/scripts/check_patch_tree.sh"
PATCHFILE="$ROOT/patches/hi6250-4.4.23-sukisu-kpm-susfs.patch"
HUNK_OK=0
if python3 - "$PATCHFILE" <<'PY'
import pathlib, re, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
for i, line in enumerate(lines):
    if line.endswith('b/drivers/kernelsu/extension/dynamic_sig_fallback.c'):
        m = re.match(r'@@ -0,0 \+1,(\d+) @@', lines[i + 1])
        if not m:
            sys.exit(1)
        n = int(m.group(1))
        j = i + 2
        c = 0
        while j < len(lines) and lines[j].startswith('+'):
            c += 1
            j += 1
        sys.exit(0 if n == c == 265 else 1)
sys.exit(1)
PY
then HUNK_OK=1; fi
if grep -Fq 'check_patch_tree.sh' "$BUILD" && grep -Fq 'PATCH GUARD FAILED' "$GUARD" && \
   grep -Fq '*.rej' "$GUARD" && \
   grep -Fq 'void __init ksu_sig_fallback_init(void)' "$GUARD" && \
   grep -Fq 'void __exit ksu_sig_fallback_exit(void)' "$GUARD" && \
   grep -Fq '+void __init ksu_sig_fallback_init(void)' "$PATCHFILE" && \
   grep -Fq '+void __exit ksu_sig_fallback_exit(void)' "$PATCHFILE" && \
   [ "$HUNK_OK" = "1" ]; then
    pass "build_kernel.sh 补丁完整性门禁存在且补丁函数/hunk 行数一致"
else
    fail "build_kernel.sh 缺少补丁完整性门禁或补丁函数/hunk 行数不一致"
fi

# ---------------------------------------------------------------- 18. 补丁完整性门禁行为（含已就绪缓存和失败 find）
GUARD="$ROOT/scripts/check_patch_tree.sh"
PATCHFILE="$ROOT/patches/hi6250-4.4.23-sukisu-kpm-susfs.patch"
make_guard_tree() {
    mkdir -p "$1/drivers/kernelsu/extension"
    cat > "$1/drivers/kernelsu/extension/dynamic_sig_fallback.c" <<'EOF'
void __init ksu_sig_fallback_init(void) {}
void __exit ksu_sig_fallback_exit(void) {}
static char *candidate_path;
EOF
    shasum -a 256 "$PATCHFILE" | awk '{print $1}' > "$1/.repro_patch_sha256"
}

T="$TMP/guard_missing_init"
make_guard_tree "$T"
sed '/ksu_sig_fallback_init/d' "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c" > "$T/fallback.tmp"
mv "$T/fallback.tmp" "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail "补丁门禁未拦截缺少 ksu_sig_fallback_init"
elif grep -q 'PATCH GUARD FAILED: missing in dynamic_sig_fallback.c: void __init ksu_sig_fallback_init(void)' "$T/out.txt"; then
    pass "补丁门禁拦截缺少 ksu_sig_fallback_init"
else
    fail "缺少 ksu_sig_fallback_init 时错误输出"; cat "$T/out.txt"
fi

T="$TMP/guard_missing_exit"
make_guard_tree "$T"
sed '/ksu_sig_fallback_exit/d' "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c" > "$T/fallback.tmp"
mv "$T/fallback.tmp" "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail "补丁门禁未拦截缺少 ksu_sig_fallback_exit"
elif grep -q 'PATCH GUARD FAILED: missing in dynamic_sig_fallback.c: void __exit ksu_sig_fallback_exit(void)' "$T/out.txt"; then
    pass "补丁门禁拦截缺少 ksu_sig_fallback_exit"
else
    fail "缺少 ksu_sig_fallback_exit 时错误输出"; cat "$T/out.txt"
fi

for REJECT in sample.rej sample.orig; do
    T="$TMP/guard_$REJECT"
    make_guard_tree "$T"
    : > "$T/$REJECT"
    if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
        fail "补丁门禁未拦截 $REJECT"
    elif grep -q 'PATCH GUARD FAILED: patch left reject/original files' "$T/out.txt"; then
        pass "补丁门禁拦截 $REJECT"
    else
        fail "$REJECT 时错误输出"; cat "$T/out.txt"
    fi
done

T="$TMP/guard_find_fail"
make_guard_tree "$T"
mkdir -p "$T/fakebin"
cat > "$T/fakebin/find" <<'EOF'
#!/usr/bin/env bash
exit 23
EOF
chmod +x "$T/fakebin/find"
if PATH="$T/fakebin:$PATH" bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail "find 失败时补丁门禁错误放行"
elif grep -q 'PATCH GUARD FAILED: unable to scan source tree' "$T/out.txt"; then
    pass "find 遍历失败时补丁门禁硬失败"
else
    fail "find 失败时错误输出"; cat "$T/out.txt"
fi

T="$TMP/guard_ready_cache"
make_guard_tree "$T"
touch "$T/.repro_ready"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    pass "带 .repro_ready 与匹配指纹的完整缓存通过门禁"
else
    fail "合法缓存树未通过门禁"; cat "$T/out.txt"
fi
sed '/candidate_path/d' "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c" > "$T/fallback.tmp"
mv "$T/fallback.tmp" "$T/drivers/kernelsu/extension/dynamic_sig_fallback.c"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail ".repro_ready 缓存绕过了关键内容检查"
elif grep -q 'PATCH GUARD FAILED: missing in dynamic_sig_fallback.c: candidate_path' "$T/out.txt"; then
    pass ".repro_ready 缓存仍执行关键内容检查"
else
    fail "缓存缺 candidate_path 时错误输出"; cat "$T/out.txt"
fi

T="$TMP/guard_bad_fingerprint"
make_guard_tree "$T"
printf '%064d\n' 0 > "$T/.repro_patch_sha256"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail "补丁指纹不一致时补丁门禁错误放行"
elif grep -q 'PATCH GUARD FAILED: cached source patch fingerprint differs' "$T/out.txt"; then
    pass "补丁指纹不一致时拒绝复用缓存"
else
    fail "补丁指纹不一致时错误输出"; cat "$T/out.txt"
fi

T="$TMP/guard_missing_fingerprint"
make_guard_tree "$T"
rm -f "$T/.repro_patch_sha256"
if bash "$GUARD" "$T" "$PATCHFILE" > "$T/out.txt" 2>&1; then
    fail "缓存缺补丁指纹时补丁门禁错误放行"
elif grep -q 'PATCH GUARD FAILED: cached source has no patch fingerprint' "$T/out.txt"; then
    pass "缓存缺补丁指纹时要求清理并重建"
else
    fail "缓存缺补丁指纹时错误输出"; cat "$T/out.txt"
fi

printf '\n===== summary: PASS=%d FAIL=%d =====\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
