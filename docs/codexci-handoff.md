# CodeXCI M4: Projektübergabe

- **Feature-Stand:** `feature/project-memory` (`refs/heads/feature/project-memory`), kein Stand von `main`.
- **Geprüfte Git-Basis:** `4b72e31356dc6c2f5bea1b32da7a839ed8df9521` (lokaler HEAD vor der M4-Dokuänderung).
- **Prüfstand bei Erstellung (2026-12-26 01:56 UTC):** Die Git-Basis wurde lokal geprüft. GitHub-Branch-Tip, Veröffentlichung und Zugriffe der Empfänger wurden zu diesem Zeitpunkt nicht geprüft.

## Stand und nächster Schritt

- **M3:** Die [Dialog-Abnahme](codexci-dialog.md#m3-host-acceptance-and-limits) dokumentiert den separaten, wiederaufnehmbaren Pi-Dialog. Der Dialog bleibt ohne Entwicklungscheckout und Modell-Tools.
- **Router M1:** Auf dieser Feature-Basis ist der Router enthalten, auf dem lokal bekannten `origin/main` noch nicht. Er wird nur bei Bedarf explizit geladen und startet in `Off`; der Shadow-Modus wird erst mit `/router shadow` aktiviert. Die [Router-Abnahme](model-router-m1.md#bestätigter-host-smoke-mit-pi-1120) dokumentiert den gemeldeten Host-Smoke; [Mount-Vergleich, reale Shadow-Stichprobe und Abrechnung](model-router-m1.md#offene-abnahme-mount-vergleich-reale-shadow-stichprobe-und-abrechnung) sind offen. Für M4 wurden diese Prüfungen nicht wiederholt.
- **Nächster Schritt:** Nach Veröffentlichung über den [Git-Review](git-workflow.md#before-merging) den Abruf durch Pi, Bishop und ChatGPT anhand des veröffentlichten Commit-Permalinks abnehmen. Alle drei sollen Zielbranch, Basis-SHA, offene Router-Abnahme und diesen nächsten Schritt benennen können.

## Veröffentlichen und reproduzierbar abrufen

Nach dem Review auf dem genannten Zielbranch in GitHub öffnen und über **Copy permalink** den Link auf den vollständigen SHA des **Handoff-Commits** kopieren. Der README-Link dient nur zum Finden. Die Git-Basis oben benennt den geprüften Stand; der Handoff-SHA im Permalink benennt die veröffentlichte Fassung dieser Datei. Die Datei enthält nicht ihren eigenen Commit-SHA.

Im veröffentlichten Stand muss die geprüfte Basis Vorfahr des Handoff-Commits sein (`git merge-base --is-ancestor <basis-sha> <handoff-sha>`). Der Dateidiff zwischen beiden Ständen (`git diff --name-only <basis-sha> <handoff-sha>`) darf nur `docs/codexci-handoff.md` und beim ersten Handoff den README-Link betreffen. Andernfalls die Basis neu prüfen und den Handoff aktualisieren.

- **Pi im Entwicklungscheckout:** Wenn der Handoff-Commit lokal vorhanden ist, `git show <handoff-sha>:docs/codexci-handoff.md` verwenden. Kein Branch-Wechsel nötig.
- **Bishop und ChatGPT:** Denselben GitHub-Permalink mit vorhandenem, autorisiertem Zugriff öffnen. Ohne Zugriff – auch im M3-Pi-Dialog – den freigegebenen Markdown-Text samt Permalink und Handoff-SHA manuell übergeben. Dann kennt der Empfänger den mitgeteilten Stand, hat ihn aber nicht selbst auf GitHub abgerufen.

## Aktualität vor jeder Übergabe prüfen

Den vollständigen SHA aus dem Permalink mit dem aktuellen Tip des oben genannten GitHub-Branches vergleichen, z. B. mit `git ls-remote --exit-code origin refs/heads/feature/project-memory` vom autorisierten Checkout aus. Nur bei Übereinstimmung und weiterhin gültiger Statusangabe als **aktuell** übergeben. Bei abweichendem Tip oder geändertem Sachstand den alten Link als **historisch** kennzeichnen oder die Notiz prüfen, aktualisieren und neu veröffentlichen. Ist der Tip nicht feststellbar, **„Aktualität nicht verifiziert“** angeben. Prüfdatum und lokale Remote-Tracking-Refs ersetzen diese Prüfung nicht.

## Veröffentlichungsgrenze

Nur ausdrücklich freigegebene Projektfakten und dafür geeignete Links aufnehmen. Vor der Veröffentlichung den vollständigen Diff samt Linkzielen prüfen. Keine Zugangsdaten, OAuth-Daten, Pi-Profile, Transkripte, privaten Chat- oder Workspace-Links, internen Host- oder Netzdaten oder ungeprüften lokalen Notizen und Patches übernehmen – auch nicht in PR-Texten oder Anhängen. Private Ergänzungen bleiben im bisherigen privaten Kanal. `.gitignore` und Feature-Branches sind keine Vertraulichkeitsgrenze. M3-Workspace, Pi-Volumes, Mounts und Berechtigungen bleiben unverändert; es gibt keinen automatischen Import oder Sync.
