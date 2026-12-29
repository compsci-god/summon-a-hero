// Plays the real game and draws it without Roblox Studio, for the render_game tool in render-mcp.mjs.
// Many can run at the same time. By hand:
//   node tools/see.mjs secret-gene --screen phone,upright --columns 2 --out seeds.png
import {execFile} from "node:child_process";
import {existsSync,mkdirSync,mkdtempSync,readFileSync,readdirSync,rmSync,statSync,writeFileSync} from "node:fs";
import {homedir,tmpdir} from "node:os";
import {basename,delimiter,dirname,join,resolve} from "node:path";
import {text} from "node:stream/consumers";
import {fileURLToPath} from "node:url";
import {parseArgs,promisify} from "node:util";
import {openBrowser} from "./see/browser.mjs";
import {openGroup,uploads} from "./group.mjs";
import {mapPlace,pull} from "./map.mjs";
import {fetch as fetchAssets} from "./see/assets.mjs";
import {draw} from "./see/draw.mjs";
import {drawWorlds,everything,needs} from "./see/world.mjs";

const run=promisify(execFile);
// A longer side is scaled down by the agent's own app. Everything a session has seen is sent again
// with every message, so a reply that is too big would end the session.
const longest=2000,replyBytes=4_000_000;

function flowFiles(root,work,{flows,press,look,around=1,time,code}) {
  const folder=join(root,"tests","flows");
  const saved=existsSync(folder) ? readdirSync(folder).filter(f=>f.endsWith(".luau")).map(f=>basename(f,".luau")) : [];
  const files=(flows ?? (press || look || code ? [] : ["screens"])).map(name=>{
    const file=[resolve(root,name),join(folder,name+".luau")].find(f=>f.endsWith(".luau") && existsSync(f));
    if(!file) throw Error("No flow "+name+". Saved flows: "+saved.join(", "));
    return file;
  });
  const write=(name,source)=>{
    const file=join(work,name+".luau");
    writeFileSync(file,source);
    files.push(file);
  };
  const clock=time===undefined ? [] : [`t.time(${time})`,"t.wait(1)"];
  if(look) write("look",["return function(t)","t.stock()",...clock,...look.flatMap(what=>{
    const points=what.match(/-?\d+(\.\d+)?/g),said=JSON.stringify(what);
    if(/^[-\d., >]+$/.test(what) && points?.length===6) {
      return [`t.look(Vector3.new(${points.slice(0,3)}),Vector3.new(${points.slice(3)}))`,`t.see(${said})`];
    }
    return Array.from({length:around},(_,i)=>Math.round(i*360/around)).flatMap(a=>[`t.look(${said},${a})`,`t.see(${JSON.stringify(what+(a ? " from "+a : ""))})`]);
  }),"end"].join("\n"));
  if(press) write("press",["return function(t)","t.stock()",...clock,
    ...press.flatMap(name=>[`t.press(${JSON.stringify(name)})`,`t.see(${JSON.stringify(name)})`]),"end"].join("\n"));
  if(code) write("code",/^\s*(--.*\n\s*)*return\b/.test(code) ? code : `return function(t)\n${code}\nend`);
  return files;
}

// Where each picture is on the page and how sharp it gets.
async function clips(page,shots,layout,{zoom,each}) {
  const name=shot=>[shot.flow,shot.screen.name.replaceAll(" ","-")];
  const step=shot=>`${shot.step}. ${shot.title}, ${shot.screen.name}`;
  if(zoom===undefined) return (each ? layout.screens.map((box,i)=>({box,of:[shots[i]]})) : layout.groups)
    .map(({box,of})=>({box,sharp:1,shows:of.map(step),name:[...name(of[0]),...each ? [of[0].step] : []].join("-")}));
  const found=await page.evaluate(`(${(name=>[...document.querySelectorAll(".screen")].map(screen=>{
    const edge=screen.getBoundingClientRect(),all=[...screen.querySelectorAll("[title]")];
    const box=e=>{
      const r=e.getBoundingClientRect(),gap=12;
      const x=Math.max(edge.left,r.left-gap),y=Math.max(edge.top,r.top-gap);
      const width=Math.min(edge.right,r.right+gap)-x,height=Math.min(edge.bottom,r.bottom+gap)-y;
      return r.width && r.height && width>0 && height>0 ? {x,y,width,height} : null;
    };
    const hit=all.find(e=>e.title===name && box(e)) ?? all.findLast(e=>e.textContent.trim()===name && box(e));
    return hit ? box(hit) : null;
  })).toString()})(${JSON.stringify(zoom)})`);
  const hits=found.flatMap((box,i)=>box ? [{box,sharp:Math.max(1,Math.min(4,1400/Math.max(box.width,box.height))),
    shows:[step(shots[i])],name:[...name(shots[i]),shots[i].step].join("-")}] : []);
  if(!hits.length) throw Error(`Nothing called "${zoom}" is on ${shots.map(step).join(" or ")}.`);
  return hits;
}

