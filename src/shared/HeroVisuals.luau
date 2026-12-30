--!strict
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local BattleConfig = require(script.Parent.BattleConfig)
local Catalog = require(script.Parent.HeroCatalog)
local Style = require(script.Parent.RetroStyle)

local HeroVisuals = {}
local hex = Color3.fromHex
local cf = CFrame.new
local angle = CFrame.Angles
local size = Vector3.new
local block = Style.makePart
local wedge = Style.makeWedge
local gold = Color3.fromHex("ffbc32")
local ink = Color3.fromHex("19192b")
local silhouetteColor = Color3.new(0, 0, 0)
local steel = Color3.fromHex("d8efff")
local leather = Color3.fromHex("613323")
local sides = { -1, 1 }
local quarterTurn = math.pi / 2
local diamond = angle(0, 0, math.pi / 4)
local inverted = angle(0, 0, math.pi)
local peak = Style.peak
local cylinder = Style.cylinder

type Options = {
	scale: number?,
	nameplate: boolean?,
	offline: boolean?,
	enemy: boolean?,
	combatBar: boolean?,
}

local function folder(parent: Instance, name: string): Folder
	local group = Instance.new("Folder")
	group.Name = name
	group.Parent = parent
	return group
end

local function configurePart(part: BasePart, isRoot: boolean)
	part.Anchored = isRoot
	part.Massless = not isRoot
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
end

local function joint(name: string, first: BasePart, second: BasePart, pivot: CFrame)
	local motor = Instance.new("Motor6D")
	motor.Name = name
	motor.Part0 = first
	motor.Part1 = second
	motor.C0 = first.CFrame:ToObjectSpace(pivot)
	motor.C1 = second.CFrame:ToObjectSpace(pivot)
	motor.Parent = first
end

-- Bake the same rest pose for static previews. A moving assembly has one
-- motor at its socket or grip, with the rest welded to its first piece.
local function fit(group: Folder, limb: BasePart, motorName: string?, pivot: CFrame?)
	local anchor = limb
	for _, piece in group:GetChildren() do
		if piece:IsA("BasePart") then
			piece.CFrame = limb.CFrame * piece.CFrame
			configurePart(piece, false)
			if motorName and pivot and anchor == limb then
				joint(motorName, limb, piece, limb.CFrame * pivot)
				anchor = piece
			else
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = anchor
				weld.Part1 = piece
				weld.Parent = piece
			end
		end
	end
end

-- Each segment is tangent to the circle. A moving ring expands from the seal.
local function ring(
	parent: Instance,
	at: CFrame,
	radius: number,
	color: Color3,
	count: number,
	pulse: boolean?
)
	local length = 2 * math.tan(math.pi / count) * radius
	for i = 1, count do
		local spoke = at * angle(0, i * 2 * math.pi / count, 0)
		local segment =
			block(parent, "Ring", spoke * cf(0, 0, radius), size(length, 0.08, 0.12), color, "neon")
		segment.CanCollide = false
		segment.CanQuery = false
		segment.CanTouch = false
		if pulse then
			TweenService:Create(segment, TweenInfo.new(0.8, Enum.EasingStyle.Quad), {
				CFrame = spoke * cf(0, 0.5, radius * 3),
				Size = size(length * 3, 0.05, 0.12),
				Transparency = 1,
			}):Play()
		end
	end
end

-- The offline preview and the rolling silhouettes use the same R6 joints and
-- equipment as a catalog avatar, without waiting for an avatar service call.
local function bareRig(v: Catalog.Visual): Model
	local model = Instance.new("Model")
	local root = block(model, "HumanoidRootPart", cf(0, 3, 0), size(2, 2, 1), ink, "smooth")
	root.Transparency = 1
	local torso = block(model, "Torso", cf(0, 3, 0), size(2, 2, 1), v.armor, "smooth")
	local head = block(model, "Head", cf(0, 4.5, 0), size(2, 1, 1), v.skin, "smooth")
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Head
	mesh.Scale = size(1.25, 1.25, 1.25)
	mesh.Parent = head

	local axis = angle(-quarterTurn, 0, math.pi)
	joint("RootJoint", root, torso, cf(0, 3, 0) * axis)
	joint("Neck", torso, head, cf(0, 4, 0) * axis)
	for _, side in sides do
		local prefix = if side < 0 then "Left" else "Right"
		local arm =
			block(model, prefix .. " Arm", cf(side * 1.5, 3, 0), size(1, 2, 1), v.skin, "smooth")
		local leg =
			block(model, prefix .. " Leg", cf(side * 0.5, 1, 0), size(1, 2, 1), v.armor, "smooth")
		local limbAxis = angle(0, side * quarterTurn, 0)
		joint(prefix .. " Shoulder", torso, arm, cf(side, 3.5, 0) * limbAxis)
		joint(prefix .. " Hip", torso, leg, cf(side, 2, 0) * limbAxis)
	end
	return model
end

local function fallbackRig(desc: HumanoidDescription, v: Catalog.Visual): Model
	local model = bareRig(v)
	local colors = Instance.new("BodyColors")
	colors.Name = "Body Colors"
	colors.HeadColor3 = desc.HeadColor
	colors.TorsoColor3 = desc.TorsoColor
	colors.LeftArmColor3 = desc.LeftArmColor
	colors.RightArmColor3 = desc.RightArmColor
	colors.LeftLegColor3 = desc.LeftLegColor
	colors.RightLegColor3 = desc.RightLegColor
	colors.Parent = model
	local shirt = Instance.new("Shirt")
	shirt.ShirtTemplate = "rbxassetid://" .. desc.Shirt
	shirt.Parent = model
	local pants = Instance.new("Pants")
	pants.PantsTemplate = "rbxassetid://" .. desc.Pants
	pants.Parent = model
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R6
	humanoid.Parent = model
	return model
end

local function shoulder(hero: Catalog.Hero, side: number): CFrame
	local v = hero.visual
	-- Reach across the chest in front of the torso. The R6 arms have no elbows.
	if hero.id == "tavern_bard" then
		-- Cradle the fretboard from behind and reach over the soundboard.
		if side < 0 then
			return cf(0, -0.14, 0.28) * angle(0, -0.18, 0) * angle(1.43, 0, 0)
		end
		return cf(0.03, 0, -0.42) * angle(0, 0.79, 0) * angle(1.07, 0, 0)
	elseif hero.id == "sylvan_ranger" then
		if side < 0 then
			return cf(0, 0, -0.49) * angle(0, -0.79, 0) * angle(0.94, 0, 0)
		end
		return cf(0, 0.1, -0.18) * angle(0, 1.06, 0) * angle(1.13, 0, 0)
	elseif hero.id == "runeblade_knight" then
		if side < 0 then
			return cf(0.13, -0.09, -0.35) * angle(0, -1.04, 0) * angle(0.5, 0, 0)
		end
		return cf(0, 0, -0.2) * angle(0, 0.87, 0) * angle(1.06, 0, 0)
	end
	if v.weapon == "daggers" then
		return angle(0.89, 0, 0)
	elseif side < 0 then
		return if v.shield then angle(0.81, 0, 0) else CFrame.identity
	end
	-- Keep long blades inside the summon portrait.
	local long = v.weapon == "katana" or v.weapon == "greatsword"
	return angle(if long then 0.63 else 0.98, 0, 0)
end

-- Resolve the root before the torso joints so the offline renderer and the
-- first live frame share the same resting pose, including the raised arms.
local function pose(model: Model, hero: Catalog.Hero)
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
	local torso = model:FindFirstChild("Torso") :: BasePart
	model.PrimaryPart = root
	root.PivotOffset = cf(0, -3, 0)
	model:PivotTo(CFrame.identity)
	for _, parent in { root, torso } do
		for _, motor in parent:GetChildren() do
			if motor:IsA("Motor6D") and motor.Part1 then
				if motor.Name == "Right Shoulder" or motor.Name == "Left Shoulder" then
					local side = if motor.Name == "Right Shoulder" then 1 else -1
					motor.C0 = cf(motor.C0.Position) * shoulder(hero, side) * motor.C0.Rotation
				end
				motor.Transform = CFrame.identity
				motor.Part1.CFrame = parent.CFrame * motor.C0 * motor.C1:Inverse()
			end
		end
	end
end

local function loadRig(hero: Catalog.Hero, offline: boolean?): (Model, boolean)
	local v = hero.visual
	local desc = Instance.new("HumanoidDescription")
	desc.Face = hero.avatar.faceId
	desc.HairAccessory = if hero.avatar.hairId then tostring(hero.avatar.hairId) else ""
	desc.Shirt = hero.avatar.shirtId
	desc.Pants = hero.avatar.pantsId
	desc.HeadColor = v.skin
	desc.LeftArmColor = v.skin
	desc.RightArmColor = v.skin
	desc.TorsoColor = v.armor
	desc.LeftLegColor = v.armor
	desc.RightLegColor = v.armor

	local model: Model
	local loaded = false
	if offline then
		model = fallbackRig(desc, v)
	else
		local ok, built = pcall(function()
			return Players:CreateHumanoidModelFromDescriptionAsync(desc, Enum.HumanoidRigType.R6)
		end)
		loaded = ok
		model = if ok then built else fallbackRig(desc, v)
	end
	desc:Destroy()
	model.Archivable = true
	local root = model:FindFirstChild("HumanoidRootPart")
	for _, item in model:GetDescendants() do
		-- HeroIdleAnimator owns the motors, including the weapon poses.
		if item:IsA("BaseScript") or item:IsA("Animator") then
			item:Destroy()
		elseif item:IsA("BasePart") then
			configurePart(item, item == root)
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.EvaluateStateMachine = false

	-- Keep Roblox's resolved face texture. A default description can omit the smile.
	local head = model:FindFirstChild("Head") :: BasePart
	if not head:FindFirstChildOfClass("Decal") then
		local face = Instance.new("Decal")
		face.Name = "face"
		face.Face = Enum.NormalId.Front
		face.Texture = if hero.avatar.faceId > 0
			then "rbxassetid://" .. hero.avatar.faceId
			else "rbxasset://textures/face.png"
		face.Parent = head
	end
	pose(model, hero)
	return model, loaded
end

type RigEntry = { model: Model?, ready: BindableEvent?, retryAt: number? }
local rigs: { [string]: RigEntry? } = {}

-- Share a single fetch between concurrent summons. Never scale, parent, or
-- decorate the template itself. A transient service failure can heal on a later roll.
local function rigTemplate(hero: Catalog.Hero): Model
	local cached = rigs[hero.id]
	if cached and cached.model and cached.retryAt and os.clock() >= cached.retryAt then
		cached.model:Destroy()
		cached = nil
	end
	if cached then
		if not cached.model then
			local ready = cached.ready or Instance.new("BindableEvent")
			cached.ready = ready
			ready.Event:Wait()
		end
		return cached.model :: Model
	end

	local entry: RigEntry = {}
	rigs[hero.id] = entry
	local model, loaded = loadRig(hero)
	entry.model = model
	if not loaded then
		entry.retryAt = os.clock() + 30
	end
	if entry.ready then
		entry.ready:Fire()
		entry.ready:Destroy()
		entry.ready = nil
	end
	return model
end

function HeroVisuals.preload(hero: Catalog.Hero)
	rigTemplate(hero)
end

-- A failed request cached a fallback rig. Portraits can retry with the rig cache.
function HeroVisuals.rigRetryAt(heroId: string): number?
	local entry = rigs[heroId]
	return if entry then entry.retryAt else nil
end

