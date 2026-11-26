/**
 * Original Mochi illustration and articulated animation rig, created for Tern Pets.
 * Not hatch-pet output, AI-generated artwork, or adapted third-party artwork.
 * Canonical identity: cream mochi-cat, mint sprout and scarf, peach blush.
 * Regenerate: npm install --prefix assets/mochi && node assets/mochi/source.mjs
 * Sharp is an authoring-only dependency; shipped pet files require no runtime tools.
 */
import { createRequire } from 'node:module';
import { writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
const require = createRequire(import.meta.url);
const sharp = require('sharp');
const root = path.dirname(fileURLToPath(import.meta.url));
const W = 192, H = 208;
export const rows = [
  ['idle', [280,110,110,140,140,320]],
  ['running-right', [120,120,120,120,120,120,120,220]],
  ['running-left', [120,120,120,120,120,120,120,220]],
  ['waving', [140,140,140,280]],
  ['jumping', [140,140,140,140,280]],
  ['failed', [140,140,140,140,140,140,140,240]],
  ['waiting', [150,150,150,150,150,260]],
  ['running', [120,120,120,120,120,220]],
  ['review', [150,150,150,150,150,280]],
];
const outline = '#795348';
const defs = `<defs>
 <radialGradient id="dough" cx="35%" cy="23%" r="85%"><stop stop-color="#fffbed"/><stop offset=".48" stop-color="#fff0d6"/><stop offset=".8" stop-color="#f6d8b6"/><stop offset="1" stop-color="#e9ad91"/></radialGradient>
 <linearGradient id="ear" x2=".4" y2="1"><stop stop-color="#ffbfb1"/><stop offset="1" stop-color="#f9d4b4"/></linearGradient>
 <linearGradient id="mint" x1="0" y1="0" x2=".7" y2="1"><stop stop-color="#b4e4c7"/><stop offset=".5" stop-color="#78c4ab"/><stop offset="1" stop-color="#4b9b8d"/></linearGradient>
 <linearGradient id="scarf" x2=".2" y2="1"><stop stop-color="#93d8be"/><stop offset="1" stop-color="#4b9b8d"/></linearGradient>
 <radialGradient id="blush"><stop stop-color="#f19a93" stop-opacity=".85"/><stop offset="1" stop-color="#f19a93" stop-opacity="0"/></radialGradient>
 <linearGradient id="paw" x2=".4" y2="1"><stop stop-color="#fff6e2"/><stop offset="1" stop-color="#edc2a1"/></linearGradient>
</defs>`;
const P = (d, fill = 'none', stroke = outline, width = 2.3, extra = '') => `<path d="${d}" fill="${fill}" stroke="${stroke}" stroke-width="${width}" stroke-linecap="round" stroke-linejoin="round" ${extra}/>`;
const E = (x,y,rx,ry,fill,extra='') => `<ellipse cx="${x}" cy="${y}" rx="${rx}" ry="${ry}" fill="${fill}" ${extra}/>`;
function arm(x,y,angle,raised=false) {
  return `<g transform="translate(${x} ${y}) rotate(${angle})">${P('M-5 -4 C-13 -2 -13 14 -8 23 C-3 31 7 29 9 22 C12 15 10 2 5 -3','url(#paw)')}${raised ? P('M-5 19 L-4 23 M0 20 L1 24', 'none','#d8a386',1.2) : ''}${E(-3,6,3,6,'#fff7e7','opacity=".6"')}</g>`;
}
function pose(state,i,n) {
 const t=i/n*Math.PI*2, s=Math.sin(t), c=Math.cos(t);
 const p={x:0,y:0,sx:1,sy:1,tilt:0,face:0,blink:false,mood:'calm',aL:14,aR:-14,legL:0,legR:0,ear:0,leaf:s*4,tail:s*4};
 if(state==='idle') {p.sy=1+s*.012;p.y=-s*.8;p.blink=i===2;p.aL=14+s*2;p.aR=-14-s*2;}
 if(state.startsWith('running-')) {p.profile=true;p.y=-Math.abs(s)*7;p.tilt=9;p.sx=1.02;p.sy=.98;p.legL=s*34;p.legR=-s*34;p.aL=-s*38;p.aR=s*38;p.face=10;p.tail=-10+s*12;p.leaf=-15+s*8;p.mood='smile';}
 if(state==='waving') {p.aR=[-18,-125,-151,-45][i];p.aL=15;p.tilt=[0,-3,-5,0][i];p.mood='smile';p.blink=i===2;p.leaf=s*7;}
 if(state==='jumping') {p.y=[9,-18,-26,-14,5][i];p.sy=[.85,1.06,1.03,1.05,.94][i];p.sx=[1.08,.94,.97,.95,1.04][i];p.aL=[30,120,140,85,20][i];p.aR=-p.aL;p.legL=[0,-20,-25,-14,0][i];p.legR=-p.legL;p.mood=i===0?'focus':'joy';p.leaf=[-8,12,18,8,-3][i];}
 if(state==='failed') {p.y=4+Math.sin(i/n*Math.PI)*5;p.sy=.94;p.sx=1.035;p.tilt=[0,-2,-4,-5,-4,-3,-2,0][i];p.mood='sad';p.ear=12;p.aL=-12;p.aR=12;p.leaf=-16;p.tear=i>1&&i<7;}
 if(state==='waiting') {p.mood='ask';p.tilt=[-3,-4,-3,0,2,0][i];p.aL=-38;p.aR=38;p.face=-2;p.blink=i===3;p.leaf=s*4;}
 if(state==='running') {p.mood='focus';p.tilt=s*1.5;p.aL=-42+(i%2)*13;p.aR=42-((i+1)%2)*13;p.face=3;p.blink=i===4;p.y=(i%2)*1.5;}
 if(state==='review') {p.mood='inspect';p.tilt=[-5,-2,3,7,3,-2][i];p.aL=-10;p.aR=28;p.face=4+s*2;p.leaf=s*3;}
 return p;
}
export function character(state='idle',i=0) {
 const n=rows.find(r=>r[0]===state)[1].length,p=pose(state,i,n);
 const mirror=state==='running-left';
 let out=`<g transform="${mirror?'translate(192 0) scale(-1 1)':''}">`;
 out+=`<g transform="translate(${96+p.x} ${177+p.y}) rotate(${p.tilt}) scale(${p.sx} ${p.sy}) translate(-96 -177)">`;
 // The curling tail has a separately articulated tip and a warm shaded underside.
 out+=`<g transform="rotate(${p.tail} 136 151)">${P('M137 153 C159 160 169 142 159 131 C153 125 147 132 152 137 C158 142 150 149 139 142','url(#dough)')}${P('M152 132 Q158 130 160 137','none','#fff2d8',3)}</g>`;
 // Alternating feet keep a planted baseline on non-locomotion rows.
 for(const [x,a] of [[75,p.legL],[117,p.legR]]) out+=`<g transform="rotate(${a} ${x} 166)">${P(`M${x-10} 160 Q${x-15} 171 ${x-13} 178 Q${x-4} 186 ${x+10} 179 Q${x+15} 171 ${x+8} 163`,'url(#paw)')}${P(`M${x-7} 176 L${x-7} 179 M${x-1} 177 L${x-1} 180`,'none','#c78e77',1.1)}</g>`;
 // Pear-shaped soft pastry silhouette; cheek/ear contours are intentionally not circular stickers.
 out+=P(`M49 109 C46 96 ${44-p.ear*.25} ${65+p.ear} 53 ${59+p.ear} Q59 ${56+p.ear} 75 75 Q96 67 117 75 Q134 ${55+p.ear} 140 ${61+p.ear} C149 ${71+p.ear} 143 98 143 109 C158 130 156 156 140 170 C123 184 70 184 53 170 C36 157 34 132 49 109 Z`,'url(#dough)');
 out+=P(`M53 88 Q50 ${65+p.ear} 56 ${66+p.ear} L69 79 Q61 80 53 88`,'url(#ear)','none');
 out+=P(`M123 79 L136 ${66+p.ear} Q143 ${66+p.ear} 138 89 Q132 82 123 79`,'url(#ear)','none');
 out+=P('M51 119 C41 138 47 156 59 162','none','#fffaf0',4,'opacity=".75"');
 out+=E(94,153,31,20,'#fff8e9','opacity=".57"');
 out+=P('M65 82 Q86 74 106 78','none','#fffdf3',3,'opacity=".8"');
 if(p.profile) {
   // Foreground feet follow opposing stride arcs rather than sliding the body.
   for(const [base,phase] of [[72,0],[119,Math.PI]]) {
     const phaseAngle=i/n*Math.PI*2+phase, x=base+Math.sin(phaseAngle)*13, y=177+Math.cos(phaseAngle)*6;
     out+=`<g transform="translate(${x} ${y}) rotate(${Math.sin(phaseAngle)*18})">${P('M-10 -5 Q-12 -12 -4 -12 Q8 -12 13 -3 Q14 3 7 6 L-7 6 Q-14 3 -10 -5','url(#paw)',outline,1.8)}${P('M2 2 L2 5 M7 1 L7 4','none','#c78e77',1.1)}</g>`;
   }
 }
 // Scarf folds, stitched edging and fluttering tapered tail.
 out+=P(`M116 137 Q136 ${133+(p.profile?-10:0)} 144 ${144+(p.profile?-10:0)} L137 153 Q126 143 112 146`,'url(#scarf)','#4f9182',1.8);
 out+=P('M60 132 Q94 145 131 132 L133 143 Q96 158 58 143 Z','url(#scarf)','#4f9182',1.8);
 out+=P('M64 141 Q96 151 127 140','none','#bee5ca',1.4);
 out+=P('M113 139 Q122 138 124 145 L115 151 Q108 146 113 139','url(#mint)','#4f9182',1.6);
 out+=P('M118 148 L129 160 L136 153 Q131 144 123 144','url(#scarf)','#4f9182',1.6);
 out+=P('M129 153 L132 156 M126 155 L129 158','none','#d5efce',1);
 // Sprout crown: stem, two luminous asymmetric leaves, vein lines.
 out+=`<g transform="rotate(${p.leaf} 97 76)">${P('M97 77 Q101 63 95 52','none','#4c8f77',3)}${P('M96 58 C77 61 73 47 77 40 C90 38 101 47 96 58 Z','url(#mint)','#579780',1.7)}${P('M98 63 C94 48 109 38 120 41 C123 53 111 65 98 63 Z','url(#mint)','#579780',1.7)}${P('M81 45 L96 57 M116 45 L100 60','none','#d0ebc9',1.3)}</g>`;
 out+=arm(53,137,p.aL);
 if(state!=='review') out+=arm(139,137,p.aR,state==='waving');
 // Face rig: brows, cheeks and mouth articulate independently from the torso.
 out+=`<g transform="translate(${p.face} ${p.mood==='sad'?4:0})">`;
 out+=E(63,119,14,9,'url(#blush)')+E(127,119,14,9,'url(#blush)');
 const eye=(x)=>p.blink||p.mood==='joy' ? P(`M${x-5} 108 Q${x} ${p.mood==='joy'?99:112} ${x+5} 108`,'none',outline,2.8) : p.mood==='sad' ? P(`M${x-5} 109 Q${x} 112 ${x+5} 108`,'none',outline,2.8) : p.mood==='inspect' && x===115 ? P(`M110 106 Q115 ${108+(i%3)} 120 105`,'none',outline,2.5) : E(x,107,p.profile?3.4:4.2,p.mood==='focus'||p.mood==='inspect'?5:6.1,outline)+E(x-1,105,1.15,1.6,'#fff9e9');
 out+=eye(77)+eye(115);
 if(p.mood==='focus'||p.mood==='inspect') out+=P('M70 96 Q76 93 82 97 M110 97 Q116 93 122 95','none',outline,1.7);
 if(p.mood==='sad'||p.mood==='ask') out+=P('M70 98 L81 95 M110 95 L121 98','none',outline,1.6);
 out+=P('M93 115 Q96 113 99 115 L96 118 Z','#bc7c70','none');
 out+=p.mood==='joy' ? P('M87 122 Q96 136 105 122 Z','#9a6058',outline,1.4)+P('M92 128 Q96 125 100 128','#f4b1a2','none') : p.mood==='sad' ? P('M89 127 Q96 120 103 127','none',outline,1.8) : p.mood==='ask' ? E(96,125,3,3.8,'#a86d62') : P('M87 122 Q91 128 96 121 Q101 128 105 122','none',outline,1.8);
 if(p.tear) {const dy=(i%3)*6;out+=P(`M122 ${118+dy} Q115 ${129+dy} 122 ${130+dy} Q129 ${129+dy} 122 ${118+dy}`,'#9fd9de','#6daeb9',1);}
 out+=P('M56 116 L62 117 M129 117 L135 116','none','#c88a76',1.1);
 out+='</g>';
 if(state==='waiting') {
   out+=P('M76 157 Q83 148 91 158 Q96 165 90 169 Q81 171 76 164','url(#paw)',outline,1.8);
   out+=P('M116 157 Q108 148 100 158 Q95 165 101 169 Q110 171 116 164','url(#paw)',outline,1.8);
 }
 if(state==='running') {
   out+=P('M60 162 L128 162 L139 179 Q98 185 53 179 Z','#629f96','#487f79',1.8);
   out+=P('M60 163 L128 163 L134 174 L56 174 Z','#cae7d5','#487f79',1.2);
   for(let row=0;row<2;row++)for(let col=0;col<7;col++)out+=`<rect x="${62+col*9-row*2}" y="${165+row*4}" width="6" height="2" rx=".8" fill="#78ad9b"/>`;
   out+=P(`M66 ${155+i%2*3} Q74 149 82 157 L89 164 Q86 170 79 167 Z`,'url(#paw)',outline,1.6);
   out+=P(`M126 ${158-i%2*3} Q118 150 110 157 L103 164 Q106 170 113 167 Z`,'url(#paw)',outline,1.6);
 }
 if(state==='review') {
   // Bent forearm and paw support the chin; the asymmetric squint reads close inspection.
   out+=P('M139 140 C137 154 123 156 115 146 L106 136 Q103 130 109 127 Q115 125 120 132 L126 139 Q130 137 132 134','url(#paw)',outline,2);
   out+=P('M110 131 L113 134 M114 129 L117 132','none','#c78e77',1.1);
 }
 out+='</g>';
 return out+'</g>';
}
const wrap=(body,width=W,height=H)=>`<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}">${defs}${body}</svg>`;
const cells=[];
for(let r=0;r<rows.length;r++)for(let c=0;c<rows[r][1].length;c++)cells.push(`<g transform="translate(${c*W} ${r*H})">${character(rows[r][0],c)}</g>`);
const svg=wrap(cells.join(''),1536,1872);
await writeFile(path.join(root,'character.svg'),wrap(character()));
// Render at 2x, downsample once for smooth, lossless antialiased silhouettes.
const raw=await sharp(Buffer.from(svg),{density:144}).resize(1536,1872).ensureAlpha().raw().toBuffer();
for(let i=0;i<raw.length;i+=4)if(raw[i+3]===0)raw[i]=raw[i+1]=raw[i+2]=0;
await sharp(raw,{raw:{width:1536,height:1872,channels:4}}).webp({lossless:true,effort:6,exact:true}).toFile(path.join(root,'spritesheet.webp'));
console.log('Created character.svg and spritesheet.webp');
