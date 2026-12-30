"""One-shot DLsite PlayAPI and original archive worker for VNVault.

Reads one JSON request from stdin and writes one JSON response to stdout.
Never reads credentials from argv or environment variables, and fails closed
on Cloudflare challenges (`cf-mitigated: challenge` -> `challenge`).
"""
from __future__ import annotations

import asyncio
import base64
from contextlib import asynccontextmanager
from datetime import datetime
from email.utils import parsedate_to_datetime
import hashlib
from http.cookiejar import Cookie, CookieJar
from ipaddress import ip_address
import json
from pathlib import Path
import posixpath
import re
import shutil
import socket
import sys
import time
from typing import Any, AsyncIterator
from urllib.parse import unquote, urljoin, urlsplit
import zipfile

from bs4 import BeautifulSoup
from curl_cffi import CurlOpt
from curl_cffi.curl import CURL_WRITEFUNC_ERROR
from curl_cffi.requests import AsyncSession
from curl_cffi.requests.exceptions import RequestException
from dlsite_async import DlsiteAPI, PlayAPI
from dlsite_async.exceptions import AuthenticationError, ScrapingError

Message = dict[str, Any]
HOST = "www.dlsite.com"
LOGIN_HOST = "login.dlsite.com"
PLAY_HOST = "play.dlsite.com"
DELIVERY_HOST = "download.dlsite.com"
ALLOWED_HOSTS = frozenset({HOST, LOGIN_HOST, PLAY_HOST, DELIVERY_HOST})
_COVER_HOSTS = frozenset({"img.dlsite.jp", "img.dlsite.com", "media.dlsite.com"})
# DLsite official Games WorkType codes (excluding Voice/ASMR, Music, Manga,
# CG, Books/Novels, Video, Materials, Tools, and Misc non-game works).
_GAME_WORK_TYPES = frozenset({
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
})


def _is_game_work(work: Any) -> bool:
    raw = getattr(work, "work_type", None)
    code = getattr(raw, "value", raw)
    if not isinstance(code, str):
        return False
    return code.strip().upper() in _GAME_WORK_TYPES


def _normalize_cover_url(raw: Any) -> str | None:
    if isinstance(raw, dict):
        for key in ("url", "main", "sam", "mini"):
            if key in raw:
                found = _normalize_cover_url(raw[key])
                if found is not None:
                    return found
        for key, value in raw.items():
            if key in ("url", "main", "sam", "mini") or not isinstance(value, str):
                continue
            found = _normalize_cover_url(value)
            if found is not None:
                return found
        return None
    if not isinstance(raw, str):
        return None
    trimmed = raw.strip()
    if not trimmed or len(trimmed) > 2048 or re.search(r"[\x00-\x20\x7f\\]", trimmed):
        return None
    lower = trimmed.lower()
    if trimmed.startswith("//"):
        trimmed = "https:" + trimmed
    elif lower.startswith("http://"):
        trimmed = "https://" + trimmed[7:]
    elif lower.startswith(("/modpub/", "/resize/")):
        trimmed = "https://img.dlsite.jp" + trimmed
    elif lower.startswith(("modpub/", "resize/")):
        trimmed = "https://img.dlsite.jp/" + trimmed
    parsed = urlsplit(trimmed)
    host = parsed.hostname.lower() if parsed.hostname else ""
    try:
        port = parsed.port
    except ValueError:
        return None
    if (
        parsed.scheme.lower() != "https"
        or not host
        or parsed.username is not None
        or parsed.password is not None
        or parsed.fragment
        or port not in (None, 443)
        or host not in _COVER_HOSTS
        or not parsed.path.startswith("/")
        or ".." in parsed.path.split("/")
    ):
        return None
    canonical = f"https://{host}{parsed.path}"
    if parsed.query:
        canonical = f"{canonical}?{parsed.query}"
    return canonical


def _extract_work_cover_url(work: Any) -> str | None:
    cover = _normalize_cover_url(getattr(work, "work_image", None))
    if cover is not None:
        return cover
    samples = getattr(work, "sample_images", None)
    if not isinstance(samples, (list, tuple)):
        return None
    fallback: str | None = None
    for sample in samples:
        candidate = _normalize_cover_url(sample)
        if candidate is None:
            continue
        sample_path = urlsplit(candidate).path.lower()
        if not sample_path.endswith(("_mini.jpg", "_mini.webp")):
            return candidate
        if fallback is None:
            fallback = candidate
    return fallback

