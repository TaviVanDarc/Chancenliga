# 02 – Datenbank und Backend (Supabase)

Projekt-Referenz: `czyrvicahqoxoceirvhv` (URL `https://czyrvicahqoxoceirvhv.supabase.co`). Region eu-central-1, Tarif **Free**, PostgreSQL 17.12 (geprüft über die Supabase-Verwaltungsschnittstelle).

Das vollständige Schema ergibt sich aus `sql/migrations/` (live: 01–18, Stand 18.12.2026; 11 ist nur ein Wartungsskript unter `sql/tools/`). Abgleich live gegen lokal per Fingerabdruck (`06_tests.md`). Eine Gesamtdatei folgt nach 1.5 (Aufräumplan in `08_weiterentwicklung.md`).

Dieses Dokument erklärt Zusammenhänge und Geschäftslogik.

## Abgleich Live ↔ Repository (geprüft am 16.12.2026)

Eine lokale Datenbank aus den Migrationen 01–15 wurde per Fingerabdruck mit der Live-Datenbank verglichen:

| Objektart | Ergebnis |
|---|---|
| Tabellenspalten (129), Indizes (30), RLS-Policies (13), Ausführungsrechte der Funktionen | identisch |
| Funktionen (75) | identisch bis auf **Kommentarzeilen** in 4 Funktionen (`_club_vars`, `_extra_report`, `_generate_season_report`, `admin_start_season`). Live fehlen dort SQL-Kommentare; der ausführbare Code ist gleich. |
| Zusätzlich live | Funktion `rls_auto_enable()` mit Event-Trigger `ensure_rls`: eine Supabase-Projekteinstellung, die bei jeder neuen Tabelle in `public` automatisch RLS einschaltet. Nicht Teil der Migrationen. |
| Tabellenrechte | weichen ab (lokale Testumgebung vergibt andere Standardrechte als Supabase). Live-Stand siehe unten. |

Stand nach dem 16.12.2026: Migration 16 ist live (Release 0.9.5), 17 und 18 sind **nicht** live.

## Migrationen (Reihenfolge)

Alle Dateien liegen in `sql/migrations/`. Ausführung in Nummernreihenfolge.

