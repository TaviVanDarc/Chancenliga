# 06 – Tests

## Überblick

| Ebene | Werkzeug | Umfang | Ergebnis am 16.12.2026 |
|---|---|---|---|
| Datenbank (Spielregeln, Rechte, Geheimhaltung) | PostgreSQL 16 lokal + SQL-Testskripte | Migrationen 01–31 | **769 bestanden, 0 fehlgeschlagen** |
| Web-Push-Verschlüsselung | Node 22, `node`-Test gegen das Rechenbeispiel aus RFC 8291 Anhang A und VAPID-Signaturprüfung | `tests/push/webpush_test.mjs` prüft `supabase/functions/push-senden/webpush.js` | **bestanden** (Ergebnis identisch mit dem RFC) |
| Datenbank, nur Live-Stand | dasselbe, Migrationen 01–15 | ohne Tests für 0.9.5/0.9.7 | **314 bestanden, 0 fehlgeschlagen** |
| Oberfläche (Klickpfad) | Playwright/Chromium gegen lokalen Testserver | `vorbereitet/0.9.7/` und `vorbereitet/1.0/` | **49/49 (0.9.7) und 55/55 (1.0)** |

Jeder Test wurde am 16.12.2026 mit den Skripten in diesem Repository ausgeführt, nicht nur in der früheren Entwicklungsumgebung.

## SQL-Tests (`tests/sql/`)

| Datei | Inhalt |
|---|---|
| `00_supabase_mock.sql` | Bildet die für die Migrationen nötigen Teile von Supabase nach: Schema `auth` mit `auth.users` und `auth.uid()` (liest `request.jwt.claim.sub`), Rollen `anon`/`authenticated`, Schema `extensions` mit `pgcrypto`. **Kein** Storage, **kein** pg_cron. |
| `10_helpers.sql` | Schema `t` mit Ergebnistabelle `t.results`, Testnutzer (`admin@x.de`, `bmg@x.de` …), `t.as_(nutzer, sql)` führt SQL als dieser Nutzer mit Rolle `authenticated` aus, `t.check(name, bedingung, detail)` |
| `20_tests.sql` | die 71 Testfälle aus Abschnitt 11 des Regelwerks (Eingabeprüfung, Reservierung, Deadline, Versäumnis, Strafe, Inaktivität, Auswertung, Tabelle, Geheimhaltung, Korrektur, Protokoll) |
| `25_tests_woche.sql` | Spieltage pro Woche |
| `26_tests_vereine.sql` | Vereinsgründung, Eindeutigkeit, Logo, Admin-Rechte |
| `27_tests_praemie.sql` | Meisterprämie |
| `28_tests_zeitung.sql` | Zeitung, Berichte, Historie |
| `29_tests_08.sql` | 0.8: Spitznamen, Derbys, Meldungslaufzeiten, Meisterbericht |
| `31_tests_085.sql` | 0.8.5: Berichtsgewichte, Aufräumen |
| `32_tests_09.sql` | 0.9: Anmeldung, Umfragen, doppelte Runde, KI-Verein, Cron |
| `33_tests_091.sql` | 0.9.1: neue Spielberichte |
| `34_tests_095.sql` | 0.9.5 (K1–K31): Kommentare, Archiv, Korrekturmeldung, Mitglieder, Passwort |
| `35_tests_096.sql` | Interviews (I1–I52 u. a.) |
| `37_tests_100.sql` | 1.0 (M1–M12, V1–V15, C1–C14, F1–F6, A1–A13, S1–S4, T1–T9, P1–P7): Löschen, Übernahme, Chat, Rückmeldungen, Admin-Hinweise an Spielkonto, Schlagzeilen Meister/Neuling, Sensation, Verfolgerduell |
| `38_tests_ligen.sql` | 1.5 Teil 1 (L1–L17): Ligen anlegen, Zuordnung, zwei Ligen gleichzeitig, eine laufende Saison je Liga, Meister nur oberste Liga, Vorsaison je Liga |
| `39_tests_liga_admins.sql` | 1.5 Teil 2 (LA1–LA22): Ernennen, eigene Liga verwalten, fremde Liga gesperrt, letzter Spieltag nur Haupt-Admin, Derbys nur innerhalb der Liga, keine Mitglieder-/Passwortrechte, keine fremden Abgaben |
| `40_tests_spielzeit.sql` | 1.5 Teil 3 (Z1–Z25): Vorsaison mit zwei Ligen, Auf-/Abstieg, Überlauf auf neue 3. Liga, Nachmeldung, Verschieben, KI bei ungerader Zahl, gemeinsames Finale, gemeinsamer Start, Prämien aus der eigenen Vorsaison |
| `41_tests_zweiter_verein.sql` | 1.5 Teil 4 (W1–W18): zweiter Verein per Antrag, nur anderes System, kein dritter, Übernahme als zweiter Verein, Vereinsangabe nötig, Anmeldung im Heimsystem |
| `42_tests_pokal.sql` | 1.5 Teil 5 (K1–K31): Elfmeterschießen (vorzeitig, Sudden Death, fehlende Abgaben), Anlage mit Vorrunde und Freilosen, Termine, Abgabeprüfung, Geheimhaltung, regulärer Sieg mit Bonus, Elfmeter, Schätzfrage, weitere Stufen bis zum Los, KI, Berichte, Finale |
| `43_tests_liga_inhalte.sql` | 1.5 Teil 6 (I1–I23): Meldungen/Umfragen je Liga durch Liga-Admins, Abstimmen/Kommentieren nur in der eigenen Liga, Liga-Chats getrennt, Haupt-Admin sieht alle, Welt-Chat für alle |
| `44_tests_ligen_verwalten.sql` | 1.5 Teil 7 (G1–G12): Systeme und Ligen anlegen nur durch den Haupt-Admin, Übersichten, Liga-Admins lesen Teilnehmer der eigenen Liga, fremde Abgaben bleiben gesperrt |
| `45_tests_ki_pool.sql` | 2.0 Teil 1 (P1–P20): Startbestand, Ziehung mit Ausschluss und Deaktivierung, Verwaltung nur Haupt-Admin, Vereine nicht löschbar, Pool-Vereine nie in Liga-Saisons, ohne Manager, nicht übernehmbar, Ein-Klick-Plan nimmt nur Liga-KI |
| `46_tests_cl_qualifikation.sql` | 2.0 Teil 2 (Q0–Q12, W1–W16): Plätze je Systemgröße, Pokalsieger/-finalist/Dritter, Lostöpfe mit Gästen, einmalige Anlage, ohne Vorsaison keine CL, Wahl bei zwei Vereinen mit Nachrücker, Automatik ohne Wahl, Rechte |
| `47_tests_cl_spielbetrieb.sql` | 2.0 Teil 3 (C1–C20, G1–G4, P1–P3): Termine, Auslosung nur Admin und Topf gegen Topf, Heimrecht getauscht, Abgaberegeln, Geheimhaltung, KI-Abgaben, Hin- und Rückspiel, Halbfinale frei gelost, Verschieben, Finale und Ende, Gleichstand (Elfmeter, Schätzfrage, Rest-Chancen, keine Auswärtstorregel), Prämie einmalig |
| `48_tests_supercup.sql` | 2.0 Teil 4 (S1–S18): Teilnehmer je System, Pokalfinalist, Vizemeister ohne Pokal, Mindestvorlauf, Abgaberegeln, Joker mit Buchung, Spielverlauf, 2:0 bei einseitiger Abgabe, Aktivität, Elfmeterschießen, KI, Titel, Rechte |
| `49_tests_cl_supercup_zeitung.sql` | 2.0 Teil 5 (Z1–Z16): Torbeschreibung, CL-Berichte zu allen Spielen ohne Platzhalter, Hinspiel-/Final-Kategorien, Wende mit Gesamtergebnis, Supercup-Berichte, Lesen für Spieler, Erinnerungen (CL-Wahl nur am Entscheidungstag, Supercup), Ergebnis-Push |
| `36_tests_push.sql` | Push (U1–U28): Abo, Einstellungen, Rechte, alle Anlässe, Zusammenfassen von Doppelspieltagen, Versand mit nachgebildetem pg_net/Vault, Entfernen abgelaufener Abos |

