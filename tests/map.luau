--!strict
-- A preview is the shared place's map with this branch's code in it.
local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local function new(class: string, name: string, parent: any?): any
	local item = roblox.Instance.new(class)
	item.Name = name
	item.Parent = parent
	return item
end

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(bytes: string): string
	local out = {}
	for at = 1, #bytes, 3 do
		local a, b, c = bytes:byte(at, at + 2)
		local bits = a * 65536 + (b or 0) * 256 + (c or 0)
		for digit = 3, 0, -1 do
			local missing = (digit == 0 and not c) or (digit == 1 and not b)
			local index = bits // 64 ^ digit % 64 + 1
			table.insert(out, if missing then "=" else alphabet:sub(index, index))
		end
	end
	return table.concat(out)
end

local codeFile, mapFile, outFile =
	".cache/map-code.rbxl", ".cache/map-test.json", ".cache/map-out.rbxl"
local function join(code: any, map: any): (any, any)
	fs.writeFile(codeFile, roblox.serializePlace(code))
	fs.writeFile(mapFile, serde.encode("json", map))
	local run = process.exec("lune", { "run", "tools/map.luau", codeFile, mapFile, outFile })
	assert(run.ok, run.stderr)
	return roblox.deserializePlace(fs.readFile(outFile)), serde.decode("json", run.stdout)
end

local function code(): any
	local place = roblox.Instance.new("DataModel")
	new("Folder", "Shared", place:GetService("ReplicatedStorage")):SetAttribute("From", "branch")
	new("StarterPlayerScripts", "StarterPlayerScripts", place:GetService("StarterPlayer"))
	return place
end

local orchard = new("Folder", "Orchard")
local part = new("Part", "Bed", orchard)
part.CFrame = roblox.CFrame.new(1, 2, 3)
new("ObjectValue", "Link", orchard).Value = part
local old = new("Folder", "Shared")
old:SetAttribute("From", "shared place")
local model =
	roblox.serializeModel({ orchard, old, new("Folder", "Templates"), new("Folder", "Extra") })
local map = {
	model = base64(model),
	containers = {
		{
			path = { "Workspace" },
			roots = { { name = "Orchard", class = "Folder" } },
			properties = {},
			attributes = { Season = { kind = "string", value = "winter" } },
		},
		{
			path = { "ReplicatedStorage" },
			roots = {
				{ name = "Shared", class = "Folder" },
				{ name = "Templates", class = "Folder" },
			},
			properties = {},
			attributes = {},
		},
		{
			path = { "StarterPlayer", "StarterPlayerScripts" },
			roots = { { name = "Extra", class = "Folder" } },
			properties = {},
			attributes = {},
		},
		{
			path = { "Lighting" },
			roots = {},
			properties = {
				Brightness = { kind = "number", value = 3 },
				Ambient = { kind = "Color3", value = { 1, 0.5, 0 } },
				NotAProperty = { kind = "number", value = 1 },
			},
			attributes = {},
		},
	},
} :: any

local place, report = join(code(), map)
local world = place:GetService("Workspace")
assert(world.Orchard.Bed.CFrame == roblox.CFrame.new(1, 2, 3))
assert(world.Orchard.Link.Value == world.Orchard.Bed, "Links inside the map stay intact")
assert(world:GetAttribute("Season") == "winter")
local storage = place:GetService("ReplicatedStorage")
assert(#storage:GetChildren() == 2 and storage.Templates)
assert(
	storage.Shared:GetAttribute("From") == "branch",
	"The branch's code wins over the shared place"
)
assert(place:GetService("StarterPlayer").StarterPlayerScripts.Extra)
local lighting = place:GetService("Lighting")
assert(lighting.Brightness == 3 and lighting.Ambient == roblox.Color3.new(1, 0.5, 0))
assert(
	#report.skipped == 1 and report.skipped[1] == "Lighting.NotAProperty",
	"Lost settings are named"
)

-- Revisions from before the map moved to Roblox keep their own.
local early = code()
new("Folder", "Orchard", early:GetService("Workspace")):SetAttribute("Own", true)
local kept, keptReport = join(early, map)
assert(kept:GetService("Workspace").Orchard:GetAttribute("Own") and keptReport.own)
