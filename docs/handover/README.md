# Übergabe Chancenliga – Überblick

Stand: **16.12.2026**. Erstellt von Claude (bisheriger Entwickler) als Probe-Übergabe an ChatGPT/Codex. Alle Aussagen wurden gegen den Code in diesem Repository und gegen die Live-Datenbank geprüft; was nicht geprüft werden konnte, ist mit **[ungeprüft]** gekennzeichnet.

## Was ist die Chancenliga?

Eine private Online-Fußballliga für einen Freundes- und Kollegenkreis (Saison 1 läuft mit 8 Vereinen, davon 1 KI-Verein). Jeder Manager verteilt ein Budget an Chancen auf seine Spiele; das Ergebnis ist die Gegenüberstellung der Chancen beider Vereine. Dazu kommen eine automatisch geschriebene Liga-Zeitung, Vereinsseiten, Historie, Umfragen und eine Administrationsoberfläche.

Der Projektinhaber (Admin der Liga) ist kein Entwickler. Er entscheidet über Regeln und Releases. Die verbindliche Regelquelle ist das **Regelwerk** (Version 1.8), dessen Inhalt in [`03_spiellogik.md`](03_spiellogik.md) vollständig wiedergegeben und mit der technischen Umsetzung verknüpft ist.

## Dokumente

| Datei | Inhalt |
|---|---|
| [01_architektur.md](01_architektur.md) | Aufbau, Technologien, Frontend, Datenflüsse, Schnittstellen |
| [02_datenbank.md](02_datenbank.md) | Tabellen, Rechte, RLS, Trigger, Cron, Storage, Migrationen, Geschäftslogik |
| [03_spiellogik.md](03_spiellogik.md) | Alle Spielregeln mit technischer Umsetzung und Umsetzungsstatus |
| [04_entwicklungsstand.md](04_entwicklungsstand.md) | Fertig, vorbereitet, geplant; bekannte Fehler, technische Schulden, kritische Bereiche |
| [05_entscheidungen.md](05_entscheidungen.md) | Bewusst getroffene Architektur- und Regelentscheidungen |
| [06_tests.md](06_tests.md) | Testverfahren, Ergebnisse, Ausführung, Lücken |
| [07_betrieb.md](07_betrieb.md) | Lokal starten, Konfiguration, Migrationen, Deployment, Rollback, Produktion |
| [08_weiterentwicklung.md](08_weiterentwicklung.md) | Leitfaden für neue Funktionen, Vorsichtszonen, Roadmap |
| [09_uebergabeprotokoll.md](09_uebergabeprotokoll.md) | Übergabeprotokoll mit Selbstprüfung |
| [10_externe_bibliotheken.md](10_externe_bibliotheken.md) | Alle externen Bibliotheken, Dienste und Versionen |
| [11_wiederherstellung.md](11_wiederherstellung.md) | Sicherung und Wiederherstellung der Datenbank |
| [12_einstellungen.md](12_einstellungen.md) | Einstellungen in Supabase, GitHub und bei der Domain, die nicht im Code stehen |
| [referenz/schema_live_092.md](referenz/schema_live_092.md) | Automatisch erzeugte Schema-Referenz des Live-Stands |
| [referenz/schema_vorbereitet_095_097.md](referenz/schema_vorbereitet_095_097.md) | Dasselbe für den vorbereiteten Stand mit Migration 16 und 17 |

## Die drei Stände, die man auseinanderhalten muss

| Stand | Frontend | Datenbank | Status |
|---|---|---|---|
| **0.9.2 (live)** | `index.html` im Hauptordner | Migrationen 01–15 (inkl. 13 Cron) | in Betrieb |
| **0.9.5 (vorbereitet)** | `vorbereitet/0.9.5/` | zusätzlich Migration 16 | fertig und getestet, Release geplant am 17.12.2026 nach der Auswertung |
| **0.9.7 Interviews (vorbereitet)** | `vorbereitet/0.9.7/` | zusätzlich Migration 17 | fertig und getestet, Release kurz vor Weihnachten; Push-Benachrichtigungen kommen noch dazu |

Hinweis zur Nummer: Die Interviews wurden als **0.9.6** gebaut (Dateiname `chancenliga_17_version_096.sql`, `VERSION = '0.9.6'` in der Seite). Der Projektinhaber hat am 15.12.2026 entschieden, dass dieses Release **0.9.7** heißt und die Push-Benachrichtigungen enthält. Die Umbenennung in Seite und Updates-Seite ist noch nicht gemacht (siehe Release-Checkliste in `07_betrieb.md`).

## Wichtigste Grundsätze

1. **Alle Regeln liegen in der Datenbank.** Das Frontend zeigt nur an. Jede Schreiboperation ist eine `SECURITY DEFINER`-Funktion, die Rechte und Regeln selbst prüft.
2. **Geheimhaltung:** Eingesetzte Chancen und Budgets anderer Vereine dürfen nie lesbar sein, auch nicht über direkte API-Abfragen.
3. **Historie wird nicht gelöscht** (Löschsperren per Trigger auf Kerntabellen).
4. **Zeitzone Europe/Berlin** für alles Sichtbare; Abgabeschluss immer 20:00 Uhr, Auswertung 20:05 Uhr.
5. **Regeländerungen nur mit Freigabe** des Projektinhabers.
