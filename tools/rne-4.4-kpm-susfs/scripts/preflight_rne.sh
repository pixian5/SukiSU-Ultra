#!/usr/bin/env bash
# 麦芒 6（RNE-AL00）刷机前只读预检 + 当前 kernel 分区流式备份
# 本脚本不会写入手机分区，也不会修改手机端持久配置；只在本地保存一份 kernel 备份。
# 用法: preflight_rne.sh
# 环境变量: ADB=/path/to/adb  OUT_DIR=~/rne-rebuild-flash
set -uo pipefail

ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
PART="/dev/block/platform/hi_mci.0/by-name/kernel"
EXPECTED_PART="/dev/block/mmcblk0p30"
OUT_DIR="${OUT_DIR:-$HOME/rne-rebuild-flash}"
REPRO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

NEW_SHA="7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6"
EMERGENCY_SHA="a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6"
STOCK_SHA="a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056"
APK_SHA="4a9f95758ae12036f4baaf19ede0dc822dd62a1cb75be2434de557f9d44c240d"
PART_SIZE="25165824"
SECTORS="49152"

FAIL=0
WARN=0
say() { printf '\n=== %s ===\n' "$*"; }
ok() { printf 'OK   %s\n' "$*"; }
warn() { WARN=$((WARN + 1)); printf 'WARN %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
die() { printf 'ABORT: %s\n' "$*" >&2; exit 1; }

fsize() { wc -c < "$1" | tr -d ' '; }
sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        sha256sum "$1" | awk '{print $1}'
    fi
}
adb_out() { "$ADB" "$@" 2>/dev/null | tr -d '\r'; }
adb_shell() { "$ADB" shell "$1" 2>/dev/null | tr -d '\r'; }
rsh() { "$ADB" shell "su -c '$1'" 2>/dev/null | tr -d '\r'; }

check_local_file() {
    local path="$1" expect="$2" label="$3" expect_size="${4:-}"
    if [ ! -f "$path" ]; then
        bad "本地缺少 $label: $path"
        return
    fi
    local got
    got="$(sha256_file "$path")"
    if [ "$got" = "$expect" ]; then
        ok "本地 $label 哈希正确: $path"
    else
        bad "本地 $label 哈希不符: $path ($got != $expect)"
    fi
    if [ -n "$expect_size" ]; then
        if [ "$(fsize "$path")" = "$expect_size" ]; then
            ok "本地 $label 大小正确: $expect_size B"
        else
            bad "本地 $label 大小不符: $(fsize "$path") != $expect_size B"
        fi
    fi
}

say "0. 本地刷机材料预检"
if [ "${SKIP_LOCAL_CHECK:-0}" = "1" ]; then
    warn "已设置 SKIP_LOCAL_CHECK=1，跳过本地刷机材料检查（仅用于自动化测试）"
else
    check_local_file "$OUT_DIR/kernel_sukisu_4.4.23-qtaguid-fixedsrc.img" "$NEW_SHA" "正式修复版内核镜像" "$PART_SIZE"
    check_local_file "$OUT_DIR/kernel_sukisu_4.4.23-qtaguid-nofallback.img" "$EMERGENCY_SHA" "应急修补版回退镜像" "$PART_SIZE"
    check_local_file "$OUT_DIR/kernel_stock.img" "$STOCK_SHA" "原厂回滚镜像" "$PART_SIZE"
    check_local_file "$OUT_DIR/SukiSU_A8_camellian-susfs-v0.0.7_41261-release.apk" "$APK_SHA" "A8 管理器 APK" "11002540"
    if [ -f "$REPRO_ROOT/kpm/dev-hello/hello.kpm" ]; then
        ok "KPM 测试模块存在: $REPRO_ROOT/kpm/dev-hello/hello.kpm"
    else
        warn "缺少 KPM 测试模块: $REPRO_ROOT/kpm/dev-hello/hello.kpm"
    fi
fi

