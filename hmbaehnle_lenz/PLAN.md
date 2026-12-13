# Implementierungsplan: `hmbaehnle_lenz`

Grundlage: [spec.adoc](docs/spec.adoc)

## Ziel & Rahmenbedingungen

* Reine Dart-Library (`hmbaehnle_lenz`) ohne Abhängigkeiten zu Flutter oder MQTT.
* Kapselt die TCP-Kommunikation mit der **Lenz LZV200** über das **Lenz 23151 LAN/USB-Interface** (Standardport `5550`) per XpressNet.
* Da aktuell noch kein separater XpressNet-Simulator existiert, wird jede Protokollebene über deterministische Unit-Tests sowie lokale `ServerSocket`-Loopback-Tests abgesichert.

---

## Vorgesehene Dateistruktur

```text
hmbaehnle_lenz/
├── pubspec.yaml
├── analysis_options.yaml
├── docs/
│   └── spec.adoc
├── PLAN.md
├── lib/
│   ├── hmbaehnle_lenz.dart             # Öffentliche Exports
│   └── src/
│       ├── models.dart                 # LocoDirection, SpeedSteps, CentralState, LocoState, Exceptions
│       ├── lenz_central.dart           # Abstraktes Interface LenzCentral
│       ├── lenz_frame_codec.dart       # 0xFF 0xFE / 0xFF 0xFD Framing & Streaming-Parser
│       ├── xpressnet_codec.dart        # Adress-, Speed-, F0-, Zentralbefehle & Antwort-/Broadcast-Parser
│       └── lenz_tcp_client.dart        # Socket-Verbindung, Command-Queue, Keep-Alive, Reconnect
└── test/
    ├── lenz_frame_codec_test.dart
    ├── xpressnet_codec_test.dart
    └── lenz_tcp_client_test.dart
```

---

## Arbeitsschritte

### 1. Paket-Setup
* `pubspec.yaml` anlegen:
  * Name: `hmbaehnle_lenz`
  * SDK-Constraint passend zur lokalen Umgebung (`^3.5.0` bzw. kompatibel mit Dart `3.14.3`)
  * `dev_dependencies`: `lints`, `test`
  * Keine externen Runtime-Dependencies (`dart:async`, `dart:io`, `dart:typed_data` genügen).
* `analysis_options.yaml` mit `package:lints/recommended.yaml` anlegen.

### 2. Datenmodelle & Fehlerklassen (`lib/src/models.dart`)
* `enum LocoDirection { forward, reverse }`
* `enum SpeedSteps { steps14(14), steps28(28), steps128(126) }` (inkl. `maxStep`-Getter)
* `class CentralState` (`connected`, `trackPowerOn`, `emergencyStop`, `copyWith`, Wertgleichheit/`toString`)
* `class LocoState` (`address`, `speedStep`, `speedSteps`, `direction`, `lightOn`, `functionsGroup1`, `busyByOtherThrottle`, `copyWith`, Wertgleichheit/`toString`)
* Exception-Typen:
  * `LenzException` (Basisklasse)
  * `LenzConnectionException` (nicht verbunden / Verbindungsabbruch)
  * `LenzTimeoutException` (Interface antwortet nicht innerhalb des Timeouts)
  * `LenzProtocolException` (unerwartete oder fehlerhafte Interface-Antwort, z. B. `0x01 0x01..0x03`)

### 3. Lenz-23151-Framing & Streaming-Parser (`lib/src/lenz_frame_codec.dart`)
* **Encoder (`encodeFrame`):**
  * Berechnet das XOR-Prüfsummenbyte über das XpressNet-Paket (ohne Header-Präfix) und hängt es an.
  * Stellt `[0xFF, 0xFE]` voran.
* **Streaming-Decoder (`LenzFrameDecoder`):**
  * Verarbeitet beliebige TCP-Byte-Chunks (auch fragmentierte Pakete, mehrere Pakete in einem Chunk oder Störbytes vor dem Frame-Start).
  * Erkennt Frame-Starts `0xFF 0xFD` (Standard vom 23151) und tolerant auch `0xFF 0xFE`.
  * Ermittelt die XpressNet-Paketlänge aus dem unteren Nibble des ersten XpressNet-Bytes (`(header & 0x0F) + 2`, d. h. Header + `N` Datenbytes + `1` XOR-Byte).
  * Prüft XOR-Checksumme; verwirft fehlerhafte Pakete mit optionalem Log-Callback und resynchronisiert auf den nächsten gültigen Frame.