CODE = re.compile(r"^[RBV]J\d{6,8}$", re.ASCII)
MAX_STDIN = 2 * 1024 * 1024
MAX_META = 16 * 1024 * 1024
MAX_PAGE = 2 * 1024 * 1024
MAGIC: tuple[tuple[bytes, str], ...] = (
    (b"PK\x03\x04", "zip"),
    (b"7z\xbc\xaf\x27\x1c", "7z"),
    (b"Rar!\x1a\x07", "rar"),
    (b"MZ", "exe"),
)
ALLOWED_ERRORS = frozenset({
    "credentials",
    "session",
    "challenge",
    "content_denied",
    "unavailable",
    "rate_limited",
    "limit",
    "invalid",
    "upstream",
})
_INVALID_NAME_CHARS = re.compile(r'[\x00-\x1f\x7f\\/:*?"<>|]')
_RESERVED_WINDOWS_NAME = re.compile(
    r"^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)", re.I
)
_VOLUME_NAME_RE = re.compile(
    r"\.(?:part\d{1,3}\.(?:exe|rar|zip|7z)|(?:7z|zip|rar)\.\d{3})$", re.I
)
_CD_FILENAME_STAR = re.compile(
    r"filename\*\s*=\s*utf-8''([^;\r\n]+)", re.I
)
_CD_FILENAME = re.compile(r'filename\s*=\s*(?:"([^"]+)"|([^;\s]+))', re.I)


def is_portable_name(name: str) -> bool:
    return (
        bool(name)
        and len(name) <= 255
        and not name.startswith(".")
        and not name.endswith(".")
        and not name.endswith(" ")
        and _INVALID_NAME_CHARS.search(name) is None
        and _RESERVED_WINDOWS_NAME.match(name) is None
    )


def _content_disposition_filename(header: str | None) -> str | None:
    if not header:
        return None
    star = _CD_FILENAME_STAR.search(header)
    if star:
        return unquote(star.group(1).strip())
    plain = _CD_FILENAME.search(header)
    if plain:
        return plain.group(1) or plain.group(2)
    return None


def safe_volume_name(
    response: Any, link: str, index: int, fmt: str | None
) -> str:
    headers = getattr(response, "headers", None)
    disposition = headers.get("content-disposition") if headers is not None else None
    candidates = (
        _content_disposition_filename(disposition),
        unquote(urlsplit(str(getattr(response, "url", ""))).path),
        unquote(urlsplit(link).path),
    )
    for raw in candidates:
        if not raw:
            continue
        base = posixpath.basename(raw.replace("\\", "/")).strip()
        sanitized = _INVALID_NAME_CHARS.sub("_", base).rstrip(". ")
        if (
            is_portable_name(sanitized)
            and _VOLUME_NAME_RE.search(sanitized) is not None
        ):
            return sanitized
    return f"part_{index:03}.{fmt or 'bin'}"


class WorkerError(Exception):
    def __init__(self, code: str) -> None:
        super().__init__(code)
        self.code = code if code in ALLOWED_ERRORS else "upstream"


def validate_public_address(raw: str) -> str:
    address = ip_address(raw)
    if not address.is_global or address.is_multicast or address.is_unspecified:
        raise WorkerError("invalid")
    return str(address) if address.version == 4 else f"[{address}]"


def resolve_pin(host: str) -> bytes:
    if host not in ALLOWED_HOSTS:
        raise WorkerError("invalid")
    try:
        infos = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
    except OSError:
        raise WorkerError("upstream") from None
    if not infos:
        raise WorkerError("upstream")
    ipv4: list[str] = []
    other: list[str] = []
    for _, _, _, _, sockaddr in infos:
        addr = sockaddr[0]
        if not isinstance(addr, str):
            raise WorkerError("invalid")
        formatted = validate_public_address(addr)
        if ":" in formatted:
            other.append(formatted)
        else:
            ipv4.append(formatted)
    pin = ipv4[0] if ipv4 else other[0]
    return f"{host}:443:{pin}".encode()


def origin(url: str) -> str:
    if re.search(r"[\x00-\x20\x7f\\]", url) or len(url) > 8192:
        raise WorkerError("invalid")
    parsed = urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.netloc != parsed.hostname:
        raise WorkerError("invalid")
    if parsed.hostname not in ALLOWED_HOSTS:
        raise WorkerError("invalid")
    return f"https://{parsed.hostname}/"


class LoginRedirects:
    """Authorize only GET continuations between the pre-pinned DLsite hosts."""

    location = re.compile(
        rb"(?:https://(?:login|play|www)\.dlsite\.com(?:[/?#][^\x00-\x20\x7f\\]*)?"
        rb"|/(?!/)[^\x00-\x20\x7f\\]*)",
        re.I,
    )

    def __init__(self) -> None:
        self.status = 0
        self.location_seen = False
        self.redirected = False
        self.failure: str | None = None

    def __call__(self, line: bytes) -> int:
        if line.startswith(b"HTTP/"):
            fields = line.split()
            self.redirected = self.redirected or self.location_seen
            self.status = int(fields[1]) if len(fields) > 1 and fields[1].isdigit() else 0
            self.location_seen = False
        elif line.startswith((b" ", b"\t")):
            self.failure = "invalid"
        else:
            name, _, value = line.partition(b":")
            value = value.strip()
            if name.lower() == b"cf-mitigated" and value.lower() == b"challenge":
                self.failure = "challenge"
            if name.lower() == b"location":
                if (
                    self.location_seen
                    or self.status not in (301, 302, 303)
                    or not self.location.fullmatch(value)
                ):
                    self.failure = "invalid"
                self.location_seen = True
        return CURL_WRITEFUNC_ERROR if self.failure else len(line)


