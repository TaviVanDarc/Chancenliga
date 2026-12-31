# 08 – Weiterentwicklung

## Arbeitsweise (bewährt)

1. **Wunsch klären** mit dem Projektinhaber. Betrifft er Spielregeln → ausdrückliche Freigabe einholen, Regelwerk ergänzen.
2. **Datenbank zuerst:** neue Migration `sql/migrations/chancenliga_NN_<thema>.sql`, wiederholbar (`create or replace`, `if not exists`, vor Textersetzungen prüfen, ob schon erfolgt). Neue Schreibfunktionen immer `security definer set search_path = public`, Rechte mit `_require_admin()` bzw. `_resolve_club()`, danach `revoke execute … from public, anon` und gezielt `grant execute … to authenticated`. Admin-Aktionen mit `_log(...)` protokollieren.
3. **Tests:** neue Datei `tests/sql/NN_tests_<thema>.sql` mit `t.check`, Rechte- und Geheimhaltungsfälle immer mit `t.as_('bmg', …)` als normaler Manager prüfen. `tests/run_sql_tests.sh` muss grün sein, auch der zweite Migrationslauf.
4. **Frontend:** neue Ansicht als `view…()`-Funktion, Aktionen über `data-act`/`data-submit` und `act()`. Nutzertext immer durch `esc()`. Testschnittstelle in `flow.py` und `server.py` erweitern (neue Funktionen, die Tabellen zurückgeben → `SRF`, JSON → `JSONF`).
5. **Klickpfad** in `tests/web/flow.py` ergänzen, `run_web_test.sh` grün.
6. `VERSION` hochzählen (erscheint klein in der Leiste; eine Updates-Seite gibt es ab 1.0 nicht mehr).
7. **Release** nach Checkliste in `07_betrieb.md`. Live-Änderungen vorher ankündigen.

## Besondere Vorsicht

- Alles in „Kritische Bereiche“ (`04_entwicklungsstand.md`).
- **Geheimhaltung:** nie eine View oder Funktion bauen, die Chancen oder Budgets fremder Vereine herausgibt – auch nicht indirekt (z. B. „Durchschnitt der Abgaben“ vor der Auswertung).
- **Laufende Saison:** Änderungen dürfen Ergebnisse und Budgets der laufenden Saison nicht rückwirkend verändern. Neue Regeln im Zweifel ab der nächsten Saison.
- **Unveränderbare Tabellen:** `budget_ledger`, `change_log` – nur anhängen.
- **Textersetzende Migrationen:** Wer eine Funktion per `create or replace` neu schreibt, überschreibt auch frühere Textersetzungen (z. B. `_ai_submit`-Aufruf in `admin_evaluate_matchday`, Interview-Aufrufe in `_trg_reports`). Vorher den aktuellen Live-Text mit `pg_get_functiondef` holen.
- **Zeit:** alle Abgaben und Auswertungen in Europe/Berlin denken; Sommerzeit.

## Roadmap (Stand 16.12.2026, vom Projektinhaber festgelegt)

### 0.9.5 – fertig, Release 17.12.2026
siehe `04_entwicklungsstand.md`.

### 0.9.7 – Interviews (fertig) + Push-Benachrichtigungen (nicht gebaut)
Vereinbarte Push-Nachrichten, jede unter „Mein Verein“ einzeln abschaltbar:
- Abgabe-Erinnerung am Abgabetag um **14:00 Uhr**, nur wenn für dieses Spiel noch nichts eingetragen ist
- neue Zeitung um 20:05 Uhr mit dem eigenen Ergebnis
- neues Interview von Harry Hirsch
- Antwort auf eigenen Kommentar (optional)
- für den Admin: neue Registrierung

