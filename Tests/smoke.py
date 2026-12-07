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
import json

ROOT = pathlib.Path(__file__).resolve().parent.parent
BIN = str(ROOT / "bin/rexmd")


def viewer(companion=False):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 640, 384))
    env = dict(os.environ)
    env.pop("REX_SESSION", None)
    env.pop("REX_BLOCK", None)
    fixture = tempfile.TemporaryDirectory(prefix="rexmd-rex-stub-")
    record = pathlib.Path(fixture.name) / "calls.json"
    if companion:
        rex = pathlib.Path(fixture.name) / "rex"
        rex.write_text("""#!/usr/bin/env python3
import json, os, sys
if sys.argv[1:3] == ['block', 'call']:
    print(json.dumps(dict(columns=80, rows=24, cell_width_px=8, cell_height_px=16)))
else:
    with open(os.environ['REXMD_TEST_RECORD'], 'w') as f:
        json.dump(sys.argv[1:], f)
""")
        rex.chmod(0o755)
        env.update(REX_SESSION="test-session", REX_BLOCK="test-block",
                   PATH=fixture.name + os.pathsep + env["PATH"],
                   REXMD_TEST_RECORD=str(record))
    # A controlling terminal is required for the viewer's /dev/tty.
    def terminal():
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    process = subprocess.Popen([BIN, "--view"] + (["--companion"] if companion else []) +
                               [str(ROOT / "README.md")],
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
        if companion:
            args = json.loads(record.read_text())
            assert "--split=right" in args and "--focus=false" in args
            snapshot = pathlib.Path(args[-1])
            assert "rexmd" in snapshot.read_text()
            snapshot.unlink()  # Stub didn't actually start less.
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        os.close(slave)
        fixture.cleanup()


with tempfile.TemporaryDirectory(prefix="rexmd-tests-") as temp:
    source = pathlib.Path(temp) / "selection.md"
    source.write_text('# First\n\nalpha\n\n## Child\n\nbeta\n\n```swift\nlet x = 1\n```\n\n# Last\n\nomega\n')
    section = subprocess.check_output([BIN, "--text", "--section", "First", str(source)], text=True)
    assert "alpha" in section and "beta" in section and "omega" not in section
    code = subprocess.check_output([BIN, "--text", "--code", "1", str(source)], text=True)
    assert code.strip() == "let x = 1"
    missing = subprocess.run([BIN, "--text", "--section", "Missing", str(source)], capture_output=True)
    assert missing.returncode == 1
    source.write_text("# Same\n\none\n\n# Same\n\ntwo\n")
    ambiguous = subprocess.run([BIN, "--text", "--section", "Same", str(source)], capture_output=True)
    assert ambiguous.returncode == 1
    output = subprocess.check_output([BIN, "--text", str(ROOT / "README.md")], text=True)
    assert "rexmd" in output and "Files" in output
    subprocess.run([BIN, "--out", temp, str(ROOT / "README.md")], check=True)
    assert list(pathlib.Path(temp).glob("page-*.png"))
    invalid = subprocess.run([BIN, "--view", "--text"], capture_output=True)
    assert invalid.returncode == 2
viewer()
viewer(companion=True)
print("smoke tests passed")