| Nr. | Datei | Inhalt | Live | In Supabase-Migrationshistorie |
|---|---|---|---|---|
| 01 | `chancenliga_01_schema.sql` | Grundschema, RLS, Lösch-/Änderungssperren, Auth-Trigger | ja | nein (über den SQL-Editor ausgeführt) |
| 02 | `chancenliga_02_funktionen.sql` | Spielregeln als Funktionen (Abgabe, Auswertung, Strafe, Tabelle, Spielplan, Korrektur) | ja | nein |
| 03 | `chancenliga_03_ergaenzung.sql` | Ein Spiel pro Verein und Spieltag | ja | nein |
| 04 | `chancenliga_04_spieltage_pro_woche.sql` | Spieltage pro Woche einstellbar | ja | nein |
| 05 | `chancenliga_05_vereine_bonus.sql` | Eigene Vereine, Bonus | ja | ja |
| 06 | `chancenliga_06_logo_speicher.sql` | Storage-Bucket `logos` und Upload-Policy | ja | ja |
| 07 | `chancenliga_07_meisterpraemie.sql` | Meisterprämie | ja | ja |
| 08 | `chancenliga_08_zeitung_historie.sql` | Zeitung, Spielberichte, ewige Tabelle, Meisterliste | ja | ja |
| 09 | `chancenliga_09_version_08.sql` | Spitznamen, Derbys, Meldungslaufzeit, Meisterbericht, neue Berichte | ja | ja |
| 10 | `chancenliga_10_version_085.sql` | Berichtsgewichte, Aufräumen abgelaufener Meldungen | ja | ja |
| 11 | `sql/tools/chancenliga_11_reset_GEFAEHRLICH.sql` | **Löscht alle Spieldaten und Konten außer Admin.** Kein Schema. Nur vor dem öffentlichen Start benutzt. Nie wieder ausführen. | – | – |
| 12 | `chancenliga_12_version_09.sql` | Anmeldephase, Umfragen, doppelte Runde, KI-Verein, Cron-Auswertungsfunktion | ja | ja |
| 13 | `chancenliga_13_cron_auswertung.sql` | pg_cron-Job (aus der Migrationshistorie rekonstruiert) | ja | ja |
| 14 | `chancenliga_14_version_091.sql` | Weitere Spielberichte | ja | ja |
| 15 | `chancenliga_15_version_092.sql` | Ganze Saison im Voraus planbar | ja | ja |
| 16 | `chancenliga_16_version_095.sql` | Kommentare, Tabelle nach Spieltag (Archiv), Zeitungen beim Saisonstart leeren, Meldung bei Ergebniskorrektur, Mitgliederverwaltung/Passwort setzen | **nein** | – |
| 17 | `chancenliga_17_version_096.sql` | Interviews (Harry Hirsch), Meistertipp, Interview-Prämie (Release heißt 0.9.7) | **nein** | – |
| 18 | `chancenliga_18_push.sql` | Push-Benachrichtigungen: Tabellen `push_subscriptions`, `push_prefs`, `push_queue`, `push_batches`; Anlässe (Erinnerung 14 Uhr, Zeitung, Harry, Kommentar, Registrierung, Test); Versand `_push_flush` über pg_net an die Edge Function `push-senden`; Cron-Jobs `chancenliga_push` (jede Minute) und `chancenliga_erinnerung` (12/13 UTC) | **nein** | – |
| 19 | `chancenliga_19_version_100.sql` | 1.0: Mitglieder löschen (Profil bleibt, Anmeldung gesperrt, Verein frei), Vereinsübernahme per Antrag (`club_requests`), Chat Welt/Liga mit 30-Tage-Löschung (`chat_messages`, Cron `chancenliga_chat_aufraeumen`), Rückmeldungen (`feedback`), Admin-Hinweise zusätzlich an ein Spielkonto (`admin_push_cc`, `_admin_push_targets`), Schlagzeilen Meister/Liganeuling an Spieltag 1–5 (`_start_report`, Gewicht 99 − 7·(Spieltag−1)) | **nein** | – |
| 20 | `chancenliga_20_ligen.sql` | 1.5 Teil 1: Ligasysteme (`league_systems`), Ligen (`leagues`, Ebene 1 = oberste), Liga-Admins (`league_admins`); `seasons.league_id` (Standard: oberste Liga des ersten Systems, Bestand → Liga „Chancenliga“), Saisonname je Liga eindeutig, je Liga höchstens eine laufende Saison; `_prev_season` je Liga; Meister/ewige Tabelle nur oberste Liga (`champions`, `eternal_table(p_system)`), `league_winners` für alle Ligen; Meisterbericht unterer Ligen nennt die Liga; Anmeldephase erst, wenn keine Liga mehr läuft | **nein** | – |
| 21 | `chancenliga_21_liga_admins.sql` | 1.5 Teil 2: Liga-Admins. `_require_league_admin(liga)` (Haupt-Admin oder Admin dieser Liga, Cron frei) in: Spieltag auswerten/verschieben (nicht den letzten), Ergebnis korrigieren, Spielplan, Spieltage pro Woche, Interview-Regeln/-Liste/-Ansetzen, Derbys (nur innerhalb der Liga), Wiedereinstieg. Neu: `admin_set_league_admin`, `admin_league_admins`, `my_admin_leagues`, `league_rename`, `is_league_admin`. Liga-Admins sind keine Admins (`is_admin` falsch) und sehen fremde Abgaben nicht | **nein** | – |
| 22 | `chancenliga_22_spielzeit.sql` | 1.5 Teil 3: Spielzeiten (`periods`, `seasons.period_id`; Bestand: je Saisonname eine Spielzeit), Auf-/Abstieg je Saison (`promote`, `relegate`, `league_set_movement`), `admin_prepare_period` (Verteilung nach Tabelle, Neue unten, > 14 → Überzählige eine Liga tiefer bzw. neue Liga gleichmäßig), `admin_move_club`, `admin_reset_schedule`, `admin_plan_period` (alle Ligen, KI bei ungerader Zahl, gemeinsames Saisonfinale, Termine Supercup/Pokal-/CL-Finale), `admin_start_period`; `admin_start_season` zahlt Prämien je Verein aus dessen Vorsaison (auch nach Auf-/Abstieg), `_iv_payout_club`; Löschschutz erlaubt Saisons/Spieltage/Spiele in Planung; Trigger `season_period` für den alten Weg | **nein** | – |
| 23 | `chancenliga_23_zweiter_verein.sql` | 1.5 Teil 4: zweiter Verein. `clubs.system_id` (Heimsystem), Eindeutigkeit `manager_id` aufgehoben; Trigger `club_managers`: höchstens 2 Vereine je Konto, nie im selben System (`_club_system`); `_resolve_club(null)` verlangt bei 2 Vereinen die Angabe; Anträge `club_requests.kind` (`uebernahme`/`neu`), `request_second_club`, `admin_decide_club_request` legt neuen Verein an; `admin_club_requests`/`my_club_request` mit Art und System; Anmeldung ins Heimsystem (legt bei Bedarf die Saison der untersten Liga an); `admin_set_club_system`; Vorbereitung nutzt das Heimsystem | **nein** | – |
| 24 | `chancenliga_24_pokal.sql` | 1.5 Teil 5: Pokal je System und Spielzeit (`cups`, `cup_rounds`, `cup_clubs`, `cup_matches`, `cup_submissions` geheim bis zur Auswertung, `cup_reports`). Anlage beim Start der Spielzeit (`_cup_create`, Termine zwischen den Ligaspieltagen, Finale am `pokal_final_at`), Auslosung je Runde mit Vorrunde/Freilos (−3), Budget 3 je Runde + 1, Bonus-Chance bei Sieg in 90 Minuten, `cup_submit` (Chancen, 10 Schüsse, 10 Sprünge, Schätzzahl), `_cup_evaluate_round` (Elfmeter → Schätzfrage → Restchancen → Abgabezeit → Aktivität → Los), KI gibt selbst ab, Berichte mit Varianten (Hilde Hirsch), Push mit Ergebnis und 14-Uhr-Erinnerung, Cron `chancenliga_pokal`, `cup_overview`, `my_cup`, `admin_cup_evaluate`, `admin_move_cup_round` | **nein** | – |
| 25 | `chancenliga_25_liga_inhalte.sql` | 1.5 Teil 6: `news.league_id`, `polls.league_id`, `chat_messages.league_id` (leer = alle Ligen). Meldungen/Umfragen: Haupt-Admin oder Admin der Liga (`_require_content_admin`), Saison muss zur Liga passen; Abstimmen und Kommentieren nur für Mitglieder der Liga (`_user_in_league`, `_target_league`), Pokalberichte (`pokal`) für Pokalteilnehmer; Liga-Chat je Liga (`chat_send/chat_list` mit `p_league`, ohne Angabe die eigene Liga), Haupt-Admin sieht alle; `leagues_overview`, `league_chat_enabled` | **nein** | – |
| 26 | `chancenliga_26_ligen_verwalten.sql` | 1.5 Teil 7: `admin_create_system`, `admin_create_league`, `admin_leagues()` und `admin_period_overview()` für die Verwaltungsseiten; `v_news` mit `league_id`; Fragenkatalog lesbar für Liga-Admins; Leseregel `season_clubs`: Liga-Admins sehen die Teilnehmer ihrer Liga (Abgaben und Buchungen bleiben gesperrt). |
| 27 | `chancenliga_27_ki_pool.sql` | 2.0 Teil 1: internationaler KI-Pool. `clubs.international`, `clubs.pool_active` (Prüfung: international ⇒ KI, ohne Manager, ohne System, nicht angemeldet), Startbestand 9 Vereine, `_ki_pool_draw(n, ausschließen)`, `admin_ki_pool()`, `admin_ki_pool_save(…)`; `admin_plan_period` nimmt für ungerade Ligen nie einen Pool-Verein; Trigger `season_clubs_no_international`. |
| 28 | `chancenliga_28_cl_qualifikation.sql` | 2.0 Teil 2: CL-Qualifikation. Tabellen `champions_leagues` (je Spielzeit, Status qualifikation/laufend/beendet, Budget 16), `cl_clubs` (Topf, Quelle, Tabellenplatz, abgegeben), `cl_choices`; `_cl_qualify_system` (2 Plätze, ab 10 Vereinen 3; Meister, Pokalsieger bzw. -finalist, Tabelle), `_cl_create` (aus der vorigen Spielzeit, höchstens 2 Systeme, Gäste aus dem Pool), Wahl bei zwei Vereinen `cl_choose`/`admin_cl_choose` mit Nachrücker, Automatik `_cl_auto_choose`, `my_cl_choice`, `admin_cl_overview`; `admin_start_period` legt die CL mit an. |
| 29 | `chancenliga_29_cl_spielbetrieb.sql` | 2.0 Teil 3: CL-Spielbetrieb. Tabellen `cl_rounds` (5 Runden), `cl_ties` (Paarungen mit Elfmeter, Schätzzahl, Entscheidung), `cl_matches`, `cl_submissions` (geheim); `_cl_schedule` (Runden 1–4 zwei Tage nach Ligaspieltagen, Finale am `cl_final_at`), `_cl_draw_qf` (Automatik-Wahl, Topf 1 gegen 2), `_cl_draw_next` (Halbfinale frei, Finale), `cl_submit` (Elfmeter erst im Rückspiel/Finale, Budget 16), `_cl_ai`, `_cl_decide_tie` (Summe, keine Auswärtstorregel, Gleichstand-Reihenfolge wie Pokal), `_cl_evaluate_round`, `_cl_payout` (Sieger +3, Finalist +1 ins Ligabudget der nächsten Saison), `admin_cl_draw/_evaluate`, `admin_move_cl_round`, `_cron_cl` (Auslosung 3 Tage vor dem Viertelfinale, Auswertung 20 Uhr; Cron-Job `chancenliga_cl`), `cl_overview`, `my_cl`; `admin_start_period` plant die CL-Termine und zahlt die CL-Prämie der Vorsaison aus. |
| 30 | `chancenliga_30_supercup.sql` | 2.0 Teil 4: Supercup je Ligasystem. Tabellen `supercups` (Meister gegen Pokalsieger/-finalist/Vizemeister, Spielverlauf `play_log`, Elfmeter, Schätzzahl, Entscheidung) und `supercup_submissions` (7 Angriffe F/M/L, 7 Abwehr D/R/A, Joker, Elfmeter, Schätzzahl); `_supercup_create` (Termin `supercup_at`, mindestens 12 Stunden Vorlauf), `supercup_submit` (Joker nur mit freier Liga-Chance), `_supercup_ai`, `_supercup_evaluate` (Joker bucht −1 im Ligabudget, nur einer abgegeben = 2:0, Gleichstand ohne Rest-Chancen), `admin_supercup_evaluate`, `admin_move_supercup`, `_cron_supercup` (Cron-Job `chancenliga_supercup`), `supercup_overview`, `my_supercup`, `supercup_titles`; `_missed_in_period` zählt jetzt Liga, Pokal, CL und Supercup; `admin_start_period` legt den Supercup mit an. |
| 31 | `chancenliga_31_cl_supercup_zeitung.sql` | 2.0 Teil 5: Zeitung und Push. Tabellen `cl_reports`, `supercup_reports`; Texte `_cl_texts` (Hinspiel Sieg/klar/Remis, weiter/knapp/Wende, Gleichstand-Arten, Finale) und `_supercup_texts` (Sieg, klar, versäumt, Elfmeter, Glück), `_supercup_goal_text` (Tore nach Angriffsart und Joker), `_cl_report`, `_supercup_report`, `_cl_push`, `_supercup_push`; `_cl_evaluate_round` und `_supercup_evaluate` komplett neu mit Bericht und Push; `_push_reminder` neu mit CL, Supercup und Erinnerung an die CL-Wahl nur am Entscheidungstag um 14 Uhr (Andis Wunsch vom 21.12.2026); `cl_reports()`, `supercup_reports()`. |

