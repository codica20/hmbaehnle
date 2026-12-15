# Implementierungsplan: `hmbaehnle_client`

Grundlagen: [spec.adoc](docs/spec.adoc), [idee.adoc](../common/idee.adoc) und [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc)

Dieser Plan ist als abhakbare Checkliste aufgebaut (`- [ ]` -> `- [x]`).

---

## Vorgesehene Dateistruktur

```text
hmbaehnle_client/
├── pubspec.yaml
├── analysis_options.yaml
├── README.adoc
├── docs/
│   └── spec.adoc
├── PLAN.md
├── linux/                                     # Flutter Linux-Desktop-Runner
├── lib/
│   ├── main.dart                              # App-Einstiegspunkt & Dependency-Wiring
│   └── src/
│       ├── models/
│       │   ├── client_settings.dart           # Broker-Konfiguration, Transporttyp, Anzeigemodus
│       │   ├── discovery_models.dart          # CentralDevice, Locomotive, Entity-Metadaten
│       │   └── runtime_state.dart             # ConnectionStatus, LayoutState, LocoState
│       ├── services/
│       │   ├── settings_repository.dart       # Abstraktion + SharedPreferences-Implementierung
│       │   ├── mqtt_gateway.dart              # Abstraktes ClientMqttGateway-Interface
│       │   ├── mqtt_transport_factory.dart    # Conditional Export (IO vs. Web)
│       │   ├── mqtt_transport_io.dart         # MqttServerClient (TCP/TLS & WebSocket für Linux/Android)
│       │   ├── mqtt_transport_web.dart        # MqttBrowserClient-Vorbereitung (WebSocket für Phase 2)
│       │   ├── discovery_parser.dart          # Parser & Aggregator für HA-MQTT-Discovery
│       │   └── speed_converter.dart           # Umrechnung & Formatierung (Prozent <-> Fahrstufe)
│       ├── state/
│       │   └── hmbaehnle_controller.dart      # ChangeNotifier: Connect, Subscriptions, Commands, State
│       └── ui/
│           ├── app.dart                       # MaterialApp (Theme, deutsche Lokalisierung)
│           ├── main_screen.dart               # Hauptansicht (Anlagenleiste, Lok-Auswahl, Steuerung)
│           ├── widgets/
│           │   ├── layout_control_bar.dart    # Dauerhafter Anlagenbereich (Status, Ein/Aus, NOTAUS)
│           │   ├── loco_selector.dart         # Lok-Auswahl (Seitenleiste / Dropdown je Fensterbreite)
│           │   ├── loco_control_panel.dart    # Geschwindigkeitsanzeige, +/- Tasten, Licht & Richtung
│           │   ├── hold_repeat_button.dart    # 500 ms Hold-Delay + 100 ms Auto-Repeat-Button
│           │   └── settings_dialog.dart       # Einstellungsdialog inkl. Validierung
└── test/
    ├── models_and_converter_test.dart
    ├── settings_repository_test.dart
    ├── discovery_parser_test.dart
    ├── hmbaehnle_controller_test.dart
    └── widgets/
        ├── hold_repeat_button_test.dart
        ├── layout_control_bar_test.dart
        ├── loco_control_panel_test.dart
        └── settings_dialog_test.dart
```

---

## Checkliste

### 1. Flutter-Projekt-Setup & Abhängigkeiten
- [ ] Flutter-Projekt im Verzeichnis `hmbaehnle_client/` initialisieren (Zielplattform `linux` aktivieren; bestehende `docs/spec.adoc` und `PLAN.md` erhalten).
- [ ] `pubspec.yaml` konfigurieren:
  - `name: hmbaehnle_client`
  - Runtime-Dependencies: `flutter`, `mqtt_client`, `shared_preferences`
  - Dev-Dependencies: `flutter_test`, `flutter_lints`
- [ ] `analysis_options.yaml` auf Basis von `package:flutter_lints/flutter.yaml` einrichten.
- [ ] `flutter pub get` ausführen und Paketauflösung verifizieren.

