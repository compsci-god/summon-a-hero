--!strict
local RetroStyle = {}
local cf = CFrame.new
local size = Vector3.new
local hex = Color3.fromHex
local gold = hex("ffbf36")
local ink = hex("20243b")
local cream = hex("fff3c5")
local bark = hex("855032")

type Finish = "smooth" | "neon"

function RetroStyle.style(part: BasePart, finish: Finish?)
	local surface = if finish then Enum.SurfaceType.Smooth else Enum.SurfaceType.Studs
	part.Anchored = true
	part.Material = if finish == "neon" then Enum.Material.Neon else Enum.Material.Plastic
	part.TopSurface = surface
	part.BottomSurface = if finish then Enum.SurfaceType.Smooth else Enum.SurfaceType.Inlet
	part.FrontSurface = surface
	part.BackSurface = surface
	part.LeftSurface = surface
	part.RightSurface = surface
end

local function place(
	parent: Instance,
	part: BasePart,
	name: string,
	frame: CFrame,
	dimensions: Vector3,
	color: Color3,
	finish: Finish?
)
	RetroStyle.style(part, finish)
	part.Name = name
	part.Size = dimensions
	part.CFrame = frame
	part.Color = color
	part.Parent = parent
end

function RetroStyle.makePart(
	parent: Instance,
	name: string,
	frame: CFrame,
	dimensions: Vector3,
	color: Color3,
	finish: Finish?
): Part
	local part = Instance.new("Part")
	place(parent, part, name, frame, dimensions, color, finish)
	return part
end

function RetroStyle.makeWedge(
	parent: Instance,
	name: string,
	frame: CFrame,
	dimensions: Vector3,
	color: Color3,
	finish: Finish?
): WedgePart
	local wedge = Instance.new("WedgePart")
	place(parent, wedge, name, frame, dimensions, color, finish)
	return wedge
end

local block = RetroStyle.makePart

-- Sign frames point local +Z toward the reader.
function RetroStyle.makeSign(
	parent: Instance,
	frame: CFrame,
	width: number,
	height: number,
	text: string,
	trim: Color3
)
	block(parent, "SignFrame", frame, size(width, height, 1), trim)
	local board = block(
		parent,
		"Sign",
		frame * cf(0, 0, 0.65),
		size(width - 0.8, height - 0.8, 0.3),
		ink,
		"smooth"
	)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Back
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(math.round(board.Size.X * 32), math.round(board.Size.Y * 32))
	gui.LightInfluence = 0
	gui.Parent = board
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(0.94, 0.9)
	label.Position = UDim2.fromScale(0.03, 0.05)
	label.TextColor3 = cream
	label.TextScaled = true
	label.Text = text
	label.Font = Enum.Font.GothamBlack
	label.Parent = gui
end

local angle = CFrame.Angles
local wedge = RetroStyle.makeWedge
local sides = { -1, 1 }

function RetroStyle.cylinder(
	parent: Instance,
	name: string,
	at: CFrame,
	height: number,
	diameter: number,
	color: Color3,
	finish: Finish?
): Part
	local part = block(
		parent,
		name,
		at * angle(0, 0, math.pi / 2),
		size(height, diameter, diameter),
		color,
		finish
	)
	part.Shape = Enum.PartType.Cylinder
	return part
end

function RetroStyle.ball(
	parent: Instance,
	name: string,
	at: CFrame,
	diameter: number,
	color: Color3
): Part
	local part = block(parent, name, at, size(diameter, diameter, diameter), color)
	part.Shape = Enum.PartType.Ball
	return part
end

-- Local Y is up and +Z faces the viewer. Pair two wedges down the ridge.
function RetroStyle.peak(
	parent: Instance,
	name: string,
	at: CFrame,
	dimensions: Vector3,
	color: Color3,
	finish: Finish?
)
	for _, side in sides do
		wedge(
			parent,
			name,
			at * cf(side * dimensions.X / 4, 0, 0) * angle(0, -side * math.pi / 2, 0),
			size(dimensions.Z, dimensions.Y, dimensions.X / 2),
			color,
			finish
		)
	end
end

local peak = RetroStyle.peak

function RetroStyle.roof(
	parent: Instance,
	at: CFrame,
	width: number,
	height: number,
	depth: number,
	color: Color3,
	trim: Color3
)
	block(parent, "Eaves", at, size(width + 0.6, 0.65, depth + 0.8), ink)
	peak(parent, "Gable", at * cf(0, height / 2 + 0.25, 0), size(width, height, depth), color)
	local slope = math.atan2(height, width / 2)
	for _, side in sides do
		local rafter = at * cf(side * width / 4, height / 2 + 0.35, 0) * angle(0, 0, -side * slope)
		block(
			parent,
			"VergeBoard",
			rafter * cf(0, 0, depth / 2),
			size(width / (2 * math.cos(slope)) + 0.7, 0.55, 0.55),
			trim
		)
		block(
			parent,
			"TileCourse",
			rafter * cf(side * width / 9, 0, 0),
			size(0.55, 0.45, depth),
			color:Lerp(ink, 0.22)
		)
	end
	block(parent, "Ridge", at * cf(0, height + 0.3, 0), size(0.9, 0.72, depth + 1.2), trim)
