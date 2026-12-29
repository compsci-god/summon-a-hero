// Brings main to the shared places on Roblox and publishes it. tools/publish/worker.js starts this on
// GitHub after every merge. The key is in ROBLOX_KEY.
import {execFileSync} from "node:child_process";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {fileURLToPath} from "node:url";
import {Cloud} from "./publish/cloud.mjs";

const root=fileURLToPath(new URL("../",import.meta.url));
const clock=performance.now();

// These lines are public, everything else a run prints is not.
function report(line) {
  line=`${Math.round((performance.now()-clock)/1000)}s ${line}`.replace(/\d{9,}/g,"").replace(/[^\w./:=,+\- %()]/g," ");
  console.log("report "+line.slice(0,150));
}

function script(name) {
  const code=execFileSync("lune",["run","tools/publish/code.luau",name],{cwd:root,encoding:"utf8",maxBuffer:64*1024*1024});
  let level="=";
  while(code.includes(`]${level}]`)) level+="=";
  return `local http = game:GetService("HttpService")\nlocal sync = (function()\n${readFileSync(join(root,"tools/publish/sync.luau"),"utf8")}\nend)()\n`
    +`return http:JSONEncode(sync(http:JSONDecode([${level}[${code}]${level}])))`;
}

let stage="the map";
try {
  const [garden,town]=["87749426853974","92101267384183"].map(id=>new Cloud(process.env.ROBLOX_KEY.trim(),"10791399709",id));
  // The other tests ran before the merge. Only the garden as it is on Roblox right now is new, so an
  // edit there that breaks the game stops here.
  process.env.ROBLOX_MAP=join(root,".cache","map.json");
  const map=await import("./map.mjs");
  // The town only has to be up by the time the tests are through.
  const [live]=await Promise.all([garden.run(map.read),town.run("return '1'")]);
  map.save(JSON.stringify(live));
  map.mapPlace();
  report("map read");
  stage="the tests";
  execFileSync("lune",["run","tests/inGarden.luau"],{cwd:root,stdio:"inherit"});
  execFileSync("rojo",["build","default.project.json","-o","build.rbxl"],{cwd:root,stdio:"inherit"});
  report("tests passed");
  stage="publishing";
  await Promise.all(Object.entries({garden,town}).map(async([name,place])=>{
    const {version,changes}=await place.publish(script(name));
    console.log([name,...changes].join("\n"));
    report(`${name} version ${version}, ${changes.length} changes`);
  }));
} catch(error) {
  console.error(error);
  report(`stopped at ${stage}, ${stage==="the tests" ? "run node tools/map.mjs and tools\\test.ps1" : error.message}`);
  process.exitCode=1;
}
