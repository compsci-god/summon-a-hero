// The shapes and pictures behind Roblox asset IDs. Studio reads each one once, and this PC keeps it:
// an ID never changes what it shows. Reading adds nothing to the open place.
import {existsSync,mkdirSync,readdirSync,renameSync,writeFileSync} from "node:fs";
import {join} from "node:path";
import {promisify} from "node:util";
import {zstdDecompress} from "node:zlib";
import {uploads} from "../group.mjs";

const unpack=promisify(zstdDecompress);
export const folder=process.env.ROBLOX_MODELS ?? join(uploads,"Map","assets");
// <id>.mesh: number of corners and of indices, then for each corner its position, normal, place on
// the picture and color, then three corners for each triangle.
// <id>.rgba: width and height, then the pixels.
export const path=(kind,id)=>join(folder,id+(kind==="mesh" ? ".mesh" : ".rgba"));

export function missing({mesh=[],image=[]}) {
  const have=new Set(existsSync(folder) ? readdirSync(folder) : []);
  return {mesh:mesh.filter(id=>!have.has(id+".mesh")),image:image.filter(id=>!have.has(id+".rgba"))};
}

const read=(kind,ids)=>`
local assets, encoding = game:GetService("AssetService"), game:GetService("EncodingService")
local function readMesh(id)
  local mesh = assets:CreateEditableMeshAsync(Content.fromUri("rbxassetid://" .. id), { FixedSize = true })
  local corners, count, triangles, index = {}, 0, {}, {}
  for _, face in mesh:GetFaces() do
    local v, n, u, c = mesh:GetFaceVertices(face), mesh:GetFaceNormals(face), mesh:GetFaceUVs(face), mesh:GetFaceColors(face)
    for i = 1, 3 do
      local key = v[i] .. " " .. (n[i] or 0) .. " " .. (u[i] or 0) .. " " .. (c[i] or 0)
      local at = index[key]
      if not at then
        at = count
        index[key] = at
        count += 1
        corners[count] = { v[i], n[i] or 0, u[i] or 0, c[i] or 0 }
      end
      table.insert(triangles, at)
    end
  end
  local out = buffer.create(8 + count * 36 + #triangles * 4)
  buffer.writeu32(out, 0, count)
  buffer.writeu32(out, 4, #triangles)
  local at = 8
  local function put(...)
    for _, value in { ... } do buffer.writef32(out, at, value) at += 4 end
  end
  for _, corner in corners do
    local p = mesh:GetPosition(corner[1])
    local n = if corner[2] ~= 0 then mesh:GetNormal(corner[2]) else Vector3.zero
    local u = if corner[3] ~= 0 then mesh:GetUV(corner[3]) else Vector2.zero
    local c = if corner[4] ~= 0 then mesh:GetColor(corner[4]) else Color3.new(1, 1, 1)
    local a = if corner[4] ~= 0 then mesh:GetColorAlpha(corner[4]) else 1
    n, u, c = n or Vector3.zero, u or Vector2.zero, c or Color3.new(1, 1, 1)
    put(p.X, p.Y, p.Z, n.X, n.Y, n.Z, u.X, u.Y)
    for _, value in { c.R, c.G, c.B, a or 1 } do buffer.writeu8(out, at, math.round(math.clamp(value, 0, 1) * 255)) at += 1 end
  end
  for _, corner in triangles do buffer.writeu32(out, at, corner) at += 4 end
  mesh:Destroy()
  return out
end
local function readImage(id)
  local image = assets:CreateEditableImageAsync(Content.fromUri("rbxassetid://" .. id))
  local size = image.Size
  local scale = math.min(1, 512 / math.max(size.X, size.Y))
  local w, h = math.max(1, math.round(size.X * scale)), math.max(1, math.round(size.Y * scale))
  if scale < 1 then
    local small = assets:CreateEditableImage({ Size = Vector2.new(w, h) })
    small:DrawImageTransformed(Vector2.zero, Vector2.new(w / size.X, h / size.Y), 0, image,
      { CombineType = Enum.ImageCombineType.Overwrite, PivotPoint = Vector2.zero })
    image:Destroy()
    image = small
  end
  local pixels = image:ReadPixelsBuffer(Vector2.zero, Vector2.new(w, h))
  image:Destroy()
  local out = buffer.create(8 + buffer.len(pixels))
  buffer.writeu32(out, 0, w)
  buffer.writeu32(out, 4, h)
  buffer.copy(out, 8, pixels)
  return out
end
local found, left = {}, 0
for _, id in { ${ids.map(id=>`"${id}"`).join(", ")} } do
  left += 1
  task.spawn(function()
    local ok, result = pcall(${kind==="mesh" ? "readMesh" : "readImage"}, id)
    if ok then
      local small = encoding:Base64Encode(encoding:CompressBuffer(result, Enum.CompressionAlgorithm.Zstd, 9))
      found[id] = { data = buffer.tostring(small) }
    else
      found[id] = { why = tostring(result) }
    end
    left -= 1
  end)
  task.wait()
end
while left > 0 do task.wait() end
local text = game:GetService("HttpService"):JSONEncode(found)
_G.previewAssets = text
return tostring(#text)`;

// group is an open window from group.mjs. Returns why anything could not be read, by ID.
export async function fetch(group,wanted,say=()=>{}) {
  mkdirSync(folder,{recursive:true});
  const failed={},left=missing(wanted),total=left.mesh.length+left.image.length;
  let done=0;
  for(const [kind,ids] of Object.entries(left)) {
    for(let i=0;i<ids.length;i+=6) {
      const batch=ids.slice(i,i+6);
      const text=await group.long(read(kind,batch),"previewAssets");
      for(const [id,{data,why}] of Object.entries(JSON.parse(text))) {
        if(!data) { failed[id]=why; continue; }
        const file=path(kind,id),next=file+"."+process.pid;
        writeFileSync(next,await unpack(Buffer.from(data,"base64")));
        renameSync(next,file);
      }
      say(`${done+=batch.length} of ${total}`);
    }
  }
  return failed;
}