end

function RetroStyle.banner(
	parent: Instance,
	at: CFrame,
	width: number,
	length: number,
	color: Color3,
	jewel: Color3
)
	block(parent, "Rod", at, size(width + 1.6, 0.46, 0.58), gold)
	local cloth = at * angle(-0.055, 0, 0)
	block(parent, "Standard", cloth * cf(0, -length / 2, 0), size(width, length, 0.32), color)
	peak(
		parent,
		"Tail",
		cloth * cf(0, -length - width * 0.24, 0) * angle(0, 0, math.pi),
		size(width, width * 0.48, 0.32),
		color
	)
	for _, side in sides do
		block(
			parent,
			"Braid",
			cloth * cf(side * width * 0.42, -length / 2, 0.18),
			size(0.2, length, 0.09),
			gold
		)
	end
	local gem = cloth * cf(0, -length * 0.46, 0.22) * angle(0, 0, math.pi / 4)
	block(parent, "Sigil", gem, size(width * 0.48, width * 0.48, 0.22), gold)
	block(
		parent,
		"Rune",
		gem * cf(0, 0, 0.16),
		size(width * 0.28, width * 0.28, 0.18),
		jewel,
		"neon"
	)
end

local function glow(part: BasePart, color: Color3)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 15
	light.Brightness = 1.2
	light.Parent = part
end

function RetroStyle.makeBrazier(
	parent: Instance,
	base: CFrame,
	stone: Color3,
	fire: Color3,
	scale: number?
)
	local k = scale or 1
	block(parent, "Foot", base * cf(0, 0.5 * k, 0), size(3.2, 1, 3.2) * k, stone)
	block(parent, "Stand", base * cf(0, 2.9 * k, 0) * angle(0, 0.32, 0), size(2, 4, 2) * k, stone)
	for _, y in { 1.3, 4.7 } do
		block(parent, "Collar", base * cf(0, y * k, 0), size(2.6, 0.5, 2.6) * k, gold)
	end
	RetroStyle.cylinder(parent, "Bowl", base * cf(0, 5.4 * k, 0), 1.1 * k, 3.75 * k, ink)
	RetroStyle.cylinder(parent, "Rim", base * cf(0, 6 * k, 0), 0.35 * k, 4 * k, gold)
	for i = -1, 1 do
		local at = base
			* cf(i * 0.95 * k, 5.95 * k, i * 0.34 * k)
			* angle(i * 0.22, i * 0.45, -i * 0.31)
		local h = if i == 0 then 4.3 else 2.6 + i * 0.5
		local flame =
			wedge(parent, "Flame", at * cf(0, h * k / 2, 0), size(1.4, h, 1.85) * k, fire, "neon")
		if i == 0 then
			glow(flame, fire)
		end
	end
	block(
		parent,
		"Heart",
		base * cf(0, 6.9 * k, 0.68 * k) * angle(0.26, 0, 0.6),
		size(1.35, 1.9, 1.4) * k,
		fire:Lerp(cream, 0.6),
		"neon"
	)
end

-- Hanging cage, with its pivot on the bracket rather than the glass.
function RetroStyle.lantern(parent: Instance, at: CFrame, drop: number, light: Color3)
	block(parent, "Hanger", at * cf(0, -drop / 2, 0), size(0.22, drop, 0.22), ink)
	local cage = at * cf(0, -drop, 0) * angle(0.07, 0.52, -0.12)
	local glass =
		block(parent, "Lantern", cage * cf(0, -1.3, 0), size(1.52, 2.18, 1.52), light, "neon")
	glow(glass, light)
	for _, y in { -0.15, -2.5 } do
		block(parent, "Cage", cage * cf(0, y, 0), size(2, 0.34, 2), ink)
	end
	for _, x in sides do
		for _, z in sides do
			block(parent, "Stave", cage * cf(x * 0.78, -1.3, z * 0.78), size(0.19, 2.3, 0.19), ink)
		end
	end
	RetroStyle.ball(parent, "Finial", cage * cf(0, -2.82, 0), 0.68, gold)
end

function RetroStyle.lampPost(parent: Instance, at: CFrame, stone: Color3, light: Color3)
	block(parent, "Foot", at * cf(0, 0.85, 0), size(2.1, 1.7, 2.1), stone)
	block(parent, "Iron", at * cf(0, 6.3, 0), size(0.8, 10.6, 0.8), ink)
	block(parent, "Bracket", at * cf(1.45, 10.6, 0), size(4.6, 0.5, 0.62), ink)
	block(parent, "Brace", at * cf(0.96, 9.45, 0) * angle(0, 0, 0.79), size(3, 0.4, 0.46), ink)
	for _, y in { 2, 11.45 } do
		block(parent, "Knuckle", at * cf(0, y, 0), size(1.15, 0.55, 1.15), gold)
	end
	RetroStyle.lantern(parent, at * cf(3.15, 10.55, 0), 1.25, light)
