#!/usr/bin/env bash
# 麦芒 6（RNE-AL00）刷入新内核后的只读验收与诊断脚本
# 默认只读取诊断信息并生成本地报告；加 --with-hello 才会把测试 KPM 推到 /data/local/tmp、加载并卸载。
# 用法: postflash_check_rne.sh [--with-hello]
# 环境变量: ADB=/path/to/adb  OUT_DIR=~/rne-rebuild-flash
#           EXPECT_BANNER='Sat Jan 2 22:34:40 CST 2027'（置空可跳过 banner 匹配）
set -uo pipefail

ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
OUT_DIR="${OUT_DIR:-$HOME/rne-rebuild-flash}"
REPRO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EXPECT_BANNER="${EXPECT_BANNER-Sat Jan 2 22:34:40 CST 2027}"
HELLO_KPM="${HELLO_KPM:-$REPRO_ROOT/kpm/dev-hello/hello.kpm}"
HELLO_SHA="040e1e229dfb440c6cb041d0bb7bfb7cad20d494f3472bfa68b6facf4be1298b"
WITH_HELLO=0
[ "${1:-}" = "--with-hello" ] && WITH_HELLO=1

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
rsh() {
    local output status
    output="$("$ADB" shell "su -c '$1'" 2>/dev/null)"
    status=$?
    printf '%s' "$output" | tr -d '\r'
    return "$status"
}

if [ ! -x "$ADB" ] && ! command -v "$ADB" >/dev/null 2>&1; then
    die "找不到 adb: $ADB"
fi
STATE="$(adb_out get-state || true)"
[ "$STATE" = "device" ] || die "ADB 设备未在线（get-state=${STATE}）"

mkdir -p "$OUT_DIR"
TS="$(date +%Y%m%d-%H%M%S)"
REPORT="$OUT_DIR/postflash_${TS}.txt"
: > "$REPORT"
# 用 tee 同步写报告；后续函数只输出到 stdout，由调用者整体 tee 会丢分支状态，因此改为 exec 重定向 + 终端副本。
exec > >(tee -a "$REPORT") 2>&1

say "0. 设备与启动状态"
"$ADB" devices -l 2>/dev/null || true
MODEL="$(adb_out shell getprop ro.product.model || true)"
BOOT="$(adb_out shell getprop sys.boot_completed || true)"
RELEASE="$(adb_out shell getprop ro.build.version.release || true)"
SDK="$(adb_out shell getprop ro.build.version.sdk || true)"
LOCK="$(adb_out shell getprop ro.boot.flash.locked || true)"
echo "model=$MODEL boot_completed=$BOOT release=$RELEASE sdk=$SDK flash_locked=$LOCK"
[ "$MODEL" = "RNE-AL00" ] && ok "机型 RNE-AL00" || bad "机型不符: $MODEL"
[ "$BOOT" = "1" ] && ok "系统已启动完成" || bad "系统未启动完成: $BOOT"

say "1. 内核版本检查"
UNAME="$(adb_out shell uname -a || true)"
echo "uname=$UNAME"
echo "$UNAME" | grep -q '4.4.23' && ok "内核版本 4.4.23" || bad "内核版本不是 4.4.23"
if [ -n "$EXPECT_BANNER" ]; then
    if echo "$UNAME" | grep -Fq "$EXPECT_BANNER"; then
        ok "内核构建时间匹配: $EXPECT_BANNER"
    else
        bad "内核构建时间未匹配: 期望包含 '$EXPECT_BANNER'"
    fi
fi

say "2. root / sucompat / QTAGUID 检查"
SHELL_ID="$(adb_out shell id || true)"
echo "adb_shell_id=$SHELL_ID"
ROOT_ID="$(rsh id || true)"
echo "su_id=$ROOT_ID"
echo "$ROOT_ID" | grep -q 'uid=0' && ok "root 通道可用" || bad "root 通道不可用: $ROOT_ID"
CTX="$(rsh "cat /proc/self/attr/current" || true)"
echo "root_context=$CTX"
echo "$CTX" | grep -q 'u:r:ksu:s0' && ok "root 上下文为 u:r:ksu:s0" || warn "root 上下文非预期: $CTX"
QTAG="$(adb_out shell getprop net.qtaguid_enabled || true)"
echo "net.qtaguid_enabled=$QTAG"
[ "$QTAG" = "1" ] && ok "qtaguid 已启用" || bad "qtaguid 未启用: $QTAG"
QCTRL="$(rsh "test -e /proc/net/xt_qtaguid/ctrl && echo yes" || true)"
[ "$QCTRL" = "yes" ] && ok "/proc/net/xt_qtaguid/ctrl 存在" || bad "/proc/net/xt_qtaguid/ctrl 不存在"

say "3. 内核日志（KernelPatch / SukiSU / SUSFS / KPM）"
DMESG="$(rsh "dmesg | grep -i -E \"kernelpatch|kpm|sukisu|susfs|legacy 4.4\" | tail -120" || true)"
echo "$DMESG"
if echo "$DMESG" | grep -q 'legacy 4.4 kernel: KPM supercall ready'; then
    ok "dmesg 出现 legacy 4.4 KPM supercall ready"
else
    warn "dmesg 未见 legacy 4.4 KPM supercall ready（可能被日志级别过滤）"
fi
if echo "$DMESG" | grep -q 'sukisu_kpm_supercall_install done'; then
    ok "dmesg 出现 sukisu_kpm_supercall_install done"
else
    warn "dmesg 未见 sukisu_kpm_supercall_install done"
