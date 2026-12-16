# 11 – Sicherung und Wiederherstellung der Datenbank

## Ausgangslage (wichtig)

Das Supabase-Projekt läuft im **Free-Tarif**. Laut Supabase-Dokumentation sichert Supabase nur Projekte ab dem Pro-Tarif automatisch täglich und empfiehlt Free-Projekten, ihre Daten regelmäßig selbst mit `supabase db dump` zu exportieren und außerhalb aufzubewahren ([Database Backups](https://supabase.com/docs/guides/platform/backups)).

**Stand 16.12.2026 existiert keine bekannte Sicherung der Live-Daten.** Das Schema ist über die Migrationen in `sql/migrations/` jederzeit wiederherstellbar, die **Daten** (Konten, Vereine, Abgaben, Buchungen, Berichte, Logos) aber nicht. Eine erste Sicherung sollte vor dem Release 0.9.5 gemacht werden.

Weitere Free-Tarif-Besonderheit: Supabase pausiert Free-Projekte nach einer Woche mit zu geringer Aktivität; ein pausiertes Projekt lässt sich 90 Tage lang im Dashboard wieder aufnehmen ([Project Pausing](https://supabase.com/docs/guides/platform/free-project-pausing)). Ob der tägliche Cron-Lauf als Aktivität zählt, ist **[ungeprüft]**; Risiko vor allem in der Pause zwischen zwei Saisons. Supabase schickt vorher eine Warnmail an den Projektinhaber.

## Was eine Sicherung umfassen muss

| Teil | In `supabase db dump` enthalten? | Wiederherstellung |
|---|---|---|
| Schema `public` (Tabellen, Funktionen, Trigger, RLS, Views) | ja (`schema.sql`) | aus Dump oder aus `sql/migrations/` |
| Daten in `public` | ja (`data.sql`) | aus Dump |
| Konten in `auth.users` inkl. Passwort-Hashes | ja (`data.sql`) | aus Dump; Nutzer müssen sich neu anmelden, falls sich die JWT-Schlüssel ändern (neues Projekt) |
| Trigger `on_auth_user_created` auf `auth.users` | **nein** (Änderung am Schema `auth`) | aus `chancenliga_01_schema.sql` neu anlegen |
| Storage-Policy auf `storage.objects` und Bucket `logos` | Bucket-Zeile als Daten ja, Policy **nein** (Schema `storage`) | `chancenliga_06_logo_speicher.sql` ausführen |
| **Logo-Dateien** | **nein** – Supabase-Sicherungen enthalten keine Storage-Dateien | separat herunterladen (Dashboard → Storage → logos) |
| Cron-Job | **nein** (Schema `cron`) | `chancenliga_13_cron_auswertung.sql` ausführen |
| Migrationshistorie | nein | optional (siehe Supabase-Anleitung „Preserving migration history“) |
| Auth-Einstellungen, API-Schlüssel, E-Mail-Vorlagen | nein (nicht in der Datenbank) | von Hand, siehe `12_einstellungen.md` |

## Sicherung erstellen (empfohlen: vor jeder Migration und wöchentlich)

Voraussetzungen: [Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started), Docker Desktop (die CLI startet `pg_dump` in einem Container), Datenbank-Passwort (Dashboard → Database → Settings; ggf. zurücksetzen).

Verbindung: Dashboard → **Connect** → „Session pooler“ (funktioniert über IPv4; die direkte Verbindung `db.czyrvicahqoxoceirvhv.supabase.co` ist im Free-Tarif nur über IPv6 erreichbar).

```bash
export DB_URL='postgresql://postgres.czyrvicahqoxoceirvhv:<PASSWORT>@<pooler-host>:5432/postgres'
D=sicherung_$(date +%Y-%m-%d); mkdir -p "$D"
supabase db dump --db-url "$DB_URL" -f "$D/roles.sql"  --role-only
supabase db dump --db-url "$DB_URL" -f "$D/schema.sql"
supabase db dump --db-url "$DB_URL" -f "$D/data.sql" --use-copy --data-only \
  -x "storage.buckets_vectors" -x "storage.vector_indexes"
```

Dazu die Logos sichern: Dashboard → Storage → `logos` → Ordner herunterladen (je Verein ein Ordner).

Die Sicherung enthält personenbezogene Daten und Passwort-Hashes: **nicht ins Repository**, nur privat aufbewahren.

## Wiederherstellung

### Fall A: Einzelne Daten falsch (häufigster Fall)

Kein Vollrestore. Die betroffenen Zeilen aus `data.sql` heraussuchen und per SQL gezielt korrigieren, z. B. eine Ergebniskorrektur über `admin_correct_result` (protokolliert und budgetkonsistent). `budget_ledger` und `change_log` sind unveränderbar; Fehler dort werden mit Gegenbuchungen (`korrektur`) ausgeglichen, nicht gelöscht.

### Fall B: Projekt verloren oder komplett beschädigt → neues Projekt

1. Neues Supabase-Projekt anlegen (Region eu-central-1 empfohlen).
2. Erweiterungen aktivieren: `pg_cron`, `pgcrypto` (Dashboard → Database → Extensions).
3. Wiederherstellen (Anleitung von Supabase, [Backup and Restore using the CLI](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore)):
   ```bash
   psql --single-transaction --variable ON_ERROR_STOP=1 \
     --file roles.sql --file schema.sql \
     --command 'SET session_replication_role = replica' \
     --file data.sql --dbname "$NEUE_DB_URL"
   ```
   `session_replication_role = replica` schaltet die Trigger beim Datenimport ab – wichtig, weil sonst die Lösch-/Änderungssperren, `freeze_participants` und die Berichts-Trigger beim Import greifen würden.
4. Teile außerhalb von `public` neu anlegen (Reihenfolge):
   - Auth-Trigger: den Block `create trigger on_auth_user_created …` aus `sql/migrations/chancenliga_01_schema.sql` ausführen.
   - Storage: `sql/migrations/chancenliga_06_logo_speicher.sql` ausführen (wiederholbar), dann die Logo-Dateien in denselben Pfaden (`<club_id>/logo-….png`) hochladen.
   - Cron: `sql/migrations/chancenliga_13_cron_auswertung.sql` ausführen.
5. Einstellungen aus `12_einstellungen.md` übertragen (Auth, Site-URL, Event-Trigger `ensure_rls` ist eine Projektoption).
6. In `index.html` `CONFIG.url` und `CONFIG.key` auf das neue Projekt ändern und veröffentlichen. Alle Nutzer melden sich neu an.
7. Prüfen: Fingerabdruck-Abfrage aus `06_tests.md` gegen die erwarteten Werte, Zeilenzahlen der Kerntabellen gegen die Sicherung, `select * from cron.job`, Testanmeldung, Tabelle der laufenden Saison.

### Fall C: Nur das Schema neu (ohne alte Daten)

Leeres Projekt, Erweiterungen aktivieren, dann alle Dateien aus `sql/migrations/` in Nummernreihenfolge ausführen (01–10, 12–17; nicht `sql/tools/…reset…`). Ersten Admin per SQL setzen (Ende von `chancenliga_01_schema.sql`).

## Probe

Eine Wiederherstellung wurde **noch nie geprobt** **[ungeprüft]**. Empfehlung: einmal eine Sicherung in ein zweites, kostenloses Supabase-Projekt einspielen und die Seite lokal mit dessen `CONFIG` testen.
