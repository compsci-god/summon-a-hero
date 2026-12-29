// The map lives in the shared Roblox place, not in Git. Each PC keeps one copy of it for previews.
//   node tools/map.mjs                          Save the current map. Opens the shared place in Studio
//                                               when no window shows it, and closes that window again.
//   node tools/map.mjs add code.rbxl out.rbxl   Put the map around a code-only place. Saves the current
//                                               map first when a Studio window already shows it.
//   node tools/map.mjs place                    Name the saved map as a place file, for tools\test.ps1.
// Reading changes nothing in the shared place. It includes edits there that nobody has saved yet.
// Terrain and chat settings are not copied. `missing` names everything else that could not be.
import {execFileSync} from "node:child_process";
import {existsSync,mkdirSync,readFileSync,renameSync,rmSync,statSync,writeFileSync} from "node:fs";
import {homedir} from "node:os";
import {delimiter,dirname,join} from "node:path";
import {fileURLToPath} from "node:url";
import {openGroup,uploads} from "./group.mjs";

function replaceFile(next,dest) {
  for(let i=0;;i++) {
    try { renameSync(next,dest); return; }
    catch(error) {
      if(!/EPERM|EACCES|EBUSY/.test(error.code ?? "") || i>=8) { try { rmSync(next,{force:true}); } catch {} throw error; }
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,40*(i+1));
    }
  }
}


export const saved=process.env.ROBLOX_MAP ?? join(uploads,"Map","map.json");
const here=dirname(fileURLToPath(import.meta.url));

// Luau that returns the map of the place it runs in, as text.
export const read=`
local http, reflection = game:GetService("HttpService"), game:GetService("ReflectionService")
local serializer, encoding = game:GetService("SerializationService"), game:GetService("EncodingService")
local paths = {
  { "Workspace" }, { "Lighting" }, { "ReplicatedStorage" }, { "ReplicatedFirst" }, { "ServerStorage" },
  { "ServerScriptService" }, { "StarterPlayer" }, { "StarterPlayer", "StarterPlayerScripts" },
  { "StarterPlayer", "StarterCharacterScripts" }, { "StarterGui" }, { "StarterPack" }, { "SoundService" },
  { "MaterialService" }, { "Teams" }, { "Players" },
}
local fixed = { Camera = true, Terrain = true, StarterPlayerScripts = true, StarterCharacterScripts = true, Player = true }
local function encode(value)
  local kind = typeof(value)
  if kind == "EnumItem" then return { kind = kind, enum = tostring(value.EnumType), value = value.Name } end
  if kind == "Color3" then return { kind = kind, value = { value.R, value.G, value.B } } end
  if kind == "Vector3" then return { kind = kind, value = { value.X, value.Y, value.Z } } end
  if kind == "number" or kind == "string" or kind == "boolean" then return { kind = kind, value = value } end
  return nil
end
local containers, roots, missing = {}, {}, {}
for _, path in paths do
  local from = game:GetService(path[1])
  if path[2] then from = from:FindFirstChildOfClass(path[2]) end
  if not from then continue end
  local where = table.concat(path, ".")
  local entry = { path = path, roots = {}, properties = {}, attributes = {} }
  for _, property in reflection:GetPropertiesOfClass(from.ClassName) do
    local name = property.Name
    if not property.Serialized or name == "Name" then continue end
    local known, changed = pcall(from.IsPropertyModified, from, name)
    if known and not changed then continue end
    local ok, value = pcall(function() return (from :: any)[name] end)
    if ok and (value == nil or typeof(value) == "Instance") then continue end
    local packed = if ok then encode(value) else nil
    if packed then entry.properties[name] = packed elseif known then table.insert(missing, where .. "." .. name) end
  end
  for name, value in from:GetAttributes() do
    -- Studio keeps notes of its own here and refuses them from anyone else.
    if string.sub(name, 1, 3) == "RBX" then continue end
    local packed = encode(value)
    if packed then entry.attributes[name] = packed else table.insert(missing, where .. " attribute " .. name) end
  end
  for _, child in from:GetChildren() do
    if fixed[child.ClassName] then continue end
    if not child.Archivable then table.insert(missing, child:GetFullName()) continue end
    table.insert(entry.roots, { name = child.Name, class = child.ClassName })
    table.insert(roots, child)
  end
  table.insert(containers, entry)
end
if workspace.Terrain:CountCells() > 0 then table.insert(missing, "Workspace.Terrain") end
assert(workspace:FindFirstChild("Orchard"), "The shared place shows no Orchard. It may still be loading.")
local model = serializer:SerializeInstancesAsync(roots)
return http:JSONEncode({
  containers = containers, missing = missing,
  model = buffer.tostring(encoding:Base64Encode(model)),
})`;

