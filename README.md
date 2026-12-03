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
4. **Actions:** Danach sind alle Actions in der Action List registriert (Suchbegriff „tonartstudio“). Tastenkürzel und Menüeintrag (*Options → Customize menus/toolbars*) nach Wunsch vergeben.

**Updates** kommen über *Extensions → ReaPack → Synchronize packages*, auf Wunsch automatisch beim Start.

**Hinweis:** Teile des Pakets sind derzeit nur für **macOS** ausgelegt: PQ-Sheet öffnen, Labelcopy-Analyse per Claude Code und Temp-Ordner. Für die Labelcopy-Analyse per Claude Code braucht jeder ein eigenes Claude-Konto mit installiertem Claude Code. Der Weg über den Claude-Chat (Kopieren/Einfügen) funktioniert ohne.

## Actions

| Skript | Funktion | Kürzel |
|---|---|---|
| tonartstudio_DDP_Editor | Listeneditor öffnen | z. B. Cmd+Shift+D |
| tonartstudio_DDP_AddTrackMarker | Trackmarker `#` am Cursor (beim Abspielen an der Wiedergabeposition) | z. B. T |
| tonartstudio_DDP_AddPauseMarker | Pausenmarker `!` am Cursor | z. B. P |
| tonartstudio_DDP_SetCDEnd | CD-Ende-Marker am Cursor setzen bzw. dorthin verschieben | z. B. E |
| tonartstudio_DDP_RippleMode_Toggle | Ripple-Modus an/aus (Alt-K-Ersatz), auch als Toolbar-Button mit An/Aus-Anzeige | z. B. Alt+K |
| tonartstudio_DDP_Shift_plus/minus_1_Frame | ab markiertem Item bzw. Cursor alles ±1 CD-Frame | |
| tonartstudio_DDP_Shift_plus/minus_1_Sekunde | dasselbe ±75 Frames | |
| tonartstudio_DDP_Shift_Dialog | dasselbe um eine frei eingegebene Frame-Zahl | |
| tonartstudio_DDP_SnapAllMarkers | alle `#`/`!`/`@` auf CD-Frames runden | |

Vorschläge für Tastenkürzel, alle frei wählbar.

## Oberfläche

Die Schriftgröße steht oben in `tonartstudio_DDP_Editor.lua` als `UI_FONT_SIZE = 14`. Alle Abstände und Icons skalieren mit. Größer oder kleiner stellen geht dort. Achtung: Ein ReaPack-Update ersetzt die Datei, die Änderung muss dann neu gemacht werden.

## PQ-Sheet

Der Button **PQ-Sheet** neben „DDP exportieren“ schreibt ein PQ-Sheet ins Render-Verzeichnis (ohne gesetztes Verzeichnis in den Projektordner) und öffnet es.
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
  - Kopfzeile: „+ Trackmarker“, „+ Pausenmarker“, Schalter für Ripple-Modus und CD-Frame-Einrasten, rechts „DDP exportieren …“.
  - Darunter die Albumdaten, dann die Trackliste. Ganz unten stehen die Hinweise. Korrektur-Buttons (Vorlauf, CD-Frames, Typografie) erscheinen dort nur, wenn sie gebraucht werden.
  - **Pause ab / Start** sind numerisch editierbar: `mm:ss:ff`, `mm:ss` oder Sekunden, mit `+`/`-` davor relativ (z. B. `+0:00:10` = 10 Frames später). Das verschiebt nur den Marker, nicht das Audio. Bei „Pause ab“ entfernt ein leeres Feld den Pausenmarker.
  - **Pregap s** verschiebt dagegen alles ab diesem Track.
- **CD-Ende:** Der Marker `CD END` (lila) legt fest, wo die CD endet. Es gibt nur einen: „+ CD-Ende“ setzt ihn am Cursor oder verschiebt einen vorhandenen dorthin. Unter der Trackliste ist er numerisch editierbar, ein leeres Feld löscht ihn. Er rastet auf CD-Frames ein und wandert bei Ripple und Pregap-Änderungen mit. Die Länge des letzten Tracks und die Gesamtlänge werden bis zu ihm gerechnet. Ohne Marker gilt das Ende des letzten Items.
  - Prüfungen: mind. 4 s nach dem letzten Trackstart, Audio über das Ende hinaus (wird abgeschnitten), Tracks hinter dem Ende, Gesamtlänge über 79:30 (Warnung) bzw. 80:00 (Fehler).
  - Beim DDP-Export wird von 0 bis zum CD-Ende gerendert, ohne Nachlauf. Liegt der Albummarker dahinter, rückt er 1 Frame vor das Ende.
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
- **DDP exportieren:** Bei Fehlern fragt das Skript erst nach. Es rundet die Marker, stellt die Renderbereiche auf „Entire project“ und 44,1 kHz und öffnet dann REAPERs Renderdialog. Dort beim ersten Mal das Format **DDP** wählen, REAPER merkt es sich danach.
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
5. Den Vorlauf prüfen: Der DDP-Player muss vor Track 1 genau 2 s zeigen. Bei 4 s fügt REAPER den Vorlauf selbst hinzu, dann muss `M.FIRST_START` in `tonartstudio_DDP_lib.lua` angepasst werden.
