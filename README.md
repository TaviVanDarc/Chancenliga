# Chancenliga

Private Browser-Fußballliga. Jeder Manager führt einen erfundenen Verein und verteilt über die Saison ein festes Budget an **Chancen** auf seine Spiele. Das Ergebnis eines Spiels ist allein die Gegenüberstellung der eingesetzten Chancen (5 gegen 3 ergibt 5:3). Es gibt keinen Zufall in der Liga, keine Kader und keine Taktik.

- **Live:** https://chancenliga.de
- **Live-Version:** 0.9.7 (seit 18.12.2026)
- **Technik:** eine statische Seite (`index.html`, reines JavaScript ohne Build) auf GitHub Pages, Backend komplett in Supabase (PostgreSQL mit Row Level Security, Spielregeln als SQL-Funktionen, pg_cron für die Auswertung)

## Projektdoku

Technische Doku in [`docs/projekt/`](docs/projekt/): Architektur, Datenbank, Spiellogik, Stand, Tests, Betrieb/Releases, Weiterentwicklung, Bibliotheken, Wiederherstellung, Einstellungen.

## Ordner

| Pfad | Inhalt |
|---|---|
| `index.html` | **Live-Seite** (wird von GitHub Pages ausgeliefert). Nur ändern, wenn ein Release live gehen soll. |
| `icons/`, `manifest.webmanifest`, `sw.js` | Web-App (installierbar, seit 0.9.5) |
| `vorbereitet/1.0/` | Seite für Release 1.0. Noch nicht live. |
| `supabase/functions/push-senden/` | Edge Function für Push-Nachrichten |
| `sql/migrations/` | Alle Datenbank-Migrationen in Ausführungsreihenfolge |
| `sql/tools/` | Gefährliche Wartungsskripte (Reset) |
| `tests/` | SQL-Tests und Oberflächentest |
| `docs/projekt/` | Projektdoku |

## Regeln für die Weiterentwicklung (vom Projektinhaber)

- Spielregeln werden **nie ohne ausdrückliche Freigabe** des Projektinhabers geändert.
- Änderungen an der Live-Datenbank werden **vorher angekündigt**.
- Keine Geheimnisse ins Repository. Der Publishable Key in `index.html` ist öffentlich und darf dort stehen; der `service_role`-/Secret-Key **niemals**.
- Keine „Zwischenprogrammierungen“ für die laufende Saison, die später als Datenmüll übrig bleiben.
