# Umsetzungsplan: Android IPv6-Auflösung („Fallback on Failure“) (`hmbaehnle_client`)

Hintergrund, Fehleranalyse und Randfälle sind in [android_ipv6_resolution.adoc](docs/android_ipv6_resolution.adoc) dokumentiert.

## Ziel

1. Wenn die normale MQTT-Verbindung auf IO-Plattformen (Android/Linux) an der Namensauflösung oder Erreichbarkeit scheitert, automatisch explizit über `InternetAddressType.IPv6` auflösen und erneut verbinden („Fallback on Failure“).
2. IPv6-Literale in WebSocket-URIs korrekt in eckige Klammern (`[...]`) setzen (RFC 3986).
3. Beim IPv6-Fallback sowohl **TLS über TCP** (`useTls: true`) als auch **WebSockets** (`ws://` und `wss://`) mit korrektem SNI, Zertifikatsprüfung gegen den ursprünglichen Hostnamen und HTTP-`Host`-Header unterstützen (ohne `onBadCertificate` zu missbrauchen).
4. Bei Auto-Reconnect nach einem Fallback keine veraltete IPv6-Adresse dauerhaft zwischenspeichern.

---

## Betroffene Dateien

- [pubspec.yaml](pubspec.yaml) – `event_bus: ^2.0.1` (bereits transitiv über `mqtt_client` vorhanden) direkt deklariert für `TargetMqttServerClient` (`depend_on_referenced_packages`)
- [mqtt_ipv6_connections.dart](lib/src/services/mqtt_ipv6_connections.dart) *(neu)* – Host-Normalisierung (`normalizeBrokerHost` inkl. Zone-ID-Handling nach RFC 6874) sowie `TargetMqttServerClient` mit eigenem `_TargetConnectionHandler` und Verbindungen für:
  - Plain TCP (`Socket.connect(target, port)`)
  - TLS über TCP (`Socket.connect(target, port)` → `SecureSocket.secure(socket, host: originalHost)`)
  - WebSocket `ws://` / `wss://` (über `HttpClient.connectionFactory` mit `Socket.startConnect(target, port)` und `SecureSocket.secure(socket, host: uri.host)` — kein manueller HTTP/1.1-Handshake-Parser nötig)
- [mqtt_transport_io.dart](lib/src/services/mqtt_transport_io.dart) – `FallbackMqttGateway` mit „Fallback on Failure“, geklammerten IPv6-WebSocket-URIs und Re-Resolution bei Verbindungsabbruch im Fallback-Modus
- [mqtt_client_adapter.dart](lib/src/services/mqtt_client_adapter.dart) – optionaler Parameter `enableAutoReconnect` (Standard `true`), damit `FallbackMqttGateway` im Fallback-Modus die Wiederverbindung selbst steuern kann
- [mqtt_transport_io_test.dart](test/mqtt_transport_io_test.dart) *(neu)* – Unit-Tests und IPv6-Loopback-Tests (`::1`) für TCP, TLS, `ws://`, `wss://` und Reconnect

*(Unverändert bleiben `HmBaehnleController`, Web-Transport und die UI.)*

---

## Umsetzungsschritte

### 1. Host-Normalisierung & WebSocket-URI-Fix
- [x] Hilfsfunktion `normalizeBrokerHost` in [mqtt_ipv6_connections.dart](lib/src/services/mqtt_ipv6_connections.dart) implementiert:
  - Whitespace trimmen und umschließende `[` / `]` bei IPv6-Literalen entfernen.
  - Per `InternetAddress.tryParse(...)` IPv4- und IPv6-Literale inkl. Zone-ID (`fe80::1%wlan0`) erkennen.
- [x] WebSocket-URI-Aufbau in `mqtt_transport_io.dart` über `NormalizedBrokerHost.buildWebSocketUri(...)` korrigiert:
  - IPv6-Literale werden immer als `[$host]` formatiert; Zone-Trenner `%` als `%25` (RFC 6874).
- [x] Unit-Tests für Normalisierung und URI-Formatierung (Hostname, IPv4, IPv6 mit/ohne Klammern, scoped Link-Local-IPv6) ergänzt.

