# 03 – Spiellogik: Regeln, Umsetzung, Status

Verbindliche Quelle ist das **Regelwerk** als Claude-Dokument (https://claude.ai/artifact/74rC851p4V6V4h4TmcFXKN, Version 2.0, Stand 18.12.2026; wird bei jedem Release ohne Nachfrage aktualisiert). Es enthält auch 71 nummerierte Testfälle und alle vom Projektinhaber bestätigten Klarstellungen. Das Regelwerk wird vom Projektinhaber gepflegt; **Regeln ändern sich nur mit seiner ausdrücklichen Freigabe.**

Dieses Dokument ordnet jede Regel ihrer technischen Umsetzung zu.

Status: ✅ umgesetzt und getestet · 🟡 teilweise / abweichend · ⏳ vorbereitet, nicht live · ❌ nicht umgesetzt · 🗄️ veraltet

## 1. Grundsätze

| Regel | Umsetzung | Status |
|---|---|---|
| Ergebnis nur aus eingesetzten Chancen | `admin_evaluate_matchday`: Tore = Chancen | ✅ |
| Alle Regeln serverseitig | Schreiben nur über SECURITY-DEFINER-Funktionen, keine Schreib-Policies | ✅ |
| Chancen und Budgets geheim | RLS auf `submissions`, `budget_ledger`, `season_clubs`; öffentlich nur `v_submission_status` | ✅ |
| Historie wird nie gelöscht | `no_delete`-Trigger auf Kerntabellen; `budget_ledger`/`change_log` zusätzlich unveränderbar | ✅ (Ausnahmen: Meldungen, Umfragen, Kommentare werden nach Laufzeit gelöscht – so gewollt) |
| Zeiten in Europe/Berlin | Frontend formatiert mit `Intl` in Europe/Berlin; Cron prüft Berliner Stunde | ✅ |

## 2. Saison und Spielplan

| Regel | Umsetzung | Status |
|---|---|---|
| 4 bis 16 Vereine | Prüfung in `admin_start_season` | ✅ |
| Hin- und Rückrunde, Heimrecht getauscht; doppelte Runde bis 8 Vereine (10 Chancen pro Gegner) | `admin_generate_schedule` (Kreisverfahren, zufällige Anfangsreihenfolge), `seasons.double_round` | ✅ |
| Spielfrei bei ungerader Zahl, gleichmäßig, kein Versäumnis | Kreisverfahren mit Platzhalter | ✅ |
| Höchstens N Spieltage pro Woche (Standard 2, Admin 1–7, auch während der Saison) | `seasons.max_per_week`, `admin_set_max_per_week`, Prüfung bei Spielplan und Verschiebung | ✅ |
| Fester Abgabeschluss 20:00 Uhr, Verschieben möglich | `matchdays.deadline`, `admin_move_matchday` | ✅ |
| Saison beginnt bei Freigabe **oder bei Erreichen des Starttermins** | nur Freigabe über `admin_start_season`. Einen automatischen Start zu einem Termin gibt es nicht. | 🟡 |
| Teilnehmerliste nach Start eingefroren | Trigger `freeze_participants` | ✅ |
| Manager gründet einmalig einen Verein (Name, Kürzel 2–5 Zeichen A–Z/0–9/ÄÖÜ, 1–3 Farben, Logo PNG/JPG); Name und Kürzel eindeutig | `create_my_club`, `_check_club`, Constraints auf `clubs`, Storage-Bucket | ✅ |
| Danach ändert der Manager nur das Logo; alles andere der Admin | `set_club_logo`; `admin_update_club` | ✅ |
| Testversion mit 4 Testvereinen | Testvereine wurden vor dem Start mit dem Reset-Skript entfernt | 🗄️ |

## 3. Chancenbudget

| Regel | Umsetzung | Status |
|---|---|---|
| Startbudget Gegner × 5 (doppelte Runde × 10) | Buchung `start` in `admin_start_season` | ✅ |
| Prämie aus der Vorsaison kommt dazu | Buchung `bonus` | ✅ |
| Frei verteilbar, keine Obergrenze pro Spiel | keine Prüfung außer Budget | ✅ |
| Restchancen verfallen am Saisonende | nichts wird übertragen | ✅ |
| Buchungsliste mit Datum und Ursache | `budget_ledger` (`start`, `bonus`, `verbrauch`, `strafe`, `korrektur`) | 🟡 Das Regelwerk nennt auch „Reservierung“ und „automatischer Einsatz“ als Buchungsarten. Technisch ist eine Reservierung **keine Buchung**, sondern jede Abgabe eines noch nicht ausgewerteten Spiels; der automatische Einsatz ist eine Abgabe mit `source = 'auto'`, die bei der Auswertung als `verbrauch` gebucht wird. Ergebnis gleich, Darstellung anders. |
| Verfügbar = Buchungen − Reservierungen, nie negativ | `_budget_available`, Trigger `budget_check`, Zeilensperre in `submit_chances` | ✅ |

## 4. Chancenabgabe

| Regel | Umsetzung | Status |
|---|---|---|
| Nur ganze Zahlen ≥ 0, höchstens verfügbar | Parameter `integer`, Prüfungen in `submit_chances` | ✅ |
| Nur bei laufender Saison | Statusprüfung | ✅ |
| Bis zur Deadline änderbar/löschbar | `submit_chances`, `delete_submission`, Trigger `guard` | ✅ |
| 0 ist gültig, kein Versäumnis | Zeile mit `chances = 0` zählt als Abgabe | ✅ |
| Ganze Saison im Voraus planbar (ab 0.9.2) | Migration 15 entfernt die Zeitgrenze | ✅ |
| Server prüft jede Abgabe | siehe oben | ✅ |

## 5. Geheimhaltung

| Regel | Umsetzung | Status |
|---|---|---|
| Abgabe/Budget nur für eigenen Manager und Admin | RLS mit `my_club_ids()` / `is_admin()` | ✅ (Tests mit direkten Abfragen unter der Rolle `authenticated`) |
| Öffentlich nur „abgegeben / offen“ | `v_submission_status` | ✅ |
| Zeitung nennt nie exakte Abgaben oder Budgets | Berichte verwenden nur Tore und Tabellenplätze | ✅ |

## 6. Auswertung und Tabelle

| Regel | Umsetzung | Status |
|---|---|---|
| Ergebnis = Chancen gegeneinander; 3/1/0 Punkte | `admin_evaluate_matchday`, `league_table` | ✅ |
| Täglich 20:05 Uhr automatisch, Admin kann zusätzlich von Hand auswerten | pg_cron + `_cron_evaluate`; Button → `admin_evaluate_matchday` | ✅ |
| Schutz gegen doppelte Auswertung | `select … for update` auf den Spieltag, Prüfung `evaluated_at` | ✅ |
| Sortierung: Punkte, Tordifferenz, Siege, direkter Vergleich (Mini-Tabelle: Punkte, dann Tordifferenz), höchster Saisonsieg, geringste höchste Niederlage; danach geteilter Rang | `league_table` | ✅ |

## 7. Versäumte Abgabe

| Regel | Umsetzung | Status |
|---|---|---|
| 0 Tore, 2 Chancen Strafe, zuerst von den spätesten Reservierungen, dann vom freien Budget, nie negativ; reduzierte Abgabe bleibt als 0 bestehen | `_apply_penalty` | ✅ |
| Zähler +1; gültige Abgabe setzt auf 0 | `season_clubs.miss_streak` in der Auswertung | ✅ |
| Beide säumig: 0:0, beide bestraft | Auswertungsschleife | ✅ |

## 8. Inaktivität und Wiedereinstieg

| Regel | Umsetzung | Status |
|---|---|---|
| 4 Versäumnisse in Folge → inaktiv (4. noch normal bestraft) | `_set_inactive` | ✅ |
| Danach Automatik: je Spiel bis zu 2 Chancen; vorhandene künftige Abgaben werden ersetzt | Auswertung legt `source = 'auto'` an; `_set_inactive` entfernt künftige Abgaben | ✅ |
| Wiedereinstieg auf Antrag, Admin bestätigt | `request_reentry`, `admin_confirm_reentry` | ✅ |

## 9. Administration und Protokoll

| Regel | Umsetzung | Status |
|---|---|---|
| Ergebniskorrektur über Chancen, Budget gleicht sich an, Ablehnung bei negativem Budget, keine Änderung an Strafen/Zähler | `admin_correct_result` | ✅ |
| Jede Admin-Änderung protokolliert (Datum, Benutzer, Grund, alt/neu) | `_log` → `change_log` | ✅ |
| Verschobener Spieltag: Abgaben bleiben und sind bis zur neuen Deadline änderbar | `admin_move_matchday` | ✅ |
| Admin handelt als beliebiger Verein | `_resolve_club(p_club)` | ✅ |
| Ab 0.9.5: Korrektur erzeugt automatisch eine Zeitungsmeldung | Migration 16 | ⏳ |

## 10. Meisterprämie

| Regel | Umsetzung | Status |
|---|---|---|
| Plätze 1–5 je 0–10, nicht aufsteigend, Vorbelegung zuletzt verwendet (erstmals 3,1,0,0,0) | `admin_start_season` (`p_bonus`), `seasons.bonus_scheme` | ✅ |
| Geteilte Plätze: jeder den Bonus seines Platzes; übersprungene Plätze vergeben nichts | Auszahlung nach `league_table`-Rang | ✅ |
| Auszahlung zum Start der nächsten Saison, aussetzbar, nur für Teilnehmer | `p_previous_season` (null = aussetzen) | ✅ |
| Interview-Bonus | live nur vorgesehen; mit Migration 17 umgesetzt (Prämie nach Antwortquote), in Saison 1 bewusst ohne Prämie | ⏳ |

## 10a–10c. Zeitung, Vereinsseite, Historie, Spitznamen, Derbys, Meldungen, Anmeldung, Umfragen, KI-Verein

| Regel | Umsetzung | Status |
|---|---|---|
| Zeitung (Aufmacher, Berichte, Ergebnisse, Tabellenausschnitt, nächster Abgabeschluss, Meldungen) | `viewZeitung` im Frontend; Daten aus `match_reports`, `v_news`, `league_table` | ✅ |
| Spielberichte regelbasiert ohne KI, viele Varianten, wichtigster Fall gewinnt (Gewichte), einmalig erzeugt | `_generate_reports`, `_report_texts`, `_report_texts_extra`, `_extra_report`; Gewichte aus 0.8.5 | ✅ |
| Berichte nennen nie Budgets/Abgaben; Versäumnis = „erkrankter Trainer“, Automatik = „Interimstrainer“ | Textbausteine | ✅ |
| Vereinsseite in Vereinsfarben mit Sternen (1/3/5/10/20 Titel), Form, Titeln, Angst-/Lieblingsgegner (letzte 10 Duelle, mind. 4, ≤ 0,9 / ≥ 2,1 Punkte pro Spiel) | `viewClub`, `_h2h_ppg` | ✅ |
| Historie: Meister (geteilter Titel = mehrere Meister), ewige Tabelle nur aus beendeten Saisons | `champions()`, `eternal_table()` | ✅ |
| Spitzname mit Genus; automatische Fälle und Verbformen | `set_club_nick`, `_club_vars`, Platzhalter in `_fill` | ✅ |
| Derbys: bis 2 je Verein, Rang 1 Erzrivale, 2 Derby; stärkere Sicht zählt | `club_derbies`, `admin_set_derbies`, `_derby_level` | ✅ |
| Meldungen mit Laufzeit, automatisches Löschen nach Ablauf (dauerhaft nie) | `news`, `v_news`, `_until_active`, `_until_gone`, `_cleanup_news` | ✅ |
| Verschiebung erzeugt Meldung (abwählbar) | `admin_move_matchday(p_publish)` | ✅ |
| Meisterbericht beim Saisonende, Aufmacher bis zur ersten Auswertung der neuen Saison | `_generate_season_report` | ✅ |
| Anmeldephase ab Saisonende; neu gegründete Vereine automatisch angemeldet | `register_club`, `_registration_open`, `_auto_register` | ✅ |
| Umfragen (2–10 Antworten, einfach/mehrfach, einmal abstimmen, anonym, getrennte Laufzeiten) | `admin_save_poll`, `vote_poll`, `polls_feed` | ✅ |
| KI-Verein: kein Manager, nur durch Admin aufgenommen, geheimer Ablauf je Saison (gleichmäßig, heimstark, Spätzünder, launisch), setzt erst bei der Auswertung, kennt keine fremden Abgaben, im letzten Spiel den Rest, nie säumig | `_ai_submit`, `ai_plans`, `admin_set_club_ai` | ✅ (enthält bewusst Zufall: `random()`) |
| Versionsnummer klein hinter „Chancenliga“ in der Leiste (ab 1.0; der Updates-Reiter ist entfallen) | Konstante `VERSION` | ✅ |

## Regeln, die nach 1.8 vereinbart, aber noch nicht im Regelwerk stehen

Diese sind gebaut (⏳) und kommen beim jeweiligen Release ins Regelwerk:

- **0.9.5:** Kommentare (nur eigene löschen; Admin alle) unter Meldungen, Umfragen, Spielberichten und Meisterbericht; Zeitungsarchiv (Doppelspieltage als eine Ausgabe); Zeitungen beim Saisonstart leeren; Meldung bei Ergebniskorrektur (läuft bis zwei Spieltage nach dem letzten); Admin setzt vorläufige Passwörter; Spieler ändert sein Passwort; Warnhinweis bei sehr hohem Chanceneinsatz (≥ 6 Chancen und mehr als das Dreifache des Schnitts bei mindestens 4 offenen Spielen; nur Hinweis, keine Sperre).
- **0.9.7 (Interviews):** Reporter „Harry Hirsch“ stellt vor bestimmten Spielen Fragen mit vorgefertigten Antworten (5–10 je Frage). Anlässe und Rangfolge: Admin, Erzrivale, Spitzenspiel, Derby, Kellerduell, hohe Niederlage/hoher Sieg (ab 4 Tore), Niederlagen-/Siegesserie (3, 5, 8), torreiches Spiel (ab 8 Toren), Liganeuling, Saisonfazit (Mindestzahl), Meistertipp (ab Saison 2). Spitzenspiel und Kellerduell erst nach Spieltag 5. Die Antwort fließt in den Spielbericht ein; bei versäumter Abgabe gilt das Interview als nicht gegeben. Mindest-/Höchstzahl und Prämie (100/75/50/25 % Antwortquote) je Saison einstellbar; in Saison 1 keine Prämie.

## Sonderfälle und Randbedingungen

- **Doppelspieltag:** Liegen mehrere Spieltage am selben Abend, wertet der Cron sie in einer Transaktion aus (gleiches `evaluated_at`). Berichte entstehen je Spieltag; ab 0.9.5 zeigt das Archiv sie als eine Ausgabe.
- **Geteilter Platz 1:** Alle sind Meister, jeder bekommt einen Titel und die Prämie für Platz 1; einen Platz 2 gibt es dann nicht.
- **Inaktiver Verein** wird nie als säumig gemeldet und nie zum Freilos.
- **Korrektur nach Auswertung** ändert keine bereits geschriebenen Spielberichte.
- **Sommer-/Winterzeit:** Der Cron läuft zweimal (18:05 und 19:05 UTC); nur der Lauf, bei dem es in Berlin 20 Uhr ist, arbeitet.
- **Zufall:** Spielplan-Reihenfolge und KI-Verein nutzen `random()`. Tests, die davon abhängen, können je Lauf andere Paarungen sehen (siehe `06_tests.md`).