def export_session(jar: CookieJar, host: str = PLAY_HOST) -> list[Message]:
    deduped: dict[tuple[str, str], tuple[bool, Message]] = {}
    for cookie in jar:
        domain = cookie.domain.lstrip(".").lower()
        exact = domain == host
        if not exact and not (domain == "dlsite.com" and cookie.domain_specified):
            continue
        if cookie.is_expired() or not cookie.value:
            continue
        key = (cookie.name, cookie.path)
        existing = deduped.get(key)
        if existing is not None and existing[0] and not exact:
            continue
        deduped[key] = (
            exact,
            {
                "name": cookie.name,
                "value": cookie.value,
                "domain": host,
                "path": cookie.path,
                "secure": True,
                "httpOnly": True,
                "expiresAt": cookie.expires,
            },
        )
    result = [entry for _, entry in deduped.values()]
    if (not result and host == PLAY_HOST) or len(result) > 100:
        raise WorkerError("session")
    return result


def restore_session(entries: list[Message], host: str = PLAY_HOST) -> CookieJar:
    jar = CookieJar()
    for entry in entries:
        if not isinstance(entry, dict):
            raise WorkerError("session")
        if entry.get("domain") != host:
            raise WorkerError("session")
        cookie_path = entry.get("path")
        name = entry.get("name")
        value = entry.get("value")
        if (
            not isinstance(cookie_path, str)
            or not cookie_path.startswith("/")
            or not isinstance(name, str)
            or not name
            or not isinstance(value, str)
            or not value
        ):
            raise WorkerError("session")
        expiry = entry.get("expiresAt")
        if isinstance(expiry, str):
            expiry = int(datetime.fromisoformat(expiry).timestamp())
        elif isinstance(expiry, float):
            expiry = int(expiry)
        elif expiry is not None and type(expiry) is not int:
            raise WorkerError("session")
        cookie = Cookie(
            0,
            name,
            value,
            None,
            False,
            host,
            False,
            False,
            cookie_path,
            True,
            True,
            expiry,
            expiry is None,
            None,
            None,
            {"HttpOnly": "True"},
        )
        if not cookie.is_expired():
            jar.set_cookie(cookie)
    if not jar or len(jar) != len(entries):
        raise WorkerError("session")
    return jar


def delivery_grant(response: Any, source: str, target: str) -> dict[str, str] | None:
    if origin(target) != f"https://{DELIVERY_HOST}/":
        return None
    match = re.search(
        r"/download/(?:split/)?=/product_id/([RBV]J[0-9]{6,8})(?:[./]|$)",
        urlsplit(source).path,
    )
    if not match:
        return None
    tokens = [c for c in response.cookies.jar if c.name == "jwt"]
    if not tokens:
        return None
    token = tokens[0]
    if (
        len(tokens) != 1
        or not token.secure
        or token.domain.lstrip(".") != "dlsite.com"
        or token.path != "/"
        or token.is_expired()
        or not token.value
        or len(token.value) > 8192
        or not re.fullmatch(r"[\w-]+\.[\w-]+\.[\w-]+", token.value, re.ASCII)
    ):
        raise WorkerError("invalid")
    try:
        claims = json.loads(base64.urlsafe_b64decode(token.value.split(".")[1] + "==="))
    except ValueError:
        raise WorkerError("invalid") from None
    now = time.time()
    if (
        not isinstance(claims, dict)
        or claims.get("aud") != match[1]
        or type(claims.get("exp")) not in (int, float)
        or not now < claims["exp"] <= now + 3900
        or not isinstance(claims.get("file"), str)
        or not claims["file"].startswith(match[1])
        or claims["file"] not in urlsplit(target).path.split("/")
    ):
        raise WorkerError("invalid")
    return {"jwt": token.value}


def _parse_retry_after(raw: str | None) -> int:
    if raw is None or not raw.strip():
        return 1
    stripped = raw.strip()
    if stripped.isdigit():
        return int(stripped)
    try:
        target = parsedate_to_datetime(stripped)
    except (TypeError, ValueError):
        return 0
    return int(max(1.0, target.timestamp() - time.time()))


async def play_client(*, login: bool = False, cookies: CookieJar | None = None) -> PlayAPI:
    hosts = [LOGIN_HOST, PLAY_HOST, HOST] if login else [PLAY_HOST]
    pins = [resolve_pin(host) for host in hosts]
    options: dict[CurlOpt, Any] = {
        CurlOpt.RESOLVE: pins,
        CurlOpt.PROXY: b"",
        CurlOpt.MAXFILESIZE_LARGE: MAX_META,
    }
    if login:
        options.update({
            CurlOpt.REDIR_PROTOCOLS_STR: b"https",
            CurlOpt.POSTREDIR: 0,
            CurlOpt.HEADERFUNCTION: LoginRedirects(),
        })
    return PlayAPI(
        locale="en_US",
        cookies=cookies,
        trust_env=False,
        verify=True,
        allow_redirects="safe" if login else False,
        max_redirects=5,
        timeout=25,
        curl_options=options,
    )