### 2. Datenmodelle & Umrechnung (`lib/src/models/`, `lib/src/services/speed_converter.dart`)
- [ ] `ClientSettings` & `MqttTransportType` (`tcp`, `webSocket`) sowie `SpeedDisplayMode` (`percent`, `step`) anlegen:
  - Felder: `host`, `port` (optional), `transportType` (Default `tcp`), `webSocketPath` (optional, z. B. `/mqtt`), `useTls` (Default `false`), `username`, `password`, `discoveryPrefix` (Default `homeassistant`), `speedDisplayMode` (Default `percent`).
  - Hilfsgetter `effectivePort`: `port ?? (transportType == webSocket ? 9001 : 1883)`.
  - `copyWith`, Wertgleichheit (`==`/`hashCode`) und `hasValidBrokerHost`.
- [ ] Discovery-Modelle in `discovery_models.dart` definieren:
  - `SwitchEntityConfig`, `ButtonEntityConfig`, `BinarySensorEntityConfig`, `NumberEntityConfig`, `SelectEntityConfig`.
  - `CentralDeviceConfig` (`power`, `emergencyStop`, `emergencyStopState`, `availabilityTopic`, Availability-Payloads).
  - `LocomotiveConfig` (`address`, `name`, `minStep`, `maxStep`, `speed`, `direction`, `light`).
- [ ] Laufzeit-Zustandsmodelle in `runtime_state.dart` definieren:
  - `BrokerConnectionState` (`disconnected`, `connecting`, `connected`, `reconnecting`, `error`).
  - `LayoutRuntimeState` (`serverOnline`, `powerOn`, `emergencyStopActive`).
  - `LocoDirection` (`forward`, `reverse`) und `LocoRuntimeState` (`speedStep`, `direction`, `lightOn`).
- [ ] `SpeedConverter` implementieren:
  - `toPercent(int step, int maxStep)` gemäß `mqtt_protocoll.adoc`: `((step / maxStep) * 100).round()` (mit Guard für `maxStep <= 0`).
  - Formatierungshelfer für Modus **Prozent** (z. B. `Vorwärts 50 %`, `Rückwärts 35 %`, `Halt (0 %)`) und **Fahrstufe** (z. B. `+7 / 14`, `-7 / 14`, `0 / 14`).

### 3. Persistenz der Einstellungen (`lib/src/services/settings_repository.dart`)
- [ ] Abstraktes Interface `SettingsRepository` (`Future<ClientSettings> load()`, `Future<void> save(ClientSettings settings)`) definieren, damit Controller und Widget-Tests unabhängig von nativen Plugins getestet werden können.
- [ ] `SharedPreferencesSettingsRepository` implementieren (Schlüssel sauber benennen, optionale Felder `port`/`username`/`password`/`webSocketPath` korrekt speichern und löschen, Defaults bei fehlenden Werten liefern).

### 4. Plattformabstrahierter MQTT-Transport (`lib/src/services/mqtt_*.dart`)
- [ ] Abstraktes Interface `ClientMqttGateway` definieren:
  - `Stream<BrokerConnectionState> get connectionState`
  - `Stream<MqttIncomingMessage> get messages`
  - `BrokerConnectionState get currentConnectionState`
  - `Future<void> connect(ClientSettings settings)`
  - `Future<void> disconnect()`
  - `void subscribe(String topic)` (`QoS 1`)
  - `void publish(String topic, String payload, {bool retain = false})` (`QoS 1`, Befehle immer `retain = false`)
- [ ] Transport-Factory mit Conditional Imports (`dart.library.io` vs. `dart.library.js_interop`/`dart.library.html`) anlegen, um Web- und Android-Unterstützung ohne Architekturumbau zu ermöglichen.
- [ ] `mqtt_transport_io.dart` auf Basis von `MqttServerClient` umsetzen:
  - Unterstützung für TCP (`1883`), TLS (`useTls = true`) und WebSocket (`useWebSocket = true`, `ws://`/`wss://` inkl. `webSocketPath`).
  - Optionale Authentifizierung (`username`/`password`), eindeutige `clientId`, `startClean()`, `keepAlivePeriod`, Auto-Reconnect und saubere Fehlerweitergabe bei Verbindungsfehlern.
