# tonartstudio DDP Editor – Projektwissen für Claude Code

REAPER-Ersatz für den CD-/DDP-Workflow aus Samplitude, für das Mastering bei Tonart Studio (Christian).
ReaScript in Lua mit ReaImGui und js_ReaScriptAPI, dazu zwei Python-Helfer. Läuft auf macOS
(Hackintosh, Sonoma 14.8). Verteilt wird das Ganze an Assistenten und Kollegen über ReaPack, aus diesem
öffentlichen Repo.

Sprache: Oberfläche, Meldungen, Kommentare und Doku auf Deutsch mit echten Umlauten. Christian mastert
seit etwa 20 Jahren und mischt seit etwa 30: Audio-Grundlagen also nicht erklären, auf Fachniveau
antworten.

## Aufbau

Alle Skripte liegen in `Mastering/tonartstudio_DDP/`. Jede Datei beginnt mit `-- @noindex` bzw.
`# @noindex`, weil `tools/make_index.py` den ReaPack-Index selbst schreibt.

| Datei | Aufgabe |
|---|---|
| `tonartstudio_DDP_Editor.lua` | Hauptfenster (ReaImGui, ca. 2400 Zeilen). Enthält Trackliste, Albumfelder, Player mit Waveform-Übersicht, Hinweise und die Fenster Labelcopy/Mixe (`IM`), Auto-Marker (`AM`), Audio prüfen (`AC`) und Export (`EX`). Ein zweiter Aufruf schließt den Editor (`set_action_options(1\|4)`). |
| `tonartstudio_DDP_lib.lua` | Kern: Marker lesen und schreiben, CD-Frame-Raster, ISRC- und UPC-Logik, CD-Text-Prüfung, Auto-Artist und Auto-ISRC (`sync`), Ripple (`shift_after`), CD-Ende, Auto-Marker aus Items, Waveform-Peaks |
| `tonartstudio_DDP_import.lua` | Labelcopy über Claude Code headless (`claude -p … --output-format json`, Pro-Abo, keine API), JSON-Decoder, Übernahme in die Marker |
| `tonartstudio_DDP_mix.lua` | Mix-Import aus einem Ordner: Dateinamen parsen (Nummer, Revision R01/V2, Datum), Zuordnung zu den Labelcopy-Titeln, Platzieren auf Spur 1 |
| `tonartstudio_DDP_check.lua` + `tonartstudio_DDP_audiocheck.py` | Audio prüfen. Findet Klicks (LPC-Residuum plus Impuls- bzw. Sprungmodell), Dropouts (nur abrupte Einbrüche), digitale Stille, Clipping/Flat-Top und harte Schnitte; Item-Übergänge werden über den Track-AudioAccessor als eigene WAV mitgeprüft (`junction_jobs`); liefert der Accessor Müll (beobachtet: nicht beschriebener Puffer, NaN), setzt `audiocheck.py` harte Stöße aus den Quelldateien zusammen (`concat`). Ergebnisse werden zu `?`-Prüfmarkern. Python läuft in einem eigenen venv unter `~/Library/Application Support/tonartstudio_DDP/venv`, weil Homebrew-Python nach PEP 668 kein pip erlaubt. |
| `tonartstudio_DDP_pq.lua` | PQ-Sheet als HTML und TXT; gerundete Längen werden nach dem Largest-Remainder-Verfahren verteilt, damit sie sich zur Gesamtzeit summieren |
| `tonartstudio_DDP_export.lua` | Export-Kette (siehe unten) und Over-Marker |
| `tonartstudio_DDP_overs.py` | Findet Intersample-Overs nach dem SRC (nur numpy) |
| `tonartstudio_DDP_ddpwrite.lua` | Eigener DDP-2.00-Schreiber: DDPID, DDPMS, PQDESCR, CDTEXT.BIN |
| `tonartstudio_DDP_RippleMode_*.lua` | Alt-K-artiger Ripple-Modus: Toggle plus Background-Defer-Loop, der auf Mouse-up reagiert |
| übrige `*.lua` | Einzelne Actions für Tastenkürzel: Marker setzen, verschieben, CD-Ende, Raster, Auto-Marker |

