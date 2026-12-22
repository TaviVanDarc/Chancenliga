window.UNTER='Erste Schritte';window.NEED_READY=true;window.SCHRITTE=9;
const IMG={};const namen=['login','gruenden','verein','abgabe','zeitung','spieltage','pokal','chat','menue','mobil_verein'];
Promise.all(namen.map(n=>new Promise(r=>{const i=new Image();i.onload=r;i.src=window.BILD[n];IMG[n]=i}))).then(()=>{window.READY=true});
const SC=[];
const IX=56,IY=232,IS=0.66,IW=1200*IS,IH=675*IS;
function shot(name,steps,t,d,o){
  // Rahmen wie ein Browserfenster
  const a=ap(t,.3,.5)*o;rr(IX-6,IY-34,IW+12,IH+40,10,'#dfe6e1',null,a);
  for(let k=0;k<3;k++)chip(IX+12+k*18,IY-17,5,['#e06a5f','#e9b949','#6cbf6a'][k],'',C.weiss,a);
  x.globalAlpha=a;x.drawImage(IMG[name],IX,IY,IW,IH);x.globalAlpha=1;
  // aktuelle Markierung (weich zwischen den Schritten)
  let cur=null,prev=null,k0=-1;steps.forEach((s,k)=>{if(t>=s.at){prev=cur;cur=s;k0=k}});
  if(!cur)return;
  const m=ap(t,cur.at,.6);const bp=prev?prev.box:[0,0,1200,675];
  const b=cur.box.map((v,i)=>bp[i]+(v-bp[i])*m);
  const bx=IX+b[0]*IS-6,by=IY+b[1]*IS-6,bw=(b[2]-b[0])*IS+12,bh=(b[3]-b[1])*IS+12;
  const dim=(prev?1:m)*.5*o;
  x.save();x.beginPath();x.rect(IX,IY,IW,IH);x.roundRect(bx,by,bw,bh,8);x.fillStyle=`rgba(23,34,29,${dim})`;x.fill('evenodd');x.restore();
  rr(bx,by,bw,bh,8,null,C.gelb,o*(prev?1:m),4);
  // Text rechts
  let Y=236;steps.forEach((s,k)=>{if(t<s.at)return;const e=ap(t,s.at+.2,.5)*o*(k===k0?1:.45);
    const y2=wrap(s.text,912,Y+20,330,28,F(k===k0?600:400,21),C.tinte,e);rr(892,Y,4,y2-Y+8,2,k===k0?C.gelb:C.linie,null,e);Y=y2+34});
}
const S=(titel,name,steps,d,nr)=>SC.push({d,f(t,dd){kopf(titel,t,dd,nr);shot(name,steps,t,dd,out(t,dd))}});
SC.push({d:4.5,f(t,d){titelSzene(t,d,'Erste Schritte','So findest du dich auf der Seite zurecht',(cx,cy,a)=>{
  rr(cx-110,cy-80,220,150,12,null,C.weiss,a,6);rr(cx-110,cy-80,220,30,12,C.weiss,null,a);chip(cx,cy+18,22,C.gelb,'',C.tinte,a)})}});
S('Registrieren','login',[
  {at:1.0,box:[600,240,790,282],text:'Auf chancenliga.de oben „Registrieren“ wählen.'},
  {at:3.6,box:[400,300,790,460],text:'Name, E-Mail und Passwort eingeben. Danach die E-Mail über den Link bestätigen.'},
  {at:6.4,box:[405,505,600,540],text:'Passwort vergessen? Hier eine Anfrage an die Ligaleitung schicken.'}],10,1);
S('Dein Verein','gruenden',[
  {at:1.0,box:[116,90,690,370],text:'Entweder einen freien Verein übernehmen: mit Name, Farben und ganzer Geschichte.'},
  {at:4.4,box:[116,390,690,675],text:'Oder einen eigenen Verein gründen: Name, Kürzel, Farben und, wenn du magst, ein Logo.'},
  {at:7.6,box:[116,390,690,675],text:'Neue Vereine starten mit der nächsten Spielzeit in der untersten Liga.'}],11,2);
