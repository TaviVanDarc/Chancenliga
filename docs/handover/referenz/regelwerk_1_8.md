# Chancenliga – Regelwerk und Testfälle

Version 1.8 · Stand 09.12.2026 · Verbindliche Vorgabe für die Entwicklung. Regeln werden nur nach ausdrücklicher Freigabe des Projektinhabers geändert.

## 1. Grundsätze

- Das Ergebnis eines Spiels hängt ausschließlich von den eingesetzten Chancen beider Vereine ab. Es gibt keine Kader, Aufstellungen, Transfers, Verletzungen, Taktik oder Spielerentwicklung.
- Alle Regeln werden serverseitig (in der Datenbank) durchgesetzt. Das Frontend zeigt nur an und darf nichts entscheiden.
- Eingesetzte Chancen und verbleibende Budgets sind geheim. Sichtbar sind sie nur für den jeweiligen Manager und den Administrator.
- Historische Daten werden niemals gelöscht.
- Alle Zeiten gelten in deutscher Zeit (Europe/Berlin).

## 2. Saison und Spielplan

- Teilnehmerzahl: mindestens 4, höchstens 16 Vereine. Zunächst gibt es nur eine Liga.
- Jeder Verein spielt gegen jeden anderen zweimal (Hinrunde und Rückrunde). Die Rückrunde dreht Heim- und Auswärtsrecht der Hinrunde um.
- Der Spielplan wird automatisch erstellt.
- Bei ungerader Teilnehmerzahl hat pro Spieltag ein Verein spielfrei. Die Pausen werden möglichst gleichmäßig verteilt. Ein spielfreier Spieltag ist kein Versäumnis.
- Standardmäßig finden höchstens zwei Spieltage pro Woche statt. Der Administrator kann den Höchstwert je Saison zwischen 1 und 7 festlegen, auch während der laufenden Saison. Er gilt für die Spielplanerstellung und für Verschiebungen.
- Jeder Spieltag hat einen festen Tag mit fester Uhrzeit als Abgabeschluss (Deadline). Der Administrator kann Spieltage und damit die Deadline verschieben, zum Beispiel wegen Feiertagen oder Urlaub.
- Eine Saison beginnt erst, wenn der Administrator sie freigibt oder der festgelegte Starttermin erreicht ist.
- Sobald die Saison gestartet ist, ist die Teilnehmerliste eingefroren: keine neuen Teilnehmer, keine Austritte, keine Ersatzvereine, keine Änderung der Teilnehmerzahl. Auch inaktive Vereine bleiben bis zum Saisonende dabei.
- Jeder Manager gründet nach der Registrierung einmalig seinen eigenen, erfundenen Verein: Name, Kürzel (2 bis 5 Zeichen aus A–Z, 0–9, Ä, Ö, Ü), 1 bis 3 Vereinsfarben und optional ein Logo (PNG oder JPG). Name und Kürzel sind eindeutig. Bestehende Vereine werden nicht nachgebildet.
- Nach der Gründung kann der Manager nur noch das Logo ändern. Name, Kürzel und Farben ändert ausschließlich der Administrator. Der Administrator kann auch Vereine ohne Manager anlegen.
- Ein neuer Verein ist sofort verfügbar. Der Administrator wählt vor jedem Saisonstart aus, welche Vereine teilnehmen.
- Testversion: 4 Vereine (BMG, S04, BVB, KOE), 6 Spieltage (3 Hinrunde, 3 Rückrunde), 3 Heim- und 3 Auswärtsspiele je Verein. Die vier Testvereine bleiben vorerst zu Testzwecken bestehen und werden später entfernt.

## 3. Chancenbudget

- Startbudget je Verein: Anzahl der Gegner × 5 Chancen. Beispiele: 4 Vereine = 15, 10 Vereine = 45, 16 Vereine = 75.
- Zum Startbudget kommt eine eventuelle Meisterprämie aus der Vorsaison (siehe Abschnitt 10).
- Die Chancen dürfen frei verteilt werden. Es gibt keine Obergrenze pro Spiel oder Gegner. Das gesamte Budget darf in einem einzigen Spiel eingesetzt werden.
- Nicht verwendete Chancen verfallen am Saisonende.
- Das Budget wird als Buchungsliste geführt (Startbudget, Reservierung, Verbrauch, Strafe, automatischer Einsatz, Bonus, Korrektur). Jede Buchung hat Datum und Ursache.
- Verfügbar ist, was weder verbraucht noch reserviert noch als Strafe abgezogen wurde. Das Budget darf nie negativ werden.

## 4. Chancenabgabe

