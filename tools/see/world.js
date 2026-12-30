// Runs in the hidden browser. Draws a scene from scene.luau with the light, fog and effects of the
// game, as close as a few passes get.
import * as T from "three";

const srgb=T.SRGBColorSpace;
const color=c=>new T.Color().setRGB(c[0],c[1],c[2],srgb);
const vec=v=>new T.Vector3(v[0],v[1],v[2]);
const matrix=f=>new T.Matrix4().set(f[3],f[4],f[5],f[0],f[6],f[7],f[8],f[1],f[9],f[10],f[11],f[2],0,0,0,1);
function dice(seed) {
  return ()=>{
    seed=seed+0x6d2b79f5|0;
    let t=Math.imul(seed^seed>>>15,1|seed);
    t=t+Math.imul(t^t>>>7,61|t)^t;
    return ((t^t>>>14)>>>0)/4294967296;
  };
}
// A value between the points of a ColorSequence or NumberSequence.
function at(points,t) {
  let i=points.findIndex(p=>p[0]>=t);
  if(i<=0) return points[i<0 ? points.length-1 : 0].slice(1);
  const a=points[i-1],b=points[i],f=(t-a[0])/(b[0]-a[0] || 1);
  return a.slice(1).map((v,j)=>v+(b[j+1]-v)*f);
}

let renderer,device,folder,local,environment,missing;
// How much of the reflected sky is lit, from night to day.
let gleam=1;
const asset=id=>String(id).startsWith("local://") ? local+id.slice(8) : folder+id;
const meshes=new Map(),pictures=new Map();
// Shapes and pictures stay on the graphics card for later shots. One that takes another's place frees it.
function keep(cache,id,made) {
  const old=cache.get(id);
  if(old!==made) old?.dispose();
  cache.set(id,made);
  return made;
}

function load(file) {
  return new Promise(done=>{
    const ask=new XMLHttpRequest();
    ask.open("GET",file);
    ask.responseType="arraybuffer";
    ask.onload=()=>done(ask.response?.byteLength ? ask.response : null);
    ask.onerror=()=>done(null);
    ask.send();
  });
}

async function mesh(id) {
  if(meshes.has(id)) return meshes.get(id);
  const data=await load(asset(id)+".mesh");
  let made=null;
  if(data) {
    const [corners,count]=new Uint32Array(data,0,2),values=new Float32Array(data,8,corners*9),bytes=new Uint8Array(data,8,corners*36);
    const position=new Float32Array(corners*3),normal=new Float32Array(corners*3),uv=new Float32Array(corners*2),paint=new Float32Array(corners*3);
    const linear=v=>v<=.04045 ? v/12.92 : ((v+.055)/1.055)**2.4;
    for(let i=0;i<corners;i++) {
      position.set(values.subarray(i*9,i*9+3),i*3);
      normal.set(values.subarray(i*9+3,i*9+6),i*3);
      uv.set(values.subarray(i*9+6,i*9+8),i*2);
      for(let c=0;c<3;c++) paint[i*3+c]=linear(bytes[i*36+32+c]/255);
    }
    const shape=new T.BufferGeometry();
    shape.setAttribute("position",new T.BufferAttribute(position,3));
    shape.setAttribute("normal",new T.BufferAttribute(normal,3));
    shape.setAttribute("uv",new T.BufferAttribute(uv,2));
    shape.setAttribute("color",new T.BufferAttribute(paint,3));
    shape.setIndex(new T.BufferAttribute(new Uint32Array(data,8+corners*36,count),1));
    // A MeshPart's Size is that of the box around its shape, and its CFrame the middle of that box.
    shape.computeBoundingBox();
    const size=shape.boundingBox.getSize(new T.Vector3()),middle=shape.boundingBox.getCenter(new T.Vector3());
    shape.translate(-middle.x,-middle.y,-middle.z);
    shape.scale(1/(size.x||1),1/(size.y||1),1/(size.z||1));
    made=shape;
  } else missing.add("mesh "+id);
  return keep(meshes,id,made);
}

async function picture(id,file,cacheFile=false) {
  if(file) {
    if(cacheFile && pictures.has(file)) return pictures.get(file);
    const made=await new T.TextureLoader().loadAsync(file);
    made.flipY=false;
    made.colorSpace=srgb;
    made.wrapS=made.wrapT=T.RepeatWrapping;
    made.anisotropy=8;
    made.needsUpdate=true;
    return cacheFile ? keep(pictures,file,made) : made;
  }
  if(pictures.has(id)) return pictures.get(id);
  let made=null;
  const data=await load(asset(id)+".rgba");
  if(data) {
    const [w,h]=new Uint32Array(data,0,2);
    made=new T.DataTexture(new Uint8Array(data,8),w,h,T.RGBAFormat);
    made.generateMipmaps=true;
    made.minFilter=T.LinearMipmapLinearFilter;
    made.magFilter=T.LinearFilter;
    made.needsUpdate=true;
  } else missing.add("image "+id);
  if(made) {
    made.colorSpace=srgb;
    made.wrapS=made.wrapT=T.RepeatWrapping;
    made.anisotropy=8;
  }
  return keep(pictures,id,made);
}