-- Work on the unparented clone. The cached R6 template keeps its original
-- clothing, face and hair, even if the first request for this hero is an enemy.
local function shadowHero(model: Model, hero: Catalog.Hero): Catalog.Hero
	local dark = table.clone(hero)
	local v = table.clone(hero.visual)
	dark.name = "Dark " .. hero.name
	dark.visual = v
	v.skin = v.skin:Lerp(hex("292236"), 0.82)
	v.armor = v.armor:Lerp(hex("12131e"), 0.68)
	v.trim = v.trim:Lerp(hex("261c2e"), 0.55)
	v.accent = v.accent:Lerp(hex("ff2a55"), 0.58)

	for _, item in model:GetChildren() do
		if item:IsA("Shirt") or item:IsA("Pants") then
			item:Destroy()
		elseif item:IsA("BasePart") and item ~= model.PrimaryPart then
			-- Offline rigs don't propagate BodyColors to the actual parts.
			item.Color = if item.Name == "Head"
				then v.skin
				elseif item.Name == "Left Arm" or item.Name == "Right Arm" then v.trim
				else v.armor
		end
	end
	local colors = model:FindFirstChildOfClass("BodyColors") or Instance.new("BodyColors")
	colors.HeadColor3 = v.skin
	colors.TorsoColor3 = v.armor
	colors.LeftArmColor3 = v.trim
	colors.RightArmColor3 = v.trim
	colors.LeftLegColor3 = v.armor
	colors.RightLegColor3 = v.armor
	colors.Parent = model
	return dark
end

-- Equipment uses local +Y along the shaft and -Z toward the viewer. Build
-- connecting pieces from shared endpoints, including the string and bow nocks.
local function span(
	group: Folder,
	name: string,
	at: CFrame,
	x0: number,
	y0: number,
	x1: number,
	y1: number,
	width: number,
	depth: number,
	color: Color3
)
	local dx, dy = x1 - x0, y1 - y0
	local center = at * cf((x0 + x1) / 2, (y0 + y1) / 2, 0) * angle(0, 0, -math.atan2(dx, dy))
	return block(
		group,
		name,
		center,
		size(width, math.sqrt(dx * dx + dy * dy) + 0.025, depth),
		color,
		"smooth"
	)
end

local function stud(group: Folder, at: CFrame, diameter: number, color: Color3)
	local rivet =
		cylinder(group, "Rivet", at * angle(quarterTurn, 0, 0), 0.09, diameter, color, "smooth")
	rivet.Material = Enum.Material.Metal
end

local function jewel(group: Folder, at: CFrame, width: number, metal: Color3, color: Color3)
	local seat = at * diamond
	block(group, "Bezel", seat, size(width, width, 0.12), metal, "smooth")
	block(
		group,
		"Jewel",
		seat * cf(0, 0, -0.075),
		size(width * 0.64, width * 0.64, 0.09),
		color,
		"neon"
	)
end

local function plated(v: Catalog.Visual): boolean
	return v.headgear == "helm"
		or v.headgear == "horns"
		or v.headgear == "kabuto"
		or v.wings == true
		or (v.headgear == "crown" and v.weapon == "katana")
end

local function pauldron(group: Folder, v: Catalog.Visual, side: number, upright: CFrame)
	-- Rotate around the shoulder joint so the cap stays level on a raised arm.
	local cap = cf(side * 0.04, 0.5, 0) * upright * cf(0, 0.58, 0) * angle(0, 0, -side * 0.12)
	local plate = v.armor:Lerp(v.trim, 0.18)
	block(group, "Skirt", cap * cf(side * 0.08, -0.2, 0), size(1.08, 0.32, 1.12), v.armor, "smooth")
	block(
		group,
		"LowerRim",
		cap * cf(side * 0.08, -0.36, 0),
		size(1.12, 0.09, 1.15),
		v.trim,
		"smooth"
	)
	local rim =
		block(group, "PauldronRim", cap * cf(0, -0.07, 0), size(1.19, 0.11, 1.23), v.trim, "smooth")
	rim.Material = Enum.Material.Metal
	block(group, "Pauldron", cap * cf(0, 0.07, 0), size(1.15, 0.19, 1.18), plate, "smooth")
	wedge(
		group,
		"Bevel",
		cap * cf(0, 0.24, 0) * angle(0, -side * quarterTurn, 0),
		size(1.18, 0.17, 1.15),
		plate,
		"smooth"
	)
	if v.aura then
		jewel(group, cap * cf(0, -0.03, -0.64), 0.29, v.trim, v.accent)
	else
		stud(group, cap * cf(0, 0.09, -0.61), 0.17, v.trim)
	end
end

local function helmet(group: Folder, v: Catalog.Visual)
	local shell = v.armor:Lerp(ink, 0.17)
	cylinder(group, "Sallet", cf(0, 0.58, 0), 0.4, 1.61, shell, "smooth")
	cylinder(group, "SkullCap", cf(0, 0.78, 0.04), 0.17, 1.28, v.armor, "smooth")
	cylinder(group, "Brow", cf(0, 0.43, 0), 0.14, 1.74, v.trim, "smooth")
	block(group, "Nape", cf(0, 0.01, 0.54), size(1.31, 0.89, 0.4), shell, "smooth")
	for _, side in sides do
		local cheek = cf(side * 0.69, -0.01, 0.02) * angle(0, -side * 0.13, side * 0.09)
		block(group, "CheekPlate", cheek, size(0.24, 0.87, 1.05), shell, "smooth")
		wedge(
			group,
			"CheekBevel",
			cheek * cf(0, 0.07, -0.61) * angle(0, math.pi, math.pi),
			size(0.24, 0.72, 0.22),
			v.trim,
			"smooth"
		)
		stud(group, cf(side * 0.47, 0.58, -0.65), 0.13, v.trim)
	end
	block(group, "CrestRidge", cf(0, 0.8, 0), size(0.21, 0.17, 1.4), v.trim, "smooth")
	jewel(group, cf(0, 0.57, -0.84), 0.29, v.trim, v.accent)
	cylinder(group, "PlumeSocket", cf(0, 0.93, -0.17), 0.22, 0.39, v.trim, "smooth")
	local plume = cf(0, 1.17, -0.11) * angle(0.29, 0, 0)
	block(group, "Hackle", plume, size(0.36, 0.47, 0.49), v.accent, "smooth")
	wedge(
		group,
		"Plume",
		cf(0, 1.19, 0.43) * angle(0.37, math.pi, 0),
		size(0.4, 0.55, 1.18),
		v.accent,
		"smooth"
	)
	wedge(
		group,
		"PlumeTail",
		cf(0, 0.89, 0.88) * angle(0.63, math.pi, math.pi),
		size(0.29, 0.41, 0.98),
		v.accent:Lerp(ink, 0.24),
		"smooth"
	)
end

local function crescent(group: Folder, at: CFrame, v: Catalog.Visual)
	for _, side in sides do
		span(group, "Kuwagata", at, 0, 0, side * 0.65, 0.27, 0.18, 0.16, gold)
		local tip = at * cf(side * 0.65, 0.24, 0) * angle(0, 0, -side * 0.36)
		wedge(
			group,
			"CrescentTip",
			tip * cf(0, 0.32, 0) * angle(0, side * quarterTurn, 0),
			size(0.16, 0.68, 0.23),
			gold,
			"smooth"
		)
	end
	jewel(group, at * cf(0, 0.04, -0.09), 0.38, gold, v.accent)
end

local function kabuto(group: Folder, v: Catalog.Visual)
	local shell = v.armor:Lerp(ink, 0.4)
	cylinder(group, "Kabuto", cf(0, 0.57, 0.04), 0.44, 1.67, shell, "smooth")
	cylinder(group, "Dome", cf(0, 0.81, 0.04), 0.21, 1.34, v.armor, "smooth")
	cylinder(group, "Tehen", cf(0, 0.94, 0.04), 0.12, 0.5, gold, "smooth")
	cylinder(group, "Visor", cf(0, 0.42, 0), 0.14, 1.95, ink, "smooth")
	for i = 0, 2 do
		local tier = cf(0, 0.27 - i * 0.28, 0.13 + i * 0.05)
		local reach = 0.79 + i * 0.09
		local color = if i == 1 then shell else v.armor
		block(
			group,
			"NeckPlate",
			tier * cf(0, 0, 0.52),
			size(reach * 2, 0.31, 0.28),
			color,
			"smooth"
		)
		for _, side in sides do
			local flap = tier * cf(side * reach, 0, 0) * angle(0, side * 0.12, side * 0.26)
			block(group, "Shikoro", flap, size(0.24, 0.34, 1.22), color, "smooth")
			if i ~= 1 then
				stud(group, flap * cf(0, 0, -0.62), 0.13, gold)
			end
		end
	end
	crescent(group, cf(0, 0.6, -0.95), v)
end

local function hood(group: Folder, v: Catalog.Visual)
	local dark = v.armor:Lerp(ink, 0.42)
	block(group, "Cowl", cf(0, 0.55, 0.01), size(1.68, 0.31, 1.66), v.armor, "smooth")
	block(group, "HoodBack", cf(0, 0.02, 0.57), size(1.51, 1.18, 0.44), dark, "smooth")
	peak(
		group,
		"HoodPeak",
		cf(0, 0.7, 0.02),
		size(1.69, if v.aura then 0.72 else 0.45, 1.61),
		v.armor,
		"smooth"
	)
	peak(
		group,
		"BackDrape",
		cf(0, 0.14, 0.85) * angle(-0.32, 0, math.pi),
		size(1.46, 1.24, 0.37),
		dark,
		"smooth"
	)
	for _, side in sides do
		local edge = cf(side * 0.73, -0.02, 0.04) * angle(0, 0, side * 0.14)
		block(group, "Hood", edge, size(0.29, 1.14, 1.45), v.armor, "smooth")
		block(
			group,
			"Facing",
			edge * cf(-side * 0.06, 0, -0.71),
			size(0.1, 1.02, 0.12),
			v.trim,
			"smooth"
		)
		span(group, "Piping", cf(0, 0, -0.84), 0, 0.46, side * 0.75, 0.61, 0.1, 0.085, v.trim)
		span(group, "ScarfFold", cf(0, 0, -0.59), 0, -0.81, side * 0.87, -0.48, 0.22, 0.22, dark)
	end
	cylinder(group, "Mantle", cf(0, -0.52, 0.04), 0.24, 1.85, v.armor, "smooth")
	jewel(group, cf(0, -0.76, -0.71), 0.24, v.trim, v.accent)
	if v.weapon == "daggers" then
		block(group, "Headband", cf(0, 0.55, -0.88), size(1.65, 0.23, 0.11), ink, "smooth")
		jewel(group, cf(0, 0.55, -0.97), 0.25, v.trim, v.accent)
	end
end

local function star(group: Folder, at: CFrame, color: Color3)
	for _, turn in { 0, math.pi / 3, -math.pi / 3 } do
		block(group, "Star", at * angle(0, 0, turn), size(0.12, 0.47, 0.09), color, "neon")
	end
end

local function starBadge(group: Folder, at: CFrame)
	for i = 0, 4 do
		local point = at * angle(0, 0, i * 2 * math.pi / 5) * cf(0, 0.135, 0)
		peak(group, "Star", point, size(0.285, 0.27, 0.085), gold, "neon")
	end
end

