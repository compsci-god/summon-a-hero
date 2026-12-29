--!strict
-- Prints every script and remote that Git keeps for a place, as JSON for sync.luau:
-- `lune run tools/publish/code.luau` reads build.rbxl.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local place = roblox.deserializePlace(fs.readFile("build.rbxl"))

local plain =
	{ Folder = true, RemoteEvent = true, RemoteFunction = true, UnreliableRemoteEvent = true }

local function describe(item: any): any
	local node: any = { name = item.Name, class = item.ClassName, children = {} }
	if item:IsA("LuaSourceContainer") then
		node.source = item.Source
		if item:IsA("BaseScript") then
			node.disabled = item.Disabled
			node.context = if item.RunContext then item.RunContext.Name else nil
		end
	else
		-- Anything else would arrive without its properties.
		assert(plain[item.ClassName], item:GetFullName() .. " is a " .. item.ClassName)
	end
	for _, child in item:GetChildren() do
		table.insert(node.children, describe(child))
	end
	return node
end

local containers = {}
local function collect(path: { string }, from: any)
	local items = {}
	for _, child in from:GetChildren() do
		if child.ClassName == "StarterPlayerScripts" then
			collect({ from.Name, child.Name }, child)
		else
			table.insert(items, describe(child))
		end
	end
	if #items > 0 then
		table.insert(containers, { path = path, items = items })
	end
end
for _, service in place:GetChildren() do
	collect({ service.Name }, service)
end
assert(#containers > 0, "No scripts found")
print(serde.encode("json", containers))
