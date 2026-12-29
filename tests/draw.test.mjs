// What the page made by draw() looks like, without playing the game. The text test needs a browser.
import assert from "node:assert/strict";
import {mkdir,mkdtemp,rm,writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {browse} from "../tools/see/browser.mjs";
import {draw} from "../tools/see/draw.mjs";

async function folder(t) {
  const dir=await mkdtemp(join(tmpdir(),"draw-"));
  t.after(()=>rm(dir,{recursive:true,force:true,maxRetries:20,retryDelay:150}));
  return dir;
}
const page=(children,uploads)=>draw([{flow:"draw",step:1,title:"Draw",sign:true,
  screen:{name:"box",w:400,h:400,input:"Touch"},tree:{children}}],{root:uploads,uploads,longest:1000});

test("scaled text gets the largest size that fits within its limits",async t=>{
  const work=await folder(t),labels=[];
  const texts=["Plant","Your tomatoes are ready to harvest","Supercalifragilisticexpialidocious","x2 coins\nfor 10 minutes"];
  const limits=[null,{MaxTextSize:20},{MinTextSize:12,MaxTextSize:36},{MinTextSize:30,MaxTextSize:18},{MaxTextSize:22.5}];
  for(const Text of texts) for(const limit of limits) for(const TextWrapped of [true,false]) {
    // The same label twice, then the same text in another box.
    for(const Size of [[0,120,0,40],[0,120,0,40],[0,60.5,0,70]]) labels.push({class:"TextLabel",
      props:{Name:"Label",Text,TextWrapped,TextScaled:true,Size},
      children:limit ? [{class:"UITextSizeConstraint",props:limit,children:[]}] : []});
  }
  const {page:html,...layout}=page(labels,work),file=join(work,"page.html");
  await writeFile(file,html);
  const sizes=await browse({work},async tab=>{
    await tab.open(file,layout);
    await tab.evaluate("ready");
    return tab.evaluate(`[...document.querySelectorAll("[data-fit]")].map(e=>{
      const s=e.firstElementChild,got=parseFloat(e.style.lineHeight),[min,max]=e.dataset.fit.split(",").map(Number);
      let size=Math.min(100,max)+1;
      do { size--; e.style.fontSize=size/1.21+"px"; e.style.lineHeight=size+"px"; }
      while(size>Math.max(4,min) && (s.scrollWidth>e.clientWidth || s.offsetHeight>e.clientHeight));
      return {got,want:size};
    })`);
  });
  assert.equal(sizes.length,labels.length);
  assert.deepEqual(sizes.map(s=>s.got),sizes.map(s=>s.want));
  assert(new Set(sizes.map(s=>s.got)).size>5,"the labels need different sizes");
});

test("an image has the size in its PNG header, also after the file changes",async t=>{
  const work=await folder(t),file=join(work,"UI","UiHud.png");
  await mkdir(join(work,"UI"));
  const save=(w,h,length)=>{
    const png=Buffer.alloc(Math.max(24,length));
    png.writeUInt32BE(w,16);
    png.writeUInt32BE(h,20);
    return writeFile(file,png.subarray(0,length));
  };
  const image={class:"ImageLabel",props:{Name:"Image",Image:"local://UiHud.png",Size:[0,50,0,50]},children:[]};
  await save(640,320,100);
  for(let i=0;i<2;i++) assert.match(page([image],work).page,/UiHud\.png" width="640" height="320"/);
  await save(800,200,120);
  assert.match(page([image],work).page,/UiHud\.png" width="800" height="200"/);
  await save(800,200,10);
  assert.throws(()=>page([image],work),/not a complete PNG/);
});
