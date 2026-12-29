import {spawn} from "node:child_process";
import {access,mkdir,mkdtemp,open,readFile,readdir,realpath,stat} from "node:fs/promises";
import {extname,join,resolve} from "node:path";
import {fileURLToPath} from "node:url";
import {parseArgs} from "node:util";
import {project,selectGame} from "./game-projects.mjs";

export async function blender() {
  if(process.env.BLENDER_EXE) return process.env.BLENDER_EXE;
  const folder=join(process.env.ProgramFiles || "C:\\Program Files","Blender Foundation");
  const names=await readdir(folder).catch(error=>{if(error.code==="ENOENT") return []; throw error;});
  for(const name of names.sort((a,b)=>b.localeCompare(a,"en",{numeric:true}))) {
    const path=join(folder,name,"blender.exe");
    try {await access(path);return path;} catch(error) {if(error.code!=="ENOENT") throw error;}
  }
  return "blender";
}

export async function renderAsset(root,{file,meshes="auto",export:format},run=runBlender) {
  if(typeof file!=="string" || !file.trim()) throw Error("A .blend file is required.");
  if(!["auto","all","marked"].includes(meshes)) throw Error("Unknown mesh selection: "+meshes);
  if(format!==undefined && !["fbx","glb"].includes(format)) throw Error("Unknown export format: "+format);
  const input=await realpath(resolve(root,file));
  if(extname(input).toLowerCase()!==".blend" || !(await stat(input)).isFile()) {
    throw Error("Expected a Blender .blend file.");
  }
  const parent=join(root,".cache","asset-previews");
  await mkdir(parent,{recursive:true});
  const dir=await mkdtemp(join(parent,"model-"));
  const image=join(dir,"preview.png");
  const report=join(dir,"report.json");
  const output=format ? join(dir,"model."+format) : undefined;
  const log=join(dir,"blender.log");
  const script=fileURLToPath(new URL("./asset-preview.py",import.meta.url));
  await run({root,input,dir,script,meshes,format,log});
  const detail=JSON.parse(await readFile(report,"utf8"));
  if(output && !(await stat(output)).size) throw Error("Blender produced an empty export. See "+log);
  const png=await readFile(image);
  if(!png.subarray(0,8).equals(Buffer.from("89504e470d0a1a0a","hex"))) throw Error("Invalid preview image. See "+log);
  return {
    report:{input,image,report,output,log,...detail},
    image:{type:"image",mimeType:"image/png",data:png.toString("base64")},
  };
}

async function runBlender({root,input,dir,script,meshes,format,log}) {
  const executable=await blender();
  const handle=await open(log,"wx");
  try {
    await new Promise((ok,fail)=>{
      const child=spawn(executable,["--background","--factory-startup","--disable-autoexec",
        "--python-exit-code","1","--python",script,"--",input,dir,meshes,format || "none"],
        {cwd:root,windowsHide:true,stdio:["ignore",handle.fd,handle.fd]});
      child.once("error",error=>fail(error.code==="ENOENT"
        ? Error("Blender not found. Set BLENDER_EXE to its full path.") : error));
      child.once("close",code=>code===0 ? ok() : fail(Error("Blender exited with "+code+". See "+log)));
    });
  } finally {await handle.close();}
}

if(process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  const {values}=parseArgs({options:{
    project:{type:"string",multiple:true},game:{type:"string"},
    file:{type:"string"},meshes:{type:"string"},export:{type:"string"},
  }});
  const roots=values.project || [fileURLToPath(new URL("../",import.meta.url))];
  const target=selectGame(roots.map(project),values.game,process.cwd());
  const {report}=await renderAsset(target.root,values);
  console.log(JSON.stringify({game:target.name,...report},null,2));
}