local function wizardHat(group: Folder, hero: Catalog.Hero)
	local v = hero.visual
	-- The face looks down -Z. Lift the front lip clear of the eyes.
	local brim = cf(0, 0.5, 0) * angle(0.085, 0, -0.035)
	local shadow = v.armor:Lerp(ink, 0.34)
	cylinder(group, "BrimEdge", brim, 0.07, 2.56, v.trim, "smooth")
	cylinder(group, "Brim", brim * cf(0, 0.065, 0), 0.11, 2.49, v.armor, "smooth")
	cylinder(group, "BrimBevel", brim * cf(0, 0.13, 0), 0.075, 2.28, v.armor, "smooth")
	cylinder(group, "Crown", brim * cf(0, 0.33, 0), 0.42, 1.35, shadow, "smooth")
	cylinder(group, "Hatband", brim * cf(0, 0.34, 0), 0.2, 1.4, gold, "smooth")
	local clasp = brim * cf(0, 0.35, -0.72)
	block(group, "Buckle", clasp, size(0.36, 0.36, 0.1), gold, "smooth")
	block(group, "Inset", clasp * cf(0, 0, -0.055), size(0.27, 0.27, 0.05), ink, "smooth")
	block(
		group,
		"Jewel",
		clasp * cf(0, 0, -0.1) * diamond,
		size(0.17, 0.17, 0.08),
		v.accent,
		"neon"
	)

	-- Overlap each round tier at the bend as the tip curls back and right.
	local spire = brim * cf(0, 0.51, 0)
	for i, diameter in { 1.24, 0.96, 0.68, 0.42, 0.18 } do
		spire *= angle(0.02, 0, -0.055 * i)
		cylinder(group, "Spire", spire * cf(0, 0.13, 0), 0.34, diameter, v.armor, "smooth")
		spire *= cf(0, 0.26, 0)
	end
	for i = 0, 3 do
		local face = spire * angle(0, i * quarterTurn, 0) * cf(0, 0.1, -0.045)
		wedge(group, "Tip", face, size(0.05, 0.2, 0.09), v.armor, "smooth")
	end

	if hero.id == "frost_arcanist" then
		for _, side in sides do
			local ice = brim * cf(side * 0.77, 0.34, 0) * diamond
			block(group, "IceShard", ice, size(0.32, 0.32, 0.24), v.accent, "neon")
		end
	elseif hero.id == "starlight_archmage" then
		starBadge(group, brim * cf(0.075, 0.88, -0.61) * angle(0.44, 0, -0.12))
	end
end

-- The cloth sits against the 1.25-stud head, underneath the hair. Keep all
-- pieces directly in Headgear so fit() welds even the ribbon tips to Head.
local function hachimaki(group: Folder, cloth: Color3)
	local fold = cloth:Lerp(ink, 0.23)
	cylinder(group, "Headband", cf(0, 0.25, 0), 0.17, 1.31, cloth, "smooth")
	cylinder(group, "Fold", cf(0, 0.18, 0), 0.035, 1.32, fold, "smooth")

	local knot = cf(0, 0.24, 0.66)
	block(group, "Knot", knot * angle(0, 0, 0.18), size(0.32, 0.21, 0.23), fold, "smooth")
	block(group, "Tie", knot * angle(0, 0, -0.25), size(0.15, 0.25, 0.27), cloth, "smooth")
	for _, side in sides do
		local tail = knot * cf(side * 0.07, 0, 0.04) * angle(-0.56, 0, side * 0.42)
		block(group, "Ribbon", tail * cf(0, -0.25, 0), size(0.16, 0.54, 0.07), cloth, "smooth")
		local tip = tail * cf(0, -0.5, 0) * angle(0.28, 0, -side * 0.25)
		local length = if side < 0 then 0.83 else 0.59
		block(
			group,
			"RibbonTip",
			tip * cf(0, -length / 2, 0),
			size(0.16, length, 0.07),
			cloth,
			"smooth"
		)
	end
end

-- The open crown seats on the brow, leaving room above for the hair mesh.
local function circlet(group: Folder, v: Catalog.Visual, hasHair: boolean)
	local royal = v.weapon == "staff"
	local radius = if hasHair then (if royal then 0.7 else 0.68) else 0.63
	local at = cf(0, if royal then 0.5 else 0.44, 0)
	local band = if royal then v.armor:Lerp(ink, 0.42) else v.trim
	local depth = if hasHair then 0.2 else 0.14
	local width = 2 * math.tan(math.pi / 8) * (radius + depth / 2)
	for i = 0, 7 do
		local mount = at * angle(0, i * math.pi / 4, 0) * cf(0, 0, -radius)
		block(
			group,
			"Band",
			mount,
			size(width, if royal then 0.24 else 0.16, depth),
			band,
			"smooth"
		)
		if royal then
			local tall = i % 2 == 0
			local height = if tall then 0.69 else 0.38
			local spire = mount * cf(0, height / 2 - 0.04, -0.04)
			peak(
				group,
				"Fleuron",
				spire,
				size(width, height, 0.18),
				if tall then gold else v.trim,
				"smooth"
			)
			if tall then
				block(
					group,
					"CrownJewel",
					mount * cf(0, 0.13, -0.15) * diamond,
					size(0.22, 0.22, 0.1),
					v.accent,
					"neon"
				)
			end
		end
	end
	if v.weapon == "katana" then
		crescent(group, at * cf(0, 0.07, -radius - 0.08), v)
	elseif v.wings then
		for _, side in sides do
			for i = 0, 1 do
				local plume = at
					* cf(side * radius, 0, -0.28 - i * 0.07)
					* angle(0.37, 0, -side * (0.28 + i * 0.51))
				peak(
					group,
					"TempleWing",
					plume * cf(0, 0.37 - i * 0.13, 0),
					size(0.34, 0.85 - i * 0.25, 0.22),
					if i == 0 then steel else gold,
					"smooth"
				)
			end
		end
		jewel(group, at * cf(0, 0.03, -radius - 0.1), 0.34, gold, v.accent)
	end
end

local function horns(group: Folder, v: Catalog.Visual, hasHair: boolean)
	local length = if v.wings then 1.18 else 1
	for _, side in sides do
		local base = cf(side * (if hasHair then 0.8 else 0.57), if hasHair then 0.45 else 0.34, 0)
			* angle(0, -side * 0.37, 0)
			* angle(0, 0, -side * 1.03)
		cylinder(group, "HornSocket", base, 0.32, 0.51, v.armor, "smooth")
		local cuff = cylinder(group, "HornRing", base * cf(0, 0.16, 0), 0.12, 0.55, gold, "smooth")
		cuff.Material = Enum.Material.Metal
		block(group, "Horn", base * cf(0, 0.34, 0), size(0.33, 0.42, 0.34), v.trim, "smooth")
		local turn = base * cf(0, 0.48, 0) * angle(0.29, 0, side * 0.63)
		block(
			group,
			"HornBend",
			turn * cf(0, 0.19, 0),
			size(0.28, 0.57, 0.29),
			v.trim:Lerp(ink, 0.16),
			"smooth"
		)
		local tip = turn * cf(0, 0.41, 0) * angle(0.24, 0, side * 0.52)
		wedge(
			group,
			"HornTip",
			tip * cf(0, 0.27 * length, 0) * angle(0, -side * quarterTurn, 0),
			size(0.25, 0.62 * length, 0.27),
			v.accent,
			"neon"
		)
	end
end

local function bastionVisor(group: Folder, v: Catalog.Visual)
	cylinder(group, "Helm", cf(0, 0.47, 0), 0.63, 1.55, v.armor, "smooth")
	cylinder(group, "Brow", cf(0, 0.34, 0), 0.12, 1.66, v.trim, "smooth")
	block(group, "Visor", cf(0, -0.08, -0.61), size(1.41, 0.78, 0.34), v.armor, "smooth")
	for _, side in sides do
		local cheek = cf(side * 0.66, -0.1, -0.09)
		block(group, "CheekPlate", cheek, size(0.25, 0.91, 1.22), v.armor, "smooth")
		span(group, "Eyeslit", cf(0, 0, -0.8), 0, 0.04, side * 0.64, 0.17, 0.1, 0.07, v.accent)
		span(group, "Jaw", cf(0, 0, -0.8), 0, -0.54, side * 0.68, -0.37, 0.12, 0.08, v.trim)
	end
	peak(
		group,
		"NoseGuard",
		cf(0, -0.02, -0.87) * inverted,
		size(0.37, 0.96, 0.14),
		v.trim,
		"smooth"
	)
	jewel(group, cf(0, 0.44, -0.83), 0.34, v.trim, v.accent)
end

local function headgear(group: Folder, hero: Catalog.Hero, hasHair: boolean)
	local v = hero.visual
	local hat = v.headgear
	if hat == "helm" then
		helmet(group, v)
	elseif hat == "kabuto" then
		kabuto(group, v)
	elseif hat == "hood" then
		hood(group, v)
	elseif hat == "wizardHat" then
		wizardHat(group, hero)
	elseif hero.id == "wandering_ronin" then
		hachimaki(group, v.trim)
	elseif hat == "crown" then
		circlet(group, v, hasHair)
	elseif hat == "horns" then
		if hero.id == "obsidian_bastion" then
			bastionVisor(group, v)
		end
		horns(group, v, hasHair)
	end
	if v.halo or hat == "halo" then
		local halo = cf(0, if hasHair then 1.52 else 1.16, 0) * angle(-0.16, 0, 0)
		ring(group, halo, 1.02, v.accent, 12)
		for i = 0, 3 do
			local ray = halo * angle(0, i * quarterTurn, 0) * cf(0, 0, -1.02)
			if hero.id == "moonlight_priestess" then
				jewel(group, ray * cf(0, -0.08, 0), 0.29, v.trim, v.accent)
			elseif hero.id == "astral_oracle" then
				star(group, ray, v.trim)
				jewel(group, ray * cf(0, 0, -0.08), 0.23, v.trim, v.accent)
			else
				peak(group, "SunRay", ray * cf(0, 0.14, 0), size(0.28, 0.36, 0.13), gold, "smooth")
				block(group, "Spark", ray * diamond, size(0.23, 0.23, 0.16), v.accent, "neon")
			end
		end
	end
end

local function fletching(group: Folder, nock: CFrame, color: Color3)
	for _, side in sides do
		wedge(
			group,
			"Vane",
			nock * cf(side * 0.07, 0.16, 0) * angle(0, -side * quarterTurn, 0),
			size(0.075, 0.32, 0.15),
			color,
			"smooth"
		)
	end
end

local function arrow(group: Folder, nock: CFrame, length: number, v: Catalog.Visual)
	block(
		group,
		"Shaft",
		nock * cf(0, length / 2, 0),
		size(0.075, length, 0.075),
		leather,
		"smooth"
	)
	fletching(group, nock * cf(0, 0.07, 0), v.accent)
	peak(
		group,
		"Arrowhead",
		nock * cf(0, length + 0.12, 0),
		size(0.34, 0.37, 0.12),
		steel,
		"smooth"
	)
end

local function crossbow(group: Folder, grip: CFrame, v: Catalog.Visual)
	-- Map the bolt (+X) to forward (-Z), the prod (+Y) to right and the rail (-Z) to up.
	local stock = grip * cf(0, 0.64, -0.46) * angle(0, quarterTurn, 0) * angle(quarterTurn, 0, 0)
	block(
		group,
		"Grip",
		grip * cf(0, 0.3, -0.21) * angle(-0.59, 0, 0),
		size(0.22, 0.94, 0.23),
		leather,
		"smooth"
	)
	block(group, "Stock", stock * cf(0.09, 0, 0), size(1.86, 0.3, 0.27), v.armor, "smooth")
	block(group, "ButtPlate", stock * cf(-0.81, 0, 0), size(0.13, 0.37, 0.35), v.trim, "smooth")
	block(group, "Rail", stock * cf(0.11, 0, -0.15), size(1.71, 0.2, 0.07), ink, "smooth")
	for _, side in sides do
		span(group, "Prod", stock, 0.83, 0, 0.68, side * 0.78, 0.19, 0.22, v.trim)
		span(group, "Recurve", stock, 0.68, side * 0.78, 0.28, side * 1.19, 0.13, 0.16, leather)
		local thread = stock * cf(0, 0, -0.21)
		block(
			group,
			"TipCap",
			stock * cf(0.27, side * 1.19, -0.08),
			size(0.16, 0.16, 0.31),
			gold,
			"smooth"
		)
		span(group, "String", thread, 0.27, side * 1.19, -0.64, 0, 0.038, 0.038, steel)
		span(group, "Stirrup", stock, 0.94, side * 0.1, 1.29, side * 0.21, 0.08, 0.1, steel)
	end
	block(group, "Stirrup", stock * cf(1.29, 0, 0), size(0.08, 0.46, 0.1), steel, "smooth")
	local nock = stock * cf(-0.64, 0, -0.23) * angle(0, 0, -quarterTurn)
	block(group, "Nock", nock, size(0.12, 0.11, 0.12), gold, "smooth")
	arrow(group, nock, 1.87, v)
