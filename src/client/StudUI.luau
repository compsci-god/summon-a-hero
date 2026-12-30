--!strict
local StudUI = {}
local hex = Color3.fromHex
local offset = UDim2.fromOffset
local white = hex("ffffff")
local ink = hex("14141f")

local suffixes = { "", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc" }

function StudUI.formatNumber(value: number): string
	local amount = math.abs(math.round(value))
	local tier = 1
	while amount >= 1000 and tier <= #suffixes do
		amount /= 1000
		tier += 1
	end

	-- Keep up to two decimal places and carry a rounded 1000 into the next tier.
	amount = math.round(amount * 100) / 100
	if amount >= 1000 then
		amount = 1
		tier += 1
	end
	if tier > #suffixes then
		return string.format("%.3g", value)
	end
	return (if value < 0 and amount > 0 then "-" else "") .. tostring(amount) .. suffixes[tier]
end

local function ramp(top: string, bottom: string): ColorSequence
	return ColorSequence.new(hex(top), hex(bottom))
end

StudUI.colors = {
	gold = ramp("ffe84d", "ff9412"),
	red = ramp("ff5286", "d4163e"),
	green = ramp("b7ff36", "2cb814"),
	blue = ramp("4cd6ff", "1c76e8"),
	purple = ramp("c052ff", "6a16c9"),
	silver = ramp("dce6f5", "8d9db8"),
	sand = ramp("ffce75", "e66c18"),
	ice = ramp("a6faff", "2d9aef"),
	ember = ramp("ff8a36", "d91b34"),
}

local function corner(item: GuiObject, radius: number)
	local shape = Instance.new("UICorner")
	shape.CornerRadius = UDim.new(0, radius)
	shape.Parent = item
end

function StudUI.stroke(item: GuiObject, color: Color3, thickness: number): UIStroke
	local line = Instance.new("UIStroke")
	line.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	line.Thickness = thickness
	line.Color = color
	line.Parent = item
	return line
end

function StudUI.frame(
	parent: Instance,
	name: string,
	pos: UDim2,
	size: UDim2,
	color: Color3?,
	radius: number?
): Frame
	local box = Instance.new("Frame")
	box.Name = name
	box.Position = pos
	box.Size = size
	box.BorderSizePixel = 0
	box.BackgroundColor3 = color or white
	box.BackgroundTransparency = if color then 0 else 1
	if radius then
		corner(box, radius)
	end
	box.Parent = parent
	return box
end

function StudUI.label(
	parent: Instance,
	name: string,
	text: string,
	pos: UDim2,
	size: UDim2,
	fontSize: number,
	color: Color3?
): (TextLabel, UIStroke)
	local item = Instance.new("TextLabel")
	item.Name = name
	item.BackgroundTransparency = 1
	item.Position = pos
	item.Size = size
	item.Font = Enum.Font.FredokaOne
	item.TextSize = fontSize
	item.TextColor3 = color or white
	item.Text = text
	item.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MinTextSize = 10
	limit.MaxTextSize = fontSize
	limit.Parent = item
	local outline = StudUI.stroke(item, hex("12121c"), if fontSize >= 24 then 3 else 2.5)
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	item.Parent = parent
	return item, outline
end

function StudUI.gradient(item: GuiObject, color: ColorSequence): UIGradient
	local gradient = Instance.new("UIGradient")
	gradient.Color = color
	gradient.Rotation = 90
	gradient.Parent = item
	return gradient
end

function StudUI.coin(parent: Frame, muted: boolean?): Frame
	local function round(item: Frame)
		local shape = Instance.new("UICorner")
		shape.CornerRadius = UDim.new(0.5, 0)
		shape.Parent = item
	end

	-- The lower three pixels of the rim stay visible below the circular face.
	local rimColor = hex(if muted then "7c7465" else "b45b05")
	local rim = StudUI.frame(parent, "Coin", offset(0, 0), offset(44, 47), rimColor)
	round(rim)
	StudUI.stroke(rim, hex(if muted then "252329" else "241308"), 3.5)
	local face = StudUI.frame(rim, "Face", offset(0, 0), offset(44, 44), white)
	round(face)
	StudUI.gradient(face, if muted then ramp("dfdcd1", "b6afa0") else ramp("fff585", "f59e0b"))
	local inset = StudUI.frame(face, "Inset", offset(7, 7), offset(30, 30), white)
	round(inset)
	StudUI.stroke(inset, hex(if muted then "918877" else "d98608"), 2)
	StudUI.gradient(inset, if muted then ramp("a8a090", "cbc5b7") else ramp("ffb415", "ffdf49"))

	local crestColor = hex(if muted then "7f7869" else "bf6a06")
	local crest = StudUI.frame(inset, "Diamond", offset(8, 9), offset(14, 14), crestColor, 2)
	crest.Rotation = 45
	local relief = StudUI.frame(crest, "Relief", offset(-2, -2), offset(14, 14), white, 2)
	StudUI.gradient(relief, if muted then ramp("e8e5da", "c6bfae") else ramp("fffaa4", "ffcd21"))
	local glint = if muted then hex("f3f0e9") else white
	local shine = StudUI.frame(face, "Shine", offset(4, 7), offset(12, 4), glint, 2)
	shine.Rotation = -43
	return rim
end

-- Two offset squares leave a lit top-left edge, a shaded face and a lower-right shadow.
-- Tile once at design resolution. UIScale sizes the entire surface, including its studs.
local function studs(item: GuiObject, width: number, height: number)
	local pitch = if height >= 48 then 19 else 17
	local cols = math.max(1, math.round(width / pitch))
	local rows = math.max(1, math.round((height - 6) / pitch))
	local side = math.floor(math.min(width / cols, (height - 6) / rows) * 0.59)
	local grid =
		StudUI.frame(item, "Studs", UDim2.new(0.5, -width / 2, 0, 0), offset(width, height))
	for y = 1, rows do
		for x = 1, cols do
			local left = math.round((x - 0.5) * width / cols - side / 2)
			local top = math.round((y - 0.5) * (height - 6) / rows - side / 2) + 3
			local edge = StudUI.frame(grid, "Stud", offset(left, top), offset(side, side), ink)
			edge.BackgroundTransparency = 0.89
			local cap = StudUI.frame(edge, "Cap", offset(-2, -2), offset(side, side), white)
			cap.BackgroundTransparency = 0.89
		end
	end
end

-- Hard stops make two diagonal glints without rotating a frame outside the clip rectangle.
local key = NumberSequenceKeypoint.new
local bands = NumberSequence.new({
	key(0, 1),
	key(0.16, 1),
	key(0.165, 0),
	key(0.26, 0),
	key(0.265, 1),
	key(0.73, 1),
	key(0.735, 0),
	key(0.78, 0),
	key(0.785, 1),
	key(1, 1),
})

local function decorate(item: GuiObject, color: ColorSequence): UIGradient
	item.ClipsDescendants = true
	item.BackgroundColor3 = white
	item.BorderSizePixel = 0
	corner(item, 8)
	StudUI.stroke(item, ink, 3)
	local gradient = StudUI.gradient(item, color)
	studs(item, item.Size.X.Offset, item.Size.Y.Offset)
	local gloss = StudUI.frame(item, "Sheen", offset(0, 0), UDim2.fromScale(1, 1), white, 8)
	gloss.BackgroundTransparency = 0.86
	local sheen = Instance.new("UIGradient")
	sheen.Rotation = 25
	sheen.Transparency = bands
	sheen.Parent = gloss
	local top = StudUI.frame(item, "Highlight", offset(5, 1), UDim2.new(1, -10, 0, 2), white)
	top.BackgroundTransparency = 0.55
	local lip = StudUI.frame(item, "Lip", UDim2.new(0, 2, 1, -5), UDim2.new(1, -4, 0, 5), ink, 2)
	lip.BackgroundTransparency = 0.64
	local rim = StudUI.frame(item, "Rim", offset(2, 2), UDim2.new(1, -4, 1, -8), nil, 6)
	StudUI.stroke(rim, white, 1.5).Transparency = 0.62
	return gradient
end

-- Supply the largest pixel size used by this surface. Narrower widths crop the grid centrally.
function StudUI.surface(
	parent: Instance,
	name: string,
	pos: UDim2,
	size: UDim2,
	color: ColorSequence
)
	local item = StudUI.frame(parent, name, pos, size, white)
	return item, decorate(item, color)
end

function StudUI.button(
	parent: Instance,
	name: string,
	text: string,
	pos: UDim2,
	size: UDim2,
	color: ColorSequence,
	fontSize: number
)
	local item = Instance.new("TextButton")
	item.Name = name
	item.Position = pos
	item.Size = size
	item.Text = ""
	item.Font = Enum.Font.FredokaOne
	local gradient = decorate(item, color)
	local caption =
		StudUI.label(item, "Text", text, offset(7, -2), UDim2.new(1, -14, 1, 0), fontSize)
	item.Parent = parent
	return item, gradient, caption
end

local function gem(parent: Frame, x: number, y: number, size: number, color: Color3)
	local jewel = StudUI.frame(parent, "Gem", offset(x, y), offset(size, size), color, 1)
	jewel.AnchorPoint = Vector2.new(0.5, 0.5)
	jewel.Rotation = 45
	return jewel
end

local function swords(icon: Frame)
	for _, angle in { -46, 46 } do
		local sword = StudUI.frame(icon, "Sword", offset(25, -3), offset(10, 56))
		sword.Rotation = angle
		local handle = StudUI.frame(sword, "Grip", offset(2, 40), offset(6, 15), hex("854628"), 2)
		StudUI.stroke(handle, ink, 2)
		StudUI.stroke(gem(sword, 5, 54, 7, hex("ffc62f")), ink, 2)
		gem(sword, 5, 7, 10, ink)
		StudUI.frame(sword, "Edge", offset(-2, 7), offset(14, 34), ink)
		gem(sword, 5, 8, 7, white)
		StudUI.frame(sword, "Blade", offset(0, 8), offset(10, 31), white)
		StudUI.frame(sword, "Bevel", offset(5, 8), offset(5, 31), hex("90c9f5"))
		local guard = StudUI.frame(sword, "Guard", offset(-6, 37), offset(22, 6), white, 2)
		StudUI.gradient(guard, StudUI.colors.gold)
		StudUI.stroke(guard, ink, 2)
	end
	StudUI.stroke(gem(icon, 30, 26, 15, hex("ffcb32")), ink, 2)
	gem(icon, 30, 26, 9, hex("d52349"))
	gem(icon, 30, 23, 4, hex("ffabb6"))
end

local function spellbook(icon: Frame)
	-- The two angled pages meet at the spine. A ribbon hangs below the gilt cover.
	for _, side in { -1, 1 } do
		local cover = StudUI.frame(
			icon,
			"Cover",
			offset(16 + side * 14, 10),
			offset(28, 34),
			hex("ffb425"),
			3
		)
		cover.Rotation = -side * 9
		StudUI.stroke(cover, ink, 2.5)
		local page = StudUI.frame(cover, "Page", offset(2, -4), offset(24, 33), white, 3)
		StudUI.stroke(page, ink, 2)
		StudUI.gradient(page, ramp("fffdf1", "ffe29b"))
		StudUI.frame(
			page,
			"Fold",
			offset(if side == 1 then 0 else 20, 1),
			offset(4, 31),
			hex("e1aa59"),
			2
		)
		local x = if side == 1 then 7 else 4
		if side == -1 then
			gem(page, 10, 11, 10, hex("7933bc"))
			gem(page, 10, 10, 5, hex("66eaff"))
		end
		for line = if side == 1 then 0 else 3, 4 do
			StudUI.frame(
				page,
				"Script",
				offset(x, 6 + 5 * line),
				offset(if line == 4 then 8 else 13, 2),
				hex("895243"),
				1
			)
		end
	end
	local ribbon = StudUI.frame(icon, "Ribbon", offset(33, 34), offset(7, 15), hex("ff3555"), 1)
	StudUI.stroke(ribbon, ink, 1.5)
end

function StudUI.sideIconButton(
	parent: Instance,
	name: string,
	text: "Heroes" | "Index",
	pos: UDim2,
	color: ColorSequence
): (TextButton, TextLabel)
	local item, _, caption = StudUI.button(parent, name, text, pos, offset(82, 82), color, 24)
	item.ClipsDescendants = false
	caption.Position = offset(3, 49)
	caption.Size = offset(76, 28)
	local icon = StudUI.frame(item, "Icon", offset(11, 5), offset(60, 50))
	if text == "Heroes" then
		swords(icon)
	else
		spellbook(icon)
	end
	local badge = StudUI.frame(item, "Badge", offset(46, -9), offset(44, 20), ink, 9)
	StudUI.stroke(badge, hex("080912"), 2)
	local count = StudUI.label(badge, "Count", "", offset(3, -1), offset(38, 21), 17, hex("ffef93"))
	return item, count
end

function StudUI.panel(parent: Instance, name: string, size: UDim2)
	local panel = StudUI.frame(parent, name, UDim2.fromScale(0.5, 0.5), size, hex("10141f"), 10)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.BackgroundTransparency = 0.28
	StudUI.stroke(panel, ink, 4)
	local inset = StudUI.frame(panel, "Rim", offset(3, 3), UDim2.new(1, -6, 1, -6), nil, 8)
	StudUI.stroke(inset, white, 1.5).Transparency = 0.56
	local scale = Instance.new("UIScale")
	scale.Parent = panel
	return panel, scale
end

return StudUI