async def verify_access(client: PlayAPI) -> int:
    response = await client.get(f"https://{PLAY_HOST}/api/v3/content/count", params={"last": 0})
    if response.headers.get("cf-mitigated", "").lower() == "challenge":
        raise WorkerError("challenge")
    if response.status_code != 200:
        raise WorkerError("session")
    try:
        payload = response.json()
    except ValueError:
        raise WorkerError("session") from None
    count = payload.get("user") if isinstance(payload, dict) else None
    if type(count) is not int or count < 0:
        raise WorkerError("session")
    return count


async def sign_in(client: PlayAPI, login_id: str, password: str) -> None:
    redirects = client.session.curl_options[CurlOpt.HEADERFUNCTION]
    try:
        await client.login(login_id, password)
    except AuthenticationError:
        if redirects.failure or not redirects.redirected or redirects.status != 200:
            raise
        base = f"https://{PLAY_HOST}/"
        await client.get(base + "login/")
        await client.get(base + "api/authorize", headers={"Referer": base})


async def authenticate(login_id: str, password: str) -> list[Message]:
    if not login_id.strip() or not password.strip():
        raise WorkerError("credentials")
    async with await play_client(login=True) as client:
        redirects = client.session.curl_options[CurlOpt.HEADERFUNCTION]
        try:
            await sign_in(client, login_id, password)
        except ScrapingError:
            raise WorkerError("challenge" if redirects.failure == "challenge" else "upstream") from None
        except AuthenticationError:
            raise WorkerError("credentials") from None
        except RequestException as error:
            if redirects.failure:
                raise WorkerError(redirects.failure) from None
            resp = error.response
            if resp is not None and resp.headers.get("cf-mitigated", "").lower() == "challenge":
                raise WorkerError("challenge") from None
            raise WorkerError("upstream") from None
        play_cookies = export_session(client.session.cookies.jar, PLAY_HOST)
        www_cookies = export_session(client.session.cookies.jar, HOST)
    async with await play_client(cookies=restore_session(play_cookies, PLAY_HOST)) as restored:
        await verify_access(restored)
        return export_session(restored.session.cookies.jar, PLAY_HOST) + www_cookies


def _split_cookies(cookies: list[Message]) -> tuple[list[Message], list[Message]]:
    if not isinstance(cookies, list):
        raise WorkerError("session")
    play = [c for c in cookies if isinstance(c, dict) and c.get("domain") == PLAY_HOST]
    www = [c for c in cookies if isinstance(c, dict) and c.get("domain") == HOST]
    if not play:
        raise WorkerError("session")
    return play, www


async def _fetch_owned(play_cookies: list[Message]) -> tuple[list[Message], list[Message]]:
    async with await play_client(cookies=restore_session(play_cookies, PLAY_HOST)) as client:
        count = await verify_access(client)
        if count == 0:
            return [], export_session(client.session.cookies.jar, PLAY_HOST)
        items: list[Message] = []
        seen: set[str] = set()
        async for work, _ in client.purchases():
            if not _is_game_work(work):
                continue
            work_id = str(work.product_id or "").strip().upper()
            if not CODE.fullmatch(work_id) or work_id in seen:
                continue
            seen.add(work_id)
            title = str(work.work_name or "").strip() or work_id
            is_adult = work.age_category != 1
            entry: Message = {"id": work_id, "title": title, "isAdult": is_adult}
            cover_url = _extract_work_cover_url(work)
            if cover_url is not None:
                entry["coverUrl"] = cover_url
            items.append(entry)
        refreshed = export_session(client.session.cookies.jar, PLAY_HOST)
        return items, refreshed


