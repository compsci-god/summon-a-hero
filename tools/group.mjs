// The Automatoes group on Roblox owns every model, so either teammate can load and replace it.
// The group keeps its assets restricted. In a local place file Studio loads them as the signed-in
// person, whose role therefore needs access to the group's development items.
import {execFileSync} from "node:child_process";
import {copyFileSync,existsSync,mkdirSync,readdirSync,readFileSync,statSync} from "node:fs";
import {basename,join} from "node:path";
import {setTimeout as delay} from "node:timers/promises";
import {connect,root} from "./studio-bridge.mjs";

function studioNeedsSignIn() {
  const dir=process.env.LOCALAPPDATA && join(process.env.LOCALAPPDATA,"Roblox","logs");
  if(!dir || !existsSync(dir)) return false;
  const latest=readdirSync(dir).filter(f=>/_Studio_/.test(f) && f.endsWith(".log"))
    .map(f=>({path:join(dir,f),mtime:statSync(join(dir,f)).mtimeMs})).sort((a,b)=>b.mtime-a.mtime)[0];
  if(!latest || Date.now()-latest.mtime>180000) return false;
  return /LoginDialog/i.test(readFileSync(latest.path,"utf8").slice(-32768));
}

export const group="976939411";
const place="87749426853974";
const universe="10791399709";
// Studio only sends files from a folder allowed in Assistant Settings > MCP Permissions.
export const uploads=process.env.ROBLOX_UPLOADS ?? "C:/Dev/roblox-uploads/AutomatoesSimulator";

export const DEFAULT_PACK_CONCURRENCY=4;
export const DEFAULT_PACK_TRIES=6;
export const DEFAULT_RETRY_MAX=5;
export const DEFAULT_RETRY_BASE_MS=500;
export const DEFAULT_RETRY_MAX_MS=15000;
export const DEFAULT_RETRY_MAX_AFTER_MS=60000;

const RETRYABLE_STATUSES=new Set([408,429,500,502,503,504]);
const MUTATION_RETRYABLE_STATUSES=new Set([429,503]);
const TRANSIENT_ERROR_RE=/\b(?:ECONNRESET|ETIMEDOUT|ECONNREFUSED|EAI_AGAIN|ENOTFOUND)\b|socket hang up|fetch failed|network|time(?:d\s*)?out|too many requests|rate\s*limit|throttl|service unavailable|internal server error|bad gateway|gateway timeout/i;
const MCP_TIMEOUT_RE=/\bMCP timeout\b/i;
const HTTP_DATE_RE=/^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun),?\s+\d{1,2}\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{4}\s+\d{2}:\d{2}:\d{2}\s+GMT$|^(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday),\s+\d{2}-(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)-\d{2}\s+\d{2}:\d{2}:\d{2}\s+GMT$|^(?:Mon|Tue|Wed|Thu|Fri|Sat|Sun)\s+(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}\s+\d{4}$/;
const LUAU_IDENT_RE=/^[A-Za-z_][A-Za-z0-9_]*$/;

function parsePositiveInt(value,fallback) {
  if(value==null || value==="") return fallback;
  const n=Number(value);
  return Number.isFinite(n) && n>=1 ? Math.floor(n) : fallback;
}

function parseNonNegativeInt(value,fallback) {
  if(value==null || value==="") return fallback;
  const n=Number(value);
  return Number.isFinite(n) && n>=0 ? Math.floor(n) : fallback;
}

function parseNonNegativeNumber(value,fallback) {
  if(value==null || value==="") return fallback;
  const n=Number(value);
  return Number.isFinite(n) && n>=0 ? n : fallback;
}

function escapeRegExp(text) {
  return text.replace(/[.*+?^${}()|[\]\\]/g,"\\$&");
}

function luauLongString(text) {
  let eq="==";
  while(text.includes("]"+eq+"]")) eq+="=";
  return `[${eq}[${text}]${eq}]`;
}

export function httpStatusFromMessage(message) {
  const text=String(message ?? "");
  const arrow=/->\s*(\d{3})\b/.exec(text);
  if(arrow) return Number(arrow[1]);
  const named=/\b(?:HTTP|status(?:\s+code)?)\s*[:=]?\s*(\d{3})\b/i.exec(text);
  return named ? Number(named[1]) : undefined;
}