**Gebaut (16.12.2026), nicht live:** Web Push mit VAPID. Die Datenbank reiht Nachrichten in `push_queue` ein (Trigger bzw. Cron), `_push_flush()` schickt sie jede Minute gesammelt per pg_net an die Edge Function `push-senden`, die sie verschlüsselt (eigene Umsetzung von RFC 8291/8292 in `webpush.js`, ohne Fremdpaket, gegen das RFC-Rechenbeispiel getestet) und an die Push-Dienste der Browser schickt. Antworten 404/410 entfernen abgelaufene Abos. iPhone: nur in der installierten Web-App ab iOS 16.4. Doppelspieltage ergeben eine Zeitungsnachricht; Harry höchstens eine Nachricht pro Verein und Tag.

### 1.0 – gebaut (16.12.2026), Release vor Weihnachten; folgende Punkte ohne Pokal
- Chat (Nachrichten nach 30 Tagen automatisch löschen)
- Passwort vergessen ohne Mailversand: Anfrage auf der Anmeldeseite (`password_help`, ohne Anmeldung, immer gleiche Antwort, 1 pro Stunde und Konto, 20 pro Stunde gesamt) → Push an Admins und Eintrag unter Rückmeldungen → Admin setzt vorläufiges Passwort (Beschluss 18.12.2026, weil Supabase-Mailvorlagen eigenes SMTP brauchen)
- Mitglieder löschen
- Freie Vereine per Antrag übernehmen (mit ihrer Historie; nicht den KI-Verein)
- Meisterschale (kleine silberne Grafik) beim amtierenden Meister in Tabelle, Vereinsseite und Mini-Tabelle
- Schlagzeilen „Liganeuling“ und „Meister“ (hohes Gewicht an Spieltag 1, abnehmend bis Spieltag 5)
- Rückmeldungen (Feedback der Spieler)
- **Pokal → verschoben in 1.5** (Plan: vor dem 07.01.2027, zusammen mit mehreren Ligen; Stand 17.12.2026):
  - K.-o.-Modus, alle Ligavereine inkl. KI, jede Runde neu ausgelost, eigener Abgabetermin je Runde zwischen den Ligaspieltagen, Finale nach dem letzten Ligaspieltag.
  - Eigenes Pokal-Budget: 3 Chancen je Runde + 1 (8 Vereine: 10), alle für die 90 Minuten. **Keine Verlängerung.**
  - Bonus-Chance: Sieg in den 90 Minuten → 1 Chance zurück ins Pokal-Budget (nicht ins Ligakonto).
  - Freilose bei Vereinszahl ≠ 4/8/16 per Los in einer Vorrunde; Freilos-Vereine starten mit 3 Chancen weniger.
  - Unentschieden nach 90 Minuten: (1) Elfmeterschießen (je 10 vorab festgelegte Schüsse links/Mitte/rechts und 10 Torwart-Sprünge; gleiche Richtung = gehalten; 5 regulär, dann bis zu 5 Sudden Death) → (2) Schätzfrage (Zahl 1,00–50,00 mit der Abgabe; Server zieht Zufallszahl; näher dran gewinnt) → (3) mehr Rest-Chancen im Pokal-Budget → (4) frühere Abgabe → (5) weniger verpasste Abgaben in der laufenden Saison (Liga + Pokal) → (6) Losentscheid (Bericht: „Grippewelle … Losfee Hilde Hirsch“).
  - Versäumte Abgabe wie in der Liga (0 Chancen); fehlende Elfmeter = alle verschossen und der Torwart hält keinen; fehlende Schätzzahl = Schätzfrage verloren.
  - Pokal-Reiter mit Turnierbaum, Zeitungsberichte, kleines Pokalsymbol für den Sieger.
  - Elfmeter-Test am 17.12. mit zwei Spielern (Formular als claude.ai-Seite): lief, 7:6 im Sudden Death.

