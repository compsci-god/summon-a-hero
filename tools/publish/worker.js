// The Cloudflare worker that GitHub calls on every push to this repo. A push to main starts the
// publish job on the public runner. tools/publish/deploy.mjs puts it online.
const job="https://api.github.com/repos/gabbro22/supernova-invaders/actions/workflows/game-publish.yml/dispatches";

async function signed(secret,body,signature) {
  const hex=/^sha256=([0-9a-f]{64})$/.exec(signature ?? "")?.[1];
  if(!hex) return false;
  const text=new TextEncoder();
  const key=await crypto.subtle.importKey("raw",text.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
  return crypto.subtle.verify("HMAC",key,Uint8Array.from(hex.match(/../g),pair=>parseInt(pair,16)),text.encode(body));
}

export default {
  async fetch(request,env) {
    const body=await request.text();
    if(!await signed(env.HOOK_SECRET,body,request.headers.get("x-hub-signature-256"))) return new Response("Not from GitHub",{status:401});
    const {ref,after,deleted}=JSON.parse(body);
    if(ref!=="refs/heads/main" || deleted) return new Response("Nothing to publish");
    const answer=await fetch(job,{method:"POST",body:JSON.stringify({ref:"main",inputs:{revision:after}}),
      headers:{authorization:"Bearer "+env.RUNNER_TOKEN,accept:"application/vnd.github+json","user-agent":"game-publish"}});
    // GitHub lists this answer under the webhook, where the call can be sent again.
    return answer.ok ? new Response("Publishing "+after) : new Response(`The job did not start: ${answer.status} ${await answer.text()}`,{status:502});
  },
};