Eigenschaften:
- Ab 04 sind alle Migrationen **wiederholt ausführbar** (`create or replace`, `if not exists`, Positionsprüfungen). 01–03 sind es nicht.
- Spätere Migrationen ersetzen Funktionen aus früheren (`create or replace`). Maßgeblich ist immer die zuletzt ausgeführte Fassung. Einige Migrationen (z. B. 16, 17) ändern bestehende Funktionen per Textersetzung: Sie lesen den Quelltext mit `pg_get_functiondef`, ersetzen eine Stelle und führen ihn neu aus. Diese Schritte prüfen vorher, ob die Ersetzung schon erfolgt ist.
- 06 und 13 laufen nur in Supabase (Storage bzw. pg_cron). Die lokalen Tests überspringen sie.

## Tabellen (Live)

| Tabelle | Zweck | Wichtige Regeln |
|---|---|---|
| `profiles` | Ein Profil je Auth-Konto: `display_name`, `is_admin` | entsteht per Trigger bei Registrierung |
| `clubs` | Vereine: Name, Kürzel, Farben, Logo, Spitzname + Genus, `manager_id`, `registered` (Anmeldung nächste Saison), `is_ai` | `manager_id` **eindeutig** (ein Manager = ein Verein); Name (ohne Groß-/Kleinschreibung) und Kürzel eindeutig; Löschsperre |
| `seasons` | Saison: `status` planung/laufend/beendet, `max_per_week`, `bonus_scheme int[5]`, `double_round`, `start_at` | Löschsperre |
| `season_clubs` | Teilnehmer je Saison: `bonus_chances`, `miss_streak`, `is_inactive`, `reentry_requested` | nach Saisonstart eingefroren (Trigger `freeze_participants`) |
| `matchdays` | Spieltag: `number`, `round` hin/rueck, `deadline`, `evaluated_at` | Löschsperre; Trigger `matchday_reports` nach Auswertung |
| `matches` | Spiel: Heim/Gast, Tore, `home_missed`/`away_missed` | ein Spiel je Verein und Spieltag (Trigger); Löschsperre |
| `submissions` | Abgabe: `chances`, `source` manager/auto/admin/ki | eindeutig je Spiel und Verein; Trigger `guard` (Deadline, Rechte) und `budget_check` |
| `budget_ledger` | Buchungsliste: `kind` start/bonus/verbrauch/strafe/korrektur, `amount`, `reason` | **weder änderbar noch löschbar** (Trigger) |
| `change_log` | Protokoll aller Admin-Aktionen mit alten/neuen Werten, Grund, Benutzer | weder änderbar noch löschbar |
| `club_derbies` | bis zu 2 Rivalen je Verein, `rank` 1 = Erzrivale, 2 = Derby | |
| `match_reports` | Spielberichte (Überschrift, Text, Kategorie, Gewicht) | einmalig bei Auswertung erzeugt |
| `season_reports` | Meisterbericht je Saison | |
| `news` | Meldungen der Ligaleitung mit Laufzeit (`until_kind` auswertung/spieltag/saisonende/dauerhaft) | |
| `polls`, `poll_options`, `poll_votes` | Umfragen; Stimmen anonym nach außen | |
| `ai_plans` | Geheimer Ablauf des KI-Vereins je Saison (gleichmaessig/heimstark/spaetzuender/launisch) | keine Policy → für Nutzer unlesbar |

