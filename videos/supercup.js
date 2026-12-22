window.UNTER='Der Supercup';window.SCHRITTE=6;
const SC=[];
const AN={F:'Flügel',M:'Mitte',L:'Langer Ball'},AB={D:'Manndeckung',R:'Abwehrriegel',A:'Abseitsfalle'};
const STOP={D:'FM',R:'ML',A:'LF'};
SC.push({d:4.5,f(t,d){titelSzene(t,d,'Der Supercup','Meister gegen Pokalsieger',(cx,cy,a)=>pokalForm(cx,cy,a))}});
// Wer spielt
SC.push({d:10,f(t,d){kopf('Wer spielt',t,d,1);const o=out(t,d);
  wrap('Zum Saisonstart trifft in jedem Ligasystem der Meister auf den Pokalsieger der Vorsaison. Ein einziges Spiel.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const a=ap(t,1.4,.5)*o;rr(96,330,440,110,14,C.weiss,C.linie,a);txt('Meister',124,372,F(500,20),C.grau,'left',a);txt('Fohlen',124,416,F(800,34),C.tinte,'left',a);
  txt('gegen',640,398,F(700,26),C.grau,'center',ap(t,2,.4)*o);
  const b=ap(t,2.4,.5)*o;rr(744,330,440,110,14,C.weiss,C.linie,b);txt('Pokalsieger',772,372,F(500,20),C.grau,'left',b);txt('Adler',772,416,F(800,34),C.tinte,'left',b);
  wrap('Ist der Meister auch Pokalsieger, spielt der Pokalfinalist. Gab es keinen Pokal, spielt der Vizemeister. Zu gewinnen gibt es den Titel.',96,510,1080,34,F(400,24),C.grau,ap(t,3.8)*o);}});
// Taktik statt Chancen
SC.push({d:12,f(t,d){kopf('Taktik statt Chancen',t,d,2);const o=out(t,d);
  wrap('Im Supercup setzt du keine Chancen. Du stellst 7 Angriffe und 7 Abwehraktionen auf.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  txt('Angriffe',96,322,F(700,24),C.tinte,'left',ap(t,1.2)*o);txt('Abwehr',660,322,F(700,24),C.tinte,'left',ap(t,1.2)*o);
  Object.entries(AN).forEach(([k,l],i)=>{const a=ap(t,1.6+i*.3,.4)*o,Y=344+i*62;rr(96,Y,480,50,8,C.weiss,C.linie,a);chip(126,Y+25,16,C.rasen,k,C.weiss,a);txt(l,156,Y+33,F(600,22),C.tinte,'left',a)});
  Object.entries(AB).forEach(([k,l],i)=>{const a=ap(t,2.8+i*.3,.4)*o,Y=344+i*62;rr(660,Y,480,50,8,C.weiss,C.linie,a);chip(690,Y+25,16,C.tinte,k,C.weiss,a);txt(l,720,Y+33,F(600,22),C.tinte,'left',a)});
  txt('Dein 1. Angriff trifft auf die 1. Abwehraktion des Gegners, der 2. auf die 2. und so weiter.',96,560,F(600,22),C.tinte,'left',ap(t,4.6)*o);}});
// Wer stoppt was
SC.push({d:12,f(t,d){kopf('Wer stoppt was',t,d,3);const o=out(t,d);
  wrap('Jede Abwehr stoppt zwei Angriffsarten. Gegen die dritte kommt der Angriff durch, und das ist ein Tor.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const a0=ap(t,1.2)*o;Object.entries(AN).forEach(([k,l],j)=>txt(l,560+j*210,334,F(700,20),C.tinte,'center',a0));
  Object.entries(AB).forEach(([d,l],i)=>{const a=ap(t,1.6+i*.6,.4)*o,Y=354+i*70;rr(96,Y,1084,58,8,C.weiss,C.linie,a);txt(l,124,Y+37,F(700,22),C.tinte,'left',a);
    Object.keys(AN).forEach((k,j)=>{const st=STOP[d].includes(k),b=ap(t,2+i*.6+j*.1,.3)*o;rr(560+j*210-70,Y+12,140,34,17,st?C.rot:C.rasen,null,b);txt(st?'gestoppt':'Tor',560+j*210,Y+35,F(700,18),C.weiss,'center',b)})});
  txt('Es geht also darum, den Gegner zu durchschauen.',96,600,F(600,24),C.tinte,'left',ap(t,4.6)*o);}});
// Duell
SC.push({d:15,f(t,d){kopf('Das Duell',t,d,4);const o=out(t,d);
  const A1='FMLFMLF',D2='RRDAARD',A2='MLLFMFL',D1='AADDRAR';
  txt('Fohlen greifen an',96,228,F(700,22),C.tinte,'left',ap(t,.4)*o);txt('Adler greifen an',660,228,F(700,22),C.tinte,'left',ap(t,.4)*o);
  let ga=0,gb=0;
  for(let i=0;i<7;i++){const st=1+i*1.3,a=ap(t,st,.4)*o,Y=246+i*50;
    [[96,A1[i],D2[i]],[660,A2[i],D1[i]]].forEach(([X,at,df],j)=>{const tor=!STOP[df].includes(at);if(t>st+.6){j?gb+=tor:ga+=tor}
      rr(X,Y,520,40,6,C.weiss,C.linie,a);txt(`${i+1}. ${AN[at]}`,X+14,Y+27,F(600,19),C.tinte,'left',a);txt(`gegen ${AB[df]}`,X+190,Y+27,F(400,19),C.grau,'left',a);
      const q=ap(t,st+.6,.3)*o;rr(X+418,Y+6,90,28,14,tor?C.rasen:C.rot,null,q);txt(tor?'Tor':'gestoppt',X+463,Y+26,F(700,16),C.weiss,'center',q)})}
  const e=ap(t,10.4,.5)*o;rr(96,612,1084,60,10,C.tinte,null,e);txt(`Fohlen ${ga}:${gb} Adler`,124,651,F(800,28),C.weiss,'left',e);txt(ga>gb?'Die Fohlen holen den Supercup.':'',560,650,F(400,22),'#cfd8d2','left',e);}});
// Joker
SC.push({d:10,f(t,d){kopf('Der Elfmeter-Joker',t,d,5);const o=out(t,d);
  wrap('Freiwillig: Du gibst 1 Chance aus deinem Liga-Budget ab und bekommst dafür ein sicheres Tor als 8. Angriff.',96,232,1080,38,F(400,28),C.grau,ap(t,.5)*o);
  const a=ap(t,1.6,.5)*o;rr(96,330,400,110,14,C.weiss,C.linie,a);txt('Liga-Budget',124,372,F(500,20),C.grau,'left',a);txt('− 1 Chance',124,418,F(800,34),C.rot,'left',a);
  txt('→',560,398,F(800,40),C.grau,'center',ap(t,2.4,.4)*o);
  const b=ap(t,2.8,.5)*o;rr(624,330,400,110,14,'#fff6d6',C.gelb,b);txt('8. Angriff',652,372,F(500,20),C.grau,'left',b);txt('+ 1 Tor sicher',652,418,F(800,34),C.rasen,'left',b);
  txt('Den Joker gibt es nur, wenn du in der Liga noch eine freie Chance hast.',96,520,F(400,24),C.grau,'left',ap(t,4)*o);}});
// Gleichstand
SC.push({d:11,f(t,d){kopf('Gleichstand oder vergessen',t,d,6);const o=out(t,d);
  const card=(X,st,titel,body,col)=>{const a=ap(t,st,.5)*o;rr(X,220-16*(1-a),520,280,14,C.weiss,col||C.linie,a);txt(titel,X+32,284-16*(1-a),F(800,30),C.tinte,'left',a);wrap(body,X+32,330-16*(1-a),456,34,F(400,24),C.grau,a)};
  card(96,.6,'Gleichstand','Elfmeterschießen wie im Pokal, dann die Schätzfrage. Danach zählen Abgabezeit, Aktivität und zuletzt das Los. Elfmeter und Schätzzahl legst du mit der Aufstellung fest.');
  card(664,2.2,'Vergessen','Hat nur einer seine Aufstellung abgegeben, gewinnt er 2:0.',C.rot);}});
SC.push({d:5,f(t,d){endSzene(t,d,'Aufstellung unter „Wettbewerbe“','Reiter Supercup. Viel Glück!')}});
window.SCENES=SC.map(s=>s.d);
window.draw=(i,t)=>{x.clearRect(0,0,W,H);x.fillStyle=C.kreide;x.fillRect(0,0,W,H);SC[i].f(t,SC[i].d);return c.toDataURL('image/jpeg',.92)};
