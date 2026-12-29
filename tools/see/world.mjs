// Draws the 3D world of each shot into a picture file, with three.js in the hidden browser.
import {execFile} from "node:child_process";
import {createHash} from "node:crypto";
import {existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,renameSync,rmSync,writeFileSync} from "node:fs";
import {dirname,join} from "node:path";
import {fileURLToPath,pathToFileURL} from "node:url";
import {promisify} from "node:util";
import {folder as assets,missing} from "./assets.mjs";
import {browse} from "./browser.mjs";
import {draw} from "./draw.mjs";

const run=promisify(execFile);
const here=dirname(fileURLToPath(import.meta.url));
const version="0.188.0";
const digest="GaivmqgAanchd5Jcw3qV2BY6HwWjkJsYDIuG7MHFNAiVFqrJJjgUtZR+wfCNNIfoWb7pFGcI5nywzfeyvCamYg==";

// Each PC downloads the library once.
async function library() {
  const folder=join(dirname(assets),"three-"+version);
  if(existsSync(folder)) return folder;
  const answer=await fetch(`https://registry.npmjs.org/three/-/three-${version}.tgz`);
  if(!answer.ok) throw Error("three.js could not be downloaded: "+answer.status);
  const file=Buffer.from(await answer.arrayBuffer());
  if(createHash("sha512").update(file).digest("base64")!==digest) throw Error("The downloaded three.js is not the expected file.");
  mkdirSync(dirname(folder),{recursive:true});
  const temp=mkdtempSync(folder+"-");
  try {
    writeFileSync(join(temp,"three.tgz"),file);
    await run("tar",["-xzf","three.tgz","package/build/three.module.js","package/build/three.core.js","package/LICENSE"],{cwd:temp,windowsHide:true});
    try { renameSync(join(temp,"package"),folder); } catch(error) { if(!existsSync(folder)) throw error; }
  } finally { rmSync(temp,{recursive:true,force:true}); }
  return folder;
}