Views (laufen mit den Rechten des Besitzers, also **an RLS vorbei** – gewollt, sie geben nur unkritische Felder heraus):
- `v_submission_status` – je Spiel und Verein nur „abgegeben ja/nein“ (Geheimhaltung der Chancen).
- `v_news` – Meldungen plus berechnetes `active`.
- `v_club_managers` – Verein → Anzeigename des Managers.
- `v_club_status` – Teilnahme und Inaktivität.
- `club_cups(p_club)` (Migration 32) – Pokal-, Supercup- und CL-Titel, CL-Teilnahmen und die letzten 5 CL-Spiele eines Vereins (Vereinsseite).

Neu mit 16/17/18: `comments`; `push_subscriptions`, `push_prefs`, `push_queue`, `push_batches` (alle ohne Policy, nur über Funktionen); `interview_questions`, `interview_answers`, `interview_texts`, `interviews`; Spalten `interview_min`, `interview_max`, `interview_bonus` in `seasons`.

## Zugriffsschutz

### Row Level Security

RLS ist auf **allen** Tabellen eingeschaltet. Es gibt **nur SELECT-Policies**, und nur für die Rolle `authenticated`:

| Policy | Tabellen | Bedingung |
|---|---|---|
| alles lesbar | `clubs`, `club_derbies`, `matchdays`, `matches`, `match_reports`, `news`, `season_reports`, `seasons` | `true` |
| nur eigener Verein oder Admin | `submissions`, `budget_ledger`, `season_clubs` | `is_admin() or club_id in (select my_club_ids())` |
| nur Admin | `change_log` | `is_admin()` |
| eigenes Profil oder Admin | `profiles` | `user_id = auth.uid() or is_admin()` (Anzeigenamen anderer Manager kommen über `v_club_managers`) |