async def check_product_rating(code: str) -> None:
    """Fail-closed storefront rating check requiring BOTH age_category==1 and 'general'."""
    primary_site = {"BJ": "books", "VJ": "pro"}.get(code[:2], "maniax")
    for site in (primary_site, "home"):
        url = f"https://{HOST}/{site}/api/=/product.json"
        pin = resolve_pin(HOST)
        async with DlsiteAPI() as client:
            client.session.trust_env = False
            client.session.allow_redirects = False
            client.session.verify = True
            client.session.timeout = 25
            client.session.curl_options = {
                CurlOpt.RESOLVE: [pin],
                CurlOpt.PROXY: b"",
                CurlOpt.MAXFILESIZE_LARGE: MAX_META,
            }
            body = bytearray()

            def receive(chunk: bytes) -> int:
                if len(body) + len(chunk) > MAX_META:
                    raise WorkerError("limit")
                body.extend(chunk)
                return len(chunk)

            try:
                response = await client.get(url, params={"workno": code}, content_callback=receive)
            except RequestException as error:
                failed = error.response
                if failed is not None and failed.status_code == 404:
                    continue
                if failed is not None and failed.headers.get("cf-mitigated", "").lower() == "challenge":
                    raise WorkerError("challenge") from None
                raise WorkerError("content_denied") from None
            if response.headers.get("cf-mitigated", "").lower() == "challenge":
                raise WorkerError("challenge")
            if response.status_code == 404:
                continue
            if response.status_code != 200:
                raise WorkerError("content_denied")
            try:
                rows = json.loads(body)
            except ValueError:
                raise WorkerError("content_denied") from None
            if rows == [] or rows == {}:
                continue
            if isinstance(rows, dict):
                rows = [rows]
            if not isinstance(rows, list) or len(rows) != 1 or not isinstance(rows[0], dict):
                raise WorkerError("content_denied")
            row = rows[0]
            row_id = str(row.get("workno") or row.get("product_id") or "").strip().upper()
            if row_id != code:
                raise WorkerError("content_denied")
            if row.get("age_category") != 1 or row.get("age_category_string") != "general":
                raise WorkerError("content_denied")
            return
    raise WorkerError("content_denied")


@asynccontextmanager
async def response_for(
    url: str,
    jar: CookieJar | None,
    limit: int,
    hop: int = 0,
    retry: bool = True,
    grant: dict[str, str] | None = None,
) -> AsyncIterator[Any]:
    if hop > 5:
        raise WorkerError("invalid")
    if limit <= 0:
        raise WorkerError("limit")
    base = origin(url)
    host = urlsplit(base).hostname or ""
    pin = resolve_pin(host)
    options = {
        CurlOpt.RESOLVE: [pin],
        CurlOpt.PROXY: b"",
        CurlOpt.LOW_SPEED_TIME: 45,
        CurlOpt.LOW_SPEED_LIMIT: 1,
        CurlOpt.MAXFILESIZE_LARGE: limit,
    }
    delay = 0
    cookies = jar if host == HOST else grant if host == DELIVERY_HOST else None
    async with AsyncSession(
        cookies=cookies,
        trust_env=False,
        verify=True,
        allow_redirects=False,
        curl_options=options,
        timeout=(20, 3600),
    ) as session:
        async with session.stream(
            "GET", url, accept_encoding="identity", stream_buffer_chunks=8
        ) as response:
            status = response.status_code
            if response.headers.get("cf-mitigated", "").lower() == "challenge":
                raise WorkerError("challenge")
            if status == 200:
                yield response
                return
            if status in (301, 302, 303, 307, 308):
                locations = response.headers.get_list("location")
                if len(locations) != 1 or not locations[0]:
                    raise WorkerError("invalid")
                source, url = url, urljoin(url, locations[0])
                grant = None
                target_origin = origin(url)
                if target_origin == f"https://{LOGIN_HOST}/":
                    raise WorkerError("session")
                if urlsplit(url).path.rstrip("/").lower().endswith("/restrictedaccessnotice"):
                    raise WorkerError("unavailable")
                if target_origin != base:
                    if host == HOST and jar is not None:
                        grant = delivery_grant(response, source, url)
                    jar = None
            elif status in (502, 503, 504) and retry:
                delay = _parse_retry_after(response.headers.get("retry-after"))
                if not 1 <= delay <= 15:
                    raise WorkerError("upstream")
            elif status == 429:
                raise WorkerError("rate_limited")
            elif status in (401, 403):
                raise WorkerError("session" if host == HOST else "unavailable")
            else:
                raise WorkerError("upstream")
    if delay:
        await asyncio.sleep(delay)
    async with response_for(
        url, jar, limit, hop + 1, retry and not delay, grant
    ) as result:
        yield result


async def read_html(response: Any) -> BeautifulSoup:
    body = bytearray()
    async for chunk in response.aiter_content():
        if len(body) + len(chunk) > MAX_PAGE:
            raise WorkerError("limit")
        body.extend(chunk)
    return await asyncio.to_thread(BeautifulSoup, bytes(body), "html.parser")


LOSSLESS_MARKER = re.compile(r"(?<![a-z0-9])(?:wav|flac|lossless)(?![a-z0-9])", re.I)


