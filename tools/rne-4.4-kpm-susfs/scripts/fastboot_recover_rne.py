#!/usr/bin/env python3
"""麦芒 6（RNE-AL00 / hi6250）裸 fastboot 恢复工具。

背景：该机型的受限 LK 只回答 getvar:max-download-size，其他 getvar（含 partition-size）
会返回 FAILCommand not allowed，导致 AOSP fastboot 在刷写前卡住。本工具直接用 pyusb
走 fastboot USB 原始协议（download:<size> + flash:kernel），只允许写 kernel 分区，
并且强制校验镜像大小与 SHA-256；默认写完不自动重启。

用法：
  fastboot_recover_rne.py probe
  fastboot_recover_rne.py recover --target fixedsrc [--root-dir ~/rne-rebuild-flash] [--reboot]
  fastboot_recover_rne.py flash --image /path/to/kernel.img --sha256 <hex> [--reboot] [--dry-run]
  fastboot_recover_rne.py reboot

注意：需要 pyusb（python3 -m pip install pyusb）以及系统有 libusb 后端；
macOS 上若使用项目已有虚拟环境，请用其 python 运行本脚本。
"""
from __future__ import annotations

import argparse
import hashlib
import re
import sys
import time
from pathlib import Path

PART_SIZE = 25_165_824  # 麦芒 6 kernel 分区固定 24 MiB（49152 扇区）
ALLOWED_PARTS = {"kernel"}  # 只允许操作 kernel 分区，避免误写 boot/ramdisk/recovery
VID = 0x18D1
PID = 0xD00D
USB_CLASS = 0xFF
USB_SUBCLASS = 0x42
USB_PROTOCOL = 0x03
CHUNK_SIZE = 64 * 1024
RECV_MAX = 4096

# 已知可启动镜像的白名单（按文件名和 SHA-256 锁定，防止误刷实验镜像）
PROFILES = {
    "fixedsrc": {
        "filename": "kernel_sukisu_4.4.23-qtaguid-fixedsrc.img",
        "sha256": "7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6",
        "desc": "当前正式修复版（源码修复 F2FS 内联目录死锁，保留签名回退扫描）",
    },
    "emergency": {
        "filename": "kernel_sukisu_4.4.23-qtaguid-nofallback.img",
        "sha256": "a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6",
        "desc": "应急备用版（4 字节修补，禁用签名回退扫描）",
    },
    "stock": {
        "filename": "kernel_stock.img",
        "sha256": "a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056",
        "desc": "原厂 kernel 镜像（最终回退）",
    },
}


class FastbootError(RuntimeError):
    """fastboot 协议或校验错误。"""


class FastbootTimeout(FastbootError):
    """等待 USB 响应超时（LK 重连首包可能丢失，需要重试）。"""


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def validate_image(path: Path, expected_sha256: str, expected_size: int = PART_SIZE) -> bytes:
    """校验镜像存在、大小严格等于 24 MiB、SHA-256 与期望一致；返回镜像字节。"""
    if not path.is_file():
        raise FastbootError(f"镜像不存在: {path}")
    size = path.stat().st_size
    if size != expected_size:
        raise FastbootError(f"镜像大小不符: {size} != {expected_size}（只接受麦芒 6 kernel 24 MiB 镜像）")
    got = sha256_file(path)
    expected = expected_sha256.strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise FastbootError(f"--sha256 不是 64 位十六进制摘要: {expected_sha256!r}")
    if got != expected:
        raise FastbootError(f"镜像 SHA-256 不符: {got} != {expected}")
    data = path.read_bytes()
    if len(data) != PART_SIZE:
        raise FastbootError(f"镜像读取长度异常: {len(data)}")
    return data


def parse_max_download_size(resp: bytes) -> int:
    """解析 LK 对 getvar:max-download-size 的响应。

    兼容 b'OKAY0x1c200000'、b'OKAY0X1C200000'、b'OKAY1c200000' 等格式。
    """
    if not resp.startswith(b"OKAY"):
        raise FastbootError(f"getvar:max-download-size 被拒绝或响应异常: {resp!r}")
    text = resp[4:].split(b"\x00", 1)[0].decode("ascii", errors="ignore").strip()
    # 真机 RNE-AL00 实测返回 b'OKAY471859200\x00'（十进制字符串）；
    # 同时兼容其他 LK 可能返回的 0x 十六进制或 8 位裸十六进制格式。
    m = re.search(r"0[xX]([0-9a-fA-F]+)", text)
    if m:
        return int(m.group(1), 16)
    if re.fullmatch(r"[0-9]+", text):
        return int(text, 10)
    m = re.fullmatch(r"([0-9a-fA-F]{8})", text)
    if m:
        return int(m.group(1), 16)
    raise FastbootError(f"无法解析 max-download-size 响应: {resp!r}")


