import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {fileURLToPath, pathToFileURL} from "node:url";
import test from "node:test";

const source = fileURLToPath(new URL("../", import.meta.url));

test("a teammate's clone and T3 worktrees share the five actions and game server", async t => {
  const temp = realpathSync.native(mkdtempSync(join(tmpdir(), "Simulator setup ")));
  t.after(() => rmSync(temp, {recursive:true, force:true}));
  const main = join(temp,"Game checkout");
  const work = join(temp,"Thread checkout");
  const git = (...args) => execFileSync("git", args, {cwd:temp, stdio:"pipe"});
  git("clone","--quiet","--no-local","--depth","1",source,main);
  git("-C",main,"worktree","add","--quiet","-b","feature/onboard",work,"HEAD");
  const setup = (cwd,current) => JSON.parse(execFileSync(process.execPath,
    ["tools/t3-setup.mjs", ...current ? ["--current"] : []],
    {cwd, encoding:"utf8", input:JSON.stringify(current), stdio:"pipe"}));

  const plan = setup(main);
  assert.deepEqual(setup(work),plan);
  assert.equal(plan.workspaceRoot,main);
  const {scripts, defaultThreadEnvMode, autoPull} = plan.t3_project_update;
  assert.equal(defaultThreadEnvMode, "worktree");
  assert.equal(autoPull, false);
  assert.deepEqual(scripts.map(s => s.id), [
    "sim-check-setup","sim-open-local","sim-open-main","sim-open-branch","sim-serve",
  ]);
  for (const action of scripts) {
    assert.equal(action.runOnWorktreeCreate,false);
    const file = action.command.match(/-File (tools\\[\w-]+\.ps1)/)[1];
    assert.ok(existsSync(join(work,...file.split("\\"))));
  }
  assert.equal(scripts.at(-1).stopOnSettle,true);
  assert.deepEqual(plan.t3_mcp_server_update.map(s => s.name),["roblox-game","roblox-studio"]);
  const {command,args} = plan.t3_mcp_server_update[0].server;
  assert.deepEqual(args,[join(main,"tools","render-mcp.mjs")]);
  const input = [
    {id:1,method:"initialize",params:{protocolVersion:"2025-06-18",capabilities:{},clientInfo:{name:"ci",version:"1"}}},
    {method:"notifications/initialized"},
    {id:2,method:"tools/list"},
  ].map(m => JSON.stringify({jsonrpc:"2.0",...m})).join("\n")+"\n";
  const responses = execFileSync(command,args,{cwd:work,input,encoding:"utf8",timeout:30000})
    .trim().split("\n").map(line => JSON.parse(line));
  const result = id => responses.find(r => r.id===id).result;
  assert.deepEqual(result(2).tools.map(t => t.name),["render_game"]);

  const mine = {id:"personal",name:"Personal",command:"echo hello",icon:"debug",runOnWorktreeCreate:false};
  const imported = {...scripts[0],id:"local-import"};
  const project = {id:"teammate",workspaceRoot:main,scripts:[mine, imported]};
  const partial = setup(work,{project,serverNames:["Roblox_Studio"]});
  assert.equal(partial.t3_project_update.projectId,project.id);
  assert.deepEqual(partial.t3_project_update.scripts,[mine,imported,...scripts.slice(1)]);
  assert.deepEqual(partial.t3_mcp_server_update,[{...plan.t3_mcp_server_update[0],projectId:project.id}]);

  const complete = setup(work,{
    project:{...project,...partial.t3_project_update},
    serverNames:["roblox-game"],toolNames:["list_roblox_studios"],
  });
  assert.equal(complete.t3_project_update,null);
  assert.deepEqual(complete.t3_mcp_server_update,[]);
  assert.throws(() => setup(work,{project:{...project,workspaceRoot:temp}}), /different checkout/);

  const studio = plan.t3_mcp_server_update[1].server;
  assert.equal(studio.args.at(-1),join(main,"tools","studio-mcp.cmd"));
  mkdirSync(join(temp,"Roblox"));
  writeFileSync(join(temp,"Roblox","mcp.bat"),"@echo Studio bridge ready\r\n");
  assert.equal(execFileSync(studio.command,studio.args,{
    cwd:temp,env:{...process.env,LOCALAPPDATA:temp},encoding:"utf8",
  }).trim(),"Studio bridge ready");

  const {configureProject} = await import(pathToFileURL(join(work,"tools","t3-setup.mjs")));
  const other = {id:"other",workspaceRoot:work,title:"Automatoes Simulator"};
  const saved = {...project,autoPull:true,defaultThreadEnvMode:"local"};
  const global = {Roblox_Studio:{enabled:true,command:"custom-studio"}};
  const local = {personal:{enabled:true,command:"mine"}};
  const writes = [];
  async function call(name,args) {
    if (name === "t3_project_list") {
      return args.cursor === 0 ? {projects:[other],nextCursor:1} : {projects:[saved],nextCursor:null};
    }
    if (name === "t3_mcp_servers_read" && !args.projectId) return {servers:global};
    assert.equal(args.projectId,project.id);
    if (name === "t3_project_read") return structuredClone(saved);
    if (name === "t3_mcp_servers_read") return {servers:structuredClone(local)};
    writes.push(name);
    if (name === "t3_project_update") Object.assign(saved,args);
    else if (name === "t3_mcp_server_update") local[args.name] = args.server;
    else assert.fail("Unexpected operation " + name);
  }
  const applied = await configureProject(call);
  assert.deepEqual(applied,{workspaceRoot:main,updatedProject:true,addedServers:["roblox-game"]});
  assert.deepEqual(saved.scripts,[mine,imported,...scripts.slice(1)]);
  assert.equal(saved.autoPull,true);
  assert.equal(saved.defaultThreadEnvMode,"worktree");
  assert.deepEqual(local["roblox-game"],{command,args});
  assert.equal(local.personal.command,"mine");
  assert.deepEqual(await configureProject(call),{workspaceRoot:main,updatedProject:false,addedServers:[]});
  assert.deepEqual(writes,["t3_project_update","t3_mcp_server_update"]);

  local["roblox-game"].enabled = false;
  await assert.rejects(configureProject(call), /disabled/);
  assert.equal(local["roblox-game"].enabled,false);
  delete local["roblox-game"];
  await assert.rejects(configureProject((name,args) => {
    if (name !== "t3_mcp_server_update") return call(name,args);
  }), /Missing roblox-game/);
  await assert.rejects(configureProject((name,args) => {
    if (name === "t3_mcp_server_update") return call(name,{...args,server:{command:"wrong"}});
    return call(name,args);
  }), /different launcher/);
  await assert.rejects(configureProject(async name => {
    assert.equal(name,"t3_project_list");
    return {projects:[project,{...project,id:"duplicate"}],nextCursor:null};
  }), /Multiple T3 projects/);
});