// Returns undefined when no window shows the shared place and launch is off.
export async function pull({launch=false}={}) {
  const group=await openGroup(undefined,{shared:true,launch});
  if(!group) return;
  try {
    return save(await group.long(`_G.savedMap = (function()${read}\nend)()\nreturn tostring(#_G.savedMap)`,"savedMap"));
  } finally { group.close(); }
}

// Keeps what `read` returned as this PC's copy.
export function save(text) {
  const map={saved:new Date().toISOString(),...JSON.parse(text)};
  mkdirSync(dirname(saved),{recursive:true});
  const next=saved+"."+process.pid+"-"+Math.random().toString(36).slice(2);
  writeFileSync(next,JSON.stringify(map));
  replaceFile(next,saved);
  return map;
}

// Puts the saved map around a code-only place, or makes a place of it alone.
function build(code,out) {
  const env={...process.env,PATH:join(homedir(),".rokit","bin")+delimiter+process.env.PATH};
  return JSON.parse(execFileSync("lune",["run",join(here,"map.luau"),code,saved,out],
    {encoding:"utf8",windowsHide:true,env}).trim().split("\n").at(-1));
}

// This PC's copy of the map as a place file, or null without one.
export function mapPlace() {
  if(!existsSync(saved)) return null;
  const file=saved.replace(/\.json$/,"")+".rbxl";
  if(!existsSync(file) || statSync(file).mtimeMs<statSync(saved).mtimeMs) {
    const next=file+"."+process.pid+"-"+Math.random().toString(36).slice(2);
    build("-",next);
    replaceFile(next,file);
  }
  const {saved:at,missing}=JSON.parse(readFileSync(saved,"utf8"));
  return {file,saved:at,missing};
}

export async function add(code,out) {
  let live,reason;
  try { live=await pull(); }
  catch(error) { reason="The open shared place could not be read: "+error.message; }
  if(!live && !existsSync(saved)) {
    throw Error((reason ? reason+" " : "")+"This PC has no copy of the map yet. `node tools/map.mjs` saves one. "
      +"It opens the shared place in Studio for about a minute and closes it again.");
  }
  const map=live ?? JSON.parse(readFileSync(saved,"utf8"));
  const result=build(code,out);
  if(result.own) return {from:"this revision"};
  const missing=[...map.missing,...result.skipped ?? []];
  return {from:live ? "the open shared place" : "the copy on this PC",saved:map.saved,
    ...missing.length ? {missing} : {},...reason ? {reason} : {}};
}

if(process.argv[1]===fileURLToPath(import.meta.url)) {
  const [action,code,out]=process.argv.slice(2);
  try {
    if(action==="add" && code && out) console.log(JSON.stringify(await add(code,out)));
    else if(action==="place") console.log(JSON.stringify(mapPlace()));
    else if(action) throw Error("Usage: node tools/map.mjs [add code.rbxl out.rbxl | place]");
    else {
      const map=await pull({launch:true});
      console.log("Saved the map to "+saved);
      if(map.missing.length) console.log("Not copied: "+map.missing.join(", "));
    }
  } catch(error) { console.error(error.message); process.exit(1); }
}