class PyUsbTransport:
    """对 pyusb 设备 bulk 端点的薄封装，统一超时异常类型与短写检查。"""

    def __init__(self, dev, ep_in, ep_out):
        self.dev = dev
        self.ep_in = ep_in
        self.ep_out = ep_out

    def write(self, data: bytes, timeout_ms: int = 2000) -> None:
        try:
            written = self.dev.write(self.ep_out.bEndpointAddress, data, timeout=timeout_ms)
        except Exception as exc:  # noqa: BLE001 - 统一转成脚本内异常
            if "Timeout" in type(exc).__name__:
                raise FastbootTimeout(f"USB 写超时: {exc}") from exc
            raise FastbootError(f"USB 写失败: {type(exc).__name__}: {exc}") from exc
        if written != len(data):
            raise FastbootError(f"USB 短写: {written} != {len(data)}")

    def read(self, max_bytes: int = 512, timeout_ms: int = 1500) -> bytes:
        try:
            return bytes(self.dev.read(self.ep_in.bEndpointAddress, max_bytes, timeout=timeout_ms))
        except Exception as exc:  # noqa: BLE001
            if "Timeout" in type(exc).__name__:
                raise FastbootTimeout(f"USB 读超时: {exc}") from exc
            raise FastbootError(f"USB 读失败: {type(exc).__name__}: {exc}") from exc


def open_usb_transport() -> PyUsbTransport:
    """打开 18d1:d00d 的 fastboot bulk 接口。"""
    try:
        import usb.core
        import usb.util
    except Exception as exc:  # noqa: BLE001
        raise FastbootError(
            "缺少 pyusb；请先安装（python3 -m pip install pyusb）或用已装好 pyusb 的虚拟环境运行"
        ) from exc

    dev = usb.core.find(idVendor=VID, idProduct=PID)
    if dev is None:
        raise FastbootError(
            f"未找到 fastboot 设备 {VID:04x}:{PID:04x}；请确认手机已进入 fastboot（音量下 + 电源）"
        )
    try:
        dev.set_configuration()
    except Exception:  # noqa: BLE001 - 某些平台已自动配置，忽略即可
        pass
    cfg = dev.get_active_configuration()
    intf = None
    for itf in cfg:
        if (
            itf.bInterfaceClass,
            itf.bInterfaceSubClass,
            itf.bInterfaceProtocol,
        ) == (USB_CLASS, USB_SUBCLASS, USB_PROTOCOL):
            intf = itf
            break
    if intf is None:
        intf = cfg[(0, 0)]
    try:
        usb.util.detach_kernel_driver(dev, intf.bInterfaceNumber)
    except Exception:  # noqa: BLE001
        pass
    usb.util.claim_interface(dev, intf.bInterfaceNumber)
    ep_in = usb.util.find_descriptor(
        intf,
        custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN,
    )
    ep_out = usb.util.find_descriptor(
        intf,
        custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT,
    )
    if ep_in is None or ep_out is None:
        raise FastbootError("fastboot 接口缺少 bulk IN/OUT 端点")
    print(
        f"iface={intf.bInterfaceNumber} class={intf.bInterfaceClass:02x} "
        f"sub={intf.bInterfaceSubClass:02x} proto={intf.bInterfaceProtocol:02x} "
        f"in=0x{ep_in.bEndpointAddress:02x} out=0x{ep_out.bEndpointAddress:02x}",
        flush=True,
    )
    return PyUsbTransport(dev, ep_in, ep_out)


