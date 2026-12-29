import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {once} from "node:events";
import {mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync} from "node:fs";
import {createServer} from "node:http";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {fileURLToPath} from "node:url";
import test from "node:test";
import {withLocalT3} from "../tools/t3-client.mjs";
import {configureProject} from "../tools/t3-setup.mjs";

const root = realpathSync.native(fileURLToPath(new URL("../",import.meta.url)));

test("one-time T3 setup registers the clone, verifies the result and releases access", async t => {
  const home = mkdtempSync(join(tmpdir(),"T3 home "));
  mkdirSync(join(home,"userdata"));
  const writes = [];
  let project, challenge, redirect, failure;
  let revoked = 0, deny = false, fail = false;
  const servers = {};
  function tool(name,args) {
    if (name === "t3_project_list") return {projects:project ? [project] : [],nextCursor:null};
    if (name === "t3_project_create") {
      assert.equal(args.workspaceRoot,root);
      assert.equal(args.title,"Automatoes Simulator");
      writes.push(name);
      return project = {...args,id:"friend",scripts:[]};
    }
    if (name === "t3_mcp_servers_read" && !args.projectId) return {servers:{}};
    assert.equal(args.projectId,"friend");
    if (name === "t3_project_read") return project;
    if (name === "t3_mcp_servers_read") return {servers};
    writes.push(name);
    if (name === "t3_project_update") return Object.assign(project,args);
    assert.equal(name,"t3_mcp_server_update");
    servers[args.name] = {...args.server, enabled:true};
    return {servers};
  }

  const server = createServer(async (req,res) => {
    try {
      let body = "";
      for await (const chunk of req) body += chunk;
      const json = data => res.writeHead(200,{"content-type":"application/json"}).end(JSON.stringify(data));
      assert.equal(req.method,"POST");
      if (req.url === "/oauth/mcp/register") {
        redirect = JSON.parse(body).redirect_uris[0];
        assert.equal(new URL(redirect).hostname,"127.0.0.1");
        return json({client_id:"setup"});
      }
      if (req.url === "/oauth/mcp/token") {
        const form = new URLSearchParams(body);
        assert.equal(form.get("redirect_uri"),redirect);
        assert.equal(form.get("resource"),origin + "/mcp");
        assert.equal(form.get("code"),"accepted");
        assert.equal(createHash("sha256").update(form.get("code_verifier")).digest("base64url"),challenge);
        return json({access_token:"test-access"});
      }
      if (req.url === "/oauth/mcp/revoke") {
        assert.equal(new URLSearchParams(body).get("token"),"test-access");
        revoked++;
        return res.end();
      }
      assert.equal(req.url,"/mcp");
      assert.equal(req.headers.authorization,"Bearer test-access");
      const {id,method,params} = JSON.parse(body);
      if (method === "initialize") {
        res.setHeader("mcp-session-id","session");
        return json({jsonrpc:"2.0",id,result:{protocolVersion:"2025-06-18"}});
      }
      assert.equal(req.headers["mcp-session-id"],"session");
      assert.equal(req.headers["mcp-protocol-version"],"2025-06-18");
      if (method === "notifications/initialized") return res.writeHead(202).end();
      assert.equal(method,"tools/call");
      if (fail) return json({jsonrpc:"2.0",id,result:{isError:true,content:[{text:"Permission denied"}]}});
      const result = {structuredContent:tool(params.name,params.arguments)};
      res.writeHead(200,{"content-type":"text/event-stream"});
      res.end("event: message\r\ndata: " + JSON.stringify({jsonrpc:"2.0",id,result}) + "\r\n\r\n");
    } catch (error) {
      failure = error;
      res.writeHead(500).end();
    }
  });
  server.listen(0,"127.0.0.1");
  await once(server,"listening");
  t.after(() => {
    server.close();
    server.closeAllConnections?.();
    rmSync(home,{recursive:true,force:true});
    if (failure) throw failure;
  });
  const {port} = server.address();
  const origin = "http://127.0.0.1:" + port;
  writeFileSync(join(home,"userdata","server-runtime.json"),JSON.stringify({port,origin:"https://unused.invalid"}));

  const setup = () => withLocalT3(configureProject,home,async link => {
    const url = new URL(link);
    assert.equal(url.origin + url.pathname,origin + "/oauth/mcp/authorize");
    assert.equal(url.searchParams.get("code_challenge_method"),"S256");
    assert.equal(url.searchParams.get("redirect_uri"),redirect);
    challenge = url.searchParams.get("code_challenge");
    const callback = new URL(redirect);
    callback.searchParams.set("iss",origin);
    callback.searchParams.set("state","wrong");
    assert.equal((await fetch(callback)).status,400);
    callback.searchParams.set("state",url.searchParams.get("state"));
    callback.searchParams.set(deny ? "error" : "code",deny ? "access_denied" : "accepted");
    await fetch(callback);
  });
  assert.deepEqual((await setup()).addedServers,["roblox-game","roblox-studio"]);
  assert.equal(project.defaultThreadEnvMode,"worktree");
  assert.equal(project.scripts.length,5);
  assert.equal(revoked,1);
  assert.equal((await setup()).updatedProject,false);
  assert.equal(revoked,2);
  assert.deepEqual(writes,["t3_project_create","t3_project_update","t3_mcp_server_update","t3_mcp_server_update"]);
  const onInterrupt = process.listenerCount("SIGINT");
  fail = true;
  await assert.rejects(setup(),/Permission denied/);
  assert.equal(revoked,3);
  assert.equal(process.listenerCount("SIGINT"),onInterrupt);
  deny = true;
  await assert.rejects(setup(),/declined/);
  assert.equal(revoked,3);
});
