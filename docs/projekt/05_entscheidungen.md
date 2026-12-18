# 05 – Bewusste Entscheidungen

| Entscheidung | Grund | Konsequenz |
|---|---|---|
| **Regeln ausschließlich in der Datenbank** (SECURITY-DEFINER-Funktionen), keine Schreib-Policies | Manipulation über den Browser ausschließen; eine einzige Wahrheit | Neue Funktionen fast immer als SQL; Frontend bleibt dünn |
| **Keine Build-Kette, eine HTML-Datei** | Projektinhaber ist kein Entwickler; GitHub Pages ohne Build; einfacher Austausch | keine Module/Komponenten, kein TypeScript |
| **Buchungsliste statt Budget-Zahl**, unveränderbar | Nachvollziehbarkeit, keine Rechenfehler, Korrekturen als Gegenbuchung | Korrekturen nur über `korrektur`-Buchungen |
| **Reservierung = offene Abgabe** (keine Buchung) | eine Quelle für „verplant“; Ändern/Löschen einer Abgabe gibt Chancen sofort frei | Verbrauch wird erst bei der Auswertung gebucht |
| **Spielberichte regelbasiert, ohne KI** (vom Projektinhaber so gewünscht) | reproduzierbar, kostenlos, keine Gefahr, Geheimnisse zu verraten | neue Berichtsarten = neue Regel + Textvarianten in SQL |
| **Interview-Fragen und -Sätze als Daten** (Tabellen, Admin-Oberfläche) | Projektinhaber soll Texte ohne Programmierung erweitern können | Antworttypen steuern, welche Sätze im Bericht erscheinen |
| **Abgabeschluss fest 20:00, Auswertung 20:05 Uhr** | einfache, verlässliche Routine für die Spieler | Verschieben wählt nur den Tag |
| **Cron zweimal täglich (18:05 und 19:05 UTC)** | Sommer-/Winterzeit ohne Umstellung | Funktion prüft Berliner Stunde |
| **Migrationen wiederholbar** (ab 04) | gefahrlos erneut ausführen, wenn unklar ist, ob sie lief | aufwendigere Skripte |
| **Admin kann als jeder Verein handeln** (`p_club`) | Testen und Hilfe für Spieler | jede Managerfunktion braucht `_resolve_club` |
| **Keine Löschungen von Historie**; Meldungen, Umfragen, Kommentare laufen ab | Geschichte der Liga bleibt erhalten, Zeitung bleibt übersichtlich | Löschsperren per Trigger |
| **Fehlermeldungen als deutsche Exceptions** | Server ist die einzige Regelquelle, Frontend zeigt nur an | Texte sind UI |
| **KI-Verein mit Zufall** | soll nicht durchschaubar sein | Tests dürfen keine genauen KI-Werte erwarten |
| **Kein Datenmüll für die laufende Saison** (Vorgabe Projektinhaber) | keine Übergangslösungen, die später bleiben | neue Funktionen gelten oft erst ab der nächsten Saison (z. B. Meistertipp ab Saison 2) |
| **Publishable Key im Quelltext** | ist laut Supabase für den Browser gedacht; Schutz über RLS | der `service_role`-Key darf nie in den Browser oder ins Repository |