const shapes={
  Block:()=>new T.BoxGeometry(1,1,1),
  Ball:()=>new T.SphereGeometry(.5,32,20),
  Cylinder:()=>new T.CylinderGeometry(.5,.5,1,32).rotateZ(-Math.PI/2),
  // Classic Roblox R6 head: rounded vertical cylinder inside unit bounds [-0.5, 0.5].
  Head:()=>{
    const profile=[
      new T.Vector2(0,-.5),
      new T.Vector2(.34,-.5),
      new T.Vector2(.46,-.44),
      new T.Vector2(.5,-.32),
      new T.Vector2(.5,.32),
      new T.Vector2(.46,.44),
      new T.Vector2(.34,.5),
      new T.Vector2(0,.5),
    ];
    const shape=new T.LatheGeometry(profile,24);
    return shape;
  },
  // The tall side of a wedge is at its back, +Z.
  WedgePart:()=>{
    const p=[[-.5,-.5,-.5],[.5,-.5,-.5],[-.5,-.5,.5],[.5,-.5,.5],[-.5,.5,.5],[.5,.5,.5]];
    const sides=[[0,1,3],[0,3,2],[2,3,5],[2,5,4],[0,4,5],[0,5,1],[0,2,4],[1,5,3]];
    const shape=new T.BufferGeometry();
    shape.setAttribute("position",new T.Float32BufferAttribute(sides.flatMap(s=>s.flatMap(i=>p[i])),3));
    shape.setAttribute("uv",new T.Float32BufferAttribute(new Array(48).fill(0),2));
    shape.computeVertexNormals();
    return shape;
  },
};
function plain(kind) {
  if(!shapes[kind]) { missing.add("the exact shape of a "+kind); kind="Block"; }
  if(!meshes.has(kind)) {
    const shape=shapes[kind]();
    shape.setAttribute("color",new T.Float32BufferAttribute(new Array(shape.attributes.position.count*3).fill(1),3));
    keep(meshes,kind,shape);
  }
  return meshes.get(kind);
}

