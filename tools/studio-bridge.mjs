import {spawn} from "node:child_process";
import {dirname, resolve} from "node:path";
import {createInterface} from "node:readline";
import {fileURLToPath} from "node:url";

export const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");

export async function connect() {
  const proc = spawn("cmd.exe", ["/d","/c","tools\\studio-mcp.cmd"], {
    cwd:root,windowsHide:true,stdio:["pipe","pipe","inherit"],
  });
  const waiting = new Map();
  let number = 0;
  let closed;
  function send(message) {
    proc.stdin.write(JSON.stringify({jsonrpc:"2.0",...message})+"\n");
  }
  function fail(err) {
    closed = err;
    for (const w of waiting.values()) w.reject(err);
    waiting.clear();
  }
  function close() {
    fail(Error("Studio MCP closed"));
    proc.stdin.end();
  }
  proc.on("exit", () => fail(Error("Studio MCP exited")));
  proc.on("error", fail);
  proc.stdin.on("error", fail);
  createInterface({input:proc.stdout}).on("line", line => {
    let msg;
    try { msg=JSON.parse(line); } catch { return; }
    if (msg.method) {
      if (msg.id!=null) send({id:msg.id,error:{code:-32601,message:"No client extensions"}});
      return;
    }
    const w=waiting.get(msg.id);
    if (!w) return;
    waiting.delete(msg.id);
    if (msg.error) w.reject(Error(msg.error.message));
    else w.resolve(msg.result);
  });
  function request(method,params={},timeoutMs=30000) {
    if (closed) return Promise.reject(closed);
    return new Promise((ok,bad) => {
      const seq=++number;
      const timer=setTimeout(() => {
        waiting.delete(seq);
        bad(Error("MCP timeout for "+(params.name??method)));
      },timeoutMs);
      waiting.set(seq,{
        resolve:v=>{clearTimeout(timer);ok(v)},
        reject:e=>{clearTimeout(timer);bad(e)},
      });
      send({id:seq,method,params});
    });
  }
  async function call(id,name,args={},timeoutMs) {
    if (!id && name!=="list_roblox_studios") throw Error("Missing Studio ID");
    const result=await request("tools/call", {
      name,arguments:id?{...args,studio_id:id}:{},
    },timeoutMs);
    if (result.isError) throw Error(result.content[0]?.text||name);
    return result.content;
  }
  async function text(id,name,args,timeoutMs) {
    return (await call(id,name,args,timeoutMs)).map(v=>v.text).join("\n");
  }
  async function studios() {
    return JSON.parse(await text(null,"list_roblox_studios")).studios;
  }
  try {
    await request("initialize",{protocolVersion:"2025-06-18",capabilities:{},clientInfo:{name:"AutomatoesSimulator",version:"1.0.0"}});
    send({method:"notifications/initialized",params:{}});
    return {call,text,studios,close};
  } catch (error) {
    close();
    throw error;
  }
}
