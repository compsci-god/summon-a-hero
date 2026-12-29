import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {realpathSync} from "node:fs";
import {mkdir,mkdtemp,realpath,rm,writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join,resolve} from "node:path";
import test from "node:test";
import {createWorktreeCache,loadProjects,project,selectGame} from "../tools/game-projects.mjs";
import {renderAsset} from "../tools/asset-preview.mjs";

async function fixture(t) {
  const dir=await realpath(await mkdtemp(join(tmpdir(),"Game preview ")));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  return dir;
}

test("a shared process follows a registered worktree and never guesses between games",async t=>{
  const dir=await fixture(t);
  const git=(cwd,...args)=>execFileSync("git",args,{cwd,stdio:"pipe"});
  const projects=[];
  for(const [name,folder] of [["Automatoes Simulator","sim"],["Automatoes Tower Defense","td"]]) {
    const root=join(dir,folder);
    await mkdir(root);
    git(root,"init","-b","main");
    await writeFile(join(root,"default.project.json"),JSON.stringify({name}));
    await mkdir(join(root,"tools"));
    await writeFile(join(root,"tools","workflow-status.mjs"),
      'export function status(){return {file:import.meta.url}}');
    git(root,"add","default.project.json","tools");
    git(root,"-c","user.name=CI","-c","user.email=ci@example.org","commit","-m","Initial");
    git(root,"worktree","add","--detach",join(dir,"thread",folder),"HEAD");
    projects.push(project(root));
  }
  const sim=join(dir,"thread","sim"),td=join(dir,"thread","td");
  await mkdir(join(sim,"src"));
  assert.equal(selectGame(projects,undefined,join(sim,"src")).root,sim);
  assert.equal(selectGame(projects,"tower-defense",sim).root,td);
  assert.equal(selectGame(projects,"Automatoes Simulator",dir).root,projects[0].root);
  assert.equal(selectGame(projects,undefined,dir,td).root,td);
  assert.throws(()=>selectGame(projects,"simulator",dir,td),/worktree/);
  assert.throws(()=>selectGame(projects,"unknown",dir),/Available games/);
  const gone=join(dir,"deleted");
  assert.throws(()=>loadProjects([gone]),/No game folder could be read/);
  const partial=loadProjects([projects[0].root,gone]);
  assert.equal(partial.projects.length,1);
  assert.equal(partial.unavailable[0].root,gone);
  await writeFile(join(dir,"default.project.json"),JSON.stringify({name:"Automatoes Simulator"}));
  assert.throws(()=>selectGame(projects,undefined,dir),/simulator, tower-defense/);
  await writeFile(join(sim,"default.project.json"),JSON.stringify({name:"Other"}));
  assert.throws(()=>selectGame(projects,undefined,sim),/does not match/);
});

test("render results and exports have separate paths, including parallel requests",async t=>{
  const root=await fixture(t);
  const file="character with spaces.blend";
  await writeFile(join(root,file),"source");
  const fake=async({dir,format,input,meshes})=>{
    assert.equal(input,join(root,file));
    assert.equal(meshes,"auto");
    await writeFile(join(dir,"preview.png"),Buffer.from("89504e470d0a1a0a","hex"));
    await writeFile(join(dir,"report.json"),'{"meshCount":3}');
    if(format) await writeFile(join(dir,"model."+format),"export");
  };
  const [a,b]=await Promise.all([renderAsset(root,{file},fake),renderAsset(root,{file,export:"fbx"},fake)]);
  assert.notEqual(a.report.image,b.report.image);
  assert.equal(a.report.output,undefined);
  assert.equal(a.image.mimeType,"image/png");
  assert.equal(b.report.meshCount,3);
  assert.match(b.report.output,/\.fbx$/);
  await assert.rejects(renderAsset(root,{file:a.report.image},fake),/\.blend/);
});

test("selectGame fast-paths exact project roots without enumerating worktrees",async t=>{
  const dir=await fixture(t);
  const simRoot=join(dir,"sim"),tdRoot=join(dir,"td");
  await mkdir(simRoot);
  await mkdir(tdRoot);
  await writeFile(join(simRoot,"default.project.json"),JSON.stringify({name:"Automatoes Simulator"}));
  await writeFile(join(tdRoot,"default.project.json"),JSON.stringify({name:"Automatoes Tower Defense"}));
  const sim=project(simRoot),td=project(tdRoot);
  let calls=0;
  const trees=()=>{calls++; return [];};
  assert.equal(selectGame([sim,td],undefined,sim.root,undefined,true,trees).root,sim.root);
  assert.equal(selectGame([sim,td],undefined,dir,td.root,true,trees).root,td.root);
  assert.equal(selectGame([sim,td],"simulator",sim.root,undefined,true,trees).root,sim.root);
  assert.equal(calls,0);
  // Explicit mismatch against the selected game still checks worktrees and throws.
  assert.throws(()=>selectGame([sim,td],"simulator",dir,td.root,true,trees),/worktree/);
  assert.equal(calls,1);
  // Game name validation still runs on the exact-root fast path.
  await writeFile(join(sim.root,"default.project.json"),JSON.stringify({name:"Wrong"}));
  assert.throws(()=>selectGame([sim,td],undefined,sim.root,undefined,true,trees),/does not match/);
});