- Vor jedem Spieltag trägt jeder Manager seine Chancen für sein Spiel ein.
- Erlaubt sind nur ganze Zahlen von 0 aufwärts, höchstens so viele, wie verfügbar sind.
- Abgaben sind nur möglich, solange die Saison läuft. Vor dem Saisonstart und nach dem Saisonende werden sie abgelehnt.
- Bis zur Deadline darf die Abgabe beliebig oft geändert oder gelöscht werden. Nach der Deadline ist keine Änderung mehr möglich.
- 0 Chancen ist eine gültige Abgabe. Sie ist kein Versäumnis und kostet keine Strafe.
- Alle Spieltage der Saison können im Voraus geplant werden, ohne zeitliche Grenze (ab 0.9.2). Eingetragene Chancen künftiger Spiele sind reserviert. Wird eine Abgabe reduziert oder gelöscht, sind die freigewordenen Chancen sofort wieder verfügbar.
- Der Server prüft jede Abgabe selbst. Manipulationen am Browser dürfen keine zusätzlichen Chancen ermöglichen.

## 5. Geheimhaltung

- Die konkrete Abgabe ist nur für den jeweiligen Manager und den Administrator lesbar.
- Das Budget eines Vereins sehen nur der Manager des Vereins und der Administrator.
- Öffentlich sichtbar ist ausschließlich der Status „Abgabe erfolgt“ oder „noch offen“.
- Der Schutz gilt auch bei direkten Abfragen an die Datenbank, nicht nur in der Oberfläche.
- Auch eine spätere Liga-Zeitung darf niemals exakte Abgaben veröffentlichen.

## 6. Auswertung und Tabelle

- Das Ergebnis ist die Gegenüberstellung der eingesetzten Chancen. Beispiel: Heim 5, Auswärts 3 ergibt 5:3.
- Punkte: Sieg 3, Unentschieden 1, Niederlage 0.
- Die Auswertung läuft täglich um 20:05 Uhr automatisch (siehe 10c). Der Administrator kann einen Spieltag zusätzlich per Button von Hand auswerten.
- Die Auswertung ist gegen doppelte Ausführung geschützt. Ein bereits ausgewerteter Spieltag verändert weder Ergebnisse noch Budgets, auch nicht bei zwei gleichzeitigen Klicks.
- Tabellenreihenfolge, in dieser Reihenfolge angewendet:
  1. Punkte
  2. Tordifferenz
  3. Anzahl Siege
  4. Direkter Vergleich der punktgleichen Vereine (Mini-Tabelle aus den Spielen untereinander: erst Punkte, dann Tordifferenz)
  5. Höchster Saisonsieg (größere Tordifferenz in einem gewonnenen Spiel ist besser)
  6. Höchste Saisonniederlage als Negativkriterium (die geringere Niederlage ist besser)
- Ist danach noch Gleichstand, teilen sich die Vereine denselben Rang. Entscheidend ist vor allem die Frage, wer Meister wird. Gleiche Ränge dahinter sind unproblematisch.

## 7. Einzelne versäumte Abgabe

Hat ein Manager bis zur Deadline nichts eingetragen:

- Der Verein erzielt 0 Tore. Es werden ausdrücklich nicht automatisch 2 Tore erzielt.
- Dem Verein werden 2 Chancen vom Saisonbudget abgezogen. Der Abzug erfolgt von der am weitesten in der Zukunft liegenden Abgabe. Hat diese nur 1 Chance, wird die zweite Chance von der davor liegenden Abgabe genommen. Der Manager kann so seine Planung noch nachbessern.
- Wird eine geplante Abgabe durch den Abzug auf 0 reduziert, bleibt sie als gültige Abgabe mit 0 Chancen bestehen. Der Manager kann sie bis zur Deadline ändern.
- Sind keine Chancen für künftige Spiele reserviert, wird vom freien Budget abgezogen.
- Sind weniger als 2 Chancen vorhanden, wird der Rest vollständig abgezogen. Das Budget wird nie negativ.
- Der Zähler für aufeinanderfolgende Versäumnisse erhöht sich um 1.
- Der Gegner erzielt ganz normal so viele Tore, wie er Chancen eingesetzt hat.
- Versäumen beide Vereine, endet das Spiel 0:0 (je 1 Punkt) und beide erhalten die Strafe.
- Eine gültige Abgabe setzt den Zähler wieder auf 0.

## 8. Inaktivität und Wiedereinstieg

