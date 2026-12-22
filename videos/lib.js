
const W=1280,H=720,c=document.getElementById('c'),x=c.getContext('2d');
const C={rasen:'#1f5b3a',dk:'#15432a',kreide:'#f6f8f5',tinte:'#17221d',grau:'#5b6a62',linie:'#d2dcd5',gelb:'#f2c230',rot:'#b8322a',weiss:'#fff'};
const F=(w,s)=>`${w} ${s}px "Fira Sans"`;
const cl=(v,a=0,b=1)=>Math.max(a,Math.min(b,v));
const ease=t=>{t=cl(t);return t<.5?4*t*t*t:1-Math.pow(-2*t+2,3)/2};
const ap=(t,s,d=.5)=>ease((t-s)/d);           // 0→1 ab Sekunde s
const out=(t,dur)=>1-ap(t,dur-.45,.45);        // Ausblenden am Szenenende
function txt(s,X,Y,f,col,al='left',a=1){x.globalAlpha=a;x.font=f;x.fillStyle=col;x.textAlign=al;x.textBaseline='alphabetic';x.fillText(s,X,Y);x.globalAlpha=1}
function rr(X,Y,w,h,r,fill,stroke,a=1,lw=2){x.globalAlpha=a;x.beginPath();x.roundRect(X,Y,w,h,r);if(fill){x.fillStyle=fill;x.fill()}if(stroke){x.lineWidth=lw;x.strokeStyle=stroke;x.stroke()}x.globalAlpha=1}
function wrap(s,X,Y,maxW,lh,f,col,a=1){x.font=f;const w=s.split(' ');let l='',y=Y;for(const k of w){const t=l?l+' '+k:k;if(x.measureText(t).width>maxW&&l){txt(l,X,y,f,col,'left',a);l=k;y+=lh}else l=t}if(l)txt(l,X,y,f,col,'left',a);return y}
function kopf(titel,t,dur,nr){ // grüne Leiste + Szenentitel
  x.fillStyle=C.rasen;x.fillRect(0,0,W,64);
  txt('Chancenliga',48,42,F(700,26),C.weiss);txt(window.UNTER||'',210,42,F(400,22),'#cfe3d6');
  if(nr){const N=window.SCHRITTE||6;for(let i=1;i<=N;i++){rr(W-48-(N+1-i)*26,26,16,16,8,i<=nr?C.gelb:'rgba(255,255,255,.25)')}}
  const a=ap(t,.1,.5)*out(t,dur);
  txt(titel,96,150-12*(1-a),F(800,54),C.tinte,'left',a);
  x.globalAlpha=a;x.fillStyle=C.gelb;x.fillRect(96,166,90*a,6);x.globalAlpha=1;
}

// gemeinsame Bausteine
function pokalForm(cx,cy,a,s=1){x.globalAlpha=a;x.fillStyle=C.gelb;x.save();x.translate(cx,cy);x.scale(s,s);
  x.beginPath();x.moveTo(-70,-70);x.lineTo(70,-70);x.quadraticCurveTo(70,40,0,50);x.quadraticCurveTo(-70,40,-70,-70);x.fill();
  x.fillRect(-10,48,20,36);x.fillRect(-46,82,92,16);x.lineWidth=10;x.strokeStyle=C.gelb;
  x.beginPath();x.arc(-74,-30,28,Math.PI*.5,Math.PI*1.5);x.stroke();x.beginPath();x.arc(74,-30,28,-Math.PI*.5,Math.PI*.5);x.stroke();x.restore();x.globalAlpha=1}
function titelSzene(t,d,gross,klein,symbol){x.fillStyle=C.rasen;x.fillRect(0,0,W,H);const a=ap(t,.2,.7)*out(t,d);
  if(symbol)symbol(W/2,250-20*(1-a),a);
  txt(gross,W/2,430,F(800,84),C.weiss,'center',ap(t,.5,.6)*out(t,d));txt(klein,W/2,485,F(400,30),'#cfe3d6','center',ap(t,.9,.6)*out(t,d));}
function endSzene(t,d,gross,klein){x.fillStyle=C.rasen;x.fillRect(0,0,W,H);const a=ap(t,.2,.6)*out(t,d);
  txt(gross,W/2,330,F(800,58),C.weiss,'center',a);txt(klein,W/2,390,F(400,28),'#cfe3d6','center',ap(t,.7,.6)*out(t,d));
  x.globalAlpha=a;x.fillStyle=C.gelb;x.fillRect(W/2-45,420,90,6);x.globalAlpha=1;}
function chip(X,Y,r,fill,label,col,a,dy=0){x.globalAlpha=a;x.fillStyle=fill;x.beginPath();x.arc(X,Y-dy*(1-a),r,0,7);x.fill();x.globalAlpha=1;if(label)txt(label,X,Y-dy*(1-a)+r*.33,F(700,r*.9),col,'center',a)}
