// Says who owns the asset IDs a branch adds to src: `node tools/owners.mjs <base commit>`.
// The other teammate cannot load or replace an asset on somebody's own account. This only reports,
// because uploading to the group again fixes it. tools\test.ps1 runs it on this PC, since Roblox
// turns many requests from GitHub's shared runners away. The map's models are not in Git and not covered.
import {execFileSync} from "node:child_process";
import {setTimeout as delay} from "node:timers/promises";
import {fileURLToPath} from "node:url";
import {group} from "./group.mjs";
import {root} from "./studio-bridge.mjs";

function find(cwd,commit) {
  try {
    return execFileSync("git",["grep",...commit ? [] : ["--untracked"],"-nowE","[0-9]{12,16}",...commit ? [commit] : [],"--","src"],{cwd,windowsHide:true,encoding:"utf8"})
      .trim().split("\n").map(line=>/^(?:[0-9a-f]{40}:)?(.+:\d+):(\d+)$/.exec(line)).filter(Boolean);
  } catch(error) { if(error.status===1) return []; throw error; }
}

// New asset IDs in the files on disk, committed or not, with the first line that uses each.
export function added(base,cwd=root) {
  const known=new Set(find(cwd,execFileSync("git",["rev-parse",base],{cwd,windowsHide:true,encoding:"utf8"}).trim()).map(m=>m[2]));
  const fresh=new Map();
  for(const [,where,id] of find(cwd)) if(!known.has(id) && !fresh.has(id)) fresh.set(id,where);
  return fresh;
}

export async function owners(ids,ask=fetch,pause=2000) {
  const outside=[],unanswered=[];
  for(const [id,where] of ids) {
    let reason;
    for(let attempt=1;attempt<=3;attempt++) {
      try {
        const reply=await ask(`https://economy.roblox.com/v2/assets/${id}/details`,{signal:AbortSignal.timeout(8000)});
        if(reply.status===400 || reply.status===404) { outside.push(`${where} ${id} does not exist`); reason=undefined; break; }
        if(reply.ok) {
          const {Creator:owner}=await reply.json();
          if(owner.CreatorType!=="Group" || String(owner.CreatorTargetId)!==group) outside.push(`${where} ${id} belongs to ${owner.Name}`);
          reason=undefined; break;
        }
        reason="HTTP "+reply.status;
      } catch(error) { reason=error.message; }
      if(attempt<3) await delay(attempt*pause);
    }
    if(reason) unanswered.push(`${where} ${id} (${reason})`);
  }
  return {outside,unanswered};
}

if(process.argv[1]===fileURLToPath(import.meta.url)) {
  const ids=added(process.argv[2] ?? "origin/main");
  const {outside,unanswered}=await owners(ids);
  if(outside.length) console.log("WARNING: Not in the Automatoes group, so the other teammate cannot load or replace it:\n  "+outside.join("\n  "));
  if(unanswered.length) console.log("Owner not checked, Roblox did not answer:\n  "+unanswered.join("\n  "));
  if(ids.size && !outside.length && !unanswered.length) console.log(`New assets: ${ids.size}, all in the Automatoes group`);
}
