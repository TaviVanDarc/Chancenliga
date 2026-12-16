-- Chancenliga 0.8.5: Gewichte der Berichte, Aufräumen abgelaufener Meldungen
create or replace function public._report_texts()
returns jsonb language sql immutable as $$ select $j$
{
 "neuer_fuehrer": {"w":100,
  "h":["{W} übernimmt die Tabellenspitze","{W} ist neuer Spitzenreiter","Machtwechsel: {W} jetzt ganz oben","{W} erobert Platz 1","Neue Nummer eins: {W}"],
  "b":["Mit dem {E} gegen {L} klettert {W} an die Spitze der Tabelle.","Das {E} gegen {L} reicht, um die Tabellenführung zu übernehmen.","Nach dem {E} gegen {L} {W:grüßt|grüßen} {Wn} von ganz oben.","{W} besiegt {L} mit {E} und übernimmt Platz 1."]},
 "fuehrer_patzt": {"w":95,
  "h":["Spitzenreiter {L} stolpert","Rückschlag für Tabellenführer {L}","{W} stürzt den Spitzenreiter","{L} strauchelt gegen {W}"],
  "b":["{W} gewinnt {E} und bringt den Tabellenführer {L} ins Wanken.","Der Spitzenreiter muss sich {W} mit {EL} geschlagen geben.","{L} kassiert gegen {W} ein {EL} und verliert an Boden."]},
 "erzrivale_sieg": {"w":93,
  "h":["Erzrivale bezwungen: {W} schlägt {L}","{W} gewinnt das große Derby","Derby-Triumph für {W}","{^Wn} {W:feiert|feiern} gegen den Erzrivalen"],
  "b":["Das Duell der Erzrivalen geht mit {E} an {W}.","{^Wn} {W:gewinnt|gewinnen} das Prestigeduell gegen {La} mit {E}.","Der Sieg gegen den ungeliebten Rivalen ist doppelt süß: {W} gewinnt {E} gegen {L}."]},
 "doppelt_verschlafen": {"w":52,
  "h":["Grippewelle: {H} und {A} ohne Trainer","Leere Trainerbänke bei {H} gegen {A}","Krankheitsfälle auf beiden Seiten"],
  "b":["Beide Trainer fallen krankheitsbedingt aus, eine Aufstellung gibt es nicht. {H} gegen {A} endet 0:0.","Weder bei {Hd} noch bei {Ad} steht ein Trainer an der Linie. Am Ende steht ein 0:0."]},
 "fluch_gebrochen": {"w":89,
  "h":["Fluch gebrochen: {W} schlägt {L}","{W} besiegt den Angstgegner","Endlich: {W} gewinnt gegen {L}"],
  "b":["Lange war {L} ein Angstgegner, jetzt gewinnt {W} mit {E}.","{^Wn} {W:hat|haben} den Fluch besiegt: {E} gegen {L}.","Gegen {La} lief zuletzt fast nichts zusammen. Diesmal gewinnt {W} mit {E}."]},
 "ueberraschung": {"w":88,
  "h":["Überraschung: {W} schlägt {L}","Außenseiter {W} trumpft gegen {L} auf","{W} ärgert den Favoriten {L}","Coup gegen {L}: {W} siegt {E}"],
  "b":["Damit hatte kaum jemand gerechnet: {W} gewinnt {E} gegen den Tabellenhöheren {L}.","Trotz schlechterer Tabellenposition setzt sich {W} mit {E} gegen {L} durch.","{W} beweist mit dem {E} gegen {L}, dass die Tabelle nicht alles sagt."]},
 "derby_sieg": {"w":86,
  "h":["Derbysieg für {W}","{W} gewinnt das Derby gegen {L}","Derby an {W}"],
  "b":["{W} entscheidet das Derby gegen {L} mit {E} für sich.","Im Derby {W:behält|behalten} {Wn} mit {E} die Oberhand."]},
 "schuetzenfest": {"w":97,
  "h":["Schützenfest: {W} überrollt {L}","{W} zerlegt {L} mit {E}","Torfestival für {W}","Debakel für {L}"],
  "b":["Mit {E} fegt {W} über {L} hinweg.","{L} hat beim {EL} gegen {W} nichts zu bestellen.","Ein Ergebnis zum Einrahmen: {W} gewinnt {E} gegen {L}."]},
 "verschlafen": {"w":58,
  "h":["Trainer krank: {M} ohne Aufstellung","Krankheitsfall bei {Md}","{M}: Trainer fällt aus","Trainer krank, Kabine leer bei {Md}"],
  "b":["Der Trainer {Mg} liegt krank im Bett, eine Aufstellung gibt es nicht. {H} gegen {A} endet {ER}.","Ohne Trainer keine Tore: {H} gegen {A} endet {ER}.","{^Mn} {M:muss|müssen} ohne Trainer antreten und {M:bleibt|bleiben} torlos. {H} gegen {A} endet {ER}."]},
 "interimstrainer": {"w":55,
  "h":["Interimstrainer übernimmt bei {Id}","Notlösung an der Seitenlinie bei {Id}","{^In} {I:spielt|spielen} mit Interimstrainer"],
  "b":["Weil der Cheftrainer fehlt, stellt bei {Id} der Interimstrainer auf. {H} gegen {A} endet {ER}.","Der Interimstrainer {Ig} schickt eine vorsichtige Mannschaft aufs Feld. {H} gegen {A} endet {ER}."]},
 "kantersieg": {"w":90,
  "h":["Kantersieg für {W}","{W} deklassiert {L}","Klare Sache: {W} schlägt {L} {E}","{^Wn} {W:lässt|lassen} {Ld} keine Chance"],
  "b":["{W} gewinnt deutlich mit {E} gegen {L}.","Gegen {W} kommt {L} mit {EL} unter die Räder.","Ein klares {E}: {W} dominiert {L}."]},
 "erzrivale_remis": {"w":73,
  "h":["Kein Sieger im großen Derby","Derby-Remis zwischen {H} und {A}","Erzrivalen trennen sich unentschieden"],
  "b":["Im Duell der Erzrivalen trennen sich {H} und {A} {ER}. Keiner hat die Oberhand.","Das große Derby endet {ER}. Beide Lager werden sich noch lange darüber streiten."]},
 "erster_sieg": {"w":72,
  "h":["Endlich: erster Saisonsieg für {W}","{^Wn} {W:feiert|feiern} den ersten Dreier","Der Bann ist gebrochen: {W} gewinnt"],
  "b":["Mit dem {E} gegen {L} holt {W} den ersten Sieg der Saison.","Lange musste {W} warten, jetzt klappt es: {E} gegen {L}.","Das {E} gegen {L} ist der erste Saisonsieg für {W}."]},
 "serie": {"w":70,
  "h":["{^Wn} {W:ist|sind} nicht zu stoppen","{S}. Sieg in Folge für {W}","{W} bleibt in der Spur","Siegesserie: {W} legt nach"],
  "b":["Das {E} gegen {L} ist bereits der {S}. Sieg in Serie.","{W} gewinnt {E} gegen {L} und baut die Serie auf {S} Siege aus.","Auch {L} kann {W} nicht bremsen: {E}, der {S}. Sieg nacheinander."]},
 "fuehrer_remis": {"w":68,
  "h":["Spitzenreiter {F} lässt Punkte liegen","Nur ein Remis für {F}","{G} trotzt dem Tabellenführer"],
  "b":["{H} und {A} trennen sich {ER}. Für den Tabellenführer ist das zu wenig.","{G} holt beim {ER} einen Punkt gegen den Spitzenreiter {F}."]},
 "spitzenspiel": {"w":65,
  "h":["{W} gewinnt das Spitzenspiel","Topspiel an {W}","{W} entscheidet das Gipfeltreffen"],
  "b":["Im Duell der Spitzenteams setzt sich {W} mit {E} gegen {L} durch.","Das Gipfeltreffen geht mit {E} an {W}."]},
 "derby_remis": {"w":62,
  "h":["Derby ohne Sieger","Punkteteilung im Derby","Remis im Derby zwischen {H} und {A}"],
  "b":["{H} und {A} trennen sich im Derby {ER}.","Im Derby gibt es keinen Sieger: {ER}."]},
 "torreiches_remis": {"w":60,
  "h":["Spektakel ohne Sieger","Wilde Partie zwischen {H} und {A}","Torreiches Remis bei {H} gegen {A}"],
  "b":["Viele Tore, kein Sieger: {H} und {A} trennen sich {ER}.","Am Ende steht ein spektakuläres {ER}. Jeder nimmt einen Punkt mit."]},
 "nullnummer": {"w":50,
  "h":["Nullnummer zwischen {H} und {A}","Torlos: {H} und {A} trennen sich 0:0","Kein Tor, ein Punkt für jeden"],
  "b":["Weder {H} noch {A} trifft. Am Ende steht ein 0:0.","{H} und {A} bleiben beide ohne Tor und teilen sich die Punkte."]},
 "knapper_auswaertssieg": {"w":47,
  "h":["{W} zittert sich in der Fremde zum Sieg","Knapper Auswärtssieg für {W}","Auswärts ganz knapp: {W} gewinnt bei {L}"],
  "b":["Mit {E} entführt {W} drei Punkte bei {Ld}.","Ein Tor Unterschied reicht {Wd} zum Auswärtssieg bei {Ld}."]},
 "auswaertssieg": {"w":45,
  "h":["Auswärtssieg für {W}","{W} entführt drei Punkte","{W} gewinnt bei {L}"],
  "b":["{W} gewinnt {E} bei {L} und nimmt die Punkte mit nach Hause.","Auswärts stark: {W} siegt {E} bei {L}."]},
 "knapp": {"w":42,
  "h":["Knapper Sieg für {W}","{^Wn} {W:zittert|zittern} sich zum Sieg","Hauchdünn: {W} schlägt {L}"],
  "b":["Ein Tor macht den Unterschied: {W} gewinnt {E} gegen {L}.","Mit {E} behält {W} gegen {L} knapp die Oberhand."]},
 "remis": {"w":40,
  "h":["Punkteteilung zwischen {H} und {A}","Remis zwischen {H} und {A}","{H} und {A} trennen sich unentschieden"],
  "b":["Das Spiel endet {ER}, beide Vereine holen einen Punkt.","Keiner kann sich durchsetzen: {ER}."]},
 "sieg": {"w":30,
  "h":["{W} schlägt {L}","Drei Punkte für {W}","{^Wn} {W:setzt|setzen} sich gegen {La} durch"],
  "b":["{W} gewinnt {E} gegen {L}.","Mit {E} gegen {L} sichert sich {W} drei Punkte."]}
}
$j$::jsonb $$;

-- Abgelaufene Meldungen werden bei der nächsten Auswertung nach ihrem Ablauf gelöscht.
-- "dauerhaft" wird nie automatisch gelöscht.
create or replace function public._cleanup_news(p_matchday uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.news n
   where (n.until_kind = 'auswertung' and coalesce((
            select d.id <> p_matchday from public.matchdays d
             where d.evaluated_at is not null and d.evaluated_at > n.created_at
             order by d.evaluated_at limit 1), false))
      or (n.until_kind = 'spieltag' and exists (
            select 1 from public.matchdays d
             where d.id <> p_matchday and d.season_id = n.until_season
               and d.number = n.until_number and d.evaluated_at is not null))
      or (n.until_kind = 'saisonende' and exists (
            select 1 from public.seasons s where s.id = n.until_season and s.status = 'beendet'));
end $$;
revoke all on function public._cleanup_news(uuid) from public, anon, authenticated;

create or replace function public._trg_reports()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform public._generate_reports(new.id);
  perform public._cleanup_news(new.id);
  return null;
end $$;
