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

---

## Teil 3: Veraltete Loks nach Änderung von `hmbaehnle.yaml` entfernen

### Ursache / Problemstellung
- Durch `retain = true` bleiben Discovery-Messages (`<prefix>/<component>/hmbaehnle/loco_<addr>_<rolle>/config`) und Status-Messages (`<base>/loco/<addr>/speed|direction|light/state`) im MQTT-Broker erhalten, auch wenn eine Lok aus `hmbaehnle.yaml` entfernt und der Server neu gestartet wird.
- **`hmbaehnle_server`** kennt beim Start derzeit nicht, welche Loks *vorher* auf dem Broker retained lagen, und löscht deren Topics daher nicht.
- **Home Assistant** entfernt eine Entität bzw. ein Gerät automatisch, sobald auf dem zugehörigen `.../config`-Topic eine **leere Payload (`""`) mit `retain = true`** eingeht.
- **`hmbaehnle_client`** ignoriert leere Discovery-Payloads aktuell stillschweigend in [discovery_parser.dart](lib/src/services/discovery_parser.dart#L45-L48) und bietet weder `unsubscribe(...)` noch das Entfernen von Loks/Entitäten aus `_locomotives`, `_locoStates` und `_subscribedTopics`.

> Hinweis: Die Passage **„Entfernen einer Lok“** (Mülleimer-Button im Client) wurde aus [README.adoc](README.adoc) entfernt, da Loks über `hmbaehnle.yaml` + Server-Neustart verwaltet werden.

### Empfohlenes Vorgehen: Broker-Abgleich beim Server-Start (ohne lokale Zustandsdatei)

Da alle Discovery-Topics die einheitliche `node_id = hmbaehnle` nutzen und alle Lok-Status unter `<base>/loco/<addr>/+/state` liegen, kann der Server den bisherigen Broker-Stand direkt beim Verbindungsaufbau abgleichen:

1. **Start-/Reconnect-Reihenfolge in `ServerBridge._syncToMqtt()`:**
   1. `availability = "online"` (`retain: true`) publizieren.
   2. Ziel-Sets aus der aktuellen `config.locomotives` bilden:
      - `expectedDiscoveryTopics`: alle Topics aus `_discoveryBuilder.buildAll(config.locomotives)`
      - `expectedStateTopics`: alle aktuellen `layout/*`- und `loco/<addr>/*`-State-Topics
   3. Temporär abonnieren (bevor die neuen Discovery-/State-Nachrichten gesendet werden):
      - `<discoveryPrefix>/+/hmbaehnle/+/config`
      - `<baseTopic>/loco/+/+/state`
   4. Während eines kurzen Sammelfensters (z. B. `SUBACK` abwarten, dann kurzes Idle-Timeout von ~250–500 ms nach der letzten Nachricht, da MQTT 3.1.1 keinen expliziten End-of-Retained-Marker besitzt) alle empfangenen **retained** Topics einsammeln.
   5. Temporäre Subscriptions per `unsubscribe(...)` wieder kündigen.
   6. Jedes eingesammelte retained Topic, das **nicht** in `expectedDiscoveryTopics` bzw. `expectedStateTopics` enthalten ist, mit **leerer Payload `""` und `retain: true`** löschen.
   7. Erst danach die aktuellen Discovery-Messages (`retain: true`), die aktuellen `.../state`-Werte (`force: true, retain: true`) und die `.../set`-Subscriptions ausführen.

   - Funktioniert auch nach Adressänderung einer Lok (alte Adresse wird entfernt, neue publiziert), nach Löschen lokaler Dateien oder beim Umzug auf einen anderen Host.
   - Kein Risiko, eigene neue Nachrichten versehentlich zu löschen, da zuerst aufgeräumt und `unsubscribe`d wird.
   - *Hinweis:* Alte Topics aus der Zeit vor `node_id = hmbaehnle` (`.../hmbaehnle_loco_<addr>/...`) werden bewusst nicht per breitem Wildcard gescannt, sondern einmalig gemäß Migrationshinweis in [README.adoc](README.adoc) bereinigt.

### Erforderliche Änderungen (Checkliste)

#### 1. Protokoll & Spezifikationen
- [x] In [mqtt_protocoll.adoc](../common/mqtt_protocoll.adoc) dokumentieren, dass entfernte Loks beim Server-Start/-Sync durch eine **leere Payload (`""`) mit `retain = true`** auf dem jeweiligen `.../config`-Topic (für Home Assistant & Clients) sowie auf den zugehörigen `.../state`-Topics entfernt werden.
- [x] In [hmbaehnle_server/docs/spec.adoc](../hmbaehnle_server/docs/spec.adoc) den Bereinigungsschritt in der Startsequenz ergänzen.

#### 2. Server (`hmbaehnle_server/`)
- [x] In [mqtt_gateway.dart](../hmbaehnle_server/lib/src/mqtt_gateway.dart):
  - `MqttIncomingMessage` um `final bool retain;` erweitern (aus `message.header?.retain ?? false`), damit der Abgleich gezielt retained Messages behandelt.
  - `void unsubscribe(String topic);` zum Interface `MqttGateway` und zu `MqttClientGateway` hinzufügen.
  - Optional: konfigurierbare kurze Wartezeit bzw. `Future<void>`-Signal für das Sammelfenster bereitstellen (im Unit-Test deterministisch steuerbar).
- [x] In [server_bridge.dart](../hmbaehnle_server/lib/src/server_bridge.dart):
  - `_syncToMqtt()` um den temporären Broker-Abgleich (`<discoveryPrefix>/+/hmbaehnle/+/config` und `<baseTopic>/loco/+/+/state`) erweitern.
  - Veraltete Discovery- und State-Topics mit `mqtt.publish(topic, '', retain: true)` löschen (und aus `_lastPublishedStates` entfernen).
  - Beachten: `_onMqttMessage` darf während des Sammelfensters die Discovery-/State-Topics nicht als unbekannte Command-Topics loggen/verarbeiten.
  - Auch beim Löschen in `_syncToMqtt()` sicherstellen, dass `ServerBridge.stop()` laufende Sammelfenster sauber abbrechen kann.
- [x] Tests in [server_bridge_test.dart](../hmbaehnle_server/test/server_bridge_test.dart) ergänzen:
  - Broker liefert beim Start eine veraltete retained Lok-Discovery-Message (z. B. Lok `99`) sowie deren `.../state`-Topics → Server publiziert `""` mit `retain = true` auf genau diese Topics und lässt aktuelle Loks sowie Zentral-Topics unberührt.
  - Nicht-retained Nachrichten während des Sammelfensters werden nicht fälschlich gelöscht.
  - Temporäre Subscriptions werden per `unsubscribe(...)` wieder abgemeldet.
  - Adressänderung einer Lok (z. B. `3` → `5`) löscht `3` und publiziert `5`.

#### 3. Client (`hmbaehnle_client/`)
- [x] In [discovery_models.dart](lib/src/models/discovery_models.dart):
  - `copyWith` von `LocomotiveConfig` (und optional `CentralDeviceConfig`) um Clear-Flags ergänzen (z. B. `clearSpeed`, `clearDirection`, `clearLight`), damit einzelne Entitäten auf `null` zurückgesetzt werden können.
- [x] In [discovery_parser.dart](lib/src/services/discovery_parser.dart):
  - Interne Zuordnungstabelle (z. B. `Map<String, _EntityRef> _topicToEntity`) pflegen, die jedem verarbeiteten Discovery-`config`-Topic die zugehörige Entität (`address`, Rolle, `stateTopic`) zuordnet — nötig, weil eine leere Payload kein JSON mit `device.identifiers` / `unique_id` mehr enthält.
  - Bei `trimmed.isEmpty` in `processMessage(topic, payload)` den Eintrag in `_topicToEntity` nachschlagen, die entsprechende Entität entfernen, `_knownStateTopics` bereinigen und die Lok komplett aus `_locomotives` löschen, sobald keine Entität (`speed`, `direction`, `light`) mehr vorhanden ist.
  - `DiscoveryUpdateResult` um `removedStateTopics` (und optional `removedLocoAddresses`) erweitern.
- [x] In [mqtt_gateway.dart](lib/src/services/mqtt_gateway.dart) und [mqtt_client_adapter.dart](lib/src/services/mqtt_client_adapter.dart):
  - `void unsubscribe(String topic);` ergänzen.
- [x] In [hmbaehnle_controller.dart](lib/src/state/hmbaehnle_controller.dart):
  - Auf `result.removedStateTopics` mit `_mqttGateway.unsubscribe(topic)` und `_subscribedTopics.remove(topic)` reagieren (damit entfernte Topics auch bei einem Reconnect nicht wieder abonniert werden).
  - Für entfernte Lok-Adressen `_locoStates.remove(address)` ausführen (verhindert veraltete Laufzeitwerte, falls die Adresse später neu angelegt wird).
  - `_ensureValidSelection()` sorgt nach dem Entfernen automatisch dafür, dass bei gelöschter aktiver Lok eine verbleibende Lok (oder `null`) ausgewählt wird.
- [x] Tests ergänzen:
  - In [discovery_parser_test.dart](test/discovery_parser_test.dart): Leere Payload auf einem bekannten Lok-`config`-Topic entfernt die Entität; sind alle Entitäten entfernt, verschwindet die Lok aus `locomotives` und `removedStateTopics` enthält die zugehörigen State-Topics. Leere Payloads für unbekannte Topics werden sicher ignoriert.
  - In [hmbaehnle_controller_test.dart](test/hmbaehnle_controller_test.dart): Live-Löschung einer Lok (inkl. aktuell ausgewählter Lok) ruft `unsubscribe` auf, entfernt die Lok aus `locomotives` und `_locoStates`, wählt ggf. eine andere Lok aus und abonniert die alten Topics nach einem Reconnect nicht erneut.

#### 4. Verifikation
- [ ] Automatisierte Tests:
  - `dart analyze && dart test` in `hmbaehnle_server/`
  - `flutter analyze && flutter test` in `hmbaehnle_client/`
- [ ] Manueller End-to-End-Test:
  1. Server mit Loks A und B starten; beide erscheinen in `hmbaehnle_client` und Home Assistant.
  2. Lok B aus `hmbaehnle.yaml` entfernen und Server neu starten.
  3. Bereits laufender `hmbaehnle_client` zeigt sofort nur noch Lok A.
  4. Neu gestarteter `hmbaehnle_client` zeigt ebenfalls nur noch Lok A.
  5. Home Assistant entfernt die Entitäten/das Gerät von Lok B.
  6. Kontrolle auf dem Broker (z. B. `mosquitto_sub -v -t 'homeassistant/+/hmbaehnle/+/config' -W 2` und `mosquitto_sub -v -t 'hmbaehnle/loco/#' -W 2`): keine retained Reste von Lok B mehr vorhanden.
