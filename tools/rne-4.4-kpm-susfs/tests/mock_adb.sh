#!/usr/bin/env bash
# 自动化测试用的假 adb：只在临时目录模拟手机文件系统与 kernel 分区，不接触真实设备。
# 环境变量: MOCK_DIR（状态目录）、MOCK_LOG（命令日志，可选）
set -uo pipefail

MOCK_DIR="${MOCK_DIR:?MOCK_DIR required}"
STATE="$MOCK_DIR/state"
PHONE="$STATE/phone_fs"
PART="$STATE/kernel_partition.img"
LOG="${MOCK_LOG:-$MOCK_DIR/adb.log}"
mkdir -p "$PHONE/data/local/tmp" "$STATE"
printf '%s\n' "$*" >> "$LOG"

sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        sha256sum "$1" | awk '{print $1}'
    fi
}

[ -f "$PART" ] || dd if=/dev/zero of="$PART" bs=65536 count=384 >/dev/null 2>&1

cmd="$1"; shift || true
case "$cmd" in
    get-state)
        echo device
        ;;
    devices)
        echo "List of devices attached"
        echo "MOCKDEVICE	device product:HWRNE model:RNE_AL00 device:HWRNE transport_id:1"
        ;;
    push)
        src="$1"; dst="$2"
        mkdir -p "$PHONE$(dirname "$dst")"
        cp "$src" "$PHONE$dst"
        echo "pushed $src -> $dst"
        ;;
    pull)
        src="$1"; dst="$2"
        mkdir -p "$(dirname "$dst")"
        cp "$PHONE$src" "$dst"
        echo "pulled $src -> $dst"
        ;;
    exec-out)
        full="$*"
        if echo "$full" | grep -q 'dd if=/dev/block/platform/hi_mci.0/by-name/kernel'; then
            if [ "${MOCK_FAIL_BACKUP:-0}" = "1" ]; then
                echo corrupted
            else
                cat "$PART"
            fi
        else
            echo ""
        fi
        ;;
    shell)
        full="$*"
        # root 命令
        if echo "$full" | grep -q "^su -c "; then
            inner="$(printf '%s' "$full" | sed "s/^su -c '//; s/'$//")"
            case "$inner" in
                id)
                    echo "uid=0(root) gid=0(root) groups=0(root) context=u:r:ksu:s0"
                    ;;
                "cat /proc/self/attr/current")
                    echo "u:r:ksu:s0"
                    ;;
                "/data/adb/ksud feature get adb_root --config")
                    if [ -n "${MOCK_FEATURE_TEXT:-}" ]; then
                        printf '%s\n' "$MOCK_FEATURE_TEXT"
                    else
                        echo "Feature: adb_root (3)"
                        echo "Value: 0"
                        echo "Status: disabled"
                    fi
                    ;;
                "test -e /proc/net/xt_qtaguid/ctrl && echo yes")
                    [ "${MOCK_QCTRL:-yes}" = "yes" ] && echo yes
                    ;;
                "readlink -f /dev/block/platform/hi_mci.0/by-name/kernel")
                    [ "${MOCK_PART_REAL-/dev/block/mmcblk0p30}" = "__EMPTY__" ] || printf '%s\n' "${MOCK_PART_REAL-/dev/block/mmcblk0p30}"
                    ;;
                "ls -l /dev/block/platform/hi_mci.0/by-name/kernel")
                    echo "lrwxrwxrwx 1 root root 16 1970-01-01 00:00 /dev/block/platform/hi_mci.0/by-name/kernel -> /dev/block/mmcblk0p30"
                    ;;
                "cat /sys/block/mmcblk0/mmcblk0p30/size")
                    echo "${MOCK_SECTORS:-49152}"
                    ;;
                "/data/adb/ksud manager list")
                    echo "enabled: true"
                    echo "com.sukisu.ultra	860	947ae944f3de4ed4c21a7e4f7953ecf351bfa2b36239da37a34111ad29993eef	860"
                    echo "com.sukisu.ultra.a8	781	fe8121f79c3dda5ca790ad11451aca673cf97fd6f7207db10a8cf65c49612957	10130"
                    ;;
                "dmesg | grep -i \"kpm hello init\" | tail -10")
                    if [ -f "$STATE/hello_loaded" ]; then
                        echo "[    2.000000] kpm hello init"
                    fi
                    ;;
                dmesg*)
                    if [ "${MOCK_BAD_DMESG:-0}" = "1" ]; then
                        echo "dmesg: no matching logs"
                    else
                        echo "[    1.000000] sukisu_kpm_supercall_install done"
                        echo "[    1.100000] legacy 4.4 kernel: KPM supercall ready"
                        echo "[    1.200000] KernelSU: init"
                        echo "[    1.300000] susfs: v2.4.0 initialized"
                    fi
                    ;;
                "/data/adb/ksud kpm version")
                    echo "${MOCK_KPM_VERSION:-KPM loader version: 0.1.0}"
                    ;;
                "/data/adb/ksud kpm list")
                    if [ -f "$STATE/hello_loaded" ]; then
                        echo "kpm-hello-demo"
                    else
                        echo "No KPM modules loaded"
                    fi
                    ;;
                "/data/adb/ksud kpm load /data/local/tmp/hello.kpm")
                    if [ "${MOCK_HELLO_LOAD_FAIL:-0}" = "1" ]; then
                        echo "load failed"
                        exit 1
                    fi
                    if [ ! -f "$PHONE/data/local/tmp/hello.kpm" ]; then
                        echo "ENOENT: /data/local/tmp/hello.kpm"
                        exit 1
                    fi
                    touch "$STATE/hello_loaded"
                    echo "loaded kpm-hello-demo"
                    ;;
                "/data/adb/ksud kpm unload kpm-hello-demo")
                    if [ "${MOCK_HELLO_UNLOAD_FAIL:-0}" = "1" ]; then
                        echo "unload failed"
                        exit 1
                    fi
                    [ "${MOCK_HELLO_UNLOAD_RESIDUAL:-0}" = "1" ] || rm -f "$STATE/hello_loaded"
                    echo "unloaded kpm-hello-demo"
                    ;;
                "/data/adb/ksud susfs status")
                    if [ "${MOCK_BAD_SUSFS:-0}" = "1" ]; then
                        echo "unsupported"
                    else
                        echo "SUSFS status: enabled (v2.4.0)"
                    fi
                    ;;
                "/data/adb/ksud susfs version")
                    echo "v2.4.0"
                    ;;
                "/data/adb/ksud susfs implementation")
                    echo "builtin"
                    ;;
                "/data/adb/ksud susfs features")
                    echo "SUS_PATH: enabled"
                    echo "SUS_MOUNT: enabled"
                    ;;
                "sha256sum /data/local/tmp/hello.kpm")
                    f="$PHONE/data/local/tmp/hello.kpm"
                    [ -f "$f" ] && echo "$(sha256_file "$f")  /data/local/tmp/hello.kpm"
                    ;;
                "dd if=/dev/block/platform/hi_mci.0/by-name/kernel of=/data/local/tmp/kernel_before_flash.img bs=65536 && chmod 644 /data/local/tmp/kernel_before_flash.img")
                    cp "$PART" "$PHONE/data/local/tmp/kernel_before_flash.img"
                    ;;
                "sha256sum /data/local/tmp/flash_kernel.img")
                    f="$PHONE/data/local/tmp/flash_kernel.img"
                    [ -f "$f" ] && echo "$(sha256_file "$f")  /data/local/tmp/flash_kernel.img"
                    ;;
                "dd if=/data/local/tmp/flash_kernel.img of=/dev/block/platform/hi_mci.0/by-name/kernel bs=65536")
                    cp "$PHONE/data/local/tmp/flash_kernel.img" "$PART"
                    ;;
                "sync")
                    ;;
                "dd if=/dev/block/platform/hi_mci.0/by-name/kernel of=/data/local/tmp/k_readback_flash.img bs=65536 && chmod 644 /data/local/tmp/k_readback_flash.img")
                    if [ "${MOCK_CORRUPT_READBACK:-0}" = "1" ]; then
                        dd if=/dev/zero of="$PHONE/data/local/tmp/k_readback_flash.img" bs=65536 count=384 >/dev/null 2>&1
                    else
                        cp "$PART" "$PHONE/data/local/tmp/k_readback_flash.img"
                    fi
                    ;;
                *)
                    echo "MOCK_UNHANDLED_SU: $inner" >&2
                    exit 127
                    ;;
            esac
            exit $?
        fi
        case "$full" in
            id)
                echo "uid=2000(shell) gid=2000(shell) context=u:r:shell:s0"
                ;;
            "echo \${LD_PRELOAD:-none}")
                echo "${MOCK_PRELOAD:-none}"
                ;;
            "getprop ro.product.model")
                echo "${MOCK_MODEL:-RNE-AL00}"
                ;;
            "getprop sys.boot_completed")
                echo 1
                ;;
            "getprop ro.build.version.release")
                echo 8.0.0
                ;;
            "getprop ro.build.version.sdk")
                echo 26
                ;;
            "getprop ro.boot.flash.locked")
                echo 0
                ;;
            "getprop net.qtaguid_enabled")
                echo "${MOCK_QTAGUID:-1}"
                ;;
            "uname -a")
                echo "${MOCK_UNAME:-Linux localhost 4.4.23 #1 SMP PREEMPT Sat Jan 2 13:47:57 +08 2027 aarch64 GNU/Linux}"
                ;;
            "pm path com.sukisu.ultra.a8")
                echo "package:/data/app/com.sukisu.ultra.a8-abc/base.apk"
                ;;
            "dumpsys package com.sukisu.ultra.a8")
                echo "    versionCode=41261 minSdk=24 targetSdk=37"
                echo "    versionName=camellian-susfs-v0.0.7"
                ;;
            logcat*am_anr*)
                echo "${MOCK_ANR:-0}"
                ;;
            *)
                echo "MOCK_UNHANDLED_SHELL: $full" >&2
                exit 127
                ;;
        esac
        ;;
    *)
        echo "MOCK_UNHANDLED: $cmd $*" >&2
        exit 127
        ;;
esac
