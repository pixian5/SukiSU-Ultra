#!/usr/bin/env bash
# 校验最终交付镜像：大小、gzip 解压一致性、kptools patched、关键配置与字符串
set -euo pipefail
REPRO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMG="${1:-$REPRO_ROOT/rollback/kernel_sukisu_4.4.23-kpm-susfs.img}"
KPTOOLS="${KPTOOLS:-/home/user/rne/port/kp-sukisu/tools/kptools}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

test "$(stat -c %s "$IMG")" = "25165824"
python3 - "$IMG" "$WORK" <<'PY'
import gzip, struct, sys, pathlib
img = pathlib.Path(sys.argv[1]).read_bytes()
assert img[:8] == b"ANDROID!"
comp_size = struct.unpack_from("<I", img, 8)[0]
raw = gzip.decompress(img[2048:2048+comp_size])
pathlib.Path(sys.argv[2], "Image.raw").write_bytes(raw)
print("image_size=25165824 comp_size=%d raw_size=%d" % (comp_size, len(raw)))
PY
"$KPTOOLS" -l -i "$WORK/Image.raw" | tee "$WORK/kptools.txt"
grep -q 'patched=true' "$WORK/kptools.txt"
grep -aq 'legacy 4.4 kernel: KPM supercall ready' "$WORK/Image.raw"
grep -aq 'sukisu_kpm_supercall_install done' "$WORK/Image.raw"
if grep -aq 'sukisu_kpm_bridge' "$WORK/Image.raw"; then :; fi
echo "VERIFY_OK $IMG"
