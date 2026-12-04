"""Gemeinsame Pfade für alle Tests: Quellen im Repo, Arbeitsordner im Temp-Verzeichnis."""
import os, shutil, subprocess, sys, tempfile

sys.dont_write_bytecode = True  # kein __pycache__ im Skriptordner

TESTS = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TESTS)
SRC = os.path.join(ROOT, "Mastering", "tonartstudio_DDP")
WORK = os.path.join(tempfile.gettempdir(), "tonartstudio_ddp_tests")
FAKE_CLAUDE = os.path.join(TESTS, "fixtures", "fake_claude")
os.makedirs(WORK, exist_ok=True)


def sox():
    for p in (shutil.which("sox"), "/opt/homebrew/bin/sox", "/usr/local/bin/sox"):
        if p and os.path.exists(p):
            return p
    raise SystemExit("SoX fehlt (brew install sox lame)")


def make_audio():
    """Test-Master: 96 kHz / 24 Bit, 30 s Sinus mit hart geclipptem Rauschstoß bei 13 s (erzeugt Overs nach SRC)."""
    s = sox()
    src, short = os.path.join(WORK, "hires_src.wav"), os.path.join(WORK, "hires28.wav")
    if os.path.exists(src) and os.path.exists(short):
        return
    run = lambda *a: subprocess.run([s, *a], check=True, stderr=subprocess.DEVNULL)
    run("-n", "-r", "96000", "-b", "24", "-c", "2", os.path.join(WORK, "clean.wav"), "synth", "30", "sine", "997", "gain", "-3")
    run("-n", "-r", "96000", "-b", "24", "-c", "2", os.path.join(WORK, "burst.wav"), "synth", "1", "whitenoise", "gain", "30")
    run(os.path.join(WORK, "clean.wav"), os.path.join(WORK, "p1.wav"), "trim", "0", "13")
    run(os.path.join(WORK, "clean.wav"), os.path.join(WORK, "p2.wav"), "trim", "14")
    run(os.path.join(WORK, "p1.wav"), os.path.join(WORK, "burst.wav"), os.path.join(WORK, "p2.wav"), src, "gain", "-n", "0")
    run(src, short, "trim", "0", "28")


def lua_globals(L):
    g = L.globals()
    g.SRC, g.TESTS, g.WORK, g.FAKE_CLAUDE = SRC, TESTS, WORK, FAKE_CLAUDE
