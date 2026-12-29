import assert from "node:assert/strict";
import {createHmac} from "node:crypto";
import {createServer} from "node:http";
import test from "node:test";
import worker from "../tools/publish/worker.js";

const sha="a".repeat(40);
async function send(push,{secret="secret",status=204}={}) {
  const body=JSON.stringify(push),jobs=[],real=globalThis.fetch;
  globalThis.fetch=async(url,{headers,body})=>{ jobs.push({url,key:headers.authorization,...JSON.parse(body)}); return new Response(null,{status}); };
  try {
    const answer=await worker.fetch(new Request("https://worker.test/",{method:"POST",body,headers:{
      "x-hub-signature-256":"sha256="+createHmac("sha256",secret).update(body).digest("hex")}}),{HOOK_SECRET:"secret",RUNNER_TOKEN:"token"});
    return {status:answer.status,jobs};
  } finally { globalThis.fetch=real; }
}
const main={ref:"refs/heads/main",after:sha};

test("only a signed push to main starts the job",async()=>{
  const {status,jobs}=await send(main);
  assert.equal(status,200);
  assert.deepEqual(jobs.map(({url,...job})=>job),[{key:"Bearer token",ref:"main",inputs:{revision:sha}}]);
  for(const other of [{...main,ref:"refs/heads/other"},{...main,deleted:true},{zen:"a ping"}]) assert.deepEqual(await send(other),{status:200,jobs:[]});
  assert.deepEqual(await send(main,{secret:"guess"}),{status:401,jobs:[]});
  assert.equal((await send(main,{status:403})).status,502);
});

test("publishing waits for the new version and leaves unchanged code alone",async t=>{
  // Roblox as far as publishing uses it. The Team Create server first has to be started.
  let version=3,lag=0,late=2,asked=0,restarted=0,changes=[];
  const server=createServer((request,response)=>{
    const say=(value,status=200)=>response.writeHead(status).end(JSON.stringify(value));
    const {url,method,headers}=request;
    assert.equal(headers["x-api-key"],"key");
    if(url.includes("/history")) return say({placeVersions:[{version:lag-->0 ? version-1 : version}]});
    if(url.endsWith(":restartServers")) { restarted++; return say({}); }
    if(url.endsWith("/game-servers")) return method==="GET" ? say({gameServers:[]}) : say({path:"x/game-servers/job"},201);
    if(url.endsWith("/game-servers/job/tasks")) {
      if(asked++===0) return say({},404);
      if(changes.length) { version++; lag=late; }
      return say({path:"x/tasks/run"},201);
    }
    if(url.endsWith("/job/tasks/run")) return say({state:"COMPLETE",output:{results:[JSON.stringify(JSON.stringify(changes))]}});
    say({url},400);
  });
  await new Promise(done=>server.listen(0,"127.0.0.1",done));
  t.after(()=>server.close());
  process.env.ROBLOX_CLOUD="http://127.0.0.1:"+server.address().port;
  process.env.ROBLOX_CLOUD_PAUSE="1";
  const {Cloud}=await import("../tools/publish/cloud.mjs");
  const place=new Cloud("key","1","2");
  assert.deepEqual(await place.publish("code"),{version:3,changes:[]});
  assert.equal(restarted,0);
  changes=["changed Shared.Rules"];
  assert.deepEqual(await place.publish("code"),{version:4,changes});
  assert.equal(restarted,1);
  // A place that never shows the new version did not reach anyone.
  late=Infinity;
  await assert.rejects(place.publish("code"),/still get version 4/);
  assert.equal(restarted,1);
});
