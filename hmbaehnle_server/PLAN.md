# Implementierungsplan: `hmbaehnle_server`

Grundlagen: [spec.adoc](docs/spec.adoc) und [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc)

Dieser Plan ist als abhakbare Checkliste aufgebaut (`- [ ]` -> `- [x]`).

---

## Vorgesehene Dateistruktur

```text
hmbaehnle_server/
├── pubspec.yaml
├── analysis_options.yaml
├── hmbaehnle.example.yaml
├── docs/
│   └── spec.adoc
├── PLAN.md
├── bin/
│   └── hmbaehnle_server.dart              # CLI-Einstiegspunkt & Signal-Handling
├── lib/
│   ├── hmbaehnle_server.dart              # Öffentliche Exports
│   └── src/
│       ├── cli_options.dart               # Argument-Parsing (-C/--config-file, --demo, -v, -h)
│       ├── config.dart                    # YAML-Loader & Validierung
│       ├── demo_lenz_central.dart         # DemoLenzCentral implements LenzCentral
│       ├── mqtt_topics.dart               # Topic-Generator (base_topic & discovery_prefix)
│       ├── ha_discovery.dart              # Home-Assistant-MQTT-Discovery JSON-Builder
│       ├── mqtt_gateway.dart              # Abstraktes MqttGateway + mqtt_client-Implementierung
│       └── server_bridge.dart             # Kernlogik: Startsequenz, Sync Lenz <-> MQTT, Shutdown
└── test/
    ├── cli_options_test.dart
    ├── config_test.dart
    ├── demo_lenz_central_test.dart
    ├── ha_discovery_test.dart
    └── server_bridge_test.dart
```

---

## Checkliste

### 1. Paket-Setup
- [x] `pubspec.yaml` anlegen (`name: hmbaehnle_server`, `sdk: ^3.5.0`, Pfad-Abhängigkeit `hmbaehnle_lenz: path: ../hmbaehnle_lenz`, Runtime-Dependencies `args`, `yaml`, `mqtt_client`, Dev-Dependencies `lints`, `test`, Executable `hmbaehnle_server`).
- [x] `analysis_options.yaml` mit `include: package:lints/recommended.yaml` anlegen.
- [x] `dart pub get` ausführen und Paketauflösung prüfen.

### 2. CLI-Argumente (`lib/src/cli_options.dart`)
- [x] Optionen definieren:
  - `--config-file` / `-C` (Default: `hmbaehnle.yaml`)
  - `--demo` (Flag, Default: `false`)
  - `--verbose` / `-v` (Flag, Default: `false`)
  - `--help` / `-h` (Flag)
- [x] `CliOptions.parse(List<String> args)` inkl. Usage-Text und sauberer Fehlerbehandlung (`FormatException` -> verständliche Meldung auf `stderr`, Exit-Code `64` / `!= 0`).

### 3. YAML-Konfiguration (`lib/src/config.dart` & `hmbaehnle.example.yaml`)
- [x] Datenmodelle `ServerConfig`, `LenzConfig`, `MqttConfig`, `LocoConfig` anlegen (`LocoConfig.speedSteps` gemappt auf `SpeedSteps` aus `hmbaehnle_lenz`).
- [x] YAML-Parser (`ServerConfig.fromYamlString` & `ServerConfig.fromFile`) implementieren.
- [x] Validierungsregeln umsetzen:
  - `mqtt.host` immer Pflicht (nicht leer).
  - `lenz.host` Pflicht, sofern `!demoMode`; `lenz.port` Default `5550` (`1..65535`).
  - `mqtt.port` Default `1883` (`1..65535`), `discovery_prefix` Default `"homeassistant"`, `base_topic` Default `"hmbaehnle"`, `client_id` Default `"hmbaehnle_server"`, `tls` Default `false`.
  - `locomotives` darf nicht leer sein; jede `address` (`1..9999`) und jeder `name` (nicht leer) müssen eindeutig sein.
  - `speed_steps` erlaubt nur `14`, `28` oder `128` (Default `14`).
  - Klare `ConfigException` bei fehlender Datei oder Validierungsfehlern.
