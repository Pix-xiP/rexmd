#!/usr/bin/env python3
"""Run after ./build.sh. Uses a simulated Kitty terminal, not the user's panes."""
import fcntl
import os
import pathlib
import pty
import select
import struct
import subprocess
import tempfile
import termios
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
BIN = str(ROOT / "bin/rexmd")


def viewer():
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 640, 384))
    env = dict(os.environ)
    env.pop("REX_SESSION", None)
    env.pop("REX_BLOCK", None)
    # A controlling terminal is required for the viewer's /dev/tty.
    def terminal():
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    process = subprocess.Popen([BIN, "--view", str(ROOT / "README.md")],
                               stdin=slave, stdout=slave, stderr=slave,
                               env=env, preexec_fn=terminal)
    received = b""
    stage = 0
    deadline = time.monotonic() + 40
    try:
        while process.poll() is None and time.monotonic() < deadline:
            if not select.select([master], [], [], 0.1)[0]:
                continue
            data = os.read(master, 65536)
            received += data
            if b"\x1b_Gi=1,a=q" in received and stage == 0:
                os.write(master, b"\x1b]10;rgb:dddd/dddd/dddd\x1b\\"
                                 b"\x1b]11;rgb:1111/1111/1111\x1b\\"
                                 b"\x1b_Gi=1;OK\x1b\\")
                stage = 1
            if b"Rendered 1/" in received and stage == 1:
                os.write(master, b"t")
                stage = 2
            if b"Text 1/" in received and stage == 2:
                os.write(master, b"n")
                stage = 3
            if b"Text 2/" in received and stage == 3:
                os.write(master, b"q")
                stage = 4
        assert process.wait(timeout=3) == 0, received[-2000:]
        assert stage == 4, received[-2000:]
        while select.select([master], [], [], 0)[0]:
            try:
                data = os.read(master, 65536)
            except OSError:
                break
            if not data:
                break
            received += data
        assert b"\x1b[?1049l" in received, "alternate screen not restored"
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)


with tempfile.TemporaryDirectory(prefix="rexmd-tests-") as temp:
    output = subprocess.check_output([BIN, "--text", str(ROOT / "README.md")], text=True)
    assert "rexmd" in output and "Files" in output
    subprocess.run([BIN, "--out", temp, str(ROOT / "README.md")], check=True)
    assert list(pathlib.Path(temp).glob("page-*.png"))
    invalid = subprocess.run([BIN, "--view", "--text"], capture_output=True)
    assert invalid.returncode == 2
viewer()
print("smoke tests passed")