end

local function bow(group: Folder, arm: BasePart, grip: CFrame, v: Catalog.Visual)
	-- +X shoots forward, +Y stays vertical, +Z puts the arrow on the drawing hand's side.
	local at = grip * angle(0, quarterTurn, 0)
	local nockX, nockY = -0.76, 0.58
	local riser = block(group, "BowGrip", at, size(0.21, 1.18, 0.23), leather, "smooth")
	for _, side in sides do
		block(
			group,
			"Binding",
			at * cf(0, side * 0.54, 0),
			size(0.25, 0.16, 0.27),
			v.trim,
			"smooth"
		)
		span(group, "LowerLimb", at, 0, side * 0.57, -0.14, side * 1.18, 0.19, 0.2, v.armor)
		span(group, "BowLimb", at, -0.14, side * 1.16, -0.61, side * 1.85, 0.15, 0.17, leather)
		span(group, "Recurve", at, -0.61, side * 1.84, -0.52, side * 2.17, 0.13, 0.16, gold)
		block(
			group,
			"NockCap",
			at * cf(-0.52, side * 2.17, 0.08),
			size(0.16, 0.14, 0.26),
			gold,
			"smooth"
		)
	end
	fit(group, arm)

	-- Only the frame is rigid. Pivot each string at its cap and slide the arrow
	-- along the riser's X axis so it stays nocked during the draw.
	local plane = riser.CFrame * cf(0, 0, 0.15)
	local nock =
		block(group, "Nock", plane * cf(nockX, nockY, 0), size(0.12, 0.12, 0.12), gold, "smooth")
	configurePart(nock, false)
	joint("Draw", riser, nock, nock.CFrame)
	local shot = folder(group, "Arrow")
	arrow(shot, angle(0, 0, -quarterTurn), 1.92, v)
	fit(shot, nock)
	for _, side in sides do
		local y = side * 2.17
		local thread = span(group, "String", plane, -0.52, y, nockX, nockY, 0.035, 0.035, steel)
		configurePart(thread, false)
		joint(
			if side < 0 then "LowerString" else "UpperString",
			riser,
			thread,
			plane * cf(-0.52, y, 0)
		)
	end
end

local function leafLantern(group: Folder, socket: CFrame, v: Catalog.Visual)
	local lamp = socket * cf(0, 0.61, 0)
	block(group, "Lantern", lamp, size(0.61, 0.77, 0.47), v.accent, "neon")
	for _, side in sides do
		block(group, "Cap", lamp * cf(0, side * 0.4, 0), size(0.89, 0.13, 0.64), v.trim, "smooth")
		block(
			group,
			"Frame",
			lamp * cf(side * 0.34, 0, 0),
			size(0.1, 0.76, 0.55),
			v.armor,
			"smooth"
		)
		local sprig = lamp * cf(0, 0.42, 0) * angle(0, 0, -side * 0.97)
		peak(group, "Leaf", sprig * cf(0, 0.34, 0), size(0.36, 0.7, 0.18), v.armor, "smooth")
	end
	jewel(group, lamp * cf(0, 0, -0.27), 0.32, v.armor, v.trim)
	peak(group, "Bud", lamp * cf(0, 0.68, 0), size(0.24, 0.55, 0.23), v.accent, "neon")
end

local function lute(group: Folder)
	-- +Y runs up the strings to the player's left. The soundboard rests on
	-- the sash, so the fretting hand and neck share the torso's sway.
	local body = cf(0.47, -0.59, -1.24) * angle(0, 0, math.rad(62))
	local walnut, ebony, maple = hex("753521"), hex("321924"), hex("edab56")
	local brass, wire = hex("ffbf42"), hex("ffdf90")
	local function disc(
		name: string,
		y: number,
		z: number,
		diameter: number,
		depth: number,
		color: Color3
	)
		cylinder(
			group,
			name,
			body * cf(0, y, z) * angle(quarterTurn, 0, 0),
			depth,
			diameter,
			color,
			"smooth"
		)
	end

	-- Join a round lower bout to two tangent wedges, then step the ribs
	-- inward towards the player's chest to give the bowl a curved profile.
	local function bout(name: string, radius: number, z: number, depth: number, color: Color3)
		disc(name, 0, z, radius * 2, depth, color)
		local taper = body * cf(0, 1.06 * radius, z)
		local length = 1.16 * radius
		block(group, name, taper, size(0.46 * radius, length, depth - 0.006), color, "smooth")
		for _, side in sides do
			local wing = taper * cf(side * 0.555 * radius, 0, 0) * angle(0, -side * quarterTurn, 0)
			wedge(group, name, wing, size(depth - 0.006, length, 0.65 * radius), color, "smooth")
		end
	end
	bout("BackRib", 0.53, 0.51, 0.2, walnut)
	bout("BackRib", 0.7, 0.35, 0.18, hex("9f4a27"))
	bout("Soundbox", 0.81, 0.15, 0.26, ebony)
	bout("Binding", 0.78, 0.02, 0.06, brass)
	bout("Soundboard", 0.74, -0.026, 0.055, maple)

	disc("RosetteRim", 0.37, -0.062, 0.62, 0.03, walnut)
	disc("Rosette", 0.37, -0.079, 0.55, 0.035, brass)
	disc("SoundHole", 0.37, -0.095, 0.42, 0.022, hex("251324"))
	for i = 1, 12 do
		local petal = body * cf(0, 0.37, -0.115) * angle(0, 0, i * math.pi / 6)
		block(
			group,
			"Petal",
			petal * cf(0, 0.221, 0) * diamond,
			size(0.078, 0.078, 0.048),
			wire,
			"smooth"
		)
	end
	block(group, "Bridge", body * cf(0, -0.36, -0.1), size(0.73, 0.14, 0.11), walnut, "smooth")
	block(group, "Saddle", body * cf(0, -0.33, -0.155), size(0.46, 0.045, 0.04), wire, "smooth")
	block(group, "Neck", body * cf(0, 1.8, 0.042), size(0.37, 1.66, 0.24), walnut, "smooth")
	block(group, "Fingerboard", body * cf(0, 1.8, -0.09), size(0.32, 1.66, 0.06), ebony, "smooth")
	for _, y in { 1.04, 1.2, 1.38, 1.58, 1.8, 2.04, 2.29 } do
		block(group, "Fret", body * cf(0, y, -0.123), size(0.32, 0.033, 0.035), maple, "smooth")
	end
	block(group, "Nut", body * cf(0, 2.56, -0.13), size(0.38, 0.08, 0.08), wire, "smooth")
	for i = 1, 4 do
		local x = (i - 2.5) * 0.086
		span(
			group,
			"String",
			body * cf(0, 0, -0.17),
			x * 1.35,
			-0.33,
			x * 0.8,
			2.56,
			0.019,
			0.02,
			wire
		)
	end
	local head = body * cf(0, 2.58, 0) * angle(0.82, 0, 0)
	block(group, "Pegbox", head * cf(0, 0.27, 0), size(0.42, 0.63, 0.23), walnut, "smooth")
	block(group, "Crown", head * cf(0, 0.59, 0), size(0.48, 0.09, 0.28), brass, "smooth")
	for _, y in { 0.14, 0.41 } do
		cylinder(
			group,
			"Pin",
			head * cf(0, y, 0) * angle(0, 0, quarterTurn),
			0.69,
			0.08,
			ebony,
			"smooth"
		)
		for _, side in sides do
			block(
				group,
				"TuningPeg",
				head * cf(side * 0.34, y, 0),
				size(0.12, 0.17, 0.14),
				brass,
				"smooth"
			)
		end
	end
end

local function moonStaff(group: Folder, socket: CFrame, v: Catalog.Visual)
	-- A tapered, open arc leaves a sliver of sky around the floating star.
	local moon = socket * cf(0, 0.77, 0) * angle(0, 0, -0.34)
	for i = -4, 3 do
		local a, b = i * 0.56, (i + 1) * 0.56
		local width = 0.31 - 0.065 * math.abs(i + 0.5)
		span(
			group,
			"Crescent",
			moon,
			-0.59 * math.cos(a),
			0.59 * math.sin(a),
			-0.59 * math.cos(b),
			0.59 * math.sin(b),
			width,
			0.22,
			v.trim
		)
	end
	star(group, moon * cf(0.13, 0, 0), v.accent)
	jewel(group, socket * cf(0, 0.13, -0.18), 0.34, v.trim, v.accent)
end

local function starBloom(group: Folder, socket: CFrame, v: Catalog.Visual)
	local center = socket * cf(0, 0.81, 0)
	for i = 0, 7 do
		local long = i % 2 == 0
		local ray = center * angle(0, 0, i * math.pi / 4)
		if long then
			peak(group, "StarPoint", ray * cf(0, 0.44, 0), size(0.31, 0.8, 0.21), v.trim, "smooth")
		else
			peak(group, "Petal", ray * cf(0, 0.33, 0), size(0.25, 0.56, 0.16), v.accent, "neon")
		end
	end
	jewel(group, center * cf(0, 0, -0.13), 0.59, v.armor, v.accent)
	block(
		group,
		"Starlight",
		center * cf(0, 0, -0.27) * diamond,
		size(0.18, 0.18, 0.08),
		steel,
		"neon"
	)
end

local function staff(group: Folder, socket: CFrame, v: Catalog.Visual)
	for _, side in sides do
		span(group, "Cradle", socket, 0, 0, side * 0.52, 0.34, 0.17, 0.25, v.trim)
		local claw = socket * cf(side * 0.52, 0.31, 0) * angle(0, 0, side * 0.16)
		wedge(
			group,
			"Claw",
			claw * cf(0, 0.4, 0) * angle(0, -side * quarterTurn, 0),
			size(0.22, 0.89, 0.24),
			v.trim,
			"smooth"
		)
	end
	local orb = socket * cf(0, 0.8, 0)
	local crystal = Style.ball(group, "Orb", orb, 0.58, v.accent)
	Style.style(crystal, "neon")
	for _, side in sides do
		peak(
			group,
			"Facet",
			orb * cf(0, side * 0.28, 0) * (if side < 0 then inverted else CFrame.identity),
			size(0.47, 0.41, 0.34),
			v.accent,
			"neon"
		)
	end
	block(group, "Glint", orb * cf(0, 0, -0.29) * diamond, size(0.21, 0.21, 0.08), steel, "smooth")
	if v.aura then
		local orbit = orb * angle(0.56, 0, -0.47)
		ring(group, orbit, 0.75, v.accent, 8)
		for _, side in sides do
			block(
				group,
				"Rune",
				orbit * cf(side * 0.75, 0, 0) * diamond,
				size(0.2, 0.2, 0.16),
				gold,
				"smooth"
			)
		end
	end
end