Ohne Policy (nur über Funktionen erreichbar): `ai_plans`, `polls`, `poll_options`, `poll_votes`.

Es gibt **keine** INSERT/UPDATE/DELETE-Policies. Alle Änderungen laufen über `SECURITY DEFINER`-Funktionen mit `set search_path = public`, die Rechte selbst prüfen (`_require_admin()`, `_resolve_club()`).

### Tabellenrechte live (GRANT)

| Rolle | Rechte |
|---|---|
| `authenticated` | `SELECT` auf alle Tabellen und Views oben; zusätzlich `REFERENCES, TRIGGER, TRUNCATE` auf `club_derbies`, `match_reports`, `news`, `season_reports`, `v_club_managers`, `v_news` |
| `anon` | keine Leserechte; aber `REFERENCES, TRIGGER, TRUNCATE` auf `club_derbies`, `match_reports`, `news`, `season_reports` |

Die zusätzlichen `TRUNCATE`-Rechte sind eine **technische Schuld** (siehe `04_entwicklungsstand.md`): Sie stammen vermutlich aus Supabase-Standardrechten bei Tabellen, die nach der Grundmigration angelegt wurden. Über die REST-API (PostgREST) ist `TRUNCATE` nicht aufrufbar, sie sollten trotzdem entzogen werden.