def archive_links(html: BeautifulSoup, url: str, code: str) -> list[str]:
    """Extract download URL(s) from a DLsite product download page."""
    number_groups: dict[tuple[str, str], dict[int, str]] = {}
    number_labels: dict[tuple[str, str], list[str]] = {}
    part_groups: dict[tuple[str, str], dict[int, str]] = {}
    direct_links: list[str] = []
    escaped = re.escape(code)
    id_path = re.compile(r"/product_id/" + escaped + r"(?:[./]|$)")
    number_re = re.compile(r"/number/(\d{1,3})(?:[./]|$)")
    part_re = re.compile(r"\.part(\d{1,3})\.(exe|rar|zip|7z)$", re.I)

    for anchor in html.select("a[href]"):
        link = urljoin(url, str(anchor["href"]))
        try:
            origin(link)
        except WorkerError:
            continue
        parsed = urlsplit(link)
        path_str = parsed.path
        if "/download/" not in path_str or not id_path.search(path_str):
            continue
        number = number_re.search(path_str)
        if number:
            template = re.sub(r"/number/\d{1,3}(?=[./]|$)", "/number/{n}", path_str)
            group_key = (parsed.hostname or "", template)
            index = int(number[1])
            parts = number_groups.setdefault(group_key, {})
            if index in parts and parts[index] != link:
                raise WorkerError("invalid")
            parts[index] = link
            number_labels.setdefault(group_key, []).append(anchor.get_text(" ", strip=True))
            continue
        part = part_re.search(path_str)
        if part:
            template = part_re.sub(r".part{n}", path_str)
            group_key = (parsed.hostname or "", template)
            index = int(part[1])
            parts = part_groups.setdefault(group_key, {})
            if index in parts and parts[index] != link:
                raise WorkerError("invalid")
            parts[index] = link
            continue
        if link not in direct_links:
            direct_links.append(link)

    for groups, labels in ((number_groups, number_labels), (part_groups, {})):
        complete = [
            key
            for key, parts in groups.items()
            if 1 <= len(parts) <= 100 and sorted(parts) == list(range(1, len(parts) + 1))
        ]
        if complete:
            if len(complete) > 1:
                if not labels:
                    raise WorkerError("unavailable")
                lossless = [
                    key
                    for key in complete
                    if LOSSLESS_MARKER.search(key[1] + " " + " ".join(labels.get(key, [])))
                ]
                if len(lossless) != 1:
                    raise WorkerError("unavailable")
                complete = lossless
            chosen = groups[complete[0]]
            return [chosen[i] for i in sorted(chosen)]

    if len(direct_links) >= 1:
        return [direct_links[0]]
    raise WorkerError("unavailable")


def detect_magic(header: bytes) -> str | None:
    for prefix, kind in MAGIC:
        if header.startswith(prefix):
            return kind
    return None


def _emit_progress(
    phase: str,
    downloaded: int,
    total: int | None = None,
    fraction: float | None = None,
    part: int | None = None,
    parts: int | None = None,
) -> None:
    payload: Message = {
        "phase": phase,
        "downloadedBytes": max(0, int(downloaded)),
    }
    if total is not None and total > 0:
        payload["totalBytes"] = int(total)
    if fraction is not None:
        payload["progress"] = max(0.0, min(1.0, float(fraction)))
    if parts is not None and parts > 1 and part is not None and 1 <= part <= parts:
        payload["part"] = int(part)
        payload["parts"] = int(parts)
    try:
        sys.stderr.write("VNV_PROGRESS " + json.dumps(payload, separators=(",", ":")) + "\n")
        sys.stderr.flush()
    except OSError:
        pass


async def stream_to_file(
    response: Any,
    target: Path,
    remaining: int,
    *,
    hasher: Any | None = None,
    require_magic: bool = True,
    part: int | None = None,
    parts: int | None = None,
    emit_progress: bool = False,
) -> tuple[str | None, int]:
    total = 0
    header = bytearray()
    fmt: str | None = None
    handle: Any = None
    expected_length: int | None = None
    length = response.headers.get("content-length")
    if length is not None:
        try:
            parsed_length = int(length.strip())
        except ValueError:
            raise WorkerError("invalid") from None
        if parsed_length < 0:
            raise WorkerError("invalid")
        expected_length = parsed_length
    known_total = expected_length if expected_length and expected_length > 0 else None
    last_emit = 0.0

    def report(*, force: bool = False) -> None:
        nonlocal last_emit
        if not emit_progress:
            return
        now = time.monotonic()
        if not force and now - last_emit < 0.25:
            return
        last_emit = now
        fraction = (total / known_total) if known_total is not None else None
        _emit_progress(
            "downloading",
            total,
            total=known_total,
            fraction=fraction,
            part=part,
            parts=parts,
        )

    try:
        report(force=True)
        async for chunk in response.aiter_content():
            total += len(chunk)
            if total > remaining:
                raise WorkerError("limit")
            if handle is None:
                header.extend(chunk)
                if require_magic and len(header) < 8:
                    continue
                if len(header) >= 8:
                    fmt = detect_magic(bytes(header))
                if require_magic and fmt is None:
                    raise WorkerError("invalid")
                if not require_magic and total == 0:
                    continue
                handle = await asyncio.to_thread(target.open, "xb")
                await asyncio.to_thread(handle.write, header)
                if hasher is not None:
                    hasher.update(header)
            else:
                await asyncio.to_thread(handle.write, chunk)
                if hasher is not None:
                    hasher.update(chunk)
            report()
        if handle is None or (require_magic and (fmt is None or total < 8)) or total <= 0:
            raise WorkerError("invalid")
        if not require_magic and fmt is None and len(header) > 0:
            fmt = detect_magic(bytes(header))
        if expected_length is not None and total != expected_length:
            raise WorkerError("invalid")
        report(force=True)
        return fmt, total
    except BaseException:
        if handle is not None:
            await asyncio.to_thread(handle.close)
            handle = None
        target.unlink(missing_ok=True)
        raise
    finally:
        if handle is not None:
            await asyncio.to_thread(handle.close)