Prinzip: Jede Prüfung schreibt eine Zeile in `t.results`. Fehlschläge erscheinen zusätzlich als `NOTICE: FAIL …`. Bricht eine Testdatei mit einem SQL-Fehler ab, zeigt der Runner die `ERROR`-Zeile an (vorher wurde sie verschluckt; erkennbar an einer zu niedrigen Gesamtzahl).

### Ausführen

Voraussetzungen: PostgreSQL 16 (live läuft 17.12; Lauf auf 17 [ungeprüft]), `psql`, Erweiterung `pgcrypto` verfügbar, ein Benutzer mit Recht, Datenbanken anzulegen.

```bash
export PGHOST=/pfad/zum/socket-oder-host   # Standard im Skript: /tmp/pg
export PGUSER=postgres
tests/run_sql_tests.sh        # alles bis Migration 17
tests/run_sql_tests.sh 15     # nur Live-Stand 0.9.2
```

Das Skript legt die Datenbank `chancenliga_test` neu an, spielt den Mock und die Migrationen ein (ab 04 jeweils **zweimal**, um die Wiederholbarkeit zu prüfen) und führt jede Testdatei direkt nach der Migration aus, deren Stand sie prüft (20–33 nach 15, 34 nach 16, 35 nach 17, 36 nach 18, 37 nach 19). Grund: 1.0 ändert bewusst die Schlagzeilen an Spieltag 1–5, ältere Tests prüfen das Verhalten ihrer Version. Exit-Code ≠ 0, wenn eine Prüfung fehlschlägt.

