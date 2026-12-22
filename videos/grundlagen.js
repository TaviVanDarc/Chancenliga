window.UNTER='So funktioniert das Spiel';window.SCHRITTE=6;
const SC=[];
SC.push({d:4.5,f(t,d){titelSzene(t,d,'Die Chancenliga','So funktioniert das Spiel',(cx,cy,a)=>{
  x.globalAlpha=a;x.strokeStyle=C.weiss;x.lineWidth=8;x.beginPath();x.arc(cx,cy-10,70,0,7);x.stroke();
  x.fillStyle=C.gelb;x.beginPath();x.arc(cx,cy-10,26,0,7);x.fill();x.globalAlpha=1;})}});
// Manager und Budget
SC.push({d:11,f(t,d){kopf('Du bist Manager',t,d,1);const o=out(t,d);
  wrap('Du führst einen Fußballverein. Zum Saisonstart bekommt jeder Verein ein Budget an Chancen: 5 pro Gegner.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  txt('Beispiel: 8 Vereine, Hin- und Rückrunde',96,322,F(600,22),C.tinte,'left',ap(t,1.4)*o);
  for(let i=0;i<35;i++){const a=ap(t,1.8+i*.05,.3)*o,X=120+(i%12)*52,Y=372+Math.floor(i/12)*52;chip(X,Y,20,C.rasen,'',C.weiss,a,10)}
  const a=ap(t,4,.6)*o;rr(780,360,400,120,12,C.weiss,C.linie,a);
  txt('7 Gegner × 5',808,404,F(500,26),C.grau,'left',a);txt('= 35 Chancen',808,452,F(800,38),C.rasen,'left',a);
  txt('für 14 Spiele. Die Chancen müssen die ganze Saison reichen.',96,560,F(700,24),C.tinte,'left',ap(t,5.4)*o);
  txt('Was weg ist, ist weg.',96,600,F(400,24),C.grau,'left',ap(t,6.2)*o);}});
// Tore = Chancen
SC.push({d:11,f(t,d){kopf('Chancen sind Tore',t,d,2);const o=out(t,d);
  wrap('Vor jedem Spiel entscheidest du, wie viele Chancen du einsetzt. Jede eingesetzte Chance ist ein Tor. Wer mehr setzt, gewinnt.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const a=ap(t,1.4)*o;rr(96,320,520,150,12,C.weiss,C.linie,a);
  txt('Fohlen',130,370,F(700,28),C.tinte,'left',a);txt('Geißböcke',130,430,F(700,28),C.tinte,'left',a);
  const h=Math.round(3*ap(t,2,1.1)),g=Math.round(1*ap(t,2,1.1));
  txt('setzt',350,370,F(400,22),C.grau,'left',a);txt('setzt',350,430,F(400,22),C.grau,'left',a);
  txt(String(h),430,372,F(800,34),C.rasen,'left',a);txt(String(g),430,432,F(800,34),C.rasen,'left',a);
  const r=ap(t,3.6,.5)*o;rr(660,320,240,150,12,C.rasen,null,r);txt('3:1',780,415,F(800,72),C.weiss,'center',r);
  const P=[['Sieg','3 Punkte'],['Unentschieden','1 Punkt'],['Niederlage','0 Punkte']];
  P.forEach(([l,p],i)=>{const b=ap(t,5+i*.4,.4)*o;rr(96+i*300,512,270,70,10,i?C.weiss:'#e3efe7',C.linie,b);txt(l,120+i*300,544,F(600,20),C.grau,'left',b);txt(p,120+i*300,570,F(800,24),C.tinte,'left',b)});
  txt('Deine Abgabe ist geheim, bis ausgewertet ist.',96,640,F(400,22),C.grau,'left',ap(t,6.6)*o);}});
// Taktik: verteilen
SC.push({d:11,f(t,d){kopf('Gut einteilen',t,d,3);const o=out(t,d);
  wrap('0 ist eine gültige Abgabe. Manchmal lohnt es sich, ein Spiel abzuschenken und dafür woanders hoch zu gewinnen.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const sp=[3,0,4,2,5,1,3],gg=[2,3,1,2,4,2,1];
  txt('Spiel',96,330,F(600,18),C.grau,'left',ap(t,1.2)*o);
  for(let i=0;i<7;i++){const a=ap(t,1.4+i*.35,.4)*o,X=200+i*130;txt(String(i+1),X+40,330,F(600,18),C.grau,'center',a);
    for(let k=0;k<sp[i];k++)chip(X+40,560-k*40,16,C.rasen,'',C.weiss,a,8);
    const r=sp[i]>gg[i]?'S':sp[i]==gg[i]?'U':'N';const b=ap(t,4.6+i*.15,.3)*o;
    rr(X+14,592,52,30,15,r=='S'?C.rasen:r=='U'?C.gelb:C.rot,null,b);txt(`${sp[i]}:${gg[i]}`,X+40,614,F(700,18),r=='U'?C.tinte:C.weiss,'center',b)}
  txt('Du kannst die ganze Saison im Voraus planen. Geplante Chancen sind reserviert.',96,672,F(400,20),C.grau,'left',ap(t,6.4)*o);}});
// Abgabe, Vergessen
SC.push({d:11,f(t,d){kopf('Abgabe bis 20 Uhr',t,d,4);const o=out(t,d);
  wrap('Trag deine Chancen bis 20:00 Uhr am Spieltag ein. Bis dahin kannst du sie beliebig oft ändern.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const steps=[['20:00','Abgabeschluss'],['20:05','Auswertung'],['danach','Zeitung mit Ergebnissen, Tabelle und Spielberichten']];
  steps.forEach(([z,l],i)=>{const a=ap(t,1.4+i*.7,.5)*o,Y=330+i*70;rr(96,Y,130,50,8,C.rasen,null,a);txt(z,161,Y+33,F(800,24),C.weiss,'center',a);txt(l,250,Y+33,F(500,24),C.tinte,'left',a)});
  const b=ap(t,4.4,.5)*o;rr(96,560,1088,100,12,'#fdecea',C.rot,b);
  txt('Vergessen?',124,600,F(800,26),C.rot,'left',b);
  txt('Dann erzielst du 0 Tore und verlierst zusätzlich 2 Chancen. Push-Nachrichten erinnern dich.',124,636,F(400,22),C.tinte,'left',b);}});
// Saison
SC.push({d:11,f(t,d){kopf('Tabelle und Saisonende',t,d,5);const o=out(t,d);
  wrap('Bei Punktgleichheit entscheidet zuerst die Tordifferenz. Nicht eingesetzte Chancen verfallen am Saisonende.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const T=[['1','Fohlen','31'],['2','Geißböcke','27'],['3','Adler','24'],['…','',''],['7','Wölfe','12'],['8','Störche','9']];
  T.forEach((r,i)=>{const a=ap(t,1.2+i*.12,.4)*o,Y=310+i*44;if(r[0]=='…'){txt('…',150,Y+28,F(700,22),C.grau,'left',a);return}
    rr(96,Y,460,38,6,i==0?'#e3efe7':i>=4?'#fdecea':C.weiss,C.linie,a);txt(r[0],116,Y+26,F(700,20),C.tinte,'left',a);txt(r[1],156,Y+26,F(500,20),C.tinte,'left',a);txt(r[2]+' Pkt.',536,Y+26,F(600,20),C.grau,'right',a)});
  const L=[['Platz 1 wird Meister',C.rasen,1.8],['Auf- und Abstieg nach Tabellenplatz, wo es mehrere Ligen gibt',C.tinte,2.6],['Je nach Saison: Zusatzchancen für die Besten zur nächsten Saison',C.tinte,3.4],['Meistersterne für Titel in der obersten Liga',C.tinte,4.2]];
  L.forEach(([l,col,st],i)=>{const a=ap(t,st,.5)*o;chip(620,334+i*64,8,C.gelb,'',C.tinte,a);wrap(l,644,342+i*64,540,28,F(i?400:800,i?22:26),col,a)});}});
// Mehr
SC.push({d:12,f(t,d){kopf('Mehr als nur Liga',t,d,6);const o=out(t,d);
  const K=[['Pokal','K.-o.-Turnier mit eigenem Budget und Elfmeterschießen.'],['Champions League','Die Besten aus allen Ligen und internationale Gäste.'],['Supercup','Meister gegen Pokalsieger zum Saisonstart, mit Taktik statt Chancen.']];
  K.forEach(([h,b],i)=>{const a=ap(t,.6+i*.6,.5)*o,X=96+i*370;rr(X,220-14*(1-a),340,190,14,C.weiss,C.linie,a);x.globalAlpha=a;x.fillStyle=C.gelb;x.fillRect(X+28,248-14*(1-a),50,6);x.globalAlpha=1;
    txt(h,X+28,296-14*(1-a),F(800,30),C.tinte,'left',a);wrap(b,X+28,336-14*(1-a),290,30,F(400,22),C.grau,a)});
  const b=ap(t,3.4,.5)*o;rr(96,450,1084,170,14,C.rasen,null,b);
  txt('Und drumherum',128,500,F(800,28),C.gelb,'left',b);
  wrap('Harry Hirsch vom Chancenliga-Kurier stellt dir vor und nach besonderen Spielen Fragen. Deine Antwort steht im Spielbericht. Dazu gibt es Zeitung, Chat und Vereinsseiten.',128,542,1020,32,F(400,23),C.weiss,b);}});
SC.push({d:5,f(t,d){endSzene(t,d,'Jetzt mitspielen','Registrieren auf chancenliga.de')}});
window.SCENES=SC.map(s=>s.d);
window.draw=(i,t)=>{x.clearRect(0,0,W,H);x.fillStyle=C.kreide;x.fillRect(0,0,W,H);SC[i].f(t,SC[i].d);return c.toDataURL('image/jpeg',.92)};