const rough={Metal:.22,DiamondPlate:.42,CorrodedMetal:.7,Foil:.3,Glass:.08,Ice:.2,SmoothPlastic:.45,Plastic:.6,Marble:.35,Neon:1};
async function paint(part) {
  const map=part.picture && await picture(part.picture),neon=part.material==="Neon",clear=part.clear ?? 0;
  const glow=part.glow && await picture(part.glow[0]);
  const normal=part.normal && await picture(part.normal),orm=part.orm && await picture(part.orm);
  if(normal) normal.colorSpace=T.NoColorSpace;
  if(orm) orm.colorSpace=T.NoColorSpace;
  const shine=neon ? 0 : part.shine ?? 0;
  let roughness=rough[part.material] ?? .85,metalness=part.material==="Metal" ? .84 : 0;
  if(shine>0) {
    roughness=Math.min(roughness,.35-.2*shine);
    metalness=Math.max(metalness,shine*.7);
  }
  const material=new T.MeshStandardMaterial({
    vertexColors:true,map:map || null,normalMap:normal || null,
    roughnessMap:orm || null,metalnessMap:orm || null,
    roughness:orm ? 1 : roughness,metalness:orm ? 1 : metalness,
    envMap:orm || metalness ? environment : null,envMapIntensity:(orm ? 1 : metalness)*gleam,
    transparent:clear>0 || part.alpha==="Transparency",opacity:1-clear,depthWrite:clear<.5,side:part.both ? T.DoubleSide : T.FrontSide,
  });
  if(part.alpha==="Transparency") material.alphaTest=.02;
  if(glow) {
    material.emissiveMap=glow;
    material.emissive=color(part.glow[2]);
    material.emissiveIntensity=part.glow[1];
  }
  const studs=part.studs==="top" || part.studs==="all" ? part.studs : null;
  const studVert=studs ? `#include <begin_vertex>
#ifdef USE_INSTANCING
vec3 studScale=vec3(length(instanceMatrix[0].xyz),length(instanceMatrix[1].xyz),length(instanceMatrix[2].xyz));
#else
vec3 studScale=vec3(1.0);
#endif
vStudPos=(position+0.5)*studScale;
vLocalNormal=normal;` : null;
  const studFrag=studs ? `
{
  vec3 an=abs(vLocalNormal);
  vec2 studUv=an.y>=max(an.x,an.z) ? vStudPos.xz : (an.x>=an.z ? vStudPos.zy : vStudPos.xy);
  vec2 fw=fwidth(studUv);
  float pixelScale=max(fw.x,fw.y);
  float studMask=${studs==="all" ? "step(0.35,max(max(an.x,an.z),vLocalNormal.y))" : "step(0.35,vLocalNormal.y)"};
  float studFade=studMask*(1.0-smoothstep(0.18,0.50,pixelScale));
  if(studFade>0.001) {
    vec2 cell=fract(studUv)-0.5;
    vec2 p=abs(cell);
    float edgeDist=max(p.x,p.y);
    // Match Roblox's classic square stud proportions (~0.46 stud wide with a thin bevel).
    float corner=max(0.025-abs(p.x-p.y),0.0);
    float d=edgeDist+corner*corner/(4.0*0.025);
    float aa=max(0.65*pixelScale,0.003);
    float cap=1.0-smoothstep(0.175-aa,0.175+aa,d);
    float base=1.0-smoothstep(0.23-aa,0.23+aa,d);
    float shadow=1.0-smoothstep(0.23-aa,0.265+aa,d)-base;
    // Local +Z points down the top face, while +Y points up the sides.
    float up=an.y>=max(an.x,an.z) ? -1.0 : 1.0;
    float blend=max(0.03,aa);
    float xFace=smoothstep(-blend,blend,p.x-p.y);
    float light=mix(up*sign(cell.y),-sign(cell.x),xFace);
    float seam=smoothstep(0.475-aa,0.50+aa,edgeDist)*(1.0-smoothstep(0.04,0.18,pixelScale));
    float studShade=1.0+0.05*cap+(base-cap)*light*0.24-shadow*0.16-seam*0.05;
    diffuseColor.rgb*=mix(1.0,studShade,studFade);
  }
}` : "";
  material.onBeforeCompile=shader=>{
    shader.uniforms.tint={value:color(part.tint ?? [1,1,1])};
    if(studs) {
      shader.vertexShader="varying vec3 vStudPos;\nvarying vec3 vLocalNormal;\n"+shader.vertexShader
        .replace("#include <begin_vertex>",studVert);
    }
    // An overlaid picture covers the part's color by its own alpha, instead of being multiplied.
    shader.fragmentShader="uniform vec3 tint;\n"+(studs ? "varying vec3 vStudPos;\nvarying vec3 vLocalNormal;\n" : "")+shader.fragmentShader
      .replace("#include <map_fragment>","")
      .replace("#include <color_fragment>",`diffuseColor.rgb*=vColor.rgb;
#ifdef USE_MAP
vec4 pic=texture2D(map,vMapUv);
${part.alpha==="Transparency" ? "diffuseColor.rgb*=pic.rgb*tint; diffuseColor.a*=pic.a;" :
  part.alpha==="TintMask" ? "diffuseColor.rgb=mix(pic.rgb,pic.rgb*diffuseColor.rgb,pic.a);" : "diffuseColor.rgb=mix(diffuseColor.rgb,pic.rgb*tint,pic.a);"}
#endif${studFrag}`)
      // The hemisphere already lights the shade of every part. The reflections only add their shine.
      .replace("#include <lights_fragment_maps>","vec3 shade=irradiance;\n#include <lights_fragment_maps>\nirradiance=shade;")
      .replace("#include <emissivemap_fragment>",(neon ? "totalEmissiveRadiance+=diffuseColor.rgb*3.2; diffuseColor.rgb*=.15;\n" : "")+"#include <emissivemap_fragment>")
      // The glow would spread a single broken pixel over the whole picture.
      .replace("#include <dithering_fragment>","if(any(isnan(gl_FragColor)) || any(isinf(gl_FragColor))) gl_FragColor=vec4(diffuseColor.rgb*.5,1.); gl_FragColor.rgb=min(gl_FragColor.rgb,vec3(12.));");
  };
  material.customProgramCacheKey=()=>[part.alpha,neon,part.studs ?? ""].join();
  return material;
}

// Where the sun stands, from the clock and the latitude, the way Roblox turns its sky.
function sunAt(clock,latitude) {
  const a=clock/12*Math.PI,tilt=(23.5-latitude)*Math.PI/180;
  return new T.Vector3(Math.sin(a),-Math.cos(a),0).applyAxisAngle(new T.Vector3(1,0,0),tilt).normalize();
}

const flash=(map,light,extra={})=>new T.ShaderMaterial({
  uniforms:{map:{value:map},light:{value:light},fogColor:{value:new T.Color()},fogDensity:{value:0}},transparent:true,depthWrite:false,side:T.DoubleSide,
  blending:T.CustomBlending,blendSrc:T.OneFactor,blendDst:T.OneMinusSrcAlphaFactor,
  vertexShader:"attribute vec4 ink; varying vec4 vInk; varying vec2 vUv; void main(){vInk=ink;vUv=uv;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}",
  fragmentShader:`uniform sampler2D map; uniform float light; varying vec4 vInk; varying vec2 vUv;
void main(){vec4 c=${map ? "texture2D(map,vUv)" : "vec4(1.)"}*vInk; gl_FragColor=vec4(min(c.rgb*c.a,vec3(12.)),c.a*(1.-light));}`,...extra});