### 1.5 – Pokal und mehrere Ligen (Ziel: vor dem 07.01.2027; beschlossen am 16.12.2026)
- Bestehende Liga heißt „Chancenliga“, umbenennbar durch Admin und Liga-Admin.
- Ligasysteme (1./2. Liga mit Auf-/Abstieg) und parallele Systeme; jede Saison gehört zu genau einer Liga. Eigener Spielplan je Liga, aber gemeinsamer Saisonstart und gemeinsames Saisonende.
- Auf-/Abstieg: Anzahl direkt vor der Saison, nach Tabellenplatz, keine Relegation, je Liga vom Liga-Admin festgelegt.
- Neue Spieler immer in die unterste Liga; nur der Admin verschiebt.
- Liga-Admins: Saison, Spielplan, Auswertung, Verschieben, Korrektur, Meldungen, Umfragen, Interviews, Derbys, Umbenennen – nur in ihrer Liga; nicht Mitglieder löschen oder Passwörter setzen. Haupt-Admin hat Vorrang und setzt Voreinstellungen, Liga-Admin darf bis Saisonstart anpassen.
- Zwei Vereine pro Konto nur in parallelen Systemen, einer je System, per Antrag mit Zustimmung des Admins.
- Zeitung je Liga; Liga-Chats intern (nur der Haupt-Admin sieht alle), erst ab mehr als einer Liga; sonst Welt-Chat (in 1.0 ist deshalb nur der Welt-Chat sichtbar).
- Pokal je Ligasystem (Regeln siehe oben). Supercup ebenfalls je System, aber erst in 2.0.
- Ewige Tabelle/Meistertitel je System nur oberste Liga; Titel unterer Ligen ohne Stern.
- Champions League später, nicht in 1.5.
- **Baufortschritt 1.5:** Teil 1 (Migration 20: Ligasysteme, Ligen, Meister nur oberste Liga), Teil 2 (Migration 21: Liga-Admins) Teil 3 (Migration 22: Spielzeiten, Auf-/Abstieg, Vorbereitung, Ein-Klick-Plan, gemeinsamer Start) Teil 4 (Migration 23: zweiter Verein) Teil 5 (Migration 24: Pokal) und Teil 6 (Migration 25: Meldungen/Umfragen/Kommentare/Chats je Liga) fertig und getestet am 18.12.2026. Oberfläche `vorbereitet/1.5/` (Kopie von 1.0, VERSION 1.5): Ligen geladen (`leagues_overview`), Saisonauswahl mit Liganamen, Vereinswechsler bei zwei Vereinen, Pokal-Reiter mit Runden, Berichten und Abgabe (Chancen, 10 Schüsse/Sprünge, Schätzzahl), Liga-Chat ab mehreren Ligen. Teil 7 (Migration 26 und Verwaltungsseiten Spielzeit, Ligen, Liga; eingeschränkte Verwaltung für Liga-Admins; Antrag auf zweiten Verein) fertig am 18.12.2026: SQL 653/653, Klickpfad 1.5 mit 60 Schritten grün (2. Liga anlegen, vorbereiten, verschieben, Pläne, Start mit Pokal, Pokal-Abgabe und -Auswertung, Liga-Chat, Liga-Admin, zweiter Verein in anderem System). Beispielartikel von Andi am 18.12. abgesegnet. 1.5 ist damit vorbereitet; offen nur noch der Live-Gang (Datensicherung, Migrationen 20–26 nach „los“, Seite, Regelwerk).
- Ergänzungen vom 17.12.2026:
  - Namen und Aufteilung der Ligen legt der Admin beim Saisonstart fest.
  - Ungerade Vereinszahl bei der Planerstellung → automatisch ein freier KI-Verein dazu. KI-Vereine legt der Admin selbst an; fehlt einer, bricht die Planerstellung mit Hinweis ab.
  - Liga-Admins, die selbst spielen, sehen fremde Abgaben erst nach der Auswertung.
  - Spieler dürfen Zeitung und Tabellen anderer Ligen lesen, aber dort nicht kommentieren (dafür Welt-Chat).
  - Höchstens 14 Vereine je Liga. Sind es mehr, werden die Überzähligen (die Letztplatzierten) automatisch eine Liga tiefer geschoben; gibt es keine tiefere Liga, wird möglichst gleichmäßig in 1. und 2. Liga geteilt (ggf. mit KI aufgefüllt). Neue Vereine immer in die unterste Liga. Der Liga-Admin hat das letzte Wort und kann noch verschieben.
  - Ein Klick erstellt den ganzen Saisonplan (Liga + Pokal, Termine für Supercup und CL frei gehalten bis 2.0). Reihenfolge: Supercup zuerst; Pokalrunden an eigenen Tagen zwischen den Ligaspieltagen; letzter Ligaspieltag für alle Ligen am selben Tag; danach Pokalfinale; als Letztes CL-Finale. Letzten Spieltag und Finals darf nur der Haupt-Admin verschieben. Auswertung immer zur selben Uhrzeit.
  - Pokal-Restbudget des Gegners ist nicht sichtbar (wie in der Liga).
  - KI wählt im Elfmeterschießen Schüsse, Sprünge und Schätzzahl zufällig.
  - Neue Zeitungsartikel: Pokalrunden (eigene Textpools), eigene Artikelvarianten für Spiele mit Elfmeterschießen (Ergebnis plus Hinweis auf das Elfmeterschießen, kein Schuss-für-Schuss-Protokoll), Schätzfrage und Losentscheid (Losfee Hilde Hirsch), sehr großer Artikel zum Pokalfinale.