class RawFastboot:
    """libusb 之上的最小 fastboot 协议客户端。"""

    def __init__(self, transport):
        self.transport = transport

    def send_command(self, cmd: str, attempts: int = 4, timeout_ms: int = 1500) -> bytes:
        """发送单条命令并读取响应；首包丢失时重发同一命令。"""
        if not re.fullmatch(r"[ -~]+", cmd):
            raise FastbootError(f"非法命令字符: {cmd!r}")
        last_exc = None
        for attempt in range(1, attempts + 1):
            try:
                print(f">>> {cmd}", flush=True)
                self.transport.write(cmd.encode("ascii"), timeout_ms=1500)
                resp = self.transport.read(512, timeout_ms=timeout_ms)
                print(f"<<< {resp!r}", flush=True)
                return resp
            except FastbootError as exc:
                last_exc = exc
                print(f"命令 {cmd!r} 第 {attempt}/{attempts} 次无响应/失败: {exc}", flush=True)
                time.sleep(0.15)
        raise FastbootTimeout(f"命令 {cmd!r} 多次重试无响应: {last_exc}")

    def get_max_download_size(self) -> int:
        resp = self.send_command("getvar:max-download-size", attempts=4, timeout_ms=1500)
        return parse_max_download_size(resp)

    def _read_download_result(self, attempts: int = 3, timeout_ms: int = 15000) -> bytes:
        """读取数据发送完成后的 OKAY/FAIL 响应。"""
        last_exc = None
        for attempt in range(1, attempts + 1):
            try:
                resp = self.transport.read(512, timeout_ms=timeout_ms)
                print(f"<<< {resp!r}", flush=True)
                return resp
            except FastbootError as exc:
                last_exc = exc
                print(f"等待 download 结果第 {attempt}/{attempts} 次超时: {exc}", flush=True)
        raise FastbootTimeout(f"未收到 download 完成响应: {last_exc}")

    def flash_image(self, part: str, data: bytes, max_download_size: int | None = None) -> None:
        """按 download:<size> → 数据 → flash:<part> 顺序刷写；只允许 kernel。"""
        if part not in ALLOWED_PARTS:
            raise FastbootError(f"拒绝操作分区 {part!r}；只允许 {sorted(ALLOWED_PARTS)}")
        if len(data) != PART_SIZE:
            raise FastbootError(f"镜像长度不符: {len(data)} != {PART_SIZE}")
        if max_download_size is not None and len(data) > max_download_size:
            raise FastbootError(f"镜像超过设备 max-download-size: {len(data)} > {max_download_size}")

        resp = self.send_command(f"download:{len(data):08x}", attempts=4, timeout_ms=2500)
        if not resp.startswith(b"DATA"):
            raise FastbootError(f"设备未接受 download 命令: {resp!r}")
        if len(resp) < 12:
            raise FastbootError(f"DATA 响应长度异常: {resp!r}")
        try:
            want = int(resp[4:12], 16)
        except ValueError as exc:
            raise FastbootError(f"DATA 响应大小无法解析: {resp!r}") from exc
        if want != len(data):
            raise FastbootError(f"设备要求发送 {want} 字节，但镜像为 {len(data)} 字节")

        sent = 0
        t0 = time.time()
        while sent < len(data):
            chunk = data[sent : sent + CHUNK_SIZE]
            self.transport.write(chunk, timeout_ms=10000)
            sent += len(chunk)
            if sent % (1024 * 1024) == 0 or sent == len(data):
                print(f"sent {sent}/{len(data)} ({time.time() - t0:.1f}s)", flush=True)

        result = self._read_download_result()
        if not result.startswith(b"OKAY"):
            raise FastbootError(f"数据传输未得到 OKAY: {result!r}")

        resp = self.send_command(f"flash:{part}", attempts=4, timeout_ms=15000)
        if not resp.startswith(b"OKAY"):
            raise FastbootError(f"flash:{part} 未得到 OKAY: {resp!r}")
        print(f"FLASH_OKAY partition={part} size={len(data)}", flush=True)

    def reboot(self) -> None:
        """发送 reboot；设备重启后通常不再响应，因此只要求写入成功。"""
        for attempt in range(1, 5):
            try:
                print(">>> reboot", flush=True)
                self.transport.write(b"reboot", timeout_ms=1500)
                try:
                    resp = self.transport.read(512, timeout_ms=1500)
                    print(f"<<< {resp!r}", flush=True)
                except FastbootError:
                    print("reboot 命令已发送（设备直接重启、无响应属正常）", flush=True)
                return
            except FastbootError as exc:
                print(f"reboot 第 {attempt}/4 次失败: {exc}", flush=True)
                time.sleep(0.2)
        raise FastbootTimeout("reboot 命令多次重试仍失败")