### Funktionsrechte

Für angemeldete Nutzer per RPC freigegeben sind nur die öffentlichen Funktionen (ohne Unterstrich; Liste in der Referenz, Spalte *Aufrufbar*). Interne Funktionen (`_…`, Trigger-Funktionen, `_cron_evaluate`) sind entzogen. Ausnahmen, die für `anon` und `authenticated` ausführbar sind, aber nichts preisgeben: `_berlin_text`, `_fill`, `_ordinal`, `_report_texts`, `_report_texts_extra` (reine Textfunktionen) und die Trigger-Funktion `_trg_reports` (als Trigger-Funktion direkt nicht aufrufbar).

### Interne Schalter (kritisch)

- `app.system = on` (gesetzt von `_system_on()`) schaltet die Schutz-Trigger auf `submissions` ab. Wird nur innerhalb von Auswertung, Strafe, Korrektur usw. gesetzt.
- `app.cron = on` lässt `_require_admin()` passieren. Wird nur von `_cron_evaluate()` gesetzt.
- Beide sind transaktionslokale Einstellungen (`set_config(..., true)`). Nutzer können sie über die API nicht setzen, weil `set_config` nicht über PostgREST erreichbar ist. Jede neue Funktion, die diese Schalter setzt, muss sehr sorgfältig geprüft werden.

## Trigger (Live)

| Tabelle | Trigger | Wirkung |
|---|---|---|
| `auth.users` | `on_auth_user_created` | legt `profiles`-Zeile an |
| `budget_ledger`, `change_log` | `no_update`, `no_delete` | unveränderbar |
| `clubs`, `matchdays`, `matches`, `seasons` | `no_delete` | nicht löschbar |
| `matches` | `one_match_per_matchday` | ein Spiel je Verein und Spieltag |
| `season_clubs` | `freeze_participants` | nach Saisonstart keine Teilnehmer hinzufügen/entfernen; Verein und Saison einer Zeile nie änderbar |
| `submissions` | `guard`, `budget_check` | Deadline, Rechte, Budget nie negativ |
| `matchdays` | `matchday_reports` | nach `evaluated_at`: Spielberichte erzeugen, abgelaufene Meldungen/Umfragen löschen |
| `seasons` | `season_report` | bei Status `beendet`: Meisterbericht |

