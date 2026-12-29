import {existsSync,mkdtempSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createInterface} from "node:readline";
import {fileURLToPath} from "node:url";
import {parseArgs} from "node:util";
import {loadProjects,selectGame} from "./game-projects.mjs";
import {see} from "./see.mjs";
import {openBrowser} from "./see/browser.mjs";

const {values}=parseArgs({options:{project:{type:"string",multiple:true}}});
const {projects,unavailable}=loadProjects(values.project || [fileURLToPath(new URL("../",import.meta.url))]);
const title=projects.length===1 ? projects[0].name : "Automatoes RBLX";
const modes=["game","ui","world"];
const idleMs=120_000;

const renderTool={
  name:"render_game",
  description:"Runs the game headlessly without Roblox Studio and returns screenshots.",
  inputSchema:{
    type:"object",
    additionalProperties:false,
    properties:{
      worktree:{type:"string",description:"Absolute path to a checkout to render. Defaults to the current checkout."},
      script:{type:"string",description:"Luau code or path to a .luau file to run. Omit to render the default view."},
      screens:{type:"array",minItems:1,items:{type:"string"},default:["desktop"],description:"Viewport sizes as WxH or preset names."},
      mode:{type:"string",enum:modes,default:"game",description:"Layers to draw."},
    },
  },
};

function validate(args) {
  if (!args || typeof args!=="object" || Array.isArray(args)) return "Expected an object";
  const fields=renderTool.inputSchema.properties;
  for (const [key,value] of Object.entries(args)) {
    if (!Object.hasOwn(fields,key)) return "Unexpected argument: "+key;
    if ((key==="worktree" || key==="script") && typeof value!=="string") return key+" must be a string";
    if (key==="mode" && !modes.includes(value)) return "mode must be one of "+modes.join(", ");
    if (key==="screens" && (!Array.isArray(value) || !value.length || value.some(s=>typeof s!=="string" || !s.trim()))) {
      return "screens must be a non-empty list of strings";
    }
  }
  return null;
}

function isFlow(root,script) {
  if (/[\r\n]/.test(script)) return false;
  return script.endsWith(".luau") || existsSync(join(root,"tests","flows",script+".luau"));
}

// Keep one warm headless browser with Three.js and cached meshes/textures across calls,
// closing it automatically after idleMs of inactivity.
let warm=null,warmDir=null,idleTimer=null,queue=Promise.resolve();

async function closeWarm() {
  if (idleTimer) { clearTimeout(idleTimer); idleTimer=null; }
  const browser=warm,dir=warmDir;
  warm=null;
  warmDir=null;
  if (browser) await browser.close().catch(()=>{});
  if (dir) rmSync(dir,{recursive:true,force:true,maxRetries:20,retryDelay:150});
}

function touchIdle() {
  if (idleTimer) clearTimeout(idleTimer);
  idleTimer=setTimeout(()=>{ queue=queue.then(closeWarm); },idleMs);
  idleTimer.unref();
}

async function warmBrowser() {
  if (warm?.alive) return warm;
  await closeWarm();
  warmDir=mkdtempSync(join(tmpdir(),"render-mcp-"));
  warm=await openBrowser({work:warmDir,graphics:true,timeoutMs:0});
  return warm;
}

function renderGame(args) {
  const run=async ()=>{
    let target;
    try {
      target=selectGame(projects,undefined,process.cwd(),args.worktree,!unavailable.length);
    } catch (error) {
      for (const {root,reason} of unavailable) error.message+="\nUnavailable: "+root+" ("+reason+")";
      throw error;
    }
    const options={};
    if (args.screens) options.screens=args.screens;
    if (args.mode) options.show=args.mode==="ui" ? "windows" : args.mode;
    if (args.script!==undefined && args.script.trim()) {
      if (isFlow(target.root,args.script.trim())) options.flows=[args.script.trim()];
      else options.code=args.script;
    }
    const browser=await warmBrowser();
    try {
      const {report,images}=await see(target.root,{...options,browser});
      const body={game:target.name,...report,...unavailable.length ? {unavailable} : {}};
      return {
        content:[{type:"text",text:JSON.stringify(body)},...images.map(data=>({type:"image",mimeType:"image/jpeg",data}))],
        structuredContent:body,
      };
    } catch (error) {
      if (!warm?.alive) await closeWarm();
      throw error;
    } finally {
      // A failed render leaves the browser open too.
      if (warm?.alive) touchIdle();
    }
  };
  const next=queue.then(run,run);
  queue=next.catch(()=>{});
  return next;
}

function send(id,result,error) {
  console.log(JSON.stringify({jsonrpc:"2.0",id,result,error}));
}

async function handle(line) {
  let message;
  try { message=JSON.parse(line); }
  catch { return send(null,undefined,{code:-32700,message:"Parse error"}); }
  if (message?.jsonrpc!=="2.0" || typeof message.method!=="string") {
    return send(null,undefined,{code:-32600,message:"Invalid request"});
  }
  const {id,method,params}=message;
  if (id===undefined) return;
  const fail=(code,text)=>send(id,undefined,{code,message:text});
  switch (method) {
    case "initialize": {
      const versions=["2025-11-25","2025-06-18","2025-03-26","2024-11-05"];
      const protocolVersion=versions.includes(params?.protocolVersion) ? params.protocolVersion : versions[0];
      return send(id,{protocolVersion,capabilities:{tools:{}},serverInfo:{name:"roblox-game",title,version:"1.0.0"}});
    }
    case "ping": return send(id,{});
    case "tools/list": return send(id,{tools:[renderTool]});
    case "tools/call": {
      if (params?.name!==renderTool.name) return fail(-32602,"Unknown tool");
      const args=params.arguments===undefined ? {} : params.arguments;
      const problem=validate(args);
      if (problem) return fail(-32602,problem);
      try {
        return send(id,await renderGame(args));
      } catch (error) {
        return send(id,{isError:true,content:[{type:"text",text:[error.message,error.stdout].filter(Boolean).join("\n")}]});
      }
    }
    default: return fail(-32601,"Method not found");
  }
}

let inFlight=0,closingStdin=false;
const rl=createInterface({input:process.stdin});
rl.on("line",line=>{
  inFlight++;
  handle(line).finally(()=>{
    inFlight--;
    if (closingStdin && inFlight===0) closeWarm().finally(()=>process.exit(0));
  });
});
rl.on("close",()=>{
  closingStdin=true;
  if (inFlight===0) closeWarm().finally(()=>process.exit(0));
});
process.on("SIGINT",()=>{ closeWarm().finally(()=>process.exit(0)); });
process.on("SIGTERM",()=>{ closeWarm().finally(()=>process.exit(0)); });
