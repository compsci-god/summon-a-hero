import {execFileSync} from "node:child_process";
import {existsSync, readFileSync, realpathSync} from "node:fs";
import {join, relative} from "node:path";
import {fileURLToPath, pathToFileURL} from "node:url";
import {isDeepStrictEqual} from "node:util";
import {withLocalT3} from "./t3-client.mjs";

const checkout = fileURLToPath(new URL("../", import.meta.url));
const json = file => JSON.parse(readFileSync(join(checkout, file), "utf8"));
const config = json("t3.json");
const {mcpServers} = json(".mcp.json");

// The first entry is the main checkout even when T3 ran us in a temporary worktree.
const listing = execFileSync("git", ["worktree", "list", "--porcelain", "-z"],
  {cwd:checkout, encoding:"utf8", windowsHide:true});
const first = listing.split("\0", 1)[0];
if (!first.startsWith("worktree ")) throw Error("Cannot identify the Simulator checkout.");
const workspaceRoot = realpathSync.native(first.slice("worktree ".length));

const ids = {
  "Check setup": "sim-check-setup",
  "Preview local files": "sim-open-local",
  "Preview main": "sim-open-main",
  "Preview branch PR or HEAD": "sim-open-branch",
  "Start Rojo live sync": "sim-serve",
};

function plan({project, serverNames = [], toolNames = []} = {}) {
  if (project && relative(workspaceRoot, realpathSync.native(project.workspaceRoot)) !== "") {
    throw Error("The T3 project belongs to a different checkout.");
  }
  const target = project ? {projectId:project.id} : {};
  const update = {};
  const scripts = [...(project?.scripts ?? [])];
  for (const action of config.scripts) {
    const id = ids[action.name];
    if (!id) throw Error("Missing T3 action ID for " + action.name);
    if (scripts.some(s => s.id === id || s.command === action.command ||
      s.name.toLowerCase() === action.name.toLowerCase())) continue;
    scripts.push({id, ...action});
    update.scripts = scripts;
  }
  if (project?.defaultThreadEnvMode !== config.defaultThreadEnvMode) {
    update.defaultThreadEnvMode = config.defaultThreadEnvMode;
  }
  if (project?.autoPull == null) update.autoPull = false;

  const servers = [];
  const names = serverNames.map(normalize);
  if (!names.includes("roblox-game") && !toolNames.includes("render_game")) {
    const entry = join(workspaceRoot, mcpServers["roblox-game"].args[0]);
    if (!existsSync(entry)) throw Error("Missing game server in main checkout: " + entry);
    servers.push({...target, name:"roblox-game", server:{command:process.execPath, args:[entry]}});
  }
  if (!names.includes("roblox-studio") && !toolNames.includes("list_roblox_studios")) {
    // The checked-in launcher finds the current Studio installation after updates.
    const launcher = mcpServers["roblox-studio"];
    const entry = join(workspaceRoot, launcher.args.at(-1));
    if (!existsSync(entry)) throw Error("Missing Studio launcher in main checkout: " + entry);
    servers.push({...target, name:"roblox-studio", server:{command:launcher.command, args:["/d","/c",entry]}});
  }
  return {
    workspaceRoot,
    t3_project_update: Object.keys(update).length ? {...target, ...update} : null,
    t3_mcp_server_update: servers,
  };
}

function normalize(name) {
  return name.toLowerCase().replaceAll("_", "-");
}

async function findProject(call) {
  let cursor = 0;
  const matches = new Map();
  do {
    const page = await call("t3_project_list", {cursor, limit:100});
    for (const project of page.projects) {
      if (project.deletedAt || !existsSync(project.workspaceRoot)) continue;
      if (relative(workspaceRoot, realpathSync.native(project.workspaceRoot)) === "") {
        matches.set(project.id, project);
      }
    }
    cursor = page.nextCursor;
  } while (cursor != null);
  if (matches.size > 1) throw Error("Multiple T3 projects point to " + workspaceRoot);
  if (matches.size) return matches.values().next().value;
  return call("t3_project_create", {workspaceRoot, title:"Automatoes Simulator"});
}

async function inventory(call, projectId) {
  const global = await call("t3_mcp_servers_read", {});
  const local = await call("t3_mcp_servers_read", {projectId});
  const project = await call("t3_project_read", {projectId});
  if (project.id !== projectId || !Array.isArray(project.scripts) || !local.servers || !global.servers) {
    throw Error("Incomplete T3 project settings.");
  }
  const servers = {...global.servers, ...local.servers};
  const changes = plan({project, serverNames:Object.keys(servers)});
  return {project, servers, local:local.servers, changes};
}

export async function configureProject(call) {
  const {id, archivedAt} = await findProject(call);
  if (!id || archivedAt) throw Error("Simulator needs an active T3 project.");
  const before = await inventory(call, id);
  const {t3_project_update:update, t3_mcp_server_update:servers} = before.changes;
  if (update) await call("t3_project_update", update);
  for (const server of servers) await call("t3_mcp_server_update", server);

  const saved = update || servers.length ? await inventory(call, id) : before;
  const issues = [];
  if (saved.changes.t3_project_update) issues.push("Project defaults or actions were not saved.");
  for (const missing of saved.changes.t3_mcp_server_update) issues.push("Missing " + missing.name);
  for (const {name,server} of servers) {
    const entry = saved.local[name];
    if (entry && (entry.command !== server.command || !isDeepStrictEqual(entry.args,server.args))) {
      issues.push("T3 saved a different launcher for " + name + ".");
    }
  }
  for (const [name, server] of Object.entries(saved.servers)) {
    if (["roblox-studio","roblox-game"].includes(normalize(name)) && server.enabled === false) {
      issues.push(name + " is disabled. Its setting was preserved.");
    }
  }
  for (const action of config.scripts) {
    if (!saved.project.scripts.some(s => s.command === action.command)) {
      issues.push("A personal action conflicts with " + action.name + " and was preserved.");
    }
  }
  if (issues.length) throw Error(issues.join(" "));
  return {workspaceRoot, updatedProject:!!update, addedServers:servers.map(s => s.name)};
}

if (pathToFileURL(process.argv[1]).href === import.meta.url) {
  if (process.argv.includes("--apply")) {
    console.log("Automatoes Simulator  " + workspaceRoot);
    console.log("Setup adds missing actions and MCP servers and sets worktree mode for this project.");
    console.log("T3 requires Full access across projects to save settings. Setup waits five minutes for approval.");
    console.log("If prompted for a code, get one from T3 Settings under Sharing & access on this PC.");
    console.log("Setup revokes its access when it finishes. If interrupted, revoke it in Sharing & access.");
    try {
      const result = await withLocalT3(configureProject);
      console.log("Verified the saved T3 settings. New threads will use them.");
      if (result.addedServers.length) console.log("Added servers  " + result.addedServers.join(", "));
    } catch (error) {
      console.error("T3 setup incomplete. " + error.message);
      console.error("Saved changes are kept. Open T3 Code and run Setup T3.cmd to retry.");
      process.exitCode = 1;
    }
  } else {
    // With --current, stdin is {project, serverNames, toolNames}. No credentials are needed.
    const current = process.argv.includes("--current") ? JSON.parse(readFileSync(0, "utf8")) : {};
    console.log(JSON.stringify(plan(current), null, 2));
  }
}
