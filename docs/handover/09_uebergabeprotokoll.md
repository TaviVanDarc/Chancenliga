# 09 – Übergabeprotokoll

| | |
|---|---|
| Projekt | Chancenliga |
| Übergabe von | Claude (Anthropic), bisherige Entwicklung |
| Übergabe an | ChatGPT / Codex (Probeübergabe) |
| Datum | 16.12.2026 |
| Projektinhaber | Admin der Liga (Name nicht im Repository) |
| Live-Version | 0.9.2 |
| Repository-Stand | dieser Commit auf `main` |

## Übergebene Bestandteile

| Bestandteil | Ort | Stand |
|---|---|---|
| Live-Seite | `index.html` | 0.9.2, unverändert |
| Vorbereitete Seiten | `vorbereitet/0.9.5/`, `vorbereitet/0.9.7/` | getestet, nicht live |
| App-Symbole | `icons/` | im Repository seit 15.12.2026 |
| Migrationen | `sql/migrations/` (01–10, 12–17) | 01–15 live, 16–17 nicht |
| Wartungsskript | `sql/tools/chancenliga_11_reset_GEFAEHRLICH.sql` | nicht ausführen |
| Schema-Abzug Live | `sql/snapshot/schema_live_092.sql`, `docs/handover/referenz/schema_live_092.md` | erzeugt aus lokaler DB, die per Fingerabdruck mit Live verglichen wurde |
| Regelwerk 1.8 | `docs/handover/referenz/regelwerk_1_8.md` | Kopie; das Original pflegt der Projektinhaber |
| Tests | `tests/` | 397/0 (SQL, bis 17), 314/0 (SQL, bis 15), 48/48 (Oberfläche) |
| Dokumentation | `docs/handover/` | dieses Paket |

**Nicht** im Repository und nicht übergeben: Zugangsdaten zu Supabase, GitHub, INWX (liegen beim Projektinhaber); Daten der Live-Datenbank; Supabase-Dashboard-Einstellungen für Auth und Mail.

## Offene Punkte bei Übergabe

1. Release 0.9.5 am 17.12.2026 (Checkliste in `07_betrieb.md`), zusammen mit dem Domainumzug.
2. Umbenennung Interviews 0.9.6 → 0.9.7, Push-Benachrichtigungen bauen.
3. 1.0 bis 07.01.2027 (Liste in `08_weiterentwicklung.md`), Pokal als Kann-Ziel.
4. Technische Schuld #1 (überflüssige TRUNCATE-Rechte) mit dem Projektinhaber besprechen und beheben.
5. Regelwerk an zwei Stellen mit der Umsetzung abgleichen (automatischer Saisonstart, „Reservierung“ als Buchungsart) – Entscheidung beim Projektinhaber.
6. Regelwerk um 0.9.5- und Interview-Regeln ergänzen, sobald diese live gehen.
7. **Erste Datensicherung** erstellen (Free-Tarif sichert nicht automatisch).
8. Auth-Einstellungen im Dashboard prüfen und in `12_einstellungen.md` nachtragen.

## Nachtrag 16.12.2026: Release 0.9.5

Migration 16 am Vormittag live eingespielt; danach Fingerabdruck live = lokal (Funktionen, Spalten, Indizes, Policies, Ausführungsrechte; verglichen ohne die 5 Live-Funktionen, deren Kommentare fehlen). Seite 0.9.5 mit Web-App veröffentlicht; Updates-Seite: 0.9.7 (Interviews, Push) vor Weihnachten, 1.0 Anfang Januar. `vorbereitet/0.9.5/` entfernt (Inhalt jetzt im Hauptordner). Angaben „0.9.2 live“ in älteren Abschnitten beschreiben den Stand vor diesem Release. Domainumzug folgt.

## Nachtrag 16.12.2026 (auf Anfrage von ChatGPT)

Ergänzt: `10_externe_bibliotheken.md` (alle Bibliotheken und Versionen; dabei Google Fonts als zweite externe Abhängigkeit festgestellt), `11_wiederherstellung.md` (Sicherung/Wiederherstellung; dabei festgestellt: Free-Tarif ohne automatische Sicherungen), `12_einstellungen.md` (Einstellungen außerhalb des Codes). Live-PostgreSQL-Version 17.12 nachgetragen.

## Selbstprüfung (durchgeführt am 16.12.2026)

| Prüfung | Methode | Ergebnis |
|---|---|---|
| Migrationen im Repository = Live-Datenbank | lokale DB aus 01–15 aufgebaut; Fingerabdrücke von Spalten, Indizes, Policies, Funktionsrechten und Funktionstexten gegen Live verglichen; Abweichungen zeilenweise untersucht | gleich, außer: Kommentarzeilen in 4 Live-Funktionen fehlen; zusätzliche Supabase-Funktion `rls_auto_enable`; Tabellenrechte (lokaler Mock) – Live-Werte stehen in `02_datenbank.md` |
| Migration 13 (Cron) | Text aus der Supabase-Migrationshistorie gelesen, Job in `cron.job` | übernommen |
| Edge Functions | Liste aus Supabase | keine vorhanden |
| Storage | `storage.buckets`, Policies | Bucket `logos`, 1 MB, PNG/JPEG, eine INSERT-Policy |
| In den Dokumenten genannte Tabellen, Spalten, Funktionen, Trigger, Policies | automatischer Namensabgleich gegen die Test-DB (01–17) | alle vorhanden |
| In den Dokumenten genannte Frontend-Funktionen | Suche in `index.html` | alle vorhanden |
| Tests | mit den Skripten dieses Repositorys ausgeführt | 397/0, 314/0, 48/48 |
| Geheimnisse im Repository | Suche nach `service_role`, `secret`, Passwörtern, E-Mail-Adressen | nur der öffentliche Publishable Key; Test-E-Mails `@x.de` sind erfunden |

### Ausdrücklich nicht geprüft

- Supabase-Dashboard-Einstellungen für Auth (E-Mail-Bestätigung, Site-URL, Redirects, Mail-Vorlagen und -Limits) – Liste zum Abhaken in `12_einstellungen.md`.
- Testsuite auf PostgreSQL 17 (live-Version).
- Eine Wiederherstellung aus einer Sicherung (noch nie geprobt; bisher gibt es keine Sicherung).
- Verhalten der Web-App/des Service Workers nach dem Domainwechsel; Offline-Betrieb.
- Lauf der Oberflächentests gegen den Stand 0.9.5 allein und gegen die Live-Seite 0.9.2.
- PostgreSQL-Versionen außer 16 für die lokalen Tests.
- Inhalte der Live-Daten (nur Anzahl der Konten gezählt).