### 2.0 – Supercup und Champions League (später; beide ab Saison 3; beschlossen am 17.12.2026)
- Supercup: Meister gegen Pokalsieger vor dem ersten Ligaspiel; 7 Angriffe gegen 7 Abwehraktionen (siehe unten); optionaler Elfmeter-Joker (1 Ligachance); nur Titel.
- Champions League: je System Meister und Pokalsieger der Vorsaison (4 Vereine). Ist der Meister auch Pokalsieger, rückt der Pokalfinalist nach; der Vizemeister nur, wenn es keinen Pokal gab. Spieler mit zwei qualifizierten Vereinen wählt einen, für den anderen rückt der Nächste nach.
- Modus: Halbfinale über Kreuz (Meister A – Pokalsieger B und umgekehrt) mit Hin- und Rückspiel (Summe), dann ein Finale. Komplett im Supercup-Modus, ohne Chancen-Budget und **ohne** Elfmeter-Joker. Gleichstand: Elfmeterschießen, Schätzfrage, Aktivität, Los.
- Termine zwischen den Ligaspieltagen; am Saisonende: letzter Ligaspieltag → Pokalfinale → CL-Finale.
- Belohnung: Sieger 3, Finalgegner 1 Bonus-Chance für das Ligabudget der folgenden Saison.
- Zeitung: sehr großer Artikel zum Supercup und zum CL-Finale, eigene Texte für CL-Halbfinale (Hin- und Rückspiel), Angriff-für-Angriff-Erzählung.

### 1.1 – ältere Ideen (teilweise in 1.5 aufgegangen)
- Ligasysteme: 1./2. Liga (mind. 8 Vereine je Liga, direkte Auf-/Abstiege) und/oder parallele Ligen mit eigenen Namen, eigener Zeitung und Liga-Admins; Standardansicht nur die eigene Liga; ewige Tabelle zählt nur die 1. Liga.
- Bis zu 2 Vereine pro Konto, höchstens einer je Ligasystem (erfordert Änderung von `clubs.manager_id unique` und `_resolve_club`).
- Champions League (Meister und Pokalsieger, Henkelpokal-Symbol), eigener nicht übertragbarer Chancentopf je Wettbewerb.
- Supercup (Meister gegen Pokalsieger) ohne Chancen: je 7 Angriffe (Flügel/Mitte/langer Ball) und 7 Abwehraktionen (Manndeckung stoppt Flügel+Mitte, Abwehrriegel Mitte+langer Ball, Abseitsfalle langer Ball+Flügel), optional 1 Liga-Chance als sicherer „Elfmeter-Joker“, bei Gleichstand Elfmeterschießen, nur Titel ohne Prämie.
- Wöchentliche Zusammenfassung per Mail (z. B. sonntags; Versanddienst wie Resend mit eigener Domain).
- Bei Ligasystemen alle Inhalte (Zeitung, Kommentare, Umfragen) von Anfang an einer Liga zuordnen.
- Höchstgrenze aktuell 16 Vereine je Saison.

