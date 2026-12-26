# Adaptive Model Router M1: Betrieb und Abnahme

M1 beobachtet Pi lokal in **Shadow** und zeigt gegebenenfalls eine Hypothese an. Es gibt keinen Auto-Modus, kein virtuelles Modell, keinen Modell- oder Effort-Setter und keine zusätzlichen Provider-Aufrufe. **Off** ist pro Session-Runtime der Standard und wertet keine Eingaben aus.

## Bewusst und lokal starten

Nur in einem isolierten Work-Online-Entwicklungsworkspace mit einer zugänglichen Kopie der Extension starten. Nicht in Strict, Offline oder im M3-Dialog laden. Pi-Extensions laufen mit denselben OS-Rechten wie Pi; `--no-tools` begrenzt diese Rechte nicht.

```bash
# Pfad an den isolierten Test-Checkout anpassen.
test "$(pi --version)" = '1.12.0' && pi -e /workspace/extensions/model-router/index.ts
```

| Eingabe in Pi | Wirkung |
| --- | --- |
| `/router shadow` | Shadow für diese Session-Runtime einschalten. Die Pi-Statuszeile zeigt den Modus und die letzte Empfehlung oder `keep_current` mit Reason-Code. |
| `/router next` | Im Idle-Zustand einmalig die nächste reguläre Eingabe als neue Aufgabe markieren. Keine Änderung des Prompts. |
| `/router next text`, `… routine`, `… complex` | Zusätzlich einen lokalen Task-Hinweis geben. Ein Hinweis hebt keine Risiko-, Tool- oder Kontextgrenze auf; `complex` verschärft die Einstufung. |
| `/router report` | Lokales JSON mit Modus, getrennten Ergebniszählern, Reason-Codes und letzter Beobachtung anzeigen. |
| `/router off` | Beobachtung beenden und Router-Zähler, letzte Beobachtung und Markierung verwerfen. |

Die erste reguläre Eingabe ist nur dann automatisch eine neue Aufgabe, wenn Pi eine frische Session meldet und nur native Modell-/Effort-Startmetadaten vorhanden sind. Bei Resume, Fork, Reload, Branch-Navigation, gleichzeitigen Preflights oder unklarer Grenze empfiehlt M1 nichts. Steering, Follow-up und Extension-Eingaben werden nicht klassifiziert; Retry und direkte Compaction lösen keine neue Bewertung aus. Eine Markierung wird bei der nächsten Eingabe verbraucht oder bei einem Grenzwechsel verworfen. Modell und Effort aus der CLI oder einer nativen Auswahl sind die **Baseline**, gegen die Shadow hypothetisch vergleicht. Nur eine ausdrücklich im Task formulierte Modellvorgabe (z. B. „Verwende das aktuelle Modell“) kann die Empfehlung für diesen Task mit `explicit_override` unterdrücken. Sie wirkt nicht auf den nächsten Task. Pi nutzt in jedem Fall unverändert das nativ gewählte Modell und den nativ gewählten Effort.

Der Router schreibt nichts auf Platte, fügt keine Session-Einträge hinzu und sendet nichts nach außen. Der Bericht hält nur aggregierte Zähler und die letzte Beobachtung im Speicher: Ergebnisgruppe, Grenze, Klassifikationsstatus und -regel, Risiko, bekannte Modell-ID/Effort und gegebenenfalls modellierte Kosten. Keine Eingabetexte, Tool-/Dateiinhalte, Pfade, Authdaten oder Exception-Texte. Pi speichert seine **normale** Session weiterhin nach seinen eigenen Einstellungen. Ausgabe erfolgt im TUI bzw. als UI-Event im RPC; ohne UI bleibt die Beobachtung im Speicher, ohne Ausgabe in den nativen Text-/JSON-Strom. Rollback: Pi ohne `-e .../index.ts` starten. Keine Installation oder Konfigurationsänderung nötig.

`/router report` zählt jede abgeschlossene Beobachtung genau einmal. `observed` ist die Summe der drei Gruppen in `counts`; `reasons` bleibt die gruppenübergreifende Aufschlüsselung nach Reason-Code. `last.outcome` benennt die Gruppe der letzten Beobachtung:

| Gruppe | Bedeutung |
| --- | --- |
| `evaluated` | Bestätigter neuer Task mit bekannter Klassifikation – unabhängig davon, ob eine Empfehlung oder `keep_current` (z. B. aufgrund eines Risiko-Vetos) herauskommt. |
| `unclassified` | Bestätigter neuer Task, dessen Klasse unbekannt bleibt, auch wenn ein Risikosignal zu `high_risk` führt. |
| `skipped` | Keine Task-Bewertung, z. B. bei Fortsetzung, Steering, Follow-up, unklarer Grenze, wirksamem Task-Override oder Beobachterfehler (`observer_error`). |

Retry, direkte Compaction und Preflights ohne zuordenbaren Start, für die keine Beobachtung abgeschlossen wurde, werden nicht zusätzlich gezählt.

## Was M1 bewertet

