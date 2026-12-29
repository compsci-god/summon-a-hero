import {execFileSync} from "node:child_process";
import {readdirSync,readFileSync,realpathSync,statSync} from "node:fs";
import {basename,dirname,isAbsolute,join,relative,resolve,sep} from "node:path";

const canonical = path => realpathSync.native(resolve(path));
const equal = (a,b) => relative(a,b) === "";

function contains(root,path) {
  const suffix=relative(root,path);
  return !isAbsolute(suffix) && !suffix.startsWith(".."+sep) && suffix!=="..";
}

function title(root) {
  return JSON.parse(readFileSync(join(root,"default.project.json"),"utf8")).name;
}

export function project(root) {
  root=canonical(root);
  const name=title(root);
  if(typeof name!=="string" || !name.trim()) throw Error("Game name missing in "+root);
  const short=name.toLowerCase().replace(/^automatoes\s+/,"").replace(/[^a-z0-9]+/g,"-");
  return {root,name,short};
}

// One missing or broken folder must not take the other games down with it.
export function loadProjects(roots) {
  const projects=[],unavailable=[];
  for(const root of roots) {
    try { projects.push(project(root)); }
    catch(error) { unavailable.push({root,reason:error.message}); }
  }
  if(!projects.length) throw Error("No game folder could be read. "+unavailable.map(u=>u.root+": "+u.reason).join("; "));
  return {projects,unavailable};
}

const cacheLookup=Symbol("cacheLookup");

function gitCommonDir(root) {
  if(process.env.GIT_DIR || process.env.GIT_WORK_TREE || process.env.GIT_COMMON_DIR) return null;
  const dotGit=join(root,".git");
  let info;
  try {info=statSync(dotGit);}
  catch {return null;}
  let gitDir;
  if(info.isDirectory()) {
    gitDir=dotGit;
  } else if(info.isFile()) {
    let text;
    try {text=readFileSync(dotGit,"utf8");}
    catch {return null;}
    const match=text.match(/^gitdir: ([^\r\n]+)\r?$/m);
    if(!match) return null;
    gitDir=resolve(root,match[1]);
  } else {
    return null;
  }
  let common=gitDir;
  try {
    const rel=readFileSync(join(gitDir,"commondir"),"utf8").replace(/\r?\n$/,"");
    if(rel) common=resolve(gitDir,rel);
  } catch(error) {
    if(error.code!=="ENOENT") return null;
  }
  try {return canonical(common);}
  catch {return null;}
}

function worktreeStamp(commonDir) {
  const dir=join(commonDir,"worktrees");
  let dirStat;
  try {dirStat=statSync(dir);}
  catch(error) {
    if(error.code==="ENOENT") return "missing";
    return null;
  }
  let names;
  try {names=readdirSync(dir).sort();}
  catch {return null;}
  const parts=[`${dirStat.mtimeMs}\0${dirStat.ctimeMs}\0${names.length}`];
  for(const name of names) {
    try {
      const gitdir=statSync(join(dir,name,"gitdir"));
      parts.push(`${name}\0${gitdir.mtimeMs}\0${gitdir.size}`);
    } catch(error) {
      if(error.code==="ENOENT") parts.push(`${name}\0missing`);
      else return null;
    }
  }
  return parts.join("\0");
}

function listWorktrees(root) {
  const listing=execFileSync("git",["worktree","list","--porcelain","-z"],{
    cwd:root,windowsHide:true,encoding:"utf8",
  });
  return listing.split("\0").filter(field=>field.startsWith("worktree ")).flatMap(field=>{
    try {return [canonical(field.slice(9))];}
    catch(error) {if(error.code==="ENOENT") return []; throw error;}
  });
}

// Cache worktree enumeration per Git common directory using .git/worktrees metadata.
export function createWorktreeCache(list=listWorktrees) {
  const cache=new Map();
  const get=(root,refresh=false)=>{
    const common=gitCommonDir(root);
    if(!common) return {roots:list(root),fromCache:false};
    const stamp=worktreeStamp(common);
    if(stamp===null) return {roots:list(root),fromCache:false};
    const entry=cache.get(common);
    if(!refresh && entry && entry.stamp===stamp) return {roots:entry.roots,fromCache:true};
    let roots;
    try {roots=list(root);}
    catch(error) {
      cache.delete(common);
      throw error;
    }
    cache.set(common,{stamp,roots});
    return {roots,fromCache:false};
  };
  const trees=root=>get(root).roots;
  trees[cacheLookup]=get;
  return trees;
}

const registeredTrees=createWorktreeCache();

// Only registered repositories and their actual Git worktrees are eligible.
// A stray default.project.json in the caller's directory cannot select code.
// With complete false a game is missing from the list, so the only one left is not a safe default.
export function selectGame(projects,game,cwd,worktree,complete=true,trees=registeredTrees) {
  const available=projects.map(p=>p.short).join(", ");
  const named=game===undefined ? projects : projects.filter(p=>
    typeof game==="string" && [p.name.toLowerCase(),p.short].includes(game.trim().toLowerCase()));
  if(!named.length) throw Error("Unknown game. Available games: "+available);
  const context=canonical(cwd);
  const explicit=worktree ? canonical(worktree) : undefined;
  const finish=chosen=>{
    const root=chosen.selected || chosen.root;
    if(title(root)!==chosen.name) throw Error("Game name does not match the selected checkout: "+root);
    return {name:chosen.name,short:chosen.short,root};
  };
  const target=explicit || context;
  const direct=named.filter(p=>equal(p.root,target));
  if(direct.length===1) return finish({...direct[0],selected:direct[0].root});

  const memo=new Map();
  const fromCache=new Set();
  const lookup=(root,refresh=false)=>{
    if(!refresh && memo.has(root)) return memo.get(root);
    let roots;
    if(trees[cacheLookup]) {
      const result=trees[cacheLookup](root,refresh);
      roots=result.roots;
      if(result.fromCache) fromCache.add(root);
      else fromCache.delete(root);
    } else {
      roots=trees(root);
    }
    memo.set(root,roots);
    return roots;
  };
  const pick=refresh=>named.map(p=>{
    const roots=lookup(p.root,refresh && fromCache.has(p.root));
    if(explicit) return {...p,selected:roots.find(dir=>equal(dir,explicit))};
    const current=roots.filter(dir=>contains(dir,context)).sort((a,b)=>b.length-a.length)[0];
    if(current) return {...p,selected:current};
    // T3 puts a thread's chosen sibling checkouts beside one another.
    const sibling=game ? roots.find(dir=>!equal(dir,p.root) && equal(dirname(dir),dirname(context)) &&
      basename(dir)===basename(p.root) && projects.some(other=>other!==p &&
        lookup(other.root).some(path=>equal(path,context) && !equal(path,other.root)))) : undefined;
    return {...p,selected:sibling};
  });
  let choices=pick(false);
  let matches=choices.filter(p=>p.selected);
  if(explicit && !matches.length && fromCache.size) {
    choices=pick(true);
    matches=choices.filter(p=>p.selected);
  }
  if(explicit && !matches.length) throw Error("The requested worktree does not belong to the selected game. Available games: "+available);
  const chosen=matches.length===1 ? matches[0] : choices.length===1 && (complete || game!==undefined) ? choices[0] : null;
  if(!chosen) throw Error("Select a game. Available games: "+available);
  return finish(chosen);
}