### 4. XpressNet-Protokoll-Codec (`lib/src/xpressnet_codec.dart`)
* **Adress-Hilfsfunktionen:**
  * Validiert Adresse `1..9999`.
  * `1..99` -> `(0x00, address)`
  * `100..9999` -> `(0xC0 | ((address >> 8) & 0x3F), address & 0xFF)`
* **Command-Encoder (ohne `0xFF 0xFE` / ohne XOR):**
  * `encodeTrackPower(bool on)` -> `[0x21, 0x81]` bzw. `[0x21, 0x80]`
  * `encodeEmergencyStop()` -> `[0x80]` (ergibt mit XOR `[0x80, 0x80]`)
  * `encodeQueryCentralStatus()` -> `[0x21, 0x24]`
  * `encodeQueryLocoInfo(int address)` -> `[0xE3, 0x00, AH, AL]`
  * `encodeLocoSpeed(int address, int step, LocoDirection direction, SpeedSteps speedSteps)`:
    * Clamping / Validierung auf `0..speedSteps.maxStep`
    * **14 Fahrstufen (`0xE4 0x10`):** `0` -> `0x00`; `1..14` -> `step + 1` (`0x02..0x0F`); Bit 7 für `forward` (`0x80`)
    * **28 Fahrstufen (`0xE4 0x12`):** `0` -> `0x00`; `1..28` -> `v = step + 3`, `((v & 0x01) << 4) | (v >> 1)`; Bit 7 für `forward` (`0x80`)
    * **128 Fahrstufen (`0xE4 0x13`):** `0` -> `0x00`; `1..126` -> `step + 1` (`0x02..0x7F`); Bit 7 für `forward` (`0x80`)
  * `encodeLocoFunctionsGroup1(int address, int group1Bits)` -> `[0xE4, 0x20, AH, AL, group1Bits & 0x1F]`
* **Antwort- & Broadcast-Decoder (`decodeMessage(Uint8List packet)`):**
  * Interface-Status (`0x01 <code_>`): `0x04` = Command OK, `0x01` = PC->23151 Timeout, `0x02` = 23151->Zentrale Timeout, `0x03` = unbekannter Fehler, `0x05` = Interface nicht mehr adressiert, `0x06` = Pufferüberlauf, `0x0A` = Zentrale hat Befehl nicht akzeptiert.
  * Zentral-Broadcasts:
    * `0x61 0x00`: Track Power Off
    * `0x61 0x01`: Normal Operation (Track Power On, kein Nothalt)
    * `0x81 0x00`: Emergency Stop aktiv
  * Zentralstatus-Antwort (`0x62 0x22 <status>`): Bit 0 = Emergency Stop, Bit 1 = Track Power Off.
  * Lok-Info-Antwort (`0xE4 <info> <speed> <f0_f4> <f5_f12>`): Dekodiert `busy`, `SpeedSteps`, `direction`, `speedStep` (alle Modi: 14, 27, 28, 128), `lightOn` (`f0_f4 & 0x10 != 0`) und `functionsGroup1` (`f0_f4 & 0x1F`).
  * Handregler-Übernahme (`0xE3 0x40 AH AL`): Dekodiert übernommene Lok-Adresse.

### 5. Abstrakte Schnittstelle (`lib/src/lenz_central.dart`)
* Definiert `abstract interface class LenzCentral` gemäß `docs/spec.adoc` (inkl. `currentCentralState`, `cachedLocoState(int address)`, `centralStateStream`, `locoStateStream` sowie aller Steuer- und Abfragemethoden).
* Ermöglicht es `hmbaehnle_server`, ohne Code-Änderungen zwischen `LenzTcpClient` und `DemoLenzCentral` umzuschalten.

