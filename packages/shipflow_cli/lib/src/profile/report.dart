import 'dart:convert';

/// Self-contained HTML report; works offline and as a CI artifact.
String reportHtml(Map<String, dynamic> profile) => _template.replaceFirst(
  '__DATA__',
  // Names come from the app, so keep them from closing the script element.
  jsonEncode(profile).replaceAll('<', r'\u003c'),
);

const _template = r'''
<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>ShipFlow profile</title>
<style>
:root{color-scheme:light;--page:#f9f9f9;--surface:#fff;--ink:#191919;--muted:#666;--grid:#e7e7e7;--axis:#c2c2c2;
--s1:#257de0;--s2:#f47230;--s3:#00b894;--s4:#f2a600;--s5:#ee7fac;--s6:#008a17;--other:#dcdcdc;--high:#dc3c3d;--medium:#fbb315;--low:#c2c2c2}
@media(prefers-color-scheme:dark){:root{color-scheme:dark;--page:#0b0b0b;--surface:#191919;--ink:#efefef;--muted:#9c9c9c;--grid:#303030;--axis:#474747;
--s1:#338ced;--s2:#e76624;--s3:#00a888;--s4:#d28e05;--s5:#e24d8b;--s6:#0aac23;--other:#383838;--low:#666}}
*{box-sizing:border-box}
body{margin:0;background:var(--page);color:var(--ink);font:14px/1.5 system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:1120px;margin:auto;padding:32px 20px 80px}
h1{font-size:24px;margin:0}h2{font-size:18px;margin:40px 0 12px}h3{font-size:14px;margin:0 0 2px}
p{margin:0}.muted{color:var(--muted)}
.card{background:var(--surface);border:1px solid var(--grid);border-radius:8px;padding:16px;margin-bottom:12px}
.finding{display:grid;grid-template-columns:76px 1fr;gap:12px;padding:12px 0;border-top:1px solid var(--grid)}
.finding:first-child{border:0;padding-top:0}.finding:last-child{padding-bottom:0}
.sev::before{content:"";display:inline-block;width:10px;height:10px;border-radius:50%;margin-right:6px;background:var(--c)}
.tabs{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px}
button{font:inherit;color:inherit;background:var(--surface);border:1px solid var(--axis);border-radius:6px;padding:5px 12px;cursor:pointer}
button[aria-pressed=true]{background:var(--ink);color:var(--surface);border-color:var(--ink)}
:focus-visible{outline:2px solid var(--s1);outline-offset:2px}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(150px,1fr));gap:12px;margin-bottom:12px}
.tiles .card{margin:0}.tiles b{display:block;font-size:24px;font-weight:600}
.scroll{overflow:auto}table{border-collapse:collapse;width:100%}
th{font-weight:500;color:var(--muted);text-align:left}th,td{padding:5px 12px 5px 0;border-bottom:1px solid var(--grid);vertical-align:top}
td.n,th.n{text-align:right;font-variant-numeric:tabular-nums;white-space:nowrap}
td.name{overflow-wrap:anywhere}.mine::after{content:"yours";font-size:11px;border:1px solid var(--axis);border-radius:4px;padding:0 4px;margin-left:6px;color:var(--muted)}
.legend{display:flex;flex-wrap:wrap;gap:4px 16px;margin:8px 0;color:var(--muted)}
.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:6px}
#flame{position:relative;overflow:auto;max-height:460px}
.f{position:absolute;height:19px;border:0;border-radius:2px;padding:0 5px;font-size:11px;line-height:19px;text-align:left;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;background:var(--other);color:var(--ink)}
.f.a{background:var(--s1);color:#fff}
.bar{display:flex;gap:2px;height:28px}.bar div{border-radius:4px;min-width:2px}
#tip{position:fixed;pointer-events:none;background:var(--ink);color:var(--surface);padding:6px 9px;border-radius:6px;font-size:12px;max-width:420px;white-space:pre-line;overflow-wrap:anywhere;display:none;z-index:9}
summary{cursor:pointer;color:var(--muted);margin-top:8px}
.head{display:flex;justify-content:space-between;align-items:start;gap:12px;flex-wrap:wrap;margin-bottom:10px}
</style>
<main>
<h1>ShipFlow profile</h1><p class="muted" id="meta"></p>
<div id="lowend"></div>
<h2>What to fix</h2><div class="card" id="findings"></div>
<h2>Screens</h2><div class="tabs" id="tabs"></div><div id="screen"></div>
<h2>Memory</h2><div id="memory"></div>
<h2>App size</h2><div class="card" id="size"></div>
<h2>Network</h2><div class="card" id="network"></div>
</main><div id="tip"></div>
<script type="application/json" id="data">__DATA__</script>
<script>
const D=JSON.parse(document.getElementById('data').textContent),$=id=>document.getElementById(id);
const esc=s=>String(s??'').replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const ms=v=>(v<100?v.toFixed(1):Math.round(v).toLocaleString('en'))+' ms';
const size=b=>b>=1048576?(b/1048576).toFixed(1)+' MB':b>=1024?Math.round(b/1024)+' KB':b+' B';
const pct=(a,p)=>{if(!a.length)return 0;const s=[...a].sort((x,y)=>x-y);return s[Math.min(s.length-1,Math.floor(p*s.length))]};
const tile=(l,v,n='')=>`<div class="card"><span class="muted">${l}</span><b>${v}</b><span class="muted">${n}</span></div>`;
const table=(heads,rows,none)=>rows.length?`<div class="scroll"><table><tr>${heads.map((h,i)=>`<th class="${i?'n':''}">${h}</th>`).join('')}</tr>${rows.map(r=>`<tr>${r.map((c,i)=>i?`<td class="n">${c}</td>`:c).join('')}</tr>`).join('')}</table></div>`:`<p class="muted">${none}</p>`;
const name=(n,mine,sub)=>`<td class="name"><span class="${mine?'mine':''}">${esc(n)}</span>${sub?`<br><span class="muted">${esc(sub)}</span>`:''}</td>`;

$('meta').textContent=`${D.device} · ${D.frameBudgetMs.toFixed(1)} ms frame budget`+(!D.hasRealTimings?' · simulator: only debug builds run here, so times are left out':D.isEmulator?' · emulator: compare runs with each other, and check raster times on a real device':'');
$('findings').innerHTML=D.findings.map(f=>`<div class="finding"><span class="sev" style="--c:var(--${f.severity})">${f.severity}</span><div><h3>${esc(f.title)}</h3><p>${esc(f.evidence)}</p>${f.source?`<p><code>${esc(f.source.file)}:${f.source.line}</code> <code>${esc(f.source.code)}</code></p>`:''}<p class="muted">${esc(f.advice)}</p></div></div>`).join('')||'<p>Nothing stood out.</p>';

if(D.lowEnd)$('lowend').innerHTML=`<h2>On a phone ${D.lowEnd.slowdown}× slower</h2><div class="card"><p class="muted">An estimate from this run. A real phone also has less memory and slower storage.</p>${table(['Screen','Late frames now','Late then','Hitches now','Hitches then'],D.lowEnd.screens.map(s=>[name(s.name,0,s.slowest&&`slowest: ${s.slowest}, ${ms(s.slowestMs)} per visit`),`${s.lateNow} of ${s.frames}`,s.lateThen,s.hitchNow.toFixed(1)+' ms/s',s.hitchThen.toFixed(1)+' ms/s']),'No frames were drawn.')}</div>`;

const tip=$('tip');
document.addEventListener('pointermove',e=>{const t=e.target.closest?.('[data-tip]');tip.style.display=t?'block':'none';if(!t)return;tip.textContent=t.dataset.tip;
tip.style.left=Math.max(8,Math.min(e.clientX+12,innerWidth-tip.offsetWidth-8))+'px';tip.style.top=(e.clientY+16+tip.offsetHeight>innerHeight?e.clientY-tip.offsetHeight-10:e.clientY+16)+'px'});

// Drops functions that are not yours, handing their time to the nearest caller of yours.
function onlyMine(node){const out={n:node.n,v:node.v,a:node.a,c:[]};
const visit=n=>{for(const c of n.c){if(c.a){const m=onlyMine(c),same=out.c.find(o=>o.n===m.n);same?merge(same,m):out.c.push(m)}else visit(c)}};visit(node);return out}
function merge(a,b){a.v+=b.v;for(const c of b.c){const s=a.c.find(o=>o.n===c.n);s?merge(s,c):a.c.push(c)}}

let mine=true;
function flame(root){const box=$('flame');let depth=0;const parts=[];
(function lay(n,x,w,d){depth=Math.max(depth,d);if(w<.0015)return;
parts.push([n,x,w,d]);let at=x;for(const c of [...n.c].sort((a,b)=>b.v-a.v)){const cw=n.v?c.v/n.v*w:0;lay(c,at,cw,d+1);at+=cw}})(root,0,1,0);
box.innerHTML=`<div style="height:${(depth+1)*21}px"></div>`;
for(const [n,x,w,d] of parts){const b=document.createElement('button');b.className='f'+(n.a?' a':'');b.style.cssText=`left:${x*100}%;width:calc(${w*100}% - 1px);top:${d*21}px`;
if(w>.03)b.textContent=n.n;b.dataset.tip=`${n.n}\n${ms(n.v)}`;b.setAttribute('aria-label',b.dataset.tip);b.onclick=()=>flame(n);box.append(b)}}

function frames(s){const W=1040,H=170,L=44,B=22,T=16,fs=s.frames,most=Math.max(D.frameBudgetMs*1.5,...fs.map(f=>f.build+f.raster));
const pow=10**Math.floor(Math.log10(most/3)),step=[1,2,5,10].map(m=>m*pow).find(v=>v*4>=most),top=step*4,y=v=>T+(H-T-B)*(1-v/top),slot=(W-L)/fs.length,w=Math.max(1,Math.min(24,slot-2));
let g='';for(let i=0;i<=4;i++)g+=`<line x1="${L}" x2="${W}" y1="${y(step*i)}" y2="${y(step*i)}" stroke="var(--${i?'grid':'axis'})"/><text x="${L-6}" y="${y(step*i)+4}" text-anchor="end">${+(step*i).toFixed(2)}</text>`;
fs.forEach((f,i)=>{const x=L+slot*i+(slot-w)/2,a=y(f.build),b=y(f.build+f.raster);
g+=`<g data-tip="Frame ${i+1}\nBuild ${ms(f.build)}\nRaster ${ms(f.raster)}"><rect x="${L+slot*i}" y="${T}" width="${slot}" height="${H-T-B}" fill="transparent"/><rect x="${x}" y="${a}" width="${w}" height="${y(0)-a}" fill="var(--s1)"/><rect x="${x}" y="${b}" width="${w}" height="${Math.max(0,a-b-2)}" fill="var(--s2)"/></g>`});
const by=y(D.frameBudgetMs);g+=`<line x1="${L}" x2="${W}" y1="${by}" y2="${by}" stroke="var(--muted)" stroke-width="1.5" stroke-dasharray="6 4" pointer-events="none"/>`;
return `<svg viewBox="0 0 ${W} ${H}" width="100%" role="img" aria-label="Build and raster time of each frame" style="font-size:11px" fill="var(--muted)">${g}<text x="${L}" y="${H-5}">${fs.length} frames in order, milliseconds</text></svg>`}

function show(i){const s=D.screens[i];[...$('tabs').children].forEach((b,j)=>b.setAttribute('aria-pressed',i===j));
const over=s.frames.filter(f=>(D.isEmulator?f.build:Math.max(f.build,f.raster))>D.frameBudgetMs).length;
$('screen').innerHTML=`<div class="tiles">${D.hasRealTimings&&s.firstFrameMs!=null?tile('Time to first frame',ms(s.firstFrameMs)):''}${D.hasRealTimings?tile('CPU time',ms(s.cpu.totalMs),'per visit'):''}${D.hasRealTimings&&s.frames.length?tile('Frames over budget',Math.round(over/s.frames.length*100)+'%',`${over} of ${s.frames.length}`)+tile('Slowest 10% of builds',ms(pct(s.frames.map(f=>f.build),.9)),'or more')+tile('Hitches',s.hitch.toFixed(1)+' ms/s',s.hitch<5?'good, below 5':s.hitch<10?'noticeable, 5 to 10':'poor, above 10')+tile('Garbage collection',ms(s.gcMs)):''}</div>
${D.hasRealTimings&&s.name==='startup'&&D.startup.length?`<div class="card"><h3>Where the start goes</h3>${table(['Phase','Time','Share'],D.startup.map(p=>[name(p.name,p.name==='Your main()'),ms(p.ms),Math.round(p.ms/D.startup.reduce((a,b)=>a+b.ms,0)*100)+'%']),'')}</div>`:''}
${D.hasRealTimings&&s.frames.length?`<div class="card"><h3>Frames</h3><div class="legend"><span><i style="background:var(--s1)"></i>Build and layout</span><span><i style="background:var(--s2)"></i>Raster</span><span><i style="height:0;width:18px;border-top:2px dashed var(--muted);border-radius:0;vertical-align:4px"></i>Budget for each of the two, ${D.frameBudgetMs.toFixed(1)} ms</span></div>${frames(s)}${table(['Thread','Median','90%','99%','Worst'],[['Build and layout','build'],['Raster','raster']].map(([n,k])=>[`<td>${n}</td>`,...[.5,.9,.99,1].map(p=>ms(pct(s.frames.map(f=>f[k]),p)))]),'')}<details><summary>Every frame</summary>${table(['Frame','Build','Raster'],s.frames.map((f,i)=>[`<td>${i+1}</td>`,ms(f.build),ms(f.raster)]),'')}</details></div>`:''}
<div class="card"><div class="head"><div><h3>Flame graph</h3><p class="muted">${D.hasRealTimings?'':'From a debug build: use it to see what runs, not how long. '}Wider means more CPU time. Click a function to zoom in.</p></div><div class="tabs" style="margin:0"><button id="mine">Only my code</button><button id="all">Everything</button></div></div><div class="legend"><span><i style="background:var(--s1)"></i>Your code</span><span><i style="background:var(--other)"></i>Flutter, Dart and packages</span></div><div id="flame"></div></div>
<div class="card"><h3>Your code that costs the most</h3><p class="muted">Includes the framework work each function causes directly.</p>${table(['Function','Per visit','Share'],s.cpu.app.slice(0,15).map(f=>[name(f.name,0,f.url),ms(f.ms),(f.ms/s.cpu.totalMs*100).toFixed(1)+'%']),'No samples in your code.')}</div>
<div class="card"><h3>Hottest functions overall</h3>${table(['Function','Self time','Share'],s.cpu.self.slice(0,15).map(f=>[name(f.name,0,f.url),ms(f.ms),(f.ms/s.cpu.totalMs*100).toFixed(1)+'%']),'No samples.')}</div>
${s.tracedFrames?`<div class="card"><h3>Widget builds</h3><p class="muted">One visit, ${s.tracedFrames} frames.</p>${table(['Widget','Builds','In frames'],[...s.rebuilds.filter(r=>r.app),...s.rebuilds.filter(r=>!r.app)].slice(0,25).map(r=>[name(r.widget,r.app),r.builds,r.frames]),'Not tracked in this run.')}</div>
<div class="card"><h3>Rendering and native calls</h3><p class="muted">Offscreen layers (saveLayer): ${s.saveLayers.toLocaleString('en')} in ${s.tracedFrames} frames.</p>
${table(['Measured twice (intrinsic size)','Passes','Time'],s.intrinsics.slice(0,10).map(i=>[name(i.name),i.count,ms(i.ms)]),'No intrinsic layout passes.')}<br>
${table(['Platform channel','Messages','Total wait'],s.channels.slice(0,15).map(c=>[name(c.name),c.count,ms(c.ms)]),'No platform channel messages.')}</div>`:''}`;
const draw=()=>{flame(mine?onlyMine(s.cpu.flame):s.cpu.flame);$('mine').setAttribute('aria-pressed',mine);$('all').setAttribute('aria-pressed',!mine)};
$('mine').onclick=()=>{mine=true;draw()};$('all').onclick=()=>{mine=false;draw()};draw()}
D.screens.forEach((s,i)=>{const b=document.createElement('button');b.textContent=s.name;b.onclick=()=>show(i);$('tabs').append(b)});
const worst=D.findings.find(f=>f.screen)?.screen;show(Math.max(0,D.screens.findIndex(s=>s.name===worst)));

const M=D.memory;
$('memory').innerHTML=`<div class="tiles">${tile('Whole process',size(M.processBytes))}${tile('Dart heap',size(M.heapBytes))}${tile('Held outside the heap',size(M.externalBytes),'mostly images')}</div>
<div class="card"><h3>Images in memory</h3>${table(['Image','Decoded','Shown','Memory'],D.images.slice(0,20).map(i=>[name(i.source),i.decoded,i.shown,size(i.decodedBytes)]),'No images were painted.')}</div>
<div class="card"><h3>${M.cycles?`Still alive after ${M.cycles} visits and a garbage collection`:'More instances at the end than at the start'}</h3><p class="muted">${M.cycles?'One or more extra instances per visit usually means a leak.':'Expected for whatever is still on screen.'}</p>${table(['Class','Extra instances','Size'],[...M.growth].sort((a,b)=>b.app-a.app).slice(0,15).map(g=>[name(g.type,g.app,g.heldBy&&'kept alive by '+g.heldBy),g.instances.toLocaleString('en'),size(g.bytes)]),'Nothing grew.')}</div>
<div class="card"><h3>Most allocated</h3>${table(['Class','Instances','Size'],M.allocations.slice(0,15).map(a=>[name(a.type,a.app),a.instances.toLocaleString('en'),size(a.bytes)]),'No data.')}</div>`;

const order=['Dart code','Flutter engine','Assets','Other native code','Java and Kotlin','Platform resources'],sum={};let all=0;
for(const e of D.size){sum[e.group]=(sum[e.group]||0)+e.bytes;all+=e.bytes}
const groups=order.map((g,i)=>[g,sum[g]||0,`var(--s${i+1})`]).filter(g=>g[1]);
$('size').innerHTML=!all?'<p class="muted">Not measured for this build.</p>':`<h3>${size(all)}</h3><div class="legend">${groups.map(g=>`<span><i style="background:${g[2]}"></i>${g[0]}</span>`).join('')}</div><div class="bar">${groups.map(g=>`<div data-tip="${g[0]}\n${size(g[1])}, ${(g[1]/all*100).toFixed(1)}%" style="flex:${g[1]};background:${g[2]}"></div>`).join('')}</div>
${table(['Part','Size','Share'],groups.map(g=>[`<td>${g[0]}</td>`,size(g[1]),(g[1]/all*100).toFixed(1)+'%']),'')}<details><summary>Largest files</summary>${table(['File','Size'],D.size.slice(0,30).map(e=>[name(e.path),size(e.bytes)]),'')}</details>`;
$('network').innerHTML=table(['Request','Status','Time'],[...D.requests].sort((a,b)=>b.ms-a.ms).slice(0,40).map(r=>[name(r.method+' '+r.url),r.status??'–',ms(r.ms)]),'The app made no requests through dart:io while being profiled.');
</script>
</html>
''';
