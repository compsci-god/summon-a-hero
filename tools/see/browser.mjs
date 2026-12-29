// Opens a hidden Chrome or Edge with its own empty profile, supporting one or more CDP tabs.
import {spawn} from "node:child_process";
import {existsSync,mkdtempSync} from "node:fs";
import {rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {setTimeout as sleep} from "node:timers/promises";
import {pathToFileURL} from "node:url";

function find() {
  const roots=[process.env.ProgramFiles,process.env["ProgramFiles(x86)"],process.env.LOCALAPPDATA].filter(Boolean);
  const paths=["Google/Chrome/Application/chrome.exe","Microsoft/Edge/Application/msedge.exe"];
  const found=paths.flatMap(p=>roots.map(r=>join(r,p))).find(existsSync);
  if(!found) throw Error("Drawing needs Chrome or Edge.");
  return found;
}

// Splits the debugging pipe's NUL-ended messages. Only new bytes are searched, and a message is joined and decoded once.
export function nulMessages(onMessage) {
  let pieces=[];
  return chunk=>{
    let start=0;
    for(let end=chunk.indexOf(0);end!==-1;end=chunk.indexOf(0,start)) {
      const tail=chunk.subarray(start,end);
      const whole=pieces.length ? Buffer.concat([...pieces,tail]) : tail;
      pieces=[];
      start=end+1;
      onMessage(JSON.parse(whole.toString("utf8")));
    }
    if(start<chunk.length) pieces.push(chunk.subarray(start));
  };
}

// Windows can keep files locked for a while after the browser exits. A separate process then
// finishes the removal, so nobody waits for it.
async function removeProfile(profile) {
  for(let attempt=0;attempt<5;attempt++) {
    try { return await rm(profile,{recursive:true,force:true}); } catch { await sleep(100); }
  }
  const code="require('node:fs/promises').rm(process.argv[1],{recursive:true,force:true,maxRetries:20,retryDelay:150}).catch(()=>{})";
  spawn(process.execPath,["-e",code,profile],{detached:true,windowsHide:true,stdio:"ignore"}).on("error",()=>{}).unref();
}

export async function openBrowser({work,graphics=false,timeoutMs=120_000}) {
  const program=find();
  // Outside work, so that a locked profile never holds up whoever removes work.
  const profile=mkdtempSync(join(tmpdir(),"see-browser-"));
  // Started as administrator, the browser would otherwise hand over to a new process and exit.
  const child=spawn(program,["--headless=new","--hide-scrollbars",
    // A hidden window on a busy PC must not be slowed down.
    "--disable-background-timer-throttling","--disable-renderer-backgrounding","--disable-backgrounding-occluded-windows",
    // Without a graphics card, such as on GitHub, the processor draws.
    ...graphics ? ["--ignore-gpu-blocklist","--enable-unsafe-swiftshader"] : ["--disable-gpu"],"--no-first-run",
    "--allow-file-access-from-files","--disable-extensions","--disable-background-networking",
    "--disable-component-update","--disable-sync","--no-default-browser-check","--do-not-de-elevate",
    "--remote-debugging-pipe","--user-data-dir="+profile,"about:blank"],
    {windowsHide:true,stdio:["ignore","ignore","ignore","pipe","pipe"]});
  const waiting=new Map(),events=new Map();
  const began=Date.now();
  let last=0,stopped="",stage="startup",timedOut=false;
  const closed=new Promise(done=>{
    const stop=reason=>{
      const pending=[...waiting.values()].at(-1)?.method;
      stopped="The hidden browser stopped. "+(timedOut ? `It reached its ${timeoutMs/1000} s time limit. ` : "")
        +`${reason} after ${((Date.now()-began)/1000).toFixed(1)} s, `
        +(pending ? `waiting for ${pending}.` : `last stage ${stage}.`);
      for(const {fail} of waiting.values()) fail(Error(stopped));
      waiting.clear();
      done();
    };
    child.once("error",error=>stop(error.message));
    child.once("close",code=>stop("Exit code "+code));
  });
  child.stdio[3].on("error",()=>{});
  child.stdio[4].on("data",nulMessages(message=>{
    const call=waiting.get(message.id);
    if(message.method) events.get((message.sessionId ?? "")+":"+message.method)?.();
    if(!call) return;
    waiting.delete(message.id);
    if(message.error) call.fail(Error(message.error.message)); else call.done(message.result);
  }));
  const send=(method,params={},sessionId)=>new Promise((done,fail)=>{
    if(stopped) return fail(Error(stopped));
    stage=method;
    waiting.set(++last,{done,fail,method});
    child.stdio[3].write(JSON.stringify({id:last,method,params,...sessionId ? {sessionId} : {}})+"\0");
  });
  const limit=timeoutMs ? setTimeout(()=>{ timedOut=true; child.kill(); },timeoutMs) : null;
  let closing=null;

  async function createPage() {
    const {targetId}=await send("Target.createTarget",{url:"about:blank"});
    const {sessionId}=await send("Target.attachToTarget",{targetId,flatten:true});
    await send("Page.enable",{},sessionId);
    // Signs in the world have no background of their own.
    await send("Emulation.setDefaultBackgroundColorOverride",{color:{r:0,g:0,b:0,a:0}},sessionId);
    return {
      async open(html,{width,height}) {
        await send("Emulation.setDeviceMetricsOverride",{width,height,deviceScaleFactor:1,mobile:false},sessionId);
        const key=sessionId+":Page.loadEventFired";
        const loaded=new Promise(done=>events.set(key,()=>{ events.delete(key); done(); }));
        await send("Page.navigate",{url:pathToFileURL(html).href},sessionId);
        stage="Page.loadEventFired";
        await Promise.race([loaded,closed]);
      },
      async evaluate(expression) {
        const {result,exceptionDetails}=await send("Runtime.evaluate",{expression,awaitPromise:true,returnByValue:true},sessionId);
        if(exceptionDetails) throw Error(exceptionDetails.exception?.description ?? exceptionDetails.text);
        return result.value;
      },
      async photo(clip,format="png") {
        const {data}=await send("Page.captureScreenshot",{format,clip,captureBeyondViewport:true,
          ...format==="jpeg" ? {quality:88} : {}},sessionId);
        return Buffer.from(data,"base64");
      },
      async close() {
        await send("Target.closeTarget",{targetId}).catch(()=>{});
      },
    };
  }

  return {
    work,
    graphics,
    get alive() { return !stopped; },
    page:createPage,
    close() {
      if(!closing) closing=(async()=>{
        if(limit) clearTimeout(limit);
        child.kill();
        await closed;
        await removeProfile(profile);
      })();
      return closing;
    },
  };
}

// use(page) gets open(file,{width,height}), evaluate(code) and photo({x,y,width,height,scale},format).
export async function browse({work,graphics=false},use) {
  const browser=await openBrowser({work,graphics});
  try {
    return await use(await browser.page());
  } finally {
    await browser.close();
  }
}
