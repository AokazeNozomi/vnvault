"""Unit tests for vnvault_dlsite.py that run without network access."""
from __future__ import annotations

import asyncio
import base64
from http.cookiejar import Cookie, CookieJar
import json
import sys
import tempfile
import time
from types import SimpleNamespace
import unittest
from unittest.mock import AsyncMock, patch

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

    def test_response_for_login_redirect_raises_session(self) -> None:
        class _Headers:
            def get(self, key: str, default: str = "") -> str:
                return default

            def get_list(self, key: str) -> list[str]:
                return ["https://login.dlsite.com/login/"] if key.lower() == "location" else []

        class _FakeResponse:
            status_code = 302
            headers = _Headers()

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

        class _FakeSession:
            def __init__(self, **kwargs):
                pass

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            def stream(self, *args, **kwargs):
                return _FakeResponse()

        async def run() -> None:
            with patch.object(worker, "resolve_pin", return_value=b"www.dlsite.com:443:151.101.3.52"), \
                 patch.object(worker, "AsyncSession", _FakeSession):
                async with worker.response_for(
                    "https://www.dlsite.com/home/download/=/product_id/RJ123456.html",
                    CookieJar(),
                    1024,
                ):
                    pass

        with self.assertRaises(worker.WorkerError) as ctx:
            asyncio.run(run())
        self.assertEqual(ctx.exception.code, "session")

    def test_safe_volume_name_preserves_original_names_and_sanitizes(self) -> None:
        resp_url = SimpleNamespace(
            headers={},
            url="https://download.dlsite.com/get/RJ123456.part1.exe",
        )
        self.assertEqual(
            worker.safe_volume_name(resp_url, "https://www.dlsite.com/x/1", 1, "exe"),
            "RJ123456.part1.exe",
        )
        resp_cd = SimpleNamespace(
            headers={"content-disposition": "attachment; filename*=UTF-8''../../Game%20Title.7z.002"},
            url="https://download.dlsite.com/get/blob",
        )
        self.assertEqual(
            worker.safe_volume_name(resp_cd, "https://www.dlsite.com/x/2", 2, None),
            "Game Title.7z.002",
        )
        resp_reserved = SimpleNamespace(
            headers={"content-disposition": 'attachment; filename="CON.part1.exe"'},
            url="https://download.dlsite.com/get/1",
        )
        self.assertEqual(
            worker.safe_volume_name(resp_reserved, "https://www.dlsite.com/x/1", 1, "exe"),
            "part_001.exe",
        )

    def test_stream_to_file_allows_magicless_continuation_part(self) -> None:
        class _Headers:
            def get(self, key: str, default: str | None = None):
                return "12" if key.lower() == "content-length" else default

        class _ChunkResp:
            headers = _Headers()

            async def aiter_content(self):
                yield b"continuation"

        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "part.tmp"
            fmt, size = asyncio.run(
                worker.stream_to_file(_ChunkResp(), target, 100, require_magic=False)
            )
            self.assertIsNone(fmt)
            self.assertEqual(size, 12)
            self.assertEqual(target.read_bytes(), b"continuation")

            strict_target = Path(tmp) / "strict.tmp"
            with self.assertRaises(worker.WorkerError) as ctx:
                asyncio.run(
                    worker.stream_to_file(_ChunkResp(), strict_target, 100, require_magic=True)
                )
            self.assertEqual(ctx.exception.code, "invalid")
            self.assertFalse(strict_target.exists())

    def test_archive_links_rejects_ambiguous_part_groups(self) -> None:
        ambiguous = BeautifulSoup(
            '<a href="/home/download/=/product_id/RJ123456/a.part1.rar">A1</a>'
            '<a href="/home/download/=/product_id/RJ123456/b.part1.rar">B1</a>',
            "html.parser",
        )
        with self.assertRaises(worker.WorkerError) as ctx:
            worker.archive_links(
                ambiguous,
                "https://www.dlsite.com/home/download/=/product_id/RJ123456.html",
                "RJ123456",
            )
        self.assertEqual(ctx.exception.code, "unavailable")

    def test_pack_stored_zip_rejects_before_writing_when_over_max_bytes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            part = Path(tmp) / "RJ123456.part1.exe"
            part.write_bytes(b"0" * 64)
            dest = Path(tmp) / "out.zip"
            expected = worker._expected_stored_zip_size([part])
            with self.assertRaises(worker.WorkerError) as ctx:
                worker._pack_stored_zip([part], dest, expected - 1)
            self.assertEqual(ctx.exception.code, "limit")
            self.assertFalse(dest.exists())
            worker._pack_stored_zip([part], dest, expected)
            self.assertTrue(dest.exists())
            self.assertLessEqual(dest.stat().st_size, expected)

    def test_expected_stored_zip_size_matches_zipfile_near_zip64_limit(self) -> None:
        import zipfile

        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(zipfile, "ZIP64_LIMIT", 1000):
                # (1000 / 1.05, 1000]: local header uses ZIP64 and pushes offset past ZIP64_LIMIT.
                for size in (960, 1050):
                    part = Path(tmp) / "a.bin"
                    part.write_bytes(b"x" * size)
                    dest = Path(tmp) / f"out-{size}.zip"
                    expected = worker._expected_stored_zip_size([part])
                    worker._pack_stored_zip([part], dest, expected)
                    self.assertEqual(dest.stat().st_size, expected)
                    dest.unlink()
                    with self.assertRaises(worker.WorkerError) as ctx:
                        worker._pack_stored_zip([part], dest, expected - 1)
                    self.assertEqual(ctx.exception.code, "limit")
                    self.assertFalse(dest.exists())

    def test_fetch_owned_handles_whitespace_only_work_name(self) -> None:
        work = SimpleNamespace(
            product_id="RJ123456",
            work_name="   ",
            age_category=1,
            work_type="ADV",
        )

        class _FakeClient:
            session = SimpleNamespace(cookies=SimpleNamespace(jar=CookieJar()))

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def purchases(self):
                yield work, None

        async def run():
            with patch.object(worker, "play_client", AsyncMock(return_value=_FakeClient())), \
                 patch.object(worker, "restore_session", return_value=CookieJar()), \
                 patch.object(worker, "verify_access", AsyncMock(return_value=1)), \
                 patch.object(worker, "export_session", return_value=[]):
                return await worker._fetch_owned([{"domain": "play.dlsite.com"}])

        items, _ = asyncio.run(run())
        self.assertEqual(items, [{"id": "RJ123456", "title": "RJ123456", "isAdult": False}])

    def test_normalize_cover_url_and_fetch_owned_cover(self) -> None:
        self.assertEqual(
            worker._normalize_cover_url("//img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg"),
            "https://img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("http://img.dlsite.jp/cover.jpg"),
            "https://img.dlsite.jp/cover.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("https://img.dlsite.jp:443/cover.jpg?v=1"),
            "https://img.dlsite.jp/cover.jpg?v=1",
        )
        self.assertEqual(
            worker._normalize_cover_url("/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg"),
            "https://img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg"),
            "https://img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("/resize/images2/work/doujin/RJ124000/RJ123456_img_main_240x240.jpg"),
            "https://img.dlsite.jp/resize/images2/work/doujin/RJ124000/RJ123456_img_main_240x240.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url({"mini": "https://img.dlsite.jp/mini.jpg", "url": "//img.dlsite.jp/main.jpg"}),
            "https://img.dlsite.jp/main.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url({"ja_JP": "https://img.dlsite.jp/ja.jpg"}),
            "https://img.dlsite.jp/ja.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("https://img.dlsite.com/cover.jpg"),
            "https://img.dlsite.com/cover.jpg",
        )
        self.assertEqual(
            worker._normalize_cover_url("https://media.dlsite.com/cover.jpg"),
            "https://media.dlsite.com/cover.jpg",
        )
        for bad in (
            None,
            "",
            "https://evil.example.com/cover.jpg",
            "https://user:pass@img.dlsite.jp/cover.jpg",
            "https://img.dlsite.jp:8443/cover.jpg",
            "https://img.dlsite.jp/a/../b.jpg",
            "https://img.dlsite.jp/cover.jpg#frag",
            "https://img.dlsite.jp/bad\ncover.jpg",
            "https://img.dlsite.jp/" + ("a" * 2048),
        ):
            self.assertIsNone(worker._normalize_cover_url(bad), f"expected None for {bad!r}")

        work = SimpleNamespace(
            product_id="RJ123456",
            work_name="Sample Work",
            age_category=1,
            work_type="ADV",
            work_image="//img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg",
        )
        fallback_work = SimpleNamespace(
            product_id="RJ654321",
            work_name="Fallback Work",
            age_category=1,
            work_type=SimpleNamespace(value="DNV"),
            work_image=None,
            sample_images=[
                "https://img.dlsite.jp/modpub/images2/work/doujin/RJ100000/RJ099999_img_mini.jpg",
                "/modpub/images2/work/doujin/RJ100000/RJ099999_img_smp1.jpg",
            ],
        )

        class _FakeClient:
            session = SimpleNamespace(cookies=SimpleNamespace(jar=CookieJar()))

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def purchases(self):
                yield work, None
                yield fallback_work, None

        async def run():
            with patch.object(worker, "play_client", AsyncMock(return_value=_FakeClient())), \
                 patch.object(worker, "restore_session", return_value=CookieJar()), \
                 patch.object(worker, "verify_access", AsyncMock(return_value=2)), \
                 patch.object(worker, "export_session", return_value=[]):
                return await worker._fetch_owned([{"domain": "play.dlsite.com"}])

        items, _ = asyncio.run(run())
        self.assertEqual(
            items,
            [
                {
                    "id": "RJ123456",
                    "title": "Sample Work",
                    "isAdult": False,
                    "coverUrl": "https://img.dlsite.jp/modpub/images2/work/doujin/RJ124000/RJ123456_img_main.jpg",
                },
                {
                    "id": "RJ654321",
                    "title": "Fallback Work",
                    "isAdult": False,
                    "coverUrl": "https://img.dlsite.jp/modpub/images2/work/doujin/RJ100000/RJ099999_img_smp1.jpg",
                },
            ],
        )

    def test_fetch_owned_filters_to_game_work_types_only(self) -> None:
        from dlsite_async.work import WorkType

        game_codes = (
            "ACN",
            "ADV",
            "DNV",
            "ETC",
            "PZL",
            "QIZ",
            "RPG",
            "SLN",
            "STG",
            "TBL",
            "TYP",
        )
        non_game_codes = (
            "SOU",
            "MUS",
            "MNG",
            "SCM",
            "ICG",
            "WBT",
            "VCM",
            "NRE",
            "PBC",
            "MOV",
            "IMT",
            "AMT",
            "TOL",
            "ET3",
        )
        # Verify the test covers every WorkType enum member defined by dlsite_async.
        self.assertEqual(
            {member.value for member in WorkType},
            set(game_codes) | set(non_game_codes),
        )

        works = []
        expected_ids = []
        idx = 100001
        for code in game_codes:
            wid = f"RJ{idx}"
            idx += 1
            wt = WorkType(code) if idx % 2 == 0 else f" {code.lower()} "
            works.append(
                SimpleNamespace(
                    product_id=wid,
                    work_name=f"Game {code}",
                    age_category=1,
                    work_type=wt,
                )
            )
            expected_ids.append(wid)
        for code in non_game_codes:
            wid = f"RJ{idx}"
            idx += 1
            works.append(
                SimpleNamespace(
                    product_id=wid,
                    work_name=f"NonGame {code}",
                    age_category=1,
                    work_type=WorkType(code),
                )
            )
        works.append(
            SimpleNamespace(
                product_id=f"RJ{idx}",
                work_name="None Type",
                age_category=1,
                work_type=None,
            )
        )
        idx += 1
        works.append(
            SimpleNamespace(
                product_id=f"RJ{idx}",
                work_name="Missing Type",
                age_category=1,
            )
        )
        idx += 1
        works.append(
            SimpleNamespace(
                product_id=f"RJ{idx}",
                work_name="Unknown Type",
                age_category=1,
                work_type="XYZ",
            )
        )

        class _FakeClient:
            session = SimpleNamespace(cookies=SimpleNamespace(jar=CookieJar()))

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def purchases(self):
                for item in works:
                    yield item, None

        async def run():
            with patch.object(worker, "play_client", AsyncMock(return_value=_FakeClient())), \
                 patch.object(worker, "restore_session", return_value=CookieJar()), \
                 patch.object(worker, "verify_access", AsyncMock(return_value=len(works))), \
                 patch.object(worker, "export_session", return_value=[]):
                return await worker._fetch_owned([{"domain": "play.dlsite.com"}])

        items, _ = asyncio.run(run())
        self.assertEqual([item["id"] for item in items], expected_ids)

    def test_download_product_rejects_non_game_work(self) -> None:
        voice_work = SimpleNamespace(
            product_id="RJ200001",
            work_name="Voice Track",
            age_category=1,
            work_type="SOU",
        )

        class _FakeClient:
            session = SimpleNamespace(cookies=SimpleNamespace(jar=CookieJar()))

            async def __aenter__(self):
                return self

            async def __aexit__(self, *args):
                return False

            async def purchases(self):
                yield voice_work, None

        with tempfile.TemporaryDirectory() as tmp:
            with patch.object(worker, "play_client", AsyncMock(return_value=_FakeClient())), \
                 patch.object(worker, "restore_session", return_value=CookieJar()), \
                 patch.object(worker, "verify_access", AsyncMock(return_value=1)), \
                 patch.object(worker, "export_session", return_value=[]):
                with self.assertRaises(worker.WorkerError) as ctx:
                    asyncio.run(
                        worker.download_product({
                            "op": "download",
                            "productId": "RJ200001",
                            "standardOnly": False,
                            "maxBytes": 4096,
                            "outputDir": tmp,
                            "cookies": [
                                {"name": "p", "value": "1", "domain": "play.dlsite.com", "path": "/"},
                                {"name": "w", "value": "1", "domain": "www.dlsite.com", "path": "/"},
                            ],
                        })
                    )
            self.assertEqual(ctx.exception.code, "unavailable")

    def test_download_product_emits_progress_on_stderr_without_polluting_stdout(self) -> None:
        import io
        from contextlib import asynccontextmanager, redirect_stderr

        class _Headers:
            def __init__(self, values: dict[str, str]):
                self._values = {k.lower(): v for k, v in values.items()}

            def get(self, key: str, default: str | None = None):
                return self._values.get(key.lower(), default)

        class _Resp:
            def __init__(self, headers: dict[str, str], chunks: list[bytes], url: str):
                self.headers = _Headers(headers)
                self._chunks = chunks
                self.url = url

            async def aiter_content(self):
                for chunk in self._chunks:
                    yield chunk

        @asynccontextmanager
        async def _fake_single(url: str, jar, limit: int):
            yield _Resp(
                {"content-type": "application/zip", "content-length": "8"},
                [b"PK\x03\x04", b"data"],
                url,
            )

        with tempfile.TemporaryDirectory() as tmp:
            err = io.StringIO()
            with redirect_stderr(err), \
                 patch.object(worker, "_fetch_owned", AsyncMock(return_value=([{"id": "RJ123456", "isAdult": False}], []))), \
                 patch.object(worker, "check_product_rating", AsyncMock()), \
                 patch.object(worker, "response_for", _fake_single):
                res = asyncio.run(
                    worker.download_product({
                        "op": "download",
                        "productId": "RJ123456",
                        "standardOnly": True,
                        "maxBytes": 4096,
                        "outputDir": tmp,
                        "cookies": [
                            {"name": "p", "value": "1", "domain": "play.dlsite.com", "path": "/"},
                            {"name": "w", "value": "1", "domain": "www.dlsite.com", "path": "/"},
                        ],
                    })
                )
            self.assertTrue(res["ok"])
            events = [
                json.loads(line.removeprefix("VNV_PROGRESS "))
                for line in err.getvalue().splitlines()
                if line.startswith("VNV_PROGRESS ")
            ]
            self.assertTrue(any(e["phase"] == "downloading" and e["downloadedBytes"] == 8 and e["progress"] == 1.0 for e in events))

        # Multipart emits downloading (with part/parts), packing, and verifying.
        with tempfile.TemporaryDirectory() as tmp:
            err = io.StringIO()
            call_count = 0

            @asynccontextmanager
            async def _fake_multi(url: str, jar, limit: int):
                nonlocal call_count
                call_count += 1
                if call_count == 1:
                    yield _Resp(
                        {"content-type": "text/html"},
                        [
                            b'<a href="/home/download/split/=/product_id/RJ123456/number/1">p1</a>'
                            b'<a href="/home/download/split/=/product_id/RJ123456/number/2">p2</a>'
                        ],
                        url,
                    )
                elif call_count == 2:
                    yield _Resp(
                        {"content-type": "application/octet-stream", "content-length": "8"},
                        [b"PK\x03\x04abcd"],
                        "https://download.dlsite.com/get/RJ123456.part1.zip",
                    )
                else:
                    yield _Resp(
                        {"content-type": "application/octet-stream", "content-length": "6"},
                        [b"second"],
                        "https://download.dlsite.com/get/RJ123456.part2.zip",
                    )

            with redirect_stderr(err), \
                 patch.object(worker, "_fetch_owned", AsyncMock(return_value=([{"id": "RJ123456", "isAdult": False}], []))), \
                 patch.object(worker, "check_product_rating", AsyncMock()), \
                 patch.object(worker, "response_for", _fake_multi):
                res = asyncio.run(
                    worker.download_product({
                        "op": "download",
                        "productId": "RJ123456",
                        "standardOnly": True,
                        "maxBytes": 65536,
                        "outputDir": tmp,
                        "cookies": [
                            {"name": "p", "value": "1", "domain": "play.dlsite.com", "path": "/"},
                            {"name": "w", "value": "1", "domain": "www.dlsite.com", "path": "/"},
                        ],
                    })
                )
            self.assertTrue(res["ok"])
            events = [
                json.loads(line.removeprefix("VNV_PROGRESS "))
                for line in err.getvalue().splitlines()
                if line.startswith("VNV_PROGRESS ")
            ]
            self.assertTrue(any(e["phase"] == "downloading" and e.get("part") == 1 and e.get("parts") == 2 for e in events))
            self.assertTrue(any(e["phase"] == "downloading" and e.get("part") == 2 and e.get("parts") == 2 for e in events))
            self.assertTrue(any(e["phase"] == "packing" for e in events))
            self.assertTrue(any(e["phase"] == "verifying" and e["progress"] == 1.0 for e in events))


if __name__ == "__main__":
    unittest.main()
