# 07 – Installation und Betrieb

## Produktionsumgebung

| Teil | Wo | Zugang |
|---|---|---|
| Webseite | GitHub Pages aus Repository `TaviVanDarc/Chancenliga`, Branch `main`, Hauptordner; Datei `.nojekyll` vorhanden | Schreibrecht auf das Repository (Projektinhaber) |
| Datenbank, Auth, Storage, Cron | Supabase-Projekt `czyrvicahqoxoceirvhv` | Supabase-Dashboard (Projektinhaber) |
| Domain | `chancenliga.de`, registriert bei INWX | Projektinhaber |
| Adresse heute | https://tavivandarc.github.io/Chancenliga/ | |

Stand 16.12.2026 live: 9 Konten in `auth.users`, Saison 1 läuft (8 Vereine), letzter Spieltag am 14.01.2027 laut Spielplan **[ungeprüft, vom Projektinhaber genannt]**.

### Domain chancenliga.de (aktiv seit 16.12.2026)

Erledigt am 15./16.12.2026: DNS bei INWX zeigt auf GitHub Pages (4 A-Einträge `185.199.108–111.153`, 4 AAAA-Einträge `2606:50c0:8000–8003::153`, `www` als CNAME auf `tavivandarc.github.io`), Domain im GitHub-Konto verifiziert (TXT-Eintrag `_github-pages-challenge-tavivandarc`). Aufruf von http://chancenliga.de liefert derzeit die GitHub-404-Seite – das ist richtig, solange die Domain im Repository nicht eingetragen ist.

Aktivieren (geplant zusammen mit 0.9.5):
1. Datei `CNAME` mit Inhalt `chancenliga.de` im Hauptordner anlegen (oder Repository → Settings → Pages → Custom domain).
2. Warten, bis GitHub das Zertifikat ausgestellt hat, dann „Enforce HTTPS“ einschalten (Settings → Pages).
3. Supabase → Authentication → URL Configuration: Site URL `https://chancenliga.de`, Redirect-URLs ergänzen (wichtig für spätere Mail-Links wie „Passwort vergessen“).
4. Spieler informieren: Anmeldung und Web-App hängen an der Adresse, jeder meldet sich **einmal neu an** und installiert die App neu. Die alte Adresse leitet GitHub automatisch weiter.
5. Push-Abos (ab 0.9.7) hängen ebenfalls an der Adresse – deshalb Umzug **vor** Push.

## Konfiguration

Die Anwendung liest **keine Umgebungsvariablen**. Die einzige Konfiguration steht oben im Skript von `index.html`:

```js
const CONFIG = {
  url: 'https://czyrvicahqoxoceirvhv.supabase.co',
  key: 'sb_publishable_…',   // Publishable Key – öffentlich, darf im Code stehen
};
```

`.env.example` im Hauptordner beschreibt die Variablen der **Testskripte** und dient als Merkzettel. Der `service_role`-/Secret-Key wird nirgends benötigt und darf nie ins Repository oder in den Browser.

## Lokal starten

**Achtung:** Wird `index.html` einfach lokal geöffnet oder über einen lokalen Webserver ausgeliefert, spricht sie mit der **Live-Datenbank**. Jede Aktion ist dann echt.

Gefahrlos lokal entwickeln (eigene Datenbank, keine Live-Daten):

1. PostgreSQL 16 lokal starten (Beispiel mit Socket in `/tmp/pg`):
   ```bash
   mkdir -p /tmp/pg && initdb -D /tmp/pg/data -U postgres
   pg_ctl -D /tmp/pg/data -l /tmp/pg/pg.log -o "-k /tmp/pg -c listen_addresses=" start
   export PGHOST=/tmp/pg PGUSER=postgres
   ```
2. Datenbank aufbauen und Tests ausführen: `tests/run_sql_tests.sh`.
3. Oberfläche gegen die lokale Datenbank: `tests/web/run_web_test.sh` führt den Klickpfad aus. Für Handarbeit den Server allein starten (`python3 tests/web/server.py chancenliga_web vorbereitet/0.9.7`) und `http://127.0.0.1:8765/index.html` öffnen; vorher im Browser `window.CHANCENLIGA_TEST_API` setzen – am einfachsten, indem man den `TEST_API`-Block aus `tests/web/flow.py` per Playwright oder Konsole einspritzt. Anmelden mit einer Test-E-Mail aus `tests/sql/10_helpers.sql`; das Passwort wird nicht geprüft.

## Datenbank-Migrationen einspielen

Regel des Projektinhabers: **jede Live-Änderung vorher ankündigen**, und Regeländerungen nur nach Freigabe.

1. Lokal: Migration schreiben (`sql/migrations/chancenliga_NN_….sql`, wiederholbar), Tests ergänzen, `tests/run_sql_tests.sh` grün.
2. Live einspielen: Supabase → SQL Editor → Datei komplett einfügen → Run. (Bisher wurden ab 05 die Migrationen über die Supabase-Schnittstelle `apply_migration` eingespielt; dann erscheinen sie in der Migrationshistorie.)
3. Danach Fingerabdruck-Vergleich aus `06_tests.md` und kurze Sichtprüfung im Browser.
4. Reihenfolge bei Releases: **erst Datenbank, dann Seite**. Die alte Seite funktioniert mit der neuen Datenbank weiter (Migrationen fügen nur hinzu), die neue Seite nicht mit der alten Datenbank.
5. Zeitpunkt: nicht zwischen 19:55 und 20:15 Uhr (Abgabeschluss/Auswertung).

## Deployment der Seite

