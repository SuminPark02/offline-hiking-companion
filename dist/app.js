'use strict';
const $ = id => document.getElementById(id);
const scenes = {
 hike:{bpm:124,elevation:820,distance:'1.6',progress:34,icon:'↖',title:'Take the left trail',sub:'Toward Ganwolsan Summit · 80 m ahead',watch:'Keep left',watchSub:'Summit · 80 m ahead',state:'Hiking',description:'At an offline junction, follow the saved route toward Ganwolsan Summit.',note:'Stay focused on the trail',body:'Your position on the map. Your next turn just below it. The same guidance on your phone and wrist.',position:[330,445],color:'#2b8979'},
 rest:{bpm:158,elevation:845,distance:'1.2',progress:50,icon:'♡',title:'Time for a short break',sub:'Rest area · 80 m ahead',watch:'Take a break',watchSub:'Rest area · 80 m ahead',state:'Rest',description:'A simulated rise in heart rate brings a gentle break reminder into view.',note:'Listen to your body',body:'A sample elevated-heart-rate scenario shows how a rest reminder appears on both screens.',position:[300,350],color:'#b47c37'},
 off:{bpm:132,elevation:832,distance:'1.3',progress:46,icon:'↶',title:'You are off the trail',sub:'Follow the dotted line back to the junction',watch:'Check your route',watchSub:'Return to the junction',state:'Off route',description:'Spot the wrong turn and find your way back to the marked trail.',note:'Find your way back',body:'The red marker shows an illustrative off-route position. The dotted line leads back to the trail junction.',position:[520,370],color:'#cd5c45'},
 summit:{bpm:112,elevation:1069,distance:'0.0',progress:100,icon:'⚑',title:'You made it to the summit!',sub:'A great hike, at your own pace.',watch:'Summit reached',watchSub:'Your trail is complete',state:'Finished',description:'A summit arrival brings the journey to a close on both screens.',note:'Every step counts',body:'Your marker reaches the summit. Reset the demo to explore the trail again.',position:[540,140],color:'#2b8979'}
};
let mode='hike', timer=null;
const route=[[180,620],[215,582],[268,554],[297,510],[320,475],[330,445],[340,380],[306,342],[278,292],[309,258],[368,234],[425,203],[482,184],[520,165],[540,140]];
const branch=[[340,380],[400,321],[447,316],[485,340],[520,370],[570,397],[675,470]];
function path(ctx, points){ctx.beginPath();points.forEach((p,i)=>i?ctx.lineTo(...p):ctx.moveTo(...p));}
function smoothPath(c,points){c.beginPath();c.moveTo(...points[0]);for(let i=1;i<points.length-1;i++){const p=points[i],q=points[i+1];c.quadraticCurveTo(p[0],p[1],(p[0]+q[0])/2,(p[1]+q[1])/2);}c.lineTo(...points[points.length-1]);}
let terrainCache;
function terrain(){
 if(terrainCache)return terrainCache;
 const out=document.createElement('canvas');out.width=720;out.height=680;const c=out.getContext('2d');
 c.fillStyle='#e8ead7';c.fillRect(0,0,720,680);
 // Soft land cover and hillshade, with irregular contour rings.
 for(const [x,y,r] of [[75,155,330],[155,490,330],[490,525,300],[405,100,235]]){const g=c.createRadialGradient(x,y,5,x,y,r);g.addColorStop(0,'#9fbd8c80');g.addColorStop(1,'#bdd0a000');c.fillStyle=g;c.fillRect(0,0,720,680);}
 const shade=c.createLinearGradient(300,90,640,380);shade.addColorStop(0,'#fbfaf040');shade.addColorStop(.48,'#b6b09844');shade.addColorStop(.7,'#d4c9a749');shade.addColorStop(1,'#e8e7d200');c.fillStyle=shade;c.fillRect(0,0,720,680);
 function contour(cx,cy,r,elong,phase){c.beginPath();for(let i=0;i<=140;i++){const a=i/140*Math.PI*2,rr=r*(1+.065*Math.sin(3*a+phase)+.045*Math.cos(5*a-phase)+.022*Math.sin(9*a));const x=cx+Math.cos(a)*rr*elong,y=cy+Math.sin(a)*rr;if(i)c.lineTo(x,y);else c.moveTo(x,y);}c.closePath();}
 for(let k=0;k<24;k++){const r=32+k*22;contour(536,135,r,.88,k*.025);c.strokeStyle=k%4===0?'#98957599':'#a7a28558';c.lineWidth=k%4===0?1.6:.85;c.stroke();}
 for(let k=0;k<10;k++){contour(-95,550,90+k*24,1.1,1.8);c.strokeStyle=k%4===0?'#a5a08066':'#b3ad8d44';c.lineWidth=1;c.stroke();}
 // Creek and secondary hiking paths.
 smoothPath(c,[[45,0],[83,80],[72,145],[108,206],[91,262],[127,320],[143,394],[126,440],[160,503],[137,577],[153,680]]);c.strokeStyle='#f3f7e599';c.lineWidth=8;c.stroke();c.strokeStyle='#8eb5b5';c.lineWidth=3;c.stroke();
 for(let i=0;i<460;i++){const x=(i*127.31+42)%720,y=(i*233.17+15)%680;if(((x-535)/190)**2+((y-135)/180)**2<1)continue;c.fillStyle=i%2?'#63885722':'#72975e25';c.beginPath();c.arc(x,y,2.5+(i%4),0,Math.PI*2);c.fill();}
 c.font='italic 16px Georgia, serif';c.fillStyle='#6b866d';c.save();c.translate(90,340);c.rotate(-1.35);c.fillText('Seasonal stream',0,0);c.restore();
 c.fillStyle='#69765c';c.font='500 15px sans-serif';c.fillText('WOODLAND',410,545);c.font='12px sans-serif';c.fillStyle='#8d896f';c.fillText('600',582,296);c.fillText('800',597,199);c.fillText('400',583,420);
 terrainCache=out;return out;
}
function drawMap(canvas,current,compact=false){
 const c=canvas.getContext('2d'),w=canvas.width,h=canvas.height;c.clearRect(0,0,w,h);c.save();
 if(compact){const scale=w/490;c.scale(scale,scale);const origin=current===scenes.hike?[100,195]:current===scenes.rest?[70,170]:current===scenes.off?[210,180]:[230,30];c.translate(-origin[0],-origin[1]);}else c.scale(w/720,h/680);
 c.drawImage(terrain(),0,0);
 c.lineJoin='round';c.lineCap='round';
 smoothPath(c,branch);c.strokeStyle='#fffaf0';c.lineWidth=12;c.stroke();c.strokeStyle='#979b8e';c.lineWidth=6;c.stroke();
 smoothPath(c,route);c.strokeStyle='#fffdf3';c.lineWidth=13;c.stroke();c.strokeStyle='#3e7b61';c.lineWidth=7;c.stroke();
 // A clear Y-junction, with the summit route on the left.
 c.beginPath();c.arc(340,380,8,0,Math.PI*2);c.fillStyle='#fffdf4';c.fill();c.strokeStyle='#557757';c.lineWidth=2;c.stroke();
 function label(t,x,y,color='#4d644c',size=16){c.font=`600 ${size}px sans-serif`;const width=c.measureText(t).width;c.fillStyle='#f9fae9ed';c.beginPath();c.roundRect(x-5,y-size,width+10,size+8,4);c.fill();c.fillStyle=color;c.fillText(t,x,y);}
 c.textAlign='left';label('Summit ↖',184,345,'#2a624b',18);label('Valley Trail',439,302,'#74766a',17);
 // Bench icon and explicit rest-area label, just beside the selected route.
 c.fillStyle='#f8fbec';c.beginPath();c.arc(254,276,19,0,Math.PI*2);c.fill();c.strokeStyle='#628455';c.lineWidth=2;c.stroke();c.strokeStyle='#456e40';c.lineWidth=3;
 path(c,[[244,270],[264,270],[264,277],[244,277],[244,270]]);c.stroke();path(c,[[241,281],[267,281]]);c.stroke();path(c,[[245,281],[245,287]]);c.stroke();path(c,[[263,281],[263,287]]);c.stroke();
 label('Rest Area',168,248,'#43673d',17);
 c.fillStyle='#465346';c.fillRect(552,111,3,29);c.fillStyle='#ca7650';c.beginPath();c.moveTo(555,111);c.lineTo(578,111);c.lineTo(572,120);c.lineTo(555,120);c.fill();label('Ganwolsan',526,91,'#435540',16);label('Summit',570,147,'#435540',14);
 const [px,py]=current.position;if(current===scenes.off){smoothPath(c,[[px,py],[485,340],[447,316],[400,321],[340,380]]);c.setLineDash([6,7]);c.lineWidth=4;c.strokeStyle='#ce6248';c.stroke();c.setLineDash([]);}
 c.beginPath();c.arc(px,py,27,0,Math.PI*2);c.fillStyle=current.color+'25';c.fill();c.beginPath();c.arc(px,py,13,0,Math.PI*2);c.fillStyle=current.color;c.fill();c.strokeStyle='white';c.lineWidth=4;c.stroke();c.beginPath();c.moveTo(px,py-7);c.lineTo(px-5,py+5);c.lineTo(px,py+2);c.lineTo(px+5,py+5);c.closePath();c.fillStyle='white';c.fill();c.restore();
}
function setScene(next){mode=next;const s=scenes[mode];document.querySelector('.stage').dataset.mode=mode;
 const content={'phone-bpm':s.bpm,'watch-bpm':s.bpm,'direction':s.icon,'instruction':s.title,'subinstruction':s.sub,'watch-icon':s.icon,'watch-title':s.watch,'watch-sub':s.watchSub,'phone-elevation':s.elevation,'watch-elevation':s.elevation,'scenario-text':s.description,'note-number':String(Object.keys(scenes).indexOf(mode)+1).padStart(2,'0'),'note-title':s.note,'note-body':s.body};
 for(const [id,value] of Object.entries(content))$(id).textContent=value;
 $('distance').innerHTML=s.distance+' <em>km</em>';
 document.querySelectorAll('[data-mode]').forEach(b=>{if(b.tagName==='BUTTON'){const active=b.dataset.mode===mode;b.classList.toggle('selected',active);b.setAttribute('aria-pressed',active);}});
 drawMap($('map'),s);drawMap($('watch-map'),s,true);
}
function stop(){clearInterval(timer);timer=null;$('play').textContent='▶ Play demo';$('play').setAttribute('aria-pressed','false');}
document.querySelectorAll('button[data-mode]').forEach(b=>b.addEventListener('click',()=>{stop();setScene(b.dataset.mode);}));
$('play').addEventListener('click',()=>{if(timer){stop();return;}setScene('hike');$('play').textContent='Ⅱ Pause demo';$('play').setAttribute('aria-pressed','true');timer=setInterval(()=>{const keys=Object.keys(scenes),n=keys.indexOf(mode)+1;if(n>=keys.length){stop();return;}setScene(keys[n]);},3500);});
$('reset').addEventListener('click',()=>{stop();setScene('hike');});
// Standalone presentation artwork uses the same scene and maps as the live demo.
function presentation(){const s=scenes[mode],out=document.createElement('canvas');out.width=1600;out.height=1000;const c=out.getContext('2d');
 const rect=(x,y,w,h,r,color)=>{c.beginPath();c.roundRect(x,y,w,h,r);c.fillStyle=color;c.fill();};
 const text=(t,x,y,size,color='#20392e',weight=500)=>{c.fillStyle=color;c.font=`${weight} ${size}px Arial, sans-serif`;c.textAlign='left';c.fillText(t,x,y);};
 rect(0,0,1600,1000,0,'#f3f4ec');text('Offline Hiking Companion',85,95,29,'#20392e',800);text('ON-DEVICE AI · COURSE PROJECT',85,148,16,'#718264',600);text('Your trail.',85,247,55,'#20392e',800);text('Your pace.',85,320,55,'#20392e',800);text('Ganwolsan. Fully offline.',85,390,23);text('Saved map. Local guidance.',85,430,23);text('iPhone + Apple Watch',85,492,18,'#75846c');rect(85,517,210,32,8,'#dce9d4');text('OFFLINE · NO NETWORK',98,539,13,'#345a34',700);
 rect(80,570,415,145,16,'#e5ebdc');text(s.icon+'  '+s.watch,105,622,26,'#284d34',700);text(s.watchSub,105,665,17);text('Simulated heart rate  '+s.bpm+' bpm',105,696,15,'#76856e');
 rect(575,64,410,852,53,'#282e28');rect(584,73,392,834,46,'#fafbf6');rect(714,73,128,30,15,'#282e28');text('9:41',611,112,14);text('TRAIL',607,160,25,'#20392e',800);rect(825,132,127,32,7,'#dce9d4');text('OFFLINE',844,153,16,'#345a34',700);text('Ganwolsan Summit Trail',607,208,23,'#20392e',700);text('Map saved on device · No network',607,236,14,'#507147');c.drawImage($('map'),584,260,392,430);text('TRAIL ALERT',606,646,13,'#365936');rect(601,657,356,111,14,mode==='rest'?'#fae6cf':mode==='off'?'#f8dfd7':'#e6efdb');text(s.icon+' '+s.title,616,713,18,'#264f35',700);text(s.sub,616,746,12,'#68785e');text('HEART RATE',608,802,13,'#75866e');text(s.bpm+' bpm',608,838,23,'#264f35',700);text('ELEVATION',736,802,12,'#75866e');text(s.elevation+' m',736,838,23,'#264f35',700);text('REMAINING',864,802,12,'#75866e');text(s.distance+' km',864,838,23,'#264f35',700);text('● Simulated location & heart rate',608,880,12,'#819174');rect(718,891,120,5,3,'#30382d');
 text('Your trail, at a glance.',1084,170,27,'#20392e',700);text('One map. Shared guidance.',1084,210,18,'#7d8875');rect(1157,272,174,455,35,'#a8b59a');rect(1087,330,320,346,58,'#a2a99a');rect(1097,340,300,326,50,'#121d16');rect(1407,399,13,44,6,'#8c9685');text('OFFLINE',1125,375,15,'#c9dfa9',700);text('9:41',1330,375,15,'#bdcbb2');c.save();c.beginPath();c.roundRect(1115,391,264,176,13);c.clip();c.drawImage($('watch-map'),1115,391,264,176);c.restore();rect(1120,544,254,73,12,'#243b2c');text(s.icon+' '+s.watch,1124,574,20,'#deefc6',700);text(s.watchSub,1124,606,13,'#adbda2');text('♥ '+s.bpm+' BPM',1124,641,23,'#efa997',700);text('↟ '+s.elevation+' m',1275,641,19,'#c9dfa9',700);
 text('OFFLINE SCENARIO · '+String(Object.keys(scenes).indexOf(mode)+1).padStart(2,'0'),1085,803,15,'#718264');text('On-device AI · Offline scenario · UI prototype. Map and sensor values are illustrative.',85,925,17,'#75866e');text('Scripted UI prototype. No AI inference, device connection or medical assessment.',85,954,14,'#859179');return out;}
$('export').addEventListener('click',async()=>{await document.fonts.ready;const a=document.createElement('a');a.download='offline-hiking-companion-'+mode+'.png';a.href=presentation().toDataURL('image/png');a.click();});
setScene('hike');