- [x] `hmbaehnle.example.yaml` als Vorlage anlegen.

### 4. Demo-Backend (`lib/src/demo_lenz_central.dart`)
- [x] `DemoLenzCentral implements LenzCentral` umsetzen:
  - Initialisiert `CentralState(connected: true, trackPowerOn: true, emergencyStop: false)` nach `connect()`.
  - Verwaltet In-Memory-Lokzustände für konfigurierte Loks (Default: `speedStep = 0`, `direction = LocoDirection.forward`, `lightOn = false`).
  - Implementiert `setTrackPower`, `emergencyStop` (setzt alle gecachten Loks auf `speedStep = 0`, erhält Richtung & Licht), `queryCentralStatus`, `queryLocoInfo`, `setLocoSpeed`, `setLocoLight` und emittiert Änderungen über `centralStateStream` / `locoStateStream`.

### 5. MQTT-Topics & Home-Assistant-Discovery (`lib/src/mqtt_topics.dart`, `lib/src/ha_discovery.dart`)
- [x] `MqttTopics(baseTopic, discoveryPrefix)` implementieren:
  - Availability: `<base>/availability`
  - Layout: `<base>/layout/power/{state,set}`, `<base>/layout/emergency_stop/{state,set}`
  - Lok: `<base>/loco/<addr>/{speed,direction,light}/{state,set}`
  - Discovery: `<discovery>/<component>/<node_id>/<object_id>/config`
- [x] `HaDiscoveryBuilder` für alle Payloads gemäß `common/mqtt_protocoll.adoc` umsetzen:
  - Zentrale (`hmbaehnle_central`): `power` (`switch`), `emergency_stop` (`button`), `emergency_stop_state` (`binary_sensor`).
  - Pro Lok (`hmbaehnle_loco_<addr>`): `speed` (`number` mit `min: -maxStep`, `max: maxStep`, `step: 1`), `direction` (`select` `["forward", "reverse"]`), `light` (`switch`), inkl. `via_device: "hmbaehnle_central"` und `device.manufacturer: "HmBaehnle"`.

### 6. MQTT-Gateway (`lib/src/mqtt_gateway.dart`)
- [x] Abstraktes Interface `MqttGateway` definieren (`connect`, `disconnect`, `publish`, `subscribe`, `messages` Stream, `connectionEvents`) – ermöglicht testbaren In-Memory-Mock ohne externen Broker.
- [x] `MqttClientGateway implements MqttGateway` auf Basis von `package:mqtt_client` (`MqttServerClient`) implementieren:
  - LWT auf `<base>/availability` mit Payload `"offline"`, `retain = true`, `QoS 1` vor `connect()` setzen.
  - Optionale `username`/`password` und `tls` (`secure = true`) unterstützen.
  - `QoS 1` beim Publizieren (`retain` pro Aufruf steuerbar) und Abonnieren.
  - Auto-Reconnect-Handling inkl. erneuter Subscription und `"online"`-Availability.

### 7. Server-Bridge (`lib/src/server_bridge.dart`)
- [x] Startsequenz implementieren:
  1. `LenzCentral.connect()` aufrufen; im Normalbetrieb `queryCentralStatus()` und für jede Lok `queryLocoInfo(addr, speedSteps: ...)` ausführen (bei Fehler pro Lok sauber loggen und Default-Zustand beibehalten).
  2. `MqttGateway.connect()` ausführen.
  3. `<base>/availability` = `"online"` (`retain = true`) publizieren.
  4. Alle Discovery-Payloads (`retain = true`) publizieren.
  5. Aktuelle `.../state`-Topics für Anlage und alle Loks (`retain = false`) publizieren.
  6. Alle `.../set`-Topics abonnieren (`QoS 1`).
