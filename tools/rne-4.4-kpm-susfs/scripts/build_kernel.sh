#!/usr/bin/env bash
# 麦芒 6（hi6250 / Linux 4.4.23）SukiSU-Ultra + KPM + SUSFS 一键复现构建脚本
# 流程：原始内核源码 + 完整补丁 -> 最终 config -> Image -> KP 注入 -> kernel 分区镜像
set -euo pipefail

REPRO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-/home/user/rne/repro-work}"
SRC_TAR="${SRC_TAR:-/home/user/rne/hi6250-src.tar.gz}"
TC_TAR="${TC_TAR:-/home/user/rne/toolchain.tar.gz}"
STOCK_IMG="${STOCK_IMG:-/home/user/rne/pack/kernel_stock.img}"
JOBS="${JOBS:-2}"
SUPERKEY="${SUPERKEY:-sukisu-rne-4.4.23-kpm-2027}"
KP_REPO="https://github.com/SukiSU-Nova/SukiSU_KernelPatch_patch.git"
KP_COMMIT="1c5b608916357ac86a94cc736e235db1fac4a29d"

mkdir -p "$WORK"
SRC="$WORK/src"
OUT="$WORK/out"
TC="$WORK/tc"
KP="$WORK/kp-sukisu"

echo "[1/7] 准备内核源码（仅首次）"
if [ ! -f "$SRC/.repro_ready" ]; then
    rm -rf "$SRC"
    mkdir -p "$SRC"
    tar -xzf "$SRC_TAR" -C "$SRC" --strip-components=1
    patch -p1 -d "$SRC" --forward < "$REPRO_ROOT/patches/hi6250-4.4.23-sukisu-kpm-susfs.patch"
    # 补丁完整性硬门禁：避免中断/异常应用后留下部分文件仍继续编译（历史上曾漏掉动态签名回退初始化函数）
    if find "$SRC" \( -name '*.rej' -o -name '*.orig' \) -print -quit | grep -q .; then
        echo "PATCH GUARD FAILED: patch left .rej/.orig files" >&2
        exit 1
    fi
    FALLBACK_C="$SRC/drivers/kernelsu/extension/dynamic_sig_fallback.c"
    for guard in \
        'void __init ksu_sig_fallback_init(void)' \
        'void __exit ksu_sig_fallback_exit(void)' \
        'candidate_path'; do
        grep -Fq "$guard" "$FALLBACK_C" || {
            echo "PATCH GUARD FAILED: missing in dynamic_sig_fallback.c: $guard" >&2
            exit 1
        }
    done
    touch "$SRC/.repro_ready"
fi

echo "[2/7] 准备 GCC 4.9 工具链（仅首次）"
if [ ! -x "$TC/bin/aarch64-linux-android-gcc" ]; then
    rm -rf "$TC"
    mkdir -p "$TC"
    tar -xzf "$TC_TAR" -C "$TC" --strip-components=1
fi
TC_PREFIX="$TC/bin/aarch64-linux-android-"
export PATH="$REPRO_ROOT/bin:$TC/bin:$PATH"

echo "[3/7] 准备并编译 KernelPatch（kpimg + kptools）"
if [ ! -d "$KP/.git" ]; then
    rm -rf "$KP"
    cloned=0
    for attempt in 1 2 3; do
        echo "  clone KernelPatch attempt $attempt/3 ..."
        if git clone --no-checkout "$KP_REPO" "$KP" && git -C "$KP" checkout -q "$KP_COMMIT"; then
            cloned=1
            break
        fi
        rm -rf "$KP"
        sleep 3
    done
    [ "$cloned" = "1" ] || { echo "ERROR: clone KernelPatch failed after 3 attempts"; exit 1; }
    git -C "$KP" apply "$REPRO_ROOT/patches/kp-sukisu-4.4-compat.patch"
fi
make -C "$KP/tools" clean >/dev/null 2>&1 || true
make -C "$KP/tools" -j"$JOBS" CC=gcc
# kpimg 的 setup.c 用 __TIME__/__DATE__ 生成 compile_time；固定为发布镜像的时间以得到逐字节一致的产物
KP_CFLAGS_FILE="$WORK/kp-cflags.txt"
printf '%s\n' "-Wno-builtin-macro-redefined -D__TIME__='\"15:18:47\"' -D__DATE__='\"Jan  2 2027\"'" > "$KP_CFLAGS_FILE"
# clean 目标也需要 TARGET_COMPILE 变量，否则 Makefile 会直接报错跳过清理
make -C "$KP/kernel" TARGET_COMPILE="$TC_PREFIX" clean >/dev/null 2>&1 || true
CFLAGS="$(cat "$KP_CFLAGS_FILE")" make -C "$KP/kernel" -j"$JOBS" TARGET_COMPILE="$TC_PREFIX" kpimg
grep -aq 'legacy 4.4 kernel: KPM supercall ready' "$KP/kernel/kpimg"
echo "  kpimg sha256: $(sha256sum "$KP/kernel/kpimg" | awk '{print $1}')"