function strip(points,uvs,inks,index,material) {
  const shape=new T.BufferGeometry();
  shape.setAttribute("position",new T.Float32BufferAttribute(points,3));
  shape.setAttribute("uv",new T.Float32BufferAttribute(uvs,2));
  shape.setAttribute("ink",new T.Float32BufferAttribute(inks,4));
  shape.setIndex(index);
  const made=new T.Mesh(shape,material);
  made.frustumCulled=false;
  return made;
}

async function beam(b,eye) {
  const from=matrix(b.from),to=matrix(b.to),axis=(m,i)=>new T.Vector3().setFromMatrixColumn(m,i).normalize();
  const p0=axis(from,3).setFromMatrixPosition(from),p3=new T.Vector3().setFromMatrixPosition(to);
  const p1=p0.clone().addScaledVector(axis(from,0),b.curve[0]),p2=p3.clone().addScaledVector(axis(to,0),-b.curve[1]);
  const curve=new T.CubicBezierCurve3(p0,p1,p2,p3),n=Math.max(1,b.segments),points=[],uvs=[],inks=[],index=[];
  for(let i=0;i<=n;i++) {
    const t=i/n,p=curve.getPoint(t),way=curve.getTangent(t);
    const side=b.faces ? way.clone().cross(eye.clone().sub(p)).normalize() : axis(from,1).lerp(axis(to,1),t).normalize();
    const half=(b.width[0]+(b.width[1]-b.width[0])*t)/2,ink=color(at(b.color,t)),alpha=1-at(b.clear,t)[0];
    for(const s of [-1,1]) {
      points.push(...p.clone().addScaledVector(side,half*s).toArray());
      uvs.push((s+1)/2,b.mode==="Stretch" ? t*(b.length ?? 1) : t*curve.getLength()/(b.length || 1));
      inks.push(ink.r*b.bright,ink.g*b.bright,ink.b*b.bright,alpha);
    }
    if(i<n) index.push(i*2,i*2+1,i*2+2,i*2+1,i*2+3,i*2+2);
  }
  return strip(points,uvs,inks,index,flash(b.picture && await picture(b.picture),b.light));
}

// As many sparks as fly on average, each at a random moment of its life.
async function sparks(s,seed,right,up) {
  const roll=dice(seed+1),range=([a,b])=>a+(b-a)*roll(),frame=matrix(s.frame),turn=new T.Matrix4().extractRotation(frame);
  const count=Math.round(s.rate*(s.life[0]+s.life[1])/2),points=[],uvs=[],inks=[],index=[];
  const ways={Top:[0,1,0],Bottom:[0,-1,0],Front:[0,0,-1],Back:[0,0,1],Right:[1,0,0],Left:[-1,0,0]};
  for(let i=0;i<count;i++) {
    const life=range(s.life),t=roll(),age=life*t;
    let start,way=vec(ways[s.side] ?? ways.Top);
    if(s.ball) {
      start=new T.Vector3(roll()-.5,roll()-.5,roll()-.5).normalize();
      way=start.clone();
      start.multiplyScalar(.5*(s.shell ? 1 : Math.cbrt(roll())));
    } else start=new T.Vector3(roll()-.5,roll()-.5,roll()-.5);
    start.multiply(vec(s.size)).applyMatrix4(frame);
    const x=(roll()*2-1)*s.spread[0]*Math.PI/180,y=(roll()*2-1)*s.spread[1]*Math.PI/180;
    if(!s.ball) way.applyEuler(new T.Euler(Math.abs(way.x)>.5 ? 0 : x,Math.abs(way.x)>.5 ? x : 0,y));
    way.applyMatrix4(turn);
    const slow=s.drag*Math.LN2,run=slow>0 ? (1-Math.exp(-slow*age))/slow : age;
    const p=start.addScaledVector(way,range(s.speed)*run).addScaledVector(vec(s.pull),slow>0 ? (age-run)/slow : age*age/2);
    const half=at(s.width,t)[0]/2,a=range(s.turn)*Math.PI/180,ink=color(at(s.color,t)),alpha=1-at(s.clear,t)[0],base=points.length/3;
    if(half<=0 || alpha<=0) continue;
    for(const [u,v] of [[-1,-1],[1,-1],[1,1],[-1,1]]) {
      const cu=u*Math.cos(a)-v*Math.sin(a),cv=u*Math.sin(a)+v*Math.cos(a);
      points.push(...p.clone().addScaledVector(right,cu*half).addScaledVector(up,cv*half).toArray());
      uvs.push((u+1)/2,(1-v)/2);
      inks.push(ink.r*s.bright,ink.g*s.bright,ink.b*s.bright,alpha);
    }
    index.push(base,base+1,base+2,base,base+2,base+3);
  }
  return strip(points,uvs,inks,index,flash(s.picture && await picture(s.picture),s.light));
}

