# 04 – Entwicklungsstand

## Fertig und live (0.9.2)

- Registrierung/Anmeldung, Vereinsgründung mit Farben, Logo, Spitzname
- Saisonverwaltung: anlegen, Teilnehmer wählen, Spielplan erzeugen (einfach oder doppelt), starten mit Prämien, beenden, Anmeldephase
- Chancenabgabe mit Vorausplanung der ganzen Saison, Budgetanzeige mit Buchungsliste
- Automatische Auswertung täglich 20:05 Uhr, manuelle Auswertung, Strafen, Inaktivität, Wiedereinstieg
- KI-Verein
- Tabelle mit allen Sortierregeln, Spieltage, Vereinsseiten, Historie (Meister, ewige Tabelle)
- Zeitung mit regelbasierten Spielberichten, Meldungen mit Laufzeit, Umfragen, Meisterbericht
- Admin: Ergebniskorrektur, Spieltag verschieben, Spieltage pro Woche, Vereine anlegen/ändern/zuordnen, Derbys, Protokoll, „als Verein handeln“
- Infoseite und Updates-Seite

## Fertig, getestet, nicht live

| Release | Inhalt | Dateien |
|---|---|---|
| 0.9.5 (geplant 17.12.2026 nach der Auswertung) | Handy-Menü ☰, kompakte Spieltage, Kommentare, Zeitungsarchiv mit Doppelspieltagen, Meldung bei Ergebniskorrektur, Verwaltung mit Untermenü, Mitgliederliste mit „Passwort setzen“, „Passwort ändern“ für Spieler, Warnhinweis bei hohem Einsatz, **Web-App** (installierbar, Logo) | `vorbereitet/0.9.5/`, `sql/migrations/chancenliga_16_version_095.sql`, `icons/` |
| 0.9.7 (kurz vor Weihnachten) | Interviews mit Harry Hirsch, Meistertipp, Interview-Prämie, Fragenkatalog in der Verwaltung; **Push-Benachrichtigungen** (Schalter unter „Mein Verein“, Testnachricht) | `vorbereitet/0.9.7/` (`index.html`, `sw.js`), `sql/migrations/chancenliga_17_version_096.sql`, `sql/migrations/chancenliga_18_push.sql`, `supabase/functions/push-senden/` |

| 1.0 (vor Weihnachten) | Chat (Welt und Liga), Passwort vergessen per Mail-Link, Mitglieder löschen, freie Vereine per Antrag übernehmen, Meisterschale, Schlagzeilen Meister/Liganeuling, Sensation, Verfolgerduell, Rückmeldungen, Admin-Hinweise zusätzlich an ein Spielkonto | `vorbereitet/1.0/`, `sql/migrations/chancenliga_19_version_100.sql` |

## Geplant, nicht gebaut

Siehe `08_weiterentwicklung.md` (Push-Benachrichtigungen für 0.9.7, Inhalt von 1.0, Pokal als Kann-Ziel, Ideen für 1.1).

## Bekannte Fehler

Zum Zeitpunkt der Übergabe ist **kein offener Fehler in der Spiellogik bekannt**. Alle 476 SQL-Prüfungen laufen durch; der Klickpfad besteht mit 49 Schritten gegen 0.9.7 und 54 Schritten gegen 1.0.

Behoben am 16.12.2026 während der Übergabe: Der Test `I22` (höchstens ein Interview je Verein und Spiel) schlug gelegentlich fehl, weil er den Meistertipp mitzählte, der laut Datenmodell nicht unter diese Regel fällt (der eindeutige Index `interviews_slot` schließt ihn aus). Ob er fehlschlug, hing von der zufälligen Spielplanreihenfolge ab. Der Test wurde korrigiert, nicht der Code.

## Technische Schulden