// Every model and picture of the map and of the code that draws the world.
export async function everything(root,map,lune) {
  const {mesh,image}=JSON.parse(await lune([join(here,"assets.luau"),map]));
  const code=join(root,"src","client","world"),found=new Set(Object.values(image));
  const files=[...existsSync(code) ? readdirSync(code).map(name=>join(code,name)) : [],join(root,"src","shared","Lights.luau")];
  for(const file of files.filter(existsSync)) {
    for(const [,id] of readFileSync(file,"utf8").matchAll(/(?:rbxassetid:\/\/|")(\d{9,})/g)) found.add(id);
  }
  return missing({mesh:Object.values(mesh),image:[...found]});
}

// The 3D windows on a shot.
const windows=node=>[...node.shows ? [node] : [],...(Array.isArray(node.children) ? node.children : []).flatMap(windows)];

// The asset IDs a list of shots shows.
export function needs(shots) {
  const mesh=new Set(),image=new Set();
  const parts=list=>{ for(const p of list) { if(p.mesh) mesh.add(p.mesh); if(p.picture) image.add(p.picture); if(p.glow) image.add(p.glow[0]); } };
  for(const {world:s,tree} of shots) {
    // Lune writes an empty list as an empty object.
    for(const [key,value] of Object.entries(s)) if(value && !Array.isArray(value) && !Object.keys(value).length) s[key]=[];
    parts(s.parts);
    for(const node of [tree,...s.labels.flatMap(l=>l.tree ?? [])].flatMap(windows)) parts(node.shows.parts);
    for(const x of [...s.beams,...s.sparks]) if(x.picture) image.add(x.picture);
    if(s.sky) for(const id of [...s.sky.sides,s.sky.sun,s.sky.moon]) if(id) image.add(id);
  }
  const cloud=id=>!String(id).startsWith("local://");
  return missing({mesh:[...mesh].filter(cloud),image:[...image].filter(cloud)});
}

async function signs(page,scenes,{root,uploads,work,cacheDir}) {
  const pending=new Map();
  if(cacheDir) mkdirSync(cacheDir,{recursive:true});
  for(const s of scenes.flatMap(s=>s.signs)) {
    const across={Right:[2,1],Left:[2,1],Top:[0,2],Bottom:[0,2]}[s.face] ?? [0,1];
    const [w,h]=s.density ? across.map(i=>Math.max(1,Math.round(s.size[i]*s.density))) : s.canvas ?? [800,600];
    const key=JSON.stringify([w,h,s.tree]);
    const hash=createHash("sha256").update(key).digest("hex").slice(0,16);
    const target=cacheDir ? join(cacheDir,hash+".png") : join(work,`sign-${hash}.png`);
    s.file=pathToFileURL(target).href;
    if(cacheDir) s.cached=true;
    if(cacheDir && existsSync(target)) continue;
    if(!pending.has(hash)) pending.set(hash,{sign:true,flow:hash,step:1,title:"",screen:{name:"",w,h},tree:s.tree,file:target});
  }
  if(!pending.size) return [];
  const list=[...pending.values()],{page:html,missing,...layout}=draw(list,{root,uploads,columns:1,longest:1e9});
  writeFileSync(join(work,"signs.html"),html);
  await page.open(join(work,"signs.html"),layout);
  await page.evaluate("ready");
  if(list.length===1) {
    writeFileSync(list[0].file,await page.photo({...layout.screens[0],scale:1}));
    return missing;
  }
  // One sheet screenshot + in-browser canvas crop avoids N separate compositor readbacks.
  const sheet=await page.photo({x:0,y:0,width:layout.width,height:layout.height,scale:1},"png");
  const crops=await page.evaluate(`(async()=>{
    const img=new Image();
    img.src="data:image/png;base64,${sheet.toString("base64")}";
    await img.decode();
    const boxes=${JSON.stringify(layout.screens)};
    const out=[];
    for(const b of boxes) {
      const c=document.createElement("canvas");
      c.width=Math.max(1,Math.round(b.width));
      c.height=Math.max(1,Math.round(b.height));
      c.getContext("2d").drawImage(img,b.x,b.y,b.width,b.height,0,0,c.width,c.height);
      out.push(c.toDataURL("image/png").split(",")[1]);
    }
    return out;
  })()`);
  for(const [i,item] of list.entries()) writeFileSync(item.file,Buffer.from(crops[i],"base64"));
  return missing;
}

// Fills in behind, the picture of the world, for every shot, and names the graphics card that drew
// it in world.renderer. Returns what is not like in the game.
export async function drawWorlds(shots,{root,uploads,work,browser}) {
  const three=await library(),lacking=new Set();
  const url=path=>pathToFileURL(path).href;
  const runIn=async (worldPage,uiPage,keepOpen)=>{
    const cacheDir=keepOpen ? join(browser.work,"signs") : null;
    for(const what of await signs(uiPage,shots.map(s=>s.world),{root,uploads,work,cacheDir})) lacking.add(what);
    if(!keepOpen || !worldPage.started) {
      const file=join(keepOpen ? browser.work : work,"world.html");
      if(!existsSync(file)) writeFileSync(file,`<!doctype html><meta charset="utf-8"><style>*{margin:0}</style>
<script type="importmap">{"imports":{"three":"${url(join(three,"build","three.module.js"))}"}}</script>
<script type="module" src="${url(join(here,"world.js"))}"></script>`);
      await worldPage.open(file,{width:800,height:600});
      if(!await worldPage.evaluate("!!window.world")) throw Error("The browser could not start three.js.");
      worldPage.started=true;
    }
    const folders={assets:url(assets)+"/",local:url(join(root,".cache"))+"/"};
    const renderer=await worldPage.evaluate(`world.start(${JSON.stringify(folders)})`);
    for(const [i,shot] of shots.entries()) {
      const {w,h}=shot.screen;
      const {picture,hidden,missing}=await worldPage.evaluate(`world.show(${JSON.stringify(shot.world)},${w},${h})`);
      const out=join(work,`world${i}.png`);
      writeFileSync(out,Buffer.from(picture,"base64"));
      shot.behind=url(out);
      shot.world.renderer=renderer;
      shot.labels=shot.world.labels.filter((_,i)=>!hidden.includes(i));
      for(const what of [...missing,...Object.values(shot.world.missing)]) lacking.add(what);
      for(const [j,node] of [shot.tree,...shot.labels.flatMap(l=>l.tree ?? [])].flatMap(windows).entries()) {
        const [w,h]=node.shows.size.map(v=>Math.round(v*2));
        if(w<2 || h<2) continue;
        const {picture,missing}=await worldPage.evaluate(`world.portrait(${JSON.stringify(node.shows)},${w},${h})`),out=join(work,`window${i}-${j}.png`);
        writeFileSync(out,Buffer.from(picture,"base64"));
        node.picture=url(out);
        for(const what of missing) lacking.add(what);
      }
    }
  };
  if(browser) {
    if(!browser.worldPage) browser.worldPage=await browser.page();
    if(!browser.uiPage) browser.uiPage=await browser.page();
    await runIn(browser.worldPage,browser.uiPage,true);
  } else {
    await browse({work,graphics:true},async page=>runIn(page,page,false));
  }
  return [...lacking];
}
