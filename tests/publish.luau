--!strict
-- What every merge does to a place on Roblox, on a copy with things in it that Git doesn't know.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

local place = roblox.Instance.new("DataModel")
local saves: { boolean } = {}
local atSave: (publish: boolean) -> () = function() end
local services: any = {
	HttpService = {
		JSONEncode = function(_, value)
			return serde.encode("json", value)
		end,
		JSONDecode = function(_, text)
			return serde.decode("json", text)
		end,
	},
	AssetService = {
		SavePlaceAsync = function(_, options)
			atSave(not options.SaveWithoutPublish)
			table.insert(saves, not options.SaveWithoutPublish)
		end,
	},
}
local sync = luau.load(fs.readFile("tools/publish/sync.luau"), {
	debugName = "sync.luau",
	environment = {
		game = {
			GetService = function(_, name)
				return services[name] or place:GetService(name)
			end,
			FindFirstChild = function(_, name)
				return place:FindFirstChild(name)
			end,
		},
		Instance = roblox.Instance,
		Enum = roblox.Enum,
	},
	injectGlobals = true,
})()

local function add(class: string, name: string, parent: any, source: string?): any
	local item = roblox.Instance.new(class)
	item.Name = name
	if source then
		(item :: any).Source = source
	end
	item.Parent = parent
	return item
end
local storage: any = place:GetService("ReplicatedStorage")
local player: any =
	add("StarterPlayerScripts", "StarterPlayerScripts", place:GetService("StarterPlayer"))
add("ModuleScript", "Lights", storage, "made in Studio")
local shared = add("Folder", "Shared", storage)
add("ModuleScript", "Rules", shared, "old")
add("ModuleScript", "Same", shared, "same")
add("Model", "Orchard", place:GetService("Workspace"))

local function node(class: string, name: string, source: string?, children: { any }?): any
	return { class = class, name = name, source = source, children = children or {} }
end
local containers: { any } = {
	{
		path = { "ReplicatedStorage" },
		items = {
			node("RemoteEvent", "Moment"),
			node(
				"Folder",
				"Shared",
				nil,
				{ node("ModuleScript", "Rules", "new"), node("ModuleScript", "Same", "same") }
			),
		},
	},
	{
		path = { "StarterPlayer", "StarterPlayerScripts" },
		items = {
			node("LocalScript", "Client", "start", { node("ModuleScript", "Hud", "hud") }),
		},
	},
}
containers[2].items[1].disabled = false

local function expect(...: string)
	local changes, expected = sync(containers), { ... }
	table.sort(changes)
	table.sort(expected)
	local list = table.concat(changes, ", ")
	assert(list == table.concat(expected, ", "), list)
end

-- The first merge brings the code and leaves alone what isn't in Git.
local rules = shared.Rules
expect(
	"created ReplicatedStorage.Moment",
	"created StarterPlayer.StarterPlayerScripts.Client",
	"changed ReplicatedStorage.Shared.Rules"
)
assert(#saves == 2 and not saves[1] and saves[2])
assert(shared.Rules == rules and rules.Source == "new", "Replaced instead of changed")
assert(player.Client.Hud.Source == "hud" and storage.Moment.ClassName == "RemoteEvent")
assert(storage.Lights.Source == "made in Studio" and place:GetService("Workspace").Orchard)

-- The same code again publishes nothing.
expect()
assert(#saves == 2)

-- Edits made in Studio give way to Git, but are saved as a version first.
rules.Source = "by hand"
add("ModuleScript", "Stray", shared, "by hand")
atSave = function(publish)
	assert(
		(rules.Source == "new") == publish and (shared:FindFirstChild("Stray") == nil) == publish
	)
end
expect("changed ReplicatedStorage.Shared.Rules", "removed ReplicatedStorage.Shared.Stray")
assert(#saves == 4)

-- What main no longer has goes away, also outside of its folders.
atSave = function() end
table.remove(containers[1].items, 1)
table.remove(containers[1].items[1].children, 2)
containers[2].items[1] = node("ModuleScript", "Client", "a different kind")
expect(
	"created StarterPlayer.StarterPlayerScripts.Client",
	"removed StarterPlayer.StarterPlayerScripts.Client",
	"removed ReplicatedStorage.Moment",
	"removed ReplicatedStorage.Shared.Same"
)
assert(player.Client.ClassName == "ModuleScript" and #player:GetChildren() == 1)
assert(storage.Lights and not storage:FindFirstChild("Moment"))

-- When Roblox refuses to publish, the next run tries again although the code is already there.
rules.Source = "older"
atSave = function(publish)
	assert(not publish, "Roblox is down")
end
local ok, problem = pcall(sync, containers)
assert(not ok and tostring(problem):find("Roblox is down"))
atSave = function() end
expect("published again")
expect()
return true