// The six pictures of the sky box, the way tools/sky.py draws them: U to the right, V up.
const sides=[
  (u,v)=>[-1,v,-u],(u,v)=>[1,v,u],(u,v)=>[v,1,-u],(u,v)=>[u,-1,v],(u,v)=>[-u,v,1],(u,v)=>[u,v,-1],
];
async function heaven(scene,data,sun,eye,daylight) {
  // At night the sky box is almost black. Thick air covers it with its own color.
  const thick=data.air ? .85*T.MathUtils.smoothstep(data.air.density,.27,.42) : 0;
  const night=(1-daylight)*(1-thick),group=new T.Group(),shade=new T.Color(.007,.009,.02).lerp(new T.Color(1,1,1),daylight);
  const add=(points,uvs,index,map,options)=>{
    const shape=new T.BufferGeometry();
    shape.setAttribute("position",new T.Float32BufferAttribute(points,3));
    shape.setAttribute("uv",new T.Float32BufferAttribute(uvs,2));
    shape.setIndex(index);
    const made=new T.Mesh(shape,new T.MeshBasicMaterial({map,side:T.DoubleSide,depthTest:false,depthWrite:false,fog:false,toneMapped:false,...options}));
    made.frustumCulled=false;
    made.renderOrder=-10+group.children.length*.1;
    group.add(made);
  };
  if(data.sky) {
    for(const [i,id] of data.sky.sides.entries()) {
      const map=id && await picture(id);
      if(!map) continue;
      add([[-1,1],[1,1],[1,-1],[-1,-1]].flatMap(([u,v])=>sides[i](u,v).map(x=>x*3000)),[0,0,1,0,1,1,0,1],[0,1,2,0,2,3],map,{color:shade});
      map.wrapS=map.wrapT=T.ClampToEdgeWrapping;
    }
    if(thick>0) {
      const dome=new T.SphereGeometry(2900,48,24),at=dome.attributes.position,inks=[];
      const near=color(data.air.color),far=color(data.air.decay),toward=new T.Vector3(sun.x,0,sun.z).normalize(),p=new T.Vector3();
      for(let i=0;i<at.count;i++) {
        p.fromBufferAttribute(at,i).normalize();
        inks.push(...far.clone().lerp(near,.5+.5*p.dot(toward)).multiplyScalar(.3+.7*daylight).toArray(),thick*(1-.45*Math.max(p.y,0)));
      }
      dome.setAttribute("color",new T.Float32BufferAttribute(inks,4));
      // three.js draws whatever is not marked as transparent first, so this stays behind the garden.
      const veil=new T.Mesh(dome,new T.MeshBasicMaterial({vertexColors:true,blending:T.CustomBlending,side:T.BackSide,depthTest:false,depthWrite:false,fog:false,toneMapped:false}));
      veil.frustumCulled=false;
      veil.renderOrder=-9.2;
      group.add(veil);
    }
    const stars=new T.BufferGeometry(),roll=dice(5),spots=[];
    for(let i=0;i<data.sky.stars;i++) {
      const p=new T.Vector3(roll()*2-1,roll()*2-1,roll()*2-1);
      if(p.length()<1) spots.push(...p.normalize().multiplyScalar(2900).toArray());
    }
    stars.setAttribute("position",new T.Float32BufferAttribute(spots,3));
    if(night>0) {
      const field=new T.Points(stars,new T.PointsMaterial({size:1.6,sizeAttenuation:false,color:0xffffff,transparent:true,opacity:night*.8,depthWrite:false,fog:false}));
      field.renderOrder=-9;
      group.add(field);
    }
    for(const [id,size,way] of [[data.sky.sun,data.sky.sunSize,sun],[data.sky.moon,data.sky.moonSize,sun.clone().negate()]]) {
      const map=id && way.y>-.15 && await picture(id);
      if(!map) continue;
      const half=2800*Math.tan(size*Math.PI/360),x=new T.Vector3(0,1,0).cross(way).normalize(),y=way.clone().cross(x);
      add([[-1,1],[1,1],[1,-1],[-1,-1]].flatMap(([u,v])=>way.clone().multiplyScalar(2800).addScaledVector(x,u*half).addScaledVector(y,v*half).toArray()),
        [0,0,1,0,1,1,0,1],[0,1,2,0,2,3],map,{transparent:true,depthTest:true,blending:T.AdditiveBlending});
      group.children.at(-1).renderOrder=-8;
    }
  }
  group.position.copy(eye);
  scene.add(group);
}