local function spear(group: Folder, socket: CFrame, hero: Catalog.Hero)
	local v = hero.visual
	local halberd = hero.id == "town_halberdier"
	local head = socket * cf(0, 0.35, 0)
	local metal = if halberd then steel else v.trim
	block(group, "Neck", socket * cf(0, 0.17, 0), size(0.23, 0.38, 0.23), v.armor, "smooth")
	peak(group, "Spearhead", head * cf(0, 0.42, 0), size(0.56, 1, 0.21), metal, "smooth")
	peak(
		group,
		"Ridge",
		head * cf(0, 0.3, -0.12),
		size(0.19, 0.79, 0.06),
		if halberd then v.armor else v.accent,
		if halberd then "smooth" else "neon"
	)
	if halberd then
		span(group, "Beard", head, 0, -0.12, 0.59, -0.24, 0.4, 0.18, v.armor)
		for _, side in sides do
			local flare = head * cf(0.62, side * 0.29 - 0.19, 0)
			wedge(
				group,
				"Axe",
				flare
					* (if side < 0 then inverted else CFrame.identity)
					* angle(0, side * quarterTurn, 0),
				size(0.22, 0.62, 0.47),
				steel,
				"smooth"
			)
		end
		peak(
			group,
			"BackSpike",
			head * cf(-0.34, -0.08, 0) * angle(0, 0, quarterTurn),
			size(0.36, 0.59, 0.19),
			steel,
			"smooth"
		)
	else
		for _, side in sides do
			local barb = socket * cf(side * 0.26, 0.14, 0) * angle(0, 0, -side * 0.86)
			peak(group, "Wing", barb, size(0.31, 0.65, 0.17), metal, "smooth")
		end
	end
	jewel(group, socket * cf(0, 0.12, -0.2), 0.28, metal, v.accent)
	local pennant = socket * cf(0, -0.34, 0.04) * angle(0, -0.38, 0.36)
	block(group, "Pennant", pennant * cf(-0.23, 0, 0), size(0.51, 0.32, 0.09), v.accent, "smooth")
	wedge(
		group,
		"Streamers",
		pennant * cf(-0.61, 0, 0) * angle(0, quarterTurn, 0),
		size(0.09, 0.32, 0.32),
		v.accent,
		"smooth"
	)
end

local function scythe(group: Folder, socket: CFrame, v: Catalog.Visual, compact: boolean)
	-- Turn the cutting plane forward on the grid, clear of the next tile.
	local blade = socket * angle(0, if compact then 1.04 else 0.68, 0)
	peak(
		group,
		"Poll",
		blade * cf(-0.41, 0.12, 0) * angle(0, 0, quarterTurn),
		size(0.39, 0.7, 0.2),
		v.trim,
		"smooth"
	)
	local edge = blade * cf(0, 0.09, 0) * angle(0, 0, 0.48)
	local step = if compact then 0.34 else 0.55
	for i = 1, 4 do
		local width = 0.54 - i * 0.075
		block(
			group,
			"CrescentBlade",
			edge * cf(step / 2, 0, 0),
			size(step + 0.1, width, 0.2),
			v.armor:Lerp(v.trim, 0.33),
			"smooth"
		)
		block(
			group,
			"SoulEdge",
			edge * cf(step / 2, -width / 2, 0),
			size(step + 0.03, 0.08, 0.21),
			v.accent,
			"neon"
		)
		edge *= cf(step, 0, 0) * angle(0, 0, -0.46)
	end
	wedge(
		group,
		"Hook",
		edge * cf(0.35, 0, 0) * angle(0, -quarterTurn, 0),
		size(0.19, 0.23, 0.79),
		v.accent,
		"neon"
	)
	cylinder(
		group,
		"Collar",
		blade * cf(0, 0.14, 0) * angle(quarterTurn, 0, 0),
		0.29,
		0.64,
		v.trim,
		"smooth"
	)
	jewel(group, blade * cf(0, 0.14, -0.18), 0.34, ink, v.accent)
end

local function polearm(group: Folder, grip: CFrame, hero: Catalog.Hero, compact: boolean)
	local v = hero.visual
	local kind = v.weapon
	local pole = grip * angle(-0.04, 0, if compact then -0.075 else -0.19)
	local haft = if kind == "spear" then leather else v.armor:Lerp(ink, 0.42)
	local top = if kind == "staff" then 1.66 elseif kind == "spear" then 1.99 else 2.24
	cylinder(group, "Haft", pole * cf(0, (top - 2.29) / 2, 0), top + 2.29, 0.19, haft, "smooth")
	cylinder(group, "Wrap", pole, 1.47, 0.23, ink, "smooth")
	for _, side in sides do
		cylinder(group, "Binding", pole * cf(0, side * 0.72, 0), 0.12, 0.27, v.trim, "smooth")
	end
	cylinder(group, "ButtCap", pole * cf(0, -2.29, 0), 0.26, 0.32, v.trim, "smooth")
	peak(group, "Heel", pole * cf(0, -2.59, 0) * inverted, size(0.32, 0.42, 0.21), steel, "smooth")
	local socket = pole * cf(0, top, 0)
	cylinder(group, "Ferrule", socket, 0.32, 0.41, v.trim, "smooth")
	cylinder(group, "Socket", socket * cf(0, 0.11, 0), 0.13, 0.55, v.armor, "smooth")
	if hero.id == "field_herbalist" then
		leafLantern(group, socket, v)
	elseif hero.id == "moonlight_priestess" then
		moonStaff(group, socket, v)
	elseif hero.id == "astral_oracle" then
		starBloom(group, socket, v)
	elseif kind == "staff" then
		staff(group, socket, v)
	elseif kind == "spear" then
		spear(group, socket, hero)
	else
		scythe(group, socket, v, compact)
	end
end

-- A hollow diamond at the butt keeps the ring legible at summon scale.
local function pommelRing(group: Folder, at: CFrame, diameter: number, color: Color3)
	for i = 0, 3 do
		local face = at * diamond * angle(0, 0, i * quarterTurn)
		block(
			group,
			"PommelRing",
			face * cf(0, diameter / 2, 0),
			size(diameter + 0.07, 0.087, 0.13),
			color,
			"smooth"
		)
	end
end

local function katana(group: Folder, hilt: CFrame, v: Catalog.Visual)
	block(group, "Tsuka", hilt, size(0.23, 1.65, 0.2), ink, "smooth")
	for i = -3, 3 do
		block(
			group,
			"Wrap",
			hilt * cf(0, i * 0.22, -0.095) * diamond,
			size(0.14, 0.14, 0.06),
			v.trim,
			"smooth"
		)
	end
	cylinder(group, "Kashira", hilt * cf(0, -0.84, 0), 0.14, 0.32, gold, "smooth")
	local guard = hilt * cf(0, 0.79, 0)
	local tsuba = cylinder(group, "Tsuba", guard, 0.11, 0.82, gold, "smooth")
	tsuba.Material = Enum.Material.Metal
	cylinder(group, "GuardInset", guard * cf(0, 0.06, 0), 0.06, 0.63, ink, "smooth")
	for _, side in sides do
		cylinder(group, "Inlay", guard * cf(side * 0.23, 0.09, 0), 0.04, 0.11, gold, "smooth")
	end
	cylinder(group, "Habaki", guard * cf(0, 0.17, 0), 0.19, 0.31, gold, "smooth")
	local blade = guard * cf(0, 0.24, 0)
	for _ = 1, 3 do
		block(group, "Katana", blade * cf(0, 0.33, 0), size(0.18, 0.69, 0.13), steel, "smooth")
		block(group, "Hamon", blade * cf(0.103, 0.33, 0), size(0.062, 0.69, 0.14), v.accent, "neon")
		blade *= cf(0, 0.66, 0) * angle(0, 0, 0.125)
	end
	wedge(
		group,
		"Kissaki",
		blade * cf(0, 0.21, 0) * angle(0, -quarterTurn, 0),
		size(0.14, 0.48, 0.24),
		v.accent,
		"neon"
	)
end

local function dagger(group: Folder, hilt: CFrame, v: Catalog.Visual, side: number)
	block(group, "Grip", hilt, size(0.18, 1.4, 0.19), ink, "smooth")
	pommelRing(group, hilt * cf(0, -0.88, 0), 0.28, v.trim)
	local guard = hilt * cf(0, 0.67, 0)
	for _, dir in sides do
		span(group, "HookGuard", guard, 0, 0, dir * 0.4, 0.18, 0.13, 0.22, v.trim)
	end
	jewel(group, guard * cf(0, 0, -0.13), 0.21, v.trim, v.accent)
	block(group, "Blade", guard * cf(0, 0.37, 0), size(0.33, 0.74, 0.15), steel, "smooth")
	block(group, "Edge", guard * cf(side * 0.17, 0.39, 0), size(0.07, 0.71, 0.16), v.accent, "neon")
	local tip = guard * cf(0, 0.7, 0) * angle(0, 0, side * 0.31)
	wedge(
		group,
		"Fang",
		tip * cf(0, 0.36, 0) * angle(0, -side * quarterTurn, 0),
		size(0.15, 0.82, 0.38),
		v.accent,
		"neon"
	)
end

local function sword(group: Folder, hilt: CFrame, hero: Catalog.Hero)
	local v = hero.visual
	local great = v.weapon == "greatsword"
	local radiant = great and (hero.rarity == "Legendary" or hero.rarity == "Mythic")
	local butt = if great then -1.08 else -0.76
	local guard = hilt * cf(0, if great then 0.84 else 0.74, 0)
	local width = if great then 0.68 else 0.39
	local length = if great then 1.85 else 1.65
	local edgeColor = if radiant then v.accent else steel
	local finish: "neon" | "smooth" = if radiant then "neon" else "smooth"
	cylinder(group, "Hilt", hilt * cf(0, (butt + 0.8) / 2, 0), 0.8 - butt, 0.22, leather, "smooth")
	for _, y in { butt + 0.1, butt + 0.28, 0.56 } do
		cylinder(group, "Wrap", hilt * cf(0, y, 0) * angle(0, 0, 0.19), 0.09, 0.25, ink, "smooth")
	end
	if great then
		pommelRing(group, hilt * cf(0, butt - 0.23, 0), 0.36, v.trim)
	else
		jewel(group, hilt * cf(0, butt - 0.07, 0), 0.33, v.trim, v.accent)
	end
	block(group, "Guard", guard, size(width + 0.64, 0.18, 0.31), v.trim, "smooth")
	for _, side in sides do
		local wing = guard * cf(side * (width / 2 + 0.33), 0.1, 0)
		wedge(
			group,
			"Quillon",
			wing * angle(0, 0, side * 0.32) * angle(0, side * quarterTurn, 0),
			size(0.3, if great then 0.4 else 0.29, 0.46),
			v.trim,
			"smooth"
		)
	end
	jewel(group, guard * cf(0, 0.04, -0.21), if great then 0.48 else 0.35, v.armor, v.accent)

	local blade = guard * cf(0, if great then 0.3 else 0.08, 0)
	local faceColor = steel:Lerp(v.armor, if great then 0.52 else 0.36)
	if great then
		block(group, "Ricasso", guard * cf(0, 0.17, 0), size(0.42, 0.39, 0.22), faceColor, "smooth")
	end
	block(
		group,
		"Blade",
		blade * cf(0, length / 2, 0),
		size(width - 0.22, length, 0.19),
		faceColor,
		"smooth"
	)
	-- The edge runs right to the point, widening slightly at the ricasso.
	for _, side in sides do
		local facet = blade * cf(side * (width / 2 - 0.08), length / 2, 0)
		block(group, "Edge", facet, size(0.074, length, 0.16), edgeColor, finish)
		wedge(
			group,
			"Bevel",
			facet * cf(side * 0.057, 0, 0) * angle(0, -side * quarterTurn, 0),
			size(0.14, length, 0.068),
			edgeColor,
			finish
		)
	end
	local tip = if great then 0.64 else 0.49
	peak(
		group,
		"Point",
		blade * cf(0, length + tip / 2 - 0.018, 0),
		size(width - 0.09, tip, 0.19),
		edgeColor,
		finish
	)
	local fuller = blade * cf(0, length * 0.48, -0.104)
	block(
		group,
		"Fuller",
		fuller,
		size(if great then 0.15 else 0.065, length * 0.84, 0.042),
		if great then v.armor else steel,
		"smooth"
	)
	if great then
		peak(group, "Rune", fuller * cf(0, 0.25, -0.028), size(0.11, 1.31, 0.045), v.accent, "neon")
	end