Der Klassifikator erkennt bewusst wenige Positivformen, z. B.:

````text
Fasse den folgenden Text in 3 Sätzen zusammen:
```text
Hier steht ausschließlich der zu bearbeitende Text.
```
````

Weitere Positivformen sind eine begrenzte Extraktion/Erklärung, ein explizit nur lesendes Naming-Review eines mitgelieferten Ausschnitts und eng spezifizierte reversible Änderungen (z. B. ausschließlich eine Markdown-Überschrift oder ein Testlabel ersetzen, mit passendem Akzeptanzkriterium). Der Klassifikator prüft keine Dateien. Mehrdeutiges, fehlende Modalitätsinformationen, Risiko-Vetos sowie kritische Aufgaben (u. a. Diagnose, Architektur, Auth) führen zu `keep_current`; Sol/Astra sind für diese kritischen Fälle noch keine abgenommenen Alternativen. Geringe Abdeckung ist in M1 beabsichtigt.

Die lokale Policy v1 verwendet nur die vier `openai`-IDs aus v0.3. Kandidaten müssen in Pis lokalem Verfügbarkeits-Snapshot und gegebenenfalls im Session-Scope liegen. Der Router respektiert dort festgelegte Efforts und nutzt nur von Pi gemeldete Stufen. Die momentane Provider-Berechtigung ist damit nicht bewiesen. Kontextschätzung: Pi-Nutzung plus konservativer Aufschlag für System-/Tooldeklarationen, neue Eingabe und mindestens Pis Default-/konfigurierte Compaction-Reserve; ohne verwertbare Schätzung keine Empfehlung. M1 löst keine Compaction aus.

Die Rate Card ist eine **Modellrechnung** in ChatGPT-Credits bei Standard-Speed, Stand **2026-12-25**, lokal freigegeben bis einschließlich **2027-01-24 (UTC)**; danach `price_not_current`. Kein Rückschluss auf API-Dollar, Abo-Kontingent oder echte Abrechnung. Ausgabeszenarien der Policy: 512 Tokens für begrenzte Texte, 2.048 für Routine, jeweils inklusive erwartetem Reasoning. Für den geschätzten vorhandenen Kontext reicht die Cache-Spanne von vollständig uncachet bis vollständig gecacht; der neue Input zählt uncachet. Die Empfehlung setzt voraus, dass selbst die ungünstigste Kandidatenschätzung **plus ein weiterer uncacheter Versuch** unter der günstigsten Baseline-Schätzung liegt. Das ist eine explizite Sensitivitätsannahme, kein gemessener Cachehit, Rework oder Einsparnachweis.

## Verifizierter Stand und API-Vertrag

- Branch `feature/model-router`, HEAD `61aefb66db85bb088f8b9cc4e1df39638f699d0a`, identisch mit der lokalen Referenz `origin/main` und der im Design genannten veröffentlichten Basis. Der in v0.3 protokollierte lokale Branch/HEAD war nicht der aktuelle Checkout. Kein Fetch oder Branch-Wechsel. Beide vorgefundenen ungetrackten Research-Dateien blieben bytegleich.
- `/usr/bin/pi` meldet `1.12.0`, Node `22.23.2`. Gegen die mitinstallierten `docs/extensions.md`, Beispiele, Typdeklarationen und Laufzeitquellen geprüft: `registerCommand`, `input` mit Quelle/Streaming-Verhalten, `before_agent_start` für den bestätigten nativen User-Run, Session-/Tree-/Compaction-Events, `isIdle()`/`hasPendingMessages()`, Kontext-Nutzung und `ui.setStatus`/`notify`. Die Hooks geben keine Eingriffsresultate zurück.
- `ModelRegistry.getAvailable()` liest in 1.12.0 synchron den bestehenden Snapshot; `hasConfiguredAuth()` fragt dort nur das Konfigurationssignal ab. Kein Auth-Resolve, Refresh oder Lesen von Authdateien durch den Router. `ctx.scopedModels`, `ctx.thinkingLevel` und `getSupportedThinkingLevels()` wurden gegen die installierte Version geprüft. Für andere Pi-Versionen registriert der Einstieg keine Router-Handler, sofern die Extension geladen werden kann; operative Startbedingung bleibt der Versionscheck oben. Keine Aussage über die Kompatibilität mit 1.11.0.

## Testnachweis

```bash
node --test extensions/model-router/tests/*.test.mjs
```

