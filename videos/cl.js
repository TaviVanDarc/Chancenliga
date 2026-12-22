window.UNTER='Die Champions League';window.SCHRITTE=6;
const SC=[];
SC.push({d:4.5,f(t,d){titelSzene(t,d,'Die Champions League','Die Besten aus allen Ligen',(cx,cy,a)=>{
  for(let i=0;i<8;i++){const w=i*Math.PI/4;x.globalAlpha=a;x.fillStyle=C.gelb;x.beginPath();
    const X=cx+Math.cos(w)*70,Y=cy-10+Math.sin(w)*70;for(let k=0;k<5;k++){const v=-Math.PI/2+k*4*Math.PI/5;const r=16;k?x.lineTo(X+Math.cos(v)*r,Y+Math.sin(v)*r):x.moveTo(X+Math.cos(v)*r,Y+Math.sin(v)*r)}x.fill();x.globalAlpha=1}})}});
// Qualifikation
SC.push({d:12,f(t,d){kopf('Wer dabei ist',t,d,1);const o=out(t,d);
  wrap('8 Plätze. Aus jedem Ligasystem spielen Meister und Pokalsieger mit, ab 10 Vereinen in der obersten Liga auch der Vizemeister.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const T1=[['Fohlen','Meister'],['Adler','Pokalsieger'],['Inter K.I. Land','Gast'],['FC K.I. Lona','Gast']];
  const T2=[['Kollegen FC','Meister'],['Bürohelden','Pokalsieger'],['Real K.I. Drid','Gast'],['Paris Saint-K.I.','Gast']];
  [[T1,'Topf 1: Ligasystem 1',96],[T2,'Topf 2: Ligasystem 2',660]].forEach(([T,h,X],j)=>{txt(h,X,330,F(700,22),C.tinte,'left',ap(t,1.4+j*.4)*o);
    T.forEach(([n,q],i)=>{const a=ap(t,1.8+j*.4+i*.25+(q=='Gast'?1.4:0),.4)*o,Y=350+i*52;const gast=q=='Gast';
      rr(X,Y,500,42,8,gast?'#eef3f8':C.weiss,gast?'#b9c8d8':C.linie,a);txt(n,X+18,Y+28,F(600,21),C.tinte,'left',a);txt(q,X+482,Y+28,F(400,18),gast?'#4a6584':C.grau,'right',a)})});
  wrap('Freie Plätze füllen internationale KI-Vereine auf. Wer sich mit zwei Vereinen qualifiziert, wählt einen aus. Ohne Wahl spielt der höher platzierte.',96,604,1080,32,F(400,22),C.grau,ap(t,5.2)*o);}});
// Modus
SC.push({d:11,f(t,d){kopf('Hin- und Rückspiel',t,d,2);const o=out(t,d);
  wrap('Viertel- und Halbfinale mit Hin- und Rückspiel, das Finale ist ein einziges Spiel. Im Viertelfinale trifft Topf 1 auf Topf 2, danach wird frei gelost.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const st=[['Viertelfinale','2 Spiele',4],['Halbfinale','2 Spiele',2],['Finale','1 Spiel',1]];
  st.forEach(([n,s,k],j)=>{const X=96+j*360;txt(n,X,350,F(700,24),C.tinte,'left',ap(t,1.4+j*.8)*o);txt(s,X,378,F(400,20),C.grau,'left',ap(t,1.4+j*.8)*o);
    for(let i=0;i<k;i++){const a=ap(t,1.6+j*.8+i*.12,.4)*o,Y=400+i*(k==4?54:k==2?108:0)+(k==2?27:k==1?81:0);rr(X,Y,300,42,8,j==2?C.gelb:C.weiss,j==2?null:C.linie,a);txt(j==2?'Finale':'Paarung '+(i+1),X+18,Y+28,F(600,20),C.tinte,'left',a)}});
  txt('Das Finale steigt nach dem Pokalfinale, am Ende der Spielzeit.',96,660,F(400,22),C.grau,'left',ap(t,4.4)*o);}});
// Budget
SC.push({d:10,f(t,d){kopf('16 Chancen für alles',t,d,3);const o=out(t,d);
  wrap('Die Champions League hat ein eigenes Budget: 3 Chancen pro Spiel, plus 1. Bis zum Finale sind es höchstens 5 Spiele.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const lab=['VF Hin','VF Rück','HF Hin','HF Rück','Finale','plus 1'];
  for(let g=0;g<6;g++){const n=g<5?3:1;txt(lab[g],96+g*180,350,F(500,18),C.grau,'left',ap(t,1.4+g*.4)*o);
    for(let k=0;k<n;k++)chip(120+g*180+k*48,392,20,g<5?C.rasen:C.gelb,'1',g<5?C.weiss:C.tinte,ap(t,1.6+g*.4+k*.1,.35)*o,8)}
  const a=ap(t,4.4,.6)*o;rr(96,450,420,84,10,C.weiss,C.linie,a);txt('= 16 CL-Chancen',120,504,F(800,38),C.rasen,'left',a);
  const b=ap(t,5.4,.5)*o;rr(560,450,620,84,10,'#fdecea',C.rot,b);txt('Keine Bonus-Chancen.',588,484,F(800,24),C.rot,'left',b);txt('Wer gewinnt, bekommt nichts zurück.',588,516,F(400,22),C.tinte,'left',b);
  txt('Kostet keine Liga- oder Pokal-Chancen.',96,600,F(700,24),C.tinte,'left',ap(t,6.4)*o);}});
// Summe
SC.push({d:13,f(t,d){kopf('Die Summe zählt',t,d,4);const o=out(t,d);
  wrap('Die Tore aus Hin- und Rückspiel werden zusammengezählt. Auswärtstore zählen nicht doppelt.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const row=(Y,l,h,g,st)=>{const a=ap(t,st,.5)*o;rr(96,Y,640,52,8,C.weiss,C.linie,a);txt(l,118,Y+34,F(500,20),C.grau,'left',a);txt('Fohlen',300,Y+34,F(700,22),C.tinte,'left',a);txt(`${h}:${g}`,520,Y+35,F(800,26),C.rasen,'center',a);txt('Real K.I. Drid',580,Y+34,F(700,22),C.tinte,'left',a)};
  row(320,'Hinspiel',2,1,1.4);row(384,'Rückspiel',1,2,2.4);
  const s=ap(t,3.6,.5)*o;rr(96,452,640,58,8,C.tinte,null,s);txt('Gesamt',118,489,F(600,20),'#cfd8d2','left',s);txt('3:3',520,491,F(800,30),C.weiss,'center',s);
  const e=ap(t,5,.5)*o;rr(780,320,400,190,12,'#fff6d6',C.gelb,e);txt('Gleichstand?',806,360,F(800,26),C.tinte,'left',e);
  wrap('Elfmeterschießen, dann Schätzfrage, dann übrige CL-Chancen. Elfmeter und Schätzzahl gibst du im Rückspiel mit ab.',806,398,350,30,F(400,21),C.tinte,e);
  txt('Im Finale geht es nach einem Spiel genauso weiter.',96,580,F(400,22),C.grau,'left',ap(t,6.6)*o);}});
// Prämie, Vergessen
SC.push({d:11,f(t,d){kopf('Es lohnt sich',t,d,5);const o=out(t,d);
  const a=ap(t,.6,.5)*o;rr(96,220,520,220,14,C.rasen,null,a);pokalForm(196,330,a,.55);
  txt('Sieger',290,300,F(800,30),C.weiss,'left',a);txt('+3 Chancen',290,348,F(800,40),C.gelb,'left',a);txt('Finalist +1',290,396,F(600,24),'#cfe3d6','left',a);
  wrap('Die Bonus-Chancen gibt es für das Ligabudget der nächsten Saison. Internationale Gäste bekommen keine.',660,262,520,34,F(400,24),C.grau,ap(t,1.4)*o);
  const b=ap(t,3.4,.5)*o;rr(96,480,1084,120,12,'#fdecea',C.rot,b);txt('Vergessen?',124,522,F(800,26),C.rot,'left',b);
  wrap('Dann setzt du 0 Chancen, verschießt alle Elfmeter, dein Torwart hält keinen, und die Schätzfrage ist verloren.',124,558,1020,30,F(400,22),C.tinte,b);}});
// Gäste
SC.push({d:9,f(t,d){kopf('Die internationalen Gäste',t,d,6);const o=out(t,d);
  wrap('KI-Vereine aus dem internationalen Pool. Sie spielen nur in der Champions League und haben eine eigene Vereinsseite mit Form und Titeln.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const G=['Inter K.I. Land','FC K.I. Lona','Real K.I. Drid','Paris Saint-K.I.','Manchester K.I. Ty','Juventus K.I. Rin','Benfica K.I. Ssabon','Celtic K.I. Sgow','Arsenal K.I. Ndon'];
  G.forEach((n,i)=>{const a=ap(t,1.4+i*.15,.4)*o,X=96+(i%3)*362,Y=330+Math.floor(i/3)*70;rr(X,Y,340,52,8,'#eef3f8','#b9c8d8',a);txt(n,X+20,Y+34,F(600,22),C.tinte,'left',a)});}});
SC.push({d:5,f(t,d){endSzene(t,d,'Abgabe unter „Wettbewerbe“','Reiter Champions League. Viel Erfolg!')}});
window.SCENES=SC.map(s=>s.d);
window.draw=(i,t)=>{x.clearRect(0,0,W,H);x.fillStyle=C.kreide;x.fillRect(0,0,W,H);SC[i].f(t,SC[i].d);return c.toDataURL('image/jpeg',.92)};