fi

say "4. KPM 状态"
KVER="$(rsh "/data/adb/ksud kpm version" || true)"
echo "kpm_version=$KVER"
echo "$KVER" | grep -qi 'not a typewriter\|ENOTTY' && warn "KPM 返回 ENOTTY（内核未启用 KPM 时会这样）"
KLIST="$(rsh "/data/adb/ksud kpm list" || true)"
echo "kpm_list:"
echo "$KLIST"

if [ "$WITH_HELLO" = "1" ]; then
    say "5. 加载 KPM 测试模块 hello.kpm"
    if [ ! -f "$HELLO_KPM" ]; then
        bad "找不到 hello.kpm: $HELLO_KPM"
    else
        H_SHA="$(sha256_file "$HELLO_KPM")"
        if [ "$H_SHA" != "$HELLO_SHA" ]; then
            bad "本地 hello.kpm 哈希不符: $H_SHA"
        else
            if ! "$ADB" push "$HELLO_KPM" /data/local/tmp/hello.kpm >/dev/null 2>&1; then
                bad "hello.kpm 推送失败"
            fi
            PHONE_SHA="$(rsh "sha256sum /data/local/tmp/hello.kpm" | awk '{print $1}' || true)"
            echo "hello_phone_sha256=$PHONE_SHA"
            if [ "$PHONE_SHA" = "$HELLO_SHA" ]; then
                ok "hello.kpm 推送并校验成功"
                LOAD_OUT="$(rsh "/data/adb/ksud kpm load /data/local/tmp/hello.kpm")"
                LOAD_RC=$?
                echo "kpm_load=$LOAD_OUT"
                [ "$LOAD_RC" -eq 0 ] && ok "KPM load 命令成功" || bad "KPM load 命令失败（rc=${LOAD_RC}）"
                LIST2="$(rsh "/data/adb/ksud kpm list" || true)"
                echo "$LIST2"
                if echo "$LIST2" | grep -q 'kpm-hello-demo'; then
                    ok "KPM 模块列表出现 kpm-hello-demo"
                else
                    bad "KPM 模块列表未见 kpm-hello-demo"
                fi
                DHELLO="$(rsh "dmesg | grep -i \"kpm hello init\" | tail -10" || true)"
                echo "$DHELLO"
                echo "$DHELLO" | grep -q 'kpm hello init' && ok "dmesg 出现 kpm hello init" || bad "dmesg 未见 kpm hello init"
                UNLOAD_OUT="$(rsh "/data/adb/ksud kpm unload kpm-hello-demo")"
                UNLOAD_RC=$?
                echo "kpm_unload=$UNLOAD_OUT"
                [ "$UNLOAD_RC" -eq 0 ] && ok "KPM unload 命令成功" || bad "KPM unload 命令失败（rc=${UNLOAD_RC}）"
                LIST_AFTER_UNLOAD="$(rsh "/data/adb/ksud kpm list" || true)"
                echo "kpm_list_after_unload:"
                echo "$LIST_AFTER_UNLOAD"
                if echo "$LIST_AFTER_UNLOAD" | grep -q 'kpm-hello-demo'; then
                    bad "KPM 卸载后仍残留 kpm-hello-demo"
                else
                    ok "KPM 卸载后列表已无 kpm-hello-demo"
                fi
            else
                bad "hello.kpm 手机端哈希不符"
            fi
        fi
    fi
fi

say "6. SUSFS 状态"
SUSFO="$(rsh "/data/adb/ksud susfs status" 2>&1 || true)"
echo "$SUSFO"
if echo "$SUSFO" | grep -qi 'unsupported\|No such file\|not found\|ENOTTY\|Not a typewriter'; then
    warn "SUSFS 状态命令返回不可用（非 SUSFS 基线属预期）"
elif [ -n "$SUSFO" ]; then
    ok "SUSFS 状态命令有输出"
else
    warn "SUSFS 状态命令无输出（非 SUSFS 基线属预期）"
fi
SV="$(rsh "/data/adb/ksud susfs version" 2>&1 || true)"
echo "susfs_version=$SV"
SIMPL="$(rsh "/data/adb/ksud susfs implementation" 2>&1 || true)"
echo "susfs_implementation=$SIMPL"
SF="$(rsh "/data/adb/ksud susfs features" 2>&1 || true)"
echo "susfs_features:"
echo "$SF"

say "7. 管理器与开机 ANR 检查"
PM_PATH="$(adb_out shell pm path com.sukisu.ultra.a8 || true)"
echo "manager_apk=$PM_PATH"
if echo "$PM_PATH" | grep -q '^package:'; then
    ok "A8 管理器已安装"
    VER="$(adb_out shell dumpsys package com.sukisu.ultra.a8 | grep -E 'versionName=|versionCode=' | head -4 || true)"
    echo "$VER"
else
    warn "A8 管理器未安装"
fi
ANR="$(adb_out shell "logcat -b events -d 2>/dev/null | grep -c am_anr" || true)"
ANR="${ANR:-0}"
echo "boot_anr_count=$ANR"
if [ "$ANR" = "0" ]; then
    ok "logcat events 中 am_anr 计数为 0"
else
    bad "logcat events 中 am_anr 计数为 ${ANR}，请人工查看事件"
fi

say "验收汇总"
echo "FAIL=$FAIL WARN=$WARN"
echo "report=$REPORT"
if [ "$FAIL" -ne 0 ]; then
    echo "POSTFLASH_FAIL"
    exit 1
fi
echo "POSTFLASH_OK"