`index.html` (und für die Web-App `manifest.webmanifest`, `sw.js`, `icons/`) im Hauptordner von `main` ersetzen und pushen. GitHub Pages veröffentlicht innerhalb weniger Minuten. Danach im Browser neu laden (ab 0.9.5 lädt der Service Worker „network first“, alte Stände bleiben also nicht hängen **[nach Domainwechsel ungeprüft]**).

### Release-Checkliste 0.9.5 (geplant 17.12.2026 nach 20:05 Uhr)

1. Auswertung von Spieltag 4 abwarten und prüfen. Vorher bzw. jetzt: Datensicherung nach `11_wiederherstellung.md`.
2. Migration 16 live einspielen.
3. In `vorbereitet/0.9.5/index.html`: `DATUM_095` auf das echte Datum setzen; auf der Updates-Seite steht bei 1.0 noch „zum Saisonende“ → auf „Anfang Januar“ ändern.
4. `vorbereitet/0.9.5/index.html`, `manifest.webmanifest`, `sw.js` in den Hauptordner kopieren (die `icons/` liegen schon dort; im Ordner `vorbereitet/` selbst fehlen sie, dort werden die Symbole also nicht angezeigt), pushen.
5. Domain aktivieren (siehe oben).
6. Regelwerk um die 0.9.5-Regeln ergänzen (Projektinhaber-Dokument).

### Release-Checkliste 0.9.7 (Interviews + Push)

1. Erst nachdem 0.9.5 ein bis zwei Auswertungen fehlerfrei gelaufen ist.
2. Versionsnummer ist in Seite, Updates-Seite und Klickpfad schon auf 0.9.7; beim Release `DATUM_097` auf das echte Datum setzen.
3. Datensicherung.
4. Migration 17, dann 18 live einspielen (18 legt pg_net an und die Cron-Jobs `chancenliga_push`, `chancenliga_erinnerung`).
5. Vault-Einträge anlegen (Werte **nicht** ins Repository): `select vault.create_secret('<zufälliges Geheimnis>', 'push_secret');` und `select vault.create_secret('https://czyrvicahqoxoceirvhv.supabase.co/functions/v1/push-senden', 'push_url');`
6. Edge Function `push-senden` aus `supabase/functions/push-senden/` bereitstellen (JWT-Prüfung **aus**, die Funktion prüft selbst den Kopf `x-push-secret`) und ihre Secrets setzen: `PUSH_SECRET` (wie im Vault), `VAPID_PUBLIC_KEY` (steht auch in `CONFIG.vapid` der Seite), `VAPID_PRIVATE_KEY` (nur beim Projektinhaber/in Supabase).
7. Seite: `vorbereitet/0.9.7/index.html` und `sw.js` in den Hauptordner (Cache-Name ist schon `chancenliga-v2`).
8. Live testen: unter „Mein Verein“ einschalten → „Testnachricht senden“ → kommt innerhalb einer Minute. Fehlersuche: `select * from public.push_batches order by created_at desc limit 5;` und `select status_code, content from net._http_response order by created desc limit 5;`
9. Doku aufräumen (Andis Wunsch vom 17.12.: keine Übergabe, Claude bleibt am Projekt): reine Übergabe-Teile löschen, den Rest als schlanke Projektdoku nach `docs/projekt/` umziehen.

### Release-Checkliste 1.0

1. Frühestens zwei Auswertungen nach 0.9.7. Datensicherung.
2. Migration 19 live einspielen (legt den Cron-Job `chancenliga_chat_aufraeumen` an).
3. Supabase → Authentication → Emails: Vorlage „Reset Password“ auf Deutsch umstellen (Standard ist Englisch). Der eingebaute Mailversand ist stark begrenzt; für wenige Passwort-Mails reicht er.
4. `vorbereitet/1.0/index.html` und `sw.js` in den Hauptordner, `DATUM_100` auf das echte Datum setzen.
5. Live prüfen: Chat, „Passwort vergessen?“ mit einer eigenen Adresse, Rückmeldung, Admin-Hinweise an Andis Spielkonto (Verwaltung → Mitglieder), Meisterschale (erscheint erst nach dem ersten Saisonende).
6. Regelwerk um die 1.0-Regeln ergänzen.

## Rollback

- **Seite:** `git revert` des Release-Commits (oder alte `index.html` zurückkopieren) und pushen. Die Live-Seite 0.9.2 liegt in der Git-Historie (Commit `03cedaa`).
- **Datenbank:** Es gibt **keine Rückwärts-Migrationen**. Migrationen fügen fast nur hinzu; die alte Seite läuft mit der neueren Datenbank weiter, daher genügt meist das Zurücksetzen der Seite. Falls Daten beschädigt wurden: Vorwärtskorrektur per neuer Migration oder Wiederherstellung aus einer Supabase-Sicherung. Der Free-Tarif hat **keine automatischen Sicherungen** – vor jeder Migration eine eigene Sicherung ziehen, Anleitung in `11_wiederherstellung.md`.
- `sql/tools/chancenliga_11_reset_GEFAEHRLICH.sql` löscht alle Spieldaten und Konten außer dem Admin. **Nie im laufenden Betrieb ausführen.**

## Betriebliche Routine

- Täglich 20:05 Uhr läuft die Auswertung automatisch. Prüfen: Supabase → Database → Cron (Job `chancenliga_auswertung`), oder `select * from cron.job_run_details order by start_time desc limit 5;`
- Fällt eine automatische Auswertung aus, kann der Admin in der Verwaltung von Hand auswerten.
- Admin-Konto: `profiles.is_admin = true` (per SQL).