def _hash_file(target: Path, *, emit_progress: bool = False) -> tuple[str, int]:
    digest = hashlib.sha256()
    size = 0
    total_size = target.stat().st_size if emit_progress else 0
    known_total = total_size if total_size > 0 else None
    last_emit = 0.0

    def report(*, force: bool = False) -> None:
        nonlocal last_emit
        if not emit_progress:
            return
        now = time.monotonic()
        if not force and now - last_emit < 0.25:
            return
        last_emit = now
        fraction = (size / known_total) if known_total is not None else None
        _emit_progress("verifying", size, total=known_total, fraction=fraction)

    report(force=True)
    with target.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
            size += len(chunk)
            report()
    report(force=True)
    return digest.hexdigest(), size


def _expected_stored_zip_size(parts: list[Path]) -> int:
    total = 22
    offset = 0
    any_zip64 = len(parts) >= 0xFFFF
    for part in parts:
        size = part.stat().st_size
        name_len = len(part.name.encode("utf-8"))
        # Mirror stdlib zipfile.ZipFile._open_to_write (1.05x local header threshold)
        # and ZipInfo.FileHeader / _write_end_record (exact central/EOCD threshold).
        local_zip64 = size * 1.05 > zipfile.ZIP64_LIMIT
        central_entry_zip64 = size > zipfile.ZIP64_LIMIT
        offset_zip64 = offset > zipfile.ZIP64_LIMIT
        local_size = 30 + name_len + (20 if local_zip64 else 0)
        central_extra = 0
        if central_entry_zip64 or offset_zip64:
            any_zip64 = True
            central_extra = (
                4
                + (16 if central_entry_zip64 else 0)
                + (8 if offset_zip64 else 0)
            )
        offset += local_size + size
        total += local_size + size + 46 + name_len + central_extra
    if any_zip64 or offset > zipfile.ZIP64_LIMIT:
        total += 56 + 20
    return total


def _pack_stored_zip(
    parts: list[Path],
    destination: Path,
    max_bytes: int,
    *,
    emit_progress: bool = False,
) -> None:
    if _expected_stored_zip_size(parts) > max_bytes:
        raise WorkerError("limit")
    total_src = sum(part.stat().st_size for part in parts)
    known_total = total_src if total_src > 0 else None
    packed = 0
    last_emit = 0.0

    def report(*, force: bool = False) -> None:
        nonlocal last_emit
        if not emit_progress:
            return
        now = time.monotonic()
        if not force and now - last_emit < 0.25:
            return
        last_emit = now
        fraction = (packed / known_total) if known_total is not None else None
        _emit_progress("packing", packed, total=known_total, fraction=fraction)

    report(force=True)
    with zipfile.ZipFile(destination, mode="w", compression=zipfile.ZIP_STORED) as archive:
        for part in parts:
            zinfo = zipfile.ZipInfo.from_file(part, part.name)
            zinfo.compress_type = zipfile.ZIP_STORED
            # zipfile._open_to_write applies the 1.05x local ZIP64 threshold
            # matched by _expected_stored_zip_size above.
            with part.open("rb") as src, archive.open(zinfo, "w") as dst:
                while True:
                    chunk = src.read(1024 * 1024)
                    if not chunk:
                        break
                    dst.write(chunk)
                    packed += len(chunk)
                    report()
    report(force=True)
    if destination.stat().st_size > max_bytes:
        destination.unlink(missing_ok=True)
        raise WorkerError("limit")