echo "[4/7] 写入最终配置并编译内核 Image"
# 固定内核 banner 中的构建时间/用户名/主机名，保证可复现
export KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-1}"
export KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-user}"
export KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-vefaas-xagd2x3c-kcus50ir5x-dcs5f1020mbuvriokapg-sandbox}"
export KBUILD_BUILD_TIMESTAMP="${KBUILD_BUILD_TIMESTAMP:-Sat Jan 2 13:47:57 +08 2027}"
# 默认从干净的 out 目录重新编译；RESUME=1 时保留已有编译产物续编（仅用于环境限制下的断点续跑）
if [ "${RESUME:-0}" = "1" ] && [ -f "$OUT/Makefile" ]; then
    echo "  [resume] 保留现有编译输出并续编"
else
    rm -rf "$OUT"
    mkdir -p "$OUT"
    cp "$REPRO_ROOT/config/final.config" "$OUT/.config"
fi
# 让内核树里的 ../../build/tools/signkernel 占位路径生效（相对源码树根目录解析）
SK_DIR="$(cd "$SRC/../.." && pwd)/build/tools/signkernel"
mkdir -p "$SK_DIR"
cp -a "$REPRO_ROOT/tools/signkernel/." "$SK_DIR/"
make -C "$SRC" O="$OUT" ARCH=arm64 CROSS_COMPILE="$TC_PREFIX" olddefconfig >/dev/null
make -C "$SRC" O="$OUT" ARCH=arm64 CROSS_COMPILE="$TC_PREFIX" -j"$JOBS" Image

echo "[5/7] 配置自检"
for cfg in CONFIG_KSU=y CONFIG_KPM=y CONFIG_KSU_SUSFS=y CONFIG_KSU_SUSFS_SUS_PATH=y \
           CONFIG_KSU_SUSFS_SUS_MOUNT=y CONFIG_KSU_SUSFS_SUS_KSTAT=y CONFIG_KSU_SUSFS_SPOOF_UNAME=y \
           CONFIG_KSU_SUSFS_ENABLE_LOG=y CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y \
           CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y CONFIG_KSU_SUSFS_OPEN_REDIRECT=y \
           CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y CONFIG_KSU_SUSFS_SUS_MAP=y \
           CONFIG_NETFILTER_XT_MATCH_QTAGUID=y CONFIG_HUAWEI_BASTET=y; do
    grep -qx "$cfg" "$OUT/.config" || { echo "MISSING CONFIG: $cfg"; exit 1; }
done
# 可启动基线（qtaguid 正式修复版）关闭模块签名与系统数据验证；避免装回占位证书后
# CONFIG_MODULE_SIG_FORCE=y 拒绝 stock vendor 模块。这里用硬门禁防止配置漂移。
grep -qx '# CONFIG_MODULE_SIG is not set' "$OUT/.config" || { echo "CONFIG GUARD FAILED: CONFIG_MODULE_SIG must be disabled"; exit 1; }
grep -qx '# CONFIG_SYSTEM_DATA_VERIFICATION is not set' "$OUT/.config" || { echo "CONFIG GUARD FAILED: CONFIG_SYSTEM_DATA_VERIFICATION must be disabled"; exit 1; }
if grep -Eq '^CONFIG_MODULE_SIG(_KEY|_FORCE|_ALL)?=' "$OUT/.config"; then
    echo "CONFIG GUARD FAILED: unexpected CONFIG_MODULE_SIG* enabled"; exit 1
fi
grep -q 'do_ni_syscall' "$OUT/System.map"
grep -q 'sukisu_kpm_bridge' "$OUT/System.map"
grep -q 'susfs_show_version' "$OUT/System.map"

echo "[6/7] 注入 KernelPatch"
"$KP/tools/kptools" -p -i "$OUT/arch/arm64/boot/Image" -k "$KP/kernel/kpimg" \
    -s "$SUPERKEY" -o "$OUT/Image-kp"
"$KP/tools/kptools" -l -i "$OUT/Image-kp" | tee "$OUT/kptools-info.txt"
grep -q 'patched=true' "$OUT/kptools-info.txt"

echo "[7/7] 打包 kernel 分区镜像"
cp "$STOCK_IMG" "$WORK/kernel_stock.img" 2>/dev/null || true
python3 "$REPRO_ROOT/scripts/pack_kernel_rne.py" "$WORK/kernel_stock.img" "$OUT/Image-kp" \
    "$OUT/kernel_sukisu_4.4.23-kpm-susfs.img" | tee "$OUT/pack-info.txt"

sha256sum "$OUT/arch/arm64/boot/Image" "$OUT/Image-kp" "$OUT/kernel_sukisu_4.4.23-kpm-susfs.img"
echo "BUILD_OK work=$WORK"