- [ ] `mqtt_transport_web.dart` als vorbereitete WebSocket-Implementierung (`MqttBrowserClient`) anlegen (Fehlermeldung, falls in Web irrtümlich TCP gewählt wird).

### 5. Home-Assistant-Discovery-Parser (`lib/src/services/discovery_parser.dart`)
- [ ] `DiscoveryAggregator` / `DiscoveryParser` implementieren:
  - Verarbeitet eingehende Nachrichten auf `<discovery_prefix>/+/hmbaehnle/+/config` und `<discovery_prefix>/+/hmbaehnle_+/+/config`.
  - Leere Payloads (z. B. entfernte Retained-Messages) sicher ignorieren bzw. verarbeiten, ohne zu crashen.
  - JSON strikt auf `device.manufacturer == "HmBaehnle"` filtern, damit andere Smart-Home-Geräte auf dem Broker ignoriert werden.
  - Identifiziert `hmbaehnle_central` über `device.identifiers` und ordnet `power` (`switch`), `emergency_stop` (`button`) und `emergency_stop_state` (`binary_sensor`) sowie `availability` zu.
  - Identifiziert Loks über `device.identifiers` (`hmbaehnle_loco_<address>`), extrahiert Decoder-Adresse, `device.name`, `number.min`/`number.max` (Standard `-14..14`) sowie Command-/State-Topics und Payloads für `speed`, `direction` und `light`.
  - Führt inkrementell eintreffende Entity-Configs pro Lok zusammen (unabhängig von der Empfangsreihenfolge) und liefert eine deterministisch sortierte Lokliste.

### 6. Controller & Anwendungslogik (`lib/src/state/hmbaehnle_controller.dart`)
- [ ] `HmBaehnleController extends ChangeNotifier` implementieren:
  - Lädt beim `initialize()` gespeicherte `ClientSettings` und startet automatisch `connect()`, sofern `host` gesetzt ist.
  - Verbindungsaufbau & Subscriptions:
    1. Alte Subscriptions/State sauber zurücksetzen.
    2. `ClientMqttGateway.connect(settings)` aufrufen.
    3. `<discoveryPrefix>/+/hmbaehnle/+/config`, `<discoveryPrefix>/+/hmbaehnle_+/+/config` und `hmbaehnle/availability` (plus ggf. aus Discovery gelesenes `availability_topic`) abonnieren.
    4. Neu entdeckte `state_topic`s dedupliziert abonnieren.
  - Verarbeitung eingehender State-Updates:
    - `availability` -> `serverOnline` (`"online"` / `"offline"`).
    - `power/state` -> `powerOn` (`"ON"` / `"OFF"`).
    - `emergency_stop/state` -> `emergencyStopActive` (`"ON"` / `"OFF"`).
    - `loco/<addr>/speed/state` -> `speedStep` parsen, `direction` bei `> 0` / `< 0` konsistent aktualisieren, bei `0` bisherige Richtung beibehalten.
    - `loco/<addr>/direction/state` -> `"forward"` / `"reverse"`.
    - `loco/<addr>/light/state` -> `"ON"` / `"OFF"`.
  - Steuerbefehle (immer `retain = false`, `QoS 1`):
    - `setTrackPower(bool on)` -> `power.commandTopic` (`"ON"` / `"OFF"`).
    - `triggerEmergencyStop()` -> `emergencyStop.commandTopic` (`"PRESS"`).
    - `stepSpeed(int delta)` (`±1`): auf `[minStep, maxStep]` clampen; Zielwert sofort im lokalen Fahrstufen-Zähler nachführen, damit Auto-Repeat im 100-ms-Takt auch bei leichter Broker-Latenz flüssig Schritt für Schritt zählt, und an `speed.commandTopic` senden.
    - `toggleLight()` -> aktuelles `lightOn` invertieren und an `light.commandTopic` senden.
    - `toggleDirection()` -> `forward` <-> `reverse` an `direction.commandTopic` senden (ermöglicht Lichtrichtungswechsel auch im Stand bei `speed == 0`).
  - Lok-Auswahl (`selectLoco(int address)`) und automatische Selektion der ersten gefundenen Lok, falls noch keine gewählt wurde.
  - `updateSettings(ClientSettings newSettings)`: persistiert über `SettingsRepository`, aktualisiert UI-Modus sofort und baut bei geänderten Broker-Daten die MQTT-Verbindung neu auf.
  - Sauberes `dispose()` (Subscriptions, Gateway und Streams schließen).