say "1. ADB 与设备基础检查"
if ! command -v "$ADB" >/dev/null 2>&1 && [ ! -x "$ADB" ]; then
    die "找不到 adb: $ADB"
fi
STATE="$(adb_out get-state || true)"
[ "$STATE" = "device" ] || die "ADB 设备未在线（get-state=${STATE}）；请先连接手机并确认 adb devices"
ok "ADB 设备在线"
"$ADB" devices -l 2>/dev/null | tr -d '\r' || true

MODEL="$(adb_out shell getprop ro.product.model || true)"
BOOT="$(adb_out shell getprop sys.boot_completed || true)"
RELEASE="$(adb_out shell getprop ro.build.version.release || true)"
SDK="$(adb_out shell getprop ro.build.version.sdk || true)"
LOCK="$(adb_out shell getprop ro.boot.flash.locked || true)"
VB="$(adb_out shell getprop ro.boot.verifiedbootstate || true)"
echo "model=$MODEL boot_completed=$BOOT release=$RELEASE sdk=$SDK flash_locked=$LOCK verifiedbootstate=$VB"
[ "$MODEL" = "RNE-AL00" ] && ok "机型 RNE-AL00" || bad "机型不符: $MODEL"
[ "$BOOT" = "1" ] && ok "系统已启动完成" || bad "系统未启动完成: $BOOT"
[ "$RELEASE" = "8.0.0" ] && ok "Android 8.0.0" || warn "Android 版本为 ${RELEASE}（预期 8.0.0）"
[ "$SDK" = "26" ] && ok "SDK 26" || warn "SDK 为 ${SDK}（预期 26）"

say "2. 普通 adb shell / root 通道 / adb_root 风险检查"
SHELL_ID="$(adb_out shell id || true)"
echo "adb_shell_id=$SHELL_ID"
echo "$SHELL_ID" | grep -q 'uid=2000' && ok "普通 adb shell 正常" || warn "普通 adb shell 非预期身份: $SHELL_ID"
PRELOAD="$(adb_out shell 'echo ${LD_PRELOAD:-none}' || true)"
echo "adb_shell_LD_PRELOAD=$PRELOAD"
[ "$PRELOAD" = "none" ] || [ -z "$PRELOAD" ] && ok "未发现 LD_PRELOAD 污染" || bad "adb shell 存在 LD_PRELOAD 污染: $PRELOAD"

ROOT_ID="$(rsh id || true)"
echo "su_id=$ROOT_ID"
echo "$ROOT_ID" | grep -q 'uid=0' && ok "root 通道可用" || bad "root 通道不可用: $ROOT_ID"
CTX="$(rsh "cat /proc/self/attr/current" || true)"
echo "root_context=$CTX"
echo "$CTX" | grep -q 'u:r:ksu:s0' && ok "root 域为 u:r:ksu:s0" || warn "root 域非预期: $CTX"

FEAT="$(rsh "/data/adb/ksud feature get adb_root --config" || true)"
echo "adb_root_feature:"
echo "$FEAT"
if echo "$FEAT" | grep -qi 'Status: enabled\|Value: 1'; then
    bad "adb_root 持久配置处于启用状态；刷机前必须先关闭（安全模式恢复流程见 docs/20270101-1100）"
elif echo "$FEAT" | grep -qi 'disabled\|Value: 0\|Not set in config'; then
    ok "adb_root 持久配置已关闭/未设置"
else
    warn "无法确认 adb_root 持久配置状态，请人工确认"
fi

say "3. 当前系统与 QTAGUID 基线检查"
UNAME="$(adb_out shell uname -a || true)"
echo "uname=$UNAME"
echo "$UNAME" | grep -q '4.4.23' && ok "当前为 4.4.23 内核" || bad "当前内核不是 4.4.23: $UNAME"
QTAG="$(adb_out shell getprop net.qtaguid_enabled || true)"
echo "net.qtaguid_enabled=$QTAG"
[ "$QTAG" = "1" ] && ok "qtaguid 已启用" || bad "qtaguid 未启用: $QTAG"
QCTRL="$(rsh "test -e /proc/net/xt_qtaguid/ctrl && echo yes" || true)"
[ "$QCTRL" = "yes" ] && ok "/proc/net/xt_qtaguid/ctrl 存在" || bad "/proc/net/xt_qtaguid/ctrl 不存在"

