--!strict
-- One player with the whole interface open: the real client screens, the server's real order
-- handling and the real farm rules, with a small lag between them. A flow plays it like a person,
-- by what is written on the buttons, and takes pictures on the way.
local Engine = require("./engine")
local Place = require("./place")
local Scene = require("./scene")
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local serde = require("@lune/serde")

export type Screen = { name: string, w: number, h: number, input: string }
local Client = {}

Client.screens = {
	desktop = { name = "desktop", w = 1456, h = 819, input = "KeyboardAndMouse" },
	hd = { name = "hd", w = 1920, h = 1080, input = "KeyboardAndMouse" },
	phone = { name = "phone", w = 844, h = 390, input = "Touch" },
	upright = { name = "upright", w = 390, h = 844, input = "Touch" },
	tablet = { name = "tablet", w = 1024, h = 768, input = "Touch" },
	gamepad = { name = "gamepad", w = 1920, h = 1080, input = "Gamepad" },
} :: { [string]: Screen }

-- One of the above, or a size such as "932x430 touch".
local function screenNamed(name: string): Screen
	local w, h, input = string.match(name, "^(%d+)x(%d+) ?(%a*)$")
	if not w then
		local preset = Client.screens[name]
		if preset then
			return preset
		end
		local names = {}
		for key in Client.screens do
			table.insert(names, key)
		end
		table.sort(names)
		error(
			"Unknown screen "
				.. name
				.. ". Use one of: "
				.. table.concat(names, ", ")
				.. ", or WxH [touch|gamepad] (e.g. 932x430 touch)",
			0
		)
	end
	return {
		name = name,
		w = tonumber(w) :: number,
		h = tonumber(h) :: number,
		input = if input == "touch"
			then "Touch"
			elseif input == "gamepad" then "Gamepad"
			else "KeyboardAndMouse",
	}
end

-- Roblox's own bar covers this much of the top, and its buttons this much of the bar.
local barHeight, barButtons = 58, 208
local lag = 0.05
local project: any = serde.decode("json" :: any, fs.readFile("default.project.json"))

local properties = {}
for name in
	string.gmatch(
		"Name Visible ZIndex Size Position AnchorPoint Rotation BackgroundColor3 "
			.. "BackgroundTransparency ClipsDescendants LayoutOrder AutomaticSize Text TextSize "
			.. "TextColor3 TextTransparency TextXAlignment TextYAlignment TextWrapped TextTruncate "
			.. "TextScaled RichText LineHeight PlaceholderText PlaceholderColor3 FontFace Font Image "
			.. "ImageColor3 ImageTransparency ImageRectOffset ImageRectSize ScaleType CornerRadius "
			.. "Color Thickness Transparency ApplyStrokeMode Enabled PaddingTop PaddingBottom "
			.. "PaddingLeft PaddingRight Padding FillDirection HorizontalAlignment VerticalAlignment "
			.. "CellSize CellPadding Scale AspectRatio MaxSize MinSize CanvasSize CanvasPosition "
			.. "MinTextSize MaxTextSize "
			.. "ScrollBarThickness ScrollBarImageColor3 ScrollBarImageTransparency DisplayOrder ScreenInsets "
			.. "DominantAxis",
		"%S+"
	)
do
	table.insert(properties, name)
end

local function plain(value: any): any
	local kind = typeof(value)
	if kind == "Color3" then
		return { value.R, value.G, value.B }
	elseif kind == "UDim2" then
		return { value.X.Scale, value.X.Offset, value.Y.Scale, value.Y.Offset }
	elseif kind == "UDim" then
		return { value.Scale, value.Offset }
	elseif kind == "Vector2" then
		return { math.min(value.X, 1e6), math.min(value.Y, 1e6) }
	elseif kind == "ColorSequence" then
		local points = {}
		for _, point in value.Keypoints do
			table.insert(points, { point.Time, point.Value.R, point.Value.G, point.Value.B })
		end
		return points
	elseif kind == "NumberSequence" then
		local points = {}
		for _, point in value.Keypoints do
			table.insert(points, { point.Time, point.Value })
		end
		return points
	elseif kind == "table" then
		return value.Name -- an Enum
	end
	return value
end

local function describe(object: any): any
	local found = {}
	for _, name in properties do
		local value = object[name]
		-- A child can share a property's name.
		if value ~= nil and not (type(value) == "table" and value.IsA) then
			found[name] = plain(value)
		end
	end
	local below = {}
	local shows = object.ClassName == "ViewportFrame" and Scene.window(object) or nil
	for _, child in object:GetChildren() do
		-- Mesh positions are not UI offsets.
		if
			object.ClassName == "ViewportFrame"
			and (child:IsA("PVInstance") or child:IsA("Camera"))
		then
			continue
		end
		if child.Visible ~= false and child.Enabled ~= false then
			table.insert(below, describe(child))
		end
	end
	return { class = object.ClassName, props = found, children = below, shows = shows }
end

local function copy(value: any): any
	if type(value) ~= "table" or value.IsA or value.EnumType ~= nil then
		return value
	end
	local made = {}
	for key, item in value do
		made[key] = copy(item)
	end
	return made
end

-- A plain figure of the usual size. Its Transform-driven poses are not shown.
local function build(new: any, character: any): any
	local tan, shirt, trousers = roblox.Color3.fromHex("E7B38B"), "3E7C4F", "35506B"
	local root
	for _, piece in
		{
			{ "HumanoidRootPart", 2, 2, 1, 0, 0 },
			{ "Torso", 2, 2, 1, 0, 0, shirt },
			{ "Head", 1.2, 1.2, 1.2, 0, 1.6 },
			{ "Left Arm", 1, 2, 1, -1.5, 0 },
			{ "Right Arm", 1, 2, 1, 1.5, 0 },
			{ "Left Leg", 1, 2, 1, -0.5, -2, trousers },
			{ "Right Leg", 1, 2, 1, 0.5, -2, trousers },
		} :: { any }
	do
		local part = new("Part")
		part.Name = piece[1]
		part.Size = roblox.Vector3.new(piece[2], piece[3], piece[4])
		part.CFrame = roblox.CFrame.new(piece[5], 3 + piece[6], 0)
		part.Color = if piece[7] then roblox.Color3.fromHex(piece[7]) else tan
		part.AssemblyLinearVelocity = roblox.Vector3.zero
		part.AssemblyMass = 1
		if piece[1] == "HumanoidRootPart" then
			part.Transparency = 1
			local hinge = new("Attachment")
			hinge.Name = "RootAttachment"
			hinge.Parent = part
			root = part
		end
		part.Parent = character
	end
	character.PrimaryPart = root
	return root