### 7. Benutzeroberfläche in Deutsch (`lib/src/ui/`)
- [ ] `HoldRepeatButton` (`lib/src/ui/widgets/hold_repeat_button.dart`):
  - Löst bei kurzem Antippen/Klick (`onTapDown` -> schnelles `onTapUp`/`onTapCancel` vor 500 ms) exakt **einmal** `onStep()` aus.
  - Startet nach **500 ms** Haltedauer einen periodischen Timer alle **100 ms**, der `onStep()` auslöst, bis der Button losgelassen, deaktiviert oder der Pointer abgebrochen wird.
  - Visuelles Feedback im gedrückten bzw. deaktivierten Zustand.
- [ ] `LayoutControlBar` (`lib/src/ui/widgets/layout_control_bar.dart`):
  - Dauerhaft sichtbar (unabhängig von der ausgewählten Lok).
  - Zeigt Broker-Verbindungsstatus und Server-Availability (`Online` / `Offline`).
  - Schalter/Button für Gleisspannung (`Anlage Ein` / `Anlage Aus`).
  - Großer, auffälliger roter **„NOTAUS“**-Button.
  - Deutliches Warnbanner („Notaus aktiv“) bei `emergencyStopActive == true`.
- [ ] `LocoSelector` (`lib/src/ui/widgets/loco_selector.dart`):
  - Responsive Lok-Auswahl für Linux-Desktop (Seitenleiste bei breitem Fenster, kompakte Leiste/Dropdown bei schmaler Breite).
  - Zeigt pro Lok Name, aktuelle Geschwindigkeit (gemäß Modus Prozent/Fahrstufe) und Licht-/Richtungssymbol.
  - Klare deutsche Hinweismeldungen, wenn kein Broker konfiguriert ist, der Server offline ist oder noch keine Loks über Discovery empfangen wurden.
- [ ] `LocoControlPanel` (`lib/src/ui/widgets/loco_control_panel.dart`):
  - Große, mittige Geschwindigkeitsanzeige im gewählten Modus (**Prozent** als Standard oder **Fahrstufe**).
  - Zwei große, komfortabel bedienbare `HoldRepeatButton`-Tasten: `-` (Langsamer / Rückwärts) und `+` (Schneller / Vorwärts), die fließend über `0` in den negativen Bereich steuern.
  - Sperrung/Deaktivierung der Fahr- und Lichtsteuerung, solange `power == OFF`, Server `offline` oder Broker getrennt ist (mit kurzem Hinweis).
  - Licht- und Richtungssteuerung (`F0`): Button für `Licht Ein/Aus`, eindeutige Anzeige ob Licht an ist und in welche Richtung es scheint (Vorwärts-/Rückwärts-Stirnlicht-Icon), sowie Button zum Umschalten der Richtung (`direction/set`), besonders im Stand (`speed == 0`).
- [ ] `SettingsDialog` (`lib/src/ui/widgets/settings_dialog.dart`):
  - Über Zahnrad-Icon in der `AppBar` (und Hinweis-Button bei Erststart) erreichbar.
  - Alle Felder aus `spec.adoc` auf Deutsch: Host-Adresse (Pflichtfeld mit Validierung), Port (optional, Platzhalter `1883` bzw. `9001`), Verbindungstyp (`TCP` / `WebSocket`), WebSocket-Pfad (bei WebSocket eingeblendet, z. B. `/mqtt`), `TLS verwenden`-Schalter, Benutzername & Passwort (optional), Discovery-Präfix (Standard `homeassistant`), Geschwindigkeitsanzeige (`Prozent` / `Fahrstufe`).
