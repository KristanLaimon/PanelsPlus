--[[
The page Live on a computer shows in the computer's browser (see
ink/view/live.lua): the reader's page as it is, kept up to date by asking the
reader for what changed (a request the reader answers once something has),
with buttons to save it as a PNG, record it as a video (with pause), and make
a timelapse of everything since the page was opened. All of it happens in the
browser: the reader only ever sends the parts of the page that changed (see
ink/live/tiles.lua). One reply of HTML, CSS and an inline script allowed by a
nonce (see Page.csp in ink/share/page.lua); nothing can be changed on the
reader from here.
]]

local Http = require("ink/share/http")
local SharePage = require("ink/share/page")

local LivePage = {}
local esc = Http.html

local CSS = [[
:root{--bg:#e9ebe6;--bar:#fff;--ink:#1d1f1b;--mute:#6b7066;--line:#d9ddd3;--acc:#9fd665;--acc-ink:#1a1a1a;--rec:#d23b3b}
@media (prefers-color-scheme:dark){:root{--bg:#101210;--bar:#1c1f1b;--ink:#eef0ea;--mute:#a3a89c;--line:#30342d}}
body.light{--bg:#e9ebe6;--bar:#fff;--ink:#1d1f1b;--mute:#6b7066;--line:#d9ddd3}
body.dark{--bg:#101210;--bar:#1c1f1b;--ink:#eef0ea;--mute:#a3a89c;--line:#30342d}
*{box-sizing:border-box}
[hidden]{display:none!important}
html,body{height:100%}
body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.35 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;display:flex;flex-direction:column}
header{background:var(--bar);border-bottom:1px solid var(--line);padding:8px 12px;display:flex;flex-wrap:wrap;align-items:center;gap:8px 14px}
.who{display:flex;flex-direction:column;min-width:0;margin-right:auto}
.brand{font-weight:700;font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:var(--mute)}
#title{font-weight:700;font-size:17px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:46vw}
#state{font-size:13px;color:var(--mute);display:flex;align-items:center;gap:6px}
#dot{width:9px;height:9px;border-radius:50%;background:#aaa}
#dot.on{background:#3aa34a}#dot.off{background:#d68a1e}
.group{display:flex;gap:6px;align-items:center}
button{font:inherit;font-size:14px;font-weight:600;border:1px solid var(--line);background:var(--bar);color:var(--ink);border-radius:9px;padding:7px 12px;cursor:pointer}
button:hover{border-color:var(--mute)}
button:disabled{opacity:.45;cursor:default}
button.main{background:var(--acc);color:var(--acc-ink);border-color:transparent}
button.rec{background:var(--rec);color:#fff;border-color:transparent}
#rectime{font-variant-numeric:tabular-nums;font-size:13px;color:var(--rec);font-weight:700}
main{flex:1;min-height:0;overflow:auto;display:flex;align-items:flex-start;justify-content:center;padding:14px}
main.fit{overflow:hidden;align-items:center}
#page{background:#fff;box-shadow:0 2px 14px rgba(0,0,0,.18);image-rendering:auto;display:block}
main.fit #page{max-width:100%;max-height:100%}
#note{position:fixed;left:50%;bottom:18px;transform:translateX(-50%);background:var(--bar);border:1px solid var(--line);border-radius:10px;padding:8px 14px;font-size:14px;box-shadow:0 2px 10px rgba(0,0,0,.15)}
#wait{color:var(--mute);margin-top:30vh;text-align:center}
]]

local SCRIPT = [==[
(function(){
'use strict';
var base=IA.base, cid=Math.random().toString(36).slice(2,10);
var cv=document.getElementById('page'), cx=cv.getContext('2d');
var main=document.querySelector('main'), wait=document.getElementById('wait');
var dot=document.getElementById('dot'), stateT=document.getElementById('statet'), titleE=document.getElementById('title');
var note=document.getElementById('note'), noteTimer=null;
var fid=0, seq=0, W=0, H=0, info={title:'Ink Away',page:0,pages:0};
var log=[], logBytes=0, LOG_MAX=400*1024*1024, logFull=false;
var t0=performance.now();
function say(t,ms){note.textContent=t;note.hidden=false;clearTimeout(noteTimer);noteTimer=setTimeout(function(){note.hidden=true;},ms||3500);}
function setState(on,t){dot.className=on?'on':'off';stateT.textContent=t;}
if(!window.DecompressionStream){wait.textContent='This browser is too old to show the page live. Use a recent Chrome, Edge, Firefox or Safari.';return;}

function inflate(bytes){
  var ds=new DecompressionStream('deflate');
  var s=new Blob([bytes]).stream().pipeThrough(ds);
  return new Response(s).arrayBuffer();
}
// the blocks of one reply: [{kind:'B',...}|{kind:'I',json}]
function parse(buf){
  var dv=new DataView(buf), o=0, out=[], td=new TextDecoder();
  while(o+8<=buf.byteLength){
    var tag=String.fromCharCode(dv.getUint8(o),dv.getUint8(o+1),dv.getUint8(o+2),dv.getUint8(o+3));
    if(tag==='IALI'){var n=dv.getUint32(o+8,true);out.push({kind:'I',seq:dv.getUint32(o+4,true),json:JSON.parse(td.decode(new Uint8Array(buf,o+12,n)))});o+=12+n;continue;}
    if(tag!=='IALB')break;
    var b={kind:'B',fid:dv.getUint32(o+4,true),seq:dv.getUint32(o+8,true),w:dv.getUint32(o+12,true),h:dv.getUint32(o+16,true),
      bpp:dv.getUint8(o+20),full:(dv.getUint8(o+21)&1)===1,t:dv.getUint32(o+24,true)};
    var nt=dv.getUint32(o+28,true), zl=dv.getUint32(o+32,true), rl=dv.getUint32(o+36,true);
    o+=40; b.rects=[];
    for(var i=0;i<nt;i++){b.rects.push([dv.getUint32(o,true),dv.getUint32(o+4,true),dv.getUint32(o+8,true),dv.getUint32(o+12,true)]);o+=16;}
    b.z=buf.slice(o,o+zl); b.raw=rl; o+=zl; out.push(b);
  }
  return out;
}
// draw block `b` onto context `c` (a canvas of the page's size)
function paint(c,b){
  return inflate(b.z).then(function(raw){
    var px=new Uint8Array(raw), at=0;
    for(var i=0;i<b.rects.length;i++){
      var r=b.rects[i], w=r[2], h=r[3], img=c.createImageData(w,h), d=img.data, n=w*h;
      if(b.bpp===1){for(var k=0;k<n;k++){var g=px[at+k];d[k*4]=g;d[k*4+1]=g;d[k*4+2]=g;d[k*4+3]=255;}at+=n;}
      else{d.set(px.subarray(at,at+n*4));for(var k2=3;k2<n*4;k2+=4)d[k2]=255;at+=n*4;}
      c.putImageData(img,r[0],r[1]);
    }
  });
}
function sizeTo(w,h){if(w!==W||h!==H){W=w;H=h;cv.width=w;cv.height=h;stage.resize();}}
function showInfo(j){info=j;var t=j.title||'Ink Away';
  if(j.pages>1)t+=' · page '+j.page+' of '+j.pages;titleE.textContent=t;document.title=t+' — Ink Away live';}

var chain=Promise.resolve();
function remember(b){if(logFull)return;log.push({t:performance.now()-t0,b:b});logBytes+=b.z.byteLength;
  if(logBytes>LOG_MAX){logFull=true;say('The timelapse keeps the first part of this session only (it got very long).',6000);}}
function shown(){wait.hidden=true;cv.hidden=false;stage.mark();}
// a whole page (several blocks of one seq): drawn on a hidden canvas first, then
// shown at once, so a new page or page size never shows half drawn
function applyFull(group){
  var b0=group[0], off=document.createElement('canvas');off.width=b0.w;off.height=b0.h;
  var ox=off.getContext('2d'), p=Promise.resolve();
  group.forEach(function(b){remember(b);p=p.then(function(){return paint(ox,b);});});
  return p.then(function(){fid=b0.fid;seq=b0.seq;sizeTo(b0.w,b0.h);cx.drawImage(off,0,0);shown();});
}
function applyOne(b){
  if(b.kind==='I'){showInfo(b.json);if(b.seq>seq)seq=b.seq;return;}
  sizeTo(b.w,b.h);remember(b);
  return paint(cx,b).then(function(){fid=b.fid;seq=b.seq;shown();});
}
function apply(list){
  for(var i=0;i<list.length;i++){
    var b=list[i];
    if(b.kind==='B'&&b.full){
      var group=[b];
      while(i+1<list.length&&list[i+1].kind==='B'&&!list[i+1].full&&list[i+1].seq===b.seq&&list[i+1].fid===b.fid)group.push(list[++i]);
      (function(g){chain=chain.then(function(){return applyFull(g);});})(group);
    }else{(function(x){chain=chain.then(function(){return applyOne(x);});})(b);}
  }
  return chain;
}
var backoff=500;
function poll(){
  fetch(base+'poll?f='+fid+'&s='+seq+'&c='+cid,{cache:'no-store'}).then(function(r){
    if(r.status===204)return null;
    if(r.status===410){setState(false,'Live stopped on the reader');stopped=true;return null;}
    if(!r.ok)throw new Error(r.status);
    return r.arrayBuffer();
  }).then(function(buf){
    if(stopped)return;
    setState(true,'Live');backoff=500;
    return buf?apply(parse(buf)):null;
  }).then(function(){if(!stopped)poll();},function(){
    setState(false,'Reconnecting…');
    setTimeout(poll,backoff);backoff=Math.min(backoff*2,8000);
  });
}
var stopped=false;

// fit or 1:1, light or dark
var fitB=document.getElementById('fit'), themeB=document.getElementById('theme');
fitB.addEventListener('click',function(){var f=main.classList.toggle('fit');fitB.textContent=f?'Fit':'1:1';});
themeB.addEventListener('click',function(){var d=document.body.classList.contains('dark')||
  (!document.body.classList.contains('light')&&matchMedia('(prefers-color-scheme:dark)').matches);
  document.body.classList.toggle('dark',!d);document.body.classList.toggle('light',d);});

function name(ext){var t=(info.title||'Ink Away').replace(/[\\\/:*?"<>|]+/g,'_');
  if(info.pages>1)t+=' p'+info.page;return t+'.'+ext;}
function download(blob,fname){var a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=fname;
  document.body.appendChild(a);a.click();setTimeout(function(){URL.revokeObjectURL(a.href);a.remove();},4000);}
document.getElementById('png').addEventListener('click',function(){
  if(!W){say('Nothing on the page yet.');return;}
  cv.toBlob(function(b){download(b,name('png'));},'image/png');
});

// The video: a stage of one size for the whole video (video encoders take no
// change of size and no more than 1920 px on the long side), the page drawn
// on it whole and centred, a frame at a steady pace even when nothing changes,
// so a still page still takes its time in the video.
function fitInto(c,w,h){var k=Math.min(1,1920/Math.max(w||1,h||1));
  c.width=Math.max(2,Math.round((w||2)*k/2)*2);c.height=Math.max(2,Math.round((h||2)*k/2)*2);}
function letterbox(x,src,sw,sh){var W2=x.canvas.width,H2=x.canvas.height;
  x.fillStyle='#e9ebe6';x.fillRect(0,0,W2,H2);
  if(!sw||!sh)return;var k=Math.min(W2/sw,H2/sh),dw=sw*k,dh=sh*k;
  x.drawImage(src,0,0,sw,sh,(W2-dw)/2,(H2-dh)/2,dw,dh);}
var stage=(function(){
  var s=document.createElement('canvas'), sc=s.getContext('2d'), timer=0;
  function draw(){letterbox(sc,cv,W,H);}
  return {el:s,resize:function(){},mark:function(){},
    start:function(){fitInto(s,W,H);draw();timer=setInterval(draw,1000/30);},
    stop:function(){clearInterval(timer);}};
})();
function mime(){var l=['video/mp4;codecs=avc1','video/mp4','video/webm;codecs=vp9','video/webm;codecs=vp8','video/webm'];
  for(var i=0;i<l.length;i++)if(window.MediaRecorder&&MediaRecorder.isTypeSupported(l[i]))return l[i];return '';}
var recB=document.getElementById('rec'), pauseB=document.getElementById('pause'), saveB=document.getElementById('save');
var timeE=document.getElementById('rectime'), lapseB=document.getElementById('lapse');
var rec=null, chunks=[], recMs=0, recFrom=0, tick=null;
function clock(){var ms=recMs+(rec&&rec.state==='recording'?performance.now()-recFrom:0), s=Math.floor(ms/1000);
  timeE.textContent=(rec&&rec.state==='paused'?'Paused ':'● ')+Math.floor(s/60)+':'+('0'+s%60).slice(-2);}
function recUI(){var r=!!rec;recB.hidden=r;pauseB.hidden=!r;saveB.hidden=!r;timeE.hidden=!r;lapseB.disabled=r||making;
  if(r)pauseB.textContent=rec.state==='paused'?'Resume':'Pause';}
function newRecorder(stream){var m=mime();if(!m)return null;
  var r=new MediaRecorder(stream,{mimeType:m,videoBitsPerSecond:4000000});r.ext=m.indexOf('mp4')>=0?'mp4':'webm';return r;}
recB.addEventListener('click',function(){
  if(!W){say('Nothing on the page yet.');return;}
  stage.start();
  var r=newRecorder(stage.el.captureStream(30));
  if(!r){stage.stop();say('This browser can’t record video.');return;}
  rec=r;chunks=[];recMs=0;recFrom=performance.now();
  rec.ondataavailable=function(e){if(e.data&&e.data.size)chunks.push(e.data);};
  rec.onstop=function(){stage.stop();var ext=rec.ext;download(new Blob(chunks,{type:rec.mimeType}),name(ext));
    rec=null;clearInterval(tick);recUI();say('Video saved to your Downloads.');};
  rec.start(1000);tick=setInterval(clock,500);clock();recUI();
});
pauseB.addEventListener('click',function(){if(!rec)return;
  if(rec.state==='recording'){rec.pause();recMs+=performance.now()-recFrom;}else{rec.resume();recFrom=performance.now();}
  clock();recUI();});
saveB.addEventListener('click',function(){if(rec&&rec.state!=='inactive')rec.stop();});

// The timelapse: every change since the page was opened, played again on its
// own page, a frame for each, with the long pauses left out.
var making=false;
lapseB.addEventListener('click',function(){
  var blocks=log.slice();
  if(!blocks.length){say('Nothing drawn yet.');return;}
  var tc=document.createElement('canvas'), tx=tc.getContext('2d');
  var r=null, fps=24, per=Math.max(1,Math.round(fps*Math.min(0.25,40/blocks.length)));
  making=true;recUI();lapseB.textContent='Making timelapse…';
  var st=document.createElement('canvas'), sx=st.getContext('2d');
  // (one size for the whole video: the largest page, others centred in it)
  var mw=0, mh=0;blocks.forEach(function(e){mw=Math.max(mw,e.b.w);mh=Math.max(mh,e.b.h);});
  fitInto(st,mw,mh);
  var stream=st.captureStream(0), track=stream.getVideoTracks()[0];
  r=newRecorder(stream);
  if(!r){making=false;lapseB.textContent='Save timelapse';recUI();say('This browser can’t record video.');return;}
  var parts=[];r.ondataavailable=function(e){if(e.data&&e.data.size)parts.push(e.data);};
  r.onstop=function(){download(new Blob(parts,{type:r.mimeType}),name(r.ext).replace(/(\.\w+)$/,' timelapse$1'));
    making=false;lapseB.textContent='Save timelapse';recUI();say('Timelapse saved to your Downloads.');};
  r.start(1000);
  var i=0;
  function frame(){letterbox(sx,tc,tc.width,tc.height);if(track.requestFrame)track.requestFrame();}
  function hold(n){return new Promise(function(ok){var k=0;(function f(){frame();if(++k>=n)return ok();setTimeout(f,1000/fps);})();});}
  function step(){
    if(i>=blocks.length){return hold(fps*2).then(function(){r.stop();});}
    var b=blocks[i++].b;
    if(tc.width!==b.w||tc.height!==b.h){tc.width=b.w;tc.height=b.h;}
    lapseB.textContent='Making timelapse… '+Math.round(i*100/blocks.length)+'%';
    return paint(tx,b).then(function(){
      // (a block that is part of the same change as the next: no frame of its own)
      var next=blocks[i]&&blocks[i].b;
      if(next&&next.seq===b.seq&&next.fid===b.fid)return step();
      return hold(per).then(step);
    });
  }
  hold(Math.round(fps/2)).then(step);
});
recUI();poll();
})();
]==]

-- The page: `o` = { title, base (the address of this sharing, ending in /), nonce }.
function LivePage.render(o)
    return '<!doctype html><html lang="en"><head><meta charset="utf-8">'
        .. '<meta name="viewport" content="width=device-width,initial-scale=1">'
        .. '<title>' .. esc(o.title or "Ink Away") .. ' \u{2014} Ink Away live</title><style>' .. CSS
        .. SharePage.accentCSS(o.accent) .. '</style></head><body>'
        .. '<header><div class="who"><span class="brand">Ink Away \u{00b7} live</span>'
        .. '<span id="title">' .. esc(o.title or "Ink Away") .. '</span>'
        .. '<span id="state"><span id="dot"></span><span id="statet">Connecting\u{2026}</span></span></div>'
        .. '<div class="group"><button id="fit" title="Fit the page in the window, or show it at its own size">Fit</button>'
        .. '<button id="theme" title="Light or dark around the page">Light/dark</button></div>'
        .. '<div class="group"><button id="png" class="main">Download PNG</button></div>'
        .. '<div class="group"><button id="rec" class="rec">\u{25cf} Record</button>'
        .. '<span id="rectime" hidden></span><button id="pause" hidden>Pause</button>'
        .. '<button id="save" class="main" hidden>Stop &amp; save</button>'
        .. '<button id="lapse" title="Everything drawn since this page was opened, sped up">Save timelapse</button></div>'
        .. '</header><main class="fit"><div id="wait">Waiting for the reader\u{2026}</div>'
        .. '<canvas id="page" hidden></canvas></main><div id="note" hidden></div>'
        .. '<noscript><p style="text-align:center">The live page needs JavaScript turned on in this browser.</p></noscript>'
        .. '<script nonce="' .. esc(o.nonce) .. '">window.IA={base:"' .. esc(o.base) .. '"};' .. SCRIPT .. '</script>'
        .. '</body></html>'
end

return LivePage