| # | Thema | Auswirkung | Empfehlung |
|---|---|---|---|
| 1 | `anon`/`authenticated` haben live `TRUNCATE`, `REFERENCES`, `TRIGGER` auf `club_derbies`, `match_reports`, `news`, `season_reports` (authenticated zusätzlich auf `v_news`, `v_club_managers`) | über die API nicht ausnutzbar (PostgREST kennt kein TRUNCATE), aber unnötig und gefährlich, falls je direkter DB-Zugang entsteht | Rechte per Migration entziehen (`revoke truncate, references, trigger on … from anon, authenticated`). **Live-Änderung → vorher mit dem Projektinhaber abstimmen.** |
| 2 | Migrationen 01–04 nicht in der Supabase-Migrationshistorie; 13 nur rekonstruiert | Historie im Dashboard unvollständig | nur dokumentieren, nicht nachtragen |
| 3 | 4 Live-Funktionen ohne Kommentare | keine | – |
| 4 | Keine Rückwärts-Migrationen | Datenbank-Rollback nur durch Vorwärtskorrektur | vor jeder Migration Datensicherung (siehe `07_betrieb.md`) |
| 5 | Migrationen ändern Funktionen teils per Textersetzung (`pg_get_functiondef` + `replace`) | bricht, wenn die ersetzte Stelle vorher anders geändert wurde (die Skripte brechen dann mit Fehlermeldung ab statt still falsch zu laufen) | neue Änderungen lieber als vollständiges `create or replace function` schreiben |
| 6 | `supabase-js@2` vom CDN ohne genaue Version | ein fehlerhaftes Update von supabase-js wirkt sofort auf alle Nutzer | genaue Version festlegen (z. B. `@2.x.y`) |
| 7 | Gesamtes Frontend in einer Datei, HTML per String und `innerHTML` | Wachstum erschwert Wartung; XSS-Schutz hängt an konsequentem `esc()` | bei jeder neuen Ausgabe von Nutzertext `esc()` verwenden; ggf. später aufteilen |
| 8 | Fehlermeldungen sind deutsche Exception-Texte aus der DB | Textänderung in SQL ändert die Oberfläche | bewusst so; beim Ändern beachten |
| 9 | Alte Logo-Dateien bleiben im Storage | Speicherverbrauch, gering | ggf. später aufräumen |
| 10 | Admin-Rolle nur per SQL setzbar | – | bewusst |
| 11 | `clubs.manager_id` ist eindeutig, `_resolve_club` nimmt „den“ Verein des Nutzers | verhindert die 1.1-Idee „zwei Vereine pro Konto“ | beim Ligen-Umbau ändern |
| 12 | Lokale Testumgebung bildet Supabase nur nach (Auth, Storage, Cron, Rechte) | Rechte, Storage-Policies, Cron und echte Anmeldung sind lokal nicht getestet | Live-Rechte nach jeder Migration prüfen (Abfrage in `06_tests.md`) |
| 13 | „Passwort setzen“ (0.9.5) schreibt direkt `auth.users.encrypted_password` mit `extensions.crypt(…, gen_salt('bf'))` | hängt an Supabase-Interna (bcrypt-Hash in `auth.users`) | nach Supabase-Updates prüfen; für 1.0 ist „Passwort vergessen“ per Mail-Link geplant |
| 15 | **Keine Datensicherung** (Free-Tarif ohne automatische Backups, bisher kein manueller Export) | Datenverlust bei Fehler oder Projektverlust | Sicherung nach `11_wiederherstellung.md` einrichten, mindestens vor jeder Migration |
| 16 | Free-Tarif pausiert bei geringer Aktivität | Liga wäre bis zum Fortsetzen im Dashboard nicht erreichbar | Warnmails beachten; ggf. Pro-Tarif |
| 17 | Lokale Tests auf PostgreSQL 16, live 17.12 | Versionsunterschiede bleiben unentdeckt | lokal auf 17 umstellen |
| 18 | Google Fonts von Google-Servern | Datenschutzfrage (IP-Übertragung) | Schriften selbst hosten, falls gewünscht |
| 14 | Prüfungen des Regelwerks weichen in zwei Punkten von der Umsetzung ab (automatischer Saisonstart zum Termin fehlt; „Reservierung“ ist keine Buchung) | keine im Betrieb | mit dem Projektinhaber klären, ob das Regelwerk angepasst wird |

## Kritische Bereiche (nur mit Tests und Vorsicht ändern)

1. `admin_evaluate_matchday`, `_apply_penalty`, `_set_inactive`, `_ai_submit`, `_cron_evaluate` – Auswertung, Budgets, Strafen. Fehler hier verfälschen Ergebnisse dauerhaft (Buchungen sind unveränderbar).
2. `_budget_available`, `submit_chances`, Trigger `guard`/`budget_check` – Budget nie negativ, keine Doppelbuchung (Zeilensperren!).
3. RLS-Policies, Views und `my_club_ids()`/`is_admin()` – **Geheimhaltung**. Eine neue Spalte in einer View oder eine neue Leserechte-Policy kann Abgaben verraten.
4. Interne Schalter `app.system` und `app.cron` (siehe `02_datenbank.md`).
5. `league_table` – Sortierregeln und geteilte Ränge entscheiden über Meister und Prämien.
6. Zeitzonen-Logik (Cron zweimal täglich, Berliner Stunde; Frontend `berlinToIso`).
7. Live-`index.html` – jeder Push auf `main` ist sofort live.
