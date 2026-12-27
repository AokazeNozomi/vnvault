"""Unit tests for vnvault_dlsite.py that run without network access."""
from __future__ import annotations

import base64
from http.cookiejar import Cookie, CookieJar
import json
import sys
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import vnvault_dlsite as worker  # noqa: E402
from bs4 import BeautifulSoup  # noqa: E402


def _make_cookie(name: str, value: str, domain: str, path: str = "/", expires: int | None = None) -> Cookie:
    return Cookie(
        0, name, value, None, False, domain, domain.startswith("."), False,
        path, True, True, expires, expires is None, None, None, {"HttpOnly": "True"},
    )


def _fake_jwt(claims: dict) -> str:
    header = base64.urlsafe_b64encode(b'{"alg":"none"}').rstrip(b"=").decode()
    body = base64.urlsafe_b64encode(json.dumps(claims).encode()).rstrip(b"=").decode()
    return f"{header}.{body}.sig"


class TestVnvaultDlsite(unittest.TestCase):
    def test_validate_public_address_rejects_non_global(self) -> None:
        self.assertEqual(worker.validate_public_address("151.101.3.52"), "151.101.3.52")
        for bad in ("127.0.0.1", "10.0.0.1", "192.168.1.1", "169.254.169.254", "::1", "0.0.0.0", "224.0.0.1"):
            with self.assertRaises(worker.WorkerError):
                worker.validate_public_address(bad)

    def test_resolve_pin_rejects_unknown_host_and_private_ip(self) -> None:
        with self.assertRaises(worker.WorkerError):
            worker.resolve_pin("evil.example.com")
        with patch("socket.getaddrinfo", return_value=[(2, 1, 6, "", ("10.0.0.5", 443))]):
            with self.assertRaises(worker.WorkerError):
                worker.resolve_pin("www.dlsite.com")
        with patch("socket.getaddrinfo", return_value=[(2, 1, 6, "", ("203.0.113.10", 443))]):
            with self.assertRaises(worker.WorkerError):
                worker.resolve_pin("www.dlsite.com")
        with patch("socket.getaddrinfo", return_value=[(2, 1, 6, "", ("151.101.3.52", 443))]):
            self.assertEqual(worker.resolve_pin("www.dlsite.com"), b"www.dlsite.com:443:151.101.3.52")

    def test_login_redirects_allows_dlsite_and_blocks_challenge_or_external(self) -> None:
        handler = worker.LoginRedirects()
        self.assertGreater(handler(b"HTTP/1.1 302 Found\r\n"), 0)
        self.assertGreater(handler(b"Location: https://play.dlsite.com/login/\r\n"), 0)
        self.assertIsNone(handler.failure)

        cf = worker.LoginRedirects()
        cf(b"HTTP/1.1 403 Forbidden\r\n")
        res = cf(b"cf-mitigated: challenge\r\n")
        self.assertEqual(cf.failure, "challenge")
        self.assertNotEqual(res, len(b"cf-mitigated: challenge\r\n"))

        ext = worker.LoginRedirects()
        ext(b"HTTP/1.1 302 Found\r\n")
        ext(b"Location: https://evil.example.com/\r\n")
        self.assertEqual(ext.failure, "invalid")

    def test_export_and_restore_session_prefers_exact_host(self) -> None:
        jar = CookieJar()
        future = int(time.time()) + 3600
        jar.set_cookie(_make_cookie("sid", "parent", ".dlsite.com", "/", future))
        jar.set_cookie(_make_cookie("sid", "exact", "play.dlsite.com", "/", future))
        exported = worker.export_session(jar, "play.dlsite.com")
        self.assertEqual(len(exported), 1)
        self.assertEqual(exported[0]["value"], "exact")
        restored = worker.restore_session(exported, "play.dlsite.com")
        self.assertEqual(len(restored), 1)

    def test_delivery_grant_validates_claims(self) -> None:
        now = time.time()
        token = _fake_jwt({"aud": "RJ123456", "exp": now + 600, "file": "RJ123456.zip"})
        jar = CookieJar()
        jar.set_cookie(_make_cookie("jwt", token, ".dlsite.com", "/", int(now) + 600))
        response = SimpleNamespace(cookies=SimpleNamespace(jar=jar))
        grant = worker.delivery_grant(
            response,
            "https://www.dlsite.com/home/download/=/product_id/RJ123456.html",
            "https://download.dlsite.com/get/RJ123456.zip",
        )
        self.assertEqual(grant, {"jwt": token})

        bad_token = _fake_jwt({"aud": "RJ999999", "exp": now + 600, "file": "RJ123456.zip"})
        bad_jar = CookieJar()
        bad_jar.set_cookie(_make_cookie("jwt", bad_token, ".dlsite.com", "/", int(now) + 600))
        bad_resp = SimpleNamespace(cookies=SimpleNamespace(jar=bad_jar))
        with self.assertRaises(worker.WorkerError):
            worker.delivery_grant(
                bad_resp,
                "https://www.dlsite.com/home/download/=/product_id/RJ123456.html",
                "https://download.dlsite.com/get/RJ123456.zip",
            )

    def test_archive_links_handles_number_part_and_direct(self) -> None:
        split_html = BeautifulSoup(
            '<a href="/home/download/split/=/product_id/RJ123456/number/2">Part 2</a>'
            '<a href="/home/download/split/=/product_id/RJ123456/number/1">Part 1</a>',
            "html.parser",
        )
        self.assertEqual(
            worker.archive_links(split_html, "https://www.dlsite.com/home/download/=/product_id/RJ123456.html", "RJ123456"),
            [
                "https://www.dlsite.com/home/download/split/=/product_id/RJ123456/number/1",
                "https://www.dlsite.com/home/download/split/=/product_id/RJ123456/number/2",
            ],
        )

        part_html = BeautifulSoup(
            '<a href="/home/download/=/product_id/RJ123456.part2.rar">p2</a>'
            '<a href="/home/download/=/product_id/RJ123456.part1.exe">p1</a>',
            "html.parser",
        )
        self.assertEqual(
            worker.archive_links(part_html, "https://www.dlsite.com/home/download/=/product_id/RJ123456.html", "RJ123456"),
            [
                "https://www.dlsite.com/home/download/=/product_id/RJ123456.part1.exe",
                "https://www.dlsite.com/home/download/=/product_id/RJ123456.part2.rar",
            ],
        )

        direct_html = BeautifulSoup(
            '<a href="https://download.dlsite.com/home/download/=/product_id/RJ123456.zip">DL</a>',
            "html.parser",
        )
        self.assertEqual(
            worker.archive_links(direct_html, "https://www.dlsite.com/home/download/=/product_id/RJ123456.html", "RJ123456"),
            ["https://download.dlsite.com/home/download/=/product_id/RJ123456.zip"],
        )

    def test_detect_magic(self) -> None:
        self.assertEqual(worker.detect_magic(b"PK\x03\x04xxxx"), "zip")
        self.assertEqual(worker.detect_magic(b"7z\xbc\xaf\x27\x1cxx"), "7z")
        self.assertEqual(worker.detect_magic(b"Rar!\x1a\x07xx"), "rar")
        self.assertEqual(worker.detect_magic(b"MZ\x90\x00xxxx"), "exe")
        self.assertIsNone(worker.detect_magic(b"<html>no"))


if __name__ == "__main__":
    unittest.main()
