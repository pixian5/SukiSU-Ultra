#!/usr/bin/env bash
# 麦芒 6（RNE-AL00）硬件/基础功能只读巡检
# 仅通过 adb 读取系统服务与属性，不修改手机设置、不推送文件、不启动界面、不写入分区。
# 用法: hardware_check_rne.sh
# 环境变量: ADB=/path/to/adb  OUT_DIR=~/rne-rebuild-flash
# 说明: 相机拍照、蓝牙配对、扬声器实际出声等需要人工操作的项无法由只读巡检替代，会以 WARN/备注标明。
set -uo pipefail

ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
OUT_DIR="${OUT_DIR:-$HOME/rne-rebuild-flash}"

FAIL=0
WARN=0
say() { printf '\n=== %s ===\n' "$*"; }
ok() { printf 'OK   %s\n' "$*"; }
warn() { WARN=$((WARN + 1)); printf 'WARN %s\n' "$*"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$*"; }
die() { printf 'ABORT: %s\n' "$*" >&2; exit 1; }

adb_out() { "$ADB" "$@" 2>/dev/null | tr -d '\r'; }
adb_shell() { "$ADB" shell "$1" 2>/dev/null | tr -d '\r'; }

if [ ! -x "$ADB" ] && ! command -v "$ADB" >/dev/null 2>&1; then
    die "找不到 adb: $ADB"
fi
STATE="$(adb_out get-state || true)"
[ "$STATE" = "device" ] || die "ADB 设备未在线（get-state=${STATE}）"

mkdir -p "$OUT_DIR"
TS="$(date +%Y%m%d-%H%M%S)"
REPORT="$OUT_DIR/hardware_${TS}.txt"
: > "$REPORT"
exec > >(tee -a "$REPORT") 2>&1

say "0. 设备基础状态"
"$ADB" devices -l 2>/dev/null || true
MODEL="$(adb_out shell getprop ro.product.model || true)"
BOOT="$(adb_out shell getprop sys.boot_completed || true)"
RELEASE="$(adb_out shell getprop ro.build.version.release || true)"
DISPLAY="$(adb_out shell getprop ro.build.display.id || true)"
echo "model=${MODEL} boot_completed=${BOOT} release=${RELEASE} build=${DISPLAY}"
[ "$MODEL" = "RNE-AL00" ] && ok "机型 RNE-AL00" || bad "机型不符: ${MODEL}"
[ "$BOOT" = "1" ] && ok "系统已启动完成" || bad "系统未启动完成: ${BOOT}"
[ "$RELEASE" = "8.0.0" ] && ok "Android 8.0.0" || warn "Android 版本为 ${RELEASE}（预期 8.0.0）"

SERVICES="$(adb_shell "service list" || true)"

say "1. 相机（Camera）"
if echo "$SERVICES" | grep -q 'media.camera:'; then
    ok "media.camera 服务存在"
else
    bad "media.camera 服务缺失"
fi
CAM_DUMP="$(adb_shell "dumpsys media.camera" || true)"
CAM_NUM="$(printf '%s\n' "$CAM_DUMP" | sed -n 's/^Number of camera devices: *\([0-9][0-9]*\).*/\1/p' | head -1)"
CAM_FACING="$(printf '%s\n' "$CAM_DUMP" | grep -E '^[[:space:]]*Facing:' | head -4 || true)"
echo "camera_count=${CAM_NUM:-unknown}"
[ -n "$CAM_FACING" ] && echo "$CAM_FACING"
if [ -n "$CAM_NUM" ] && [ "$CAM_NUM" -ge 1 ]; then
    ok "相机设备枚举正常: ${CAM_NUM} 个"
else
    bad "相机设备未枚举: ${CAM_DUMP:-空}"
fi
CAM_PKG="$(adb_out shell pm path com.huawei.camera || true)"
echo "camera_package=${CAM_PKG}"
echo "$CAM_PKG" | grep -q '^package:' && ok "华为相机应用已安装" || warn "未找到 com.huawei.camera（不影响相机服务，但拍照 UI 需人工确认）"
warn "实际拍照/录像成片需人工在相机界面验证（只读巡检不自动启动相机）"

say "2. 蓝牙（Bluetooth）"
if echo "$SERVICES" | grep -q 'bluetooth_manager:'; then
    ok "bluetooth_manager 服务存在"
else
    bad "bluetooth_manager 服务缺失"
fi
BT_PKG="$(adb_out shell pm path com.android.bluetooth || true)"
echo "bluetooth_package=${BT_PKG}"
echo "$BT_PKG" | grep -q '^package:' && ok "系统蓝牙包已安装" || bad "系统蓝牙包缺失"
BT_ON="$(adb_out shell settings get global bluetooth_on || true)"
BT_DUMP="$(adb_shell "dumpsys bluetooth_manager" || true)"
BT_STATE="$(printf '%s\n' "$BT_DUMP" | grep -E '^[[:space:]]*state: ' | head -1 | sed 's/^[[:space:]]*//' || true)"
BT_ADDR="$(printf '%s\n' "$BT_DUMP" | grep -E '^[[:space:]]*address: ' | head -1 | sed 's/^[[:space:]]*//' || true)"
echo "bluetooth_on=${BT_ON} ${BT_STATE} ${BT_ADDR}"
if [ "$BT_ON" = "1" ]; then
    ok "蓝牙当前已开启"
else
    warn "蓝牙当前关闭（服务存在；配对/音频输出需人工开启后验证）"
fi

say "3. 音频（Audio）"
if echo "$SERVICES" | grep -q 'audio:'; then
    ok "audio 服务存在"
else
    bad "audio 服务缺失"
fi
if echo "$SERVICES" | grep -q 'media.audio_flinger:'; then
    ok "media.audio_flinger 服务存在"
else
    warn "media.audio_flinger 未在 service list 中显示（不同 Android 版本服务名可能不同）"
fi
AUDIO_DUMP="$(adb_shell "dumpsys audio" || true)"
if printf '%s\n' "$AUDIO_DUMP" | grep -q 'STREAM_MUSIC'; then
    ok "AudioService 音量流信息可读取（含 STREAM_MUSIC）"
else
    bad "AudioService 未返回 STREAM_MUSIC 信息"
fi
if printf '%s\n' "$AUDIO_DUMP" | grep -q 'STREAM_VOICE_CALL'; then
    ok "语音通话音频流信息可读取（含 STREAM_VOICE_CALL）"
else
    warn "未读到 STREAM_VOICE_CALL 音频流信息"
fi
warn "扬声器/听筒/耳机实际出声与音量键需人工播放验证（只读巡检不主动发声）"

say "4. Wi-Fi 与网络"
if echo "$SERVICES" | grep -q 'wifi:'; then
    ok "wifi 服务存在"
else
    bad "wifi 服务缺失"
fi
WIFI_ON="$(adb_out shell settings get global wifi_on || true)"
WLAN_IF="$(adb_out shell getprop wifi.interface || true)"
WLAN_ADDR="$(adb_shell "ip addr show ${WLAN_IF:-wlan0}" || true)"
WLAN_V4="$(printf '%s\n' "$WLAN_ADDR" | grep -E 'inet [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/' | head -1 || true)"
WLAN_V6="$(printf '%s\n' "$WLAN_ADDR" | grep -E 'inet6 [0-9a-fA-F:]+/' | head -1 || true)"
ROUTE="$(adb_shell "ip route" || true)"
CONN="$(adb_shell "dumpsys connectivity" || true)"
WIFI_CONN="$(printf '%s\n' "$CONN" | grep -E 'NetworkAgentInfo.*WIFI.*CONNECTED/CONNECTED' | head -1 || true)"
echo "wifi_on=${WIFI_ON} wifi_interface=${WLAN_IF}"
[ -n "$WLAN_V4" ] && echo "wlan_ipv4=${WLAN_V4}"
[ -n "$WLAN_V6" ] && echo "wlan_ipv6=${WLAN_V6}"
if [ "$WIFI_ON" = "1" ] && [ -n "$WLAN_V4" ] && printf '%s\n' "$ROUTE" | grep -q 'dev .*wlan'; then
    ok "Wi-Fi 已连接且 wlan0 有 IPv4 与默认路由"
elif [ "$WIFI_ON" = "1" ]; then
    warn "Wi-Fi 已开启但未确认已连网（无 IPv4 或路由）"
else
    warn "Wi-Fi 当前关闭（需开启并连接验证）"
fi
if [ -n "$WIFI_CONN" ]; then
    ok "ConnectivityService 显示 WIFI CONNECTED"
else
    warn "ConnectivityService 未显示已连接 WIFI 网络"
fi
if printf '%s\n' "$CONN" | grep -q 'VALIDATED'; then
    ok "默认网络带 VALIDATED 标记（可访问互联网）"
else
    warn "默认网络未带 VALIDATED 标记（外网连通性待人工确认）"
fi

say "5. QTAGUID 流量统计"
QTAG="$(adb_out shell getprop net.qtaguid_enabled || true)"
echo "net.qtaguid_enabled=${QTAG}"
[ "$QTAG" = "1" ] && ok "qtaguid 已启用" || bad "qtaguid 未启用: ${QTAG}"
QCTRL="$(adb_shell "test -e /proc/net/xt_qtaguid/ctrl && echo yes" || true)"
[ "$QCTRL" = "yes" ] && ok "/proc/net/xt_qtaguid/ctrl 存在" || bad "/proc/net/xt_qtaguid/ctrl 不存在"
QSTAT="$(adb_shell "head -3 /proc/net/xt_qtaguid/iface_stat_fmt" || true)"
echo "$QSTAT" | sed 's/^/  /'
WLAN_STAT="$(printf '%s\n' "$QSTAT" | awk '$1=="wlan0" {print $2, $3, $4, $5}' | head -1 || true)"
echo "wlan0_qtaguid_stat=${WLAN_STAT:-none}"
if [ -n "$WLAN_STAT" ] && [ "$(printf '%s\n' "$WLAN_STAT" | awk '{print $1+$3}')" -gt 0 ] 2>/dev/null; then
    ok "wlan0 流量统计有非零计数"
else
    warn "wlan0 流量统计未见非零计数"
fi

say "6. SIM / 蜂窝与电池"
SIM_STATE="$(adb_out shell getprop gsm.sim.state || true)"
OPERATOR="$(adb_out shell getprop gsm.operator.alpha || true)"
echo "gsm.sim.state=${SIM_STATE} gsm.operator.alpha=${OPERATOR:-<empty>}"
if echo "$SIM_STATE" | grep -q 'READY'; then
    if echo "$SIM_STATE" | grep -q 'ABSENT'; then
        warn "SIM 未插入（${SIM_STATE}），通话/短信/蜂窝数据未验证"
    else
        ok "SIM 状态 READY"
    fi
else
    warn "SIM 状态为 ${SIM_STATE}，蜂窝相关功能未验证"
fi
BATT="$(adb_shell "dumpsys battery" || true)"
BATT_LEVEL="$(printf '%s\n' "$BATT" | sed -n 's/^[[:space:]]*level: *\([0-9][0-9]*\).*/\1/p' | head -1)"
BATT_STATUS="$(printf '%s\n' "$BATT" | sed -n 's/^[[:space:]]*status: *\([0-9][0-9]*\).*/\1/p' | head -1)"
BATT_HEALTH="$(printf '%s\n' "$BATT" | sed -n 's/^[[:space:]]*health: *\([0-9][0-9]*\).*/\1/p' | head -1)"
echo "battery_level=${BATT_LEVEL:-unknown} status=${BATT_STATUS:-unknown} health=${BATT_HEALTH:-unknown}"
if [ -n "$BATT_LEVEL" ] && [ "$BATT_LEVEL" -ge 20 ]; then
    ok "电池电量 ${BATT_LEVEL}%（status=${BATT_STATUS} health=${BATT_HEALTH}）"
elif [ -n "$BATT_LEVEL" ]; then
    warn "电池电量偏低: ${BATT_LEVEL}%"
else
    warn "无法读取电池电量"
fi

say "巡检汇总"
echo "FAIL=${FAIL} WARN=${WARN}"
echo "report=${REPORT}"
echo "提示: 相机实际拍照、蓝牙配对、扬声器/听筒出声、蜂窝通话等属于人工项，未在只读巡检中自动执行。"
if [ "$FAIL" -ne 0 ]; then
    echo "HARDWARE_CHECK_FAIL"
    exit 1
fi
echo "HARDWARE_CHECK_OK"