const faces={Front:[0,0,-1],Back:[0,0,1],Right:[1,0,0],Left:[-1,0,0],Top:[0,1,0],Bottom:[0,-1,0]};
async function sign(s) {
  if(!s.file) return null;
  const n=vec(faces[s.face]),up=Math.abs(n.y)>.5 ? new T.Vector3(0,0,n.y>0 ? -1 : 1) : new T.Vector3(0,1,0);
  const right=up.clone().cross(n),size=vec(s.size),reach=v=>Math.abs(v.x*size.x)+Math.abs(v.y*size.y)+Math.abs(v.z*size.z);
  const shape=new T.PlaneGeometry(reach(right),reach(up));
  const uv=shape.attributes.uv;
  for(let i=0;i<uv.count;i++) uv.setY(i,1-uv.getY(i));
  const map=await picture(null,s.file,Boolean(s.cached));
  const made=new T.Mesh(shape,new T.MeshBasicMaterial({map,transparent:true,depthWrite:false,polygonOffset:true,polygonOffsetFactor:-2}));
  if(!s.cached) made.userData.tempMap=map;
  const local=new T.Matrix4().makeBasis(right,up,n).setPosition(n.clone().multiplyScalar(reach(n)/2+.01));
  made.matrixAutoUpdate=false;
  made.matrix.copy(matrix(s.frame).multiply(local));
  return made;
}

let target,screen,panel,finish,bare;
// Bake a single reflection map for all shots, with a bright horizon and a warm key light.
function reflections() {
  const studio=new T.Scene(),dome=new T.SphereGeometry(10,48,24);
  const sky=new T.ShaderMaterial({
    side:T.BackSide,
    vertexShader:`varying vec3 ray;
      void main(){ray=position;gl_Position=projectionMatrix*modelViewMatrix*vec4(position,1.);}`,
    fragmentShader:`varying vec3 ray;
      void main(){
        vec3 d=normalize(ray);
        vec3 ground=mix(vec3(.26,.33,.16),vec3(.08,.085,.055),smoothstep(-.7,-.08,d.y));
        vec3 sky=mix(vec3(1.65,1.55,1.35),vec3(.52,.77,1.13),smoothstep(.06,.85,d.y));
        float sun=max(dot(d,normalize(vec3(-.6,.48,.65))),0.);
        gl_FragColor=vec4(mix(ground,sky,smoothstep(-.06,.065,d.y))+vec3(7.,5.8,4.)*pow(sun,95.),1.);
      }`,
  });
  studio.add(new T.Mesh(dome,sky));
  const generator=new T.PMREMGenerator(renderer);
  const map=generator.fromScene(studio,0,.1,20,{size:128});
  generator.dispose();
  dome.dispose();
  sky.dispose();
  return map.texture;
}

function start(options) {
  local=options.local;
  folder=options.assets;
  if(renderer) return device;
  renderer=new T.WebGLRenderer({antialias:false,preserveDrawingBuffer:true});
  renderer.debug.onShaderError=(gl,program,vertexShader,fragmentShader)=>{
    const detail=[gl.getProgramInfoLog(program),gl.getShaderInfoLog(vertexShader),gl.getShaderInfoLog(fragmentShader)]
      .map(s=>String(s || "").trim()).filter(Boolean).join(" | ") || "shader compilation failed";
    if(missing) missing.add("shader error: "+detail);
    console.error("world.js shader error:",detail);
  };
  renderer.shadowMap.enabled=true;
  renderer.shadowMap.type=T.PCFShadowMap;
  renderer.toneMapping=T.NoToneMapping;
  document.body.append(renderer.domElement);
  environment=reflections();
  finish=new T.ShaderMaterial({
    uniforms:{map:{value:null},tint:{value:new T.Vector3(1,1,1)},lift:{value:0},contrast:{value:0},full:{value:0},exposure:{value:1}},
    vertexShader:"varying vec2 vUv; void main(){vUv=uv;gl_Position=vec4(position.xy,0.,1.);}",
    fragmentShader:`uniform sampler2D map; uniform vec3 tint; uniform float lift,contrast,full,exposure; varying vec2 vUv;
void main(){
  vec3 c=texture2D(map,vUv).rgb,b=vec3(0.);
  for(int i=2;i<7;i++) b+=max(textureLod(map,vUv,float(i)).rgb-1.,0.);
  c=(c+b*.22)*exposure;
  c=pow(clamp(c,0.,1.),vec3(1./2.2));
  c=(c-.5)*(1.+contrast)+.5+lift;
  c=mix(vec3(dot(c,vec3(.299,.587,.114))),c,1.+full)*tint;
  gl_FragColor=vec4(clamp(c,0.,1.),1.);
}`,depthTest:false,depthWrite:false});
  screen=new T.Scene();
  panel=new T.Mesh(new T.PlaneGeometry(2,2),finish);
  panel.frustumCulled=false;
  screen.add(panel);
  bare=new T.ShaderMaterial({
    uniforms:{map:{value:null},tint:{value:new T.Vector3(1,1,1)},solid:{value:1}},vertexShader:finish.vertexShader,
    fragmentShader:`uniform sampler2D map; uniform vec3 tint; uniform float solid; varying vec2 vUv;
void main(){
  vec4 c=texture2D(map,vUv);
  vec3 seen=pow(clamp(c.rgb/max(c.a,.001),0.,1.),vec3(1./2.2))*tint;
  gl_FragColor=vec4(seen*c.a*solid,c.a*solid);
}`,depthTest:false,depthWrite:false,blending:T.NoBlending});
  return device=renderer.getContext().getParameter(renderer.getContext().getExtension("WEBGL_debug_renderer_info")?.UNMASKED_RENDERER_WEBGL ?? 7937);
}