Die Pokal- und Supercup-Regeln stammen aus einem Konzeptdokument des Projektinhabers (außerhalb des Repositorys) und sind **noch nicht Teil des Regelwerks**.

## Abhängigkeiten und Grenzen

- Supabase (Postgres 17, Auth, Storage, pg_cron), Free-Tarif: keine automatischen Sicherungen, Pausieren bei Inaktivität, begrenzter Mailversand.
- GitHub Pages: nur statische Dateien, kein Server-Code.
- jsdelivr-CDN für supabase-js.
- Mailversand über Supabase ist ratenbegrenzt **[Grenzwerte ungeprüft]**.
- Höchstens 16 Vereine je Saison (Regel und Prüfung in `admin_start_season`).

## Aufräumplan Datenbank (beschlossen am 17.12.2026)

1. **Mit 1.5:** Alle Funktionen, die die Liga dazubekommen, werden komplett neu geschrieben statt per Textersetzung (`pg_get_functiondef` + `replace`) geflickt. Bisher gibt es 11 solcher Flicken in 7 Migrationen.
2. **Nach 1.5:** Eine Gesamtdatei `sql/basis/chancenliga_basis_1_5.sql` baut die Datenbank in einem Rutsch auf (Notfall und Neuaufbau). Die alten Migrationen wandern ins Archiv. Prüfung per Fingerabdruck-Vergleich gegen live. Live ändert sich dabei nichts.
3. **Wenn 1.5 sauber läuft:** Ein eigener kleiner Live-Schritt löscht ungenutzte Funktionen, führt die Zeitungstexte (`_report_texts`, `_report_texts_extra`, `_report_texts_100`) zusammen und entzieht die überflüssigen TRUNCATE-, REFERENCES- und TRIGGER-Rechte. Nur mit Andis OK.

Nicht im selben Schritt wie 1.5 umbauen, damit Fehler eindeutig zuzuordnen sind.

## Nach 2.0: Erklärvideos und Regelerklärung (beschlossen am 21.12.2026)

- **Mit 1.5 (erledigt am 21.12.2026):** Regelerklärung auf der Info-Seite neu: Worum es geht, Dein Einstieg, Liga (5 Kernregeln, Rest aufklappbar), Pokal, Ligen mit Auf- und Abstieg, zweiter Verein, neue häufige Fragen. Von Andi gegengelesen.
- **Nach 2.0:** Erklärvideos, animiert mit eingeblendetem Text, ohne Sprecher, als MP4 von Claude erstellt. Andi lädt sie auf seinen YouTube-Kanal, eingebettet wird per youtube-nocookie und erst nach Klick (kein Cookie-Banner nötig).
  - Spielkonzept und Seitenaufbau
  - Pokal
  - Supercup
  - Champions League
- Ablauf jedes Videos wird vorher mit Andi festgelegt.

## Bau 2.0 (lokal, nicht live)

