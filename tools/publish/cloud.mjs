// A place on Roblox, without Studio. Open Studio windows share its Team Create server, so they see
// every change at once, and their unsaved work is part of what gets published.
import {setTimeout as delay} from "node:timers/promises";

const host=process.env.ROBLOX_CLOUD ?? "https://apis.roblox.com";
const pause=Number(process.env.ROBLOX_CLOUD_PAUSE ?? 1000);

export class Cloud {
  constructor(key,universe,place) {
    Object.assign(this,{key,universe,place,servers:`/game-runtime/v1/universes/${universe}/places/${place}/game-servers`});
  }

  async call(method,path,body,{missing=false}={}) {
    for(let attempt=1;;attempt++) {
      let answer,text;
      try {
        answer=await fetch(host+path,{method,headers:{"x-api-key":this.key,...body ? {"content-type":"application/json"} : {}},
          body:body && JSON.stringify(body),signal:AbortSignal.timeout(60000)});
        text=await answer.text();
      } catch(error) {
        // A request that may have started something is not sent twice.
        if(method!=="GET" || attempt===6) throw error;
      }
      if(answer?.ok) return text ? JSON.parse(text) : {};
      if(answer?.status===404 && missing) return;
      const again=!answer || answer.status===429 || (method==="GET" && answer.status>=500);
      if(!again || attempt===6) throw Error(`Roblox answered ${answer.status} ${text}`);
      await delay(pause*2**attempt);
    }
  }

  // Runs code in the place and returns the JSON it returns.
  async run(script) {
    if(!this.server) {
      const {gameServers=[]}=await this.call("GET",this.servers);
      const found=gameServers.find(s=>s.serverType==="TEAM_CREATE") ?? await this.call("POST",this.servers,{serverType:"TEAM_CREATE"});
      this.server=`${this.servers}/${found.path.split("/").at(-1)}/tasks`;
    }
    const end=Date.now()+180000;
    let task;
    // A new server takes a few seconds to be found.
    while(!(task=await this.call("POST",this.server,{script,timeoutSeconds:120},{missing:true}))) {
      if(Date.now()>end) throw Error("Roblox did not start a Team Create server");
      await delay(pause);
    }
    for(const path=`${this.server}/${task.path.split("/").at(-1)}`;Date.now()<end;await delay(pause)) {
      task=await this.call("GET",path,undefined,{missing:true});
      if(task?.state==="COMPLETE") return JSON.parse(JSON.parse(task.output.results[0]));
      if(/^(FAILED|CANCELLED)$/.test(task?.state)) throw Error(`Roblox could not run the code. ${task.error?.message ?? ""}`);
    }
    throw Error("Roblox did not finish running the code");
  }

  // The version players get.
  async version() {
    return (await this.call("GET",`/place-version-history-api/v1/${this.place}/history?pageSize=1&isPublished=true`)).placeVersions?.[0]?.version;
  }

  // Makes the place the same as in Git and publishes it. Returns the version players have now and
  // what changed.
  async publish(script) {
    const before=await this.version(),changes=await this.run(script);
    let version=before;
    // The list of versions can lag behind for a moment.
    for(let i=0;changes.length && version===before;i++) {
      if(i===20) throw Error(`Players still get version ${before}`);
      await delay(pause);
      version=await this.version();
    }
    // Players in servers with an older version join again.
    if(changes.length) await this.call("POST",`/cloud/v2/universes/${this.universe}:restartServers`,{placeIds:[Number(this.place)]});
    return {version,changes};
  }
}
