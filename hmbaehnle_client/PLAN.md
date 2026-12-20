# Umsetzungsplan: Anlagenstatus (`retain`) & gültige MQTT-Discovery-Wildcard

Grundlagen:
- Bug-Beschreibung **„Status der Anlage fehlt“** in [README.adoc](README.adoc)
- Korrektur der ungültigen MQTT-Wildcard `hmbaehnle_+` / Ablösung des breiten Workarounds `$prefix/+/+/+/config` in [hmbaehnle_controller.dart](lib/src/state/hmbaehnle_controller.dart#L277-L283)

> Hinweis: Obwohl dieser Plan im Verzeichnis `hmbaehnle_client/` liegt, betreffen die Änderungen `common/mqtt_protocoll.adoc`, `hmbaehnle_server/` und `hmbaehnle_client/`.

---

## Teil 1: Fehlender Anlagenstatus (`retain = true` für `.../state`)

### Ursache
- In [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc#L27) ist `Status-Topics (.../state): QoS 1, retain = false` festgelegt.
- In [server_bridge.dart](../hmbaehnle_server/lib/src/server_bridge.dart#L186-L193) publiziert `_publishState(...)` daher alle Status-Topics (`layout/power/state`, `layout/emergency_stop/state`, `loco/<addr>/speed|direction|light/state`) mit `retain: false`.
- Startet ein Client (`hmbaehnle_client` oder Home Assistant) nach dem Server oder verbindet sich neu, liefert der Broker keinen aktuellen Zustand aus.
- Sendet der Client bei bereits eingeschalteter Anlage `hmbaehnle/layout/power/set` = `"ON"`, unterdrückt `_publishState` ein erneutes Senden wegen `_lastPublishedStates[topic] == payload`.

### Lösung
- Alle operativen `.../state`-Topics werden künftig mit **`QoS 1, retain = true`** publiziert.
- Befehls-Topics (`.../set`) bleiben strikt bei **`retain = false`**, damit alte Befehle bei Reconnects niemals erneut ausgeführt werden.
- Beim sauberen Server-Stopp (`ServerBridge.stop()`) bleiben die retained `.../state`-Werte stehen; `hmbaehnle/availability` wechselt auf `"offline"` (`retain = true`), sodass `hmbaehnle_client` die Bedienung sperrt und Home Assistant die Entitäten als nicht verfügbar markiert. Beim nächsten Start überschreibt `_syncToMqtt()` alle Status-Topics mit `force: true` und `retain: true`.

---

## Teil 2: Solide MQTT-Discovery-Wildcard (einheitliche `node_id = hmbaehnle`)

### Ursache
- In MQTT 3.1.1 / 5.0 darf das Wildcard-Zeichen `+` **nur ein vollständiges Topic-Segment** zwischen zwei `/` ersetzen.
- Das bisher in [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc#L379), [spec.adoc](docs/spec.adoc#L35) und [hmbaehnle_controller_test.dart](test/hmbaehnle_controller_test.dart#L195) angegebene Muster `<discovery_prefix>/+/hmbaehnle_+/+/config` ist daher **ungültig** (wird von Brokern wörtlich behandelt oder abgelehnt).
- Als schneller Workaround wurde in [hmbaehnle_controller.dart](lib/src/state/hmbaehnle_controller.dart#L281) das sehr breite Muster `$prefix/+/+/+/config` eingesetzt, wodurch der Client auf größeren Brokern unnötig Discovery-Nachrichten fremder Geräte empfängt und verwerfen muss.

### Lösung
Alle Home-Assistant-Discovery-Topics des Servers verwenden einheitlich die `node_id` **`hmbaehnle`**:

| Gerät | Bisheriges Topic | Neues Topic |
| :--- | :--- | :--- |
| Zentrale (Gleisspannung) | `<prefix>/switch/hmbaehnle/power/config` | unverändert |
| Zentrale (Notaus-Button) | `<prefix>/button/hmbaehnle/emergency_stop/config` | unverändert |
| Zentrale (Notaus-Status) | `<prefix>/binary_sensor/hmbaehnle/emergency_stop_state/config` | unverändert |
| Lok `<addr>` (Speed) | `<prefix>/number/hmbaehnle_loco_<addr>/speed/config` | `<prefix>/number/hmbaehnle/loco_<addr>_speed/config` |
| Lok `<addr>` (Direction) | `<prefix>/select/hmbaehnle_loco_<addr>/direction/config` | `<prefix>/select/hmbaehnle/loco_<addr>_direction/config` |
| Lok `<addr>` (Light) | `<prefix>/switch/hmbaehnle_loco_<addr>/light/config` | `<prefix>/switch/hmbaehnle/loco_<addr>_light/config` |

- `unique_id`, `default_entity_id` und `device.identifiers` bleiben unverändert, sodass sich für Home Assistant keine Entity- oder Device-Zuordnungen ändern.
- Der Client abonniert nur noch **eine einzige, standardkonforme Wildcard**:
  `<discovery_prefix>/+/hmbaehnle/+/config` (plus `hmbaehnle/availability`).
- [discovery_parser.dart](lib/src/services/discovery_parser.dart#L194-L196) erkennt die neuen Topics bereits über `uniqueId.endsWith('_$role')` (z. B. `hmbaehnle_loco_3_speed`).
- *Hinweis zur Migration:* Auf einem bereits betriebenen MQTT-Broker sollten einmalig ggf. noch vorhandene alte retained Messages unter `<discovery_prefix>/+/hmbaehnle_loco_<addr>/+/config` gelöscht werden (leerer retained Payload).

---

## Umsetzungsschritte

### 1. Protokoll & Spezifikationen anpassen
- [x] In [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc):
  - `Status-Topics (.../state)` von `retain = false` auf `retain = true` ändern (inkl. der Tabellen-Spalte `Retain` für alle `.../state`-Topics).
  - Die Discovery-Topic-Beispiele für Loks auf `<discovery_prefix>/<component>/hmbaehnle/loco_<address>_<rolle>/config` umstellen.
  - Den Abschnitt „Ablauf im HmBaehnle-Client“ auf die einzige gültige Subscription `<discovery_prefix>/+/hmbaehnle/+/config` (plus `hmbaehnle/availability`) aktualisieren.
- [x] In [hmbaehnle_server/docs/spec.adoc](../hmbaehnle_server/docs/spec.adoc) die `retain`-Angaben für `.../state` auf `retain = true` ändern.
- [x] In [hmbaehnle_client/docs/spec.adoc](docs/spec.adoc) `<discovery_prefix>/+/hmbaehnle_+/+/config` entfernen, sodass nur noch `<discovery_prefix>/+/hmbaehnle/+/config` und `hmbaehnle/availability` stehen.

### 2. Server anpassen (`hmbaehnle_server/`)
- [x] In [server_bridge.dart](../hmbaehnle_server/lib/src/server_bridge.dart) in `_publishState(...)` `mqtt.publish(topic, payload, retain: true);` setzen.
- [x] In [ha_discovery.dart](../hmbaehnle_server/lib/src/ha_discovery.dart) in `buildLocomotive(...)` `nodeId` auf `centralNodeId` (`'hmbaehnle'`) und `objectId` auf `'loco_${addr}_speed'`, `'loco_${addr}_direction'` bzw. `'loco_${addr}_light'` setzen (`unique_id`, `default_entity_id` und `device.identifiers` bleiben unverändert).
- [x] Tests aktualisieren:
  - In [server_bridge_test.dart](../hmbaehnle_server/test/server_bridge_test.dart) prüfen, dass initiale und aktualisierte `.../state`-Nachrichten `retain == true` haben (und `.../set` weiterhin nicht retained ist).
  - In [ha_discovery_test.dart](../hmbaehnle_server/test/ha_discovery_test.dart) die erwarteten Lok-Discovery-Topics auf `ha_custom/<component>/hmbaehnle/loco_<addr>_<rolle>/config` anpassen.

### 3. Client anpassen (`hmbaehnle_client/`)
- [x] In [hmbaehnle_controller.dart](lib/src/state/hmbaehnle_controller.dart#L277-L283) in `_subscribeInitialTopics()` den Workaround `$prefix/+/+/+/config` (inkl. auskommentiertem `hmbaehnle_+`) entfernen, sodass nur noch `$prefix/+/hmbaehnle/+/config` und `_discovery.central.availabilityTopic` abonniert werden.
- [x] Tests aktualisieren / ergänzen:
  - In [hmbaehnle_controller_test.dart](test/hmbaehnle_controller_test.dart#L195) die erwarteten Subscriptions auf `homeassistant/+/hmbaehnle/+/config` und `hmbaehnle/availability` korrigieren.
  - Test ergänzen für das Szenario: Client verbindet sich nach bereits laufendem Server, abonniert nach Discovery die `state_topic`s und verarbeitet direkt eintreffende `power/state = ON` sowie `emergency_stop/state`.
  - In [discovery_parser_test.dart](test/discovery_parser_test.dart) sicherstellen, dass das neue Topic-Format `homeassistant/<component>/hmbaehnle/loco_<addr>_<rolle>/config` vollständig erkannt wird.

### 4. Verifikation & Dokumentation
- [ ] Automatisierte Checks:
  - `dart analyze` und `dart test` in `hmbaehnle_server/`
  - `flutter analyze` und `flutter test` in `hmbaehnle_client/`
- [ ] Manueller End-to-End-Test:
  1. MQTT-Broker und `hmbaehnle_server` (z. B. `--demo`) starten. *(Bei bereits bestehendem Broker ggf. alte retained Topics unter `<prefix>/+/hmbaehnle_loco_*/+/config` vorher leeren.)*
  2. Anlage auf `ON` schalten (z. B. über Client 1 oder `mosquitto_pub`).
  3. `hmbaehnle_client` neu starten → zeigt sofort `Anlage: EIN`, korrekten Notaus-Status sowie alle Loks mit aktuellem Zustand.
  4. `hmbaehnle_server` stoppen und `hmbaehnle_client` neu starten → `Server: Offline`, Bedienelemente gesperrt.
  5. Testweise eine fremde Discovery-Nachricht unter `<prefix>/switch/fremd/test/config` publizieren → wird vom Client gar nicht erst empfangen.
- [x] Nach erfolgreicher Behebung den Bug-Abschnitt **„Status der Anlage fehlt“** in [README.adoc](README.adoc) entfernen (und `mosquitto_pub`-Migrationshinweis ergänzen).

---

## Entscheidungen

1. **Client-Zustand vor erstem Status:** Minimaler Fix (kein zusätzlicher Zustand „unbekannt“).
2. **Alte retained Discovery-Topics:** Beispielhafter `mosquitto_pub`-Befehl zum einmaligen Entfernen in [README.adoc](README.adoc) aufgenommen.
