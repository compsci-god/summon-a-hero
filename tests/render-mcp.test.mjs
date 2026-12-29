import assert from "node:assert/strict";
import {execFileSync,spawn} from "node:child_process";
import {readFile} from "node:fs/promises";
import {join} from "node:path";
import test from "node:test";
import {nulMessages} from "../tools/see/browser.mjs";
import {root} from "../tools/studio-bridge.mjs";

test("the project MCP launchers expose only render_game and validate arguments",async ()=>{
  const launcher=async file=>JSON.parse(await readFile(join(root,file),"utf8")).mcpServers["roblox-game"];
  const server=await launcher(".mcp.json");
  assert.deepEqual(server,await launcher(".agents/plugins/roblox-blender/mcp_config.json"));
  const requests=[
    {id:1,method:"initialize",params:{protocolVersion:"2025-06-18",capabilities:{},clientInfo:{name:"ci",version:"1"}}},
    {method:"notifications/initialized"},
    {id:2,method:"tools/list"},
    {id:3,method:"ping"},
    {id:4,method:"tools/call",params:{name:"unknown"}},
    {id:5,method:"tools/call",params:{name:"render_game",arguments:{unexpected:true}}},
    {id:6,method:"tools/call",params:{name:"render_game",arguments:{mode:"bad"}}},
    {id:7,method:"tools/call",params:{name:"render_game",arguments:{screens:[]}}},
    {id:8,method:"tools/call",params:{name:"render_game",arguments:{screens:"desktop"}}},
    {id:9,method:"tools/call",params:{name:"render_game",arguments:{script:42}}},
  ];
  const input=requests.map(r=>JSON.stringify({jsonrpc:"2.0",...r})+"\n").join("");
  const stdout=execFileSync(server.command,server.args,{cwd:root,input,encoding:"utf8",timeout:20000});
  const lines=stdout.trim().split("\n").map(line=>JSON.parse(line));
  assert.equal(lines.length,requests.length-1);
  const reply=id=>lines.find(r=>r.id===id);
  assert.equal(reply(1).result.protocolVersion,"2025-06-18");
  assert.equal(reply(1).result.serverInfo.name,"roblox-game");
  assert.deepEqual(reply(2).result.tools.map(t=>t.name),["render_game"]);
  const [tool]=reply(2).result.tools;
  assert.equal(tool.inputSchema.additionalProperties,false);
  assert.deepEqual(Object.keys(tool.inputSchema.properties),["worktree","script","screens","mode"]);
  assert.deepEqual(reply(3).result,{});
  for (const id of [4,5,6,7,8,9]) assert.equal(reply(id).error.code,-32602);
});

test("browser pipe messages survive any split into chunks",()=>{
  const sent=[{id:1,text:"tomato \u{1F345} \u00e4"},{id:2},{id:3,data:"x".repeat(3_000_000)}];
  const bytes=Buffer.from(sent.map(m=>JSON.stringify(m)+"\0").join(""));
  // One byte at a time splits every multi-byte character and leaves each NUL on its own.
  const head=bytes.indexOf(0,bytes.indexOf(0)+1)+1;
  for (const size of [1,7,65536,bytes.length]) {
    const got=[],read=nulMessages(m=>got.push(m));
    const part=size<65536 ? bytes.subarray(0,head) : bytes;
    for (let at=0;at<part.length;at+=size) read(part.subarray(at,at+size));
    assert.deepEqual(got,size<65536 ? sent.slice(0,2) : sent);
  }
});

test("a failed render still closes the warm browser when idle",{timeout:20000},async t=>{
  // Stand-ins for the renderer and the browser, and an idle wait cut short.
  const preload=`
    import {registerHooks} from "node:module";
    const stubs={
      "./see.mjs":"export async function see() { throw Error('render failed'); }",
      "./see/browser.mjs":"export async function openBrowser() { return {alive:true,async close() { process.stderr.write('closed'); }}; }",
    };
    registerHooks({resolve(specifier,context,next) {
      if (!context.parentURL?.endsWith("/tools/render-mcp.mjs") || !Object.hasOwn(stubs,specifier)) return next(specifier,context);
      return {shortCircuit:true,url:"data:text/javascript,"+encodeURIComponent(stubs[specifier])};
    }});
    const wait=globalThis.setTimeout;
    globalThis.setTimeout=(run,ms,...rest)=>wait(run,ms===120000 ? 10 : ms,...rest);
  `;
  const server=spawn(process.execPath,["--import","data:text/javascript,"+encodeURIComponent(preload),"tools/render-mcp.mjs"],{cwd:root});
  t.after(()=>server.kill());
  let out="",err="";
  server.stdout.setEncoding("utf8").on("data",text=>out+=text);
  const closed=new Promise((done,fail)=>{
    server.stderr.setEncoding("utf8").on("data",text=>{ err+=text; if (err.includes("closed")) done(); });
    server.once("close",()=>fail(Error("The server exited before closing the browser. "+err)));
  });
  server.stdin.write(JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/call",params:{name:"render_game",arguments:{}}})+"\n");
  // Stdin stays open, so only the idle timer can close the browser.
  await closed;
  assert.match(out,/render failed/);
});
