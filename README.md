# Chancenliga

Private Browser-Fußballliga. Jeder Manager führt einen erfundenen Verein und verteilt über die Saison ein festes Budget an **Chancen** auf seine Spiele. Das Ergebnis eines Spiels ist allein die Gegenüberstellung der eingesetzten Chancen (5 gegen 3 ergibt 5:3). Es gibt keinen Zufall in der Liga, keine Kader und keine Taktik.

- **Live:** https://tavivandarc.github.io/Chancenliga/ (Umzug auf https://chancenliga.de vorbereitet, siehe `docs/handover/07_betrieb.md`)
- **Live-Version:** 0.9.2 (Stand 16.12.2026)
- **Technik:** eine statische Seite (`index.html`, reines JavaScript ohne Build) auf GitHub Pages, Backend komplett in Supabase (PostgreSQL mit Row Level Security, Spielregeln als SQL-Funktionen, pg_cron für die Auswertung)

## Wo fange ich an?

Die vollständige technische Übergabe liegt in [`docs/handover/`](docs/handover/README.md). Lesereihenfolge für neue Entwickler:

1. [`docs/handover/README.md`](docs/handover/README.md) – Überblick und Index
2. [`docs/handover/01_architektur.md`](docs/handover/01_architektur.md)
3. [`docs/handover/03_spiellogik.md`](docs/handover/03_spiellogik.md)
4. [`docs/handover/07_betrieb.md`](docs/handover/07_betrieb.md) und [`docs/handover/06_tests.md`](docs/handover/06_tests.md)

## Ordner

| Pfad | Inhalt |
|---|---|
| `index.html` | **Live-Seite** (wird von GitHub Pages ausgeliefert). Nur ändern, wenn ein Release live gehen soll. |
| `icons/` | App-Symbole für die Web-App (ab 0.9.5 eingebunden) |
| `vorbereitet/0.9.5/` | Fertige, getestete Seite für Release 0.9.5 inkl. Web-App (`manifest.webmanifest`, `sw.js`). Noch nicht live. |
| `vorbereitet/0.9.7/` | Seite für Release 0.9.7 (Interviews). Enthält alles aus 0.9.5. Noch nicht live. |
| `sql/migrations/` | Alle Datenbank-Migrationen in Ausführungsreihenfolge |
| `sql/snapshot/` | Schema-Abzug des Live-Stands (nur zum Nachschlagen) |
| `sql/tools/` | Gefährliche Wartungsskripte (Reset) |
| `tests/` | SQL-Tests und Oberflächentest |
| `docs/handover/` | Übergabedokumentation |

## Regeln für die Weiterentwicklung (vom Projektinhaber)

- Spielregeln werden **nie ohne ausdrückliche Freigabe** des Projektinhabers geändert.
- Änderungen an der Live-Datenbank werden **vorher angekündigt**.
- Keine Geheimnisse ins Repository. Der Publishable Key in `index.html` ist öffentlich und darf dort stehen; der `service_role`-/Secret-Key **niemals**.
- Keine „Zwischenprogrammierungen“ für die laufende Saison, die später als Datenmüll übrig bleiben.