- [ ] `MainScreen` & `HmBaehnleApp` (`lib/src/ui/main_screen.dart`, `lib/src/ui/app.dart`, `lib/main.dart`):
  - `AppBar` mit Titel „HmBaehnle“, Status-Badge und Einstellungs-Icon.
  - Fehlermeldungen bei Verbindungsproblemen verständlich auf Deutsch anzeigen (ohne App-Absturz).

### 8. Tests (`test/`)
- [ ] `test/models_and_converter_test.dart`:
  - `ClientSettings.effectivePort` für TCP/WebSocket, Defaults.
  - `SpeedConverter` (Prozent-Rundung für 14/28/126 Fahrstufen, negative Werte, `0`, Formatierung in beiden Modi).
- [ ] `test/settings_repository_test.dart`:
  - Laden der Defaults bei leerem Speicher, Speichern & erneutes Laden aller Felder inkl. optionaler Werte über `SharedPreferences.setMockInitialValues`.
- [ ] `test/discovery_parser_test.dart`:
  - Vollständige Auswertung von `hmbaehnle_central` und `hmbaehnle_loco_<addr>` (14, 28, 126 Fahrstufen).
  - Ignorieren fremder Geräte (`device.manufacturer != "HmBaehnle"`) und ungültiger/leerer Payloads.
  - Beliebige Reihenfolge eingehender Discovery-Topics.
- [ ] `test/hmbaehnle_controller_test.dart` (mit In-Memory-`FakeMqttGateway` & `FakeSettingsRepository`):
  - Startsequenz (Subscriptions auf Discovery & Availability, `state_topic`-Subscriptions nach Discovery).
  - Steuerbefehle (`speed/set` mit Clamping und `retain = false`, `direction/set` bei `0` und `!= 0`, `light/set`, `power/set`, `emergency_stop/set`).
  - Verarbeitung spontaner `state`-Updates vom Server und Moduswechsel Prozent <-> Fahrstufe.
- [ ] `test/widgets/hold_repeat_button_test.dart`:
  - Einzelklick löst genau 1x aus.
  - Loslassen nach < 500 ms (z. B. 300 ms) löst nicht erneut aus.
  - Gedrückthalten >= 500 ms löst nach 500 ms und danach alle 100 ms aus; Loslassen stoppt sofort.
  - Deaktivierter Zustand ignoriert Eingaben.
- [ ] `test/widgets/layout_control_bar_test.dart`:
  - Statusanzeige (`Online`/`Offline`), Gleisspannung Ein/Aus, großer `NOTAUS`-Button (`PRESS`), Warnbanner bei `Notaus aktiv`.
- [ ] `test/widgets/loco_control_panel_test.dart`:
  - Anzeige in Prozent vs. Fahrstufe, Sperrung bei `Anlage Aus` / `Offline`, Licht- und Richtungssteuerung.
- [ ] `test/widgets/settings_dialog_test.dart`:
  - Validierung bei leerem Host, Umschaltung TCP <-> WebSocket (WebSocket-Pfad-Feld), Umschaltung Prozent <-> Fahrstufe, Speichern übernimmt Werte.

### 9. Dokumentation (`README.adoc`) & Abnahme
- [ ] `hmbaehnle_client/README.adoc` erstellen (im AsciiDoc-Format analog zu `hmbaehnle_server/README.adoc`):
  - Überblick und Verweis auf `docs/spec.adoc` sowie `../common/mqtt_protocoll.adoc`.
  - Voraussetzungen & Abhängigkeiten (`flutter pub get`, Linux-Desktop-Toolchain).
  - Starten & Build unter Linux (`flutter run -d linux`, `flutter build linux`).
  - Beschreibung der Einstellungen (MQTT-Broker: Host, Port, TCP/WebSocket inkl. Pfad, TLS, Zugangsdaten, Discovery-Präfix, Geschwindigkeitsanzeige Prozent/Fahrstufe).
  - Entwicklung & Tests (`flutter analyze`, `flutter test`).
- [ ] Verifikation:
  - `flutter analyze` (0 Issues)
  - `flutter test` (alle Unit- & Widget-Tests grün)
  - `flutter build linux --debug` (Linux-Desktop-Build erfolgreich)
