# Umsetzungsplan: Layout-Anpassung, Tastaturkürzel & Tooltips (`hmbaehnle_client`)

Anforderungen:
1. Die **Langsamer-/Schneller-Buttons** sollen **unterhalb des Lichtschalters** (der Licht- und Richtungs-Karte) liegen.
2. **Tastaturbedienung:**
   - **Schneller:** `+` (Haupttastatur und NumPad `+`)
   - **Langsamer:** `-` (Haupttastatur und NumPad `-`)
   - **Notaus:** `Leertaste`
3. Die Tastaturkürzel sollen über **Tooltips** an den jeweiligen Buttons angezeigt werden.

---

## Betroffene Dateien

- [loco_control_panel.dart](lib/src/ui/widgets/loco_control_panel.dart) – Reihenfolge der UI-Elemente, Tooltip-Texte für `-` und `+`
- [hold_repeat_button.dart](lib/src/ui/widgets/hold_repeat_button.dart) – optionaler `tooltip`-Parameter (`Tooltip`-Wrapper)
- [layout_control_bar.dart](lib/src/ui/widgets/layout_control_bar.dart) – `Tooltip` für den `NOTAUS`-Button
- [main_screen.dart](lib/src/ui/main_screen.dart) – zentrale Tastatursteuerung (`Focus` + `onKeyEvent` mit Fokus-Verwaltung)
- [loco_control_panel_test.dart](test/widgets/loco_control_panel_test.dart) – Layout-Reihenfolge & Tooltips prüfen
- [layout_control_bar_test.dart](test/widgets/layout_control_bar_test.dart) – `NOTAUS`-Tooltip prüfen
- `test/widgets/main_screen_shortcuts_test.dart` *(neu)* – Tests für `+`, `-`, `Leertaste`, Dialog-/Textfeld-Schutz und Sperrzustände
- Optional: [spec.adoc](docs/spec.adoc) & [README.adoc](README.adoc) – Dokumentation der Tastaturkürzel

---

## Umsetzungsschritte

### 1. Layout in `LocoControlPanel` umstellen
- [x] In [loco_control_panel.dart](lib/src/ui/widgets/loco_control_panel.dart) die Reihenfolge im `Column` anpassen:
  1. Lokname, Untertitel & ggf. Sperr-Banner (`loco-disabled-banner`)
  2. Geschwindigkeitsanzeige (`loco-speed-display`)
  3. **`_LightAndDirectionCard`** (Lichtschalter `F0` & Richtungssteuerung)
  4. **`Row` mit `speed-minus-button` und `speed-plus-button`** (direkt unter der Licht- und Richtungs-Karte)
- [x] Abstände (`SizedBox(height: 24)`) beibehalten bzw. auf Stimmigkeit prüfen.

### 2. Tooltips ergänzen
- [x] In [hold_repeat_button.dart](lib/src/ui/widgets/hold_repeat_button.dart):
  - Optionales Feld `final String? tooltip;` hinzufügen.
  - Wenn `tooltip != null && tooltip!.isNotEmpty`, den zurückgegebenen Widget-Baum mit `Tooltip(message: widget.tooltip!, ...)` umschließen.
- [x] In [loco_control_panel.dart](lib/src/ui/widgets/loco_control_panel.dart):
  - `speed-minus-button`: `tooltip: 'Langsamer / Rückwärts (Taste: -)'`
  - `speed-plus-button`: `tooltip: 'Schneller / Vorwärts (Taste: +)'`
- [x] In [layout_control_bar.dart](lib/src/ui/widgets/layout_control_bar.dart):
  - `emergency-stop-button` mit `Tooltip(message: 'Notaus auslösen (Taste: Leertaste)', ...)` umschließen.
  - *Hinweis:* Tooltips funktionieren in Flutter auch auf deaktivierten Buttons zuverlässig, wenn `Tooltip` **außen** um den Button liegt.

### 3. Zentrale Tastaturbedienung in `MainScreen`
- [x] `MainScreen` von `StatelessWidget` auf `StatefulWidget` umstellen (`HardwareKeyboard.instance.addHandler(...)` in `initState` / `removeHandler(...)` in `dispose`).
  - *Umsetzungsdetail:* Statt einem bubbelnden `Focus.onKeyEvent` wird `HardwareKeyboard.instance.addHandler` genutzt, damit die `Leertaste` auch dann zuverlässig **Notaus** auslöst, wenn ein anderer Button (z. B. `Anlage: EIN` oder `Licht Ein`) den Tastaturfokus hat.
- [x] In `_handleHardwareKeyEvent(KeyEvent event)` folgende Regeln umgesetzt:
  1. Nur auf `KeyDownEvent` und `KeyRepeatEvent` reagieren (`KeyUpEvent` entfernt die gemerkte `physicalKey`).
  2. Dialog- und Textfeld-Schutz (`ModalRoute.of(context)?.isCurrent != true` oder fokussiertes `EditableText` gibt `false` zurück).
  3. **Notaus (`Leertaste`):** nur bei `KeyDownEvent`, auch ohne ausgewählte Lok, konsumiert auch `KeyRepeatEvent`.
  4. **Schneller (`+`) / Langsamer (`-`):** `LogicalKeyboardKey.add` / `numpadAdd` / `minus` / `numpadSubtract` sowie `event.character == '+'` / `'-'` inkl. `_activeSpeedKeyDeltas`-Tracking per `physicalKey` für deutsches Layout bei Repeat.
- [x] Beim Öffnen des `SettingsDialog` gemerkte Repeat-Tasten (`_activeSpeedKeyDeltas`) zurücksetzen.

### 4. Tests
- [x] [loco_control_panel_test.dart](test/widgets/loco_control_panel_test.dart): Layout-Reihenfolge und Tooltips für `-`/`+` ergänzt.
- [x] [layout_control_bar_test.dart](test/widgets/layout_control_bar_test.dart): Tooltip für `NOTAUS` ergänzt.
- [x] `test/widgets/main_screen_shortcuts_test.dart` *(neu)*: `+`, NumPad `+`, `-`, NumPad `-`, `Leertaste` (inkl. Repeat-Schutz und ohne Lok), Sperrzustand sowie offener `SettingsDialog`.

### 5. Dokumentation & Verifikation
- [x] Kurzhinweis zur Tastaturbedienung (`+`, `-`, `Leertaste`) in [README.adoc](README.adoc) ergänzt.
- [ ] Automatisierte Checks in `hmbaehnle_client/`:
  - `flutter analyze`
  - `flutter test`
- [ ] Manueller Check unter Linux-Desktop (`flutter run -d linux`):
  - Reihenfolge im Lok-Bedienfeld prüfen (Licht/Richtung oben, `-`/`+` darunter).
  - Hover über `-`, `+` und `NOTAUS` zeigt die jeweiligen Tooltips.
  - `+`, `-` (Haupttastatur & NumPad, kurzer Druck & Gedrückthalten) und `Leertaste` testen.
  - Im `SettingsDialog` prüfen, dass `-`, `+` und `Leertaste` normal in den Textfeldern eingegeben werden können.
