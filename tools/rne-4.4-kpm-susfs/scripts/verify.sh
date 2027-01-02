#!/usr/bin/env bash
# 校验最终交付镜像：大小、gzip 解压一致性、可选 kptools patched=true、关键字符串。
# 兼容 macOS 与 Linux；找不到可执行 kptools 时会跳过 kptools 检查并给出 WARN（其余检查仍严格）。
set -euo pipefail
REPRO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMG="${1:-$REPRO_ROOT/rollback/kernel_sukisu_4.4.23-kpm-susfs.img}"
KPTOOLS="${KPTOOLS:-/home/user/rne/port/kp-sukisu/tools/kptools}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

[ -f "$IMG" ] || { echo "ERROR: 找不到镜像: $IMG" >&2; exit 1; }
IMG_SIZE="$(python3 -c 'import os,sys; print(os.path.getsize(sys.argv[1]))' "$IMG")"
[ "$IMG_SIZE" = "25165824" ] || { echo "ERROR: 镜像大小 $IMG_SIZE != 25165824" >&2; exit 1; }

python3 - "$IMG" "$WORK" <<'PY'
import gzip, struct, sys, pathlib
img = pathlib.Path(sys.argv[1]).read_bytes()
assert img[:8] == b"ANDROID!", "not an ANDROID! partition image"
comp_size = struct.unpack_from("<I", img, 8)[0]
raw = gzip.decompress(img[2048:2048+comp_size])
out = pathlib.Path(sys.argv[2], "Image.raw")
out.write_bytes(raw)
print("image_size=%d comp_size=%d raw_size=%d" % (len(img), comp_size, len(raw)))
PY

if [ -x "$KPTOOLS" ]; then
    "$KPTOOLS" -l -i "$WORK/Image.raw" | tee "$WORK/kptools.txt"
    grep -q 'patched=true' "$WORK/kptools.txt"
else
    echo "WARN: 未找到可执行 kptools ($KPTOOLS)，跳过 kptools patched=true 检查"
fi

grep -aq 'legacy 4.4 kernel: KPM supercall ready' "$WORK/Image.raw"
grep -aq 'sukisu_kpm_supercall_install done' "$WORK/Image.raw"
echo "VERIFY_OK $IMG"
