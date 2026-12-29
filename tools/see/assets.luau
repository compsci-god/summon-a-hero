--!strict
-- `lune run tools/see/assets.luau <place>` prints the IDs of every model and picture in a place.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local place = roblox.deserializePlace(fs.readFile(process.args[1]))
local found = { mesh = {}, image = {} } :: { [string]: { [string]: string } }
local function add(kind: string, value: any)
	local id = string.match(tostring(value), "(%d%d%d%d%d%d%d%d%d+)")
	if id then
		found[kind][id] = id
	end
end
local pictures = {
	SurfaceAppearance = { "ColorMap", "EmissiveMaskContent" },
	MeshPart = { "TextureID" },
	Beam = { "Texture" },
	ParticleEmitter = { "Texture" },
}
for _, item: any in place:GetDescendants() do
	if item.ClassName == "MeshPart" then
		add("mesh", item.MeshId)
	elseif item.ClassName == "ModuleScript" then
		for id in string.gmatch(item.Source, "rbxassetid://(%d+)") do
			add("image", id)
		end
	end
	for _, name in pictures[item.ClassName] or {} do
		pcall(function()
			add("image", item[name])
		end)
	end
end
print(serde.encode("json", found))
