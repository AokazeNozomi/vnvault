"""Start the isolated Linux display side of check_save_handoff.dart on WSL2."""

import contextlib
import http.client
import json
import os
from pathlib import Path
import secrets
import shlex
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

QUIET = dict(stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


@contextlib.contextmanager
def background(args, **kwargs):
    proc = subprocess.Popen(
        args, stdin=subprocess.DEVNULL, start_new_session=True, **QUIET, **kwargs
    )
    try:
        yield proc
    finally:
        try:
            os.killpg(proc.pid, signal.SIGTERM)
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)
            proc.wait(timeout=5)
        except ProcessLookupError:
            pass


def wait_for(process, ready, stage):
    deadline = time.monotonic() + 45
    while process.poll() is None and time.monotonic() < deadline:
        try:
            if ready():
                return
        except OSError:
            pass
        time.sleep(0.2)
    raise RuntimeError(stage)


def authenticated(port, master):
    def sessions(token=None):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=2)
        try:
            headers = {"Authorization": "Bearer " + token} if token else {}
            conn.request("GET", "/api/sessions", headers=headers)
            response = conn.getresponse()
            return response.status, response.read()
        finally:
            conn.close()

    if sessions()[0] not in (401, 403):
        raise RuntimeError("UnprotectedDisplay")
    status, body = sessions(master)
    return status == 200 and json.loads(body)["sessions"] == []


def display(root, binary, rpc, port):
    os.chdir(root)
    for name in ("xlocal", "home", "runtime"):
        (root / name).mkdir(mode=0o700)
    (root / "xlocal").chmod(0o1777)
    subprocess.run(
        ["mount", "--bind", str(root / "xlocal"), "/tmp/.X11-unix"],
        check=True, **QUIET,
    )
    number = ":" + str(35000 + secrets.randbelow(9000))
    auth = str(root / "authority")
    env = dict(PATH="/usr/local/bin:/usr/bin:/bin", LANG="C.UTF-8", DISPLAY=number,
               HOME=str(root / "home"), XAUTHORITY=auth,
               XDG_RUNTIME_DIR=str(root / "runtime"))
    # No cookie, master secret or session credential in process arguments.
    subprocess.run(
        ["xauth", "-f", auth, "source", "-"],
        input=f"add {number} . {secrets.token_hex(16)}\n", text=True,
        env=env, check=True, **QUIET,
    )
    with background(
        ["Xvfb", number, "-screen", "0", "1280x800x24", "-auth", auth,
         "-nolisten", "tcp", "-noreset"], env=env,
    ) as x:
        wait_for(x, lambda: subprocess.run(["xdpyinfo"], env=env, **QUIET).returncode == 0,
                 "DisplayStartup")
        master = secrets.token_urlsafe(32)
        secure = dict(env, SELKIES_MASTER_TOKEN=master)
        with background(
            [binary, "--addr=127.0.0.1", f"--port={port}", "--mode=websockets",
             "--encoder=h264enc", "--audio-enabled=false", "--microphone-enabled=false",
             "--enable-clipboard=false", "--file-transfers=none", "--command-enabled=false",
             "--enable-basic-auth=false"], env=secure,
        ) as selkies:
            wait_for(selkies, lambda: authenticated(port, master), "SecureSelkies")
            # Preserve the caller's two private pipes for the participant.
            return subprocess.run(
                [str(root / "participant"), "--secure-agent", str(root), str(rpc), str(port)],
                env=secure, stderr=subprocess.DEVNULL,
            ).returncode


def launch(stage, binary, windows_rpc, port):
    with tempfile.TemporaryDirectory(prefix="vnvault-display-", dir="/tmp") as directory:
        root = Path(directory)
        for source in ("participant", "agent/usr/local/bin/vnvault-agent"):
            destination = root / Path(source).name
            shutil.copyfile(stage / source, destination)
            destination.chmod(0o700)
        subprocess.run(
            ["gcc", "-O2", "-Wall", "-Wextra", "-o", str(root / "marker"),
             str(stage / "x11_marker.c"), "-lX11"], check=True, **QUIET,
        )
        # WSL NAT cannot reach Windows loopback directly. Relay each socket
        # via stdio to a Windows process restricted to the one fixture port.
        relay = root / "relay"
        relay.write_text(
            "#!/bin/sh\nexec " + shlex.quote(str(stage / "rpc.exe")) +
            " " + str(windows_rpc) + "\n", encoding="utf-8",
        )
        relay.chmod(0o700)
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            rpc = probe.getsockname()[1]
        with background(
            ["socat", f"TCP4-LISTEN:{rpc},bind=127.0.0.1,reuseaddr,fork",
             "EXEC:" + str(relay)]
        ) as bridge:
            time.sleep(0.2)
            if bridge.poll() is not None:
                raise RuntimeError("RelayStartup")
            return subprocess.run(
                ["unshare", "-Ur", "-m", "--kill-child", "python3", __file__,
                 "--display", str(root), binary, str(rpc), str(port)],
                stderr=subprocess.DEVNULL,
            ).returncode


if __name__ == "__main__":
    os.umask(0o077)
    mode, folder, selkies, rpc_port, display_port = sys.argv[1:]
    try:
        entry = display if mode == "--display" else launch
        sys.exit(entry(Path(folder), selkies, int(rpc_port), int(display_port)))
    except Exception as exc:
        # Surface a stage name without paths, process arguments or bodies.
        print("failed", str(exc) if type(exc) is RuntimeError else type(exc).__name__,
              flush=True)
        sys.exit(1)