- [x] Eingehende MQTT-Befehle verarbeiten:
  - `layout/power/set`: `"ON"` / `"OFF"` -> `setTrackPower(true/false)`.
  - `layout/emergency_stop/set`: `"PRESS"` -> `emergencyStop()`.
  - `loco/<addr>/speed/set`: Integer parsen, auf `[-maxStep, +maxStep]` clampen; `> 0` -> `forward`, `< 0` -> `reverse`, `0` -> bisherige Richtung beibehalten; an `setLocoSpeed` senden.
  - `loco/<addr>/direction/set`: `"forward"` / `"reverse"` -> aktuelle Fahrstufe mit neuer Richtung an `setLocoSpeed` senden (wechselt bei `0` die Lichtrichtung, dreht bei `!= 0` das Vorzeichen um).
  - `loco/<addr>/light/set`: `"ON"` / `"OFF"` -> `setLocoLight`.
  - Unbekannte Topics oder ungültige Payloads verwerfen und im Log warnen (kein Absturz).
- [x] Ausgehende Lenz-Events synchronisieren:
  - `centralStateStream` -> geänderte `layout/power/state` und `layout/emergency_stop/state` (`retain = false`, mit Deduplizierung).
  - `locoStateStream` -> geänderte `speed/state` (vorzeichenbehaftet gemäß `direction`), `direction/state` und `light/state` für konfigurierte Loks (`retain = false`, mit Deduplizierung).
- [x] Sauberes `stop()` implementieren:
  - `<base>/availability` = `"offline"` (`retain = true`) publizieren.
  - `MqttGateway.disconnect()` und `LenzCentral.disconnect()` aufrufen.

### 8. CLI-Einstiegspunkt (`bin/hmbaehnle_server.dart`) & Exports (`lib/hmbaehnle_server.dart`)
- [x] `bin/hmbaehnle_server.dart`: Argumente parsen, Config laden, je nach `--demo` `DemoLenzCentral` oder `LenzTcpClient` instanziieren, `ServerBridge` starten, auf `SIGINT`/`SIGTERM` warten und geordnet herunterfahren.
- [x] Fehlerbehandlung beim Start (fehlende Config, ungültiges YAML, fehlgeschlagener Initial-Connect) mit sauberer `stderr`-Ausgabe und Exit-Code `!= 0`.
- [x] `lib/hmbaehnle_server.dart` mit allen relevanten öffentlichen Exports erstellen.

### 9. Tests, Dokumentation & Abnahme
- [x] `test/cli_options_test.dart`: `-C`, `--config-file`, `--demo`, `--verbose`, `--help`, ungültige Flags.
- [x] `test/config_test.dart`: vollständige Config, Defaults, `--demo` ohne `lenz.host`, fehlendes `mqtt.host`, doppelte Adressen/Namen, ungültige `speed_steps`, fehlende Datei.
- [x] `test/demo_lenz_central_test.dart`: Initialwerte, `setTrackPower`, `emergencyStop` (Speed -> 0, Richtung/Licht bleiben), `setLocoSpeed`, `setLocoLight` (Erhalt von `F1..F4`).
- [x] `test/ha_discovery_test.dart`: JSON-Struktur für Zentrale & Loks (`min`/`max` für 14/28/128, `via_device`, `manufacturer`, `availability`).
- [x] `test/server_bridge_test.dart` (mit `DemoLenzCentral` + In-Memory-`FakeMqttGateway`):
  - Startsequenz (Availability `online`, Discovery-Topics, Initial-States, `.../set`-Subscriptions)
  - `speed/set` (positiv, negativ, `0` erhält Richtung, Clamping außerhalb `[-max, +max]`)
  - `direction/set` bei `speed == 0` und `speed != 0`
  - `light/set` (`ON`/`OFF`)
  - `emergency_stop/set` (`PRESS` setzt alle Loks auf `0`, behält Richtung/Licht; anschließender Fahrbefehl setzt `emergency_stop/state` zurück auf `OFF`)
  - `power/set` (`ON`/`OFF`)
  - Sauberes `stop()` publiziert `availability = offline`
- [x] `README.adoc` in `hmbaehnle_server/` mit CLI-Aufruf, Beispiel-`hmbaehnle.yaml` und Testbefehlen erstellen.
- [x] Verifikation: `dart analyze` (0 Issues) und `dart test --reporter expanded` (alle Tests grün).