end

-- Everything that differs between a flow's pictures goes in here, in order. With a map, the real
-- server and the real garden run on it. Without one, only the screens and the orders do.
-- parts names what Features.luau has switched off and is on here. "all" is every one of them.
function Client.open(
	screen: Screen,
	shots: { any },
	flow: string,
	map: string?,
	parts: { string }?
): any
	local engine: any = Engine.new()
	local hasFarm = engine.exists("src/shared/Families")
	local hasWorld = map ~= nil or not hasFarm
	if parts and engine.exists("src/shared/Features") then
		local on, names = table.clone(engine.require("src/shared/Features")), {}
		for name in on do
			table.insert(names, name)
		end
		table.sort(names)
		for _, wanted in parts do
			if wanted ~= "all" and on[wanted] == nil then
				error("No part " .. wanted .. ". There are: " .. table.concat(names, ", "), 0)
			end
			for _, name in names do
				on[name] = on[name] or wanted == "all" or wanted == name
			end
		end
		engine.overrides["src/shared/Features"] = on
	end
	local new = engine.new
	local services = engine.services
	local base = engine.base

	local function service(name: string): any
		if not services[name] then
			services[name] = new(name)
		end
		return services[name]
	end
	base.game = {
		CreatorId = 0,
		PlaceId = 0,
		GameId = 0,
		GetService = function(_, name)
			return service(name)
		end,
		IsLoaded = function()
			return true
		end,
	}
	base.workspace = service("Workspace")
	base.game.CreatorType = base.Enum.CreatorType.User
	engine.settings.patient = hasWorld

	local storage = service("ReplicatedStorage")
	storage.Code = { Shared = engine.handle("src/shared") }
	local function createProjectRemotes(parent: any, spec: any, skipShared: boolean)
		for name, item in spec do
			if string.sub(name, 1, 1) == "$" or (skipShared and name == "Shared") then
				continue
			end
			if type(item) ~= "table" then
				continue
			end
			local className = item["$className"]
			if className == "RemoteEvent" then
				if not parent:FindFirstChild(name) then
					local remote = new("RemoteEvent")
					remote.Name = name
					remote.Parent = parent
				end
			elseif className == "Folder" then
				local folder = parent:FindFirstChild(name)
				if not folder then
					folder = new("Folder")
					folder.Name = name
					folder.Parent = parent
				end
				createProjectRemotes(folder, item, false)
			end
		end
	end
	if type(project.tree.ReplicatedStorage) == "table" then
		createProjectRemotes(storage, project.tree.ReplicatedStorage, true)
	end

	if map then
		Place.load(engine, map, {})
		if not base.workspace:FindFirstChildOfClass("Terrain") then
			new("Terrain").Parent = base.workspace
		end
	elseif not hasFarm then
		if not base.workspace:FindFirstChildOfClass("Terrain") then
			new("Terrain").Parent = base.workspace
		end
		local lighting = service("Lighting")
		lighting.ClockTime = 14
		lighting.Brightness = 2
		lighting.Ambient = roblox.Color3.fromRGB(110, 110, 120)
		lighting.OutdoorAmbient = roblox.Color3.fromRGB(130, 130, 140)
	end
	if hasFarm then
		local effects = storage:FindFirstChild("GardenEffects")
		if not effects then
			effects = new("Folder")
			effects.Name, effects.Parent = "GardenEffects", storage
		end
		local directory = ".cache/trophies/"
		if fs.isFile(directory .. "manifest.json") then
			local manifest: any = serde.decode("json", fs.readFile(directory .. "manifest.json"))
			for _, key in
				{
					"Bronze",
					"Silver",
					"Gold",
					"TrophyPedestal1",
					"TrophyPedestal2",
					"TrophyPedestal3",
				}
			do
				local pedestal = string.match(key, "^TrophyPedestal") ~= nil
				local name = if pedestal then key else "Tournament" .. key
				local entry = manifest[key] or manifest[name]
				if
					entry
					and fs.isFile(directory .. name .. ".mesh")
					and fs.isFile(directory .. name .. ".rgba")
				then
					local existing = effects:FindFirstChild(name)
					if existing then
						existing:Destroy()
					end
					local size = entry.size
					local mesh = new("MeshPart")
					mesh.Name = name
					mesh.MeshId = "local://trophies/" .. name
					mesh.TextureID = mesh.MeshId
					if pedestal then
						mesh.Material = base.Enum.Material.Slate
					else
						mesh.Material, mesh.Reflectance = base.Enum.Material.Metal, 0.3
					end
					if entry.normal and entry.orm then
						local skin = new("SurfaceAppearance")
						skin.ColorMap = mesh.TextureID
						skin.NormalMap = "local://trophies/" .. entry.normal
						skin.RoughnessMap = "local://trophies/" .. entry.orm
						skin.MetalnessMap = skin.RoughnessMap
						skin.Parent = mesh
					end
					mesh.Color = roblox.Color3.new(1, 1, 1)
					mesh.Size = roblox.Vector3.new(size[1], size[2], size[3])
					mesh.CFrame = roblox.CFrame.new(0, size[2] / 2, 0)
					mesh.Parent = effects
				end
			end
		end
		-- The pieces of the gardens, as src/server/Courtyard.luau leaves them after an import.
		local courtyard = ".cache/courtyard/"
		if fs.isFile(courtyard .. "manifest.json") then
			local kit = new("Folder")
			kit.Name, kit.Parent = "CourtyardKit", service("ServerStorage")
			local manifest: any = serde.decode("json", fs.readFile(courtyard .. "manifest.json"))
			for name, entry in manifest.pieces do
				local size, middle = entry.size, entry.middle
				local mesh = new("MeshPart")
				mesh.Name = name
				mesh.MeshId = "local://courtyard/" .. string.gsub(name, " ", "")
				mesh.Size = roblox.Vector3.new(size[1], size[2], size[3])
				mesh.CFrame = roblox.CFrame.new(middle[1], middle[2], middle[3])
				mesh.Color = roblox.Color3.new(1, 1, 1)
				-- The others wear the valley's skins, which the server puts on.
				if table.find(manifest.textures, entry.skin) then
					local skin = new("SurfaceAppearance")
					skin.ColorMap = "local://courtyard/" .. entry.skin
					skin.NormalMap = skin.ColorMap .. "Normal"
					skin.RoughnessMap = skin.ColorMap .. "ORM"
					skin.MetalnessMap = skin.RoughnessMap
					skin.Parent = mesh
				end
				mesh.Parent = kit
			end
		end
		-- What turns up around a growing tomato, straight from Blender. See tools/growing.mjs.
		for _, set in { "Common", "Vines", "Sun", "Lights" } do
			local file = directory .. "Growing" .. set .. ".json"
			if not fs.isFile(file) then
				continue
			end
			local kit: any = serde.decode("json", fs.readFile(file))
			for name, entry in kit do
				if effects:FindFirstChild(name) then
					continue
				end
				local mesh = new("MeshPart")
				mesh.Name, mesh.MeshId = name, "local://trophies/" .. name
				mesh.Material = base.Enum.Material.SmoothPlastic
				mesh.Color = roblox.Color3.new(1, 1, 1)
				mesh.DoubleSided = entry.both
				local skin = new("SurfaceAppearance")
				local maps = "local://trophies/" .. entry.skin .. "_"
				skin.ColorMap = maps .. "color"
				for _, map in entry.maps do
					if map == "normal" then
						skin.NormalMap = maps .. map
					elseif map == "orm" then
						skin.RoughnessMap, skin.MetalnessMap = maps .. map, maps .. map
					elseif map == "glow" then
						skin.EmissiveMaskContent = maps .. map
					end
				end
				if entry.clear then
					skin.AlphaMode = base.Enum.AlphaMode.Transparency
				end
				skin.Parent = mesh
				mesh.Size = roblox.Vector3.new(table.unpack(entry.size))
				mesh.CFrame = roblox.CFrame.new(table.unpack(entry.middle))
				mesh.Parent = effects
			end
		end
		if not effects:FindFirstChild("TrophyIconsAtlas") then
			local sheet = new("ImageLabel")
			sheet.Name, sheet.Image, sheet.Parent =
				"TrophyIconsAtlas", "local://TrophyIcons.png", effects
		end
		local uploads = process.env.ROBLOX_UPLOADS or "C:/Dev/roblox-uploads/AutomatoesSimulator"
		if
			not effects:FindFirstChild("DockIconsAtlas") and fs.isFile(uploads .. "/UI/UiDock.png")
		then
			local sheet = new("ImageLabel")
			sheet.Name, sheet.Image, sheet.Parent = "DockIconsAtlas", "local://UiDock.png", effects
		end
		if
			not effects:FindFirstChild("HudIconsAtlas") and fs.isFile(uploads .. "/UI/UiHud.png")
		then
			local sheet = new("ImageLabel")
			sheet.Name, sheet.Image, sheet.Parent = "HudIconsAtlas", "local://UiHud.png", effects
		end
		if
			not effects:FindFirstChild("ShortcutIconsAtlas")
			and fs.isFile(uploads .. "/UI/UiShortcuts.png")
		then
			local sheet = new("ImageLabel")
			sheet.Name, sheet.Image, sheet.Parent =
				"ShortcutIconsAtlas", "local://UiShortcuts.png", effects
		end
		if
			not effects:FindFirstChild("HotbarIconsAtlas")
			and fs.isFile(uploads .. "/UI/UiHotbar.png")
		then
			local sheet = new("ImageLabel")
			sheet.Name, sheet.Image, sheet.Parent =
				"HotbarIconsAtlas", "local://UiHotbar.png", effects
		end
	end
	local http = service("HttpService")
	http.JSONEncode = function(_, value)
		return serde.encode("json", value)
	end
	http.JSONDecode = function(_, text)
		return serde.decode("json", text)
	end
	local guidCount = 0
	http.GenerateGUID = function(_, wrapInCurlyBraces: boolean?)
		guidCount += 1
		local id = string.format("00000000-0000-4000-8000-%012X", guidCount)
		return if wrapInCurlyBraces == false then id else "{" .. id .. "}"
	end
	service("Debris").AddItem = function(_, item, seconds)
		engine.later(seconds or 10, function()
			item:Destroy()
		end)
	end
	service("AssetService").CreateMeshPartAsync = function()
		return new("MeshPart")
	end

	local players = service("Players")
	local player = new("Player")
	player.Name, player.DisplayName, player.UserId = "Tomato", "Tomato", 1
	player.CameraMinZoomDistance, player.CameraMaxZoomDistance = 0.5, 400
	player.Presence = base.Enum.PlayerPresence.Connected
	player.Parent = players
	players.GetPlayerByUserId = function(_, id)
		return if id == 1 then player else nil
	end
	players.LocalPlayer = player
	players.GetPlayers = function()
		return { player }
	end
	local gui = new("PlayerGui")
	gui.Parent = player
	gui.GetGuiObjectsAtPosition = function()
		return {}
	end
	new("Backpack").Parent = player
	local character = new("Model")
	character.Name = "Tomato"
	local root = build(new, character)
	local humanoid = new("Humanoid")
	humanoid.Health, humanoid.MoveDirection = 100, roblox.Vector3.zero
	humanoid.CameraOffset, humanoid.Sit, humanoid.Jump = roblox.Vector3.zero, false, false
	humanoid.RootPart = root
	humanoid.GetState = function()
		return base.Enum.HumanoidStateType.Running
	end
	humanoid.UnequipTools = function()
		for _, item in character:GetChildren() do
			if item.ClassName == "Tool" then
				item.Parent = player:FindFirstChild("Backpack")
				item.Unequipped:Fire()
			end
		end
	end
	local jumps = true
	humanoid.GetStateEnabled = function()
		return jumps
	end
	humanoid.SetStateEnabled = function(_, _, on)
		jumps = on
	end
	humanoid.EquipTool = function(_, tool)
		humanoid:UnequipTools()
		tool.Parent = character
	end
	humanoid.Parent = character
	character.Parent = base.workspace
	player.Character = character

	local run = service("RunService")
	run.IsStudio = function()
		return true
	end
	run.IsServer, run.IsRunning = run.IsStudio, run.IsStudio
	run.IsClient = run.IsStudio
	run.BindToRenderStep, run.UnbindFromRenderStep = engine.bind, engine.unbind
	local mouse = roblox.Vector2.zero
	local input = service("UserInputService")
	input.PreferredInput = base.Enum.PreferredInput[screen.input]
	service("UserInputService").TouchEnabled = screen.input == "Touch"
	service("GuiService").ReducedMotionEnabled = false
	service("GuiService").GetGuiInset = function()
		return roblox.Vector2.new(0, barHeight), roblox.Vector2.zero
	end
	service("TweenService").Create = function(_, object, info, goal)
		local tween = { Completed = engine.signal() }
		-- Pictures show where a movement ends. One that never ends stays where it starts.
		function tween.Play()
			if info.RepeatCount >= 0 then
				for property, value in goal do
					object[property] = value
				end
				engine.later(info.Time, function()
					tween.Completed:Fire(base.Enum.PlaybackState.Completed)
				end)
			end
		end
		function tween.Cancel() end
		tween.Pause, tween.Destroy = tween.Cancel, tween.Cancel
		return tween
	end
	local camera = new("Camera")
	camera.Parent = base.workspace
	camera.ViewportSize = roblox.Vector2.new(screen.w, screen.h)
	camera.CFrame, camera.Focus = roblox.CFrame.new(0, 20, 40), roblox.CFrame.new()
	camera.CameraType, camera.FieldOfView = base.Enum.CameraType.Custom, 70
	camera.WorldToViewportPoint = function(self: any, point: any)
		local rel = self.CFrame:PointToObjectSpace(point)
		local depth = -rel.Z
		if depth == 0 then
			return roblox.Vector3.zero, false
		end
		local size = self.ViewportSize
		local scale = size.Y / (2 * math.tan(math.rad(self.FieldOfView) / 2) * depth)
		local x = size.X / 2 + rel.X * scale
		local y = size.Y / 2 - rel.Y * scale
		return roblox.Vector3.new(x, y, depth),
			depth > 0 and x >= 0 and x < size.X and y >= 0 and y < size.Y
	end
	camera.ViewportPointToRay = function(self: any, x: number, y: number)
		local size = self.ViewportSize
		local focal = size.Y / (2 * math.tan(math.rad(self.FieldOfView) / 2))
		local direction = roblox.Vector3.new(x - size.X / 2, size.Y / 2 - y, -focal).Unit
		return roblox.Ray.new(self.CFrame.Position, self.CFrame:VectorToWorldSpace(direction))
	end
	camera.WorldToScreenPoint = function(self: any, point: any)
		local pixel, visible = self:WorldToViewportPoint(point)
		return roblox.Vector3.new(pixel.X, pixel.Y - barHeight, pixel.Z), visible
	end
	base.workspace.CurrentCamera = camera

	engine.screens(function(object: any)
		local insets = tostring(object.ScreenInsets or "")
		if string.find(insets, "TopbarSafe") then
			return { x = barButtons, y = 0, w = screen.w - barButtons, h = barHeight, s = 1 }
		elseif string.find(insets, "None") then
			return { x = 0, y = 0, w = screen.w, h = screen.h, s = 1 }
		end
		return { x = 0, y = barHeight, w = screen.w, h = screen.h - barHeight, s = 1 }
	end)
	-- Where Roblox puts the jump button.
	if screen.input == "Touch" then
		local touch = new("ScreenGui")
		touch.Name = "TouchGui"
		touch.ScreenInsets = base.Enum.ScreenInsets.None
		local small = math.min(screen.w, screen.h) <= 500
		local size = if small then 70 else 120
		local jump = new("ImageButton")
		jump.Name = "JumpButton"
		jump.BackgroundTransparency = 1
		jump.Size = roblox.UDim2.fromOffset(size, size)
		jump.Position =
			roblox.UDim2.new(1, -(size * 1.5 - 10), 1, if small then -size - 20 else -size * 1.75)
		jump.Parent = touch
		touch.Parent = gui
	end

	-- Luck is the same on every run unless a flow decides it.
	local dice = 7
	local luck: ((number) -> number)? = nil
	local chance: any = table.clone(math)
	chance.random = function(low: number?, high: number?)
		dice = (dice * 16807) % 2147483647
		if not low then
			return dice / 2147483647
		end
		local from, to = if high then low else 1, high or low
		if luck and from == 1 then
			return math.clamp(luck(to), 1, to)
		end
		return from + dice % (to - from + 1)
	end
	base.math = chance

	-- Without a map, what the screens ask of the garden answers without one.
	local busy: { (boolean) -> () } = {}
	local visits: { (boolean) -> () } = {}
	local tomatoSelects: { () -> () } = {}
	local machineSelects: { (number) -> () } = {}
	local garden = new("Model")
	garden.Name = "Plot1"
	local pickCell: (any, boolean) -> ()
	local world = {
		onPlacement = function(_, pick)
			pickCell = pick
		end,
		mousePoint = function()
			return mouse
		end,
		movement = {
			cooldown = 1,
			sprint = function() end,
			dash = function()
				return true
			end,
		},
		onBusy = function(fn)
			table.insert(busy, fn)
		end,
		onVisit = function(fn)
			table.insert(visits, fn)
		end,
		onSelectTomato = function(fn)
			table.insert(tomatoSelects, fn)
		end,
		onSelectMachine = function(fn)
			table.insert(machineSelects, fn)
		end,
		onSelectSprinkler = function(fn)
			table.insert(machineSelects, fn)
		end,
		selectTomato = function()
			for _, fn in tomatoSelects do
				engine.start(fn)
			end
		end,
		selectMachine = function(cell: number)
			for _, fn in machineSelects do
				engine.start(fn, cell)
			end
		end,
		selectSprinkler = function(cell: number)
			for _, fn in machineSelects do
				engine.start(fn, cell)
			end
		end,
		setOrbit = function(on: boolean)
			return on
		end,
		home = function()
			return garden
		end,
	}
	setmetatable(world, {
		__index = function()
			return function() end
		end,
	})
	if not map and hasFarm then
		engine.overrides["src/client/world"] = world
	end

	local function wireRemote(remote: any)
		if remote.ClassName ~= "RemoteEvent" then
			return
		end
		remote.FireServer = function(_, ...)
			local sent = table.pack(...)
			for i = 1, sent.n do
				sent[i] = copy(sent[i])
			end
			engine.later(lag, function()
				remote.OnServerEvent:Fire(player, table.unpack(sent, 1, sent.n))
			end)
		end
		remote.FireAllClients = function(_, ...)
			local sent = table.pack(...)
			for i = 1, sent.n do
				sent[i] = copy(sent[i])
			end
			engine.later(lag, function()
				remote.OnClientEvent:Fire(table.unpack(sent, 1, sent.n))
			end)
		end
		remote.FireClient = function(_, _, ...)
			remote:FireAllClients(...)
		end
	end
	for _, remote in storage:GetDescendants() do
		wireRemote(remote)
	end
	if not hasFarm then
		storage.DescendantAdded:Connect(wireRemote)
	end

	local t: any = { screen = screen.name, player = player }
	local desk: any
	local step = 0

	local function check()
		if #engine.problems > 0 then
			error(table.concat(engine.problems, "\n\n"), 0)
		end
	end
	function t.wait(seconds: number?)
		engine.advance(seconds or 0.5)
		check()
	end

	t.hasWorld = hasWorld
	local Farm: any = nil
	local Wire: any = nil
	local state: any = nil
	if hasFarm then
		Farm = engine.require("src/shared/Families")
		Wire = engine.require("src/shared/Wire")
		state = Farm.new()
		t.farm, t.rules = state, Farm
		engine.overrides["src/server/Saves"] = {
			active = function()
				return true
			end,
			open = function(_, ready)
				engine.later(lag, ready, state)
			end,
			close = function() end,
		}
	end

	-- What the server calls time. The same moment of the day on every run, until t.time.
	local since = 0
	base.workspace.GetServerTimeNow = function()
		return since + engine.now()
	end
	local function needsWorld()
		assert(hasWorld, "The 3D world is not part of this run")
	end
	-- Moves the sun: 0 to 24, as on the clock of Lighting.
	function t.time(hour: number)
		needsWorld()
		if engine.exists("src/client/world/Day") then
			local Day = engine.require("src/client/world/Day")
			local best = math.huge
			for second = 0, Day.length do
				local off = math.abs((Day.clock(second) - hour + 12) % 24 - 12)
				if off < best then
					best, since = off, second - engine.now()
				end
			end
		else
			service("Lighting").ClockTime = hour
		end
	end

	local Router: any = nil
	if hasFarm then
		if map then
			if engine.exists("src/client/world/Day") then
				t.time(service("Lighting").ClockTime)
			end
			local orders = engine.require("src/server/Orders")
			engine.overrides["src/server/Orders"] = function(...)
				desk = orders(...)
				return desk
			end
			engine.start(engine.require, "src/server")
			check()
			world = engine.require("src/client/world")
			engine.start(engine.require, "src/client")
			check()
			-- Past the flight to the garden.
			t.wait(4)
		else
			local held = new("Tool")
			engine.overrides["src/server/Inventory"] = function()
				return function() end, function()
					return held
				end, function() end
			end
			engine.start(function()
				desk = engine.require("src/server/Orders")(player, state, function(_, place)
					local spot = Wire.places[place]
					character:PivotTo(
						if spot
							then roblox.CFrame.new(spot.x, 3, spot.z)
							else roblox.CFrame.new(0, 3, 0)
					)
					return nil
				end)
				desk.garden = {
					update = function() end,
					pour = function() end,
					within = function()
						return { "Tomato" }
					end,
				}
				storage
					:FindFirstChild("Workshop").OnServerEvent
					:Connect(function(_, action, key, cell, turn, from)
						held:SetAttribute("ItemKey", if action == "Pour" then "Water" else key)
						desk.order(action, key, cell, turn, from)
					end)
				player:SetAttribute("IsAdmin", true)
				engine.require("src/client/ui").start(engine.require("src/client/ui/Store"), world)
				desk.publish("Start")
			end)
			check()
			t.wait(1)
		end
		Router = engine.require("src/client/ui/Router")
	else
		if engine.exists("src/server") then
			engine.start(engine.require, "src/server")
			check()
			t.wait(0.2)
		end
		players.PlayerAdded:Fire(player)
		player.CharacterAdded:Fire(character)
		check()
		if engine.exists("src/client") then
			engine.start(engine.require, "src/client")
			check()
		end
		t.wait(0.5)
	end

	local function visitLobbyTown()
		for _, layer in gui:GetChildren() do
			if layer.Name ~= "TouchGui" then
				layer:Destroy()
			end
		end
		engine.clear("src/client/ui")
		engine.clear("src/client/world")
		engine.clear("tools/town/scripts")
		local function freshRemote(name: string): any
			local old = storage:FindFirstChild(name)
			if old then
				old:Destroy()
			end
			local remote = new("RemoteEvent")
			remote.Name = name
			remote.Parent = storage
			return remote
		end
		local home = freshRemote("Home")
		home.FireServer = function()
			engine.later(lag, function()
				home.OnClientEvent:Fire(
					"A local copy can't reach the garden. Open the town from Roblox"
				)
			end)
		end
		local rerollerRemote = freshRemote("TraitReroller")
		local tournamentRemote = freshRemote("Tournament")
		local workshop = freshRemote("Workshop")
		local AdminRules = engine.require("src/shared/Admin")
		local TournamentRules = engine.require("src/shared/Tournament")
		local function sendState(reason: string, message: string?, extra: any?)
			local payload = if extra then copy(extra) else {}
			payload.serverTime = base.os.time()
			engine.later(lag, function()
				workshop.OnClientEvent:Fire(copy(state), reason, message, payload)
			end)
		end
		workshop.FireServer = function(_, action, key, cell)
			if action == "Sync" then
				sendState("Sync", nil, { action = action, key = key })
			elseif action == "EquipTournamentTrophy" or action == "UnequipTournamentTrophy" then
				local id = tonumber(key)
				if not id or (id == 0 and key ~= "0") then
					sendState("Refused", "Choose a tournament trophy", {
						action = action,
						key = key,
					})
				else
					local problem = TournamentRules.toggleEquip(
						state,
						id,
						action == "EquipTournamentTrophy",
						cell
					)
					if problem then
						sendState("Refused", problem, { action = action, key = key })
					else
						sendState(action, nil, { action = action, key = key })
					end
				end
			elseif action == "Admin" then
				if AdminRules.apply(state, key, base.os.time()) then
					sendState("Admin", nil, { action = action, key = key })
				else
					sendState("Refused", "Unknown admin order", { action = action, key = key })
				end
			else
				sendState("Refused", "Return to your garden to do that", {
					action = action,
					key = key,
				})
			end
		end
		local folder = engine.handle("tools/town/scripts")
		folder.world = engine.handle("src/client/world")
		for _, name in { "Grid", "TraitPool", "Traits", "Families" } do
			folder[name] = storage.Shared[name]
		end
		for _, name in { "Kit", "Atlas", "RevealView" } do
			folder[name] = engine.handle("src/client/ui/" .. name)
		end
		local client = engine.handle("tools/town/scripts/home.client")
		client.TraitWindow = folder.TraitWindow
		client.TournamentWindow = folder.TournamentWindow
		for _, name in
			{
				"Admin",
				"Atlas",
				"Hud",
				"Kit",
				"MachineInventory",
				"Menu",
				"Moves",
				"MusicBar",
				"RevealView",
				"Rewards",
				"Router",
				"SecretReveal",
				"Store",
			}
		do
			client[name] = engine.handle("src/client/ui/" .. name)
		end
		storage.Shared.Reroller = folder.Reroller
		local rules = engine.require("tools/town/scripts/Reroller")
		rerollerRemote.FireServer = function(_, revision, order)
			engine.later(lag, function()
				local issue, unit = rules.apply(state, order)
				rerollerRemote.OnClientEvent:Fire(
					"Update",
					revision + 1,
					state.rerolls,
					copy(unit),
					issue
				)
				sendState("Sync")
			end)
		end
		local _ = tournamentRemote
		base.workspace.Raycast = function()
			return { Position = roblox.Vector3.new(0, 0, 0) }
		end
		base.workspace.Blockcast = function()
			return {}
		end
		engine.start(engine.require, "tools/town/scripts/home.client")
		Router = engine.require("src/client/ui/Router")
		t.wait(1)
	end

	-- Mount the separate town window with the same rules and a simulated round trip.
	local townPrompt: any = nil
	local function townWindow()
		for _, layer in gui:GetChildren() do
			if layer:IsA("ScreenGui") then
				layer.Enabled = false
			end
		end
		local window = new("ScreenGui")
		window.Name = "Town"
		window.Parent = gui
		local folder = engine.handle("tools/town/scripts")
		for _, name in { "Grid", "TraitPool", "Traits", "Families" } do
			folder[name] = storage.Shared[name]
		end
		for _, name in { "Kit", "Atlas", "RevealView" } do
			folder[name] = engine.handle("src/client/ui/" .. name)
		end
		townPrompt = new("ProximityPrompt")
		return window, folder, engine.require("src/client/ui/MusicBar")()
	end
	local function visitReroller()
		local window, folder, duck = townWindow()
		storage.Shared.Reroller = folder.Reroller
		local rules = engine.require("tools/town/scripts/Reroller")
		local event = new("RemoteEvent")
		event.FireServer = function(_, revision, order)
			engine.later(lag, function()
				local issue, unit = rules.apply(state, order)
				event.OnClientEvent:Fire("Update", revision + 1, state.rerolls, copy(unit), issue)
			end)
		end
		engine.require("tools/town/scripts/TraitWindow")(window, event, print, duck)
		townPrompt.ObjectText, townPrompt.ActionText = "Trait Reroller", "Review traits"
		townPrompt.Triggered:Connect(function()
			event.OnClientEvent:Fire("Open", 1, state.rerolls, rules.list(state), nil, state.coins)
		end)
		t.wait()
	end

	local tournamentOffset = 0
	local function tournamentNow(): number
		return base.os.time() + tournamentOffset
	end
	local function visitTournament()
		local window, _, duck = townWindow()
		local Board = engine.require("tools/town/scripts/TournamentBoard")
		if not t.tournamentBoard then
			local board = Board.new(Board.memory(), tournamentNow)
			board.now = tournamentNow
			board.advance = function(seconds: number)
				tournamentOffset += seconds
			end
			t.tournamentBoard = board
		end
		local event = new("RemoteEvent")
		event.FireServer = function(_, revision, order)
			engine.later(lag, function()
				event.OnServerEvent:Fire(player, revision, order)
			end)
		end
		event.FireClient = function(_, _, kind, data)
			engine.later(lag, function(payload)
				event.OnClientEvent:Fire(kind, payload)
			end, copy(data))
		end
		townPrompt.ObjectText, townPrompt.ActionText = "Tournament Stall", "Enter tournament"
		local station = engine.require("tools/town/scripts/TournamentStation")
		station.bind(event, townPrompt, t.tournamentBoard, tournamentNow, function()
			return state
		end)
		engine.require("tools/town/scripts/TournamentWindow")(window, event, print, duck)
		t.wait()
	end

	-- A farm that has seen a few harvests, with some of every seed.
	function t.stock()
		if not hasFarm then
			return
		end
		state.coins, state.rerolls = 48250, 12
		for _, line in Farm.lines do
			for i, amount in { 5, 3, 1 } do
				state.seeds[line.variants[i]] = amount
			end
		end
		t.sync()
	end
	-- After changing t.farm by hand.
	function t.sync()
		if not hasFarm then
			return
		end
		if desk.garden then
			desk.garden.update("Sync", {})
		end
		desk.publish("Sync")
		t.wait()
	end
	-- Lets the farm run, in the two-second steps of the server.
	function t.grow(seconds: number)
		if not hasFarm then
			return t.wait(seconds)
		end
		for _ = 1, math.ceil(seconds / Farm.irrigationSeconds) do
			-- The real server counts by itself.
			if not map then
				desk.tick()
			end
			t.wait(Farm.irrigationSeconds)
		end
	end
	-- Decides every roll from here on: gets how many tickets there are, returns the drawn one.
	function t.luck(fn: ((number) -> number)?)
		luck = fn
	end
	-- Closes everything, back to the garden.
	function t.home()
		if Router then
			Router.goHome()
		end
		t.wait()
	end
	-- A scene in the garden, such as the ending, starts or stops.
	function t.scene(on: boolean)
		if not hasFarm then
			return t.wait(1)
		end
		if map then
			world.busy(on)
			return t.wait(1)
		end
		for _, fn in busy do
			engine.start(fn, on)
		end
		t.wait(1)
	end

	-- The screens from the front to the back.
	local function layers(): { any }
		local found = {}
		for _, screenGui in gui:GetChildren() do
			if screenGui.ClassName == "ScreenGui" and screenGui.Enabled then
				for i, layer in screenGui:GetChildren() do
					table.insert(found, {
						layer = layer,
						order = (screenGui.DisplayOrder or 0) * 1e6 + (layer.ZIndex or 1) * 1e3 + i,
					})
				end
			end
		end
		table.sort(found, function(a, b)
			return a.order > b.order
		end)
		return found
	end

	local function caption(button: any): string?
		for _, item in button:GetDescendants() do
			if item.Name == "Text" and item.Text and item.Text ~= "" and item.Visible then
				return item.Text
			end
		end
		if type(button.Text) == "string" and button.Text ~= "" then
			return button.Text
		end
		for _, item in button:GetDescendants() do
			if
				item:IsA("TextLabel")
				and type(item.Text) == "string"
				and item.Text ~= ""
				and item.Visible
			then
				return item.Text
			end
		end
		return nil
	end

	-- Every button a player could press now, front first. A popup stops at itself.
	local function buttons(): { { button: any, name: string, says: string? } }
		local found = {}
		local stopped = false
		local function walk(object: any)
			if object.Visible == false then
				return
			end
			if object:IsA("GuiButton") then
				local named = if object.Name == "Face" then object.Parent else object
				table.insert(found, { button = object, name = named.Name, says = caption(object) })
			end
			local children = object:GetChildren()
			for i = #children, 1, -1 do
				walk(children[i])
				if stopped then
					return
				end
			end
			if object.Modal then
				stopped = true
			end
		end
		for _, item in layers() do
			walk(item.layer)
			if stopped then
				break
			end
		end
		return found
	end

	-- The action prompts in reach, one for each key, like Roblox shows them.
	local function prompts(): { any }
		if townPrompt then
			return { townPrompt }
		end
		local origin = hasWorld and player.Character and player.Character.PrimaryPart
		if not origin or service("ProximityPromptService").Enabled == false then
			return {}
		end
		local nearest: { [string]: { prompt: any, away: number } } = {}
		for _, item in base.workspace:GetDescendants() do
			local at = item.ClassName == "ProximityPrompt"
				and item.Enabled
				and Scene.place(item.Parent)
			local away = if at then (at - origin.Position).Magnitude else math.huge
			if at and away <= item.MaxActivationDistance then
				local key = if item.Exclusivity and item.Exclusivity.Name == "AlwaysShow"
					then tostring(item)
					else item.KeyboardKeyCode.Name
				if not nearest[key] or away < nearest[key].away then
					nearest[key] = { prompt = item, away = away }
				end
			end
		end
		local found = {}
		for _, item in nearest do
			table.insert(found, item.prompt)
		end
		table.sort(found, function(a, b)
			return a.ActionText < b.ActionText
		end)
		return found
	end

	local function named(list: { { button: any, name: string, says: string? } }): { string }
		local names = {}
		for _, item in list do
			local says = if item.says and item.says ~= item.name
				then ' "' .. item.says .. '"'
				else ""
			local words = item.name .. says
			if not table.find(names, words) then
				table.insert(names, words)
			end
		end
		for _, prompt in prompts() do
			table.insert(names, prompt.ActionText .. " (prompt)")
		end
		return names
	end

	local function find(wanted: string): any
		local list = buttons()
		for _, item in list do
			if item.name == wanted then
				return item.button
			end
		end
		for _, item in list do
			if item.says == wanted then
				return item.button
			end
		end
		for _, prompt in prompts() do
			if prompt.ActionText == wanted then
				return prompt
			end
		end
		error(
			'No button "'
				.. wanted
				.. '" can be pressed. These can: '
				.. table.concat(named(list), ", "),
			0
		)
	end

	-- Whether a player could press this now.
	function t.can(name: string): boolean
		return (pcall(find, name))
	end
	-- By the button's name or its words. Waits for the server's answer.
	function t.press(name: string)
		local button = find(name)
		if button.ClassName == "ProximityPrompt" then
			button.Triggered:Fire(player)
			return t.wait()
		end
		local hasActivated = button:_hears("Activated")
		for _, event in { "MouseButton1Down", "MouseButton1Up", "Activated" } do
			if button:_hears(event) then
				button[event]:Fire()
				check()
			end
		end
		if not hasActivated and button:_hears("MouseButton1Click") then
			button.MouseButton1Click:Fire()
			check()
		end
		t.wait()
	end
	-- What a button says now, such as why it can't be used.
	function t.label(name: string): string?
		local button = find(name)
		return if button.ClassName == "ProximityPrompt" then button.ObjectText else caption(button)
	end
	function t.type(name: string, text: string)
		for _, item in layers() do
			local box = item.layer:FindFirstChild(name, true)
			if box and box.ClassName == "TextBox" then
				box.Text = text
				box.FocusLost:Fire(true)
				return t.wait()
			end
		end
		error("No text box " .. name, 0)
	end
	-- Whether these words are anywhere on the screen.
	function t.shows(words: string): boolean
		local function walk(object: any): boolean
			if object.Visible == false or object.Enabled == false then
				return false
			elseif type(object.Text) == "string" and string.find(object.Text, words, 1, true) then
				return true
			end
			for _, child in object:GetChildren() do
				if walk(child) then
					return true
				end
			end
			return false
		end
		return walk(gui)
	end
	function t.expect(words: string)
		if not t.shows(words) then
			error('Nothing on the screen says "' .. words .. '"', 2)
		end
	end
	-- Finds "Windmill" or "Plot1.Bench" in the world.
	local function thing(path: string): any
		local found: any = base.workspace
		for name in string.gmatch(path, "[^.]+") do
			found = found and found:FindFirstChild(name, true)
		end
		if not found then
			local names = {}
			for _, place in { base.workspace, base.workspace:FindFirstChild("Orchard") } do
				if place then
					for _, item in place:GetChildren() do
						table.insert(names, item.Name)
					end
				end
			end
			error(
				"Nothing in the world is called "
					.. path
					.. ". It has: "
					.. table.concat(names, ", "),
				0
			)
		end
		return found
	end
	t.thing = thing
	-- Where it is, how big it is and which way its front looks.
	local function facing(path: string): (any, any, any, number)
		local item = thing(path)
		while not item:IsA("PVInstance") and item:GetChildren()[1] do
			item = item:GetChildren()[1]
		end
		local frame, size = item:GetBoundingBox()
		if item.Name == "Kiosk" or item.Name == "Market" or item.Name == "Machinery" then
			return frame, size, -frame.LookVector, size.Z
		end
		local middle = frame.Position
		-- Things face the road through the middle of the map.
		local out = roblox.Vector3.new(0, 0, if middle.Z > 3 then -1 else 1)
		if math.abs(middle.Z) <= 12 and math.abs(middle.X) > 12 then
			out = roblox.Vector3.new(-math.sign(middle.X), 0, 0)
		end
		return frame, size, out, math.max(size.X, size.Z)
	end
	-- The camera stays behind the player.
	local function walk(to: any)
		local viewCamera, pivot = base.workspace.CurrentCamera, character.PrimaryPart
		local behind = pivot.CFrame:ToObjectSpace(viewCamera.CFrame)
		character:PivotTo(to)
		if viewCamera.CameraType.Name == "Custom" then
			viewCamera.CFrame = pivot.CFrame * behind
		end
	end
	-- The player walks up to their tomato, away from it, or up to something in the world by name.
	function t.visit(where: boolean | string)
		if hasFarm and not map and where == "LobbyTown" then
			return visitLobbyTown()
		elseif hasFarm and not map and where == "TraitReroller" then
			return visitReroller()
		elseif hasFarm and not map and where == "TournamentStall" then
			return visitTournament()
		elseif type(where) == "string" then
			needsWorld()
			local frame, _, front, depth = facing(where)
			local at = frame.Position + front * (depth / 2 + 4)
			local floor = roblox.Vector3.new(at.X, 3, at.Z)
			walk(
				roblox.CFrame.lookAt(
					floor,
					roblox.Vector3.new(frame.Position.X, 3, frame.Position.Z)
				)
			)
			return t.wait(1)
		elseif map then
			local plot = assert(world.home(), "The player has no garden yet")
			local grid = engine.require("src/shared/Grid")
			local reach = grid.edges.Tomato + grid.reach
			local z = if where then reach - 3 else reach + 6
			walk(plot:GetPivot() * roblox.CFrame.new(0, 3, z))
			return t.wait()
		end
		for _, fn in visits do
			engine.start(fn, where)
		end
		t.wait()
	end
	-- Project the chosen square into the current camera without moving it. With a map,
	-- send real pointer events so the flow also exercises the garden input filters.
	function t.pointCell(cell: number, gesture: "hover" | "click" | "tap")
		local grid = engine.require("src/shared/Grid")
		local at = grid.cells[cell]
		local pos = world.home():GetPivot() * roblox.Vector3.new(at.x, grid.height, at.z)
		local pixel = camera:WorldToViewportPoint(pos)
		mouse = roblox.Vector2.new(pixel.X, pixel.Y)
		local position = roblox.Vector3.new(pixel.X, pixel.Y - barHeight, 0)
		if map then
			input.InputChanged:Fire(
				{ UserInputType = base.Enum.UserInputType.MouseMovement, Position = position },
				false
			)
		end
		if gesture ~= "hover" then
			local touch = gesture == "tap"
			if map then
				local event = {
					UserInputType = if touch
						then base.Enum.UserInputType.Touch
						else base.Enum.UserInputType.MouseButton1,
					Position = position,
				}
				input.InputBegan:Fire(event, false)
				input.InputEnded:Fire(event, false)
			else
				pickCell(mouse, touch)
			end
		end
		t.wait()
	end
	-- Opens the tomato's card as a click on the fruit does.
	function t.clickTomato()
		world.selectTomato()
		t.wait()
	end
	-- Opens the card of the sprinkler on this square as a click on it does.
	function t.clickSprinkler(cell: number)
		world.selectSprinkler(cell)
		t.wait()
	end
	-- Opens the card of the machine on this square as a click on it does.
	function t.clickMachine(cell: number)
		world.selectMachine(cell)
		t.wait()
	end
	-- Where the next pictures are taken from: an eye and a target in studs, or something in the
	-- world by name and how many degrees around it. Without arguments, the player's camera again.
	local view: any = nil
	function t.look(from: any?, at: any?, fov: number?)
		needsWorld()
		if type(from) ~= "string" then
			view = from
				and { frame = roblox.CFrame.lookAt(from, at or roblox.Vector3.zero), fov = fov }
			return
		end
		local frame, size, out = facing(from)
		local middle = frame.Position
		local turned = roblox.CFrame.Angles(0, math.rad(at or 0), 0):VectorToWorldSpace(out)
		local wide = fov or 50
		local far = math.max(3, size.Magnitude * 0.62 / math.tan(math.rad(wide / 2)))
		local eye = middle + (turned + roblox.Vector3.yAxis * 0.38).Unit * far
		view = { frame = roblox.CFrame.lookAt(eye, middle), fov = wide }
	end
	function t.see(title: string)
		step += 1
		local tree = describe(gui)
		table.insert(shots, {
			title = title,
			flow = flow,
			step = step,
			screen = screen,
			tree = tree,
			buttons = named(buttons()),
			world = hasWorld and Scene.describe(engine, describe, player, prompts(), view),
		})
	end
	function t.printed(): { string }
		return engine.printed
	end
	t._base = base
	t._require = function(module: any)
		return engine.require(if module.ClassName == "ModuleScript" then module else module.Path)
	end
	return t