say "4. kernel 分区与动态管理器检查"
PART_REAL="$(rsh "readlink -f $PART" || true)"
echo "kernel_part=$PART_REAL"
[ "$PART_REAL" = "$EXPECTED_PART" ] && ok "kernel 分区路径严格匹配 $EXPECTED_PART" || bad "kernel 分区路径异常: '$PART_REAL'（期望 ${EXPECTED_PART}）"
SECT="$(rsh "cat /sys/block/mmcblk0/mmcblk0p30/size" || true)"
echo "sectors=$SECT"
[ "$SECT" = "$SECTORS" ] && ok "kernel 分区 49152 扇区（24 MiB）" || bad "kernel 分区扇区数异常: $SECT"

PM_PATH="$(adb_out shell pm path com.sukisu.ultra.a8 || true)"
echo "manager_apk=$PM_PATH"
if echo "$PM_PATH" | grep -q '^package:'; then
    ok "A8 管理器已安装"
else
    warn "A8 管理器未安装（不影响刷内核，但刷后需安装并确认动态管理器白名单）"
fi
MLIST="$(rsh "/data/adb/ksud manager list" || true)"
echo "$MLIST" | sed 's/^/  /'
if echo "$MLIST" | grep -q 'com.sukisu.ultra.a8' && echo "$MLIST" | grep -q 'fe8121f79c3dda5ca790ad11451aca673cf97fd6f7207db10a8cf65c49612957'; then
    ok "动态管理器白名单包含 com.sukisu.ultra.a8 且证书哈希匹配"
else
    warn "动态管理器白名单中未见 A8 管理器条目（刷后可能需要重新登记）"
fi

say "5. 流式备份当前 kernel 分区（不写入手机）"
if [ "$PART_REAL" = "$EXPECTED_PART" ] && [ "$SECT" = "$SECTORS" ]; then
    mkdir -p "$OUT_DIR"
    TS="$(date +%Y%m%d-%H%M%S)"
    BACKUP="$OUT_DIR/kernel_preflight_${TS}.img"
    "$ADB" exec-out "su -c 'dd if=$PART bs=65536 2>/dev/null'" > "$BACKUP" || true
    if [ ! -s "$BACKUP" ]; then
        bad "kernel 备份为空: $BACKUP"
    else
    BSIZE="$(fsize "$BACKUP")"
    BSHA="$(sha256_file "$BACKUP")"
    echo "backup=$BACKUP"
    echo "backup_size=$BSIZE"
    echo "backup_sha256=$BSHA"
    printf '%s  %s\n' "$BSHA" "$(basename "$BACKUP")" > "${BACKUP}.sha256"
    if [ "$BSIZE" = "$PART_SIZE" ]; then
        ok "kernel 备份大小正确（24 MiB）"
    else
        bad "kernel 备份大小异常: ${BSIZE}（期望 ${PART_SIZE}）"
    fi
    if [ "$BSHA" = "$NEW_SHA" ] || [ "$BSHA" = "$EMERGENCY_SHA" ]; then
        ok "当前 kernel 为已知可启动基线（正式修复版/应急版）"
    else
        bad "当前 kernel 不是已知可启动基线: $BSHA"
    fi
    fi
else
    warn "分区路径或扇区数未通过硬校验，跳过 kernel 备份"
fi

say "预检汇总"
echo "FAIL=$FAIL WARN=$WARN"
if [ "$FAIL" -ne 0 ]; then
    echo "PREFLIGHT_FAIL"
    exit 1
fi
echo "PREFLIGHT_OK"
