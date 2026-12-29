import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFile,readdir,writeFile,mkdir} from "node:fs/promises";
import {basename,join,relative,resolve} from "node:path";
import {setTimeout as delay} from "node:timers/promises";
import {fileURLToPath} from "node:url";
import {connect} from "./studio-bridge.mjs";

const probe = `
local shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
if game.PlaceId == 0 and game.GameId == 0 and workspace:FindFirstChild("Orchard")
    and shared and shared:FindFirstChild("Project")
    and game:GetService("ServerScriptService"):FindFirstChild("Server")
    and game:GetService("StarterPlayer").StarterPlayerScripts:FindFirstChild("Client") then return "ready" end
return "waiting"`;

export function match(studios,file) {
  const found=studios.filter(s=>s.file && !s.placeId && !s.universeId && s.persistedToCloud===false &&
    (s.file===file || s.file===basename(file)));
  if(found.length>1) throw Error("Multiple Studio windows match "+file+". Close the duplicate and retry.");
  return found[0];
}

export async function inspectPreview(bridge,file) {
  const editor=match(await bridge.studios(),file);
  if(!editor) return null;
  if(editor.mode!=="Edit") return {state:"already open",studioId:editor.id,mode:editor.mode,ready:false,
    reason:"Return this preview to Edit mode to confirm its contents."};
  const result=await bridge.text(editor.id,"execute_luau",{datamodel_type:"Edit",code:probe},8000);
  if(result.trim()!=="ready" || match(await bridge.studios(),file)?.id!==editor.id) {
    return {state:"unconfirmed",ready:false,reason:"The editor has not presented this game's expected contents."};
  }
  return {state:"ready",ready:true,studioId:editor.id,mode:editor.mode};
}

export async function fingerprint(cwd) {
  const files=execFileSync("git",["ls-files","-z","--cached","--others","--exclude-standard","--",
    "src","tools","default.project.json","rokit.toml"],{cwd,windowsHide:true,encoding:"utf8"});
  const hash=createHash("sha256");
  for(const name of files.split("\0").filter(Boolean).sort()) {
    hash.update(name).update("\0");
    try { hash.update(createHash("sha256").update(await readFile(join(cwd,name))).digest()); }
    catch(error) { if(error.code!=="ENOENT") throw error; hash.update("deleted"); }
  }
  return hash.digest("hex");
}

async function previewNames(dir) {
  try { return (await readdir(dir)).filter(n=>n.endsWith(".json")); }
  catch(error) { if(error.code==="ENOENT") return []; throw error; }
}

export async function connectedPreviews(dir,studios) {
  const previews=[];
  for(const name of await previewNames(dir)) {
    const record=JSON.parse(await readFile(join(dir,name),"utf8"));
    const editor=match(studios,record.file);
    if(editor) previews.push({...record,studioId:editor.id,mode:editor.mode});
  }
  return previews;
}

async function fileHash(file) {
  return createHash("sha256").update(await readFile(file)).digest("hex");
}

export async function reusePreview(root,source,commit,key,open=connect) {
  const dir=join(root,".cache","game-open");
  const suffix="-"+commit+".json";
  const exact=source+suffix;
  const revision=/^(Main|Commit|PR [1-9]\d*)$/;
  const candidates=[exact];
  if(revision.test(source)) {
    for(const name of await previewNames(dir)) {
      if(name!==exact && name.endsWith(suffix) && revision.test(name.slice(0,-suffix.length))) candidates.push(name);
    }
  }
  let bridge;
  try {
    for(const name of candidates) {
      let record;
      try {
        record=JSON.parse(await readFile(join(dir,name),"utf8"));
        if(record.source+suffix!==name || record.commit!==commit || record.key!==key ||
            !record.worktree || relative(root,record.worktree)!=="") continue;
        if(await fileHash(record.file)!==record.hash) continue;
      } catch(error) {
        if(error.code==="ENOENT") continue;
        throw error;
      }
      bridge??=await open();
      const found=await inspectPreview(bridge,record.file);
      if(found) return {...record,source,...(name===exact?{}:{openedAs:record.source}),...found,reused:true};
    }
    return null;
  } finally { bridge?.close(); }
}

async function lookup([action,source,commit,key,file,expected,mapSaved]) {
  const dir=join(process.cwd(),".cache","game-open");
  const index=join(dir,source+"-"+commit+".json");
  if(action==="fingerprint") return fingerprint(process.cwd());
  if(action==="reuse") return reusePreview(process.cwd(),source,commit,key);
  const digest=await fileHash(file);
  if(digest!==expected.toLowerCase()) throw Error("Preview changed on disk. Prepare the version again.");
  const record={source,commit,key,file,hash:digest,worktree:process.cwd()};
  if(mapSaved!=="own") record.mapSaved=mapSaved;
  if(key.endsWith(":local-art")) record.art="Studio only, local meshes and color textures. Use -StudioArt Cloud for full Roblox materials or publishing.";
  if(action==="wait") {
    await mkdir(dir,{recursive:true});
    await writeFile(index,JSON.stringify(record));
  }
  const wait=Number(process.env.ROBLOX_PREVIEW_WAIT_MS || 90000);
  const deadline=Date.now()+wait;
  const bridge=await connect();
  try {
    let reason="Studio did not report this local file.";
    do {
      try {
        const found=await inspectPreview(bridge,file);
        if(found && found.state!=="unconfirmed") return {...record,...found,reused:false};
        if(found) reason=found.reason;
      } catch(error) {
        reason=error.message;
      }
      if(Date.now()>=deadline) break;
      await delay(700);
    } while(true);
    return {...record,state:"unconfirmed",ready:false,
      reason:reason+" Wait budget "+wait+" ms. Check Studio MCP or set ROBLOX_PREVIEW_WAIT_MS and retry."};
  } finally { bridge.close(); }
}

if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  try { console.log(JSON.stringify(await lookup(process.argv.slice(2)))); }
  catch(error) { console.log(JSON.stringify({state:"unconfirmed",ready:false,reason:error.message})); }
}