end

-- Plays one flow file on one screen. Returns why it was skipped, when the flow says so. A flow that
-- fails leaves a picture of where it stopped.
function Client.play(
	source: string,
	name: string,
	size: string,
	shots: { any },
	map: string?,
	parts: { string }?
): string?
	local before = #shots
	local t = Client.open(screenNamed(size), shots, name, map, parts)
	local base = t._base
	local flow = luau.load(source, {
		debugName = name,
		environment = {
			game = base.game,
			workspace = base.workspace,
			Instance = base.Instance,
			Enum = base.Enum,
			require = t._require,
			Vector3 = roblox.Vector3,
			CFrame = roblox.CFrame,
			Color3 = roblox.Color3,
		},
		injectGlobals = true,
	})()
	local ok, result = pcall(flow, t)
	if not ok then
		pcall(t.see, "It stopped here")
		-- The cause can be code that still waits for something the world doesn't have.
		local fine, waited = pcall(t.wait, 11)
		local said, cause = tostring(result), tostring(waited)
		if fine or string.find(said, cause, 1, true) then
			error(said, 0)
		end
		error(if string.find(cause, said, 1, true) then cause else cause .. "\n\n" .. said, 0)
	elseif type(result) == "string" then
		return result
	end
	assert(#shots > before, "It took no picture with t.see")
	return nil
end

return Client