def resolve_target(target: str, root_dir: Path) -> tuple[Path, str, str]:
    """按白名单解析目标镜像路径、期望 SHA 与说明。"""
    if target not in PROFILES:
        raise FastbootError(f"未知目标 {target!r}；可选: {', '.join(sorted(PROFILES))}")
    item = PROFILES[target]
    return root_dir / item["filename"], item["sha256"], item["desc"]


def print_targets() -> None:
    for name in ("fixedsrc", "emergency", "stock"):
        item = PROFILES[name]
        print(f"{name}: {item['filename']}  {item['sha256']}  {item['desc']}")


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="麦芒 6（RNE-AL00）裸 fastboot 恢复工具（仅写 kernel 分区）")
    sub = p.add_subparsers(dest="action", required=True)

    sub.add_parser("probe", help="只读探测 fastboot 设备与 max-download-size")
    sub.add_parser("targets", help="列出内置已知可启动镜像目标及 SHA-256")

    pr = sub.add_parser("recover", help="按内置白名单目标恢复 kernel 分区")
    pr.add_argument("--target", choices=sorted(PROFILES), required=True)
    pr.add_argument("--root-dir", default=str(Path.home() / "rne-rebuild-flash"), help="镜像所在目录")
    pr.add_argument("--dry-run", action="store_true", help="只做镜像与哈希校验，不访问 USB")
    pr.add_argument("--reboot", action="store_true", help="flash:kernel OKAY 后发送 reboot（默认不自动重启）")

    pf = sub.add_parser("flash", help="刷入指定镜像（必须给出 64 位 SHA-256；仅 kernel）")
    pf.add_argument("--part", default="kernel", help="分区名，只允许 kernel")
    pf.add_argument("--image", required=True, help="24 MiB kernel 分区镜像路径")
    pf.add_argument("--sha256", required=True, help="期望的镜像 SHA-256")
    pf.add_argument("--dry-run", action="store_true", help="只做镜像与哈希校验，不访问 USB")
    pf.add_argument("--reboot", action="store_true", help="flash:kernel OKAY 后发送 reboot（默认不自动重启）")

    sub.add_parser("reboot", help="向 fastboot 设备发送 reboot 并退出")
    return p


def main(argv: list[str] | None = None, transport=None) -> int:
    args = build_parser().parse_args(argv)

    if args.action == "targets":
        print_targets()
        return 0

    if args.action in ("recover", "flash"):
        if args.action == "recover":
            part = "kernel"
            image_path, expected_sha, desc = resolve_target(args.target, Path(args.root_dir).expanduser())
            print(f"target={args.target} desc={desc}")
        else:
            part = args.part
            image_path = Path(args.image).expanduser()
            expected_sha = args.sha256
        if part not in ALLOWED_PARTS:
            raise FastbootError(f"拒绝操作分区 {part!r}；只允许 {sorted(ALLOWED_PARTS)}")
        # 先做本地校验，之后再访问 USB；校验失败绝不进入 fastboot 协议流程
        data = validate_image(image_path, expected_sha)
        print(f"image={image_path} size={len(data)} sha256={expected_sha.lower()}")
        if args.dry_run:
            print(f"DRY_RUN_OK part={part} 未访问 USB，未写入设备")
            return 0
        # probe 失败不阻断（有的 LK 会丢首包或拒绝 getvar），但拿到上限时严格校验
        fb = RawFastboot(transport if transport is not None else open_usb_transport())
        max_size = None
        try:
            max_size = fb.get_max_download_size()
            print(f"max_download_size={max_size}")
        except FastbootError as exc:
            print(f"WARN: 无法读取 max-download-size（继续尝试 download）: {exc}", flush=True)
        fb.flash_image(part, data, max_download_size=max_size)
        if args.reboot:
            fb.reboot()
        else:
            print("未自动重启；请确认需要重启时再执行：adb reboot（系统已恢复）或本工具 reboot")
        print(f"FASTBOOT_RECOVER_OK part={part}")
        return 0

    fb = RawFastboot(transport if transport is not None else open_usb_transport())
    if args.action == "probe":
        max_size = fb.get_max_download_size()
        print(f"PROBE_OK max_download_size={max_size} ({max_size} bytes)", flush=True)
        return 0
    if args.action == "reboot":
        fb.reboot()
        print("REBOOT_SENT")
        return 0
    raise FastbootError(f"未知动作: {args.action}")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except FastbootError as exc:
        print(f"FASTBOOT_RECOVER_FAIL: {exc}", file=sys.stderr)
        sys.exit(1)
