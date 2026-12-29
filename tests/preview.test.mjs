import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {mkdir,mkdtemp,rm,writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {connectedPreviews,inspectPreview,reusePreview} from "../tools/preview.mjs";

async function fixture(t) {
  const dir=await mkdtemp(join(tmpdir(),"preview-"));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  return dir;
}

test("a matching editor must show the game contents and stay connected",async t=>{
  const dir=await fixture(t);
  const file=join(dir,"Main abcdef0 123456.rbxl");
  const editor={id:"first",mode:"Edit",file:"Main abcdef0 123456.rbxl",persistedToCloud:false};
  let active=[editor];
  const bridge={studios:async()=>active,text:async()=>"ready"};
  assert.equal((await inspectPreview(bridge,file)).studioId,"first");
  await writeFile(join(dir,"record.json"),JSON.stringify({file,source:"Main"}));
  assert.equal((await connectedPreviews(dir,active))[0].studioId,"first");
  assert.equal(await inspectPreview(bridge,join(dir,"other.rbxl")),null);
  active=[{...editor,persistedToCloud:true}];
  assert.equal(await inspectPreview(bridge,file),null);
  active=[editor,{...editor,id:"second"}];
  await assert.rejects(inspectPreview(bridge,file),/Multiple Studio/);
  active=[{...editor,mode:"Play"}];
  assert.equal((await inspectPreview(bridge,file)).ready,false);
  active=[editor];
  bridge.text=async()=>"waiting";
  assert.equal((await inspectPreview(bridge,file)).ready,false);
  bridge.text=async()=>{ active=[]; return "ready"; };
  assert.equal((await inspectPreview(bridge,file)).ready,false);
  assert.deepEqual(await connectedPreviews(dir,active),[]);
});

test("main, commit and PR share a verified revision within the same checkout",async t=>{
  const tree=await fixture(t);
  const dir=join(tree,".cache","game-open");
  await mkdir(dir,{recursive:true});
  const sha="a".repeat(40);
  const hash=createHash("sha256").update("place").digest("hex");
  async function save(source,fields={}) {
    const file=join(tree,source+".rbxl");
    const record={source,file,commit:sha,key:sha,hash,worktree:tree,...fields};
    await writeFile(file,"place");
    await writeFile(join(dir,source+"-"+sha+".json"),JSON.stringify(record));
    return {id:source,file,mode:"Edit",persistedToCloud:false};
  }
  const main=await save("Main",{mapSaved:"2026-01-02T03:04:05.000Z"});
  const pr=await save("PR 6");
  let active=[main,pr];
  let opens=0,closes=0;
  const open=async()=>{
    opens++;
    return {studios:async()=>active,text:async()=>"ready",close:()=>closes++};
  };
  const find=(source,key=sha)=>reusePreview(tree,source,sha,key,open);
  assert.equal((await find("PR 6")).studioId,pr.id);
  active=[main];
  for (const source of ["Commit","PR 6","PR 7"]) {
    const result=await find(source);
    assert.equal(result.source,source);
    assert.equal(result.openedAs,"Main");
    assert.equal(result.studioId,main.id);
    assert.equal(result.mapSaved,"2026-01-02T03:04:05.000Z");
    assert.equal(result.ready,true);
    assert.equal(result.reused,true);
  }
  assert.equal(await find("Local"),null);
  await writeFile(main.file,"changed");
  assert.equal(await find("Commit"),null);
  await rm(main.file);
  active=[pr];
  assert.equal((await find("Main")).studioId,pr.id);
  await save("PR 6",{worktree:join(tree,"other")});
  assert.equal(await find("Main"),null);
  await save("PR 6",{commit:"b".repeat(40)});
  assert.equal(await find("Main"),null);
  active=[await save("Local")];
  assert.equal(await find("Main"),null);
  assert.equal(await find("Local","other edits"),null);
  assert.equal((await find("Local")).studioId,"Local");
  assert.equal(opens,closes);
});