- **Teil 1 (21.12.2026) fertig:** Migration 27 (KI-Pool), Tests 45 (P1–P20), alle 676 SQL-Tests grün, Klickpfad 1.5 weiter grün. Nebenbei behoben: Löschschutz `forbid_delete` (Migration 22) las bei anderen Tabellen `old.status` und lieferte eine unverständliche Meldung.
- Offen für die Oberfläche: Pool-Vereine aus Vereinslisten heraushalten (Feld `international`), Verwaltung des Pools, Vereinsseite (letzte 5 Spiele über alle Saisons, CL-Titel) – die Daten dafür kommen mit Teil 3.
- Spitznamen der Pool-Vereine (von Andi am 21.12. abgesegnet): Nerazzurri, Katalanen, Königlichen, Pariser, Citizens, Alte Dame (f), Adler, Bhoys, Gunners. Gespeichert ohne Artikel, der Artikel kommt aus dem Genus (sonst „die die Königlichen“, behoben in Teil C).
- **Teil 2 (21.12.2026) fertig:** Migration 28 (CL-Qualifikation), Tests 46, alle 700 SQL-Tests grün, Klickpfad 1.5 grün (der Start der Spielzeit legt dort jetzt eine CL an).
- Keine Wahl bis zur Auslosung (beschlossen 21.12.2026): `_cl_auto_choose` – höherer Tabellenplatz, bei Gleichstand erstes Ligasystem. Wird vor der Auslosung aufgerufen; Push-Erinnerung kommt mit Teil 5.
- **Teil 3 (21.12.2026) fertig:** Migration 29 (CL-Spielbetrieb), Tests 47, alle 732 SQL-Tests grün, Klickpfad 1.5 grün. Aktivität im Gleichstand zählt wie im Pokal Liga- und Pokal-Versäumnisse (nicht die CL).
- **Teil 4 (21.12.2026) fertig:** Migration 30 (Supercup), Tests 48, alle 752 SQL-Tests grün, Klickpfad 1.5 grün. „Aktivität“ zählt seit Andis OK vom 21.12. Liga, Pokal, CL und Supercup zusammen (gilt auch im Pokal).
- **Teil 5 (21.12.2026) fertig:** Migration 31 (Zeitung und Push), Tests 49, alle 768 SQL-Tests grün, Klickpfad 1.5 grün. Damit ist der Datenbank-Teil von 2.0 fertig.
- Vor dem Live-Gang von 2.0: Beispielartikel CL und Supercup an Andi zum Absegnen.
- Als Nächstes: Oberfläche 2.0 (Reiter CL und Supercup, Abgabeformulare, CL-Wahl unter „Mein Verein“, Verwaltung von KI-Pool, CL und Supercup, Vereinsseite der Pool-Vereine, Pool-Vereine aus Listen heraushalten).
- **Oberfläche 2.0, Teil A (21.12.2026) fertig:** `vorbereitet/2.0` (Kopie von 1.5, `VERSION` 2.0). Reiter „Wettbewerbe“ mit Unterreitern Pokal, Champions League, Supercup (startet dort, wo der eigene Verein als Nächstes abgeben muss); Supercup-Ansicht mit Aufstellung 7+7, Legende, Joker, Elfmeter, Schätzzahl, Ergebnis mit Bericht und Spielverlauf-Tabelle. Klickpfad 2.0: 61 Schritte grün. Als Nächstes Teil B: Champions-League-Ansicht.
- **Oberfläche 2.0, Teil B (21.12.2026) fertig:** Champions-League-Ansicht: Lostöpfe mit Herkunft und Auslosungstermin, Abgabe mit Rest-Budget von 16, Hinspiel-Ergebnis im Rückspiel, Elfmeter und Schätzzahl nur im Rückspiel und Finale, Turnierbaum mit Gesamtergebnis, Berichte, Vereinswahl. Klickpfad 2.0: 62 Schritte grün.
- **Oberfläche 2.0, Teil C (21.12.2026) fertig:** Migration 32 (`club_cups`: Pokal-, Supercup- und CL-Titel, CL-Teilnahmen, letzte 5 CL-Spiele), Tests 50, alle 778 SQL-Tests grün. Hinweisbox „Wettbewerbe“ auf Mein Verein (offene CL- und Supercup-Abgaben, CL-Wahl), Rubrik „Champions League und Supercup“ in der aktuellen Zeitung (Berichte der letzten vier Tage), Titel aller Wettbewerbe auf den Vereinsseiten, eigene Seite für Pool-Vereine (Teilnahmen, Titel, Form, letzte Spiele), Pool-Vereine aus allen Vereinslisten heraus (`S.clubs`), Vereinsnamen in der CL anklickbar. Klickpfad 2.0: 63 Schritte grün. Als Nächstes Teil D: Verwaltung „Wettbewerbe“.
- **Pokalberichte in der Zeitung (Andis OK vom 21.12.2026):** Die Rubrik heißt „Pokal, Champions League und Supercup“ und zeigt in der aktuellen Ausgabe die Berichte der letzten vier Tage; beim Pokal nur den Pokal des eigenen Ligasystems.
- **Oberfläche 2.0, Teil D (21.12.2026) fertig:** Verwaltungsreiter „Wettbewerbe“ (nur Haupt-Admin): Champions League mit Töpfen, Herkunft, Verzichten, offenen Wahlen (für einen Spieler wählen), „Jetzt auslosen“, Runden verschieben (Abgabetag, 20 Uhr; Reihenfolge geschützt) und nach Abgabeschluss „Jetzt auswerten“; Supercup je Ligasystem mit Verschieben und Auswerten; KI-Pool mit Bearbeiten, Pausieren und neuem Pool-Verein (ein Artikel vor dem Spitznamen wird entfernt). Klickpfad 2.0: 64 Schritte grün, 1.5 weiter 60 grün. Damit ist die Oberfläche von 2.0 fertig. Offen vor dem Live-Gang: Beispielartikel CL und Supercup, Regelwerk und Info-Seite ergänzen.