## Marker-Syntax (REAPERs DDP-Konvention)

- `#Titel|PERFORMER=..|ISRC=..|COMPOSER=..`: Track, Index 1
- `!`: Pause, Index 0 des folgenden Tracks
- `@ALBUM=..|PERFORMER=..|SONGWRITER=..|UPC=..|GENRE=..|LANGUAGE=..`: Albummarker
- `CD END`: eigener Marker für das Programmende (Lead-out)
- `?…`: Prüfmarker (Audio prüfen). `?Over …` sind die Over-Marker vom Export, `?Export …` die Prüfmarker der exportierten Dateien. Alle werden vom DDP ignoriert.

Feste Regeln: Positionen liegen im CD-Frame-Raster (1/75 s, `lib.q`). Track 1 liegt immer bei genau
2,000 s (`FIRST_START`), die Pause von Track 1 bei 0. Projektzeit 0 ist der Beginn des DDP-Images.

## Export-Kette

1. REAPER rendert den Master-Mix von 0 bis CD-Ende in Projektrate mit 24 Bit, ohne Dither, Normalisierung oder Nachlauf. Die Datei bleibt als Hi-Res-Master erhalten. Gerendert wird ohne Dialog über Action 42230; die Rendereinstellungen des Nutzers werden vorher gesichert und danach wiederhergestellt.
2. SoX-Skript im Hintergrund (`/tmp/tonartstudio_ddp_export/export.sh`, Fortschritt über Dateien):
   - Wandlung: `rate -v -s -L|-I|-M <sr>` plus `dither`, also TPDF ohne Noise Shaping, durchgehend auch in den Pausen. Ohne Ratenwechsel kein `rate`.
   - Einzeltracks laufen samplegenau von Index 1 bis zum nächsten Index 1 (Pause am Ende des vorherigen Titels), der letzte bis CD-Ende.
   - MP3 entsteht aus der 16/44,1-Datei über LAME (CBR, `-q 0`, ID3 mit TSRC und TCOM).
   - Meldet SoX Clipping, läuft eine zweite Wandlung in Float mit 6 dB Headroom ohne Dither, und `overs.py` sucht die Stellen. Ergebnis sind rote `?Over`-Marker.
   - Option „Dateien auf Knackser prüfen“ (`ex_check`, Standard an): `audiocheck.py` läuft im Skript über den Hi-Res-Master und jede gewandelte Gesamtdatei (`check_<id>.json`, Clipping nur im Master). `read_checks` fasst gleiche Typen innerhalb 50 ms über Formate zusammen; orange `?Export …`-Marker mit „schon im Master“ bzw. „neu in …“. Prüffehler brechen den Export nicht ab. Abhören von „neu in …“: `remember_files` schreibt ProjExtState `exp_files` (Label, Bereich, Pfad), „Export ▶“ spielt per SWS `CF_CreatePreview`, sonst `sox -d`.
3. DDP direkt: `IMAGE.DAT` sind die Rohdaten der SoX-16/44,1-Datei, bis Lead-out getrimmt bzw. mit Nullen aufgefüllt. Die Deskriptoren kommen aus `ddpwrite.lua`. Danach vergleicht Lua `IMAGE.DAT` Byte für Byte mit der WAV; `CHECKSUM.MD5` wird mitgeschrieben. Alternativ bleibt „über REAPER“ wählbar (temporäres 44,1-kHz-Projekt, gemerkter `RENDER_FORMAT` in ExtState `ddp_cfg`).

### Entscheidungen beim DDP-Schreiber

- Das Layout folgt ddp-reverse-eng (`spec/ddp2.md`, MIT). Der Schreiber ist byteidentisch mit cue2ddp in 41 Referenzfällen (`tests/ref/cue2ddp`).
- Lead-in und Lead-out tragen immer C1 `01`; der Lead-out steht zweimal. Das Kopierbit bleibt aus.
- Kein Genre (0x87) und keine TOC-Packs (0x88/0x89) im CD-Text, weil der Steinberg DDP Player an solchen Pack-Typen abstürzt. Geschrieben werden Titel, Interpret, Songwriter, Komponist und die Sprache im Size-Info-Pack.
- Bewusste Abweichungen von cue2ddp: SCR `0` (wie HOFA und Sonoris), Dateiname `PQDESCR` statt `SD`.