## Oberflächentest (`tests/web/`)

- `server.py` – kleiner HTTP-Server: liefert den Webordner aus und beantwortet `/api/rpc`, `/api/select`, `/api/login`, `/api/signup`, `/api/upload`, `/api/password`, indem er SQL als der angemeldete Testnutzer gegen die lokale Datenbank ausführt (Rolle `authenticated`, also mit RLS). Logos landen in `/tmp/cl_storage`; der Upload bildet die Storage-Policy (Ordner = eigener Verein oder Admin, nur PNG/JPG, höchstens 1 MB) nach. Die Test-Anmeldung prüft **kein Passwort**, nur die E-Mail.
- `flow.py` – Playwright-Skript. Spritzt `window.CHANCENLIGA_TEST_API` in die Seite, damit sie statt Supabase den Testserver nutzt, und klickt 55 Schritte (1.0), 60 Schritte (1.5) bzw. 61 Schritte (2.0) als Admin, mehrere Manager und in Handygröße durch (Saison anlegen, Spielplan, Start, Abgaben, Auswertung, Zeitung, Kommentare, Archiv, Interviews, Fragenkatalog, Mitglieder, Passwort, Handy-Menü …). Prüft zusätzlich Datenbankzustände per `psql`. Bildschirmfotos nach `tests/web/shots/`.
- `run_web_test.sh [webordner]` – baut die Datenbank `chancenliga_web`, startet den Server und den Klickpfad. Standard-Webordner: `vorbereitet/0.9.7`.

Voraussetzungen: Python 3, `pip install playwright`, `playwright install chromium`.

Hinweise:
- `flow.py` erwartet die Versionsnummer aus `EXPECT_VERSION` (`run_web_test.sh` setzt sie nach dem Ordnernamen: 0.9.7, 1.0, 1.5 oder 2.0). Nur bei 1.5 läuft zusätzlich der Teil Spielzeit/Ligen/Pokal/Liga-Chat/Liga-Admin/zweiter Verein. Push wird im Klickpfad über Platzhalter im `TEST_API` simuliert (kein echter Service Worker); echter Versand ist nur live prüfbar (Knopf „Testnachricht senden“).
- In der Ausgabe stehen „Konsole: Failed to load resource … 400“. Der Testserver antwortet auf jede abgelehnte RPC mit HTTP 400; der Klickpfad löst absichtlich Ablehnungen aus. Die Meldungen wurden nicht einzeln den Schritten zugeordnet **[ungeprüft im Detail]**, keiner der 48 Schritte schlägt fehl.
- Die Stände 0.9.5 und 0.9.2 haben keinen eigenen Klickpfad im Repository; `flow.py` ist auf 0.9.7 geschrieben.

## Live-Prüfungen (nach jeder Migration empfohlen)

Rechte und Funktionen live gegen das Repository vergleichen – Fingerabdruck-Abfrage, lokal und live ausführen und die Ergebnisse vergleichen:

```sql
with x as (
  select 'F' k, p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' n,
         md5(regexp_replace(pg_get_functiondef(p.oid),'\s+','','g')) h
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname = 'public' and p.proname <> 'rls_auto_enable'
  union all select 'T', table_name||'.'||column_name, md5(data_type||coalesce(column_default,'')||is_nullable)
    from information_schema.columns where table_schema = 'public'
  union all select 'P', tablename||'.'||policyname, md5(coalesce(qual,'')||coalesce(with_check,'')||cmd)
    from pg_policies where schemaname = 'public'
  union all select 'I', indexname, md5(indexdef) from pg_indexes where schemaname = 'public'
)
select k, count(*), md5(string_agg(n||' '||h, '|' order by n||' '||h)) from x group by k order by k;
```

Achtung: Kommentare in Funktionen verändern den Fingerabdruck `F` (siehe `02_datenbank.md`).

## Lücken in der Testabdeckung

- Supabase Auth (echte Registrierung, Mail-Bestätigung, Sitzungen), Storage-Policies, pg_cron-Zeitplan und Live-Tabellenrechte werden lokal **nicht** getestet.
- Service Worker / Installierbarkeit der Web-App: nur kurz geprüft (Registrierung, Manifest mit 3 Symbolen, Symbol erreichbar), kein Offline-Test.
- Keine Last- oder Nebenläufigkeitstests außer den Sperren in der Auswertung und Abgabe (Regelwerk-Testfälle zu doppelter Auswertung).
- Kein automatischer Test für die Live-Seite 0.9.2 selbst (nur deren Datenbank).
- Tests mit Zufall (Spielplan, KI) prüfen Eigenschaften, keine festen Werte; eine Prüfung, die eine bestimmte Paarung voraussetzt, kann je Lauf anders ausgehen.
- Es gibt keine CI; Tests laufen nur von Hand.