end

function RetroStyle.makeTree(parent: Instance, base: CFrame, pine: boolean, height: number)
	local tree = base * angle(0.06, 0, -0.09)
	block(
		parent,
		"Trunk",
		tree * cf(0, height * 0.52, 0),
		size(height * 0.27, height * 1.2, height * 0.29),
		bark
	)
	if pine then
		for tier = 0, 2 do
			local width = height * (1.52 - tier * 0.35)
			local bough = tree * cf(0, height * (0.93 + tier * 0.44), 0) * angle(0, tier * 0.75, 0)
			peak(parent, "Pine", bough, size(width, height * 0.86, width * 0.62), hex("146066"))
			peak(
				parent,
				"Snow",
				bough * cf(0, height * 0.18, 0),
				size(width * 0.94, height * 0.78, width * 0.68),
				hex("d4edfa")
			)
		end
	else
		for i = 0, 2 do
			local limb = tree
				* cf(0, height * (0.43 + i * 0.115), 0)
				* angle(0, i * 2.19, 0.82 - i * 0.06)
			block(
				parent,
				"Branch",
				limb * cf(0, height * 0.39, 0),
				size(1.45, height * 0.82, 1.6),
				bark
			)
			local leaves = limb * cf(0, height * 0.76, 0) * angle(0.1, 0, -0.72)
			block(
				parent,
				"Boughs",
				leaves,
				size(0.91, 0.6, 1.03) * height,
				if i == 0 then hex("157041") else hex("2f993d")
			)
			block(
				parent,
				"Leaves",
				leaves * cf(0, height * 0.32, 0) * angle(-0.16, 0.28, 0),
				size(0.68, 0.36, 0.84) * height,
				hex("68bd34")
			)
		end
		block(
			parent,
			"Crown",
			tree * cf(0, height * 1.65, 0) * angle(0.16, 0.33, 0.22),
			size(0.82, 0.64, 0.84) * height,
			hex("93cf38")
		)
	end
end

function RetroStyle.makeCactus(parent: Instance, base: CFrame, height: number)
	local green = hex("279662")
	local width = height * 0.22
	block(parent, "Cactus", base * cf(0, height / 2, 0), size(width, height, width), green)
	for _, side in sides do
		local branch = base
			* cf(0, height * (0.46 + side * 0.13), 0)
			* angle(0, side * 0.23, side * 0.18)
		block(
			parent,
			"Arm",
			branch * cf(side * width * 0.77, 0, 0),
			size(width * 1.7, width * 0.7, width * 0.7),
			green
		)
		block(
			parent,
			"Tip",
			branch * cf(side * width * 1.36, width * 0.68, 0),
			size(width * 0.76, width * 2, width * 0.76),
			green
		)
	end
	RetroStyle.ball(parent, "Bloom", base * cf(0, height + 0.27, 0), width * 0.78, hex("ff5365"))
end

function RetroStyle.makeCrystalCluster(parent: Instance, base: CFrame, color: Color3)
	for i = -1, 1 do
		local h = if i == 0 then 7 else 4.2 + i
		local root = base
			* cf(i * 1.28, 0, math.abs(i) * 0.62)
			* angle(0.13 * i, i * 0.48 + 0.24, -i * 0.51)
		local tint = color:Lerp(cream, 0.2 + 0.18 * i)
		block(
			parent,
			"Crystal",
			root * cf(0, h * 0.39, 0),
			size(1.75, h * 0.78, 1.75),
			color,
			"neon"
		)
		peak(
			parent,
			"Facet",
			root * cf(0, h * 0.78 + 1.13, 0),
			size(1.75, 2.26, 1.75),
			tint,
			"neon"
		)
		wedge(
			parent,
			"Glint",
			root * cf(0, h * 0.39, 0.88) * angle(0, math.pi / 2, 0),
			size(0.08, h * 0.78, 1.72),
			tint,
			"neon"
		)
	end
end

-- A winged lozenge repeats on the guild shrine, banners and boss keep.
function RetroStyle.makeCrest(parent: Instance, base: CFrame, color: Color3, scale: number)
	for _, side in sides do
		for i = 0, 2 do
			local wing = base
				* cf(side * (6.1 + i * 0.96) * scale, (i * 2.1 - 1.2) * scale, 0)
				* angle(0, 0, side * (0.18 + i * 0.12))
			wedge(
				parent,
				"Feather",
				wing * angle(0, -side * math.pi / 2, math.pi),
				size(1.15, 2.2, 7 + i * 1.5) * scale,
				gold
			)
		end
	end
	local diamond = base * angle(0, 0, math.pi / 4)
	block(parent, "Seal", diamond, size(6, 6, 2) * scale, ink)
	block(parent, "Bezel", diamond * cf(0, 0, 1.2 * scale), size(5, 5, 0.65) * scale, gold)
	block(
		parent,
		"Jewel",
		diamond * cf(0, 0, 1.8 * scale),
		size(3.5, 3.5, 1) * scale,
		color,
		"neon"
	)
end

return RetroStyle