### 2. Eigene IO-Verbindungsklassen für getrenntes `target` / `originalHost`
- [x] `TargetMqttServerClient` (erweitert `MqttClient`) und `_TargetConnectionHandler` (erweitert `SynchronousMqttServerConnectionHandler`) in [mqtt_ipv6_connections.dart](lib/src/services/mqtt_ipv6_connections.dart) implementiert.
- [x] **Plain TCP:** `_TargetNormalConnection` mit `Socket.connect(targetAddress, port, timeout: ...)`, Socket-Options und `connectionTimeout`.
- [x] **TLS über TCP (`useTls: true`):** `_TargetSecureConnection` mit `Socket.connect(targetAddress, port)` gefolgt von `SecureSocket.secure(rawSocket, host: tlsHostname, ...)`, inkl. Zerstörung des Sockets bei Handshake-Fehler oder Timeout.
- [x] **WebSocket (`ws://` / `wss://`):** `_TargetWsConnection` nutzt `HttpClient.connectionFactory` mit `Socket.startConnect(targetAddress, port)` (und bei `wss://` `SecureSocket.secure(socket, host: uri.host, ...)`). Dadurch bleiben HTTP-`Host`-Header, TLS-SNI, Zertifikatsprüfung und `WebSocket.connect` (inkl. Upgrade-Prüfung) standardkonform erhalten — ganz ohne eigenen HTTP/1.1-Parser oder globale Zustandsvariablen.
- [x] Timeouts (`connectionTimeout = 10000`) auf alle drei Transportarten angewendet.

### 3. „Fallback on Failure“ im IO-Gateway umsetzen
- [x] `FallbackMqttGateway` in [mqtt_transport_io.dart](lib/src/services/mqtt_transport_io.dart) mit injizierbarer `lookupIpv6`-Funktion und Client-Fabriken umgesetzt:
  1. Erster Verbindungsversuch über den normalen Hostnamen (`enableAutoReconnect: true`).
  2. Nur bei `SocketException` / `NoConnectionException` und Nicht-IP-Literal: explizite Auflösung via `InternetAddress.lookup(host, type: InternetAddressType.IPv6)`.
  3. Sequenzieller Versuch aller zurückgegebenen IPv6-Adressen über `TargetMqttServerClient` (mit `originalHost` und `enableAutoReconnect: false`).
  4. Fehler werden bei leerer Auflösung oder vollständigem Fehlschlag sauber über `lastError` und Exception weitergereicht.
- [x] Keine unnötige DNS-Abfrage bei manueller Eingabe von IP-Literalen oder Nicht-Netzwerkfehlern (z. B. `HandshakeException`).
- [x] Session-ID-Zähler stellt sicher, dass `disconnect()` / `dispose()` laufende Fallback-Versuche und Reconnect-Timer sauber abbrechen.

### 4. Auto-Reconnect ohne veraltete IPv6-Adresse
- [x] Im Fallback-Modus ist `mqtt_client`'s `autoReconnect` deaktiviert; bei unerwartetem Verbindungsabbruch meldet `FallbackMqttGateway` `BrokerConnectionState.reconnecting`, wartet `reconnectDelay` (Standard `3 s`) und durchläuft die vollständige Auflösung inkl. Fallback erneut.
- [x] `HmBaehnleController` abonniert beim Wechsel `reconnecting` → `connected` automatisch alle aktiven Topics erneut.
- [x] Bei normaler (Nicht-Fallback-)Verbindung bleibt das bisherige `autoReconnect`-Verhalten unverändert.

### 5. Tests & Verifikation
- [x] Unit- und IPv6-Loopback-Tests (`::1`) in [mqtt_transport_io_test.dart](test/mqtt_transport_io_test.dart) erstellt und bestanden (9/9):
  - Host-Normalisierung und IPv6-Klammerung (inkl. `%zone` → `%25zone`)
  - Fallback auf zweiten IPv6-Kandidaten
  - Kein Fallback bei IP-Literalen und bei `HandshakeException`
  - Re-Resolution bei unerwartetem Verbindungsabbruch im Fallback-Modus
  - TLS über `::1`: gültiges Zertifikat für `originalHost` akzeptiert, falscher Hostname abgelehnt
  - `ws://` über `::1`: HTTP-`Host`-Header bleibt `<originalHost>:<port>`
  - `wss://` über `::1`: HTTP-`Host`-Header und Zertifikatsprüfung gegen `originalHost` (positiv & negativ)
- [x] `flutter analyze`: **0 Probleme**
- [x] `flutter test`: Alle Unit-Tests (26/26 inkl. `mqtt_transport_io_test.dart`) und 11/12 Widget-Test-Schritte bestanden.
  - *Bereits vorher bestehendes Problem (unabhängig von dieser Änderung):* `test/widgets/main_screen_shortcuts_test.dart` („handles +, -, numpad keys, and space for emergency stop“) lief bereits vor Beginn der Änderung im Timeout (wahrscheinlich ein bestehender Widget-Test-Hänger).
- [ ] Manueller Test:
  - Auf **Android** im betroffenen IPv6-only-Szenario (`ping` schlägt fehl, `ping6` funktioniert): TCP, TLS und WebSocket (`ws://` / `wss://`) testen, inklusive manueller IPv6-Adresse und Reconnect nach kurzem Netzwerkwechsel.
  - Auf **Linux-Desktop** prüfen, dass bestehende IPv4-/Hostname-Verbindungen ohne Regressionsverhalten und ohne Verzögerung funktionieren.