- **Release 1.0 live (22.12.2026, morgens):** Sicherung aller Tabellen im abgeschotteten Bereich `sicherung_20261222` der Live-Datenbank (nach 1.5 löschen, mit Andis OK), Migration 19 live, Seite 1.0 live, Regelwerk Version 2.1. Andi hat auf dem Handy getestet: alles in Ordnung; Admin-Hinweise ans Spielkonto testet er später.
- **1.0.1 live (22.12.2026):** Migration 19b (Prognosen der Trainer): knapp = 1–2 Tore, Verben passend zur Prognose, beide Zitate eines Spiels in einem Absatz mit gemeinsamem Urteil, kein Punkt im Zitat vor einem Komma. Tests 51, 795 SQL-Tests grün. Hinweis: Die Testdatei 51 läuft direkt nach 19b (Testlauf-Schlüssel „19b“).
- **1.0.2 live (22.12.2026):** Rückmeldung als vierter Knopf in der Knopfleiste, roter Punkt bei neuen Chat-Nachrichten (zuletzt gelesen je Gerät). Auch in vorbereitet/1.5 und 2.0.
- **1.0.3 live (22.12.2026):** roter Punkt an „Verwaltung“ und am Bereich bei unerledigten Rückmeldungen und offenen Vereinsanträgen (nur Haupt-Admin, Stand aus der Datenbank). Auch in vorbereitet/1.5 und 2.0.
- **Release 1.5 live (28.12.2026, abends nach Spieltag 8):** Sicherung `sicherung_20261228` (alle Tabellen), Migrationen 20–26 live, Seite 1.5 live, Regelwerk Version 2.2 (Abschnitte 10g–10j). Kontrolle: Saison 1 in Liga „Chancenliga“ und Spielzeit „Saison 1“, Abgaben, Buchungen und Ergebnisse unverändert, Pokal-Zeitjob angelegt. Beide Sicherungsbereiche (20261222, 20261228) nach Andis OK löschen.
- **Push 30.12.2026:** Abgabe-Erinnerungen (tag beginnt mit „erinnerung“) gehen mit Urgency „high“ raus, alles andere bleibt „normal“ (Andis Wunsch). Edge Function push-senden Version 3. Anlass: Zeitungs-Push kam bei Andi erst eine Stunde später an (Android-Stromsparmodus); vom Server war er pünktlich um 20:06 verschickt.
- **Release 2.0 live (31.12.2026, 18 Uhr):** Sicherung `sicherung_20261231` (alle Tabellen), Migrationen 27–32 live, Seite 2.0 live, Regelwerk Version 2.3 (Abschnitte 10k Champions League, 10l Supercup). Vorher zwei Textkorrekturen in Migration 31 (Andis OK): Finale-Artikel nennt die Prämie nur für Vereine, die sie bekommen (keine für KI-Gäste); Supercup „{L} blieb ohne Tor“ statt „traf gar nicht“. Kontrolle: Abgaben, Buchungen, Ergebnisse, Vereine und Teilnehmer unverändert, 9 KI-Gäste angelegt, Zeitjobs chancenliga_cl und chancenliga_supercup angelegt. CL und Supercup starten erst mit der nächsten Spielzeit. Alle drei Sicherungsbereiche nach Andis OK löschen.