- Wer vier Abgaben in Folge versäumt, wird als inaktiv markiert. Die vierte Versäumnis wird noch normal bestraft (0 Tore, minus 2 Chancen).
- Der Verein bleibt bis Saisonende in der Liga. Niemand wird entfernt.
- Ab dem nächsten Spiel setzt das System für jedes ausstehende Spiel automatisch 2 Chancen ein. Der Verein erzielt entsprechend 2 Tore. Sind nur 1 oder 0 Chancen vorhanden, wird nur der Rest eingesetzt (1 Tor beziehungsweise 0 Tore). Die Automatik übernimmt alle noch nicht ausgewerteten Spiele. Bereits vorhandene manuelle Abgaben für künftige Spiele werden ersetzt und ihre Reservierungen freigegeben. Ältere manuelle Abgaben haben nach Eintritt der Inaktivität keinen Vorrang.
- Der inaktive Verein bleibt ein normaler Gegner und wird nie zum Freilos.
- Wiedereinstieg: Der Manager kann einen Wiedereinstieg beantragen. Der Administrator muss ihn bestätigen. Bis zur Bestätigung läuft die Automatik weiter. Danach ist der Zähler wieder 0 und der Manager gibt wieder selbst ab. Diese Regel wurde bewusst vom Projektinhaber festgelegt und gilt auch mitten in der Saison.
- Nach Saisonende entscheidet der Administrator, ob der Verein in der nächsten Saison wieder teilnimmt. Account und Verein bleiben bestehen, es werden keine Daten gelöscht.

## 9. Administration und Änderungsprotokoll

- Der Administrator kann Ergebnisse korrigieren. Dazu ändert er die eingesetzten Chancen des Spiels. Das Budget des Vereins gleicht sich automatisch um die Differenz an, damit Ergebnis und Budget stimmig bleiben.
- Würde eine Korrektur das Budget eines Vereins negativ machen, wird sie vollständig abgelehnt. Ergebnis und Budgets beider Vereine bleiben dann unverändert. Eine Korrektur ändert nur Chancen, Tore und Budget, nicht Strafen oder den Versäumnis-Zähler.
- Jede administrative Änderung (Ergebniskorrektur, Spieltagsverschiebung, Aktivierung, Wiedereinstieg und so weiter) wird mit Datum, Benutzer, Grund sowie alten und neuen Werten protokolliert.
- Wird ein Spieltag verschoben, bleiben vorhandene Abgaben erhalten und sind bis zur neuen Deadline änderbar.
- Administratorrechte werden serverseitig geprüft. Ein Verstecken im Frontend genügt nicht.
- Testversion: Es gibt einen sicheren Administratorzugang mit Umschalter „Als Verein X handeln“, damit der Administrator alle vier Vereine verwalten und die Geheimhaltung trotzdem testen kann.

## 10. Meisterprämie

- Der Administrator legt beim Saisonstart die Meisterprämie dieser Saison fest: für Platz 1 bis 5 je 0 bis 10 Zusatzchancen. Ein hinterer Platz bekommt nie mehr als ein vorderer, gleiche Werte sind erlaubt. Vorbelegt sind die zuletzt verwendeten Werte, beim ersten Mal 3, 1, 0, 0, 0. Die Prämie ist auch in der ersten Saison ohne Vorsaison einstellbar und während der Saison für alle sichtbar.
- Bei geteilten Plätzen erhält jeder Verein den Bonus seines Platzes. Übersprungene Plätze vergeben nichts: Bei zwei Vereinen auf Platz 1 gibt es zum Beispiel keinen Platz 2.
- Ausgezahlt wird die Prämie zum Start der nächsten Saison, nach den Werten, die beim Start der abgeschlossenen Saison festgelegt wurden. Vorausgewählt ist die Auszahlung aus der zuletzt beendeten Saison. Der Administrator kann sie in Ausnahmefällen aussetzen, zum Beispiel wenn viele neue Vereine dazukommen. Die Prämie erhalten nur Vereine, die in der neuen Saison teilnehmen. Sie verfällt und rückt nicht an andere Vereine nach.
- Interview-Bonus: In der ersten Version wird nur eine Erweiterungsmöglichkeit vorgesehen, aber keine Regel umgesetzt.

## 10a. Zeitung, Vereinsseite und Historie