function look({frame,fov},w,h) {
  const camera=new T.PerspectiveCamera(fov,w/h,.1,6000);
  camera.matrixAutoUpdate=false;
  camera.matrix.copy(matrix(frame));
  camera.updateMatrixWorld(true);
  return camera;
}

// Same shape and paint in one go.
async function solids(scene,list) {
  // Three uses scene intensity for implicit maps. Only reflective parts opt in explicitly.
  if(list.some(p=>p.material==="Metal" || p.shine || p.orm)) {
    scene.environment=environment;
    scene.environmentIntensity=0;
  }
  const groups=new Map();
  for(const part of list) {
    const key=JSON.stringify([part.mesh ?? part.shape,part.picture,part.normal,part.orm,part.alpha,part.tint,part.glow,part.clear,part.both,part.flat,part.shine,rough[part.material],part.material==="Neon",part.material==="Metal",part.studs ?? null]);
    if(!groups.has(key)) groups.set(key,[]);
    groups.get(key).push(part);
  }
  const needMeshes=new Set(),needPics=new Set();
  for(const parts of groups.values()) {
    const [first]=parts;
    if(first.mesh && !meshes.has(first.mesh)) needMeshes.add(first.mesh);
    if(first.picture && !pictures.has(first.picture)) needPics.add(first.picture);
    if(first.glow && !pictures.has(first.glow[0])) needPics.add(first.glow[0]);
  }
  if(needMeshes.size || needPics.size) {
    await Promise.all([...[...needMeshes].map(mesh),...[...needPics].map(id=>picture(id))]);
  }
  for(const parts of groups.values()) {
    const [first]=parts,shape=first.mesh ? await mesh(first.mesh) : plain(first.shape ?? "Block");
    if(!shape) continue;
    const made=new T.InstancedMesh(shape,await paint(first),parts.length);
    parts.forEach((part,i)=>{
      made.setMatrixAt(i,matrix(part.frame).scale(vec(part.size)));
      made.setColorAt(i,color(part.color));
    });
    made.castShadow=!first.flat && !(first.clear>.3);
    made.receiveShadow=true;
    made.frustumCulled=false;
    scene.add(made);
  }
}

function clean(scene) {
  scene.traverse(o=>{
    // Instanced meshes share the shapes in meshes. Every other shape was made for this shot.
    if(o.isInstancedMesh) o.dispose(); else o.geometry?.dispose();
    // A light also frees its shadow map.
    if(o.isLight) o.dispose();
    if(o.userData?.tempMap?.dispose) o.userData.tempMap.dispose();
    if(o.material?.dispose) o.material.dispose();
  });
}

// Draws one shot in a scene of its own. Also after an error, frees what only that shot used and
// leaves the renderer ready for the next one.
const once=draw=>async (...options)=>{
  missing=new Set();
  const scene=new T.Scene(),alpha=renderer.getClearAlpha();
  try { return await draw(scene,...options); } finally {
    renderer.setRenderTarget(null);
    renderer.setClearColor(0,alpha);
    renderer.shadowMap.enabled=true;
    panel.material=finish;
    clean(scene);
  }
};

// A ViewportFrame: its parts in its own light, on nothing. Roblox draws no shadows in it.
async function portrait(scene,data,w,h) {
  const camera=look(data.camera,w,h);
  gleam=1;
  await solids(scene,data.parts);
  const lamp=new T.DirectionalLight(color(data.light),Math.PI);
  lamp.position.copy(vec(data.way)).multiplyScalar(-1);
  scene.add(lamp,new T.AmbientLight(color(data.ambient),Math.PI));
  const own=new T.WebGLRenderTarget(w,h,{type:T.HalfFloatType,samples:4});
  try {
    renderer.shadowMap.enabled=false;
    renderer.setClearColor(0,0);
    renderer.setPixelRatio(1);
    renderer.setSize(w,h);
    renderer.setRenderTarget(own);
    renderer.render(scene,camera);
    renderer.setRenderTarget(null);
    bare.uniforms.map.value=own.texture;
    bare.uniforms.tint.value=vec(data.tint);
    bare.uniforms.solid.value=1-data.clear;
    panel.material=bare;
    renderer.render(screen,camera);
    const picture=renderer.domElement.toDataURL("image/png").split(",")[1];
    return {picture,missing:[...missing]};
  } finally {
    bare.uniforms.map.value=null;
    own.dispose();
  }
}