// Parses an explicit Retry-After header value (delta-seconds or RFC 7231 HTTP-date).
export function parseRetryAfterHeader(value,now=Date.now()) {
  if(value==null) return undefined;
  const raw=String(value).trim();
  if(!raw) return undefined;
  if(/^\d+(?:\.\d+)?$/.test(raw)) return Math.round(Number(raw)*1000);
  if(HTTP_DATE_RE.test(raw)) {
    const parsed=Date.parse(raw);
    if(Number.isFinite(parsed)) return Math.max(0,parsed-now);
  }
  return undefined;
}

// Accepts a raw Retry-After value (delta-seconds or HTTP-date) or response text containing the header.
export function parseRetryAfter(input,now=Date.now()) {
  if(input==null) return undefined;
  const raw=String(input).trim();
  if(!raw) return undefined;
  const header=/(?:^|[\r\n{,]\s*["']?)retry-after["']?\s*[:=]\s*["']?([^"'\r\n},]+)["']?/i.exec(raw);
  if(header) return parseRetryAfterHeader(header[1],now);
  if(/[\r\n]/.test(raw)) return undefined;
  return parseRetryAfterHeader(raw,now);
}

export function isMcpTimeoutError(error) {
  return MCP_TIMEOUT_RE.test(String(error?.message ?? error));
}

export function isRetryableError(error,{allowNetwork=true,statuses}={}) {
  const status=Number.isInteger(error?.status) ? error.status
    : Number.isInteger(error?.statusCode) ? error.statusCode
    : httpStatusFromMessage(error?.message ?? error);
  if(status!=null) {
    if(statuses) return statuses.has(status);
    return RETRYABLE_STATUSES.has(status) || (status>=500 && status<=599);
  }
  if(!allowNetwork) return false;
  return TRANSIENT_ERROR_RE.test(String(error?.message ?? error));
}

export function computeBackoffMs(attempt,{
  baseDelayMs=DEFAULT_RETRY_BASE_MS,
  maxDelayMs=DEFAULT_RETRY_MAX_MS,
  maxRetryAfterMs=DEFAULT_RETRY_MAX_AFTER_MS,
  random=Math.random,
  retryAfterMs,
}={}) {
  if(retryAfterMs!=null && Number.isFinite(retryAfterMs) && retryAfterMs>=0) {
    return maxRetryAfterMs>0 ? Math.min(retryAfterMs,maxRetryAfterMs) : retryAfterMs;
  }
  const exp=Math.min(maxDelayMs,baseDelayMs*(2**Math.max(0,attempt-1)));
  // Equal jitter keeps at least half the backoff while breaking lockstep retries.
  return Math.round(exp*(0.5+random()*0.5));
}

export async function retryWithBackoff(fn,options={}) {
  const maxRetries=parseNonNegativeInt(options.maxRetries ?? process.env.AUTOMATOES_RETRY_MAX,DEFAULT_RETRY_MAX);
  const baseDelayMs=parseNonNegativeNumber(options.baseDelayMs ?? process.env.AUTOMATOES_RETRY_BASE_MS,DEFAULT_RETRY_BASE_MS);
  const maxDelayMs=parseNonNegativeNumber(options.maxDelayMs ?? process.env.AUTOMATOES_RETRY_MAX_MS,DEFAULT_RETRY_MAX_MS);
  const maxRetryAfterMs=parseNonNegativeNumber(options.maxRetryAfterMs ?? process.env.AUTOMATOES_RETRY_MAX_AFTER_MS,DEFAULT_RETRY_MAX_AFTER_MS);
  const sleep=options.sleep ?? delay;
  const random=options.random ?? Math.random;
  const shouldRetry=options.shouldRetry ?? isRetryableError;
  for(let attempt=0;;attempt++) {
    try {
      return await fn(attempt);
    } catch(error) {
      if(!shouldRetry(error,attempt)) throw error;
      if(attempt>=maxRetries) {
        const note=`Stopped retrying after ${maxRetries} retries (set AUTOMATOES_RETRY_MAX to adjust or 0 to disable).`;
        if(error instanceof Error) error.message=`${error.message}\n${note}`;
        else error=Error(`${String(error)}\n${note}`);
        throw error;
      }
      const retryAfterMs=error?.retryAfterMs ?? (
        error?.retryAfter!==undefined
          ? parseRetryAfterHeader(error.retryAfter)
          : parseRetryAfter(error?.message)
      );
      if(maxRetryAfterMs>0 && retryAfterMs!=null && Number.isFinite(retryAfterMs) && retryAfterMs>maxRetryAfterMs) {
        console.warn(`Capped Retry-After delay from ${retryAfterMs}ms to ${maxRetryAfterMs}ms (set AUTOMATOES_RETRY_MAX_AFTER_MS to adjust or 0 to disable).`);
      }
      const waitMs=computeBackoffMs(attempt+1,{baseDelayMs,maxDelayMs,maxRetryAfterMs,random,retryAfterMs});
      options.onRetry?.({
        attempt:attempt+1,
        delayMs:waitMs,
        status:error?.status ?? error?.statusCode ?? httpStatusFromMessage(error?.message ?? error),
        retryAfterMs,
        error,
      });
      if(waitMs>0) await sleep(waitMs);
    }
  }
}

export async function runPool(items,concurrency,worker) {
  const list=[...items];
  const results=new Array(list.length);
  if(!list.length) return results;
  const width=Math.min(parsePositiveInt(concurrency,1),list.length);
  let next=0;
  await Promise.all(Array.from({length:width},async()=>{
    while(true) {
      const index=next++;
      if(index>=list.length) break;
      results[index]=await worker(list[index],index);
    }
  }));
  return results;
}

// Uploads run with the rights of the open place, so they need a window with one of the group's places.
// shared accepts only the shared place itself. Without launch, no open window means no result.
export async function openGroup(studio,{shared=false,launch=true}={}) {
  const bridge=await connect();
  async function owned(id) {
    const creator=await bridge.text(id,"execute_luau",
      {datamodel_type:"Edit",code:"return game.CreatorType.Name..' '..game.CreatorId"},15000).catch(()=>"");
    return creator.trim()==="Group "+group;
  }
  async function find() {
    for(const s of await bridge.studios()) {
      if(shared ? String(s.placeId)===place : s.persistedToCloud && await owned(s.id)) return s.id;
    }
  }
  let opened;
  try {
    if(studio && !await owned(studio)) throw Error("That Studio window does not show a place of the Automatoes group.");
    let id=studio ?? await find();
    // A busy PC can leave an open window off the list for a moment.
    for(let i=0;i<3 && !id;i++) { await delay(700); id=await find(); }
    if(!id && !launch) { bridge.close(); return; }
    if(!id) {
      console.log("Opening the group's place in Roblox Studio");
      opened=Number(execFileSync("powershell",["-NoProfile","-ExecutionPolicy","Bypass","-Command",
        `$ErrorActionPreference='Stop'; . ./tools/studio-path.ps1; (Start-Process (Find-GameStudio) -PassThru `
        +`-ArgumentList '-task','EditPlace','-placeId','${place}','-universeId','${universe}').Id`],
        {cwd:root,windowsHide:true,encoding:"utf8",stdio:["ignore","pipe","inherit"]}));
      for(let i=0;i<40 && !id;i++) { await delay(3000); id=await find(); }
      if(!id) {
        const why=studioNeedsSignIn() ? "Roblox Studio opened on its sign-in dialog (LoginDialog). Sign in to Studio first." : "Your account needs edit access to it.";
        throw Error(`Studio did not open place ${place} within two minutes. ${why}`);
      }
    }
    return new Group(bridge,id,opened);
  } catch(error) {
    bridge.close();
    if(opened) try { process.kill(opened); } catch {}
    throw error;
  }
}

export class Group {
  constructor(bridge,studio,opened,retryOptions={}) {
    Object.assign(this,{bridge,studio,opened,known:{},longSeq:0,retryOptions});
  }
  // A window opened for the upload goes away again. Nothing in the place was changed.
  close() {
    this.bridge.close();
    if(this.opened) try { process.kill(this.opened); } catch {}
  }

  luau(code,timeout=120000) {
    return this.bridge.text(this.studio,"execute_luau",{datamodel_type:"Edit",code},timeout);
  }
  // Studio cuts an answer off at 100000 characters. code leaves a longer one in _G[name] and returns
  // its length. Each transfer gets its own _G key so concurrent callers never overwrite each other.
  async long(code,name) {
    let runCode=code, slot=name;
    if(typeof name==="string" && LUAU_IDENT_RE.test(name)) {
      const unique=`${name}_${++this.longSeq}_${Math.random().toString(36).slice(2,8)}`;
      const escaped=escapeRegExp(name);
      const dotRe=new RegExp(`\\b_G\\.${escaped}\\b`,"g");
      const bracketRe=new RegExp(`\\b_G\\s*\\[\\s*(["'])${escaped}\\1\\s*\\]`,"g");
      const rewritten=code.replace(dotRe,`_G.${unique}`).replace(bracketRe,`_G.${unique}`);
      if(rewritten!==code) { runCode=rewritten; slot=unique; }
    }
    let cleaned=false, started=false;
    try {
      const size=Number(await this.luau(runCode)),piece=90000;
      started=true;
      if(!size) throw Error("Studio returned nothing.");
      let text="";
      for(let from=1;from<=size;from+=piece) {
        text+=await this.luau(`local text = _G.${slot}
if text == nil then return "" end
if ${from+piece} > #text then _G.${slot} = nil end
return string.sub(text, ${from}, ${from+piece-1})`);
        if(from+piece>size) cleaned=true;
      }
      if(Buffer.byteLength(text)!==size) throw Error("Studio returned only part of its answer. Try again.");
      return text;
    } finally {
      if(!cleaned && (slot!==name || started)) {
        await this.luau(`_G.${slot} = nil`).catch(()=>{});
      }
    }
  }
  async read(code,timeout) { return JSON.parse(await this.luau(code,timeout)); }

  async cloud(method,endpoint,extra={}) {
    const upper=method.toUpperCase();
    const isRead=upper==="GET" || upper==="HEAD";
    return retryWithBackoff(async()=>{
      const text=await this.bridge.text(this.studio,"open_cloud_invoke",
        {method,endpoint,scopes:["asset:read","asset:write"],...extra},120000);
      if(!text.includes("-> 200")) {
        const error=Error(text.slice(0,600));
        const status=httpStatusFromMessage(text);
        if(status!=null) error.status=status;
        const retryAfterMs=parseRetryAfter(text);
        if(retryAfterMs!=null) error.retryAfterMs=retryAfterMs;
        throw error;
      }
      return JSON.parse(text.slice(text.indexOf("{")));
    },{
      ...this.retryOptions,
      shouldRetry:error=>isRetryableError(error,{
        allowNetwork:isRead,
        statuses:isRead ? undefined : MUTATION_RETRYABLE_STATUSES,
      }),
    });
  }

  // Uploads are permanent. Returns the asset ID once Roblox has processed the file.
  async send(file,type,name) {
    const folder=join(uploads,"Art");
    mkdirSync(folder,{recursive:true});
    const path=join(folder,basename(file));
    copyFileSync(file,path);
    let state;
    try {
      state=await this.cloud("POST","/assets/v1/assets",{
        body:JSON.stringify({request:{assetType:type,displayName:name,description:"Automatoes Simulator",
          creationContext:{creator:{groupId:group}}}}),
        files:[{name:"fileContent",path:path.replaceAll("\\","/")}],
      });
    } catch(error) {
      if(/-> 40[13]/.test(error.message)) error.message+=
        '\nYour role in the Automatoes group needs "Manage development items" and "Edit experiences".';
      throw error;
    }
    const id=state.operationId;
    for(let i=0;i<80 && !state.done;i++) { await delay(1500); state=await this.cloud("GET","/assets/v1/operations/"+id); }
    if(!state.done) throw Error(name+" is still processing as operation "+id);
    if(!state.response) throw Error(name+" was not accepted: "+JSON.stringify(state));
    const verdict=state.response.moderationResult?.moderationState;
    if(verdict!=="Approved") console.log(`${name} is ${verdict}. It shows up once Roblox approves it.`);
    return String(state.response.assetId);
  }

  // Asset ID to owner: {group:true} or {name:"account"} or {name:"nobody"} for an ID that does not exist.
  async owners(ids) {
    const found=this.known, all=[...new Set(ids)].filter(id=>!found[id]?.group);
    for(let i=0;i<all.length;i+=60) Object.assign(found,await this.read(`
local market = game:GetService("MarketplaceService")
local out, left = {}, 0
for _, id in {${all.slice(i,i+60).map(id=>`"${id}"`)}} do
  left += 1
  task.spawn(function()
    local ok, info
    for try = 1, 5 do
      ok, info = pcall(market.GetProductInfo, market, tonumber(id))
      if ok or string.find(tostring(info), "400") or string.find(tostring(info), "404") then break end
      task.wait(try)
    end
    out[id] = if ok
      then { name = info.Creator.Name, group = info.Creator.CreatorType == "Group" and info.Creator.CreatorTargetId == ${group} }
      else { name = "nobody", why = tostring(info) }
    left -= 1
  end)
  task.wait(0.03)
end
while left > 0 do task.wait(0.1) end
return game:GetService("HttpService"):JSONEncode(out)`));
    return found;
  }

  // Studio bakes a model's maps into one TexturePack. Without a stored one it does that again in
  // every freshly built place, runs into Roblox's rate limit and leaves models grey. A pack made
  // here belongs to the group. CoreGui is not part of the place, so nothing in it changes.
  // Rows: {name, mesh, maps:{ColorMap,NormalMap,RoughnessMap,MetalnessMap,glow}}. Returns name to ID.
  // Defaults: concurrency 4 (AUTOMATOES_PACK_CONCURRENCY, 1 for sequential), batchSize 12 when
  // concurrency > 1 or 1 when sequential (AUTOMATOES_PACK_BATCH_SIZE), maxTries 6 (AUTOMATOES_PACK_TRIES),
  // retry max 5 (AUTOMATOES_RETRY_MAX, 0 disables), base 500ms (AUTOMATOES_RETRY_BASE_MS),
  // max backoff 15000ms (AUTOMATOES_RETRY_MAX_MS). None of these have an upper hard cap.
  async packs(rows,options={}) {
    if(!rows.length) return {};
    const retryDefaults=this.retryOptions ?? {};
    const concurrency=parsePositiveInt(options.concurrency ?? process.env.AUTOMATOES_PACK_CONCURRENCY,DEFAULT_PACK_CONCURRENCY);
    const defaultBatch=concurrency===1 ? 1 : concurrency*3;
    const batchSize=parsePositiveInt(options.batchSize ?? process.env.AUTOMATOES_PACK_BATCH_SIZE,defaultBatch);
    const maxTries=parsePositiveInt(options.maxTries ?? process.env.AUTOMATOES_PACK_TRIES,DEFAULT_PACK_TRIES);
    const maxRetries=parseNonNegativeInt(options.maxRetries ?? retryDefaults.maxRetries ?? process.env.AUTOMATOES_RETRY_MAX,DEFAULT_RETRY_MAX);
    const baseDelayMs=parseNonNegativeNumber(options.baseDelayMs ?? retryDefaults.baseDelayMs ?? process.env.AUTOMATOES_RETRY_BASE_MS,DEFAULT_RETRY_BASE_MS);
    const maxDelayMs=parseNonNegativeNumber(options.maxDelayMs ?? retryDefaults.maxDelayMs ?? process.env.AUTOMATOES_RETRY_MAX_MS,DEFAULT_RETRY_MAX_MS);
    const maxRetryAfterMs=parseNonNegativeNumber(options.maxRetryAfterMs ?? retryDefaults.maxRetryAfterMs ?? process.env.AUTOMATOES_RETRY_MAX_AFTER_MS,DEFAULT_RETRY_MAX_AFTER_MS);
    const baseDelaySec=(baseDelayMs/1000).toString();
    const maxDelaySec=(maxDelayMs/1000).toString();

    const batches=[];
    for(let i=0;i<rows.length;i+=batchSize) batches.push(rows.slice(i,i+batchSize));
    const bridgeConcurrency=Math.max(1,Math.floor(concurrency/batchSize));
    const workerConcurrency=Math.min(concurrency,batchSize);

    const results=await runPool(batches,bridgeConcurrency,async batch=>{
      const timeout=options.timeout ?? Math.max(120000,Math.ceil(batch.length/Math.min(workerConcurrency,batch.length))*60000);
      const reply=await retryWithBackoff(()=>this.read(`
local assets, serial = game:GetService("AssetService"), game:GetService("SerializationService")
local market, http = game:GetService("MarketplaceService"), game:GetService("HttpService")
local packs, errors, checked = {}, {}, {}
local concurrency = ${Math.min(workerConcurrency,batch.length)}
local maxTries = ${maxTries}
local maxRetries = ${maxRetries}
local baseDelaySec = ${baseDelaySec}
local maxDelaySec = ${maxDelaySec}
local transientWords = {
  "too many requests", "rate limit", "throttl", "timeout", "timed out",
  "service unavailable", "bad gateway", "gateway timeout", "internal server error",
  "network", "connection",
}
local function isTransient(err)
  local msg = string.lower(tostring(err))
  if string.find(msg, "%f[%d]408%f[%D]") or string.find(msg, "%f[%d]429%f[%D]") or string.find(msg, "%f[%d]5%d%d%f[%D]") then
    return true
  end
  for _, word in transientWords do
    if string.find(msg, word, 1, true) then return true end
  end
  return false
end
local function backoffSeconds(attempt)
  local cap = math.min(maxDelaySec, baseDelaySec * (2 ^ math.max(0, attempt - 1)))
  return cap * (0.5 + math.random() * 0.5)
end
-- The saved form is compressed and can cut an ID short, so Roblox has to confirm what it is.
-- Transient lookup errors are retried and never cached as false so a baked pack is not discarded.
local function isPack(id)
  if checked[id] ~= nil then return checked[id] end
  for attempt = 1, maxRetries + 1 do
    local ok, info = pcall(market.GetProductInfo, market, tonumber(id))
    if ok then
      checked[id] = info.AssetTypeId == 63 and info.Creator.CreatorTargetId == ${group}
      return checked[id]
    end
    local msg = tostring(info)
    if string.find(msg, "%f[%d]400%f[%D]") or string.find(msg, "%f[%d]404%f[%D]") then
      checked[id] = false
      return false
    end
    if attempt <= maxRetries and isTransient(msg) then
      task.wait(backoffSeconds(attempt))
    else
      return false
    end
  end
  return false
end
local function bakeRow(row)
  local own = { [row.mesh] = true }
  local part
  for attempt = 1, maxRetries + 1 do
    local ok, result = pcall(assets.CreateMeshPartAsync, assets, Content.fromUri("rbxassetid://" .. row.mesh))
    if ok then
      part = result
      break
    end
    local msg = tostring(result)
    if attempt <= maxRetries and isTransient(msg) then
      task.wait(backoffSeconds(attempt))
    else
      error("CreateMeshPartAsync failed: " .. msg)
    end
  end
  local skin = Instance.new("SurfaceAppearance")
  for map, id in row.maps do
    own[id] = true
    if map == "glow" then
      skin.EmissiveMaskContent = Content.fromUri("rbxassetid://" .. id)
    else
      (skin :: any)[map] = "rbxassetid://" .. id
    end
  end
  part.Parent = game:GetService("CoreGui")
  local ok, err = pcall(function()
    -- A pack refused by the rate limit is not tried again by itself, so each try uses a new copy.
    for try = 1, maxTries do
      local copy = skin:Clone()
      copy.Parent = part
      for _ = 1, 6 do
        task.wait(0.4)
        local sok, saved = pcall(serial.SerializeInstancesAsync, serial, { copy })
        if sok then
          for id in string.gmatch(buffer.tostring(saved), "rbxassetid://(%d+)") do
            if not own[id] and isPack(id) then packs[row.name] = id end
          end
        end
        if packs[row.name] then break end
      end
      copy:Destroy()
      if packs[row.name] then break end
      if try < maxTries then task.wait(backoffSeconds(try)) end
    end
  end)
  skin:Destroy()
  part:Destroy()
  if not ok then error(err) end
end
local list = http:JSONDecode(${luauLongString(JSON.stringify(batch))})
local nextIndex, active = 1, 0
local workerCount = math.min(concurrency, #list)
if workerCount < 1 then workerCount = 1 end
for _ = 1, workerCount do
  active += 1
  task.spawn(function()
    while true do
      local i = nextIndex
      if i > #list then break end
      nextIndex += 1
      local row = list[i]
      local ok, err = pcall(bakeRow, row)
      if not ok then
        errors[row.name] = tostring(err)
      elseif not packs[row.name] then
        errors[row.name] = string.format(
          "Stopped after %d tries without a TexturePack (set AUTOMATOES_PACK_TRIES to adjust).",
          maxTries
        )
      end
    end
    active -= 1
  end)
end
while active > 0 do task.wait(0.05) end
return http:JSONEncode({ __packResult = true, packs = packs, errors = errors })`,timeout),{
        ...retryDefaults,
        maxRetries,
        baseDelayMs,
        maxDelayMs,
        maxRetryAfterMs,
        sleep:options.sleep ?? retryDefaults.sleep,
        random:options.random ?? retryDefaults.random,
        shouldRetry:options.shouldRetry ?? retryDefaults.shouldRetry ?? (error=>!isMcpTimeoutError(error) && isRetryableError(error)),
        onRetry:options.onRetry ?? retryDefaults.onRetry,
      });
      if(reply?.__packResult) {
        for(const [name,why] of Object.entries(reply.errors ?? {})) {
          console.warn(`TexturePack bake failed for ${name}: ${why}`);
        }
        return reply.packs ?? {};
      }
      return reply ?? {};
    });

    const found={};
    for(const part of results) Object.assign(found,part);
    const ordered={};
    for(const row of rows) {
      if(Object.hasOwn(found,row.name)) ordered[row.name]=found[row.name];
    }
    return ordered;
  }
}
