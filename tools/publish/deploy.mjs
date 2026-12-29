// Puts tools/publish/worker.js online and points this repo at it. Run it again after a change.
//   node tools/publish/deploy.mjs <file with the Cloudflare token> <file with the runner token>
import {execFileSync} from "node:child_process";
import {randomBytes} from "node:crypto";
import {readFileSync} from "node:fs";

const [cloudflare,runner]=process.argv.slice(2).map(file=>readFileSync(file,"utf8").trim());
const secret=randomBytes(32).toString("hex");
async function call(method,path,body) {
  const answer=await fetch("https://api.cloudflare.com/client/v4"+path,{method,body:body instanceof FormData || !body ? body : JSON.stringify(body),
    headers:{authorization:"Bearer "+cloudflare,...body instanceof FormData ? {} : {"content-type":"application/json"}}});
  const {success,errors,result}=await answer.json();
  if(!success) throw Error(`Cloudflare refused ${method} ${path}: ${JSON.stringify(errors)}`);
  return result;
}

const workers=`/accounts/${(await call("GET","/zones?name=automatoes.dev"))[0].account.id}/workers`;
const form=new FormData();
form.append("metadata",new Blob([JSON.stringify({main_module:"worker.js",compatibility_date:"2026-10-01",bindings:[
  {type:"secret_text",name:"RUNNER_TOKEN",text:runner},{type:"secret_text",name:"HOOK_SECRET",text:secret},
]})],{type:"application/json"}));
form.append("worker.js",new Blob([readFileSync(new URL("./worker.js",import.meta.url))],{type:"application/javascript+module"}),"worker.js");
await call("PUT",workers+"/scripts/game-publish",form);
await call("POST",workers+"/scripts/game-publish/subdomain",{enabled:true,previews_enabled:false});
const url=`https://game-publish.${(await call("GET",workers+"/subdomain")).subdomain}.workers.dev/`;

const gh=(path,method,body)=>JSON.parse(execFileSync("gh",["api","repos/{owner}/{repo}/hooks"+path,"-X",method,...body ? ["--input","-"] : []],
  {input:body && JSON.stringify(body),encoding:"utf8",windowsHide:true}));
const old=gh("","GET").find(hook=>hook.config.url===url);
gh(old ? "/"+old.id : "",old ? "PATCH" : "POST",{active:true,events:["push"],config:{url,content_type:"json",secret}});
console.log("GitHub calls the worker on every push");
