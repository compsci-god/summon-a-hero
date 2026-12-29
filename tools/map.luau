--!strict
-- Puts the saved map around a code-only place: `lune run tools/map.luau <code.rbxl> <map.json> <out.rbxl>`.
-- Where both have something of the same name, the code place wins. tools/map.mjs writes map.json.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local codeFile, mapFile, outFile = process.args[1], process.args[2], process.args[3]
-- "-" is a place without any code.
local place = if codeFile == "-"
	then roblox.Instance.new("DataModel")
	else roblox.deserializePlace(fs.readFile(codeFile))
local world = place:FindFirstChild("Workspace")
if world and world:FindFirstChild("Orchard") then
	-- Revisions from before the map moved to Roblox bring their own.
	fs.writeFile(outFile, fs.readFile(codeFile))
	print(serde.encode("json", { own = true }))
	return
end

local function decode(saved: any): any
	local kind, value = saved.kind, saved.value
	if kind == "EnumItem" then
		return (roblox.Enum :: any)[saved.enum][value]
	elseif kind == "Color3" then
		return roblox.Color3.new(value[1], value[2], value[3])
	elseif kind == "Vector3" then
		return roblox.Vector3.new(value[1], value[2], value[3])
	end
	return value
end

local digits = {}
for index = 1, 64 do
	digits[("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(index)] = index
		- 1
end
local function base64(text: string): string
	local size = #text // 4 * 3
	local out = buffer.create(size)
	for group = 0, #text // 4 - 1 do
		local a, b, c, d = text:byte(group * 4 + 1, group * 4 + 4)
		local bits = digits[a] * 262144
			+ digits[b] * 4096
			+ (digits[c] or 0) * 64
			+ (digits[d] or 0)
		buffer.writeu8(out, group * 3, bits // 65536)
		buffer.writeu8(out, group * 3 + 1, bits // 256 % 256)
		buffer.writeu8(out, group * 3 + 2, bits % 256)
	end
	local padding = #(text:match("=*$") :: string)
	return buffer.readstring(out, 0, size - padding)
end

local map = serde.decode("json", fs.readFile(mapFile))
local roots = roblox.deserializeModel(base64(map.model))
local at, count, skipped = 0, 0, {}
for _, container in map.containers do
	local target: any = place
	for step, name in container.path do
		target = if step == 1
			then place:GetService(name)
			else target:FindFirstChild(name) or (function()
				local made = roblox.Instance.new(name)
				made.Parent = target
				return made
			end)()
	end
	for name, saved in container.properties do
		local ok = pcall(function()
			target[name] = decode(saved)
		end)
		if not ok then
			table.insert(skipped, table.concat(container.path, ".") .. "." .. name)
		end
	end
	for name, saved in container.attributes do
		target:SetAttribute(name, decode(saved))
	end
	local mine = {}
	for _, child in target:GetChildren() do
		mine[child.Name] = true
	end
	for _, root in container.roots do
		at += 1
		local item = roots[at]
		assert(
			item and item.Name == root.name and item.ClassName == root.class,
			"The saved map is damaged"
		)
		if not mine[root.name] then
			count += 1 + #item:GetDescendants()
			item.Parent = target
		end
	end
end
assert(at == #roots, "The saved map is damaged")
fs.writeFile(outFile, roblox.serializePlace(place))
print(serde.encode("json", { added = count, skipped = if #skipped > 0 then skipped else nil }))