- Nach der Anmeldung erscheint die Zeitung (Chancenliga-Kurier). Sie zeigt den wichtigsten Spielbericht des zuletzt ausgewerteten Spieltags als Aufmacher, die weiteren Spielberichte, die Ergebnisse, einen Tabellenausschnitt, den nächsten Abgabeschluss und die Meldungen der Ligaleitung.
- Meldungen schreibt, bearbeitet und löscht nur der Administrator. Manager-Beiträge kommen später über Interviews.
- Spielberichte entstehen automatisch nach festen Regeln, ohne KI: zum Beispiel neuer Tabellenführer, Niederlage des Spitzenreiters, Überraschung, Kantersieg ab 3 und Schützenfest ab 5 Toren Unterschied, Siegesserie ab 3 Siegen, erster Saisonsieg, versäumte Abgabe, Nullnummer. Pro Fall gibt es mehrere Textvarianten. Der wichtigste zutreffende Fall bestimmt den Bericht.
- Ein Bericht wird einmalig bei der Auswertung erzeugt und gespeichert. Spätere Ergebniskorrekturen ändern ihn nicht.
- Berichte nennen nur Ergebnisse und Tabellenplätze, niemals Budgets oder geplante Abgaben.
- Jeder Verein hat eine öffentliche Vereinsseite im Design seiner Farben mit Wappen, Meistersternen, Manager, aktuellem Platz, Bilanz, Form der letzten 5 Spiele, Spielen der Saison, Titeln und Platz in der ewigen Tabelle. Budget und Abgaben sieht nur der eigene Manager.
- Meistersterne: 1 Stern ab 1 Titel, 2 ab 3, 3 ab 5, 4 ab 10, 5 ab 20 Titeln.
- Bei geteiltem Platz 1 sind alle Vereine auf Platz 1 Meister und erhalten jeweils einen Titel.
- Die Historie zeigt alle Meister und die ewige Tabelle. Gezählt werden nur beendete Saisons. Die Geschichte gehört zum Verein und bleibt bei einer Umbenennung erhalten.
- Testsaisons werden vor dem öffentlichen Start gelöscht, damit sie nicht in die Historie eingehen.
- Das Kopfmenü bleibt beim Scrollen sichtbar. Auf dem Handy zeigt die Tabelle nur Platz, Kürzel, Spiele, Tordifferenz und Punkte. Der Reiter „Updates“ (ab 10.12.2026) zeigt die aktuelle Versionsnummer, die geplanten Updates mit ungefährem Zeitpunkt und die bisher erschienenen ab 0.9; aufgeführt wird nur, was die Spieler betrifft.

## 10b. Spitznamen, Derbys, Meldungen und Berichte (ab 0.8)

- Spitzname: freiwillig, ohne Artikel, mit Artikelwahl der/die/das/die (Mehrzahl). Der Manager setzt ihn einmalig bei der Gründung, danach ändert ihn nur der Administrator. Fälle und Verbformen bildet das System automatisch; eine Vorschau zeigt die Formen bei der Eingabe. Ohne Spitzname verwendet die Zeitung den vollen Vereinsnamen.
- Derbys: höchstens 2 je Verein in einer Rangfolge (Rang 1 Erzrivale, Rang 2 Derby). Nur der Administrator stellt sie ein, auf Wunsch der Manager. Jeder Verein hat seine eigene Liste; für die Schlagzeile zählt die stärkere Sicht der beiden Vereine.
- Angst- und Lieblingsgegner: berechnet aus den letzten 10 Duellen, mindestens 4. Angstgegner bei höchstens 0,9 Punkten pro Spiel, Lieblingsgegner ab 2,1. Anzeige auf der Vereinsseite.
- Meldungen: Überschrift rot und fett. Laufzeit wählbar: bis zur nächsten Auswertung, bis nach Spieltag X, bis Saisonende (Standard) oder dauerhaft. Abgelaufene Meldungen verschwinden aus der Zeitung und werden bei der nächsten Auswertung nach ihrem Ablauf automatisch gelöscht (ab 0.8.5); „dauerhaft“ wird nie automatisch gelöscht. Löschen von Hand ist jederzeit möglich. Die neueste Meldung steht oben.
- Verschiebung: Beim Verschieben eines Spieltags entsteht automatisch eine Meldung mit neuem Abgabeschluss und Grund (Häkchen „In der Zeitung melden“, standardmäßig gesetzt). Sie läuft bis zu diesem Spieltag.
- Meisterbericht: Beim Saisonende entsteht automatisch ein Bericht mit Titelzahl (erstmals, zum x-ten Mal, Titel verteidigt), Bilanz, höchstem Sieg und Vorsprung. Er ist Aufmacher, bis in der neuen Saison der erste Spieltag ausgewertet ist. Bei geteiltem Titel werden alle Meister genannt, eindeutig als geteilter Titel; keiner wird als alleiniger Meister dargestellt.
- Meisterliste: neben jeder Saison steht die Teilnehmerzahl.
- Vereinsfarbe: Knöpfe, Chancen-Punkte und Zahl auf „Mein Verein“ sowie Faktenkästen auf der Vereinsseite in Vereinsfarbe. Ist der Kontrast auf Weiß zu gering, wird die Zweitfarbe oder eine abgedunkelte Farbe verwendet.
- Berichte über Versäumnisse: Eine versäumte Abgabe wird als „erkrankter Trainer“ erzählt. Spielt die Automatik für einen inaktiven Verein, steht ein „Interimstrainer“ an der Seitenlinie; dieser Verein wird nie als säumig gemeldet. Strafchancen werden in Berichten nie erwähnt. Ab 0.8.5 haben hohe Siege Vorrang: Schützenfest (ab 5 Tore Unterschied) wird nur von „neuer Tabellenführer“ übertroffen, der Kantersieg (ab 3) schlägt alle Berichte über kranke Trainer und Interimstrainer.
- Neue Berichtsfälle: Erzrivalen- und Derbysieg oder -remis, „Fluch gebrochen“ (Sieg gegen den Angstgegner), „Knapper Auswärtssieg“ (ein Tor Unterschied).
- Geteilte Tabellenführung: Tabellenführer sind alle Vereine auf Platz 1, frühestens ab dem 2. Spieltag. „Neuer Tabellenführer“ nur, wenn der Verein danach allein vorne steht und vorher nicht Erster war. „Tabellenführer nur Remis“ nur, wenn genau einer der beiden Vereine vorne stand.

