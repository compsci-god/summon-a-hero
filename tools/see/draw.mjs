// Turns the pictures saved by play.luau into one web page: every GUI object becomes a box with the
// same place, size, colors, font and art as in Roblox.
import {closeSync,existsSync,openSync,readFileSync,readSync,readdirSync,statSync} from "node:fs";
import {join} from "node:path";
import {pathToFileURL} from "node:url";

const clamp=x=>Math.round(Math.max(0,Math.min(1,x))*255);
const color=(c,alpha=1)=>`rgba(${clamp(c[0])},${clamp(c[1])},${clamp(c[2])},${+alpha.toFixed(3)})`;
const length=(scale,offset)=>scale ? `calc(${+(scale*100).toFixed(4)}% + ${+offset.toFixed(3)}px)` : `${+offset.toFixed(3)}px`;
const escape=s=>String(s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;").replace(/\n/g,"<br>");
const rich=s=>escape(s)
  .replace(/&lt;font color=&quot;(#[0-9a-f]{6})&quot;&gt;/gi,'<span style="color:$1">')
  .replace(/&lt;\/font&gt;/g,"</span>").replace(/&lt;(\/?[biu])&gt;/g,"<$1>");
const fontFiles={FredokaOne:"FredokaOne-Regular.ttf",BuilderSansMedium:"BuilderSans-Medium.otf",
  BuilderSans:"BuilderSans-Regular.otf",BuilderSansBold:"BuilderSans-Bold.otf",
  Merriweather:"Merriweather-Regular.ttf"};

// The fonts come with Roblox Studio.
function findFonts() {
  const versions=join(process.env.LOCALAPPDATA ?? "","Roblox","Versions");
  if(!existsSync(versions)) return null;
  const folders=readdirSync(versions).map(v=>join(versions,v,"content","fonts"))
    .filter(f=>existsSync(join(f,fontFiles.FredokaOne)));
  return folders.sort((a,b)=>statSync(b).mtimeMs-statSync(a).mtimeMs)[0] ?? null;
}

// A PNG's size is in its first 24 bytes. The render server draws many times, so known files are remembered.
const pngSizes=new Map();
function pngSize(file) {
  const {mtimeMs,size}=statSync(file),known=pngSizes.get(file);
  if(known?.mtimeMs===mtimeMs && known.size===size) return known;
  const head=Buffer.alloc(24),opened=openSync(file,"r");
  let read;
  try { read=readSync(opened,head,0,24,0); } finally { closeSync(opened); }
  if(read<24) throw Error(file+" is not a complete PNG.");
  const found={mtimeMs,size,w:head.readUInt32BE(16),h:head.readUInt32BE(20)};
  pngSizes.set(file,found);
  return found;
}

// Which image file is behind each Roblox image ID, read from the code that uploaded it.
function findArt(root,uploads) {
  const read=file=>existsSync(join(root,file)) ? readFileSync(join(root,file),"utf8") : "";
  const files=new Map([["TRAITS_ID","TraitIcons.png"],["JARS_ID","UiTrophies.png"]]);
  for(const [,constant,file] of read("tools/ui-upload.mjs").matchAll(/constant:"(\w+)",file:"([^"]+)"/g)) files.set(constant,file);
  const art=new Map();
  function register(id,name) {
    if(!name) return;
    const file=[join(uploads,"UI",name),join(uploads,"Art",name)].find(existsSync);
    if(!file) return;
    const {w,h}=pngSize(file);
    art.set(id,{url:pathToFileURL(file).href,w,h});
  }
  register("local://TrophyIcons.png","TrophyIcons.png");
  register("local://UiDock.png","UiDock.png");
  register("local://UiHud.png","UiHud.png");
  register("local://UiShortcuts.png","UiShortcuts.png");
  register("local://UiHotbar.png","UiHotbar.png");
  for(const [,constant,id] of read("src/client/ui/Atlas.luau").matchAll(/local (\w+_ID) = "rbxassetid:\/\/(\d+)"/g)) {
    register(id,files.get(constant));
  }
  return art;
}

// Runs in the page. Gives every scaled text the largest size that fits its box, in whole steps down
// from its largest allowed size. Larger text never needs less room, so a binary search finds it.
function fitTexts() {
  const known=new Map();
  for(const e of document.querySelectorAll("[data-fit]")) {
    const s=e.firstElementChild,[lo,hi]=e.dataset.fit.split(",").map(Number);
    const floor=Math.max(4,lo||4),top=Math.min(100,hi||100);
    const use=step=>{ e.style.fontSize=(top-step)/1.21+"px"; e.style.lineHeight=top-step+"px"; };
    // The box of an automatically sized object grows with its text, so only fixed boxes share a result.
    let key;
    if(e.style.position==="absolute") {
      const c=getComputedStyle(e);
      key=JSON.stringify([s.outerHTML,e.dataset.fit,e.clientWidth,e.clientHeight,c.width,c.height,c.padding,
        c.fontFamily,c.fontWeight,c.whiteSpace,c.textAlign,c.justifyContent,c.alignItems]);
      if(known.has(key)) { use(known.get(key)); continue; }
    }
    let step=0,last=Math.max(0,Math.ceil(top-floor));
    while(step<last) {
      const middle=(step+last)>>1;
      use(middle);
      if(s.scrollWidth>e.clientWidth || s.offsetHeight>e.clientHeight) step=middle+1; else last=middle;
    }
    use(step);
    if(key) known.set(key,step);
  }
}

// Everything on one page. A shot of a sign has a size and no screen of its own around it.
export function draw(shots,{root,uploads,columns,longest}) {
  const fonts=findFonts();
  const art=findArt(root,uploads);
  const missing=new Set();
  if(!fonts) missing.add("the game font, because Roblox Studio is not installed here. Text is wider or narrower than in the game");
  let filters=0,real=false; // real: the garden runs too, so a 3D window without a picture is empty

  const list=value=>Array.isArray(value) ? value : [];
  const find=(node,type)=>list(node.children).find(c=>c.class===type);
  const sides=node=>{
    const p=find(node,"UIPadding")?.props;
    return p && ["PaddingTop","PaddingRight","PaddingBottom","PaddingLeft"].map(k=>length(...(p[k] ?? [0,0]))).join(" ");
  };
  // Interpolates a UIGradient's color and transparency keypoints, with Offset projected onto Rotation.
  function gradientStops(node) {
    const colors=node.props.Color ?? [[0,1,1,1],[1,1,1,1]];
    const fades=Array.isArray(node.props.Transparency) ? node.props.Transparency : [[0,0],[1,0]];
    const at=(points,t)=>{
      const i=Math.max(1,points.findIndex(p=>p[0]>=t)),a=points[i-1],b=points[i];
      const f=b[0]===a[0] ? 0 : Math.max(0,Math.min(1,(t-a[0])/(b[0]-a[0])));
      return a.slice(1).map((v,j)=>v+(b[j+1]-v)*f);
    };
    const deg=node.props.Rotation ?? 0,rad=deg*Math.PI/180;
    const [ox,oy]=node.props.Offset ?? [0,0],shift=ox*Math.cos(rad)+oy*Math.sin(rad);
    const stops=[...new Set([...colors,...fades].map(p=>p[0]))].sort((a,b)=>a-b);
    return {deg,stops:stops.map(t=>({at:+(t+shift).toFixed(4),rgb:at(colors,t),alpha:1-at(fades,t)[0]}))};
  }
  // A UIGradient multiplies what is under it.
  function gradient(node,base,alpha) {
    const {deg,stops}=gradientStops(node);
    return `linear-gradient(${deg+90}deg,${stops.map(s=>
      `${color(s.rgb.map((v,i)=>v*base[i]),alpha*s.alpha)} ${+(s.at*100).toFixed(2)}%`).join(",")})`;
  }

  function picture(p,fade) {
    const alpha=1-(p.ImageTransparency ?? 0);
    if(!p.Image || alpha<=0) return "";
    const sheet=art.get(p.Image) ?? art.get(String(p.Image).match(/\d+/)?.[0]);
    if(!sheet) {
      missing.add("the image "+p.Image);
      return `<div style="position:absolute;inset:0;border:1px dashed #f0f;color:#f0f;font:10px sans-serif;overflow:hidden">image</div>`;
    }
    const [x,y]=p.ImageRectOffset ?? [0,0],[rw,rh]=p.ImageRectSize ?? [0,0];
    const w=rw||sheet.w,h=rh||sheet.h,[r,g,b]=p.ImageColor3 ?? [1,1,1],id="f"+(++filters),box=`${x} ${y} ${w} ${h}`;
    const fit={Fit:"xMidYMid meet",Crop:"xMidYMid slice"}[p.ScaleType] ?? "none";
    let defs=`<filter id="${id}" color-interpolation-filters="sRGB"><feColorMatrix values="${r} 0 0 0 0 0 ${g} 0 0 0 0 0 ${b} 0 0 0 0 0 ${alpha} 0"/></filter>`;
    let body=`<svg x="${x}" y="${y}" width="${w}" height="${h}" viewBox="${box}"><image href="${sheet.url}" width="${sheet.w}" height="${sheet.h}" filter="url(#${id})"/></svg>`;
    if(fade) {
      const {deg,stops}=gradientStops(fade);
      const cs=stops.map(s=>`<stop offset="${+(s.at*100).toFixed(2)}%" stop-color="${color(s.rgb,1)}"/>`).join("");
      const ts=stops.map(s=>`<stop offset="${+(s.at*100).toFixed(2)}%" stop-color="#fff" stop-opacity="${+s.alpha.toFixed(3)}"/>`).join("");
      const tf=`gradientTransform="rotate(${deg} .5 .5)"`;
      defs+=`<linearGradient id="gc${id}" x1="0" y1=".5" x2="1" y2=".5" ${tf}>${cs}</linearGradient>`+
        `<linearGradient id="gt${id}" x1="0" y1=".5" x2="1" y2=".5" ${tf}>${ts}</linearGradient>`+
        `<mask id="ma${id}" mask-type="alpha">${body}</mask>`+
        `<mask id="mt${id}"><rect x="${x}" y="${y}" width="${w}" height="${h}" fill="url(#gt${id})"/></mask>`;
      body=`<g mask="url(#mt${id})"><g style="isolation:isolate">${body}<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="url(#gc${id})" style="mix-blend-mode:multiply" mask="url(#ma${id})"/></g></g>`;
    }
    return `<svg style="position:absolute;inset:0;width:100%;height:100%;z-index:0" viewBox="${box}" preserveAspectRatio="${fit}">${defs}${body}</svg>`;
  }

  function words(node,flows,stroke,fade) {
    const p=node.props,empty=node.class==="TextBox" && !p.Text,text=empty ? p.PlaceholderText : p.Text;
    const alpha=1-(p.TextTransparency ?? 0);
    if(!text) return "";
    const cap=find(node,"UITextSizeConstraint")?.props;
    const minSize=cap?.MinTextSize ?? 1,maxSize=cap?.MaxTextSize ?? 100;
    const size=Math.max(minSize,Math.min(maxSize,p.TextSize ?? 8)),x=p.TextXAlignment ?? "Center",y=p.TextYAlignment ?? "Center";
    const side={Left:"flex-start",Top:"flex-start",Right:"flex-end",Bottom:"flex-end"};
    const face=p.FontFace ?? p.Font ?? "FredokaOne";
    if(!fontFiles[face]) missing.add("the font "+face);
    const base=(empty ? p.PlaceholderColor3 : p.TextColor3) ?? [0,0,0];
    const shared=[`padding:${sides(node) || 0}`,"display:flex",`justify-content:${side[x] ?? "center"}`,`align-items:${side[y] ?? "center"}`,
      `text-align:${x.toLowerCase()}`,`white-space:${p.TextWrapped ? "pre-wrap" : "pre"}`,"overflow-wrap:break-word",
      `font-family:${face},FredokaOne,sans-serif`,`font-size:${size/1.21}px`,`line-height:${size*(p.LineHeight ?? 1)}px`,"z-index:0"];
    const pos=flows ? "position:relative;width:100%;height:100%" : "position:absolute;inset:0";
    const cut=p.TextTruncate && p.TextTruncate!=="None" ? "overflow:hidden;text-overflow:ellipsis;" : "";
    const span=`<span style="${cut}${p.TextWrapped || cut ? "max-width:100%" : ""}">${p.RichText ? rich(text) : escape(text)}</span>`;
    const fit=p.TextScaled ? ` data-fit="${minSize},${maxSize}"` : "";
    if(fade && alpha>0) {
      const fill=[pos,...shared,`background:${gradient(fade,base,alpha)}`,
        "-webkit-background-clip:text","background-clip:text","color:transparent","-webkit-text-fill-color:transparent"];
      const rim=stroke ? `<div class="t"${fit} style="${["position:absolute;inset:0",...shared,"color:transparent",`-webkit-text-stroke:${stroke[1]*2}px ${stroke[0]}`].join(";")}">${span}</div>` : "";
      return `${rim}<div class="t"${fit} style="${fill.join(";")}">${span}</div>`;
    }
    const style=[pos,...shared,`color:${color(base,alpha)}`];
    if(stroke && alpha>0) style.push(`-webkit-text-stroke:${stroke[1]*2}px ${stroke[0]}`);
    return `<div class="t"${fit} style="${style.join(";")}">${span}</div>`;
  }

  const drawn=new Set(["Frame","TextLabel","TextButton","TextBox","ImageLabel","ImageButton","ScrollingFrame","ViewportFrame","CanvasGroup"]);
  function object(node,place) {
    const p=node.props;
    if(node.class==="Folder") return list(node.children).map(c=>object(c,place)).join("");
    if(!drawn.has(node.class)) return "";
    const [xs,xo,ys,yo]=p.Size ?? [0,0,0,0],[ls,lo,ts,to]=p.Position ?? [0,0,0,0],[ax,ay]=p.AnchorPoint ?? [0,0];
    const auto=p.AutomaticSize ?? "",wide=auto.includes("X"),tall=auto.includes("Y");
    const style=[];
    if(place.layout) style.push("position:relative","flex:none",`order:${p.LayoutOrder ?? 0}`);
    else style.push(place.grows ? "position:relative;grid-area:1/1" : "position:absolute",`left:${length(ls,lo)}`,`top:${length(ts,to)}`);
    if(place.cell) style.push(`width:${length(place.cell[0],place.cell[1])}`,`height:${length(place.cell[2],place.cell[3])}`);
    else style.push(wide ? `width:max-content;min-width:${length(xs,xo)}` : `width:${length(xs,xo)}`,
      tall ? `height:max-content;min-height:${length(ys,yo)}` : `height:${length(ys,yo)}`);
    const limit=find(node,"UISizeConstraint")?.props;
    if(limit?.MaxSize?.[0]<1e6) style.push(`max-width:${limit.MaxSize[0]}px`);
    if(limit?.MaxSize?.[1]<1e6) style.push(`max-height:${limit.MaxSize[1]}px`);
    if(limit?.MinSize) style.push(`min-width:${limit.MinSize[0]}px`,`min-height:${limit.MinSize[1]}px`);
    const shape=find(node,"UIAspectRatioConstraint");
    if(shape) style.push(`aspect-ratio:${shape.props.AspectRatio ?? 1}`,shape.props.DominantAxis==="Height" ? "width:auto" : "height:auto");
    const zoom=find(node,"UIScale")?.props.Scale ?? 1,moves=[];
    if(!place.layout && (ax || ay)) moves.push(`translate(${-ax*100}%,${-ay*100}%)`);
    if(zoom!==1) moves.push(`scale(${zoom})`);
    if(p.Rotation) moves.push(`rotate(${p.Rotation}deg)`);
    if(moves.length) style.push(`transform:${moves.join(" ")}`,`transform-origin:${zoom!==1 ? `${ax*100}% ${ay*100}%` : "center"}`);
    style.push(`z-index:${p.ZIndex ?? 1}`,"isolation:isolate");
    const corner=find(node,"UICorner")?.props.CornerRadius ?? (find(node,"UICorner") && [0,8]);
    if(corner) style.push(`border-radius:${corner[0] ? corner[0]*100+"%" : corner[1]+"px"}`);
    const isText=node.class.startsWith("Text"),fade=list(node.children).find(c=>c.class==="UIGradient" && c.props.Enabled!==false);
    const back=p.BackgroundColor3 ?? [.64,.635,.647],solid=1-(p.BackgroundTransparency ?? 0);
    if(solid>0) style.push(`background:${fade ? gradient(fade,back,solid) : color(back,solid)}`);
    const borders=[];
    let outline=null;
    for(const s of list(node.children).filter(c=>c.class==="UIStroke" && c.props.Enabled!==false)) {
      const ink=color(s.props.Color ?? [0,0,0],1-(s.props.Transparency ?? 0)),width=s.props.Thickness ?? 1;
      if(isText && (s.props.ApplyStrokeMode ?? "Contextual")==="Contextual") outline=[ink,width];
      else borders.push(`0 0 0 ${width}px ${ink}`);
    }
    if(borders.length) style.push(`box-shadow:${borders.join(",")}`);
    // A corner also rounds the picture of an image.
    if(p.ClipsDescendants || ["ScrollingFrame","CanvasGroup"].includes(node.class) || (corner && node.class.startsWith("Image"))) style.push("overflow:hidden");
    let inside=node.class.startsWith("Image") ? picture(p,fade) : "";
    if(isText) inside+=words(node,wide || tall,outline,fade);
    if(node.class==="ViewportFrame") {
      if(node.picture) inside+=`<img src="${node.picture}" style="position:absolute;inset:0;width:100%;height:100%;border-radius:inherit">`;
      else if(!real) {
        missing.add("3D models inside a window. A grey field marks them");
        inside+=`<div class="unseen">3D view</div>`;
      }
    }
    let bar="";
    if(node.class==="ScrollingFrame" && p.CanvasSize?.[3]>0) {
      bar=`<div data-canvas="${p.CanvasSize[3]}" style="position:absolute;right:0;top:0;width:${p.ScrollBarThickness ?? 12}px;height:0;z-index:99999;background:${color(p.ScrollBarImageColor3 ?? [0,0,0],1-(p.ScrollBarImageTransparency ?? 0))}"></div>`;
    }
    return `<div title="${escape(p.Name)}" style="${style.join(";")}">${inside}${children(node,wide,tall,isText)}${bar}</div>`;
  }

  function children(node,wide,tall,isText) {
    const row=find(node,"UIListLayout"),grid=find(node,"UIGridLayout"),layout=(row ?? grid)?.props;
    const free=!isText && !layout,grows=free && (wide || tall),padding=sides(node);
    const body=list(node.children).map(c=>object(c,{layout:!!layout,cell:grid?.props.CellSize,grows})).join("");
    if(!body) return "";
    const pad=padding ? `padding:${padding};` : "";
    if(grows) return `<div style="position:relative;display:grid;${tall ? "width:100%;grid-template-columns:100%" : "height:100%;grid-template-rows:100%"};${pad}">${body}</div>`;
    const place=wide || tall ? "position:relative;width:100%;height:100%;" : "position:absolute;inset:0;";
    if(!layout) return padding && node.class!=="TextBox" ? `<div style="position:absolute;inset:${padding}">${body}</div>` : body;
    const sideways=grid || layout.FillDirection==="Horizontal";
    const x={Center:"center",Right:"flex-end"}[layout.HorizontalAlignment] ?? "flex-start";
    const y={Center:"center",Bottom:"flex-end"}[layout.VerticalAlignment] ?? "flex-start";
    const gap=row ? (layout.Padding?.[1] ?? 0)+"px" : `${layout.CellPadding?.[3] ?? 5}px ${layout.CellPadding?.[1] ?? 5}px`;
    return `<div style="${place}display:flex;flex-direction:${sideways ? "row" : "column"};${grid ? `flex-wrap:wrap;align-content:${y};` : ""}`+
      `justify-content:${sideways ? x : y};align-items:${sideways ? y : x};gap:${gap};${pad}">${body}</div>`;
  }

  // Roblox's own buttons, so that anything under them shows.
  const own=screen=>`<div class="own" style="left:12px;top:7px;width:44px;height:44px"></div><div class="own" style="left:64px;top:7px;width:136px;height:44px"></div>`+
    (screen.input==="Touch" ? `<div class="own" style="left:${screen.w*.06}px;bottom:${screen.h*.08}px;width:110px;height:110px"></div>` : "");
  // Labels that hang in the world, and the action prompts the way Roblox draws them.
  function floating({world,labels,screen:{w,h,input}}) {
    const f=world.camera.frame,axis=i=>[f[3+i],f[6+i],f[9+i]],dot=(a,b)=>a[0]*b[0]+a[1]*b[1]+a[2]*b[2];
    return labels.map(l=>{
      const way=l.at.map((v,i)=>v-f[i]),[ox,oy,oz]=l.offset ?? [0,0,0],deep=-dot(way,axis(2))-oz;
      if(deep<.1 || Math.hypot(...way)>(l.far ?? 1e6)) return null;
      const stud=h/2/Math.tan(world.camera.fov*Math.PI/360)/deep;
      const x=w/2+(dot(way,axis(0))+ox)*stud,y=h/2-(dot(way,axis(1))+oy)*stud;
      if(l.prompt) {
        const {action,object:name,key,button}=l.prompt,sign=input==="Touch" ? "" : input==="Gamepad" ? button.replace("Button","") : key;
        return {deep,html:`<div title="${escape(action)}" class="prompt" style="left:${x+l.shift[0]}px;top:${y+l.shift[1]}px"><b>${escape(sign)}</b><p><i>${escape(name)}</i>${escape(action)}</p></div>`};
      }
      const wide=l.size[0]*stud+l.size[1],tall=l.size[2]*stud+l.size[3];
      return {deep,html:`<div title="${escape(l.tree.props.Name)}" style="position:absolute;left:${x-wide/2+l.shift[0]*wide}px;top:${y-tall/2-l.shift[1]*tall}px;width:${wide}px;height:${tall}px;isolation:isolate">`+
        `${list(l.tree.children).map(c=>object(c,{})).join("")}</div>`};
    }).filter(Boolean).sort((a,b)=>b.deep-a.deep).map(l=>l.html).join("");
  }

  function screen(shot) {
    const {w,h}=shot.screen;
    real=!!shot.labels;
    if(shot.sign) return list(shot.tree.children).map(c=>object(c,{})).join("");
    const guis=list(shot.tree.children).filter(g=>g.class==="ScreenGui").map(g=>{
      const insets=g.props.ScreenInsets ?? "CoreUISafeInsets",jump=g.props.Name==="TouchGui";
      const box=insets==="None" ? "inset:0" : insets==="TopbarSafeInsets" ? "left:208px;right:0;top:0;height:58px" : "left:0;right:0;bottom:0;top:58px";
      const body=jump ? list(g.children).map(c=>{
        const [,,,]=c.props.Position,[xs,xo,ys,yo]=c.props.Position;
        return `<div class="own" style="left:${length(xs,xo)};top:${length(ys,yo)};width:${c.props.Size[1]}px;height:${c.props.Size[3]}px"></div>`;
      }).join("") : list(g.children).map(c=>object(c,{})).join("");
      return `<div style="position:absolute;${box};z-index:${(g.props.DisplayOrder ?? 0)+100};isolation:isolate">${body}</div>`;
    }).join("");
    return `${shot.labels ? floating(shot) : ""}${list(shot.tree.children).length ? own(shot.screen) : ""}${guis}`;
  }

  // Each flow on each screen is one group, in as many columns as keep it largest when it is shown
  // with its longest side at that many pixels.
  const gap=16,title=34,groups=[],screens=[];
  for(const shot of shots) {
    const last=groups.at(-1)?.of;
    if(last && last[0].flow===shot.flow && last[0].screen.name===shot.screen.name) last.push(shot);
    else groups.push({of:[shot]});
  }
  let width=0,y=0,html="";
  for(const group of groups) {
    const {of}=group,{w,h}=of[0].screen;
    const size=n=>({width:n*(w+gap)+gap,height:Math.ceil(of.length/n)*(title+h+gap)});
    const shown=n=>Math.min(1,longest/Math.max(size(n).width,size(n).height));
    const n=Math.min(of.length,columns ?? of.reduce((best,_,i)=>shown(i+1)>shown(best) ? i+1 : best,1));
    group.box={x:0,y,...size(n)};
    of.forEach((shot,i)=>{
      const x=gap+i%n*(w+gap),top=y+Math.floor(i/n)*(title+h+gap);
      html+=`<div class="name" style="left:${x}px;top:${top}px">${escape(`${shot.step}. ${shot.title}, ${shot.screen.name}`)}</div>`+
        `<div class="screen" style="${shot.sign ? "background:none;" : shot.behind ? `background:url('${shot.behind}');` : ""}left:${x}px;top:${top+title}px;width:${w}px;height:${h}px">${screen(shot)}</div>`;
      screens.push({x,y:top+title,width:w,height:h});
    });
    width=Math.max(width,group.box.width);
    y+=group.box.height;
  }
  const faces=fonts ? Object.entries(fontFiles).filter(([,f])=>existsSync(join(fonts,f)))
    .map(([name,f])=>`@font-face{font-family:${name};src:url("${pathToFileURL(join(fonts,f)).href}")}`).join("") : "";
  const page=`<!doctype html><meta charset="utf-8"><style>${faces}
*{margin:0;box-sizing:border-box}body{${shots[0].sign ? "" : "background:#23252d;"}width:${width}px;height:${y}px;position:relative}
.name{position:absolute;color:#fff;font:18px/34px "Segoe UI",sans-serif;white-space:pre}
.screen{position:absolute;overflow:hidden;isolation:isolate;background:linear-gradient(#7fb6e6 45%,#5f8f4c 45%)}
.own{position:absolute;border-radius:60px;background:rgba(20,20,24,.55)}
.prompt{position:absolute;transform:translate(-50%,-50%);display:flex;align-items:center;height:72px;padding-right:24px;border-radius:8px;background:rgba(18,18,18,.8);color:#fff;font:19px/22px BuilderSansMedium,"Segoe UI",sans-serif;white-space:pre}
.prompt b{display:grid;place-items:center;min-width:30px;height:30px;margin:0 21px;border:2px solid #fff;border-radius:6px;font:14px BuilderSansBold,"Segoe UI",sans-serif}
.prompt i{display:block;font-size:14px;line-height:18px;font-style:normal;color:#b3b3b3}
.unseen{position:absolute;inset:0;display:grid;place-items:center;background:#555;color:#fff;font:14px sans-serif}
.t{paint-order:stroke fill;-webkit-text-stroke-linejoin:round}</style>${html}
<script>const ready=document.fonts.ready.then(()=>{
for(const bar of document.querySelectorAll("[data-canvas]")){const h=bar.parentElement.clientHeight,c=+bar.dataset.canvas;if(c>h)bar.style.height=h*h/c+"px"}
(${fitTexts})();
})</script>`;
  return {page,width,height:y,groups,screens,missing:[...missing]};
}