S('Mein Verein','verein',[
  {at:1.0,box:[116,76,1084,190],text:'Deine Zentrale: Vereinsbanner und Link zur öffentlichen Vereinsseite.'},
  {at:3.6,box:[116,204,1084,248],text:'Die Knopfleiste: Benachrichtigungen einschalten, Passwort ändern, Rückmeldung schicken, Logo hochladen.'},
  {at:7.0,box:[116,310,1084,604],text:'Harry Hirsch vom Kurier stellt dir Fragen. Antippen, Antwort wählen, fertig.'}],11,3);
S('Chancen eintragen','abgabe',[
  {at:1.0,box:[116,28,1084,224],text:'Dein Budget: wie viele Chancen frei sind und wie viele Spiele noch kommen.'},
  {at:4.2,box:[810,300,1084,364],text:'Bei jedem Spiel die Zahl eintragen und „Speichern“. Bis 20 Uhr am Spieltag änderbar.'},
  {at:7.6,box:[116,300,1084,670],text:'Du kannst auch mehrere Spiele im Voraus planen.'}],11,4);
S('Die Zeitung','zeitung',[
  {at:1.0,box:[116,248,760,450],text:'Nach jeder Auswertung erscheint der Chancenliga-Kurier mit Spielberichten.'},
  {at:4.2,box:[780,258,1090,668],text:'Daneben Ergebnisse, Tabelle und der nächste Abgabeschluss.'},
  {at:6.8,box:[116,450,760,670],text:'Unter jedem Artikel kannst du kommentieren.'}],10,5);
S('Spieltage','spieltage',[
  {at:1.0,box:[110,120,330,152],text:'Hier siehst du alle Spiele der Saison.'},
  {at:3.6,box:[116,170,1084,420],text:'Grüner Punkt: hat abgegeben. Roter Punkt: noch offen. Die Zahl selbst bleibt geheim.'}],8,6);
S('Wettbewerbe','pokal',[
  {at:1.0,box:[116,122,496,162],text:'Pokal, Champions League und Supercup liegen unter „Wettbewerbe“.'},
  {at:4.0,box:[116,372,560,452],text:'Jeder Wettbewerb hat seine eigene Abgabe, mit eigenem Budget.'},
  {at:7.0,box:[116,462,1084,652],text:'Für den Fall eines Gleichstands legst du Elfmeter und Schätzzahl gleich mit fest.'}],11,7);
S('Chat','chat',[
  {at:1.0,box:[116,212,1084,362],text:'Im Chat schreibst du mit allen. In mehreren Ligen gibt es zusätzlich einen Liga-Chat.'},
  {at:4.2,box:[116,372,1084,442],text:'Ein roter Punkt am Reiter zeigt neue Nachrichten. Nachrichten verschwinden nach 30 Tagen.'}],8.5,8);
// Handy
SC.push({d:9,f(t,d){kopf('Auf dem Handy',t,d,9);const o=out(t,d);
  const ph=(X,img,st,h)=>{const a=ap(t,st,.5)*o,w=230,hh=w*h;rr(X-10,206-10,w+20,hh+20,26,C.tinte,null,a);x.save();x.beginPath();x.roundRect(X,206,w,hh,16);x.clip();x.globalAlpha=a;x.drawImage(img,0,0,780,780*h,X,206,w,hh);x.restore();x.globalAlpha=1};
  ph(96,IMG.menue,.6,1.9);ph(380,IMG.mobil_verein,1.4,1.9);
  wrap('Die Seite funktioniert auch auf dem Handy. Das Menü öffnest du oben links.',700,280,500,36,F(400,26),C.grau,ap(t,2.2)*o);
  wrap('Tipp: Im Browser „Zum Startbildschirm hinzufügen“, dann startet die Chancenliga wie eine App, mit Push-Nachrichten.',700,420,500,36,F(600,26),C.tinte,ap(t,3.8)*o);}});
SC.push({d:5,f(t,d){endSzene(t,d,'Viel Spaß in der Chancenliga!','Alle Regeln stehen jederzeit unter „Info“.')}});
window.SCENES=SC.map(s=>s.d);
window.draw=(i,t)=>{x.clearRect(0,0,W,H);x.fillStyle=C.kreide;x.fillRect(0,0,W,H);SC[i].f(t,SC[i].d);return c.toDataURL('image/jpeg',.92)};