test("worktree cache reuses listings across calls and refreshes on changes or explicit misses",async t=>{
  const dir=await fixture(t);
  const git=(cwd,...args)=>execFileSync("git",args,{cwd,stdio:"pipe"});
  const simRoot=join(dir,"sim");
  await mkdir(simRoot);
  git(simRoot,"init","-b","main");
  await writeFile(join(simRoot,"default.project.json"),JSON.stringify({name:"Automatoes Simulator"}));
  git(simRoot,"add","default.project.json");
  git(simRoot,"-c","user.name=CI","-c","user.email=ci@example.org","commit","-m","Initial");
  const wt1=join(dir,"wt1"),wt2=join(dir,"wt2"),wt1Moved=join(dir,"wt1-moved");
  git(simRoot,"worktree","add","--detach",wt1,"HEAD");
  await mkdir(join(wt1,"src"));
  const sim=project(simRoot);

  let calls=0;
  const list=root=>{
    calls++;
    const out=execFileSync("git",["worktree","list","--porcelain","-z"],{cwd:root,encoding:"utf8"});
    return out.split("\0").filter(f=>f.startsWith("worktree ")).flatMap(f=>{
      try {return [realpathSync.native(resolve(f.slice(9)))];}
      catch(error) {if(error.code==="ENOENT") return []; throw error;}
    });
  };
  const cache=createWorktreeCache(list);

  // First lookup populates the cache; repeated lookups and linked worktree lookups reuse it.
  assert.equal(selectGame([sim],undefined,wt1,undefined,true,cache).root,wt1);
  assert.equal(calls,1);
  assert.equal(selectGame([sim],undefined,join(wt1,"src"),undefined,true,cache).root,wt1);
  assert.equal(selectGame([project(wt1)],undefined,join(wt1,"src"),undefined,true,cache).root,wt1);
  assert.equal(calls,1);

  // Adding a worktree updates .git/worktrees and invalidates the cache.
  git(simRoot,"worktree","add","--detach",wt2,"HEAD");
  assert.equal(selectGame([sim],undefined,dir,wt2,true,cache).root,wt2);
  assert.equal(calls,2);
  assert.equal(selectGame([sim],undefined,wt2,undefined,true,cache).root,wt2);
  assert.equal(calls,2);

  // Moving a worktree updates .git/worktrees/<name>/gitdir and stays fresh.
  git(simRoot,"worktree","move",wt1,wt1Moved);
  assert.equal(selectGame([sim],undefined,dir,wt1Moved,true,cache).root,wt1Moved);
  assert.ok(calls>=3);

  // Removing a worktree invalidates the cache and rejects an unregistered folder at that path.
  const beforeRemove=calls;
  git(simRoot,"worktree","remove","--force",wt2);
  await mkdir(wt2);
  assert.throws(()=>selectGame([sim],undefined,dir,wt2,true,cache),/worktree/);
  assert.ok(calls>=beforeRemove+1);

  // Even without a .git/worktrees change, an explicit miss refreshes once before throwing.
  let dynamic=[sim.root];
  let dynCalls=0;
  const dynCache=createWorktreeCache(()=>{dynCalls++; return dynamic;});
  await mkdir(join(sim.root,"src"));
  assert.equal(selectGame([sim],undefined,join(sim.root,"src"),undefined,true,dynCache).root,sim.root);
  assert.equal(dynCalls,1);
  dynamic=[sim.root,wt1Moved];
  assert.equal(selectGame([sim],undefined,dir,wt1Moved,true,dynCache).root,wt1Moved);
  assert.equal(dynCalls,2);
  const unregistered=join(dir,"unregistered");
  await mkdir(unregistered);
  assert.throws(()=>selectGame([sim],undefined,dir,unregistered,true,dynCache),/worktree/);
  assert.equal(dynCalls,3);
});

test("selectGame memoizes worktree enumeration within a single call",async t=>{
  const dir=await fixture(t);
  const simRoot=join(dir,"sim"),tdRoot=join(dir,"td");
  const thread=join(dir,"thread"),simWt=join(thread,"sim"),tdWt=join(thread,"td");
  for(const [root,name] of [[simRoot,"Automatoes Simulator"],[tdRoot,"Automatoes Tower Defense"],
    [simWt,"Automatoes Simulator"],[tdWt,"Automatoes Tower Defense"]]) {
    await mkdir(root,{recursive:true});
    await writeFile(join(root,"default.project.json"),JSON.stringify({name}));
  }
  const sim=project(simRoot),td=project(tdRoot);
  const counts=new Map();
  const trees=root=>{
    counts.set(root,(counts.get(root)||0)+1);
    return root===sim.root ? [sim.root,simWt] : [td.root,tdWt];
  };
  assert.equal(selectGame([sim,td],"tower-defense",simWt,undefined,true,trees).root,tdWt);
  assert.equal(counts.get(sim.root),1);
  assert.equal(counts.get(td.root),1);
});