async function show(scene,data,w,h) {
  const view=matrix(data.camera.frame),eye=new T.Vector3().setFromMatrixPosition(view);
  const camera=look(data.camera,w,h),ahead=new T.Vector3(0,0,-1).transformDirection(view);
  const light=data.light,sun=sunAt(light.clock,light.latitude),day=sun.y>0,way=day ? sun.clone() : sun.clone().negate();
  // The strengths match pictures of the game in Studio at noon, at night and at four hours of the
  // morning. A low sun is orange, also just below the horizon. The sky lights the shade.
  const daylight=T.MathUtils.smoothstep(sun.y,-.25,.15);
  gleam=.04+.96*daylight;
  await solids(scene,data.parts);
  const height=T.MathUtils.clamp(sun.y/.45,0,1),moon=T.MathUtils.smoothstep(-sun.y,.05,.25);
  const lamp=new T.DirectionalLight(new T.Color(1,.5+.5*height,.15+.85*height).lerp(new T.Color(.26,.42,1),moon),light.bright*T.MathUtils.lerp(1.7+.9*height,.26,moon));
  const focus=eye.clone().addScaledVector(new T.Vector3(ahead.x,Math.min(ahead.y,0),ahead.z).normalize(),70);
  focus.y=0;
  lamp.position.copy(focus).addScaledVector(way,400);
  lamp.target.position.copy(focus);
  lamp.castShadow=true;
  lamp.shadow.mapSize.set(4096,4096);
  Object.assign(lamp.shadow.camera,{left:-130,right:130,top:130,bottom:-130,near:1,far:900});
  lamp.shadow.bias=-.0004;
  lamp.shadow.normalBias=.06;
  lamp.shadow.radius=2.5;
  scene.add(lamp,lamp.target);
  const low=color(light.shade),high=color(light.ambient);
  scene.add(new T.HemisphereLight(high,low.lerp(high,.5),.6+6*daylight-1.7*height));
  // The strongest ones for this view.
  const lamps=data.lamps.map(l=>({...l,near:l.bright*l.reach/(eye.distanceTo(vec(l.at))+10)})).sort((a,b)=>b.near-a.near);
  if(lamps.length>28) missing.add(`${lamps.length-28} of ${lamps.length} lamps, the weakest from here`);
  for(const l of lamps.slice(0,28)) {
    const made=new T.PointLight(color(l.color),l.bright*5.5,l.reach,.1);
    made.position.copy(vec(l.at));
    scene.add(made);
  }
  if(data.air) {
    const air=color(data.air.color).lerp(color(data.air.decay),.25);
    scene.fog=new T.FogExp2(air.multiplyScalar(.1+.9*daylight),data.air.density**2*.0075);
    scene.background=air;
  } else scene.background=new T.Color(.45,.65,.9);
  await heaven(scene,data,sun,eye,daylight);
  for(const b of data.beams) scene.add(await beam(b,eye));
  const right=new T.Vector3().setFromMatrixColumn(view,0),up=new T.Vector3().setFromMatrixColumn(view,1);
  for(const [i,s] of data.sparks.entries()) scene.add(await sparks(s,i,right,up));
  for(const s of data.signs) { const made=await sign(s); if(made) scene.add(made); }

  if(!target || target.width!==w || target.height!==h) {
    target?.dispose();
    target=new T.WebGLRenderTarget(w,h,{type:T.HalfFloatType,samples:4,generateMipmaps:true,minFilter:T.LinearMipmapLinearFilter});
  }
  renderer.setPixelRatio(1);
  renderer.setSize(w,h);
  renderer.setRenderTarget(target);
  renderer.render(scene,camera);
  renderer.setRenderTarget(null);
  const tone=data.tone ?? {tint:[1,1,1],bright:0,contrast:0,color:0};
  Object.assign(finish.uniforms.tint,{value:vec(tone.tint)});
  finish.uniforms.lift.value=tone.bright;
  finish.uniforms.contrast.value=tone.contrast+.055*(1-daylight);
  finish.uniforms.full.value=tone.color+.1;
  finish.uniforms.exposure.value=2**(light.exposure ?? 0);
  finish.uniforms.map.value=target.texture;
  renderer.render(screen,camera);
  const picture=renderer.domElement.toDataURL("image/png").split(",")[1];
  // Which of the labels that don't stay on top are behind something.
  const hidden=data.labels.map((l,i)=>{
    if(l.prompt || l.top) return -1;
    const at=vec(l.at),away=at.distanceTo(eye);
    const ray=new T.Raycaster(eye,at.sub(eye).normalize(),.1,away-.2);
    return ray.intersectObjects(scene.children.filter(o=>o.isInstancedMesh && o.castShadow)).length ? i : -1;
  }).filter(i=>i>=0);
  return {picture,hidden,missing:[...missing]};
}
window.world={start,show:once(show),portrait:once(portrait)};