// Fetches what this PC lacks from the shared place. Without refresh, only when a window shows it.
async function collect(wanted,launch) {
  if(!wanted.mesh.length && !wanted.image.length) return {};
  const group=await openGroup(undefined,{shared:true,launch});
  if(!group) return {};
  try { return await fetchAssets(group,wanted); } finally { group.close(); }
}

export async function see(root,options={}) {
  const began=Date.now(),{screens=["desktop"],only,columns,refresh}=options;
  const show=options.show ?? (options.look && !options.press && !options.flows && !options.code ? "world" : "game");
  const work=mkdtempSync(join(tmpdir(),"see-"));
  try {
    const files=flowFiles(root,work,options),data=join(work,"shots.json");
    // The flow runs on the code in root, also when this copy of the tool is from another checkout.
    const lune=async args=>(await run("lune",["run",...args],{
      cwd:root,windowsHide:true,maxBuffer:1e8,env:{...process.env,PATH:join(homedir(),".rokit","bin")+delimiter+process.env.PATH},
    })).stdout;
    const world={};
    const hasFarm=existsSync(join(root,"src","shared","Families.luau"));
    if(refresh && hasFarm) await pull({launch:true});
    const map=show==="windows" || !hasFarm ? null : mapPlace();
    // A new code-only checkout has no local meshes. Only the dedicated stand
    // preview needs to start Blender. Other flows can use the existing cache.
    const pedestals=join(root,"tools","pedestals.mjs");
    if(map && files.some(file=>basename(file)==="trophy-stands.luau") && existsSync(pedestals)
      && !existsSync(join(root,".cache","trophies","TrophyPedestal3.mesh"))) {
      await run(process.execPath,[pedestals],{cwd:root,windowsHide:true}).catch(error=>{
        world.hint="Could not build the local trophy meshes. "+error.message;
      });
    }
    // The garden's own meshes are not in the shared map. This only starts Blender when they changed.
    const courtyard=join(root,"tools","courtyard.mjs");
    if(map && existsSync(courtyard)) {
      await run(process.execPath,[courtyard],{cwd:root,windowsHide:true,maxBuffer:1e8}).catch(error=>{
        world.hint="Gardens show plain blocks, because their meshes could not be made. "
          +(/^\w*Error: .*$/m.exec(error.message)?.[0] ?? error.message);
      });
    }
    const growing=join(root,"tools","growing.mjs");
    if(map && files.some(file=>basename(file)==="growing.luau") && existsSync(growing)
      && !existsSync(join(root,".cache","trophies","GrowingVines.json"))) {
      await run(process.execPath,[growing],{cwd:root,windowsHide:true}).catch(error=>{
        world.hint="Could not build the local meshes around growing tomatoes. "+error.message;
      });
    }
    if(refresh && map) world.unread=await collect(await everything(root,map.file,lune),true);
    const targetPlay=join(root,"tools","see","play.luau");
    const playScript=existsSync(targetPlay) ? targetPlay : fileURLToPath(new URL("./see/play.luau",import.meta.url));
    await lune([playScript,data,screens.join(","),map?.file ?? "-",options.features?.join(",") ?? "-",...files]);
    const played=JSON.parse(readFileSync(data,"utf8"));
    // Lune writes an empty list as an empty object.
    played.shots=Object.values(played.shots);
    const failed=Object.values(played.failed),skipped=Object.values(played.skipped);
    if(map && failed.length) world.hint="mode:\"ui\" plays without the 3D world.";
    const shots=played.shots.filter(s=>!only || s.title.toLowerCase().includes(only.toLowerCase()));
    const report={
      steps:played.shots.map(s=>({flow:s.flow,step:s.step,title:s.title,screen:s.screen.name,buttons:Object.values(s.buttons)})),
      ...failed.length ? {failed} : {},...skipped.length ? {skipped} : {},
    };
    if(!shots.length) {
      if(played.shots.length) report.failed=[...failed,`No step's title contains "${only}".`];
      return {report,images:[]};
    }
    const lacking=[];
    const hasScenes=shots.some(s=>Boolean(s.world));
    const drawWorld=show!=="windows" && Boolean(map || hasScenes);
    let ownBrowser=null;
    const activeBrowser=async ()=>{
      if(options.browser) return options.browser;
      if(!ownBrowser) ownBrowser=await openBrowser({work,graphics:drawWorld});
      return ownBrowser;
    };
    try {
      if(drawWorld) {
        // Before the world is drawn, so nothing is fetched or drawn for windows that will not show.
        if(show==="world") for(const shot of shots) shot.tree={children:[]};
        await collect(needs(shots),false).catch(error=>world.unread={reason:error.message});
        lacking.push(...await drawWorlds(shots,{root,uploads,work,browser:await activeBrowser()}));
        if(map && lacking.some(s=>/^(mesh|image) /.test(s))) world.hint="Run node tools/map.mjs to refresh cached models and images.";
        if(map) Object.assign(world,{mapSaved:map.saved,...map.missing.length ? {notInMap:map.missing} : {}});
        if(show==="world") for(const shot of shots) shot.labels=shot.labels.filter(l=>!l.prompt);
      } else if(show!=="windows") world.hint="Only the windows are drawn, because this PC has no copy of the map. Run node tools/map.mjs to save one.";
      if(Object.keys(world.unread ?? {}).length===0) delete world.unread;
      if(Object.keys(world).length) report.world=world;
      const {page:html,missing,...layout}=draw(shots,{root,uploads,columns,longest});
      missing.unshift(...lacking);
      const file=join(work,"page.html");
      writeFileSync(file,html);
      const parent=join(root,".cache","see");
      mkdirSync(parent,{recursive:true});
      for(const old of readdirSync(parent)) {
        if(!old.startsWith("see-")) continue;
        const path=join(parent,old);
        try { if(Date.now()-statSync(path).mtimeMs>864e5) rmSync(path,{recursive:true,force:true}); } catch {}
      }
      const folder=mkdtempSync(join(parent,"see-")),images=[],unseen=[];
      report.pictures=[];
      const browser=await activeBrowser();
      if(!browser.uiPage) browser.uiPage=await browser.page();
      const page=browser.uiPage;
      await page.open(file,layout);
      await page.evaluate("ready");
      let size=0;
      for(const {box,sharp,shows,name} of await clips(page,shots,layout,options)) {
        const out=join(folder,name+".png");
        const scale=Math.min(sharp,longest/Math.max(box.width,box.height));
        const full=await page.photo({...box,scale:sharp});
        writeFileSync(out,full);
        // Once one picture is over the limit, so is every later one.
        if(size<=replyBytes) {
          const small=await page.photo({...box,scale},"jpeg");
          size+=small.length*4/3;
          if(size<=replyBytes) images.push(small.toString("base64"));
        }
        if(size>replyBytes) unseen.push(out);
        report.pictures.push({file:out,shows,...scale<1 ? {shownAt:Math.round(scale*100)+"%"} : {}});
      }
      if(options.out) writeFileSync(options.out,await page.photo({x:0,y:0,width:layout.width,height:layout.height,scale:1}));
      if(unseen.length) report.notInReply={files:unseen,why:"The pictures in one reply stop at 4 MB. Open these files, or pick fewer steps with only."};
      if(missing.length) report.notLikeInGame=missing;
      report.seconds=+((Date.now()-began)/1000).toFixed(1);
      return {report,images};
    } finally {
      if(ownBrowser) await ownBrowser.close();
    }
  } finally {
    rmSync(work,{recursive:true,force:true,maxRetries:20,retryDelay:150});
  }
}

if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  const {values,positionals}=parseArgs({allowPositionals:true,options:{
    json:{type:"boolean"},help:{type:"boolean"},show:{type:"string"},screen:{type:"string"},columns:{type:"string"},out:{type:"string"},
  }});
  if(values.help) {
    console.log("Usage: node tools/see.mjs [flows...] [--show windows|world|game] [--screen list] [--columns n] [--out file.png] [--json]");
  } else if(values.json) {
    const {root,...options}=JSON.parse(await text(process.stdin));
    console.log(JSON.stringify(await see(root,options).catch(error=>({error:error.message}))));
  } else {
    const out=values.out && resolve(values.out);
    if(out) mkdirSync(dirname(out),{recursive:true});
    const {report}=await see(fileURLToPath(new URL("../",import.meta.url)),{
      show:values.show ?? "windows",flows:positionals.length ? positionals.map(f=>f.endsWith(".luau") ? resolve(f) : f) : undefined,
      screens:values.screen?.split(","),columns:values.columns && Number(values.columns),out,
    });
    console.log(JSON.stringify(out ? {...report,out} : report,null,2));
    if(report.failed || (report.skipped?.length && !report.pictures?.length)) process.exitCode=1;
  }
}
