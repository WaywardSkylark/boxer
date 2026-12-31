# SPDX-License-Identifier: GPL-2.0-or-later
"""Run in a disposable directory with game1, game2 and v.update from Pakdin."""
from pathlib import Path
import subprocess as sp
import tempfile
import time
import shutil
import os

ext = ".exe" if os.name == "nt" else ""
original, target = (Path(f"game{i}{ext}") for i in [1, 2])
raw = Path(f"v{ext}.update").read_bytes()

def check(case):
    with tempfile.TemporaryDirectory() as d:
        root = Path(d) / "Two words café"
        root.mkdir()
        exe = root / original.name
        shutil.copy2(original, exe)
        patch = root / "one.update"
        patch.write_bytes(raw)
        marker = root / case
        marker.touch()
        def go():
            return sp.Popen([str(exe), "with spaces", "123"],cwd=root)
        def until(p):
            deadline=time.monotonic()+12
            while not p.exists() and time.monotonic()<deadline:
                time.sleep(.02)
            assert p.exists(), (case,list(root.iterdir()))
            time.sleep(.12)
        if case in ["wrong","unsigned"]:
            patch.write_bytes(Path(case).read_bytes())
        if case=="two":
            (root/"two.update").write_bytes(raw)
        if case=="damaged":
            patch.write_bytes(raw[:-123])
        if case=="cut":
            patch.write_bytes(raw[:16])
        if case=="platform":
            patch.write_bytes(raw[:8]+bytes([raw[8]^1])+raw[9:])
        if case in ("unrelated","mixed","cleanup"):
            other=root/"foreign.update"
            other.write_bytes(raw[:64]+bytes([raw[64]^1])+raw[65:])
            junk=root/"other.update"
            junk.write_bytes(b"another application")
            if case!="mixed":
                patch.unlink()
        if case=="cleanup":
            tmp=exe.with_suffix(".installing"+ext)
            for tag in ("Ready","Failed"):
                Path(str(tmp)+"."+tag.lower()).write_bytes(tag.encode()+bytes(32))
            state=Path(str(tmp)+".state")
            state.write_bytes(b"unrelated")
        if case=="same":
            shutil.copy2(target,exe)
        if case=="link":
            patch.unlink()
            patch.symlink_to(marker)
        if case=="readonly":
            root.chmod(0o555)
        p=go()
        if case=="delay":
            time.sleep(.10)
            assert go().wait(10)==0
            until(root/"parent")
            assert "Another copy" in (root/"parent").read_text()
        rc=p.wait(12)
        if case=="readonly":
            root.chmod(0o755)
        if case=="stop-write":
            assert rc==91 and exe.read_bytes()==original.read_bytes()
            marker.unlink()
            assert go().wait(10)==0
        else:
            assert rc==0,(case,rc)
        if case in ["success","delay","stop-write","mixed"]:
            until(root/"child")
            assert exe.read_bytes()==target.read_bytes() and not patch.exists()
            assert "with spaces" in (root/"child").read_text()
        else:
            assert exe.read_bytes()==(target if case=="same" else original).read_bytes()
            assert patch.exists() == (case not in ("cleanup","unrelated"))
            if case=="cleanup":
                assert not list(root.glob("*.ready")) and not list(root.glob("*.failed"))
                assert state.read_bytes()==b"unrelated"
            if case!="readonly":
                text=(root/"parent").read_text()
                if case in ["wrong","unsigned","damaged","cut"]:
                    assert text.startswith("This update is damaged or not from the makers of this game. Please download it again.|") and not list(root.glob("*.installing*"))
                if case=="platform":
                    assert "platform" in text
                if case=="two":
                    assert "more than one" in text
                assert text.startswith("|")== (case in ("same","link","cleanup","unrelated")),text
            if case in ["stop-start","stall"]:
                marker.unlink()
                assert go().wait(10)==0
                assert (root/"parent").read_text().startswith("|") and not (root/"child").exists()
        if case in ("unrelated","mixed","cleanup"):
            assert other.exists() and junk.exists()
        if case in ("wrong","unsigned","success","mixed","same","unrelated","platform"):
            assert (root/"checking").exists()==(case in ("wrong","unsigned","success","mixed"))
        print(case,"OK",flush=True)
for c in ["success","same","two","damaged","cut","platform","unrelated","mixed","cleanup","full","stop-write","stop-start","stall","delay"]:
    check(c)
if not ext:
    for case in ("wrong","unsigned"):
        check(case)
    with tempfile.TemporaryDirectory() as d:
        root=Path(d)
        shutil.copy2("unkeyed",root/"plain")
        (root/"install.update").write_bytes(raw)
        sp.run([root/"plain"],cwd=root,check=True,timeout=8)
        assert (root/"parent").read_text().startswith("|") and (root/"install.update").exists()
        print("no compiled key OK")
    check("readonly")
    check("link")
