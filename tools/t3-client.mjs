import {execFile} from "node:child_process";
import {createHash, randomBytes} from "node:crypto";
import {once} from "node:events";
import {existsSync, readFileSync} from "node:fs";
import {createServer} from "node:http";
import {homedir} from "node:os";
import {join} from "node:path";
import {promisify} from "node:util";

const client = "Automatoes Simulator setup";
const protocol = "2025-06-18";

function localT3(home = process.env.T3CODE_HOME || join(homedir(), ".t3")) {
  const runtime = join(home, "userdata", "server-runtime.json");
  if (!existsSync(runtime)) throw Error("T3 Code is not running on this PC.");
  const {port} = JSON.parse(readFileSync(runtime, "utf8"));
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw Error("Invalid local T3 port.");
  return "http://127.0.0.1:" + port;
}

async function post(origin, path, body, headers = {}) {
  const form = body instanceof URLSearchParams;
  const response = await fetch(origin + path, {
    method:"POST", redirect:"error", signal:AbortSignal.timeout(30000),
    headers: form ? headers : {"content-type":"application/json", ...headers},
    body: form ? body : JSON.stringify(body),
  });
  if (!response.ok) throw Error("T3 " + path + " returned HTTP " + response.status);
  return response;
}

// The access grant belongs to this setup run. T3 handles approval in the browser.
async function authorize(origin, open) {
  const state = randomBytes(32).toString("base64url");
  const verifier = randomBytes(32).toString("base64url");
  const callback = createServer();
  callback.listen(0, "127.0.0.1");
  await once(callback, "listening");
  let timer;
  try {
    const redirect = "http://127.0.0.1:" + callback.address().port + "/callback";
    const {client_id} = await (await post(origin, "/oauth/mcp/register", {
      client_name:client, redirect_uris:[redirect], token_endpoint_auth_method:"none",
    })).json();
    const common = {client_id, redirect_uri:redirect, resource:origin + "/mcp"};
    const query = new URLSearchParams({...common, response_type:"code", state,
      code_challenge_method:"S256", code_challenge:createHash("sha256").update(verifier).digest("base64url")});
    const code = await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(Error("T3 approval expired after five minutes.")), 300000);
      callback.on("request", (req, res) => {
        if (!req.url?.startsWith("/callback?")) {
          res.writeHead(404).end();
          return;
        }
        const url = new URL(req.url, redirect);
        const params = url.searchParams;
        if (req.method !== "GET" || url.origin + url.pathname !== redirect ||
            params.get("state") !== state || params.get("iss") !== origin) {
          res.writeHead(400).end();
          return;
        }
        res.writeHead(200, {"content-type":"text/plain", "cache-control":"no-store", connection:"close"});
        if (params.get("error") || !params.get("code")) {
          res.end("Access declined. You can close this tab.");
          reject(Error("T3 access was declined."));
        } else {
          res.end("Return to Simulator setup for the result. You can close this tab.");
          resolve(params.get("code"));
        }
      });
      open(origin + "/oauth/mcp/authorize?" + query).catch(reject);
    });
    const grant = await (await post(origin, "/oauth/mcp/token", new URLSearchParams({
      ...common, grant_type:"authorization_code", code_verifier:verifier, code,
    }))).json();
    if (!grant.access_token) throw Error("T3 did not grant access.");
    return grant.access_token;
  } finally {
    clearTimeout(timer);
    callback.close();
    callback.closeAllConnections?.();
  }
}

async function connect(origin, token) {
  const headers = {authorization:"Bearer " + token, accept:"application/json, text/event-stream"};
  let id = 0;
  async function rpc(method, params, request = true) {
    const message = {jsonrpc:"2.0", method, params, ...(request ? {id:++id} : {})};
    const response = await post(origin, "/mcp", message, headers);
    const session = response.headers.get("mcp-session-id");
    if (session) headers["mcp-session-id"] = session;
    const body = await response.text();
    if (!request) return;
    const reply = response.headers.get("content-type")?.startsWith("text/event-stream")
      ? body.split(/\r?\n/).filter(line => line.startsWith("data:") && line.slice(5).trim())
          .map(line => JSON.parse(line.slice(5))).find(data => data.id === message.id)
      : JSON.parse(body);
    if (!reply || reply.id !== message.id || reply.error || reply.result?.isError) {
      const problem = reply?.error?.message ?? reply?.result?.content?.[0]?.text ?? "Missing reply";
      throw Error((params.name ?? method) + " failed. " + problem);
    }
    return reply.result;
  }
  const init = await rpc("initialize", {
    protocolVersion:protocol, capabilities:{}, clientInfo:{name:client, version:"1"},
  });
  if (init.protocolVersion !== protocol) throw Error("Unsupported T3 MCP version.");
  headers["mcp-protocol-version"] = protocol;
  await rpc("notifications/initialized", {}, false);
  return async (name, args = {}) => {
    const result = await rpc("tools/call", {name, arguments:args});
    return result.structuredContent ?? JSON.parse(result.content[0].text);
  };
}

export async function withLocalT3(run, home, open = url =>
  promisify(execFile)("rundll32.exe", ["url.dll,FileProtocolHandler", url], {windowsHide:true})) {
  const origin = localT3(home);
  const token = await authorize(origin, open);
  let interrupted = false;
  const cancel = () => { interrupted = true; };
  process.on("SIGINT", cancel);
  try {
    const call = await connect(origin, token);
    return await run((name, args) => {
      if (interrupted) throw Error("Setup cancelled.");
      return call(name, args);
    });
  } finally {
    try {
      await post(origin, "/oauth/mcp/revoke", new URLSearchParams({token}));
    } catch {
      console.error("Could not revoke " + client + ". Revoke it in T3 Settings under Sharing & access.");
      process.exitCode = 1;
    } finally {
      process.removeListener("SIGINT", cancel);
    }
  }
}