end

local function blade(
	group: Folder,
	grip: CFrame,
	hero: Catalog.Hero,
	side: number,
	compact: boolean
)
	local v = hero.visual
	if v.weapon == "daggers" then
		local lean = if compact then 0.45 else 0.53
		dagger(group, grip * angle(-0.09, 0, -side * lean), v, side)
		return
	end
	-- Turn the whole hilt, including its guard. Local +X is the forward edge
	-- (the hamon), so the katana's bend toward -X runs back toward the wielder.
	local twoHanded = hero.id == "runeblade_knight"
	local lean = if twoHanded
		then 0.43
		elseif compact then 0.135
		elseif v.weapon == "greatsword" then 0.31
		else 0.18
	local hand = if twoHanded then grip * cf(-0.12, 0, 0) else grip
	local hilt = hand
		* angle(if twoHanded then -0.32 else -0.24, 0, -lean)
		* angle(0, quarterTurn, 0)
	if v.weapon == "katana" then
		katana(group, hilt, v)
	else
		sword(group, hilt, hero)
	end
end

local function fortressShield(group: Folder, at: CFrame, v: Catalog.Visual)
	-- Carry the battlements up above the fist, leaving the lower point clear of the ground.
	local face = at * cf(0, 0, -0.22)
	block(group, "Shield", at, size(2.01, 1.84, 0.38), v.trim, "smooth")
	peak(group, "Kite", at * cf(0, -1.48, 0) * inverted, size(2.01, 1.14, 0.38), v.trim, "smooth")
	block(group, "Field", face, size(1.77, 1.62, 0.14), v.armor)
	peak(
		group,
		"Point",
		face * cf(0, -1.31, 0) * inverted,
		size(1.77, 1.03, 0.14),
		v.armor,
		"smooth"
	)
	for i = -1, 1 do
		local merlon = at * cf(i * 0.78, 1.03, 0)
		block(group, "Battlement", merlon, size(0.45, 0.31, 0.38), v.trim, "smooth")
		block(
			group,
			"Stone",
			merlon * cf(0, -0.1, -0.21),
			size(0.27, 0.34, 0.14),
			v.armor,
			"smooth"
		)
	end
	local crest = face * cf(0, 0, -0.13)
	for _, side in sides do
		span(group, "Chevron", crest, 0, -0.79, side * 0.8, -0.14, 0.17, 0.15, v.trim)
		span(group, "Rampart", crest, 0, 0, side * 0.76, 0.54, 0.14, 0.15, v.trim)
		stud(group, crest * cf(side * 0.78, -0.69, 0), 0.16, v.trim)
	end
	peak(
		group,
		"Fissure",
		crest * cf(0, -0.96, 0) * inverted,
		size(0.24, 1.27, 0.18),
		v.accent,
		"neon"
	)
	jewel(group, crest * cf(0, -0.07, -0.11), 0.77, v.trim, v.accent)
end

local function shield(group: Folder, grip: CFrame, hero: Catalog.Hero)
	local v = hero.visual
	local at = grip * cf(0, 0.18, -0.63) * angle(0, 0.19, 0)
	block(group, "Handle", grip * cf(0, 0, -0.32), size(0.2, 0.83, 0.67), leather, "smooth")
	if hero.id == "obsidian_bastion" then
		fortressShield(group, at, v)
		return
	end
	block(group, "Shield", at, size(1.62, 1.44, 0.26), v.trim, "smooth")
	peak(group, "Kite", at * cf(0, -1.16, 0) * inverted, size(1.62, 0.9, 0.26), v.trim, "smooth")
	local field = at * cf(0, 0, -0.16)
	block(group, "Field", field, size(1.4, 1.24, 0.11), v.armor, "smooth")
	peak(group, "Point", field * cf(0, -1, 0) * inverted, size(1.4, 0.78, 0.11), v.armor, "smooth")
	local rim = at * cf(0, 0, -0.22)
	local top =
		block(group, "TopRim", rim * cf(0, 0.67, 0), size(1.66, 0.14, 0.14), v.trim, "smooth")
	top.Material = Enum.Material.Metal
	for _, side in sides do
		local rail =
			span(group, "Rim", rim, side * 0.76, 0.69, side * 0.76, -0.68, 0.13, 0.14, v.trim)
		local taper = span(group, "Rim", rim, side * 0.76, -0.66, 0, -1.53, 0.13, 0.14, v.trim)
		rail.Material = Enum.Material.Metal
		taper.Material = Enum.Material.Metal
		for _, y in { -0.61, 0.65 } do
			stud(group, rim * cf(side * 0.74, y, -0.09), 0.16, gold)
		end
	end
	block(group, "Pale", rim * cf(0, -0.34, 0), size(0.16, 1.96, 0.09), v.trim, "smooth")
	block(group, "Fess", rim * cf(0, 0.08, 0), size(1.44, 0.16, 0.1), v.trim, "smooth")
	jewel(group, rim * cf(0, 0.08, -0.11), 0.57, v.trim, v.accent)
end

local function equip(
	group: Folder,
	arm: BasePart,
	hero: Catalog.Hero,
	side: number,
	compact: boolean
)
	local v = hero.visual
	local upright = arm.CFrame.Rotation:Inverse()
	if plated(v) then
		pauldron(group, v, side, upright)
	end
	-- Counter the shoulder lift to keep the weapon upright at the R6 hand.
	local longBlade = v.weapon == "katana" or v.weapon == "greatsword"
	local grip = cf(0, -0.8, if longBlade and side == 1 then -0.3 else -0.21) * upright
	if hero.id == "sylvan_ranger" and side < 0 then
		bow(group, arm, cf(0, -0.94, -0.28) * upright, v)
		return
	elseif side == -1 and v.shield then
		shield(group, grip, hero)
	elseif side == 1 then
		local articulated = hero.rarity == "Legendary" or hero.rarity == "Mythic"
		if articulated then
			-- Shoulder armor stays on the arm when the weapon turns in the hand.
			fit(group, arm)
			group = folder(group, "Weapon")
		end
		if hero.id == "crossbow_scout" then
			crossbow(group, grip, v)
		elseif v.weapon == "staff" or v.weapon == "spear" or v.weapon == "scythe" then
			polearm(group, grip, hero, compact)
		else
			blade(group, grip, hero, side, compact)
		end
		if articulated then
			fit(group, arm, "WeaponGrip", grip)
			return
		end
	elseif v.weapon == "daggers" then
		blade(group, grip, hero, side, compact)
	end
	fit(group, arm)
end

-- A pinion tapers from its root to the given wingtip in the local XY plane.
local function pinion(
	group: Folder,
	at: CFrame,
	start: Vector3,
	tip: Vector3,
	width: number,
	color: Color3,
	glow: boolean?
)
	local delta = tip - start
	local center = at * cf((start + tip) * 0.5) * angle(0, 0, -math.atan2(delta.X, delta.Y))
	peak(
		group,
		"Feather",
		center,
		size(width, delta.Magnitude, 0.18),
		color,
		if glow then "neon" else "smooth"
	)
end

local function angelWing(
	group: Folder,
	at: CFrame,
	v: Catalog.Visual,
	side: number,
	reach: number,
	enemy: boolean?
)
	local radiant = v.halo and v.weapon == "staff"
	local ivory = Color3.fromHex("fff9e9")
	local plumage = if enemy then v.armor:Lerp(v.trim, 0.45) elseif v.halo then ivory else steel
	local contrast = if radiant
		then v.accent
		else plumage:Lerp(v.armor, if v.halo then 0.18 else 0.24)
	local roots = { 1.42, 1.25, 1.05, 0.85, 0.65 }
	local tips = { 3.22, 2.23, 1.18, 0.11, -0.81 }
	local lengths = { 3.34, 3.61, 3.51, 3.22, 2.66 }
	for i, y in roots do
		local layer = at * cf(0, 0, 0.045 * i)
		pinion(
			group,
			layer,
			size(side * (1.24 - 0.08 * i), y, 0),
			size(reach * lengths[i], tips[i], 0),
			1.12,
			if i % 2 == 0 then contrast else plumage,
			radiant and i % 2 == 0
		)
	end
	local front = at * cf(0, 0, -0.06)
	span(group, "WingBone", front, side * 0.62, 0.65, side * 1.37, 1.67, 0.24, 0.32, v.trim)
	span(group, "LeadingEdge", front, side * 1.33, 1.63, reach * 3.28, 3.17, 0.14, 0.21, v.trim)
	for i = 0, 2 do
		local layer = front * cf(0, 0, -0.04 * i)
		pinion(
			group,
			layer,
			size(side * 0.98, 1.26 - i * 0.23, 0),
			size(reach * (2.51 - 0.09 * i), 2.23 - i * 0.82, 0),
			0.68,
			if i == 1 then v.accent else plumage,
			radiant and i == 1
		)
	end
end

-- Split an oblique membrane along its altitude. Using the longest side as
-- the base keeps both right triangles inside the three rib endpoints.
local function membrane(
	group: Folder,
	at: CFrame,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	color: Color3
)
	local ab, bc, ca = (b - a).Magnitude, (c - b).Magnitude, (a - c).Magnitude
	if bc > ab and bc >= ca then
		a, b, c = b, c, a
	elseif ca > ab then
		a, b, c = c, a, b
	end
	local axis = (b - a).Unit
	local foot = a + axis * (c - a):Dot(axis)
	local rise = c - foot
	for _, endPoint in { a, b } do
		local run = foot - endPoint
		if run.Magnitude > 0.01 then
			local normal = rise.Unit:Cross(run.Unit)
			local panel = CFrame.fromMatrix((endPoint + c) / 2, normal, rise.Unit, run.Unit)
			wedge(
				group,
				"Membrane",
				at * panel,
				size(0.12, rise.Magnitude, run.Magnitude),
				color,
				"neon"
			)
		end
	end
end

local function dragonWing(group: Folder, at: CFrame, v: Catalog.Visual, side: number, reach: number)
	local elbow = size(side * 1.36, 1.79, 0)
	local knuckle = size(reach * 2.51, 2.51, 0)
	local ends = {
		size(side * 0.73, 0.44, 0),
		size(reach * 2.09, -0.55, 0),
		size(reach * 3.03, -0.14, 0),
		size(reach * 3.64, 0.56, 0),
	}
	local leatherWing = v.armor:Lerp(ink, 0.21)
	local glow = v.armor:Lerp(v.trim, 0.5)
	membrane(group, at, elbow, knuckle, ends[1], glow)
	for i, point in ends do
		if i > 1 then
			local last = ends[i - 1]
			local notch = (last + point) / 2 + size(0, 0.49, 0)
			membrane(group, at, knuckle, last, notch, glow)
			membrane(group, at, knuckle, notch, point, glow)
		end
		span(group, "WingRib", at, knuckle.X, knuckle.Y, point.X, point.Y, 0.15, 0.22, leatherWing)
	end
	span(group, "Humerus", at, ends[1].X, ends[1].Y, elbow.X, elbow.Y, 0.28, 0.32, v.trim)
	span(group, "Spar", at, elbow.X, elbow.Y, knuckle.X, knuckle.Y, 0.24, 0.31, v.trim)
	peak(
		group,
		"WingClaw",
		at * cf(knuckle) * angle(0, 0, -side * 0.39) * cf(0, 0.23, 0),
		size(0.37, 0.74, 0.26),
		v.accent,
		"neon"
	)
	jewel(group, at * cf(knuckle) * cf(0, 0, -0.17), 0.37, v.trim, v.accent)
end