async def download_product(req: Message) -> Message:
    code = str(req.get("productId") or "").strip().upper()
    if not CODE.fullmatch(code):
        raise WorkerError("invalid")
    standard_only = bool(req.get("standardOnly", True))
    max_bytes = req.get("maxBytes", 32 << 30)
    if type(max_bytes) is not int or max_bytes <= 0:
        raise WorkerError("invalid")
    raw_dir = req.get("outputDir")
    if not isinstance(raw_dir, str) or not Path(raw_dir).is_absolute():
        raise WorkerError("invalid")
    output_dir = Path(raw_dir)
    if not output_dir.is_dir():
        raise WorkerError("invalid")

    play_cookies, www_cookies = _split_cookies(req.get("cookies", []))
    owned, _ = await _fetch_owned(play_cookies)
    match = next((item for item in owned if item["id"] == code), None)
    if match is None:
        raise WorkerError("unavailable")
    if standard_only:
        if match["isAdult"] is not False:
            raise WorkerError("content_denied")
        await check_product_rating(code)

    if not www_cookies:
        raise WorkerError("session")
    jar = restore_session(www_cookies, HOST)
    pending = output_dir / "pending.part"
    parts_dir = output_dir / "parts"
    final_path: Path | None = None
    try:
        url = f"https://{HOST}/home/download/=/product_id/{code}.html"
        async with response_for(url, jar, max_bytes) as response:
            ctype = response.headers.get("content-type", "").lower()
            if "text/html" not in ctype:
                hasher = hashlib.sha256()
                _, total = await stream_to_file(
                    response,
                    pending,
                    max_bytes,
                    hasher=hasher,
                    emit_progress=True,
                )
                digest = hasher.hexdigest()
                final_path = output_dir / digest
                pending.rename(final_path)
                return {"ok": True, "sha256": digest, "bytes": total}
            links = archive_links(await read_html(response), str(response.url), code)

        if len(links) == 1:
            async with response_for(links[0], jar, max_bytes) as response:
                hasher = hashlib.sha256()
                _, total = await stream_to_file(
                    response,
                    pending,
                    max_bytes,
                    hasher=hasher,
                    emit_progress=True,
                )
                digest = hasher.hexdigest()
                final_path = output_dir / digest
                pending.rename(final_path)
                return {"ok": True, "sha256": digest, "bytes": total}

        parts_dir.mkdir(exist_ok=False)
        remaining = max_bytes
        saved_parts: list[Path] = []
        seen_names: set[str] = set()
        total_parts = len(links)
        for index, link in enumerate(links, start=1):
            temp_part = parts_dir / f"part_{index:03}.tmp"
            async with response_for(link, jar, remaining) as response:
                fmt, size = await stream_to_file(
                    response,
                    temp_part,
                    remaining,
                    require_magic=(index == 1),
                    part=index,
                    parts=total_parts,
                    emit_progress=True,
                )
                remaining -= size
                volume_name = safe_volume_name(response, link, index, fmt)
                if volume_name.lower() in seen_names:
                    raise WorkerError("invalid")
                seen_names.add(volume_name.lower())
                named_part = parts_dir / volume_name
                temp_part.rename(named_part)
                saved_parts.append(named_part)
        await asyncio.to_thread(
            _pack_stored_zip,
            saved_parts,
            pending,
            max_bytes,
            emit_progress=True,
        )
        shutil.rmtree(parts_dir, ignore_errors=True)
        digest, total = await asyncio.to_thread(_hash_file, pending, emit_progress=True)
        final_path = output_dir / digest
        pending.rename(final_path)
        return {"ok": True, "sha256": digest, "bytes": total}
    except BaseException:
        if final_path is not None:
            final_path.unlink(missing_ok=True)
        pending.unlink(missing_ok=True)
        if parts_dir.exists():
            shutil.rmtree(parts_dir, ignore_errors=True)
        raise


async def handle_request(req: Message) -> Message:
    if not isinstance(req, dict):
        raise WorkerError("invalid")
    op = req.get("op")
    try:
        if op == "login":
            login_id = req.get("loginId")
            password = req.get("password")
            if not isinstance(login_id, str) or not isinstance(password, str):
                raise WorkerError("credentials")
            cookies = await authenticate(login_id, password)
            return {"ok": True, "cookies": cookies}
        if op == "purchases":
            play_cookies, www_cookies = _split_cookies(req.get("cookies", []))
            standard_only = bool(req.get("standardOnly", True))
            items, refreshed_play = await _fetch_owned(play_cookies)
            if standard_only:
                items = [item for item in items if item["isAdult"] is False]
            return {"ok": True, "items": items, "cookies": refreshed_play + www_cookies}
        if op == "download":
            return await download_product(req)
        raise WorkerError("invalid")
    except WorkerError:
        raise
    except AuthenticationError:
        raise WorkerError("credentials") from None
    except RequestException as error:
        resp = error.response
        if resp is not None and resp.headers.get("cf-mitigated", "").lower() == "challenge":
            raise WorkerError("challenge") from None
        if resp is not None and resp.status_code == 429:
            raise WorkerError("rate_limited") from None
        if resp is not None and resp.status_code in (401, 403):
            raise WorkerError("session") from None
        raise WorkerError("upstream") from None


def main() -> int:
    try:
        raw = sys.stdin.buffer.read(MAX_STDIN + 1)
        if len(raw) > MAX_STDIN:
            raise WorkerError("limit")
        req = json.loads(raw.decode("utf-8"))
        result = asyncio.run(handle_request(req))
        sys.stdout.write(json.dumps(result, ensure_ascii=True))
        sys.stdout.flush()
        return 0
    except WorkerError as error:
        sys.stdout.write(json.dumps({"ok": False, "error": error.code}))
        sys.stdout.flush()
        return 1
    except Exception:
        sys.stdout.write(json.dumps({"ok": False, "error": "upstream"}))
        sys.stdout.flush()
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
