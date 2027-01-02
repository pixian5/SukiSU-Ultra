#!/usr/bin/env python3
"""麦芒 6 裸 fastboot 恢复脚本的离线单元测试（不需要真机或 pyusb）。"""
from __future__ import annotations

import contextlib
import hashlib
import importlib.util
import io
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE.parent / "scripts" / "fastboot_recover_rne.py"
spec = importlib.util.spec_from_file_location("fastboot_recover_rne", SCRIPT)
fb = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(fb)


class FakeTransport:
    """最小 fastboot LK 状态机，用于离线验证协议顺序。"""

    def __init__(self, timeout_once: bool = False, wrong_size: int | None = None, reject_flash: bool = False):
        self.queue: list[bytes] = []
        self.state = "cmd"
        self.expect = 0
        self.received = bytearray()
        self.flashed = False
        self.rebooted = False
        self.timeout_once = timeout_once
        self.wrong_size = wrong_size
        self.reject_flash = reject_flash

    def _queue(self, data: bytes) -> None:
        self.queue.append(data)

    def write(self, data: bytes, timeout_ms: int = 2000) -> None:
        if self.state == "data":
            self.received.extend(data)
            if len(self.received) >= self.expect:
                self.state = "cmd"
                self._queue(b"OKAY")
            return
        cmd = data.decode("ascii")
        if cmd == "getvar:max-download-size":
            if self.timeout_once:
                self.timeout_once = False
                return  # 故意不回包，模拟重连首包丢失
            self._queue(b"OKAY0x1c200000")
        elif cmd.startswith("download:"):
            size = int(cmd.split(":", 1)[1], 16)
            reply_size = self.wrong_size if self.wrong_size is not None else size
            self._queue(b"DATA%08x" % reply_size)
            if reply_size == size:
                self.state = "data"
                self.expect = size
        elif cmd == "flash:kernel":
            if self.reject_flash:
                self._queue(b"FAILflash rejected")
            else:
                self.flashed = True
                self._queue(b"OKAY")
        elif cmd == "reboot":
            self.rebooted = True
            # 设备重启通常无响应；不排队，让客户端走“无响应属正常”分支
        else:
            self._queue(b"FAILunknown command")

    def read(self, max_bytes: int = 512, timeout_ms: int = 1500) -> bytes:
        if not self.queue:
            raise fb.FastbootTimeout("fake timeout")
        return self.queue.pop(0)


class FastbootRecoverTests(unittest.TestCase):
    def test_profiles_are_locked(self) -> None:
        self.assertEqual(
            fb.PROFILES["fixedsrc"]["sha256"],
            "7d8ac54022b8ddc557bb095b06fe714a8aa243befdb81ae369067b45d76eeac6",
        )
        self.assertEqual(
            fb.PROFILES["emergency"]["sha256"],
            "a596708fc00acce67fa3849fe1377f9d75460ef40e4bea8421bfd284f5e9b2c6",
        )
        self.assertEqual(
            fb.PROFILES["stock"]["sha256"],
            "a673eb2f1178b2fcfaed8aeefc369480903f770c0a549723c67b9cd6e0a7a056",
        )

    def test_parse_max_download_size(self) -> None:
        self.assertEqual(fb.parse_max_download_size(b"OKAY0x1c200000"), 471859200)
        self.assertEqual(fb.parse_max_download_size(b"OKAY0X1C200000"), 471859200)
        self.assertEqual(fb.parse_max_download_size(b"OKAY1c200000"), 471859200)
        self.assertEqual(fb.parse_max_download_size(b"OKAY471859200\x00"), 471859200)
        with self.assertRaises(fb.FastbootError):
            fb.parse_max_download_size(b"FAILCommand not allowed")

    def test_validate_image_size_and_hash(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "fake.img"
            data = bytes(fb.PART_SIZE)
            p.write_bytes(data)
            good = hashlib.sha256(data).hexdigest()
            self.assertEqual(fb.validate_image(p, good), data)
            with self.assertRaises(fb.FastbootError):
                fb.validate_image(p, "0" * 64)
            small = Path(td) / "small.img"
            small.write_bytes(b"x" * 1024)
            with self.assertRaises(fb.FastbootError):
                fb.validate_image(small, good)

    def test_flash_protocol_success(self) -> None:
        data = bytes(fb.PART_SIZE)
        fake = FakeTransport()
        client = fb.RawFastboot(fake)
        max_size = client.get_max_download_size()
        self.assertEqual(max_size, 471859200)
        client.flash_image("kernel", data, max_download_size=max_size)
        self.assertTrue(fake.flashed)
        self.assertEqual(bytes(fake.received), data)

    def test_flash_rejects_bad_partition_size_and_max_download(self) -> None:
        data = bytes(fb.PART_SIZE)
        fake = FakeTransport()
        client = fb.RawFastboot(fake)
        with self.assertRaises(fb.FastbootError):
            client.flash_image("boot", data)
        with self.assertRaises(fb.FastbootError):
            client.flash_image("kernel", b"short")
        with self.assertRaises(fb.FastbootError):
            client.flash_image("kernel", data, max_download_size=1024)
        with self.assertRaises(fb.FastbootError):
            client.flash_image("kernel", data[:-1])

    def test_first_packet_loss_retry(self) -> None:
        fake = FakeTransport(timeout_once=True)
        client = fb.RawFastboot(fake)
        max_size = client.get_max_download_size()
        self.assertEqual(max_size, 471859200)

    def test_data_size_mismatch_and_flash_reject(self) -> None:
        data = bytes(fb.PART_SIZE)
        fake = FakeTransport(wrong_size=fb.PART_SIZE - 1)
        client = fb.RawFastboot(fake)
        with self.assertRaises(fb.FastbootError):
            client.flash_image("kernel", data)
        fake2 = FakeTransport(reject_flash=True)
        client2 = fb.RawFastboot(fake2)
        with self.assertRaises(fb.FastbootError):
            client2.flash_image("kernel", data)
        self.assertFalse(fake2.flashed)

    def test_reboot_ignores_no_response(self) -> None:
        fake = FakeTransport()
        client = fb.RawFastboot(fake)
        client.reboot()
        self.assertTrue(fake.rebooted)

    def test_cli_dry_run(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "fake.img"
            data = bytes(fb.PART_SIZE)
            p.write_bytes(data)
            sha = hashlib.sha256(data).hexdigest()
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                rc = fb.main(["flash", "--image", str(p), "--sha256", sha, "--dry-run"])
            self.assertEqual(rc, 0)
            self.assertIn("DRY_RUN_OK", out.getvalue())
            with contextlib.redirect_stdout(io.StringIO()):
                with self.assertRaises(fb.FastbootError):
                    fb.main(["flash", "--image", str(p), "--sha256", "0" * 64, "--dry-run"])
            with contextlib.redirect_stdout(io.StringIO()):
                with self.assertRaises(fb.FastbootError):
                    fb.main(["flash", "--part", "boot", "--image", str(p), "--sha256", sha, "--dry-run"])

    def test_cli_recover_dry_run_target(self) -> None:
        # 证明 --target 解析确实落到固定文件名，并用临时目录替换镜像位置
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            for name in ("fixedsrc", "emergency", "stock"):
                item = fb.PROFILES[name]
                p = root / item["filename"]
                # 生成对应摘要的真实大小镜像代价高且无意义；这里只验证路径和错误哈希会被拒绝
                p.write_bytes(b"x" * fb.PART_SIZE)
                with self.assertRaises(fb.FastbootError):
                    fb.main(["recover", "--target", name, "--root-dir", td, "--dry-run"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