local function wings(
	pack: Folder,
	torso: BasePart,
	v: Catalog.Visual,
	compact: boolean,
	enemy: boolean?
)
	for _, side in sides do
		local name = if side < 0 then "Left Wing" else "Right Wing"
		local group = folder(pack, name)
		-- Tuck the outer flight feathers inwards on the four-stud plot grid.
		local reach = side * (if compact then 0.71 else 1)
		local root = cf(side * 0.64, 0.62, 0.84)
		block(group, "WingSocket", root, size(0.48, 0.56, 0.72), v.trim, "smooth")
		local plane = root
			* angle(0, -side * (if compact then 0.41 else 0.24), 0)
			* cf(-side * 0.64, -0.62, 0.2)
		if v.headgear == "horns" then
			dragonWing(group, plane, v, side, reach)
		else
			angelWing(group, plane, v, side, reach, enemy)
		end
		fit(group, torso, name, root)
	end
end

local function cape(group: Folder, v: Catalog.Visual)
	local shade = v.armor:Lerp(ink, 0.24)
	local cloth = cf(0, 0.89, 0.57) * angle(-0.23, 0, 0)
	block(group, "Collar", cf(0, 0.9, 0.59), size(1.89, 0.38, 0.23), shade, "smooth")
	block(group, "CollarTrim", cf(0, 1.09, 0.59), size(1.93, 0.1, 0.27), v.trim, "smooth")
	block(group, "Cape", cloth * cf(0, -1.44, 0), size(1.77, 2.94, 0.14), shade, "smooth")
	peak(
		group,
		"Train",
		cloth * cf(0, -3.19, 0) * inverted,
		size(1.77, 0.59, 0.14),
		shade,
		"smooth"
	)
	for _, side in sides do
		local fold = cloth * cf(side * 0.67, 0, 0.04) * angle(-0.03, 0, side * 0.16)
		local seam = shade:Lerp(ink, 0.22)
		block(group, "Fold", fold * cf(0, -1.38, 0), size(0.68, 2.8, 0.17), seam, "smooth")
		wedge(
			group,
			"SplitHem",
			fold * cf(0, -3, 0) * inverted * angle(0, -side * quarterTurn, 0),
			size(0.17, 0.49, 0.68),
			seam,
			"smooth"
		)
		block(
			group,
			"Braid",
			fold * cf(side * 0.31, -1.59, 0),
			size(0.12, 3.23, 0.21),
			v.trim,
			"smooth"
		)
		block(group, "ClaspStrap", cf(side * 0.83, 1, 0), size(0.22, 0.11, 1.19), v.trim, "smooth")
		stud(group, cf(side * 0.83, 0.89, -0.56), 0.29, v.trim)
	end
end

local function quiver(group: Folder, v: Catalog.Visual)
	local bag = cf(-0.42, 0.09, if v.cape then 1.16 else 0.94) * angle(-0.21, 0, 0.65)
	span(group, "Baldric", cf(0, 0, -0.53), -0.81, 0.91, 0.84, -0.91, 0.2, 0.075, leather)
	block(group, "Buckle", cf(0.32, -0.34, -0.59) * diamond, size(0.29, 0.29, 0.08), gold, "smooth")
	block(group, "Strap", cf(-0.85, 0.96, 0.11), size(0.22, 0.16, 1.39), leather, "smooth")
	cylinder(group, "Quiver", bag, 2.13, 0.74, leather, "smooth")
	for _, side in sides do
		cylinder(group, "Band", bag * cf(0, side * 0.98, 0), 0.16, 0.81, gold, "smooth")
	end
	cylinder(group, "Mouth", bag * cf(0, 1.07, 0), 0.05, 0.62, ink, "smooth")
	for i = -1, 1 do
		local shaft = bag * cf(i * 0.18, 1.02, i * 0.06) * angle(0, 0, -i * 0.16)
		local length = 1.05 - math.abs(i) * 0.13
		block(
			group,
			"ArrowShaft",
			shaft * cf(0, length / 2, 0),
			size(0.075, length, 0.075),
			gold,
			"smooth"
		)
		fletching(group, shaft * cf(0, length, 0) * inverted, v.accent)
	end
end

local function scabbard(group: Folder, v: Catalog.Visual)
	local sheath = cf(0, 0, 1.04) * angle(-0.23, 0, 0.85)
	block(group, "BeltLoop", cf(0, 0, 0.78), size(0.6, 0.37, 0.6), leather, "smooth")
	block(group, "Scabbard", sheath, size(0.33, 4.38, 0.28), ink, "smooth")
	for _, side in sides do
		block(
			group,
			"Binding",
			sheath * cf(0, side * 2.14, 0),
			size(0.39, 0.19, 0.33),
			gold,
			"smooth"
		)
		block(
			group,
			"Silk",
			sheath * cf(0, side * 1.8, 0),
			size(0.36, 0.21, 0.32),
			v.trim,
			"smooth"
		)
	end
end

local function back(group: Folder, hero: Catalog.Hero)
	local v = hero.visual
	if hero.id == "tavern_bard" then
		local sash = cf(0, 0, -0.56)
		span(group, "Sash", sash, -0.79, 0.9, 0.81, -0.86, 0.36, 0.11, v.armor)
		span(group, "Braid", sash * cf(0, 0, -0.06), -0.71, 0.97, 0.89, -0.79, 0.06, 0.06, v.trim)
		jewel(group, sash * cf(-0.39, 0.46, -0.11), 0.35, v.trim, v.accent)
	elseif hero.id == "moonlight_priestess" or hero.id == "astral_oracle" then
		local stole = cf(0, 0, -0.56)
		for _, side in sides do
			span(group, "Stole", stole, 0, 0.34, side * 0.79, 0.9, 0.31, 0.1, v.armor)
			span(
				group,
				"Braid",
				stole * cf(0, 0, -0.055),
				0,
				0.23,
				side * 0.84,
				0.82,
				0.08,
				0.06,
				v.trim
			)
		end
		jewel(group, stole * cf(0, 0.27, -0.1), 0.39, v.trim, v.accent)
	elseif hero.id == "starlight_archmage" then
		local orbit = cf(0, 1.16, 1.35) * angle(quarterTurn, 0, 0)
		ring(group, orbit, 1.82, v.accent, 12)
		for i = 1, 6 do
			local mark = orbit * angle(0, i * math.pi / 3, 0) * cf(0, 0, 1.82)
			star(group, mark * angle(-quarterTurn, 0, 0), v.trim)
		end
	elseif hero.id == "chrono_sovereign" then
		local clock = cf(0, 1.25, 1.35) * angle(quarterTurn, 0, 0)
		ring(group, clock, 1.89, v.accent, 16)
		for hour = 1, 12 do
			local spoke = clock * angle(0, hour * math.pi / 6, 0)
			block(
				group,
				"Hour",
				spoke * cf(0, 0, 1.88),
				size(0.12, 0.15, if hour % 3 == 0 then 0.57 else 0.31),
				gold,
				"smooth"
			)
		end
	end
	if v.cape then
		cape(group, v)
	end
	if v.weapon == "bow" then
		quiver(group, v)
	elseif v.weapon == "katana" then
		scabbard(group, v)
	end
end

local function nameplate(head: BasePart, hero: Catalog.Hero, scale: number)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Nameplate"
	gui.Size = UDim2.fromScale(3.56, 0.91)
	gui.StudsOffsetWorldSpace =
		size(0, (if hero.visual.headgear == "wizardHat" then 3.25 else 2.6) * scale, 0)
	gui.StudsOffset = Vector3.zero
	gui.SizeOffset = Vector2.zero
	gui.ExtentsOffset = Vector3.zero
	gui.ExtentsOffsetWorldSpace = Vector3.zero
	gui.LightInfluence = 0
	-- Keep the front row readable when the camera looks across a full plot.
	gui.MaxDistance = if scale < 1 then 24 else 39
	gui.AlwaysOnTop = false
	gui.Parent = head
	local plate = Instance.new("Frame")
	plate.AnchorPoint = Vector2.new(0.5, 0.5)
	plate.Position = UDim2.fromScale(0.5, 0.5)
	plate.Size = UDim2.fromScale(1, 1)
	plate.BackgroundTransparency = 1
	plate.Parent = gui
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(168, 40)
	limit.Parent = plate
	local subtitle = string.upper(hero.rarity) .. " • " .. Catalog.formatOdds(hero.odds)
	for index, text in { hero.name, subtitle } do
		local label = Instance.new("TextLabel")
		label.Name = if index == 1 then "HeroName" else "Rarity"
		label.Size = UDim2.fromScale(1, if index == 1 then 0.56 else 0.44)
		label.Position = UDim2.fromScale(0, if index == 1 then 0 else 0.56)
		label.BackgroundColor3 = ink
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.Font = Enum.Font.FredokaOne
		label.Text = text
		label.TextScaled = true
		local textLimit = Instance.new("UITextSizeConstraint")
		textLimit.MaxTextSize = if index == 1 then 18 else 15
		textLimit.Parent = label
		label.TextColor3 = if index == 1
			then Color3.new(1, 1, 1)
			else Catalog.rarities[hero.rarity].color
		local outline = Instance.new("UIStroke")
		outline.Color = Color3.new(0, 0, 0)
		outline.Thickness = 2
		outline.Parent = label
		label.Parent = plate
	end
end

local function barFrame(
	parent: Instance,
	name: string,
	color: Color3,
	dimensions: UDim2,
	radius: number?
): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.Size = dimensions
	frame.BackgroundColor3 = color
	frame.BorderSizePixel = 0
	if radius then
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, radius)
		corner.Parent = frame
	end
	frame.Parent = parent
	return frame
end