### 6. TCP-Client, Command-Queue, Keep-Alive & Reconnect (`lib/src/lenz_tcp_client.dart`)
* **Konfiguration (`LenzTcpConfig`):**
  * `host`, `port` (Default `5550`)
  * `commandTimeout` (Default `5s`)
  * `keepAliveInterval` (Default `12s`)
  * `autoReconnect` (Default `true`), `reconnectMinDelay` (`1s`), `reconnectMaxDelay` (`30s`)
  * Optionaler `onLog`-Callback für Diagnosemeldungen.
* **Serialisierte Command-Queue (wichtig für Lenz 23151):**
  * Das 23151-Interface verarbeitet jeweils nur eine aktive Anfrage gleichzeitig.
  * Jeder Befehl wird in eine FIFO-Queue eingereiht, gesendet und auf die zugehörige Antwort gewartet:
    * Steuerbefehle (`setTrackPower`, `emergencyStop`, `setLocoSpeed`, `setLocoLight`) warten auf `0x01 0x04` (oder passenden Broadcast/Fehlercode) bzw. Timeout.
    * Abfragen (`queryCentralStatus`, `queryLocoInfo`) warten auf `0x62 0x22` bzw. `0xE4` (oder Fehlercode) bzw. Timeout.
* **Zustands-Cache & Konsistenz:**
  * Hält den letzten bekannten `CentralState` und pro Lokadresse einen `LocoState`-Cache.
  * Beim Setzen von `F0` (`setLocoLight`) bleiben die Bits `F1..F4` aus `functionsGroup1` erhalten; falls die Lok noch nicht im Cache ist, wird optional vorab `queryLocoInfo` ausgeführt.
  * Bei `setLocoSpeed` und `setLocoLight` wird nach Bestätigung (`0x01 0x04`) der aktualisierte `LocoState` auf `locoStateStream` emittiert.
  * Bei `0xE3 0x40` (Handregler-Übernahme) wird automatisch `queryLocoInfo(address)` in die Queue eingereiht, damit der Zustand synchron bleibt (oder ein Throttle-Debounce genutzt).
* **Keep-Alive & Reconnect:**
  * Keep-Alive-Timer sendet bei Inaktivität `queryCentralStatus()` (`0x21 0x24`), um den Interface-Slot offen zu halten.
  * Bei unerwartetem Socket-Abbruch: offene Requests mit `LenzConnectionException` beenden, `CentralState(connected: false)` emittieren und (wenn `autoReconnect == true`) mit exponentiellem Backoff neu verbinden und anschließend `queryCentralStatus()` ausführen.

### 7. Tests & Verifikation (`test/`)
* **`test/lenz_frame_codec_test.dart`:**
  * XOR-Berechnung & Framing (`0xFF 0xFE` / `0xFF 0xFD`)
  * Fragmentierte TCP-Pakete (byteweise Anlieferung), mehrere Frames in einem Buffer, ungültige Checksumme + Resynchronisation
* **`test/xpressnet_codec_test.dart`:**
  * Kurze und lange DCC-Adressen (`1`, `99`, `100`, `127`, `128`, `9999`)
  * Roundtrip-Encoding/Decoding für `14`, `28` und `128` Fahrstufen (`0`, `1`, Zwischenwerte, `max`, `forward`/`reverse`)
  * Gleisspannung, Nothalt, Zentralstatus-Bits, `F0` mit Erhalt von `F1..F4`, Handregler-Übernahme `0xE3 0x40`
* **`test/lenz_tcp_client_test.dart` (mit echtem Loopback-`ServerSocket`):**
  * Verbindungsaufbau + sauberes `disconnect()`
  * Serialisierung paralleler Aufrufe über die Command-Queue (Befehl 2 wird erst nach `0x01 0x04` von Befehl 1 gesendet)
  * `setLocoLight` erhält `F1..F4` nach `queryLocoInfo`
  * Spontane Broadcasts (`0x61 0x00`, `0x61 0x01`, `0x81 0x00`) aktualisieren `centralStateStream`
  * Handregler-Übernahme (`0xE3 0x40`) stößt automatische Nachabfrage (`0xE3 0x00`) an
  * Timeout-Verhalten (`LenzTimeoutException`) und Auto-Reconnect nach Verbindungsabbruch
* **Abschlussprüfung:** `dart analyze` (0 Warnings/Errors) und `dart test` (alle Tests grün).