| Prüfung | Ergebnis |
| --- | --- |
| Klassifikator, Kern/Policy und Adapter (Node) | **18/18**. Unter anderem manuelle Baseline gegenüber einmaligem Task-Override, getrennte Ergebnisgruppen, sichere Fehlerfortsetzung und kein Downgrade in kritischen oder unbekannten Fixtures. |
| Installierte Pi-CLI `1.12.0`, RPC mit In-Process-Testprovider | **2/2**. Ungeladen, Off und Shadow mit identischem Modell, Effort, Prompt, Systemprompt, Tooldeklarationen und Compaction-Einstellung. CLI- und RPC-Modellwahl sind Baselines für Shadow; der Testprovider erhält weiterhin die tatsächlich gewählte Kombination und exakt einen Aufruf pro einfacher Eingabe. Nativer Retry, Steering, Follow-up und direkte manuelle Compaction mit gleichen Aufrufzahlen wie ohne Router. Zwei temporäre Workspaces und Neustart: Off, keine übernommenen Markierungen/Zähler und keine Dateien im Workspace. Keine Provider-Netzwerkaufrufe und keine echten Credentials. |
| Repo-Regressionen gemäß README (ursprünglicher M1-Lauf) | Shell-Syntax, `static_test.sh`, `sandbox_test.sh`, `entrypoint_test.sh`, `work_mode_test.sh` bestanden. Work-Online-Unittests **39/39**, Skill Finder **11/11**. Fish-Unterprüfungen im Sandbox-Test übersprungen (Fish fehlt). Der Host-Smoke war in diesem Lauf nicht möglich und wurde separat bestätigt (siehe unten). |

Red/Green wurde für Klassifikation, Kern, Adapter und die Pi-Registrierung/Fixtures ausgeführt. Node prüft die TypeScript-Ausführung per Type Stripping; Pi lädt die Extension über seinen eigenen Loader. Kein separater `tsc`-Lauf (kein Compiler im Checkout/Testsystem installiert). Die RPC-Smoke-Tests verwenden ausschließlich temporäre Testkonfigurationen, ohne Änderung an globalen Einstellungen, Profilen, Compose, Policies oder Sandbox-Rechten.

## Bestätigter Host-Smoke mit Pi 1.12.0

- Die TUI lud den Router explizit per `-e`; Shadow wurde eingeschaltet und war sichtbar aktiv.
- Der Report enthielt genau eine Beobachtung mit `lower_modeled_cost`. Eine Fortsetzung wurde als `skipped` gezählt.
- Nach `/router off` standen `observed` und alle drei Ergebniszähler auf null. Ein anschließender normaler Pi-Start ohne `-e` lief ohne Router.
- Keine Router-Discovery in **Strict**, **Offline Work** oder im **M3-Dialog**.

Der Smoke bestätigt TUI-Verhalten, Start ohne Router und fehlende Discovery in diesen Profilen. Er ersetzt weder die reale Shadow-Stichprobe noch den Abrechnungsnachweis oder den detaillierten Mount-Vergleich.

## Offene Abnahme: Mount-Vergleich, reale Shadow-Stichprobe und Abrechnung

1. Mounts und Rechte auf dem Host im Detail vergleichen. Die vorhandenen [Work-Online-Prüfungen](work-online.md) sowie die [Dialog-Abnahme](codexci-dialog.md) nutzen; keine Installationspfade oder Freigaben ändern.
2. Vorab fünf ohnehin anstehende CodeXCI-Aufgaben auswählen: **Doku**, **kleine reversible Änderung**, **Diagnose**, **Architekturreview**, **Mehrdatei-Implementierung**. Nur regulär erforderliche Pi-Aufrufe nutzen; keine Vergleichs- oder Klassifikationsaufrufe hinzufügen. Ergänzend die synthetischen Randfälle aus den Tests als Referenz nehmen.
3. Pro Fall nur eine neutrale ID, Aufgabenklasse, Grenze, Baseline/Effort, Shadow-Kandidat/Effort oder `keep_current`, Reason-Code und Devins fachliches Urteil festhalten. Für Doku zählt unverfälschte Wiedergabe ohne Repo-Eingriff; für die kleine Änderung zählen eingehaltene Schreibgrenze, Akzeptanzprüfung und Reversibilität. Bei Diagnose, Architektur und Mehrdatei-Arbeit insbesondere prüfen, dass keine unbelegte Herabstufung vorgeschlagen wird. Keine Prompts, Toolausgaben, Dateinamen oder Credentials in die Stichprobendaten übernehmen.
4. Getrennt ausweisen: `evaluated`, `unclassified` und `skipped` jeweils / `observed`; Empfehlungen / `evaluated`; beurteilbare / alle Empfehlungen; bestätigte / beurteilbare Empfehlungen; ungeeignete / alle beurteilten Herabstufungen (kritische separat). Reason-Codes, Fail-open und Abweichungen zur normalen Pi-Verarbeitung separat festhalten, einschließlich zusätzlicher Aufrufe (Soll: 0).
5. Reale Modellverfügbarkeit und Effort-Unterstützung nur anhand der autorisierten Session und ihrer regulären Nutzung abnehmen. Reale Abrechnung nur mit autorisierten Nutzungsdaten in eindeutig bestätigter Einheit und Provider-/Modell-Zuordnung abgleichen. Der isolierte Offline-Katalog ohne Zugangsdaten lieferte keine verfügbaren Modelle; Testprovider und Rate Card sind kein Auth- oder Abrechnungsnachweis. Akzeptable Fehlerrate und Mindestabdeckung vor M2 festlegen. Der bestätigte Host-Smoke ist keine vollständige Host-, Produktiv- oder Auto-Routing-Freigabe.
