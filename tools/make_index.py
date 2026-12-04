#!/usr/bin/env python3
"""Erzeugt index.template.xml fuer ReaPack. Platzhalter __OWNER__/__REPO__ fuellt publish.sh.
Aufruf: python3 tools/make_index.py <version> "<changelog>" """
import os, sys, datetime, urllib.parse
from xml.sax.saxutils import escape
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
pkg = os.path.join(root, "Mastering", "tonartstudio_DDP")
version = sys.argv[1] if len(sys.argv) > 1 else "1.0.0"
changelog = sys.argv[2] if len(sys.argv) > 2 else "Erste Version"
MAIN = "tonartstudio_DDP_Editor.lua"
HELPERS = {"tonartstudio_DDP_lib.lua", "tonartstudio_DDP_ddpwrite.lua", "tonartstudio_DDP_overs.py", "tonartstudio_DDP_export.lua", "tonartstudio_DDP_import.lua", "tonartstudio_DDP_pq.lua", "tonartstudio_DDP_mix.lua", "tonartstudio_DDP_check.lua", "tonartstudio_DDP_audiocheck.py",
           "tonartstudio_DDP_RippleMode_Background.lua"}
base = "https://github.com/__OWNER__/__REPO__/raw/main/Mastering/tonartstudio_DDP/"
files = sorted(f for f in os.listdir(pkg) if f.endswith(".lua") or f.endswith(".py"))
now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
src = []
for f in [MAIN] + [f for f in files if f != MAIN]:
    url = base + urllib.parse.quote(f)
    if f == MAIN:
        src.append(f'        <source main="main">{url}</source>')
    elif f in HELPERS:
        src.append(f'        <source file="{f}">{url}</source>')
    else:
        src.append(f'        <source main="main" file="{f}">{url}</source>')
xml = f'''<?xml version="1.0" encoding="utf-8"?>
<index version="1" name="tonartstudio">
  <category name="Mastering">
    <reapack name="{MAIN}" type="script" desc="tonartstudio DDP Editor">
      <metadata>
        <link rel="website">https://github.com/__OWNER__/__REPO__</link>
      </metadata>
      <version name="{version}" author="Christian / Tonart Studio" time="{now}">
        <changelog><![CDATA[{changelog}]]></changelog>
{chr(10).join(src)}
      </version>
    </reapack>
  </category>
</index>
'''
open(os.path.join(root, "index.template.xml"), "w", encoding="utf-8").write(xml)
print("index.template.xml geschrieben:", version, len(src), "Dateien")