## 10c. Anmeldung, Umfragen, doppelte Runde, KI-Verein, Auswertung (ab 0.9)

- Abgabeschluss ist immer 20:00 Uhr deutscher Zeit. Täglich um 20:05 Uhr werden alle fälligen Spieltage automatisch ausgewertet. Der Administrator kann jederzeit von Hand auswerten. Beim Verschieben wählt er nur den Tag.
- Anmeldephase: Mit „Saison beenden“ beginnt die Anmeldung für die nächste Saison. Manager melden sich unter „Mein Verein“ an oder ab, bis die neue Saison startet. Ein in dieser Zeit gegründeter Verein ist automatisch angemeldet. Angemeldete Vereine sind beim Anlegen der neuen Saison vorausgewählt. Die Entscheidung über die Teilnehmer bleibt beim Administrator.
- Umfragen: nur der Administrator stellt sie, mit 2 bis 10 Antworten, wahlweise eine oder mehrere Antworten. Jeder stimmt einmal ab, anonym und ohne Änderung. Das Ergebnis ist sofort für alle sichtbar. Getrennte Laufzeiten für „abstimmen bis“ und „sichtbar bis“. Abgelaufene Umfragen werden bei der nächsten Auswertung gelöscht.
- Doppelte Hin- und Rückrunde: wählbar bis 8 Vereine. Jeder spielt viermal gegen jeden, je zweimal mit Heimrecht. Startbudget dann 10 Chancen pro Gegner.
- KI-Verein (z. B. „KI Kickers“): ohne Manager, spielt nur mit, wenn der Administrator ihn aufnimmt, und meldet sich nie selbst an. Er spielt voll mit (Meistertitel, Sterne, Prämie, ewige Tabelle). Pro Saison wird zufällig und geheim einer von vier Abläufen gewählt: gleichmäßig, heimstark, Spätzünder, launisch. Er setzt seine Chancen erst bei der Auswertung, kennt keine fremden Abgaben und setzt im letzten Spiel den Rest. Er ist nie säumig.

## 11. Testfälle für die Testversion

Ausgangslage: 4 Vereine, Budget je 15 Chancen, 6 Spieltage. Jeder Fall wird automatisch getestet. Erwartung jeweils in Klammern.

**Eingabeprüfung**

1. Mehr Chancen eintragen als verfügbar, zum Beispiel 3 bei nur 2 verfügbaren. (Abgelehnt, Fehlermeldung, nichts gespeichert.)
2. Negative Zahl, zum Beispiel -1. (Abgelehnt.)
3. Dezimalzahl, zum Beispiel 2,5, sowie Text oder leere Eingabe. (Abgelehnt.)
4. 0 Chancen einsetzen. (Gültige Abgabe, 0 Tore, kein Zähler, keine Strafe.)
5. Abgabe mehrfach ändern, zum Beispiel 3, dann 5, dann 1. (Nur der letzte Wert zählt, die Reservierung passt sich jedes Mal an.)

**Vorausplanung und Reservierung**

6. Spieltage 2, 3 und 4 mit je 4 Chancen verplanen. (12 reserviert, 3 verfügbar. Für Spieltag 5 sind höchstens 3 erlaubt.)
7. Eine Abgabe von 4 auf 1 reduzieren, danach löschen. (Erst 3, dann alle 4 Chancen sind wieder verfügbar.)
8. Abgabe für einen Spieltag, der mehr als drei Wochen entfernt ist. (Erlaubt, seit 0.9.2 gibt es keine Zeitgrenze.)
9. Abgabe nach der Deadline ändern oder löschen, auch durch direkten Aufruf am Server. (Abgelehnt.)

**Geheimhaltung und Rechte**

10. Manager BMG versucht, die Abgabe oder das Budget von S04 zu lesen, auch per direkter Abfrage. (Nicht möglich. Sichtbar ist nur „Abgabe erfolgt“.)
11. Ein Nicht-Administrator versucht, einen Spieltag auszuwerten oder zu korrigieren. (Abgelehnt.)

**Auswertung**

