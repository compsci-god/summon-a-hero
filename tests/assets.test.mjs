import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdirSync,mkdtempSync,rmSync,writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import test from "node:test";
import {group} from "../tools/group.mjs";
import {added,owners} from "../tools/owners.mjs";

test("only asset IDs that a branch adds are looked up",t=>{
  const dir=mkdtempSync(join(tmpdir(),"owners-"));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const git=(...args)=>execFileSync("git",args,{cwd:dir,encoding:"utf8"});
  const save=(name,text)=>writeFileSync(join(dir,"src",name),text);
  mkdirSync(join(dir,"src"));
  git("init","-q");
  save("Old.luau",'return "rbxassetid://111111111111111"\n');
  git("add",".");
  git("-c","user.name=CI","-c","user.email=ci@example.org","commit","-qm","Old");
  assert.equal(added("HEAD",dir).size,0);
  save("Old.luau",'local old = "rbxassetid://111111111111111"\nlocal new = "222222222222222"\nreturn 12345\n');
  save("Untracked.luau",'return { "rbxassetid://333333333333333", "222222222222222" }\n');
  assert.deepEqual([...added("HEAD",dir)],[["222222222222222","src/Old.luau:2"],["333333333333333","src/Untracked.luau:1"]]);
});

test("assets outside the group are named, and so are lookups Roblox did not answer",async()=>{
  const owner=(type,id,name)=>({ok:true,status:200,json:async()=>({Creator:{CreatorType:type,CreatorTargetId:id,Name:name}})});
  let busy=0;
  const answers={
    1:()=>owner("Group",Number(group),"Automatoes"),
    2:()=>owner("User",Number(group),"SomePlayer"),
    3:()=>owner("Group",5,"Other group"),
    4:()=>({ok:false,status:404}),
    5:()=>({ok:false,status:429}),
    6:()=>busy++ ? owner("Group",Number(group),"Automatoes") : {ok:false,status:429},
    7:()=>{ throw Error("offline"); },
  };
  const ask=async url=>answers[/assets\/(\d+)\//.exec(url)[1]]();
  const result=await owners(Object.keys(answers).map(id=>[id,"here:"+id]),ask,1);
  assert.deepEqual(result.outside,["here:2 2 belongs to SomePlayer","here:3 3 belongs to Other group","here:4 4 does not exist"]);
  assert.deepEqual(result.unanswered,["here:5 5 (HTTP 429)","here:7 7 (offline)"]);
});