## Zustand

- ExtState-Sektion `TonartDDP`: Einstellungen wie `ex_*`, `pq_*`, `auto_*`, `preroll`, `py_path`, `claude_path`, `ddp_cfg`, `ripple*`, `mix_gap`, `part_*`, `chk_sens`.
- ProjExtState `TonartDDP`: `mixdir`, `wave_tracks`, `init`, `exp_files` sowie die Manuell-Flags für Artist und ISRC (`man_isrc`, `man_perf`).
- Temp-Ordner: `/tmp/tonartstudio_ddp_{import,check,export}`.
- Undo: `lib.undo_block` ist reentrant. Bei mehrstufigen Jobs unterdrückt `lib.batch = true` die einzelnen Undo-Blöcke; am Ende kommt ein `Undo_OnStateChange`.

## ReaImGui-Fallstricke

- Funktionen mit mehreren Rückgabewerten nie als letztes Argument weiterreichen (z. B. `TableGetColumnName`).
- Fenster immer mit `pcall` um den Inhalt zeichnen und `End()` in jedem Fall aufrufen; den Fehler erst danach weiterwerfen.
- PushFont-Signatur unterscheidet sich zwischen ReaImGui 0.9 und 0.10, der Editor fängt beide ab.
- `TonartDDP` ist der ExtState-Name, die Dateinamen beginnen mit `tonartstudio_DDP_`.

## Arbeiten am Projekt

```sh
python3 -m venv .venv && .venv/bin/pip install -r tests/requirements.txt
.venv/bin/python tests/run_all.py        # alle Tests (brauchen SoX + LAME: brew install sox lame)
sh tools/dev_link.sh                      # Repo-Skriptordner nach REAPER verlinken (…/Scripts/tonartstudio_DDP_dev)
```

- Die Tests laufen gegen eine REAPER-Simulation (`tests/mock_reaper.lua`) in lupa, Audio wird mit echtem SoX und LAME verarbeitet. Die Oberfläche in REAPER selbst kann nur Christian prüfen; nach UI-Änderungen um Rückmeldung bitten.
- Nach jeder Änderung:
  - Tests laufen lassen.
  - `docs/LIESMICH.md` und `README.template.md` nachziehen; die Inhalte sind weitgehend gleich, README mit Platzhaltern `__OWNER__`/`__REPO__`.
  - Version erhöhen mit `python3 tools/make_index.py <x.y.z> "<Changelog deutsch>"`. Neue Helferdateien vorher in `HELPERS` eintragen, sonst werden sie als Action registriert.
- Veröffentlichen: `sh update.sh` (füllt die Platzhalter, committet, pusht). Assistenten holen das Update über ReaPack → Synchronize packages. Zip für die Installation ohne ReaPack: `sh tools/make_zip.sh`.
- Commit und Push nur, wenn Christian es will.

## Offene Punkte

- In echtem REAPER noch zu prüfen:
  - Rendern ohne Dialog über 42230 (fragt REAPER doch nach?)
  - das direkt geschriebene DDP im HOFA DDP Player, Vergleich mit einem DDP aus Samplitude oder HOFA
  - der JS-Ordnerdialog im Export-Fenster
  - der Labelcopy-Import über echtes `claude -p`
  - Genre-Schreibweise und 13-stellige EAN beim REAPER-DDP-Weg
  - „Export ▶“ (SWS-Preview bzw. `sox -d`) und der Fortschritt beim Prüfen im Export
- Audio prüfen:
  - Fehlalarme bei Dropouts (2 ms, -32 dB, einzelner Kanal) sind seit 1.6.2 nur theoretisch behoben; die Originalstellen sind nicht nachgestellt.
  - Trefferquote Klicks: -20 dBFS 30–33 von 40, -30 dBFS 23–25 von 25, -40 dBFS 4 von 25. Bisher keine Fehlalarme.
- Später geplant: eine Trainingsfunktion, die echte, bisher nicht erkannte Fehler aus Christians Material sammelt und die Erkennung daran nachschärft.
