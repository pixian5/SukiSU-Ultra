#!/usr/bin/env python3
"""把 4.4.23 内核裸 Image 封装成麦芒6 kernel 分区镜像。

严格复用 2027-01-01 已验证可启动的旧镜像封装格式：
- 2048 字节 ANDROID! 头沿用原厂 kernel.img，仅更新 kernel_size；
- gzip 压缩参数与旧镜像一致（gzip.compress level=9, mtime=0）；
- 压缩内核按 2048 对齐后，原样放入原厂 AVB0 元数据块（1536 字节）；
- 尾部 256 字节 AVBf 保留原厂 vbmtea_size 等字段，仅按旧打包脚本的方式更新
  original_image_size 与 vbmeta_offset（与旧可启动镜像字节级一致）。
"""
from __future__ import annotations

import gzip
import hashlib
import struct
import sys
from pathlib import Path

PART_SIZE = 25_165_824
PAGE = 2048
FOOTER_POS = 25_161_664
AVB_BLOCK_LEN = 1536


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def pack(stock_path: Path, image_path: Path, out_path: Path) -> dict:
    stock = stock_path.read_bytes()
    raw = image_path.read_bytes()
    if len(stock) != PART_SIZE:
        raise SystemExit(f"stock 大小不对: {len(stock)}")
    if stock[:8] != b"ANDROID!":
        raise SystemExit("stock 不是 ANDROID! bootimg")

    # 原厂 AVB0 元数据块（旧成功镜像证明可原样复用）
    avb0_off = stock.find(b"AVB0", PAGE)
    if avb0_off < 0:
        raise SystemExit("stock 中找不到 AVB0")
    avb_block = stock[avb0_off : avb0_off + AVB_BLOCK_LEN]
    if len(avb_block) != AVB_BLOCK_LEN:
        raise SystemExit("AVB0 块长度不足")

    # 与原旧镜像完全相同的 gzip 压缩方式
    comp = gzip.compress(raw, compresslevel=9, mtime=0)
    kernel_end = PAGE + len(comp)
    new_avb0_off = (kernel_end + PAGE - 1) // PAGE * PAGE
    avb_end = new_avb0_off + AVB_BLOCK_LEN
    if avb_end > FOOTER_POS:
        raise SystemExit(f"压缩后放不下: avb_end={avb_end} > footer={FOOTER_POS}")

    out = bytearray(PART_SIZE)
    out[:PAGE] = stock[:PAGE]
    struct.pack_into("<I", out, 8, len(comp))
    out[PAGE : PAGE + len(comp)] = comp
    out[new_avb0_off : new_avb0_off + AVB_BLOCK_LEN] = avb_block

    # 完全复刻旧镜像 footer：前两个 64 位字段按旧脚本的 native 小端写入，size 保持原厂字节
    footer = bytearray(stock[FOOTER_POS : FOOTER_POS + 256])
    if footer[:4] != b"AVBf":
        raise SystemExit("stock footer 不是 AVBf")
    struct.pack_into("<Q", footer, 12, new_avb0_off + 0x540)
    struct.pack_into("<Q", footer, 20, new_avb0_off)
    out[FOOTER_POS : FOOTER_POS + len(footer)] = footer

    out_path.write_bytes(out)
    # 自检：解压内核哈希、头、长度、AVB 块
    got_comp = out[PAGE : PAGE + len(comp)]
    if gzip.decompress(bytes(got_comp)) != raw:
        raise SystemExit("自检失败：解压后的内核与输入不一致")
    if out[:8] != b"ANDROID!" or struct.unpack_from("<I", out, 8)[0] != len(comp):
        raise SystemExit("自检失败：bootimg 头异常")
    if out[new_avb0_off : new_avb0_off + AVB_BLOCK_LEN] != avb_block:
        raise SystemExit("自检失败：AVB0 块异常")
    return {
        "out": str(out_path),
        "size": len(out),
        "out_sha256": sha256(bytes(out)),
        "raw_sha256": sha256(raw),
        "comp_size": len(comp),
        "avb0_off": new_avb0_off,
    }


def main() -> None:
    if len(sys.argv) != 4:
        raise SystemExit("用法: pack_kernel_rne.py <stock.img> <Image> <out.img>")
    info = pack(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
    for k, v in info.items():
        print(f"{k}={v}")


if __name__ == "__main__":
    main()
