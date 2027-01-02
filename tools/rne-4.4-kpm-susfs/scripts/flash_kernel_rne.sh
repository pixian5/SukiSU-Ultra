#!/usr/bin/env bash
# 麦芒 6（RNE-AL00）kernel 分区安全写入脚本
# 仅支持通过已开机系统的 root 通道写入 kernel 分区；不会自动重启，不会清除数据。
# 用法: flash_kernel_rne.sh <本地镜像> [期望SHA256]
#   镜像必须是以下已知文件之一，或显式设置 FORCE_UNKNOWN=1 才允许写入：
#   - kernel_sukisu_4.4.23-kpm-susfs.img (aefdb584...)
#   - kernel_sukisu_4.4.23-qtaguid.img   (5abcdad0...)
#   - kernel_stock.img                   (a673eb2f...)
set -euo pipefail

ADB="${ADB:-$HOME/Library/Android/sdk/platform-tools/adb}"
PART="/dev/block/platform/hi_mci.0/by-name/kernel"
EXPECTED_PART="/dev/block/mmcblk0p30"
OUT_DIR="${OUT_DIR:-$HOME/rne-rebuild-flash}"
IMAGE="${1:?用法: $0 <本地镜像> [期望SHA256]}"
EXPECT="${2:-$(shasum -a 256 "$IMAGE" | awk '{print $1}')}"

NEW_SHA="aefdb584d08c2c88412c0a5390b9f265ff60eb977b187eb77b3f5470f44b59f2"
QTAGUID_SHA="5abcdad0b1f6a4981deb202af151d736622bc82b1561d59131488de0717d3bce"
STOCK_SHA="a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056"
SIZE="25165824"

say() { printf '\n=== %s ===\n' "$*"; }
die() { echo "ABORT: $*" >&2; exit 1; }
rsh() { "$ADB" shell "su -c '$1'"; }
fsize() { wc -c < "$1" | tr -d ' '; }

[ -f "$IMAGE" ] || die "找不到 $IMAGE"
GOT_SHA="$(shasum -a 256 "$IMAGE" | awk '{print $1}')"
[ "$GOT_SHA" = "$EXPECT" ] || die "本地镜像哈希不符: $GOT_SHA != $EXPECT"
[ "$(fsize "$IMAGE")" = "$SIZE" ] || die "本地镜像大小不是 $SIZE 字节"
if [ "$EXPECT" != "$NEW_SHA" ] && [ "$EXPECT" != "$QTAGUID_SHA" ] && [ "$EXPECT" != "$STOCK_SHA" ] && [ "${FORCE_UNKNOWN:-0}" != "1" ]; then
    die "未列入已知镜像哈希表；如确认要写入未知镜像，请设置 FORCE_UNKNOWN=1 并显式传入期望 SHA256"
fi

say "0. 设备与普通 adb shell 预检"
"$ADB" devices -l
"$ADB" shell id || die "adb shell 不可用"
MODEL="$("$ADB" shell getprop ro.product.model | tr -d '\r')"
BOOT="$("$ADB" shell getprop sys.boot_completed | tr -d '\r')"
LOCK="$("$ADB" shell getprop ro.boot.flash.locked | tr -d '\r')"
echo "model=$MODEL boot_completed=$BOOT flash_locked=$LOCK"
[ "$MODEL" = "RNE-AL00" ] || die "机型不符: $MODEL"
[ "$BOOT" = "1" ] || die "系统未启动完成"

say "1. root 通道与 kernel 分区检查"
rsh "id"
PART_REAL="$(rsh "readlink -f $PART" | tr -d '\r')"
echo "resolved_kernel_part=$PART_REAL"
[ "$PART_REAL" = "$EXPECTED_PART" ] || die "kernel 分区路径异常: '$PART_REAL'（期望 ${EXPECTED_PART}）"
rsh "ls -l $PART"
SECTORS="$(rsh "cat /sys/block/mmcblk0/mmcblk0p30/size" | tr -d '\r')"
echo "mmcblk0p30 sectors=$SECTORS"
[ "$SECTORS" = "49152" ] || die "kernel 分区扇区数不是 49152（24 MiB）"

say "1b. adb_root 持久配置检查"
FEAT="$(rsh "/data/adb/ksud feature get adb_root --config" 2>/dev/null | tr -d '\r' || true)"
echo "$FEAT"
if echo "$FEAT" | grep -qi 'Status: enabled\|Value: 1'; then
    die "adb_root 持久配置处于启用状态，拒绝刷写；请先按 docs/20270101-1100 关闭"
elif [ -z "$FEAT" ]; then
    echo "WARN: 未能读取 adb_root 持久配置（继续前请人工确认已关闭）"
fi

say "2. 备份当前 kernel 到本地"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP="$OUT_DIR/kernel_before_${TS}.img"
mkdir -p "$OUT_DIR"
rsh "dd if=$PART of=/data/local/tmp/kernel_before_flash.img bs=65536 && chmod 644 /data/local/tmp/kernel_before_flash.img"
"$ADB" pull /data/local/tmp/kernel_before_flash.img "$BACKUP"
[ "$(fsize "$BACKUP")" = "$SIZE" ] || die "备份文件大小异常: $BACKUP"
echo "backup=$BACKUP"
shasum -a 256 "$BACKUP"

say "3. 推送目标镜像并在手机上核验 SHA256"
PHONE_TMP="/data/local/tmp/flash_kernel.img"
"$ADB" push "$IMAGE" "$PHONE_TMP"
PHONE_SHA="$(rsh "sha256sum $PHONE_TMP" | awk '{print $1}' | tr -d '\r')"
echo "phone_sha256=$PHONE_SHA"
[ "$PHONE_SHA" = "$EXPECT" ] || die "推送后手机端哈希不符"

say "4. 写入 kernel 分区并 sync"
rsh "dd if=$PHONE_TMP of=$PART bs=65536"
rsh "sync"

say "5. 回读 kernel 分区并核验 SHA256"
READBACK_LOCAL="$OUT_DIR/k_readback_${TS}.img"
rsh "dd if=$PART of=/data/local/tmp/k_readback_flash.img bs=65536 && chmod 644 /data/local/tmp/k_readback_flash.img"
"$ADB" pull /data/local/tmp/k_readback_flash.img "$READBACK_LOCAL"
AFTER_SHA="$(shasum -a 256 "$READBACK_LOCAL" | awk '{print $1}')"
echo "readback_sha256=$AFTER_SHA"
[ "$AFTER_SHA" = "$EXPECT" ] || die "回读哈希不一致，禁止重启！备份在 $BACKUP"

say "DONE: 写入并回读校验通过（尚未重启，需人工确认后执行 adb reboot）"
echo "写入镜像: $IMAGE"
echo "回退备份: $BACKUP"
