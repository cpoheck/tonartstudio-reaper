# tonartstudio DDP Editor für REAPER

Von Christian / Tonart Studio.

Trackmarker, Pausenmarker und DDP-Metadaten wie in Samplitude, plus „Folgende mitnehmen“ (Alt-K-Ersatz).

## Installation über ReaPack

Voraussetzung: [ReaPack](https://reapack.com) ist installiert.

1. **Abhängigkeiten:** In *Extensions → ReaPack → Browse packages* **ReaImGui** und **js_ReaScriptAPI** installieren (beide im Standard-Repository „ReaTeam Extensions“).
2. **Repository hinzufügen:** *Extensions → ReaPack → Import repositories…* und diese Adresse einfügen:
   ```
   https://github.com/cpoheck/tonartstudio-reaper/raw/main/index.xml
   ```
3. **Paket installieren:** In *Browse packages* nach **tonartstudio DDP Editor** suchen, *Install* wählen, dann *Apply*.
4. **Für den Export:** SoX und LAME im Terminal installieren: `brew install sox lame`. Für „Audio prüfen“ zusätzlich Python 3 mit numpy und soundfile, das Fenster bietet die Installation an.
5. **Actions:** Danach sind alle Actions in der Action List registriert (Suchbegriff „tonartstudio“). Tastenkürzel und Menüeintrag (*Options → Customize menus/toolbars*) nach Wunsch vergeben.

**Updates** kommen über *Extensions → ReaPack → Synchronize packages*, auf Wunsch automatisch beim Start.

**Hinweis:** Teile des Pakets sind derzeit nur für **macOS** ausgelegt: PQ-Sheet öffnen, Labelcopy-Analyse per Claude Code und Temp-Ordner. Für die Labelcopy-Analyse per Claude Code braucht jeder ein eigenes Claude-Konto mit installiertem Claude Code. Der Weg über den Claude-Chat (Kopieren/Einfügen) funktioniert ohne.

## Actions

| Skript | Funktion | Kürzel |
|---|---|---|
| tonartstudio_DDP_Editor | Listeneditor öffnen | z. B. Cmd+Shift+D |
| tonartstudio_DDP_AddTrackMarker | Trackmarker `#` am Cursor (beim Abspielen an der Wiedergabeposition) | z. B. T |
| tonartstudio_DDP_AddPauseMarker | Pausenmarker `!` am Cursor | z. B. P |
| tonartstudio_DDP_AutoMarkers | Auto CD-Marker mit den zuletzt eingestellten Werten | z. B. Shift+A |
| tonartstudio_DDP_SetCDEnd | CD-Ende-Marker am Cursor setzen bzw. dorthin verschieben | z. B. E |
| tonartstudio_DDP_RippleMode_Toggle | Ripple-Modus an/aus (Alt-K-Ersatz), auch als Toolbar-Button mit An/Aus-Anzeige | z. B. Alt+K |
| tonartstudio_DDP_Shift_plus/minus_1_Frame | ab markiertem Item bzw. Cursor alles ±1 CD-Frame | |
| tonartstudio_DDP_Shift_plus/minus_1_Sekunde | dasselbe ±75 Frames | |
| tonartstudio_DDP_Shift_Dialog | dasselbe um eine frei eingegebene Frame-Zahl | |
| tonartstudio_DDP_SnapAllMarkers | alle `#`/`!`/`@` auf CD-Frames runden | |

Vorschläge für Tastenkürzel, alle frei wählbar.

## Oberfläche

Die Schriftgröße steht oben in `tonartstudio_DDP_Editor.lua` als `UI_FONT_SIZE = 14`. Alle Abstände und Icons skalieren mit. Größer oder kleiner stellen geht dort. Achtung: Ein ReaPack-Update ersetzt die Datei, die Änderung muss dann neu gemacht werden.

## Auto CD-Marker

Der Button **Auto-Marker** in der Kopfzeile erzeugt Track- und Pausenmarker und das CD-Ende automatisch aus den Items, wie „Auto CD-Marker“ in Samplitude.
- **Quelle:** die markierten Items. Ist nichts markiert, alle Items auf Spur 1, also das Master.
- **Vorlauf:** Der Trackmarker liegt so weit vor dem Item-Anfang.
- **Nachlauf:** Pausenmarker bzw. CD-Ende liegen so weit nach dem Item-Ende.
- **Pausenmarker an den Item-Enden:** nur wenn bis zum nächsten Track eine Lücke bleibt. Bei Crossfades oder lückenlosen Übergängen entfällt er.
- **Track 1 auf 00:02:00 ausrichten:** Alles verschiebt sich entsprechend.
- **Vorhandene Metadaten:** Titel, Artist, ISRC und Komponist werden der Reihenfolge nach übernommen. Fehlende Titel kommen aus den Item-Namen, ohne Dateiendung und führende Nummern wie „01 - “.
- **Optional:** überlappende oder direkt anschließende Items zu einem Track zusammenfassen, für Songs, die aus mehreren Items geschnitten sind.
- **Undo:** Alles geschieht in einem Undo-Schritt. Die Einstellungen werden gespeichert. Die Action `tonartstudio_DDP_AutoMarkers` nutzt sie ohne Dialog.

## PQ-Sheet

Der Button **PQ-Sheet** neben „Exportieren“ schreibt ein PQ-Sheet ins Render-Verzeichnis (ohne gesetztes Verzeichnis in den Projektordner) und öffnet es.
- Es entstehen zwei Dateien: `<Album> - PQ-Sheet.html` (im Browser als PDF drucken) und `.txt` (zum Mitschicken).
- Inhalt:
  - Kopf mit Album, Artist, UPC/EAN, Genre, Trackzahl, Spielzeit ab Track 1, Lead-out, Mastering und Datum.
  - Pro Track: Index 00, Index 01, Pause, Länge, ISRC, Titel, Artist und Komponist.
  - Zum Schluss die Lead-out-Zeile.
  - Alle Zeiten als absolute Disc-Zeit in mm:ss:ff.
- **Zeitformat** (unter den Albumdaten): *mm:ss:ff* für das Presswerk, *mm:ss gerundet* für Print und Booklet. Dort zählt die Länge vom Trackstart bis zum nächsten Trackstart, wie am CD-Player. Die Rundung wird so verteilt, dass die Summe der Tracklängen genau die gerundete Spielzeit ergibt. Keine Länge weicht dabei eine Sekunde oder mehr vom exakten Wert ab. oder *beide*. Bei „beide“ entsteht eine zweite Datei mit dem Zusatz „(mm-ss)“.
- Unter den Albumdaten trägst du einmal ein, was unter „Mastering“ stehen soll. Dort lässt sich auch einstellen, dass das PQ-Sheet bei jedem DDP-Export automatisch mit erzeugt wird (Standard: an).

## Labelcopy importieren

Der Button **Labelcopy** in der Kopfzeile öffnet ein eigenes Fenster.
1. **Text einfügen:** Die Labelcopy kann aus PDF, Excel oder einer Mail stammen und ist auch mit zerwürfelten Spalten brauchbar.
2. **Analysieren**, auf einem von zwei Wegen:
   - **Mit Claude Code analysieren:** Das Skript ruft `claude -p` auf und nutzt dein Claude-Abo, einen API-Key brauchst du nicht. Voraussetzung: Claude Code ist installiert und im Terminal einmal mit deinem Konto angemeldet. Wird es nicht gefunden, kannst du den Pfad zu `claude` angeben. Die Analyse läuft im Hintergrund, REAPER bleibt bedienbar.
   - **Über den Chat:** „Prompt für den Claude-Chat kopieren“ legt Prompt und Labelcopy in die Zwischenablage. Füge das in Claude ein, kopiere die Antwort und klicke „Antwort einfügen“.
3. **Prüfen und übernehmen:**
   - Die Vorschau zeigt pro Track den bisherigen und den neuen Titel, Artist, ISRC (geprüft), Komponist sowie die Dauer laut Labelcopy neben der Tracklänge im Projekt. Grün heißt passend, orange mehr als 2 s Abweichung, rot mehr als 5 s.
   - Bei mehreren EANs (CD, digital, Vinyl) wählst du eine aus. Vorausgewählt ist die gültige CD-EAN.
   - Korrekturvorschläge, etwa UEBER → ÜBER, sind abwählbar.
   - Mit Häkchen bestimmst du, was übernommen wird: Titel, Artist, ISRC, Komponisten, Albumdaten.
   - „Übernehmen“ schreibt alles in einem Undo-Schritt. ISRCs, die fortlaufend sind, bleiben „automatisch“. Artists, die dem Album-Artist entsprechen, ebenso.

**Komponisten** werden als CD-Text-Feld `COMPOSER` im Trackmarker gespeichert. Im Editor erscheint dann eine Spalte „Komponist“ und der Button **„Alle Komponisten entfernen“**. Ob REAPERs DDP-Renderer das Feld ins DDP schreibt, beim Test-DDP prüfen.

## Mixe importieren

Im Fenster **Labelcopy** (jetzt „Labelcopy und Mixe importieren“) gibt es den Schritt **Mix-Ordner wählen**. Der Ordner wird pro Projekt gespeichert.

**Mit Labelcopy:**
- Die Spalte **Mix-Datei** ordnet jedem Titel eine Datei zu. Die Zuordnung macht Claude, wenn verfügbar, denn die Dateiliste geht mit in die Analyse. Sonst gleicht das Skript lokal ab: Groß-/Kleinschreibung, Umlaute (ü/ue), Satzzeichen, Nummern, Zusätze wie Mix, Master, final, 24bit, Revisionen und Datum werden dabei ignoriert.
- Grün heißt sicher, orange bitte prüfen, rot keine Datei. Per Auswahlliste lässt sich jede Datei oder Revision wählen.
- Daneben stehen die Länge des Mixes und die Abweichung zur Labelcopy-Dauer.

**Ohne Labelcopy:** Die Dateien erscheinen als Liste, sortiert nach der Nummer im Dateinamen (01, 02 …), sonst alphabetisch. Mit ^ / v sortierst du um, mit dem Häkchen schließt du Dateien aus. Die Titel entstehen aus den Dateinamen.

**Revisionen:** `R01`, `Rev3`, `V2` und Datumsangaben im Namen (`20251009`, `251009`, `2025-10-09`) werden erkannt. Vorausgewählt wird die höchste Revision, bei Gleichstand das neueste Datum.

**Anlegen:** Die Mixe kommen auf **Spur 1**. Der erste beginnt bei 00:02:00 plus Vorlauf, danach folgt jeder nach dem eingestellten **Abstand** (Standard 2 s, gemessen von Ende bis Anfang). Liegen auf Spur 1 schon Items, fragt das Skript, ob sie gelöscht werden sollen. Danach laufen die Auto CD-Marker mit deren Einstellungen, und die Labelcopy-Daten werden übernommen. Alles zusammen ist ein Undo-Schritt.

**Mehrere Titel in einem Mix** (z. B. eine Suite): Ein Titel ohne eigene Mix-Datei wird als zusätzlicher Trackmarker im vorherigen Mix angelegt. Der erste liegt 30 s nach dessen Trackmarker, weitere jeweils 30 s danach. Der Abstand ist einstellbar. Ist der Mix dafür zu kurz, werden die Marker gleichmäßig verteilt. Danach schiebst du sie an die richtigen Stellen. Für einen einzelnen Titel lässt sich das in der Auswahlliste über „Teil des vorherigen Mixes“ einstellen.

**Fortschritt:** Während des Imports zeigt das Fenster einen Fortschrittsbalken mit dem aktuellen Schritt. Der Import ist trotzdem ein einziger Undo-Schritt.

Ein zweiter Aufruf des Editors über Menü, Toolbar oder Shortcut schließt ihn wieder. Ein Toolbar-Button leuchtet, solange der Editor offen ist.

## Exportieren (DDP, WAV, MP3)

Der Button **Exportieren** in der Kopfzeile öffnet die Formatliste. Die Kette:
1. **REAPER rendert einmal** den Master-Mix von 0 bis CD-Ende in Projekt-Samplerate, 24 Bit, ohne REAPER-Dither, Normalisierung oder Nachlauf. Diese Datei bleibt als **Hi-Res-Master** im Exportordner.
2. **SoX** erzeugt daraus alle gewählten Formate: `sox hires.wav -b 16 cd.wav rate -v -s -L 44100 dither`. Das ist höchste Qualität, steile Filterflanke und TPDF-Dither ohne Noise Shaping, durchgehend auch in den Pausen. Die Phase (linear, intermediär, minimal) ist umschaltbar, Voreinstellung linear. Stimmt die Zielrate mit dem Projekt überein, läuft kein SRC und die 24-Bit-Dateien sind bitgleich mit dem Hi-Res-Master.
3. **DDP:** Das Skript schreibt das DDP 2.00 direkt. `IMAGE.DAT` sind die Audiodaten der 16/44,1-Datei von SoX, ohne Header, bis zum CD-Ende. `DDPID`, `DDPMS`, `PQDESCR` und `CDTEXT.BIN` kommen aus den Markern. Damit entsteht das DDP in Sekunden, und REAPER rechnet dabei nichts mehr. Nach dem Schreiben wird `IMAGE.DAT` Byte für Byte gegen die SoX-Datei verglichen. `CHECKSUM.MD5` liegt im DDP-Ordner. Das PQ-Sheet landet daneben, wenn „beim DDP-Export mit erzeugen“ an ist.
   - Das Feldlayout folgt der offenen Beschreibung von ddp-reverse-eng (spec/ddp2.md, MIT-Lizenz). Gegen die Referenzausgaben von cue2ddp (DDP Mastering Tools) ist es in 41 Testfällen byteidentisch, beim CD-Text mit Komponist auch gegen einen unabhängigen Encoder.
   - Im PQ stehen Index 0 für Pausen, Index 1, ISRC und UPC/EAN. Eine 12-stellige UPC wird als EAN-13 mit führender 0 geschrieben. Lead-in und Lead-out sind wie üblich ohne Flags, das Kopierbit bleibt aus.
   - Der CD-Text enthält Titel, Interpret, Songwriter und Komponist, die Sprache kommt aus dem Albumfeld. Genre und TOC-Packs werden bewusst nicht geschrieben, weil der Steinberg DDP Player an solchen Pack-Typen abstürzt.
   - Vor dem Rendern prüft das Skript die Red-Book-Regeln: Tracks mindestens 4 s, Vorlauf mindestens 2 s, gültige ISRC und UPC, höchstens 99 Tracks und 256 CD-Text-Packs.
   - Alternativ lässt sich im Fenster „über REAPER“ wählen. Dann rendert REAPERs DDP-Renderer in einem temporären 44,1-kHz-Projekt. Beim ersten Mal erscheint einmalig der Renderdialog: dort **DDP** wählen und rendern. „Format neu wählen“ setzt das zurück.

**Formate** (anklicken, wird gemerkt): DDP 16/44,1 · WAV 16/44,1 · 24/44,1 · 24/48 · 24/88,2 · 24/96 · MP3 mit Bitrate-Auswahl 128–320 kbit/s (Voreinstellung 256, CBR, LAME `-q 0`).

- **Einzeltracks:** Pro Track eine Datei, `01 Titel.wav`. Sie läuft von Index 1 bis zum nächsten Index 1, die Pause hängt also am Ende des vorherigen Titels und alles bleibt lückenlos. Der letzte Track läuft bis CD-Ende. Geschnitten wird samplegenau nach der Wandlung.
- **Gesamtdatei:** Die ganze CD von Track 1 bis CD-Ende als eine Datei.
- **MP3-Tags:** Titel, Artist, Album, Album-Artist, Tracknummer, Jahr, ISRC (TSRC) und Komponist.
- **Ziel:** `<Render-Verzeichnis>/<Artist> - <Album> Export/` mit Unterordnern `Hi-Res Master`, `DDP`, `WAV 24-96`, `MP3 256` usw. Über „Ordner …“ wählst du einen anderen.
- **Clipping-Warnung:** Erzeugt die Wandlung Intersample-Overs, die SoX beim Schreiben clippen muss, meldet das Fenster das pro Format.
- **Over-Marker:** Meldet SoX bei einer Wandlung Clipping, rechnet ein zweiter Durchgang dieselbe Wandlung in Float mit 6 dB Headroom und ohne Dither. Ein kleines Python-Skript sucht darin die Samples über Vollaussteuerung. Jede Stelle wird als roter Marker gesetzt, etwa `?Over 44,1 + 48 L +0,42 dB, 3 Samples`. Overs, die näher als 10 ms beieinander liegen, werden zu einem Marker zusammengefasst, ebenso dieselbe Stelle in mehreren Formaten. Die Marker stehen in Projektzeit, also direkt an der Stelle im Master zum Reinhören. Das Export-Fenster zeigt pro Format Anzahl und größten Over. „Alle Over-Marker löschen“ steht im Export-Fenster und unter Hinweise. Ein neuer Export ersetzt die alten Over-Marker. Die Marker aus „Audio prüfen“ bleiben dabei unberührt. Benötigt wird Python 3 mit numpy, ohne bleibt es bei der Warnung mit der Anzahl.
- **Dateien auf Knackser prüfen** (Option, vorausgewählt): Nach der Wandlung läuft die Audio-Prüfung über den Hi-Res-Master und über jede gewandelte Gesamtdatei, bevor sie aufgeteilt wird. Gesucht wird nach Knacksern, Dropouts und digitaler Stille, im Master auch nach Clipping; Clipping nach dem SRC melden die Over-Marker. Die Empfindlichkeit kommt aus „Audio prüfen“. Dieselbe Stelle in mehreren Dateien wird zu einem orangen Marker zusammengefasst, der sagt, woher sie kommt: `?Export Klick L - neu in 44,1 + 48: -50 dBFS (+25 dB)` ist erst durch SRC oder Dither entstanden, `?Export Klick L - schon im Master: …` war vorher schon da. Ein neuer Export ersetzt die alten Export-Marker, „Audio prüfen“ lässt sie stehen. Die Prüfung kostet Zeit, je Datei etwa 2 Minuten pro Stunde Material (mittel). Ohne Python mit numpy und soundfile wird sie übersprungen; der Export läuft trotzdem. Stellen mit „neu in …“ sind im Master nicht zu hören. Für sie gibt es in der Liste unter „Audio prüfen“ den Knopf **Export ▶**, der die Stelle aus der exportierten Datei abspielt (2 s davor, 4 s lang). Mit der SWS-Erweiterung läuft das über REAPERs Audiogerät, sonst über SoX auf dem Standardausgang von macOS. Der Export merkt sich dafür im Projekt, welche Datei welchen Zeitbereich abdeckt. Beim Prüfen im Export zeigt der Fortschrittsbalken Prozent, die geschätzte Restzeit und die bisherige Laufzeit.
- Während REAPER rendert, reagiert das Fenster kurz nicht. Die SoX-Schritte laufen im Hintergrund mit Fortschrittsbalken und lassen sich abbrechen.

**Voraussetzung:** SoX und LAME, im Terminal mit `brew install sox lame`. Ohne LAME schreibt SoX die MP3s, dann aber ohne ID3-Tags.

## Audio prüfen

Der Button **Audio prüfen** in der Kopfzeile prüft die Mixe auf Spur 1 bzw. die markierten Items. Gesucht wird nach:
- **Knackser:** kurze Impulse von 1–3 Samples, die sich nicht aus dem Signal vorhersagen lassen, außerdem Schnitt-Knackser, bei denen die Wellenform in einem Sample springt und versetzt weiterläuft. Sprünge, die sich periodisch wiederholen (Sägezahn-Synths), zählen nicht. Gemessen wird per linearer Prädiktion. Schlagzeug-Transienten wie Rimshot, Hi-Hat oder Becken werden ausgefiltert.
- **Dropouts:** Pegeleinbrüche von etwa 2–120 ms mit Rückkehr. Gemeldet werden sie nur, wenn der Pegel abrupt einbricht oder zurückkommt, also innerhalb von 0,25 ms. Musikalische Lücken mit Abklingen zählen nicht, etwa abgedämpfte Noten oder kurze Pausen eines hart gepannten Instruments.
- **Digitale Stille:** exakte Nullen mitten im Signal.
- **Clipping / Flat-Top:** mehrere Samples auf Vollaussteuerung bzw. auf gleichem Wert bei hohem Pegel.
- **Harte Schnitte:** Item-Anfang oder -Ende mitten im Signal ohne Fade.
- **Übergänge zwischen Items:** Wo zwei Items aneinanderstoßen oder sich überblenden, wird zusätzlich das Signal geprüft, das REAPER dort abspielt (mit Fades und Crossfades, vor dem Spur-FX). So werden auch Knackser genau am Schnitt gefunden. Liefert REAPER dort ungültige Samples, wird ein harter Stoß direkt aus den beiden Quelldateien zusammengesetzt; nur überlappende Items (Crossfade) bleiben dann ungeprüft und werden gemeldet.

Die **Empfindlichkeit** stellst du auf *niedrig*, *mittel* oder *hoch*. *Mittel* ist die Voreinstellung und für die meiste Musik richtig. *Hoch* findet auch leise Knackser und ist für leises Material gedacht (Klassik, Solo-Instrumente, Ausklänge). Bei Jazz mit viel Becken und bei akustischen Instrumenten bringt *hoch* viele Fehlalarme. *Hoch* braucht etwa doppelt so lange. Zur Orientierung: *mittel* braucht ca. 2 Minuten pro Stunde Material, *hoch* ca. 5.

Gefundene Stellen werden als **Prüfmarker** gesetzt, zum Beispiel „?Klick L - -33 dBFS (+38 dB)“, in Gelb. Der erste Wert ist die Höhe des Knacksers (Amplitude des Impulses bzw. Höhe des Sprungs), der zweite, wie weit er aus dem Signal heraussticht: Abstand seines Vorhersagefehlers zu dem der Umgebung. Der zweite Wert sagt also, wie sicher der Treffer ist, nicht wie laut er ist. Der DDP-Export ignoriert sie. Das Fenster listet sie mit Go, Play und Pre-Roll. „erledigt“ löscht einen Marker, „Alle löschen“ alle. Solange Prüfmarker existieren, erscheint im Editor ein Hinweis.

**Voraussetzung:** Python 3 mit **numpy** und **soundfile**. Fehlen die Pakete, legt der Button „numpy + soundfile installieren“ eine eigene Python-Umgebung unter `~/Library/Application Support/tonartstudio_DDP/venv` an und installiert sie dort. Das Homebrew-Python bleibt unangetastet (PEP 668). Die Over-Marker beim Export nutzen dieselbe Umgebung.

**Grenzen:** Knackser, die direkt in einem Becken- oder Hi-Hat-Anschlag liegen, werden oft nicht erkannt. Sie sind dort meist auch kaum hörbar. Sehr leise Knackser (unter ca. −45 dBFS) werden nur bei hoher Empfindlichkeit und ruhigem Umfeld gefunden.

## Player

Der Player sitzt unter der Trackliste, nach dem Vorbild des HOFA DDP Players.
- **Transport:**
  - `<<` springt zum Anfang des aktuellen Tracks. Innerhalb der ersten 2 s eines Tracks springt es zum vorherigen.
  - `▶` spielt ab.
  - **T** spielt den Übergang: Er startet am aktuellen Track mit Pre-Roll, wie *Pre* in der Liste. Die Pre-Roll-Zeit stellst du in der Kopfzeile ein.
  - `■` stoppt.
  - `>>` springt zum nächsten Track.
- **Übersichtsleiste:** Sie zeigt alle Tracks maßstäblich mit Nummer und Titel und dazu die Waveform von Spur 1. Der aktuelle Track ist orange hervorgehoben. Ist das Master wegen langer Crossfades auf zwei Spuren verteilt, setzt du den Haken „Waveform aus Spur 1 + 2“. Dann zählt pro Stelle der lautere Wert beider Spuren. Die Einstellung wird im Projekt gespeichert. Die Waveform wird nach Änderungen neu berechnet, aber nicht während du ziehst. Klicken oder Ziehen springt an die Stelle. Fährst du darüber, zeigt sie Track und Zeit.
- **Anzeige:**
  - TRACK zeigt Tracknummer und Zeit im Track. In der Pause davor läuft die Zeit negativ, wie am CD-Player.
  - CD-ZEIT zählt ab dem Start von Track 1.
  - Ein Klick auf eine Zeile schaltet zwischen Lauf- und Restzeit um.

## Arbeitsweise

- **Marker:** `#Titel|PERFORMER=…|ISRC=…` ist der Trackstart (Index 1). `!` ist der Pausenbeginn (Index 0) und gehört zum folgenden Trackmarker. `@ALBUM=…|PERFORMER=…|UPC=…` ist der Albummarker, den der Editor beim ersten Albumeintrag am Projektende anlegt.
- **Mit der Maus ziehen:** Das geht wie bei jedem REAPER-Marker. Solange der Editor offen ist und „automatisch runden“ an ist, springen Marker nach dem Loslassen auf den nächsten CD-Frame.
- **Listeneditor:** Ein Feld wird beim Verlassen übernommen (Enter, Tab oder Klick woanders). Jede Änderung ist ein eigener Undo-Schritt. Pro Track (und beim CD-Ende) gibt es drei Icon-Buttons: **Cursor** (stoppt die Wiedergabe und setzt den Cursor auf den Marker), **Play** (ab Marker abspielen) und **Pre-Roll** (mit Vorlauf abspielen). Beim Darüberfahren erscheint ein Tooltip. Die Pre-Roll-Zeit stellst du in der Kopfzeile ein (Voreinstellung 10 s, wird gespeichert). Läuft die Wiedergabe schon, springt sie an die neue Stelle.
  - Kopfzeile: „+ Trackmarker“, „+ Pausenmarker“, Schalter für Ripple-Modus und CD-Frame-Einrasten, rechts „PQ-Sheet“ und „Exportieren“.
  - Darunter die Albumdaten, dann die Trackliste. Ganz unten stehen die Hinweise. Korrektur-Buttons (Vorlauf, CD-Frames, Typografie) erscheinen dort nur, wenn sie gebraucht werden.
  - **Pause ab / Start** sind numerisch editierbar: `mm:ss:ff`, `mm:ss` oder Sekunden, mit `+`/`-` davor relativ (z. B. `+0:00:10` = 10 Frames später). Das verschiebt nur den Marker, nicht das Audio. Bei „Pause ab“ entfernt ein leeres Feld den Pausenmarker.
  - **Pregap s** verschiebt dagegen alles ab diesem Track.
- **CD-Ende:** Der Marker `CD END` (lila) legt fest, wo die CD endet. Es gibt nur einen: „+ CD-Ende“ setzt ihn am Cursor oder verschiebt einen vorhandenen dorthin. Unter der Trackliste ist er numerisch editierbar, ein leeres Feld löscht ihn. Er rastet auf CD-Frames ein und wandert bei Ripple und Pregap-Änderungen mit. Die Länge des letzten Tracks und die Gesamtlänge werden bis zu ihm gerechnet. Ohne Marker gilt das Ende des letzten Items.
  - Prüfungen: mind. 4 s nach dem letzten Trackstart, Audio über das Ende hinaus (wird abgeschnitten), Tracks hinter dem Ende, Gesamtlänge über 79:30 (Warnung) bzw. 80:00 (Fehler).
  - Beim Export wird von 0 bis zum CD-Ende gerendert, ohne Nachlauf. Liegt der Albummarker dahinter, rückt er 1 Frame vor das Ende.
- **Genre und Sprache** wählst du aus Listen. Das Genre stammt aus der festen CD-Text-Genreliste. Ein Wert, der nicht in der Liste steht, wird als „unbekannt“ markiert.
- **ISRC** wird als `CC-XXX-YY-NNNNN` angezeigt, gespeichert wird sie ohne Bindestriche.
- **Aktueller Track:** Die Zeile, die gerade spielt bzw. unter dem Cursor liegt, ist orange hinterlegt.
- **Erklärungen** stehen als Tooltips auf den Spaltenköpfen und Album-Beschriftungen.
- **Album-Bereich:** Er startet eingeklappt, wenn Titel, Artist, gültige UPC/EAN und Genre eingetragen sind. Die Kopfzeile zeigt dann Titel und Artist.
- **Gesamtlänge** ist die Spielzeit ab Track 1, wie am CD-Player, also ohne die 2 s Vorlauf.
- **Erster Trackmarker:** Er wird immer automatisch bei 00:02:00 gesetzt, egal wo der Cursor steht, samt Pausenmarker bei 0. Im Vorlauf lassen sich keine weiteren Marker setzen.
- **Automatisch ausgefüllt (grau):** Der Track-Artist übernimmt den Album-Artist. Die ISRC zählt ab der ersten eingetragenen ISRC fortlaufend hoch (letzte 5 Stellen +1). Ein eigener Eintrag hat Vorrang und wird nie überschrieben, nachfolgende Tracks zählen dann von dort weiter. Wenn du ein Feld leerst, ist es wieder automatisch. Beim ersten Öffnen eines bestehenden Projekts bleiben vorhandene, abweichende Werte als „von Hand“ erhalten.
- **Vorlauf:** Track 1 liegt immer genau bei 00:02:00, der Pausenmarker bei 0. Der Button „Vorlauf auf 2 s korrigieren“ stellt das her, alles andere wandert mit. Danach halten Ripple-Modus und Verschiebe-Aktionen den Vorlauf fest. Ein versehentliches Verlängern macht das Skript automatisch rückgängig.
- **CD-Text:** Umlaute und andere Latin-1-Zeichen sind orange markiert (erlaubt, aber manche Player zeigen sie falsch). Zeichen außerhalb Latin-1 sind rot, etwa typografische Anführungszeichen, Gedankenstrich, Auslassungspunkte oder geschütztes Leerzeichen. Der Button „Typografische Zeichen ersetzen“ wandelt sie in " ' - ... um.
- **Exportieren:** Bei Fehlern fragt das Skript erst nach. Es rundet die Marker, rückt den Albummarker bei Bedarf vor das CD-Ende und öffnet das Export-Fenster (siehe oben).
- **Pregap ändern:** Ändere im Editor das Feld „Pregap (s)“. Der Track und alles danach (Items aller Spuren, Marker, Regionen, Automation) wandern um die Differenz mit. Bei 0 wird der Pausenmarker gelöscht, bei >0 ohne Pausenmarker wird einer angelegt.
- **Ripple-Modus (Alt-K):** Wenn er an ist und du ein Item ziehst, wandern nach dem Loslassen alle Items **aller Spuren**, die an oder hinter der alten Position beginnen, mit, ebenso alle Marker, Regionen und Envelope-Punkte dahinter. Die Gegenstücke auf Mix-, Master-A- und Master-B-Spur bleiben dadurch deckungsgleich. Trimmen, Kopieren, Teilen und Undo lösen nichts aus.
  - Undo braucht zwei Schritte: erst das Mitverschieben, dann dein Ziehen.
  - Gesperrte Items werden nicht verschoben. Es kommt dann eine Warnung.
  - REAPERs eigenes Ripple-Editing sollte dabei aus sein.
- **Prüfungen im Editor:** ISRC-Format, UPC/EAN-Prüfziffer (12 oder 13 Stellen), Track 1 ≥ 2 s nach Projektanfang, Track ≥ 4 s, Marker auf CD-Frame, Projekt-Samplerate 44,1 kHz, verwaiste Pausenmarker.

## Vor dem ersten Einsatz prüfen

Die Logik ist mit einem simulierten REAPER getestet, die Oberfläche nur auf Laufzeitfehler. Vor dem ersten echten Auftrag:
1. Ein Testalbum anlegen und als DDP rendern.
2. Mit `ddpinfo --verify` oder einem DDP-Player prüfen, ob Titel, ISRC, UPC und Pausen ankommen.
3. Insbesondere prüfen, ob die Position des `@`-Markers egal ist und ob eine 13-stellige EAN im UPC-Feld akzeptiert wird.
4. Prüfen, ob das DDP genau am CD-Ende aufhört und die Albumdaten trotzdem ankommen.
5. **DDP gegenprüfen:** Das direkt geschriebene DDP im HOFA DDP Player oder einem anderen Prüfprogramm öffnen und Tracks, Pausen, ISRC, EAN und CD-Text kontrollieren.
6. Den Export ohne Renderdialog prüfen (Action 42230). Kommt doch eine Rückfrage, etwa zum Überschreiben, bitte melden.
7. Den Vorlauf prüfen: Der DDP-Player muss vor Track 1 genau 2 s zeigen. Bei 4 s fügt REAPER den Vorlauf selbst hinzu, dann muss `M.FIRST_START` in `tonartstudio_DDP_lib.lua` angepasst werden.
