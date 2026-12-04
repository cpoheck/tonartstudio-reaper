"""Führt alle Tests aus. Aufruf aus dem Repo: python3 tests/run_all.py"""
import glob, os, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
bad = []
for t in sorted(glob.glob(os.path.join(here, "test_*.py"))):
    t0 = time.time()
    r = subprocess.run([sys.executable, t], capture_output=True, text=True)
    out = r.stdout + r.stderr
    ok = r.returncode == 0 and "FAIL" not in out and "Traceback" not in out and "FEHLER" not in out
    last = (out.strip().splitlines() or [""])[-1][:80]
    print("%-4s %-28s %5.1fs  %s" % ("ok" if ok else "FAIL", os.path.basename(t), time.time() - t0, last))
    if not ok:
        bad.append((t, out))
for t, out in bad:
    print("\n==== " + os.path.basename(t) + "\n" + out[-3000:])
print("\nAlle Tests OK" if not bad else "\n%d Test(s) fehlgeschlagen" % len(bad))
sys.exit(1 if bad else 0)