local function barStroke(frame: Frame, color: Color3, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = frame
end

local white = Color3.new(1, 1, 1)
local fullBar = UDim2.fromScale(1, 1)
local emptyBar = UDim2.fromScale(0, 1)

local function gloss(frame: Frame, top: Color3, bottom: Color3)
	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(top, bottom)
	gradient.Rotation = 90
	gradient.Parent = frame
	local shine = barFrame(frame, "Highlight", white, UDim2.fromScale(1, 0.3), 1)
	shine.BackgroundTransparency = 0.63
end

local function rageBar(panel: Frame, model: Model)
	local rage = barFrame(panel, "Rage", hex("090c1d"), UDim2.new(1, -16, 0.36, -3), 2)
	rage.Position = UDim2.new(0, 13, 0.64, 0)
	local flashes: { Frame } = {}
	local count = BattleConfig.rageAttacks
	for i = 1, count do
		local pip = barFrame(rage, "Pip" .. i, hex("46354a"), UDim2.new(1 / count, -2, 1, 0), 1)
		pip.Position = UDim2.new((i - 1) / count, 1, 0, 0)
		local charge = barFrame(pip, "RageFill", white, emptyBar, 1)
		gloss(charge, hex("ffed50"), hex("ff820c"))
		local flash = barFrame(pip, "RageFlash", white, fullBar, 1)
		gloss(flash, white, hex("ffdf56"))
		barStroke(flash, hex("ffb61e"), 1)
		flash.ZIndex = 2
		flash.Visible = false
		flashes[i] = flash
	end
	-- The fifth pip is spent immediately. Keep all five lit for the cast
	-- without overwriting any charge earned during it.
	model:GetAttributeChangedSignal("BattleState"):Connect(function()
		local casting = model:GetAttribute("BattleState") == "Rage"
		for _, flash in flashes do
			flash.Visible = casting
		end
	end)
end

local drainInfo = TweenInfo.new(0.33, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local drains: { [Frame]: Tween } = {}

local function combatBar(head: BasePart, hero: Catalog.Hero, scale: number, enemy: boolean)
	local gui = Instance.new("BillboardGui")
	gui.Name = "CombatBar"
	gui.Size = UDim2.new(2.8 * scale, 28, if enemy then 0.23 else 0.4, if enemy then 10 else 15)
	gui.StudsOffsetWorldSpace =
		size(0, (if hero.visual.headgear == "wizardHat" then 2.95 else 2.35) * scale, 0)
	gui.StudsOffset = Vector3.zero
	gui.SizeOffset = Vector2.zero
	gui.ExtentsOffset = Vector3.zero
	gui.ExtentsOffsetWorldSpace = Vector3.zero
	gui.LightInfluence = 0
	gui.MaxDistance = 95
	gui.AlwaysOnTop = true
	gui.ClipsDescendants = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local border = hex("080b1b")
	local panel = barFrame(gui, "Panel", hex("19213a"), fullBar, 4)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(138, if enemy then 17 else 28)
	limit.Parent = panel
	barStroke(panel, border, 2)
	local rim = barFrame(panel, "Rim", white, UDim2.new(1, -2, 1, -2), 3)
	rim.Position = UDim2.fromOffset(1, 1)
	rim.BackgroundTransparency = 1
	barStroke(rim, hex("526080"), 1)

	local badge =
		barFrame(panel, "Team", if enemy then hex("ff4865") else gold, UDim2.fromOffset(10, 10), 2)
	badge.AnchorPoint = Vector2.new(0.5, 0.5)
	badge.Position = UDim2.new(0, 5, 0.5, 0)
	badge.Rotation = 45
	badge.ZIndex = 2
	barStroke(badge, border, 2)
	local gem = barFrame(badge, "Gem", white, UDim2.fromOffset(6, 6), 1)
	gem.Position = UDim2.fromOffset(2, 2)
	gloss(
		gem,
		if enemy then hex("ac1739") else hex("75ffbf"),
		if enemy then hex("550c29") else hex("00b684")
	)

	local trackSize = UDim2.new(1, -17, if enemy then 1 else 0.64, if enemy then -6 else -5)
	local health = barFrame(panel, "Health", hex("402236"), trackSize, 2)
	health.Position = UDim2.fromOffset(14, 3)
	barStroke(health, border, 1)
	local trail = barFrame(health, "TrailFill", hex("fff0ad"), fullBar, 2)
	trail.Destroying:Once(function()
		drains[trail] = nil
	end)
	local fill = barFrame(health, "Fill", white, fullBar, 2)
	fill.ZIndex = 2
	gloss(
		fill,
		if enemy then hex("ff6342") else hex("aeff37"),
		if enemy then hex("df103d") else hex("02cd74")
	)
	-- A shield overlays the lower half so full HP and full shields remain legible together.
	local shieldBar = barFrame(health, "ShieldFill", white, UDim2.fromScale(0, 0.5), 1)
	shieldBar.Position = UDim2.fromScale(0, 0.5)
	shieldBar.ZIndex = 3
	shieldBar.Visible = false
	gloss(shieldBar, hex("baffff"), hex("00afff"))

	if not enemy then
		rageBar(panel, head.Parent :: Model)
	end
	gui.Parent = head
end

local function updateHealth(health: Frame, ratio: number)
	local fill = health:FindFirstChild("Fill") :: Frame
	local previous = fill.Size.X.Scale
	local target = UDim2.fromScale(ratio, 1)
	if fill.Size == target then
		return
	end
	fill.Size = target
	local trail = health:FindFirstChild("TrailFill") :: Frame
	local active = drains[trail]
	if active then
		active:Cancel()
		drains[trail] = nil
	end
	if ratio >= previous then
		trail.Size = target
		return
	end
	-- Hold the previous HP briefly. Only the latest hit may start a drain.
	local drain = TweenService:Create(trail, drainInfo, { Size = target })
	drains[trail] = drain
	task.delay(0.12, function()
		if drains[trail] ~= drain then
			return
		end
		drain.Completed:Once(function()
			if drains[trail] == drain then
				drains[trail] = nil
			end
		end)
		drain:Play()
	end)
end

function HeroVisuals.hideCombatBar(model: Model)
	local head = model:FindFirstChild("Head")
	local bar = head and head:FindFirstChild("CombatBar")
	if bar and bar:IsA("BillboardGui") then
		bar.Enabled = false
	end
end

function HeroVisuals.updateCombatBar(
	model: Model,
	hp: number,
	maxHp: number,
	shieldAmount: number?,
	rage: number?,
	maxRage: number?
)
	local head = model:FindFirstChild("Head")
	local bar = head and head:FindFirstChild("CombatBar")
	if not bar then
		return
	end
	local panel = bar:FindFirstChild("Panel") :: Frame
	local health = panel:FindFirstChild("Health") :: Frame
	local shieldFill = health:FindFirstChild("ShieldFill") :: Frame
	local track = panel:FindFirstChild("Rage")
	local capacity = math.max(1, maxHp)
	updateHealth(health, math.clamp(hp / capacity, 0, 1))
	local shieldRatio = math.clamp((shieldAmount or 0) / capacity, 0, 1)
	shieldFill.Size = UDim2.fromScale(shieldRatio, 0.5)
	shieldFill.Visible = shieldRatio > 0
	if track then
		local attacks = math.max(1, maxRage or BattleConfig.rageAttacks)
		local count = BattleConfig.rageAttacks
		local charge = (rage or 0) / attacks * count
		for i = 1, count do
			local pip = track:FindFirstChild("Pip" .. i) :: Frame
			local fill = pip:FindFirstChild("RageFill") :: Frame
			fill.Size = UDim2.fromScale(math.clamp(charge - (i - 1), 0, 1), 1)
		end
	end
end

-- At this point the rig's floor pivot is still the origin. Scale each shared
-- joint pivot once, even in preview engines where ScaleTo only resizes parts.
local function scaleRig(model: Model, scale: number)
	local pivots: { [Motor6D]: CFrame } = {}
	for _, motor in model:GetDescendants() do
		if motor:IsA("Motor6D") and motor.Part0 then
			local pivot = motor.Part0.CFrame * motor.C0
			pivots[motor] = cf(pivot.Position * scale) * pivot.Rotation
		end
	end
	model:ScaleTo(scale)
	for motor, pivot in pivots do
		if motor.Part0 and motor.Part1 then
			motor.C0 = motor.Part0.CFrame:ToObjectSpace(pivot)
			motor.C1 = motor.Part1.CFrame:ToObjectSpace(pivot)
		end
	end
end

local function outfit(model: Model, hero: Catalog.Hero, scale: number, enemy: boolean?)
	local compact = scale < 1
	model.Name = hero.name
	model:SetAttribute("HeroId", hero.id)
	model:SetAttribute("HeroRole", hero.role)
	model:SetAttribute(
		"HeroWeapon",
		if hero.id == "tavern_bard" then "lute" else hero.visual.weapon
	)
	model:SetAttribute("HeroRarity", hero.rarity)
	model:SetAttribute("HasWings", hero.visual.wings == true)
	local v = hero.visual
	local head = model:FindFirstChild("Head") :: BasePart
	local torso = model:FindFirstChild("Torso") :: BasePart
	local accessories = folder(model, "Accessories")
	local hat = folder(accessories, "Headgear")
	headgear(hat, hero, model:FindFirstChildOfClass("Accessory") ~= nil)
	fit(hat, head)
	if v.cape or v.wings or v.weapon == "bow" or v.weapon == "katana" then
		local pack = folder(accessories, "Back")
		back(pack, hero)
		fit(pack, torso)
		if v.wings then
			wings(pack, torso, v, compact, enemy)
		end
	end
	if hero.id == "tavern_bard" then
		local instrument = folder(accessories, "Lute")
		lute(instrument)
		fit(instrument, torso)
	else
		local weaponSide = if hero.id == "sylvan_ranger" then -1 else 1
		for _, side in sides do
			if side == weaponSide or v.weapon == "daggers" or v.shield or plated(v) then
				local limb = if side < 0 then "Left Arm" else "Right Arm"
				local arm = model:FindFirstChild(limb) :: BasePart
				equip(folder(accessories, limb .. " Gear"), arm, hero, side, compact)
			end
		end
	end
	if scale ~= 1 then
		scaleRig(model, scale)
	end
end

function HeroVisuals.buildModel(hero: Catalog.Hero, opts: Options?): Model
	local scale = if opts and opts.scale then opts.scale else 1
	local model = if opts and opts.offline then loadRig(hero, true) else rigTemplate(hero):Clone()
	local enemy = opts ~= nil and opts.enemy == true
	local appearance = if enemy then shadowHero(model, hero) else hero
	outfit(model, appearance, scale, enemy)
	local head = model:FindFirstChild("Head") :: BasePart
	if opts and opts.combatBar then
		combatBar(head, appearance, scale, enemy)
	elseif not opts or opts.nameplate ~= false then
		nameplate(head, appearance, scale)
	end
	CollectionService:AddTag(model, "HeroModel")
	if enemy or (opts and opts.combatBar) then
		CollectionService:AddTag(model, "AnimatedHero")
	end
	return model
end

function HeroVisuals.createSilhouette(
	parent: Instance,
	at: CFrame,
	hero: Catalog.Hero,
	opts: { scale: number? }?
): Model
	local model = bareRig(hero.visual)
	pose(model, hero)
	outfit(model, hero, if opts and opts.scale then opts.scale else 1)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			configurePart(item, item == model.PrimaryPart)
			item.Color = silhouetteColor
			item.Material = Enum.Material.Neon
			item.Reflectance = 0
			item.CastShadow = false
		end
	end
	model:PivotTo(at)
	model.Parent = parent
	return model
end

-- Keep the light separate from the uniformly black figure. Both rings stay
-- in place for the whole spin while their colors follow the portrait.
function HeroVisuals.createSummonGlow(parent: Instance, at: CFrame)
	local halo = folder(parent, "SummonGlow")
	local orbit = at * cf(0, 3.12, 2.3) * angle(quarterTurn, 0, 0)
	local disk = cylinder(halo, "Glow", orbit, 0.06, 7.16, gold, "neon")
	disk.Transparency = 0.22
	disk.CanCollide = false
	disk.CanQuery = false
	disk.CanTouch = false
	ring(halo, orbit, 3.8, gold, 32)
	ring(halo, at * cf(0, 0.08, 0), 3.28, gold, 24)
	-- Keep the black fill and rarity outline occluded by the scenery.
	local fill = Instance.new("Highlight")
	fill.DepthMode = Enum.HighlightDepthMode.Occluded
	fill.FillColor = silhouetteColor
	fill.FillTransparency = 0
	fill.OutlineTransparency = 0.35
	fill.Parent = parent
	return function(figure: Model, rarity: Catalog.RarityDef)
		fill.Adornee = figure
		fill.OutlineColor = rarity.accent
		-- Keep the disc bright without blooming over the edges of the silhouette.
		local backdrop =
			rarity.color:Lerp(Color3.fromHex("dfebff"), 0.22):Lerp(silhouetteColor, 0.36)
		for _, item in halo:GetChildren() do
			if item:IsA("BasePart") then
				item.Color = if item == disk then backdrop else rarity.accent
			end
		end
	end
end

function HeroVisuals.create(
	parent: Instance,
	base: CFrame,
	hero: Catalog.Hero,
	scale: number?
): Model
	local model =
		HeroVisuals.buildModel(hero, { scale = scale, nameplate = not parent:IsA("ViewportFrame") })
	model:PivotTo(base)
	model.Parent = parent
	return model
end

function HeroVisuals.spawnSummonBeam(parent: Instance, at: CFrame, rarity: Catalog.RarityDef)
	local beam =
		Style.cylinder(parent, "SummonBeam", at * cf(0, 10, 0), 20, 5.7, rarity.color, "neon")
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.Transparency = 0.85
	local light = Instance.new("PointLight")
	light.Color = rarity.accent
	light.Range = 18
	light.Brightness = 2
	light.Enabled = true
	light.Parent = beam
	ring(parent, at * cf(0, 0.05, 0), 2.78, rarity.accent, 20)
	ring(parent, at * cf(0, 0.18, 0), 3.32, rarity.color, 12)
	ring(parent, at * cf(0, 0.1, 0), 1.88, rarity.accent, 16, true)
end

return HeroVisuals
