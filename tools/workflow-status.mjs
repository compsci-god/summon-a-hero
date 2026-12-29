import {execFile} from "node:child_process";
import {join} from "node:path";
import {promisify} from "node:util";
import {connect, root} from "./studio-bridge.mjs";
import {connectedPreviews} from "./preview.mjs";

const execute = promisify(execFile);
async function run(program, ...args) {
  const {stdout} = await execute(program, args, {
    cwd:root, windowsHide:true, timeout:30000,
    env:{...process.env, GIT_OPTIONAL_LOCKS:"0", GH_PROMPT_DISABLED:"1"},
  });
  return stdout.trim();
}

async function inspect(read) {
  try { return await read(); }
  catch (error) {
    return {state:"unavailable", reason:error.killed ? "Command exceeded 30 seconds" : error.message};
  }
}

async function github(commit) {
  const checks=JSON.parse(await run("gh","api","repos/{owner}/{repo}/commits/"+commit+"/status"));
  const external=checks.statuses.find(s=>s.context==="game-checks");
  if(external) return {state:external.state,url:external.target_url,scope:"tests only"};
  return {state:"no matching run"};
}

// The job behind every merge is named after the commit on main that started it.
async function published() {
  const [runner,main]=await Promise.all([run("gh","variable","get","GAME_TEST_RUNNER"),
    run("gh","api","repos/{owner}/{repo}/commits/main","--jq",".sha")]);
  const jobs=JSON.parse(await run("gh","run","list","-R",runner,"-w","game-publish.yml","-L","20","--json","displayTitle,status,conclusion,url"));
  const job=jobs.find(j=>j.displayTitle==="publish-"+main),live=jobs.find(j=>j.conclusion==="success");
  return {main,players:live?.displayTitle.replace("publish-","") ?? null,
    state:!job ? "no publish job for main" : job.conclusion || job.status,...job ? {url:job.url} : {}};
}

async function listStudios() {
  const bridge = await connect();
  try { return await bridge.studios(); }
  finally { bridge.close(); }
}

export async function status({github:checkGithub=true, studio:checkStudio=true}={}) {
  const git = (...args) => run("git",...args);
  const commit = await git("rev-parse","HEAD");
  const [branch, base, ci, live, studio] = await Promise.all([
    git("branch","--show-current"),
    inspect(async () => {
      const [behind,ahead] = (await git("rev-list","--left-right","--count","origin/main..."+commit)).split(/\s+/);
      return {ref:"local origin/main",behind:Number(behind),ahead:Number(ahead)};
    }),
    checkGithub ? inspect(() => github(commit)) : {state:"not requested"},
    checkGithub ? inspect(published) : {state:"not requested"},
    checkStudio ? inspect(async () => {
      const studios=await listStudios();
      return {connected:studios.length,previews:await connectedPreviews(join(root,".cache","game-open"),studios)};
    }) : {state:"not requested"},
  ]);
  const dirty = Boolean(await git("status","--porcelain"));
  if (commit !== await git("rev-parse","HEAD")) throw Error("Commit changed during status lookup. Refresh status.");
  return {checkout:{root,branch:branch || null,commit,dirty,base}, studio,
    committedVersion:{includesLocalEdits:false,ci}, published:live};
}