12. Spieltag auswerten. (Ergebnisse gleich den Abgaben, Punkte und Tabelle stimmen, Budgets sind verbraucht.)
13. Denselben Spieltag zweimal auswerten, auch zweimal gleichzeitig. (Zweiter Versuch ändert nichts, Hinweis „bereits ausgewertet“.)
14. Beide Vereine einer Partie versäumen die Abgabe. (0:0, je 1 Punkt, beide minus 2 Chancen.)

**Versäumte Abgabe**

15. BMG versäumt Spieltag 1, der Gegner setzt 4 ein. (0:4, BMG minus 2 Chancen, Zähler 1.)
16. BMG hat alle Spieltage geplant und versäumt einen. (Abzug von 2 Chancen bei der am weitesten in der Zukunft liegenden Abgabe.)
17. Die letzte Abgabe hat nur 1 Chance. (1 Chance dort, 1 Chance bei der davor liegenden Abgabe abgezogen.)
18. Nur noch 1 Chance übrig, dann Versäumnis. (Abzug 1, Budget 0, nie negativ.)
19. Nur noch 0 Chancen, dann Versäumnis. (Budget bleibt 0.)

**Inaktivität**

20. Drei Versäumnisse in Folge. (Noch aktiv.)
21. Drei Versäumnisse, dann eine gültige Abgabe, dann wieder Versäumnisse. (Zähler wurde auf 0 gesetzt.)
22. Vier Versäumnisse in Folge. (Verein ist inaktiv, bleibt in Liga und Tabelle, kein Entfernen.)
23. Inaktiver Verein mit 5 Chancen bei drei weiteren Spielen. (2 Tore, 2 Tore, 1 Tor. Budget danach 0.) Variante: Der Verein hatte vorher Abgaben für Spieltag 5 (4 Chancen) und Spieltag 6 (3 Chancen) eingetragen. (Beide werden durch die Automatik ersetzt, die Reservierungen sind frei, es gilt der automatische Einsatz wie oben.)
24. Inaktiver Verein mit 0 Chancen. (0 Tore, Gegner trotzdem normales Spiel ohne Freilos.)
25. Wiedereinstiegsantrag. (Bis zur Bestätigung läuft die Automatik, nach Bestätigung Zähler 0 und eigene Abgabe wieder möglich.)

**Administration**

26. Ergebniskorrektur. (Ergebnis und Budget gleichen sich an, Eintrag im Änderungsprotokoll mit Grund.)
27. Spieltag verschieben. (Neue Deadline, vorhandene Abgaben bleiben, Protokolleintrag.)
28. Teilnehmer nach Saisonstart hinzufügen oder entfernen. (Nicht möglich.)

**Spielplan und Tabelle**

29. Spielplan mit 4 Vereinen. (6 Spieltage, jeder Verein 3 Heim- und 3 Auswärtsspiele, Rückrunde dreht die Hinrunde um.)
30. Spielplan mit 5 oder 7 Vereinen. (Spielfrei gleichmäßig verteilt, nie als Versäumnis gewertet, höchstens so viele Spieltage pro Woche wie eingestellt, Standard zwei.)
31. Gleichstand bei Punkten. (Reihenfolge nach Tordifferenz, Siegen, direktem Vergleich, höchstem Saisonsieg, geringster Saisonniederlage.)

**Ergänzungen ab Version 1.2**

32. Ergebniskorrektur, die ein Budget negativ machen würde. (Abgelehnt, Ergebnis und beide Budgets bleiben unverändert.)
33. Zwei gleichzeitige Abgaben desselben Vereins, die zusammen das Budget übersteigen. (Die zweite Abgabe wird abgelehnt.)
34. Einen Verein am selben Spieltag zweimal ansetzen. (Abgelehnt.)
35. Höchstwert auf 3 Spieltage pro Woche setzen. (Spielplan mit drei Wochentagen möglich, beim Verschieben höchstens drei Spieltage je Woche.)
36. Abgabe vor dem Saisonstart. (Abgelehnt.)

**Ergänzungen ab Version 1.3**

37. Manager gründet einen Verein mit Umlaut-Kürzel, drei Farben und Logo. (Gespeichert, Logo auf höchstens 256 Pixel verkleinert.)
38. Zweiten Verein gründen. (Abgelehnt.)
39. Vereinsname oder Kürzel doppelt, auch in anderer Groß- und Kleinschreibung. (Abgelehnt.)
40. Logo als GIF oder SVG oder in den Ordner eines fremden Vereins hochladen. (Abgelehnt.)
41. Manager versucht, Name oder Farben seines Vereins zu ändern. (Nicht möglich, nur das Logo.)
42. Bonus mit aufsteigenden Werten oder einem Wert über 10. (Abgelehnt.)
43. Prämie 6, 6, 2, 1, 0 in der Vorsaison, dort geteilter Platz 1. (Beide plus 6, Platz 3 plus 2, kein Platz 2.)
44. Saisonstart mit ausgesetzter Auszahlung. (Nur Startbudget.)