Ab 16/17 kommen hinzu: `_trg_comments_gone` (Kommentare zu gelöschten Meldungen/Umfragen/Berichten entfernen), `_trg_derby_iv` (Derby-Interviews nachziehen), Interview-Erzeugung und -Bericht in der Kette von `matchday_reports`.

## Zeitsteuerung (pg_cron)

Job `chancenliga_auswertung`, Zeitplan `5 18,19 * * *` (UTC), Befehl `select public._cron_evaluate()`. Die Funktion prüft selbst, ob es in Berlin 20 Uhr ist, und wertet dann alle Spieltage laufender Saisons aus, deren Deadline erreicht und die noch nicht ausgewertet sind. Fehler eines Spieltags werden als Warnung protokolliert, die anderen laufen weiter. Live bestätigt: Auswertungen am 10.12. und später liefen automatisch.

## Geschäftslogik – Kernfunktionen

| Funktion | Aufgabe |
|---|---|
| `_budget_available(season, club)` | Summe aller Buchungen minus Chancen aller noch nicht ausgewerteten Abgaben (= Reservierungen). |
| `submit_chances` / `delete_submission` | Abgabe setzen/löschen mit allen Prüfungen, Zeilensperre auf `season_clubs` gegen parallele Buchungen. |
| `admin_evaluate_matchday` | Kern der Auswertung: Zeilensperre auf den Spieltag (doppelte Auswertung unmöglich), KI-Abgaben (`_ai_submit`), Automatik für Inaktive, Versäumnisse mit `_apply_penalty`, Inaktivität ab 4 Versäumnissen (`_set_inactive`), Tore setzen, Verbrauch buchen, `evaluated_at` setzen, Protokoll. |
| `_apply_penalty` | 2 Chancen Strafe: zuerst von den spätesten Reservierungen (Abgabe wird reduziert, bleibt ggf. als 0 stehen), dann vom freien Budget, nie negativ. |
| `league_table(season)` | Tabelle mit allen Sortierkriterien inkl. direktem Vergleich (Mini-Tabelle) und geteilten Rängen. `_league_table_excl` = Tabelle ohne einen Spieltag (für „vorher/nachher“ in Berichten). |
| `admin_generate_schedule` | Spielplan nach dem Kreisverfahren mit zufälliger Anfangsreihenfolge; Hin- und Rückrunde (optional doppelt), Spieltage nach Wochentagen, höchstens `max_per_week` pro Woche. |
| `admin_start_season` / `admin_finish_season` | Start: Budgets buchen (Gegner × 5, doppelte Runde × 10), Prämie der Vorsaison auszahlen, Prämien dieser Saison festlegen. Ende: Status beendet, Anmeldephase. |
| `admin_correct_result` | Ändert Chancen eines ausgewerteten Spiels, gleicht über `korrektur`-Buchungen aus, lehnt ab, wenn ein Budget negativ würde. |
| `admin_move_matchday` | Verschiebt einen Spieltag auf eine neue Deadline (die Oberfläche lässt nur den Tag wählen und setzt 20:00 Uhr), prüft den Wochenhöchstwert, legt optional eine Zeitungsmeldung an. |
| `_generate_reports`, `_report_texts`, `_report_texts_extra`, `_extra_report`, `_fill`, `_club_vars` | Regelbasierte Spielberichte mit Textvarianten, Gewichtung und deutscher Grammatik für Spitznamen (Fälle, Plural). |
| `_ai_submit` | Setzt die Chancen des KI-Vereins bei der Auswertung nach seinem geheimen Ablauf. |
| `champions()`, `eternal_table()` | Meisterliste und ewige Tabelle aus beendeten Saisons. |
| `polls_feed`, `vote_poll`, `admin_save_poll` | Umfragen. |

Jede Admin-Aktion schreibt über `_log(action, reason, old, new)` in `change_log`.
