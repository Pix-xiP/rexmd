#!/usr/bin/env python3
"""Run after swift build. Uses a simulated Kitty terminal, not the user's panes."""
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
import argparse

ROOT = pathlib.Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--configuration", choices=["debug", "release"], default="debug")
args = parser.parse_args()
build_dir = subprocess.check_output(
    ["swift", "build", "-c", args.configuration, "--show-bin-path"],
    cwd=ROOT, text=True
).strip()
BIN = str(pathlib.Path(build_dir) / "rexmd")
if not pathlib.Path(BIN).is_file():
    raise SystemExit(f"Build first: swift build -c {args.configuration}")


def viewer(companion=False, piped=False):
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 80, 640, 384))
    env = dict(os.environ)
    env.pop("REX_SESSION", None)
    env.pop("REX_BLOCK", None)
    fixture = tempfile.TemporaryDirectory(prefix="rexmd-rex-stub-")
    source = pathlib.Path(fixture.name) / "input.md"
    original = (ROOT / "README.md").read_text()
    source.write_text(original)
    record = pathlib.Path(fixture.name) / "calls.json"
    if companion:
        rex = pathlib.Path(fixture.name) / "rex"
        rex.write_text("""#!/usr/bin/env python3
import json, os, sys
if sys.argv[1:3] == ['block', 'call']:
    print(json.dumps(dict(columns=78, rows=24, cell_width_px=8, cell_height_px=16)))
else:
    with open(os.environ['REXMD_TEST_RECORD'], 'w') as f:
        json.dump(sys.argv[1:], f)
""")
        rex.chmod(0o755)
        # Rex exports REX_BLOCK and REX_SERVER, but not REX_SESSION.
        env.update(REX_BLOCK="test-block",
                   PATH=fixture.name + os.pathsep + env["PATH"],
                   REXMD_TEST_RECORD=str(record))
    # Give the simulated terminal its own session and controlling tty.
    def terminal():
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    process = subprocess.Popen([BIN, "--view"] + (["--companion", "--verbose"] if companion else []) +
                               ["-" if piped else str(source)],
                               stdin=subprocess.PIPE if piped else slave, stdout=slave, stderr=slave,
                               env=env, preexec_fn=terminal)
    if piped:
        process.stdin.write(original.encode())
        process.stdin.close()
    received = b""
    stage = 0
    answered = 0
    deadline = time.monotonic() + 60
    try:
        while process.poll() is None and time.monotonic() < deadline:
            if not select.select([master], [], [], 0.1)[0]:
                continue
            data = os.read(master, 65536)
            received += data
            if received.count(b"\x1b_Gi=1,a=q,t=d,f=24,s=1,v=1;AAAA\x1b\\") > answered:
                os.write(master, b"\x1b]10;rgb:dddd/dddd/dddd\x1b\\"
                                 b"\x1b]11;rgb:1111/1111/1111\x1b\\"
                                 b"\x1b_Gi=1;OK\x1b\\")
                if stage == 0:
                    stage = 1
                answered += 1
            if b"Rendered 1/" in received and stage == 1:
                os.write(master, b"t")
                stage = 2
            if b"Text 1/" in received and stage == 2:
                os.write(master, b"n")
                stage = 3
            if b"Text 2/" in received and stage == 3:
                source.write_text("Refresh confirmed\n\n" + original)
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 96, 768, 480))
                os.write(master, b"r")
                stage = 4
            if received.count(b"Rendered 1/") >= 2 and stage == 4:
                if not companion:
                    assert b"c=96" in received, "refresh did not use the new pane width"
                os.write(master, b"t")
                stage = 5
            if received.count(b"Text 1/") >= 2 and stage == 5:
                if not piped:
                    assert b"Refresh confirmed" in received, "file edits not refreshed"
                os.write(master, b"q")
                stage = 6
        assert process.wait(timeout=3) == 0, received[-2000:]
        assert stage == 6, received[-2000:]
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
            assert args[args.index("-b") + 1] == "test-block" and "-s" not in args
            assert b"terminal 78x24" in received, "Rex geometry was not detected without REX_SESSION"
            snapshot = pathlib.Path(args[-1])
            assert "rexmd" in snapshot.read_text()
            assert "Refresh confirmed" not in snapshot.read_text(), "refresh opened another companion"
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
    limited = pathlib.Path(temp) / "limited"
    result = subprocess.run([BIN, "--max-pages", "1", "--out", str(limited),
                             str(ROOT / "README.md")], capture_output=True)
    assert result.returncode == 0 and b"truncated" in result.stderr
    assert len(list(limited.glob("page-*.png"))) == 1
    blocked = pathlib.Path(temp) / "blocked"
    (blocked / "page-001.png").mkdir(parents=True)
    result = subprocess.run([BIN, "--out", str(blocked), str(ROOT / "README.md")],
                            capture_output=True)
    assert result.returncode == 1 and b"cannot write" in result.stderr
    invalid = subprocess.run([BIN, "--view", "--text"], capture_output=True)
    assert invalid.returncode == 2
viewer()
viewer(companion=True)
viewer(piped=True)
print("smoke tests passed")