**Ergänzungen ab Version 1.4**

45. Meisterprämie in der ersten Saison ohne Vorsaison einstellen. (Gespeichert und in der Tabelle angezeigt, niemand bekommt sofort Zusatzchancen.)
46. Start der Folgesaison mit Auszahlung und neuen Prämienwerten. (Gutschrift nach den Werten der Vorsaison, nicht nach den neu eingestellten.)
47. Ein Verein aus den Top 5 nimmt an der Folgesaison nicht teil. (Seine Prämie verfällt.)

**Ergänzungen ab Version 1.5**

48. Spieltag auswerten. (Je Spiel genau ein Bericht, der wichtigste Bericht ist Aufmacher der Zeitung.)
49. Ein Verein übernimmt allein Platz 1. (Bericht „neuer Tabellenführer“.)
50. Ergebnis nachträglich korrigieren. (Der gespeicherte Bericht bleibt unverändert.)
51. Manager versucht, eine Meldung zu schreiben oder zu löschen. (Abgelehnt.)
52. Saison mit geteiltem Platz 1 beenden. (Zwei Meister in der Meisterliste, beide mit Titel und Stern.)
53. Laufende Saison. (Zählt nicht für Meisterliste und ewige Tabelle.)
54. Manager öffnet die Vereinsseite eines anderen Vereins. (Managername sichtbar, Budget und Abgaben nicht.)
55. Tabelle auf dem Handy (390 Pixel breit). (Kein seitliches Scrollen, Kürzel statt Vereinsname.)

**Ergänzungen ab Version 1.6**

56. Spitzname „Geißböcke“ (Mehrzahl). (Dativ „den Geißböcken“, Verbform in der Mehrzahl.)
57. Spitzname „BMG“ (der). (Genitiv „des BMG“ ohne -s.)
58. Manager ändert seinen Spitznamen nach der Gründung. (Abgelehnt, nur der Administrator.)
59. Drei Derbygegner oder sich selbst als Derby eintragen. (Abgelehnt.)
60. Meldung mit Laufzeit „bis zur nächsten Auswertung“, dann Spieltag auswerten. (Verschwindet aus der Zeitung, bleibt in der Verwaltung.)
61. Spieltag verschieben mit Häkchen. (Meldung mit neuem Abgabeschluss und Grund.) Ohne Häkchen. (Keine Meldung.)
62. Saison beenden. (Meisterbericht mit Titelzahl, Bilanz, höchstem Sieg und Vorsprung.) Bei geteiltem Platz 1. (Beide genannt, als geteilter Titel.)
63. Inaktiver Verein spielt mit Automatik. (Bericht mit Interimstrainer, nicht als säumig.)
64. Versäumte Abgabe. (Bericht mit erkranktem Trainer, keine Strafchancen im Text.)
65. Sieg gegen einen Gegner mit höchstens 0,9 Punkten pro Spiel aus mindestens 4 Duellen. (Bericht „Fluch gebrochen“.)
66. Zwei Vereine punktgleich auf Platz 1. (Kein „neuer Tabellenführer“.)

**Ergänzungen ab Version 1.7**

67. Anmeldung während laufender Saison. (Abgelehnt.) Nach Saisonende. (Angemeldet, in der neuen Saison vorausgewählt.)
68. KI-Verein über eine Saison. (Setzt jedes Spiel selbst, verbraucht genau sein Budget, nie säumig, Ablauf geheim.)
69. 5 Vereine mit doppelter Runde. (20 Spieltage, jedes Paar viermal, Startbudget 40.) 9 Vereine doppelt. (Abgelehnt.)
70. Umfrage mit einer Antwort zweimal abstimmen oder nach Ablauf abstimmen. (Abgelehnt, Ergebnis bleibt sichtbar.)
71. Automatische Auswertung. (Nur fällige Spieltage, nur um 20:05 Uhr, von außen nicht aufrufbar.)

## 12. Bestätigte Klarstellungen

Diese Punkte wurden vom Projektinhaber am 01.12.2026 bestätigt:

- Direkter Vergleich: Bei mehr als zwei punktgleichen Vereinen zählt eine Mini-Tabelle (Punkte, dann Tordifferenz) der Spiele untereinander.
- Höchster Saisonsieg bedeutet die größte Tordifferenz in einem gewonnenen Spiel, nicht die meisten Tore.
- Strafabzug: Zuerst wird von den zeitlich spätesten Reservierungen abgezogen und erst danach vom freien Budget.
- Bei einem inaktiven Manager übernimmt die Automatik alle noch nicht ausgewerteten Spiele. Vorhandene künftige Abgaben werden ersetzt, es gibt keine Vorrangregel für ältere manuelle Abgaben.

Am 07.12.2026 hat der Projektinhaber zusätzlich bestätigt:

- Ergebniskorrektur: Würde ein Budget negativ, wird die Korrektur vollständig abgelehnt.
- Eine Ergebniskorrektur ändert keine Strafen und nicht den Versäumnis-Zähler.
- Senkt ein Strafabzug eine geplante Abgabe auf 0, bleibt sie als gültige 0-Abgabe bestehen.
- Abgaben sind nur während der laufenden Saison möglich.
- Geteilter Platz 1: Alle Vereine auf Platz 1 erhalten den Meisterbonus, einen Vizemeister gibt es dann nicht.
- Spieltage pro Woche: Standard 2, vom Administrator je Saison auf 1 bis 7 einstellbar, auch während der Saison.
- Die zeitgesteuerte Auswertung wird später umgesetzt.

Ebenfalls am 07.12.2026 bestätigt (Version 1.3):

- Bonus aus der Vorsaison standardmäßig eingeschaltet, abschaltbar.
- Bonus für Platz 1 bis 5 je 0 bis 10 Chancen, beim Saisonstart einstellbar; gleiche Werte erlaubt, ein hinterer Platz nie mehr als ein vorderer; keine feste Obergrenze im Verhältnis zum Startbudget.
- Geteilte Plätze: jeder erhält den Bonus seines Platzes.
- Jeder Manager erfindet seinen eigenen Verein; danach ändert er nur noch das Logo, alles andere der Administrator.
- Logos nur als PNG oder JPG.
- Neue Vereine sind sofort verfügbar.
- Die vier Testvereine bleiben vorerst bestehen.

Am 08.12.2026 bestätigt (Version 1.4):

- Der Bonus ist eine Meisterprämie: Er wird beim Saisonstart für die laufende Saison festgelegt und erst zum Start der nächsten Saison gutgeschrieben.
- Die Prämie ist auch ohne Vorsaison einstellbar.
- Die Hoheit liegt beim Administrator: Er kann die Auszahlung in Ausnahmefällen aussetzen, etwa wenn viele neue Vereine dazukommen.
- Nimmt ein Verein an der Folgesaison nicht teil, verfällt seine Prämie.
- In der Tabelle steht bei hochgeladenem Logo nur das Logo, sonst der Farbstreifen; das Kürzel entfällt dort.

Ebenfalls am 07. und 08.12.2026 bestätigt (Version 1.5):

- Startseite als Zeitung mit Meldungen des Administrators und aktuellen Ergebnissen; Manager-Beiträge erst später über Interviews.
- Spielberichte regelbasiert ohne KI, mit vielen Textvarianten.
- Vereinsseite in den Vereinsfarben mit Wappen und Meistersternen (1/3/5/10/20 Titel), auch für andere sichtbar.
- Ewige Tabelle und Liste aller Meister; bei geteiltem Platz 1 gibt es zwei Meister.
- Nach einer Umbenennung bleibt die Geschichte beim Verein.
- Testläufe werden vor dem öffentlichen Start gelöscht.
- Kopfmenü immer sichtbar, Handyansicht und Infoseite mit Erklärung und Regeln.

Am 08.12.2026 bestätigt (Version 1.6):

- Spitzname freiwillig mit fester Artikelwahl, danach nur über den Administrator änderbar.
- Höchstens 2 Derbys je Verein in Rangfolge, eingestellt vom Administrator; für die Schlagzeile zählt die stärkere Sicht.
- Angst- und Lieblingsgegner aus den letzten 10 Duellen, mindestens 4, Grenzen 0,9 und 2,1 Punkte pro Spiel.
- Meldungen rot und fett, mit Laufzeit; Verschiebungen automatisch in die Zeitung (abwählbar), mit Grund.
- Meisterbericht beim Saisonende; geteilter Titel ausdrücklich als geteilter Titel.
- Teilnehmerzahl in der Meisterliste, mehr Vereinsfarbe, überarbeitete Infoseite.
- In Berichten: kranker Trainer statt Strafe, Interimstrainer bei der Automatik, keine Strafchancen.

Am 09.12.2026 bestätigt (Version 1.7):

- Auswertung täglich um 20:05 Uhr, Abgabeschluss 20:00 Uhr, beim Verschieben zählt nur der Tag, manuelle Auswertung bleibt.
- Anmeldephase ab Saisonende; neu gegründete Vereine automatisch angemeldet; KI-Verein entscheidet der Administrator jedes Mal selbst.
- Umfragen anonym, Stimme nicht änderbar, Einfach- oder Mehrfachauswahl.
- Doppelte Hin- und Rückrunde bis 8 Vereine mit 10 Chancen pro Gegner.
- KI-Verein darf Meister werden, Ablauf einmal pro Saison, sieht keine fremden Abgaben.

Am 09.12.2026 bestätigt (Version 1.8):

- Die ganze Saison ist im Voraus planbar, die Grenze von drei Wochen entfällt.
