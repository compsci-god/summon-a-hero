--!strict
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local Config = require(ReplicatedStorage.Shared.MapConfig)
local Style = require(ReplicatedStorage.Shared.RetroStyle)

local MapBuilder = {}
local block = Style.makePart
local size = Vector3.new
local cf = CFrame.new
local hex = Color3.fromHex
local gold = hex("ffbc32")
local ivory = hex("fff1bc")
local slate = hex("414d6a")
local stone = hex("8492a7")
local pale = hex("b6c5ce")
local wood = hex("994f29")
local flame = hex("ff841c")
local blue = hex("1957b2")
local azure = hex("34eaff")
local sides = { -1, 1 }

type Biome = {
	ground: Color3,
	road: Color3,
	edge: Color3,
	cliff: Color3,
	cap: Color3,
	stone: Color3,
	trim: Color3,
	flag: Color3,
	fire: Color3,
}

local biomes: { Biome } = {
	{
		ground = hex("68bf39"),
		road = hex("9aa4ae"),
		edge = pale,
		cliff = hex("925a36"),
		cap = hex("56ad34"),
		stone = slate,
		trim = stone,
		flag = blue,
		fire = flame,
	},
	{
		ground = hex("e0ad56"),
		road = hex("d69950"),
		edge = hex("f0cc7e"),
		cliff = hex("b9592e"),
		cap = hex("e59e42"),
		stone = hex("964324"),
		trim = hex("e8b454"),
		flag = hex("087a89"),
		fire = hex("16ffdc"),
	},
	{
		ground = hex("bddbe8"),
		road = hex("7e9abf"),
		edge = hex("baf4ff"),
		cliff = hex("5088bd"),
		cap = hex("daeff8"),
		stone = hex("385785"),
		trim = hex("9fdafa"),
		flag = hex("2656c4"),
		fire = azure,
	},
	{
		ground = hex("544b65"),
		road = hex("363349"),
		edge = hex("81806c"),
		cliff = hex("393049"),
		cap = hex("68607b"),
		stone = hex("30293f"),
		trim = hex("85729a"),
		flag = hex("7228a8"),
		fire = hex("bb48ff"),
	},
	{
		ground = hex("49383e"),
		road = hex("2a2834"),
		edge = hex("777181"),
		cliff = hex("3a2936"),
		cap = hex("71353a"),
		stone = hex("211d2c"),
		trim = hex("83403d"),
		flag = hex("c41915"),
		fire = hex("ff610c"),
	},
}

local function folder(parent: Instance, name: string): Folder
	local group = Instance.new("Folder")
	group.Name = name
	group.Parent = parent
	return group
end

local angle = CFrame.Angles
local wedge = Style.makeWedge
local peak = Style.peak
local cylinder = Style.cylinder
local ink = hex("262337")
local oak = hex("c37c3a")
local soot = hex("513138")
local grass = hex("277636")
local snow = hex("d9f1fd")
local ice = hex("74c8ec")
local coal = hex("1e1829")
local lamp = hex("ffc24c")

local function yaw(radians: number): CFrame
	return angle(0, radians, 0)
end

local function roll(radians: number): CFrame
	return angle(0, 0, radians)
end

-- Endpoints relative to a landmark's frame. Used for spans, ropes and broken ribs.
local function beam(
	parent: Instance,
	name: string,
	at: CFrame,
	a: Vector3,
	b: Vector3,
	width: number,
	depth: number,
	color: Color3
): Part
	return block(
		parent,
		name,
		at * CFrame.lookAt((a + b) / 2, b),
		size(depth, width, (b - a).Magnitude + 0.14),
		color
	)
end

local function flowers(parent: Instance, base: CFrame)
	for i, color in { hex("ff4557"), ivory, gold } do
		local root = base
			* cf(1.22 * i - 2.48, 0, math.cos(i * 4))
			* angle(0.16 * i, i * 1.7, 0.28 - i * 0.15)
		block(parent, "Stem", root * cf(0, 0.53, 0), size(0.32, 1.3, 0.4), grass)
		block(parent, "Blossom", root * cf(0, 1.28, 0), size(1.22, 0.68, 1.14), color)
		block(parent, "Pollen", root * cf(0, 1.66, 0), size(0.54, 0.28, 0.52), ivory)
	end
end

local function rocks(parent: Instance, base: CFrame, scale: number, color: Color3)
	for i = 1, 3 do
		local at = base
			* yaw(i * 2.43)
			* cf(scale * 0.8, 0.26 * scale, 0)
			* angle(i * 0.5, 0.36, -i * 0.23)
		block(
			parent,
			"Boulder",
			at,
			size(2.53, 1.74, 2) * (scale * (1.13 - i * 0.16)),
			color:Lerp(slate, i * 0.1)
		)
	end
end

local function barrel(parent: Instance, base: CFrame, scale: number?)
	local k = scale or 1
	cylinder(parent, "Staves", base * cf(0, 1.84 * k, 0), 3.68 * k, 3.15 * k, wood)
	cylinder(parent, "Lid", base * cf(0, 3.69 * k, 0), 0.15 * k, 2.65 * k, oak)
	for _, y in { 0.46, 3.22 } do
		cylinder(parent, "Hoop", base * cf(0, y * k, 0), 0.4 * k, 3.33 * k, ink)
	end
end

local function crate(parent: Instance, base: CFrame)
	block(parent, "Crate", base * cf(0, 1.6, 0), size(3.2, 3.2, 3.2), wood)
	for _, side in sides do
		block(parent, "Rim", base * cf(side * 1.38, 1.6, 0), size(0.43, 3.34, 3.44), oak)
		block(
			parent,
			"Brace",
			base * cf(0, 1.6, side * 1.63) * roll(0.8),
			size(3.95, 0.47, 0.24),
			oak
		)
	end
	block(parent, "Brace", base * cf(0, 3.22, 0) * yaw(0.8), size(3.9, 0.24, 0.47), oak)
end

local function sword(parent: Instance, base: CFrame, scale: number)
	local function piece(name: string, y: number, dimensions: Vector3, color: Color3)
		block(parent, name, base * cf(0, y * scale, 0), dimensions * scale, color)
	end
	piece("Hilt", 0.9, size(0.46, 1.8, 0.48), soot)
	piece("Pommel", 0.24, size(0.81, 0.52, 0.65), gold)
	piece("Guard", 1.9, size(3.1, 0.51, 0.79), gold)
	piece("Blade", 4.31, size(1.09, 4.38, 0.38), hex("d5edfa"))
	peak(parent, "Point", base * cf(0, 7.19 * scale, 0), size(1.09, 1.42, 0.38) * scale, pale)
	block(
		parent,
		"Fuller",
		base * cf(0, 4.05 * scale, 0.2 * scale),
		size(0.17, 3.8, 0.11) * scale,
		stone
	)
end

local function rack(parent: Instance, base: CFrame, color: Color3, kite: boolean?)
	for _, s in sides do
		block(parent, "Upright", base * cf(s * 2.83, 2.47, 0), size(0.62, 4.94, 0.75), soot)
		sword(parent, base * cf(s * 1.9, 0, 0.78) * roll(-s * 0.12), 0.82)
	end
	for _, y in { 0.6, 3.58 } do
		block(parent, "Rack", base * cf(0, y, 0), size(6.5, 0.75, 1), wood)
	end
	if kite then
		local shield = base * cf(0, 3.3, 1.17)
		for i, tint in { gold, color } do
			local face = shield * cf(0, 0, (i - 1) * 0.24)
			local width = if i == 1 then 3.7 else 3.1
			block(parent, "KiteShield", face * cf(0, 0.54, 0), size(width, width - 1, 0.33), tint)
			peak(
				parent,
				"ShieldPoint",
				face * cf(0, 1.04 - width * 0.75, 0) * roll(math.pi),
				size(width, width / 2, 0.33),
				tint
			)
		end
		block(
			parent,
			"Blazon",
			shield * cf(0, 0.35, 0.5) * roll(math.pi / 4),
			size(1.25, 1.25, 0.24),
			ivory
		)
		return
	end
	local buckler = base * cf(0, 2.82, 1) * angle(math.pi / 2, 0, 0)
	cylinder(parent, "Shield", buckler, 0.55, 3.87, gold)
	cylinder(parent, "Enamel", buckler * cf(0, 0.29, 0), 0.12, 3.34, color)
	Style.ball(parent, "Boss", buckler * cf(0, 0.42, 0), 1.22, gold)
end

local function supplies(plot: Instance, base: CFrame, color: Color3)
	local store = folder(plot, "Supplies")
	local box = folder(store, "GoldChest")
	local at = base * cf(-14.35, 0, -6.7) * yaw(1.35)
	block(box, "Coffer", at * cf(0, 1.28, 0), size(5.36, 2.56, 3.33), wood)
	block(box, "Lid", at * cf(0, 2.84, 0), size(5.54, 0.58, 3.55), gold)
	cylinder(box, "Vault", at * cf(0, 2.86, 0) * roll(math.pi / 2), 5.18, 3.26, oak)
	for _, s in sides do
		block(box, "Strap", at * cf(s * 1.84, 1.52, 0), size(0.52, 3.08, 3.68), ink)
		cylinder(box, "Strap", at * cf(s * 1.84, 2.86, 0) * roll(math.pi / 2), 0.51, 3.45, ink)
		block(box, "Hinge", at * cf(s * 1.84, 2.79, -1.86), size(0.79, 0.42, 0.31), gold)
	end
	block(box, "Latch", at * cf(0, 2.46, 1.88), size(1.5, 1.72, 0.36), gold)
	block(box, "Keyhole", at * cf(0, 2.5, 2.09), size(0.43, 0.72, 0.15), ink)
	rack(store, base * cf(-15.6, 0, 0.45) * yaw(math.pi / 2), color, true)
	crate(store, base * cf(-15.1, 0, 6.42) * yaw(1.42))
	crate(store, base * cf(-15.05, 3.32, 6.42) * yaw(1.76))
	barrel(store, base * cf(-11.52, 0, 5.75), 0.9)
	barrel(store, base * cf(-13.2, 0, 9.62), 0.78)
end

-- Compact stall faces local +Z. Its eaves fit in the side strip beside the tiles.
local function guildStall(plot: Instance, at: CFrame, color: Color3)
	local stall = folder(plot, "GuildStall")
	for _, s in sides do
		local frame = at * cf(s * 5.05, 0, 0)
		for _, edge in sides do
			local post = frame * cf(0, 0, edge * 2.06)
			block(stall, "Timber", post * cf(0, 3.25, 0), size(0.53, 6.5, 0.53), wood)
			block(stall, "Shoe", post * cf(0, 0.55, 0), size(0.85, 1.1, 0.85), slate)
		end
		block(stall, "Tie", frame * cf(0, 6.35, 0), size(0.62, 0.56, 5.44), soot)
		block(stall, "KingPost", frame * cf(0, 7.34, 0), size(0.53, 2, 0.54), oak)
		block(stall, "Valance", at * cf(0, 6.28, s * 2.42), size(11.2, 0.33, 0.43), soot)
	end
	for i = -3, 3 do
		local stripe = if i % 2 == 0 then ivory else color
		local panel = at * cf(i * 1.72, 7.41, 0)
		for _, s in sides do
			block(
				stall,
				"Canvas",
				panel * cf(0, 0, s * 1.38) * angle(s * 0.58, 0, 0),
				size(1.72, 0.28, 3.31),
				stripe
			)
		end
		peak(
			stall,
			"Scallop",
			panel * cf(0, -1.49, 2.68) * roll(math.pi),
			size(1.72, 1.24, 0.26),
			stripe
		)
	end
	block(stall, "Ridge", at * cf(0, 8.36, 0), size(12.58, 0.38, 0.49), oak)
	block(stall, "Counter", at * cf(0, 1.16, 1.07), size(9.7, 2.32, 2.12), wood)
	block(stall, "Kickboard", at * cf(0, 0.31, 2.18), size(9.85, 0.54, 0.27), soot)
	local crest = at * cf(0, 1.41, 2.21)
	block(stall, "Drape", crest, size(3.42, 1.85, 0.17), color)
	block(stall, "Crest", crest * cf(0, 0, 0.13) * roll(math.pi / 4), size(1.15, 1.15, 0.17), gold)
	for _, s in sides do
		block(stall, "Braid", crest * cf(s * 1.48, 0, 0.11), size(0.13, 1.85, 0.1), ivory)
	end
	-- A low noticeboard leaves the back of the booth open above the orders.
	local board = at * cf(-1.24, 3.63, -2.05)
	block(stall, "Orders", board, size(7.62, 2.91, 0.33), soot)
	block(stall, "Rail", board * cf(0, 1.45, 0), size(7.85, 0.24, 0.52), oak)
	block(stall, "Support", at * cf(2.47, 2.54, -2.07), size(0.32, 5.08, 0.42), wood)
	for i = -1, 1 do
		local page = board * cf(i * 2.18, 0, 0.24) * roll(-0.12 + i * 0.17)
		block(stall, "Order", page, size(1.55, 2.01, 0.12), ivory)
		block(stall, "Pin", page * cf(0, 0.79, 0.09), size(0.24, 0.24, 0.15), gold)
		block(
			stall,
			"Seal",
			page * cf(0.32, -0.55, 0.09) * roll(0.78),
			size(0.43, 0.43, 0.11),
			color
		)
		for j = 0, 1 do
			block(
				stall,
				"Ink",
				page * cf(0, 0.36 - j * 0.32, 0.07),
				size(1.04 - j * 0.22, 0.12, 0.05),
				wood
			)
		end
	end
	local top = at * cf(0, 2.52, 1.07) * angle(0.09, 0, 0)
	block(stall, "Countertop", top, size(9.82, 0.42, 2.64), oak)
	block(stall, "Lip", top * cf(0, 0.11, 1.31), size(9.86, 0.42, 0.17), gold)
	local book = top * cf(-0.32, 0.31, 0) * yaw(0.12)
	block(stall, "Ledger", book, size(2.86, 0.2, 1.86), soot)
	for _, s in sides do
		local page = book * cf(s * 0.65, 0.18, 0) * roll(s * 0.08)
		block(stall, "Page", page, size(1.29, 0.19, 1.64), ivory)
		for line = -1, 1 do
			block(stall, "Entry", page * cf(0, 0.11, line * 0.36), size(0.86, 0.05, 0.08), wood)
		end
	end
	for i, tint in { azure, hex("fb3f67"), hex("a3fc42") } do
		local bottle = top * cf(-5.02 + i * 0.91, 0.21, math.cos(i * 3) * 0.36)
		local h = if i == 2 then 1.23 else 0.87
		cylinder(stall, "Potion", bottle * cf(0, h / 2, 0), h, 0.83, tint, "neon")
		cylinder(stall, "Neck", bottle * cf(0, h + 0.17, 0), 0.34, 0.45, ivory)
		cylinder(stall, "Cork", bottle * cf(0, h + 0.42, 0), 0.18, 0.53, wood)
	end
	for i, h in { 0.28, 0.64, 0.14, 0.42 } do
		local stack = top * cf(1.36 + i * 0.59, 0.21 + h / 2, math.cos(i * 3) * 0.41)
		cylinder(stall, "Coins", stack, h, 0.87, gold)
		cylinder(stall, "CoinFace", stack * cf(0, h / 2 + 0.03, 0), 0.06, 0.61, ivory)
	end
	block(stall, "Beam", at * cf(0, 6.34, -0.92), size(10.4, 0.38, 0.44), soot)
	Style.lantern(stall, at * cf(3.48, 6.34, -0.92), 0.35, lamp)
	-- Little pennants hang under the two end rafters, clear of the side paths.
	for _, s in sides do
		local endFrame = at * cf(s * 5.38, 6.4, 0) * yaw(s * math.pi / 2)
		for i = -1, 1 do
			local flag = endFrame * cf(i * 1.45, -0.52 - (if i == 0 then 0.24 else 0), 0)
			peak(
				stall,
				"Pennant",
				flag * roll(math.pi),
				size(1.32, 1.34, 0.15),
				if i == 0 then ivory else color
			)
		end
	end
end

-- Clip all four corners with wedges. Local +Z always faces the hub.
local function beveledSlab(
	parent: Instance,
	base: CFrame,
	dimensions: Vector3,
	cut: number,
	color: Color3
)
	local w, h, d = dimensions.X, dimensions.Y, dimensions.Z
	block(parent, "Platform", base, size(w, h, d - 2 * cut), color)
	for _, z in sides do
		local endCap = base * cf(0, 0, z * (d - cut) / 2)
		block(parent, "Step", endCap, size(w - 2 * cut, h, cut), color)
		for _, x in sides do
			local corner = endCap
				* cf(x * (w - cut) / 2, 0, 0)
				* yaw(if z == 1 then math.pi else 0)
				* roll(x * z * math.pi / 2)
			wedge(parent, "Bevel", corner, size(h, cut, cut), color)
		end
	end
end

local padWidth, padDepth = Catalog.rowCapacity * 4, 16
local rowPitch = padDepth / #Catalog.formationRows

local function terrace(plot: Instance, deck: CFrame, color: Color3)
	local paving = hex("9eafbf")
	-- Extend both ends by three studs, preserving the 12-stud lawns between plots.
	beveledSlab(plot, deck * cf(0, 0.24, -4), size(48, 0.48, 58), 2.6, slate)
	beveledSlab(plot, deck * cf(0, 0.74, -4), size(47.5, 0.52, 57.5), 2.48, stone)
	-- Pave around the formation recess, flush with the stone strips at Y = 1.2.
	local gridZ = Config.gridCenterZ
	local edge = padWidth / 2
	for _, s in sides do
		for i = 0, 7 do
			local z = -30 + (i + 0.5) * 6.5
			block(
				plot,
				"Flagstone",
				deck * cf((edge + 23.3) / 2 * s, 1.1, z),
				size(23.3 - edge, 0.2, 6.45),
				if i % 3 == 1 then hex("91a2b4") else paving
			)
		end
		for _, z in { -31.2, 23.2 } do
			block(
				plot,
				"EndStone",
				deck * cf((edge + 21) / 2 * s, 1.1, z),
				size(21 - edge, 0.2, 2.4),
				paving
			)
		end
		block(plot, "Border", deck * cf(23.5 * s, 1.06, -4), size(0.4, 0.12, 51.8), color)
	end
	local rearEdge, frontEdge = -32.4, 24.4
	local frontDepth = frontEdge - (gridZ + padDepth / 2)
	local rearDepth = gridZ - padDepth / 2 - rearEdge
	local width = padWidth / 3
	for i = -1, 1 do
		block(
			plot,
			"Threshold",
			deck * cf(i * width, 1.1, frontEdge - frontDepth / 2),
			size(width - 0.04, 0.2, frontDepth),
			paving
		)
		block(
			plot,
			"Flagstone",
			deck * cf(i * width, 1.1, rearEdge + rearDepth / 2),
			size(width - 0.04, 0.2, rearDepth),
			paving
		)
	end
end

local function runePillar(parent: Instance, at: CFrame, color: Color3)
	block(parent, "Foot", at * cf(0, 0.35, 0), size(2.2, 0.7, 2.2), stone)
	block(parent, "Runestone", at * cf(0, 2.51, 0), size(1.46, 3.64, 1.46), slate)
	for _, y in { 0.84, 4.2 } do
		block(parent, "Collar", at * cf(0, y, 0), size(1.82, 0.32, 1.82), gold)
	end
	block(parent, "Rune", at * cf(0, 2.19, 0.75), size(0.18, 1.65, 0.1), color, "neon")
	local rune = at * cf(0, 3.16, 0.78) * roll(math.pi / 4)
	block(parent, "Setting", rune, size(0.89, 0.89, 0.14), gold)
	block(parent, "Glimmer", rune * cf(0, 0, 0.1), size(0.54, 0.54, 0.1), color, "neon")
	local shard = at * cf(0, 5.58, 0) * yaw(0.42)
	for _, s in sides do
		peak(
			parent,
			"Shard",
			shard * cf(0, s * 0.54, 0) * roll(if s == 1 then 0 else math.pi),
			size(1.28, 1.08, 0.94),
			if s == 1 then color:Lerp(ivory, 0.46) else color,
			"neon"
		)
	end
end

-- Narrow chords keep the studded stone visible between the two rings.
local function runeRing(
	parent: Instance,
	at: CFrame,
	name: string,
	radius: number,
	width: number,
	tint: Color3
)
	local segments = 24
	local turn = 2 * math.pi / segments
	local length = (2 * radius + width) * math.tan(turn / 2)
	for i = 0, segments - 1 do
		block(
			parent,
			name,
			at * yaw(i * turn) * cf(0, 0, radius),
			size(length, 0.08, width),
			tint,
			"neon"
		)
	end
end

local function floatingRuneStone(shrine: Folder, at: CFrame, magic: Color3)
	local runeStone = Instance.new("Model")
	runeStone.Name = "FloatingRuneStone"
	runeStone.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	local core = block(runeStone, "RuneCore", at, size(2.12, 3.08, 2.12), slate)
	runeStone.PrimaryPart = core

	-- Tilt four triangular faces in to a single point at each end.
	local radius, height = 1.06, 1.26
	local slope = math.atan2(radius, height)
	local facet = size(2 * radius, math.sqrt(radius ^ 2 + height ^ 2), 0.12)
	for _, side in sides do
		local tip = at * roll(if side == 1 then 0 else math.pi)
		block(runeStone, "Shoulder", tip * cf(0, 1.43, 0), size(2.48, 0.24, 2.48), ink)
		block(runeStone, "GoldCollar", tip * cf(0, 1.58, 0), size(2.56, 0.19, 2.56), gold)
		block(runeStone, "Crown", tip * cf(0, 1.74, 0), size(2.27, 0.14, 2.27), slate)
		for i = 0, 3 do
			local face = tip
				* yaw(i * math.pi / 2)
				* cf(0, 1.8 + height / 2, radius / 2)
				* angle(-slope, 0, 0)
			peak(runeStone, "Facet", face, facet, if i % 2 == 0 then slate else ink)
			block(
				runeStone,
				"Inlay",
				face * cf(0, -0.18, 0.08) * roll(math.pi / 4),
				size(0.42, 0.42, 0.09),
				gold
			)
		end
	end

	-- A luminous forked rune and a cut jewel on every side of the carved slate.
	for i = 0, 3 do
		local face = at * yaw(i * math.pi / 2) * cf(0, 0, 1.09)
		block(
			runeStone,
			"Chamfer",
			face * cf(1, 0, -0.09) * yaw(math.pi / 4),
			size(0.34, 2.7, 0.34),
			slate
		)
		block(runeStone, "Tablet", face, size(1.76, 2.65, 0.14), ink)
		local rune = face * cf(0, 0, 0.1)
		block(runeStone, "Rune", rune * cf(0, -0.69, 0), size(0.17, 1, 0.1), magic, "neon")
		for _, s in sides do
			block(
				runeStone,
				"Rune",
				rune * cf(0.31 * s, -0.57, 0.01) * roll(-s * math.pi / 4),
				size(0.16, 0.88, 0.1),
				magic,
				"neon"
			)
		end
		local gem = rune * cf(0, 0.43, 0) * roll(math.pi / 4)
		block(runeStone, "Rune", gem, size(1.04, 1.04, 0.12), magic, "neon")
		block(runeStone, "Socket", gem * cf(0, 0, 0.06), size(0.68, 0.68, 0.09), ink, "smooth")
		block(runeStone, "Jewel", gem * cf(0, 0, 0.13), size(0.35, 0.35, 0.1), ivory, "neon")
	end

	for i = 0, 2 do
		local shard = at
			* yaw(i * 2 * math.pi / 3 + 0.5)
			* cf(2.32, (i - 1) * 0.52, 0)
			* roll(-0.32)
		for _, s in sides do
			peak(
				runeStone,
				"Shard",
				shard * cf(0, s * 0.29, 0) * roll(if s == 1 then 0 else math.pi),
				size(0.55, 0.58, 0.35),
				if s == 1 then magic:Lerp(ivory, 0.34) else magic,
				"neon"
			)
		end
		block(runeStone, "ShardBand", shard, size(0.59, 0.12, 0.4), gold)
	end

	for _, part in runeStone:GetChildren() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = part == core
		end
	end
	runeStone.Parent = shrine
	CollectionService:AddTag(runeStone, "FloatingRuneStone")
end

local function invisibleAnchor(parent: Folder, name: string, at: CFrame): Part
	local anchor = Instance.new("Part")
	anchor.Name = name
	anchor.CFrame = at
	anchor.Size = size(1, 1, 1)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Parent = parent
	return anchor
end

local function summonRuneStone(plot: Folder, base: CFrame, color: Color3)
	local shrine = folder(plot, "SummonRuneStone")
	local plinth = folder(shrine, "RunePlinth")
	local magic = color:Lerp(Color3.new(1, 1, 1), 0.19)
	beveledSlab(plinth, base * cf(0, 0.2, 0), size(4.6, 0.4, 4.6), 1.35, slate)
	beveledSlab(plinth, base * cf(0, 0.47, 0), size(4.24, 0.14, 4.24), 1.24, gold)
	beveledSlab(plinth, base * cf(0, 0.74, 0), size(3.9, 0.4, 3.9), 1.14, ink)
	runeRing(plinth, base * cf(0, 0.98, 0), "RuneInlay", 1.62, 0.18, magic)
	-- Leave room for the lower tip even at the bottom of its 0.45-stud bob.
	local rest = base * cf(0, 4.6, 0)
	invisibleAnchor(shrine, "PromptAnchor", rest)
	floatingRuneStone(shrine, rest * yaw(-math.pi / 3), magic)
end

local function summoningCircle(plot: Instance, base: CFrame, color: Color3, name: string?)
	local circle = folder(plot, name or "SummoningCircle")
	local magic = color:Lerp(Color3.new(1, 1, 1), 0.19)
	local light = hex("ffdc67")
	beveledSlab(circle, base * cf(0, 0.19, 0), size(14, 0.38, 14), 4.1, ink)
	beveledSlab(circle, base * cf(0, 0.46, 0), size(13.4, 0.16, 13.4), 3.92, gold)
	beveledSlab(circle, base * cf(0, 0.7, 0), size(12.8, 0.32, 12.8), 3.75, slate)
	runeRing(circle, base * cf(0, 0.9, 0), "OuterRing", 6.04, 0.32, magic)
	runeRing(circle, base * cf(0, 0.9, 0), "InnerRing", 4.64, 0.18, light)
	for i = 0, 7 do
		local ray = base * yaw(i * math.pi / 4)
		local length = if i % 2 == 0 then 2.8 else 1.9
		local tint = if i % 2 == 0 then magic else light
		peak(
			circle,
			"Star",
			ray * cf(0, 0.91, 1.54 + length / 2) * angle(math.pi / 2, 0, 0),
			size(1.24, length, 0.1),
			tint,
			"neon"
		)
		block(
			circle,
			"Glyph",
			ray * cf(0, 0.93, 5.3) * yaw(math.pi / 4),
			size(0.71, 0.14, 0.71),
			light,
			"neon"
		)
		block(
			circle,
			"Tick",
			ray * yaw(math.pi / 8) * cf(0, 0.93, 5.3),
			size(0.26, 0.14, 0.68),
			magic,
			"neon"
		)
	end
	local center = base * yaw(math.pi / 4)
	block(circle, "Seal", center * cf(0, 0.95, 0), size(3, 0.18, 3), magic, "neon")
	block(circle, "SummonPad", center * cf(0, 1.12, 0), size(2.6, 0.16, 2.6), ink)
	block(circle, "Spark", center * cf(0, 1.24, 0), size(1.55, 0.08, 1.55), light, "neon")
	for _, s in sides do
		runePillar(circle, base * cf(s * 4.7, 0, -7.9) * yaw(-s * 0.52), magic)
		Style.makeBrazier(circle, base * cf(s * 6.1, 0, 6), slate, flame, 0.54)
	end
end

local function plotDeck(x: number, z: number): CFrame
	return cf(x, 0, z) * yaw(-math.sign(x) * math.pi / 2)
end

local function fillCircles(circles: Folder, deck: CFrame, color: Color3, count: number)
	local floor = deck * cf(0, 1.2, 0)
	for slot, offset in Config.getSummonOffsets(count) do
		summoningCircle(circles, floor * cf(offset), color, "SummoningCircle" .. slot)
	end
end

function MapBuilder.setPlotSummonCircles(world: Folder, plotIndex: number, count: number): Folder?
	local config = Config.plots[plotIndex]
	if not config or not Config.summonLayouts[count] then
		return nil
	end
	local plots = world:FindFirstChild("Plots")
	local plot = plots and plots:FindFirstChild("Plot" .. plotIndex)
	local circles = plot and plot:FindFirstChild("SummoningCircles")
	if not circles or not circles:IsA("Folder") then
		return nil
	end
	circles:ClearAllChildren()
	fillCircles(circles, plotDeck(config.x, config.z), config.color, count)
	return circles
end

local function updateBaseLabel(label: TextLabel, username: string?)
	if username and username ~= "" then
		label.Text = username .. "'s Base"
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextTransparency = 0
	else
		label.Text = "Open Base"
		label.TextColor3 = snow
		label.TextTransparency = 0.35
	end
end

local function baseLabel(plot: Folder, at: CFrame)
	local anchor = invisibleAnchor(plot, "BaseLabelAnchor", at)

	local gui = Instance.new("BillboardGui")
	gui.Name = "BaseLabel"
	gui.Size = UDim2.fromOffset(260, 48)
	gui.AlwaysOnTop = false
	gui.LightInfluence = 0
	gui.MaxDistance = 140
	gui.StudsOffsetWorldSpace = Vector3.zero
	gui.StudsOffset = Vector3.zero
	gui.SizeOffset = Vector2.zero
	gui.ExtentsOffset = Vector3.zero
	gui.ExtentsOffsetWorldSpace = Vector3.zero
	gui.Parent = anchor

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.FredokaOne
	label.TextScaled = true
	updateBaseLabel(label, nil)
	label.Parent = gui

	local outline = Instance.new("UIStroke")
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	outline.Thickness = 3
	outline.Color = Color3.fromRGB(20, 20, 30)
	outline.Parent = label
end

function MapBuilder.setPlotOwner(world: Folder, plotIndex: number, username: string?)
	local plots = world:FindFirstChild("Plots")
	local plot = plots and plots:FindFirstChild("Plot" .. plotIndex)
	local anchor = plot and plot:FindFirstChild("BaseLabelAnchor")
	local gui = anchor and anchor:FindFirstChild("BaseLabel")
	local label = gui and gui:FindFirstChild("Label")
	if label and label:IsA("TextLabel") then
		updateBaseLabel(label, username)
	end
end

local function heroGrid(plot: Folder, floor: CFrame)
	local grid = folder(plot, "HeroGrid")
	-- The stone bed only shows through the narrow seams between ranks.
	block(
		plot,
		"GridBed",
		floor * cf(0, -0.15, Config.gridCenterZ),
		size(padWidth, 0.1, padDepth),
		hex("343e57"),
		"smooth"
	)
	local depth = rowPitch - 0.36
	for rank, row in Catalog.formationRows do
		local z = Config.gridCenterZ + ((#Catalog.formationRows + 1) / 2 - rank) * rowPitch
		local top = floor * cf(0, 0, z)
		local strip =
			block(grid, row, top * cf(0, -0.1, 0), size(padWidth, 0.2, depth), hex("75889e"))
		for _, side in sides do
			local edge = top * cf(0, -0.05, side * (depth + 0.12) / 2)
			wedge(
				strip,
				"Bevel",
				edge * yaw(if side == 1 then math.pi else 0),
				size(padWidth, 0.1, 0.12),
				stone,
				"smooth"
			)
		end
	end
end

local function buildPlot(parent: Instance, index: number, x: number, z: number, color: Color3)
	local plot = folder(parent, "Plot" .. index)
	local side = math.sign(x)
	local deck = plotDeck(x, z)
	terrace(plot, deck, color)

	-- The server positions the owner here. Keep this marker out of random spawn selection.
	local plotSpawn = Instance.new("SpawnLocation")
	plotSpawn.Name = "PlotSpawn"
	plotSpawn.CFrame = deck * cf(0, 1.25, 21.5)
	plotSpawn.Size = size(4, 0.1, 4)
	plotSpawn.Anchored = true
	plotSpawn.CanCollide = false
	plotSpawn.CanQuery = false
	plotSpawn.CanTouch = false
	plotSpawn.Transparency = 1
	plotSpawn.Enabled = false
	plotSpawn.Neutral = false
	plotSpawn.AllowTeamChangeOnTouch = false
	plotSpawn.Duration = 0
	local decal = plotSpawn:FindFirstChildOfClass("Decal")
	if decal then
		decal:Destroy()
	end
	plotSpawn.Parent = plot

	local floor = deck * cf(0, 1.2, 0)
	local entry = deck * cf(0, 0, 25)
	local pathWidth = 12
	local pathLength = 31.5
	for _, edge in sides do
		local post = floor * cf(12 * edge, 0, 22)
		block(plot, "Pier", post * cf(0, 1.15, 0), size(2.8, 2.3, 2.8), slate)
		block(plot, "Plinth", post * cf(0, 2.34, 0), size(3, 0.46, 3), pale)
		block(plot, "BannerPost", post * cf(0, 5.48, 0), size(1.55, 6, 1.55), wood)
		block(plot, "Capital", post * cf(0, 8.46, 0), size(2.25, 0.5, 2.25), gold)
		Style.banner(plot, post * cf(0, 8.25, 1.06), 4.35, 4.39, color, ivory)
		Style.ball(plot, "Finial", post * cf(0, 9.23, 0), 1.4, gold)
		if z <= Config.spawn.Z then
			block(
				plot,
				"PathBorder",
				entry * cf((pathWidth / 2 + 0.32) * edge, 0.14, 4 + pathLength / 2),
				size(0.58, 0.28, pathLength),
				stone
			)
		end
	end
	baseLabel(plot, floor * cf(0, 9.5, 22.5))
	heroGrid(plot, floor)

	fillCircles(folder(plot, "SummoningCircles"), deck, color, 1)
	-- Tuck the plinth between the grid's rear corner and the stall, clear of all three rims.
	summonRuneStone(plot, floor * cf(12, 0, -9.5), color)
	guildStall(plot, floor * cf(18.5, 0, 1) * yaw(-math.pi / 2), color)
	supplies(plot, floor * cf(-4.5, 0, 0), color)
	block(plot, "UpperStep", entry * cf(0, 0.45, 0.72), size(18, 0.9, 2.56), stone)
	block(plot, "LowerStep", entry * cf(0, 0.25, 3), size(20, 0.5, 2), pale)
	if z > Config.spawn.Z then
		-- Behind the compass, curve stepping stones through the lawn to its rim.
		for step = 1, 7 do
			local t = (step - 0.5) / 7
			local path = entry * cf(-side * 21 * t ^ 2, 0.1, 4 + t * (41 - 7 * t))
			local turn = -side * math.atan2(42 * t, 41 - 14 * t)
			block(
				plot,
				"SteppingStone",
				path * yaw(turn),
				size(10 - 4 * t, 0.2, 4.7),
				if step % 2 == 0 then pale else hex("a2b2be")
			)
		end
		return
	end
	for step = 1, 6 do
		block(
			plot,
			"Walkway",
			entry * cf(0, 0.1, 4 + (step - 0.5) * pathLength / 6),
			size(pathWidth, 0.2, pathLength / 6 - 0.07),
			if step % 2 == 0 then pale else hex("a2b2be")
		)
	end
end

local function compass(hub: Instance)
	local mosaic = folder(hub, "Compass")
	local at = cf(Config.spawn.X, 0, Config.spawn.Z)
	cylinder(mosaic, "Rim", at * cf(0, 0.18, 0), 0.36, 29.5, slate)
	cylinder(mosaic, "Brass", at * cf(0, 0.37, 0), 0.1, 28.27, gold)
	cylinder(mosaic, "Field", at * cf(0, 0.445, 0), 0.1, 26.96, blue)
	for i = 0, 7 do
		local ray = at * yaw(i * math.pi / 4)
		local length = if i % 2 == 0 then 10.4 else 7.76
		-- Turn the two triangular faces up into a split, two-color compass point.
		for _, s in sides do
			wedge(
				mosaic,
				"CompassPoint",
				ray
					* cf(s * 1.27, 0.54, length / 2 + 2.2)
					* angle(math.pi / 2, 0, 0)
					* yaw(-s * math.pi / 2),
				size(0.13, length, 2.54),
				if s == 1 then gold else ivory
			)
		end
		block(
			mosaic,
			"Rose",
			ray * yaw(math.pi / 8) * cf(0, 0.55, 11.28) * yaw(math.pi / 4),
			size(1.42, 0.16, 1.42),
			gold
		)
		block(mosaic, "Tick", ray * cf(0, 0.55, 13.68), size(0.62, 0.16, 1.55), ivory)
	end
	cylinder(mosaic, "Seal", at * cf(0, 0.63, 0), 0.16, 9, ink)
	cylinder(mosaic, "Coin", at * cf(0, 0.73, 0), 0.13, 7.82, gold)
	block(mosaic, "Socket", at * cf(0, 0.82, 0) * yaw(math.pi / 4), size(4.74, 0.14, 4.74), blue)
	block(
		mosaic,
		"SummonRune",
		at * cf(0, 0.91, 0) * yaw(math.pi / 4),
		size(3.26, 0.11, 3.26),
		azure,
		"neon"
	)
end

local function canopy(parent: Instance, at: CFrame, color: Color3)
	for _, s in sides do
		for _, z in sides do
			block(parent, "TentPost", at * cf(s * 5.49, 3.38, z * 3.68), size(0.5, 6.8, 0.5), wood)
		end
		block(parent, "RidgePost", at * cf(s * 5.49, 4.52, 0), size(0.69, 9.42, 0.69), soot)
		block(parent, "Eaves", at * cf(0, 6.53, s * 3.68), size(12, 0.4, 0.52), soot)
	end
	block(parent, "Ridgepole", at * cf(0, 8.91, 0), size(14.7, 0.53, 0.71), oak)
	for i = -3, 3 do
		local stripe = if i % 2 == 0 then ivory else color
		local panel = at * cf(i * 1.95, 7.7, 0)
		for _, s in sides do
			block(
				parent,
				"Canvas",
				panel * cf(0, 0, s * 2.41) * angle(s * 0.54, 0, 0),
				size(1.95, 0.34, 5.68),
				stripe
			)
		end
		peak(
			parent,
			"Scallop",
			panel * cf(0, -2.06, 4.8) * roll(math.pi),
			size(1.95, 1.43, 0.38),
			stripe
		)
	end
end

local function market(hub: Instance, at: CFrame, armory: boolean)
	local stall = folder(hub, if armory then "Armory" else "Guild")
	canopy(stall, at, if armory then hex("d23937") else blue)
	if armory then
		rack(stall, at * cf(0, 0, 2.66), hex("c4352f"))
		barrel(stall, at * cf(-4.69, 0, 4.81))
	else
		block(stall, "Noticeboard", at * cf(0, 4.45, 0), size(9.98, 5.6, 0.62), wood)
		Style.makeSign(stall, at * cf(0, 6.48, 0.39), 9.57, 2.26, "HERO GUILD", oak)
		for i = -1, 1 do
			local sheet = at * cf(i * 2.76, 3.65, 0.37) * roll(i * 0.15 - 0.05)
			block(stall, "Notice", sheet, size(2.27, 2.88, 0.12), ivory)
			block(
				stall,
				"Wax",
				sheet * cf(0.42, -0.71, 0.09) * roll(0.74),
				size(0.54, 0.54, 0.15),
				hex("bd2b2e")
			)
			for j = 0, 1 do
				block(
					stall,
					"Ink",
					sheet * cf(0, 0.37 + j * 0.45, 0.08),
					size(1.22 + j * 0.46, 0.15, 0.05),
					wood
				)
			end
		end
		block(stall, "Counter", at * cf(0, 1.25, 3.51), size(11.15, 2.5, 2.28), wood)
		block(stall, "Countertop", at * cf(0, 2.63, 3.51), size(11.65, 0.32, 2.53), oak)
	end
	crate(stall, at * cf(4.66, 0, 5.91) * yaw(0.32))
	crate(stall, at * cf(4.48, 3.2, 5.86) * yaw(-0.23))
	barrel(stall, at * cf(1.24, 0, 6.82))
end

local function garden(hub: Instance, at: CFrame)
	block(hub, "Planter", at * cf(0, 0.87, 0), size(6.32, 1.74, 14.83), slate)
	block(hub, "Border", at * cf(0, 1.78, 0), size(6.93, 0.52, 15.42), pale)
	block(hub, "Moss", at * cf(0, 2.05, 0), size(5.88, 0.39, 14.35), grass)
	for i = -1, 1 do
		local bush = at * cf(0, 2.82, i * 4.6)
		block(
			hub,
			"Hedge",
			bush * angle(i * 0.17, 0.24, i * 0.26),
			size(4.35, 2.58, 4.42),
			if i == 0 then hex("309849") else hex("73b934")
		)
		flowers(hub, bush * cf(0, 1, 0) * yaw(i * 2))
	end
end

local function hills(parent: Instance, at: CFrame, i: number)
	local high = 17.7 + 6.55 * math.cos(i * 2.2) + 3.16 * math.sin(i * 1.64)
	local slope = at * yaw(math.cos(i * 3.6) * 0.22) * roll(math.sin(i * 4) * 0.14)
	block(parent, "Hillside", slope * cf(0, high * 0.42, 0), size(25.47, high, 18.6), hex("506578"))
	block(parent, "Grass", slope * cf(0, high * 0.92, -0.54), size(26, 2.29, 18.5), hex("388347"))
	wedge(
		parent,
		"Spur",
		slope * cf(4, high * 0.24, -9.32),
		size(10.48, high * 0.74, 9.48),
		hex("466653")
	)
	Style.makeTree(parent, slope * cf(1.12, high * 0.91, 0) * yaw(i * 2.24), false, 8.19 + i % 4)
end

local function grove(hub: Instance, side: number, extent: number)
	local woods = folder(hub, "Grove")
	for i = -4, 4 do
		hills(woods, cf(side * 123, 0, i * 21) * yaw(side * math.pi / 2), i + side)
	end
	for i = 0, 4 do
		hills(woods, cf(side * (12 + i * 23), 0, extent + 11.42), i - side)
		if i >= 2 then
			hills(
				woods,
				cf(side * (12 + i * 23), 0, Config.entranceZ - 12) * yaw(math.pi),
				i + side
			)
		end
	end
	for i = -5, 5 do
		local h = 6 + 3 * math.sin(i * 2.4 + side)
		-- The innermost rocks and flowers sit up to 12 studs in front of the berm.
		local hill = cf(117 * side, 0, i * 16.45) * yaw(side * math.pi / 2 + 0.18 * math.sin(i))
		wedge(woods, "Berm", hill * cf(0, h * 0.5, 0), size(20, h, 19), biomes[1].cap)
		Style.makeTree(woods, hill * cf(1, h * 0.48, 0) * yaw(i * 3.5), false, 8.5 + h * 0.36)
		rocks(woods, hill * cf(-2, 0, -8), 2.21, stone)
		flowers(woods, hill * cf(3.33, 0.1, -9.27) * yaw(i * 2.14))
	end
	for _, edge in sides do
		for i = if edge == 1 then -2 else 0, 4 do
			local root = cf((37 + i * 14.7) * side, 0, edge * extent)
				* yaw(math.sin(i * 3.76) * 0.21)
			local height = 4.7 + 2.5 * math.cos(i + side)
			block(
				woods,
				"Outcrop",
				root * cf(0, height * 0.38, 0) * roll(0.15 * edge),
				size(16, height, 8),
				slate
			)
			block(
				woods,
				"Sod",
				root * cf(0, height * 0.87, 0) * roll(0.15 * edge),
				size(16.3, 1.54, 8.3),
				biomes[1].cap
			)
			if i % 2 == 1 or edge == 1 then
				Style.makeTree(
					woods,
					root * cf(0, height * 0.84, edge * 2.44) * yaw(i),
					false,
					6.5 + ((i + side) % 4) * 0.48
				)
			end
		end
	end
	-- Stagger the treeline below the rear ridge, leaving a clearing by the compass.
	local glade = cf(side * 19, 0, extent - 15 + side * 3)
	Style.makeTree(woods, glade * yaw(1.7 * side), false, 9.4 + side)
	Style.makeTree(woods, glade * cf(12 * side, 0, 2 - side * 5) * yaw(-side), false, 7.2)
	Style.makeTree(woods, glade * cf(-12 * side, 0, 3 - side * 6) * yaw(side), false, 7.8 - side)
	rocks(woods, glade * cf(4 * side, 0, -3), 2.7, stone)
	rocks(woods, glade * cf(-9 * side, 0, 1 - side * 6), 1.85, stone)
	flowers(woods, glade * cf(-1, 0, -5) * yaw(side))
	flowers(woods, cf(14 * side, 0, 55 + side) * yaw(side * 1.7))
end

local function buildHub(world: Folder): SpawnLocation
	local hub = folder(world, "Hub")
	local extent = -Config.entranceZ
	local length = Config.spawn.Z - Config.entranceZ
	local centerZ = (Config.spawn.Z + Config.entranceZ) / 2
	local rows = math.round(length / 5)
	local stride = length / rows
	block(hub, "Courtyard", cf(0, -2, 0), size(224, 4, 2 * extent), biomes[1].ground)
	block(hub, "Flagstone", cf(0, 0.042, centerZ), size(23, 0.084, length), slate)
	for i = 0, rows - 1 do
		for j = -1, 1 do
			block(
				hub,
				"Paver",
				cf(j * 7.23, 0.109, Config.spawn.Z - (i + 0.5) * stride),
				size(7.16, 0.148, stride - 0.09),
				if (i + j) % 3 == 0 then pale else hex("899ba7")
			)
		end
	end
	for _, s in sides do
		block(hub, "PathEdge", cf(11.16 * s, 0.12, centerZ), size(0.63, 0.24, length), pale)
		for _, z in { -30, 30 } do
			garden(hub, cf(23.5 * s, 0, z) * yaw(s * z * 0.022))
			Style.lampPost(
				hub,
				cf(17 * s, 0, z - 8) * yaw(if s == 1 then math.pi - 0.22 else 0.22),
				slate,
				lamp
			)
		end
		market(hub, cf(42 * s, 0, 30 * s) * yaw(-s * math.pi / 2 - 0.24), s == -1)
		Style.makeTree(hub, cf(40 * s, 0, -30 * s) * yaw(s), false, 5.83)
		flowers(hub, cf(33 * s, 0, -24 * s) * yaw(s))
		rocks(hub, cf(40 * s, 0, -33 * s), 2.17, stone)
		Style.makeTree(hub, cf(35.5 * s, 0, Config.entranceZ + 12) * yaw(s * 1.56), false, 6.37)
		rocks(hub, cf(19 * s, 0, Config.entranceZ + 14), 2.08, stone)
		grove(hub, s, extent)
	end
	compass(hub)
	local spawnPad = Instance.new("SpawnLocation")
	Style.style(spawnPad)
	spawnPad.Name = "HubSpawn"
	spawnPad.Neutral = true
	spawnPad.Duration = 0
	spawnPad.CFrame = Config.spawn
	spawnPad.Size = size(12, 1, 10)
	spawnPad.Transparency = 1
	spawnPad.CanCollide = false
	spawnPad.Parent = hub
	local plots = folder(world, "Plots")
	for index, plot in Config.plots do
		buildPlot(plots, index, plot.x, plot.z, plot.color)
	end
	return spawnPad
end

-- Linked iron spans follow a parabola in the local XY plane.
local function chain(parent: Instance, base: CFrame, span: number, sag: number, spikes: boolean)
	local count = math.ceil(span / 3.45)
	local function point(i: number): Vector3
		local t = 2 * i / count - 1
		return size(span * t / 2, sag * (t * t - 1), 0)
	end
	for i = 1, count do
		local a, b = point(i - 1), point(i)
		local mid = (a + b) / 2
		if i % 2 == 1 then
			beam(parent, "Link", base, a, b, 0.67, 1.31, coal)
		else
			local lift = size(0, 0.66, 0)
			for _, s in sides do
				beam(parent, "Link", base, a + lift * s, b + lift * s, 0.48, 0.68, ink)
				block(
					parent,
					"Rivet",
					base * cf(if s == 1 then a else b),
					size(0.69, 1.72, 0.74),
					soot
				)
			end
			if spikes and i % 4 == 2 then
				peak(
					parent,
					"Hook",
					base * cf(mid) * cf(0, -2.39, 0) * roll(math.pi),
					size(1.86, 3.52, 1.33),
					ink
				)
			end
		end
	end
end

local function lancet(parent: Instance, at: CFrame, width: number, height: number, fire: Color3)
	block(parent, "Recess", at, size(width + 1.18, height + 1.26, 0.61), coal)
	peak(
		parent,
		"Arch",
		at * cf(0, height / 2 + width * 0.43, 0),
		size(width + 1.18, width * 1.23, 0.61),
		coal
	)
	block(parent, "Firelight", at * cf(0, 0, 0.35), size(width, height, 0.24), fire, "neon")
	peak(
		parent,
		"Point",
		at * cf(0, height / 2 + width * 0.42, 0.35),
		size(width, width * 0.84, 0.24),
		fire,
		"neon"
	)
	block(parent, "Mullion", at * cf(0, 0.4, 0.59), size(0.29, height + 0.98, 0.36), ink)
end

-- The same split teeth grow out of the glacier and the basalt.
local function horn(
	parent: Instance,
	at: CFrame,
	width: number,
	height: number,
	color: Color3,
	facet: Color3
)
	peak(parent, "Spire", at * cf(0, height / 2, 0), size(width, height, width * 0.73), color)
	wedge(
		parent,
		"Edge",
		at * cf(-width * 0.25, height * 0.5, width * 0.37) * yaw(math.pi / 2),
		size(0.24, height, width * 0.5),
		facet
	)
end

-- Keep a continuous floor under the irregular joints, even through the pools.
local function avenue(parent: Instance, z: number, index: number, theme: Biome)
	local road = folder(parent, "Avenue")
	local length = Config.stageLength
	-- A single stone course sits just above the curbs and reaches under both banks.
	block(road, "Threshold", cf(0, 0.13, z), size(58, 0.26, 2.4), theme.trim)
	block(road, "Ground", cf(0, -2, z - length / 2), size(128, 4, length), theme.ground)
	block(
		road,
		"Mortar",
		cf(0, 0.04, z - length / 2),
		size(22.4, 0.08, length),
		theme.road:Lerp(theme.stone, 0.59)
	)
	local rows = math.round(length / 6)
	local rowLength = length / rows
	for row = 0, rows - 1 do
		local phase = row * 3.49 + index
		local depth = z - rowLength * (row + 0.5)
		local x = -9.38
		local first = 5.71 + math.sin(phase) * 2
		local middle = 6.83 + 1.32 * math.cos(1.53 * phase)
		for col, width in { first, middle, 18.76 - first - middle } do
			local twist = math.sin(phase * 2.3 + col) * (if index == 4 then 0.055 else 0.024)
			local at = cf(x + width / 2, 0.13, depth) * yaw(twist)
			local tint = theme.road:Lerp(theme.stone, ((row * 7 + col * 3) % 7) * 0.041)
			block(road, "Flagstone", at, size(width - 0.21, 0.16, rowLength - 0.21), tint)
			if index == 4 and (col + row) % 4 == 0 then
				block(
					road,
					"Crack",
					at * cf(0, 0.09, -1.35) * yaw(twist * 10),
					size(0.17, 0.04, 3.14),
					coal
				)
			end
			x += width
		end
		for _, s in sides do
			local curb = cf(10.23 * s, 0.115, depth) * yaw(0.061 * math.cos(phase * s))
			block(
				road,
				"Curb",
				curb,
				size(1.53, 0.23, rowLength - 0.25),
				if row % 4 == 0 then theme.trim else theme.edge
			)
			if (row + s) % 3 ~= 0 then
				local verge = cf(s * (13.54 + 1.17 * math.cos(phase)), 0.06, depth + s) * yaw(phase)
				local moss = if index == 1 then hex("829c67") else theme.ground
				block(
					road,
					"Verge",
					verge,
					size(2.47 + math.sin(phase), 0.12, 3.13),
					theme.edge:Lerp(moss, 0.47)
				)
			end
		end
	end
end

local function column(parent: Instance, base: CFrame, h: number, theme: Biome)
	block(parent, "Footing", base * cf(0, 0.7, 0), size(6, 1.4, 6), theme.stone)
	cylinder(parent, "Shaft", base * cf(0, h / 2 + 1, 0), h, 4.24, theme.trim)
	for _, y in { 1.7, h + 0.45 } do
		cylinder(parent, "Band", base * cf(0, y, 0), 0.64, 4.65, theme.stone)
	end
	block(parent, "Capital", base * cf(0, h + 1.37, 0), size(5.64, 1.06, 5.64), theme.trim)
end

local function ruinTower(parent: Instance, base: CFrame, h: number, theme: Biome)
	block(parent, "Keep", base * cf(0, h / 2, 0), size(9, h, 9), theme.stone)
	lancet(parent, base * cf(0, h - 6, 4.7), 2.52, 4, theme.fire)
	block(parent, "Course", base * cf(0, h, 0), size(10.34, 1.46, 10.25), theme.trim)
	for i = -1, 1 do
		block(
			parent,
			"BrokenBattlement",
			base * cf(3 * i, h + 1.55, 3.64) * roll(0.22 * i),
			size(2.48, 3 + i, 2.47),
			theme.stone
		)
	end
end

local function skyline(parent: Instance, at: CFrame, index: number, i: number, theme: Biome)
	if index == 1 then
		Style.makeTree(parent, at * yaw(i * 2), false, 8 + i % 5)
	elseif index == 2 then
		if i % 2 == 0 then
			column(parent, at * roll(0.13), 8 + i % 6, theme)
		else
			Style.makeCactus(parent, at * yaw(i * 2), 9.75)
		end
	elseif index == 3 then
		horn(parent, at * roll(0.36 * math.sin(i)), 9, 14 + i % 9, ice, snow)
	elseif index == 4 then
		if i % 3 == 0 then
			ruinTower(parent, at * roll(0.18), 15 + i % 7, theme)
		else
			block(parent, "RuinedWall", at * cf(0, 2, 0) * roll(0.12), size(12, 5, 7), theme.stone)
		end
	else
		horn(parent, at * roll(math.sin(i) * 0.48), 10, 13 + i % 12, coal, theme.trim)
	end
end

local function cliffs(stage: Instance, side: number, z: number, index: number, theme: Biome)
	local wall = folder(stage, if side < 0 then "WestCliffs" else "EastCliffs")
	-- An unbroken rear wall behind three staggered, independently turned strata.
	local facing = yaw(-side * math.pi / 2)
	local length = Config.stageLength
	local segments = math.round(length / 15)
	local step = length / segments
	local startPhase = side * 3.64 + index
	block(wall, "Bedrock", cf(58 * side, 8, z - length / 2), size(12, 17, length), theme.cliff)
	for i = 0, segments - 1 do
		local phase = i * 2.26 + startPhase
		local at = cf(54 * side, 0, z - (i + 0.5) * step) * facing
		local rock = theme.cliff:Lerp(theme.stone, 0.11 * (i % 4))
		local high = 29 + math.sin(phase) * 7 + math.cos(i * 0.78) * 5
		local low = 13 + math.cos(phase * 1.41) * 4
		local back = at * yaw(0.27 * math.cos(phase)) * roll(0.14 * math.sin(phase))
		block(wall, "Bluff", back * cf(0, high / 2 - 1, 0), size(20.1, high + 2, 16.4), rock)
		block(wall, "Ridgeline", back * cf(0, high, 0), size(20.7, 2.1, 17.8), theme.cap)
		skyline(wall, back * cf(0, high + 0.65, 0), index, i + side, theme)
		local besideKeep = i == segments - 1 and index == #Config.stages
		local transition = i == 0 or (i == segments - 1 and not besideKeep)
		local shelf = at
			* cf(if transition then 0 else math.cos(phase) * 3, 0, 11.4)
			* yaw(math.sin(phase) * 0.22)
			* roll(math.cos(phase) * 0.11)
		block(wall, "Shelf", shelf * cf(0, low / 2 - 1, 0), size(19.55, low + 2, 14.48), rock)
		block(wall, "Lip", shelf * cf(0, low, 0.22), size(20.2, 1.95, 15.47), theme.cap)
		wedge(
			wall,
			"Crag",
			shelf * cf(-4.44, low * 0.69, 1.8) * yaw(math.pi + math.cos(phase) * 0.4),
			size(9, low * 1.72, 15),
			theme.cliff
		)
		if index == 2 then
			block(
				wall,
				"Stratum",
				shelf * cf(0, low * 0.62, 0.35),
				size(19.87, 1.34, 15.14),
				theme.road
			)
		elseif index == 3 then
			for j = 0, 2 do
				peak(
					wall,
					"Icicle",
					shelf * cf(j * 3.32, low - 2.4, 7.84) * roll(math.pi),
					size(2.34, 3.9 + math.sin(i + j) * 1.57, 2.14),
					ice
				)
			end
		end
		if not besideKeep then
			-- Match both slopes at the boundary, overlapping only the inland neighbor.
			local overlap = 1.7
			local width = step + (if transition then overlap else 2 * overlap)
			local bank = if transition
				then at * cf((if i == 0 then -side else side) * overlap / 2, 0, 20)
				else at * cf(0, 0, 20 + math.cos(phase) * 1.75) * yaw(0.24 * math.sin(phase))
			local bankPhase = if i == segments - 1 then startPhase + 1 else phase
			local h = 5.4 + math.sin(bankPhase * 0.84) * 2.56
			wedge(
				wall,
				"Bank",
				bank * cf(0, h / 2, 0) * yaw(math.pi),
				size(width, h, 13.1),
				theme.cap
			)
			rocks(
				wall,
				bank * cf(3.5, h * 0.09, 4.88) * yaw(phase),
				1.8 + math.cos(phase) * 0.69,
				if index == 1 then stone else rock
			)
			if index == 1 then
				Style.makeTree(wall, shelf * cf(3, low + 0.64, 0) * yaw(phase), false, 7 + i % 5)
			elseif index == 3 then
				Style.makeTree(wall, shelf * cf(3, low + 0.3, 0) * yaw(phase), true, 8 + i % 4)
				Style.makeCrystalCluster(
					wall,
					bank * cf(0, h / 2, 0) * angle(0.63, phase, 0.41),
					azure
				)
			elseif index == 5 then
				horn(
					wall,
					bank * cf(0, 0, 0) * angle(0.24, 0.17, math.cos(phase) * 0.51),
					7,
					low + 3,
					coal,
					theme.trim
				)
			end
		end
	end
end

-- Shoulder landmarks face the road. Positive local Z always points downhill.
local function verge(s: number, z: number, x: number): CFrame
	return cf(s * x, 0, z) * yaw(-s * math.pi / 2)
end

local function pool(
	parent: Instance,
	at: CFrame,
	length: number,
	width: number,
	color: Color3,
	stageIndex: number
)
	local finish: "smooth"? = if stageIndex == 2 then "smooth" else nil
	block(
		parent,
		"Bank",
		at * cf(0, 0.03, 0),
		size(length + 0.84, 0.08, width + 0.83),
		if stageIndex >= 4 then coal else hex("318ca1")
	)
	block(parent, "Pool", at * cf(0, 0.09, 0), size(length, 0.1, width), color, finish)
	for i = -2, 2 do
		local wave = at
			* cf(i * length * 0.17, 0.165, math.cos(i * 2.5) * width * 0.3)
			* yaw(math.sin(i) * 0.33)
		block(
			parent,
			"Ripple",
			wave,
			size(length * 0.11, 0.08, 0.58),
			color:Lerp(ivory, 0.34),
			finish
		)
	end
end

local function cascade(parent: Instance, at: CFrame, lava: boolean)
	local rock = if lava then coal else slate
	local trim = if lava then biomes[5].trim else stone
	local liquid = if lava then hex("ff4208") else hex("2eabef")
	local highlight = if lava then hex("ff9d0f") else hex("82e5ff")
	block(parent, "Headwall", at * cf(0, 8, -4.56), size(12.54, 16, 8.76), rock)
	block(parent, "Shelf", at * cf(0, 3.69, 1.86), size(10.54, 7.38, 6.48), trim)
	for _, s in sides do
		rocks(parent, at * cf(5.53 * s, 0, 4.42), if lava then 1.42 else 2.21, rock)
		if lava then
			local face = at * cf(3.36 * s, 17.24, 0)
			block(
				parent,
				"Brow",
				face * cf(0, 1.67, 0) * roll(0.29 * s),
				size(6.44, 3.88, 4.76),
				rock
			)
			block(
				parent,
				"Eye",
				face * cf(0, 1.28, 2.42) * roll(0.29 * s),
				size(3.52, 0.93, 0.46),
				highlight
			)
			horn(parent, face * cf(0.79 * s, 2.48, 0) * roll(-s * 0.5), 3.93, 6.25, rock, trim)
			peak(
				parent,
				"Tusk",
				face * cf(0.32 * s, -2.85, 1.52) * roll(math.pi),
				size(2.58, 5.06, 2.1),
				trim
			)
		else
			block(
				parent,
				"Moss",
				at * cf(4.9 * s, 15.85, -2.27) * roll(0.23 * s),
				size(4.71, 2.27, 6.21),
				grass
			)
		end
	end
	for i = -1, 1 do
		local tint = if i == 1 then highlight else liquid
		local flow = at * cf(i * 1.74, 0, 0.17 * math.cos(i * 2))
		block(parent, "Source", flow * cf(0, 16.01, -1.46), size(1.83, 1.14, 4.6), tint)
		block(parent, "Fall", flow * cf(0, 12, 0.76), size(1.83, 8.91, 1.09), tint)
		block(parent, "Current", flow * cf(0, 7.81, 3.09), size(1.83, 0.93, 5.38), tint)
		block(parent, "Cascade", flow * cf(0, 4.14, 5.6), size(1.83, 8.23, 1), tint)
		block(
			parent,
			"Foam",
			flow * cf(0, 0.52, 6.25) * angle(0.38, 0.25, i * 0.34),
			size(2, 1.43, 2.12),
			if lava then highlight else snow
		)
	end
end

local function fence(parent: Instance, at: CFrame, length: number)
	local bays = math.round(length / 7)
	local spacing = length / bays
	for _, s in sides do
		block(parent, "Rail", at * cf(0, 2 + s, 0), size(length, 0.62, 0.55), oak)
	end
	for i = 0, bays do
		local x = i * spacing - length / 2
		local post = at * cf(x, 2, 0) * roll(0.055 * math.sin(i))
		block(parent, "Post", post, size(0.83, 4.42, 0.94), wood)
		block(parent, "Cap", post * cf(0, 2.15, 0), size(1.13, 0.42, 1.18), oak)
		if i < bays then
			local tilt = math.atan2(2, spacing) * (if i % 2 == 0 then 1 else -1)
			block(
				parent,
				"Brace",
				at * cf(x + spacing / 2, 2, 0.31) * roll(tilt),
				size(spacing / math.cos(tilt), 0.55, 0.39),
				wood
			)
		end
	end
end

local function hayCart(parent: Instance, at: CFrame)
	local cart = folder(parent, "HayCart")
	block(cart, "Bed", at * cf(0, 2.18, 0), size(8, 0.55, 4.68), wood)
	for _, s in sides do
		local axle = at * cf(0, 1.87, s * 2.66) * angle(math.pi / 2, 0, 0)
		cylinder(cart, "Tyre", axle, 0.62, 3.79, ink)
		cylinder(cart, "Wheel", axle, 0.72, 3.27, oak)
		cylinder(cart, "Hub", axle, 1.02, 1.18, soot)
		block(cart, "Handle", at * cf(5.5, 1.34, s * 1.74) * roll(-0.28), size(7, 0.48, 0.53), wood)
		block(cart, "Slat", at * cf(0, 3.41, s * 2.17), size(8, 0.8, 0.37), oak)
		for _, edge in sides do
			block(cart, "Stake", at * cf(edge * 3.6, 3.36, s * 2.21), size(0.53, 2.42, 0.46), wood)
		end
	end
	for i = -1, 1 do
		local bale = at
			* cf(i * 1.92, if i == 0 then 5.45 else 3.61, 0)
			* angle(0.11 * i, 0.13 * i, 0.19)
		block(cart, "Hay", bale, size(3.71, 2.46, 3.83), hex("efa82a"))
		for _, s in sides do
			block(cart, "Twine", bale * cf(s * 1.12, 0, 0), size(0.27, 2.58, 3.94), soot)
		end
	end
end

local function meadow(stage: Instance, z: number)
	local field = folder(stage, "Meadow")
	local length = Config.stageLength
	for _, s in sides do
		-- Break each fence only at the water's edge and the cart pullout.
		local first = length * (0.28 + 0.065 * s)
		local second = length * (0.72 - 0.075 * s)
		local stream = verge(s, z - (if s < 0 then first else second), 33)
		pool(field, stream * cf(0, 0, 7.16) * yaw(0.04), 26, 8.48, hex("2dbbfc"), 1)
		cascade(field, stream, false)
		hayCart(field, verge(s, z - (if s < 0 then second else first), 25) * yaw(0.17 * s))
		for _, run in
			{ { 1, first - 14 }, { first + 14, second - 14 }, { second + 14, length - 1 } }
		do
			fence(field, verge(s, z - (run[1] + run[2]) / 2, 26), run[2] - run[1])
		end
		for i = 1, 12 do
			local depth = (i - 0.5) * length / 12 + 2.5 * math.sin(i * s)
			if math.min(math.abs(depth - first), math.abs(depth - second)) < 14 then
				continue
			end
			local bed = verge(s, z - depth, 23.4) * yaw(0.31 * math.sin(i))
			flowers(field, bed)
			for j = 0, 1 do
				local mushroom = bed * cf(-5 + j * 1.85, 0, -0.26) * roll(0.16 - j * 0.37)
				local h = 1.38 + j * 0.51
				cylinder(field, "Stalk", mushroom * cf(0, h / 2, 0), h, h * 0.53, ivory)
				block(
					field,
					"Cap",
					mushroom * cf(0, h, 0) * yaw(0.29),
					size(1.37, 0.61, 1.37) * h,
					hex("e92a36")
				)
				block(
					field,
					"Spot",
					mushroom * cf(0.16, h * 1.32, 0.13),
					size(0.66, 0.17, 0.66),
					ivory
				)
			end
		end
		for _, d in { 17, 105, length - 110, length - 18 } do
			Style.makeTree(
				field,
				verge(s, z - d + s * 3.6, 32.74) * yaw(d * s),
				false,
				8.86 + math.cos(d) * 2
			)
		end
		local marker = verge(s, z - length * (0.5 + 0.4 * s), 22.92) * roll(0.13 * s)
		block(field, "Milestone", marker * cf(0, 2.75, 0), size(2.9, 5.86, 2.84), stone)
		peak(field, "Cap", marker * cf(0, 6.36, 0), size(3.34, 1.56, 3.44), pale)
		block(
			field,
			"Rune",
			marker * cf(0, 4.12, 1.46) * roll(math.pi / 4),
			size(1.64, 1.64, 0.31),
			azure,
			"neon"
		)
	end
end

local function bridge(stage: Instance, base: CFrame, frozen: boolean)
	local arch = folder(stage, if frozen then "IceBridge" else "SandstoneArch")
	local stoneColor = if frozen then hex("538bc9") else hex("b8582c")
	local cap = if frozen then snow else hex("d68f3e")
	local mid = if frozen then ice else hex("cd7330")
	for _, s in sides do
		local pier = base * cf(s * 30, 0, 0)
		block(
			arch,
			"Pillar",
			pier * cf(0, 10, 0) * roll(s * 0.1),
			size(10.66, 22, 12.85),
			stoneColor
		)
		wedge(
			arch,
			"Shoulder",
			base * cf(s * 20, 18, 0) * yaw(s * math.pi / 2) * roll(math.pi),
			size(11.26, 11.45, 15.26),
			stoneColor
		)
		beam(arch, "Span", base, size(s * 32, 19.55, 0), size(s * 7, 26, 0), 6.33, 11.88, mid)
		for i = 0, 3 do
			local ledge = base
				* cf(s * (29 - i * 6.46), 24 + i * 1.48, math.sin(i))
				* angle(0.06 * i, s * i * 0.091, -s * 0.19)
			block(arch, "Crown", ledge, size(8.44, 2.82, 12.28), cap)
			if frozen then
				horn(arch, ledge * roll(s * (0.25 + i * 0.08)), 5.13, 6.48 + i * 1.21, ice, snow)
			else
				block(
					arch,
					"ArchStone",
					ledge * cf(0, -3.36, 4.85),
					size(7.35, 4.66, 3.68),
					if i % 2 == 0 then stoneColor else mid
				)
			end
		end
	end
	block(arch, "Key", base * cf(0, 26, 0) * roll(0.07), size(17.34, 5.46, 11.11), mid)
	block(arch, "Crest", base * cf(0, 29.53, 0) * yaw(-0.12), size(17.97, 2.11, 11.61), cap)
	if frozen then
		for i = -6, 6 do
			local h = 3.52 + math.sin(i * 2) * 1.81
			peak(
				arch,
				"IceFang",
				base
					* cf(i * 3.16, 23.81 - h / 2 - math.abs(i) * 0.43, 3.38)
					* roll(math.pi + 0.04 * i),
				size(2.62, h + 1, 2.44),
				if i % 2 == 0 then snow else ice
			)
		end
	else
		for i = -1, 1 do
			rocks(arch, base * cf(i * 6, 30.1, i * 2.25) * yaw(i * 2.82), 1.69, mid)
		end
	end
end

local function drift(parent: Instance, at: CFrame, h: number, color: Color3)
	wedge(parent, "Drift", at * cf(0, h / 2, 0) * yaw(math.pi), size(12.22, h, 9), color)
	wedge(
		parent,
		"Drift",
		at * cf(-4, h * 0.33, -0.82) * yaw(2.62),
		size(8.37, h * 0.66, 8.71),
		color
	)
end

local function palm(parent: Instance, base: CFrame, h: number)
	local at = base
	for i = 1, 4 do
		at *= roll(0.13 - i * 0.081)
		block(
			parent,
			"Trunk",
			at * cf(0, h / 8, 0),
			size(2.32 - i * 0.22, h * 0.27, 2.32 - i * 0.22),
			if i % 2 == 1 then wood else oak
		)
		at *= cf(0, h / 4, 0)
	end
	local crown = at * roll(0.29)
	for i = 0, 7 do
		local stalk = crown
			* yaw(i * math.pi / 4)
			* angle(if i % 2 == 0 then -0.57 else -0.22, 0, 0)
		local green = if i % 2 == 0 then hex("59ac2a") else hex("148148")
		wedge(parent, "Frond", stalk * cf(0, 0, 2.43), size(3.12, 1.27, 5.13), green)
		local leaf = stalk * cf(0, 0, 4.83) * angle(0.94, 0, 0)
		wedge(parent, "Tip", leaf * cf(0, 0, 2.46) * yaw(math.pi), size(2.93, 1.16, 5.24), green)
	end
	for i = 1, 3 do
		Style.ball(parent, "Coconut", crown * yaw(i * 2.09) * cf(0, -0.82, 1.39), 1.57, soot)
	end
end

local function jar(parent: Instance, at: CFrame)
	local pot = hex("ab4327")
	Style.ball(parent, "Pot", at * cf(0, 1.29, 0), 2.86, pot)
	cylinder(parent, "Foot", at * cf(0, 0.16, 0), 0.34, 1.82, soot)
	cylinder(parent, "Neck", at * cf(0, 2.74, 0), 1.12, 1.46, pot)
	cylinder(parent, "Lip", at * cf(0, 3.27, 0), 0.35, 1.84, gold)
	cylinder(parent, "Opening", at * cf(0, 3.46, 0), 0.12, 1.34, ink)
end

local function dunes(stage: Instance, z: number)
	local desert = folder(stage, "Oasis")
	local theme = biomes[2]
	-- Twelve clearings. Stagger the markets and palms across the road, leaving
	-- both shoulders of clearings four and nine to support the stone spans.
	local function depth(slot: number): number
		return z - (slot - 0.5) * Config.stageLength / 12
	end
	bridge(desert, cf(0, 0, depth(4)) * yaw(0.12), false)
	bridge(desert, cf(0, 0, depth(9)) * yaw(-0.19), false)
	local layout = {
		{
			side = -1,
			lakes = { 2, 8 },
			camps = { 5, 11 },
			ruins = { 1, 7 },
			dunes = { 3, 6, 10, 12 },
		},
		{
			side = 1,
			lakes = { 6, 11 },
			camps = { 2, 8 },
			ruins = { 3, 10 },
			dunes = { 1, 5, 7, 12 },
		},
	}
	for _, bank in layout do
		local s = bank.side
		for _, slot in bank.lakes do
			local lake = verge(s, depth(slot), 27)
			pool(desert, lake * yaw(0.12), 25, 9.57, hex("18cbd1"), 2)
			palm(desert, lake * cf(-7.45, 0, -4.21) * yaw(0.61), 14 + math.sin(slot))
			palm(desert, lake * cf(6.67, 0, -3.82) * yaw(2.74), 12 + math.cos(slot))
			rocks(desert, lake * cf(2, 0, -3.81), 1.68, theme.cliff)
		end
		for _, slot in bank.camps do
			local camp = verge(s, depth(slot), 28) * yaw(-0.14 * s)
			canopy(desert, camp, if slot == 2 or slot == 11 then theme.flag else hex("c54125"))
			jar(desert, camp * cf(-3.85, 0, 3.42))
			jar(desert, camp * cf(-0.86, 0, 4.66) * roll(0.22))
			crate(desert, camp * cf(3.62, 0, 3.14) * yaw(0.43))
		end
		for _, slot in bank.ruins do
			local ruin = verge(s, depth(slot), 26)
			column(desert, ruin * cf(-1, -1.3, 0) * angle(-0.14, 0.21, 0.45), 12.25, theme)
			block(
				desert,
				"FallenLintel",
				ruin * cf(5, 0.53, 0) * angle(0.14, 0.21, 0.28),
				size(10.53, 3.85, 4.26),
				theme.stone
			)
			for i = -1, 1 do
				block(
					desert,
					"Carving",
					ruin
						* cf(5, 0.53, 0)
						* angle(0.14, 0.21, 0.28)
						* cf(3.21 * i, 0, 2.18)
						* roll(math.pi / 4),
					size(1.84, 1.84, 0.22),
					gold
				)
			end
		end
		for _, i in bank.dunes do
			local at = verge(s, depth(i) + s * 2, 27.25)
			drift(desert, at * yaw(0.23 * s), 3.79, theme.ground)
			Style.makeCactus(
				desert,
				at * cf(-3.36, 0, 1.14) * yaw(i * 2 + s),
				8.72 + 1.54 * math.sin(i + s)
			)
		end
	end
end

local function frost(stage: Instance, z: number)
	local pass = folder(stage, "Glacier")
	local step = Config.stageLength / 12
	bridge(pass, cf(0, 0, z - 6 * step) * yaw(-0.17), true)
	for _, s in sides do
		for i = 1, 11 do
			local at = verge(s, z - step * i + 3.32 * s, 27)
			drift(pass, at * yaw(0.25 * math.cos(i)), 3.74 + math.sin(i), snow)
			if i == 6 then
				continue
			elseif i == 6 + 3 * s then
				local glacier = at * cf(0, 0, -3)
				pool(pass, at, 23, 10, ice, 3)
				for j = -1, 1 do
					local tooth = glacier * cf(j * 4.3, 0, 0) * roll(-j * 0.38)
					horn(pass, tooth, 5.8, 23 - math.abs(j) * 9, ice, snow)
				end
				Style.makeCrystalCluster(pass, at * cf(1, 0, 2), azure)
			elseif i % 2 == 1 then
				Style.makeTree(
					pass,
					at * cf(0, 0, -3.54) * angle(0.07, i, 0.13 * s),
					true,
					8.53 - (i % 6) / 3
				)
			else
				local shard = at * cf(-1.63, 0, 0) * angle(-0.17, i, 0.24 * s)
				block(
					pass,
					"FrozenMonolith",
					shard * cf(0, 5, 0),
					size(3.89, 10.48, 3.82),
					biomes[3].stone
				)
				block(
					pass,
					"Rune",
					shard * cf(0, 6.24, 1.93) * roll(0.78),
					size(2.18, 2.18, 0.45),
					azure,
					"neon"
				)
				block(pass, "Frost", shard * cf(0, 10.47, 0), size(4.43, 0.84, 4.14), snow)
				Style.makeCrystalCluster(pass, at * cf(3.98, 0, 0.5) * roll(0.24 * s), ice)
			end
		end
		for _, slot in { 1.5, 4.5, 7.5, 10.5 } do
			Style.lampPost(pass, verge(s, z - step * slot, 23) * yaw(0.29), slate, azure)
		end
	end
end

local function deadTree(parent: Instance, at: CFrame)
	local bark = hex("54344c")
	local fork = at * cf(-1.6, 6.3, 0.42)
	block(
		parent,
		"Stump",
		at * cf(-0.76, 3.06, 0.14) * angle(0.04, 0, 0.25),
		size(2.8, 7.3, 2.9),
		bark
	)
	local branch = fork * roll(-0.36)
	block(parent, "Snag", branch * cf(0, 3.27, 0), size(1.96, 7.45, 1.84), bark)
	wedge(parent, "BrokenTip", branch * cf(0, 8.62, 0) * roll(0.37), size(1.48, 4.85, 1.44), bark)
	for _, s in sides do
		local limb = fork * cf(0, 1.3 + s, -0.2) * yaw(0.57 * s) * roll(1.19 * s)
		block(parent, "Branch", limb * cf(0, 2.68, 0), size(1.23, 6.72, 1.32), bark)
		local twig = limb * cf(0, 5.66, 0) * roll(-0.96 * s)
		block(parent, "Branch", twig * cf(0, 2.21, 0), size(0.98, 5.11, 1.05), bark)
		wedge(
			parent,
			"Twig",
			twig * cf(0, 4.36, 0) * roll(s * 0.68) * cf(0, 1.43, 0),
			size(0.71, 3.47, 0.86),
			bark
		)
		wedge(
			parent,
			"Root",
			at * cf(2.5 * s, 1.37, 0) * yaw(-s * math.pi / 2),
			size(1.82, 3.22, 4.8),
			bark
		)
	end
end

local function boardwalk(parent: Instance, at: CFrame)
	for _, s in sides do
		block(parent, "Stringer", at * cf(0, 0.31, 1.94 * s), size(23.74, 0.43, 0.58), soot)
	end
	for i = -5, 5 do
		local plank = at
			* cf(i * 2.12, 0.62, math.sin(i * 2) * 0.21)
			* angle(0.038 * math.sin(i), 0.064 * math.cos(i), 0.037)
		block(
			parent,
			"Plank",
			plank,
			size(1.98, 0.31, 5.17 + math.cos(i) * 0.44),
			if i % 2 == 0 then wood else hex("764139")
		)
	end
	for i = -1, 1 do
		block(
			parent,
			"Bollard",
			at * cf(i * 10.62, 1.91, 2.62) * roll(0.08 * i),
			size(0.71, 4.28, 0.73),
			soot
		)
	end
	block(parent, "Rail", at * cf(0, 3.29, 2.62) * roll(0.038), size(21.47, 0.41, 0.53), wood)
end

local function brokenArch(parent: Instance, at: CFrame, reach: number, theme: Biome)
	block(parent, "Pillar", at * cf(0, 7, 0), size(6.44, 15, 7.48), theme.stone)
	block(parent, "Capital", at * cf(0, 14.7, 0), size(7.58, 1.77, 8.4), theme.trim)
	local root = size(0, 14, 0)
	local bend = size(7, 23, 0)
	local endPoint = size(reach, 25 + reach * 0.21, 0)
	for i = 0, 1 do
		local rib = at * cf(0, i * 2.57, 0)
		local color = if i == 0 then theme.trim else theme.stone
		beam(parent, "FlyingRib", rib, root, bend, 3.1, 6.61, color)
		beam(parent, "BrokenSpan", rib, bend, endPoint, 3.11, 6.67, color)
	end
	for i = 0, 2 do
		local top = at
			* cf(endPoint)
			* cf(-i * 3.1, 4.36 - i * 1.26, 0)
			* angle(0.11, 0.17 * i, 0.38 + i * 0.18)
		block(parent, "Rubble", top, size(2.84, 4.36, 5.72), theme.trim)
	end
	local hanging = at * cf(endPoint) * cf(-1, -0.86, 0)
	Style.lantern(parent, hanging, 7, theme.fire)
	for i = 1, 4 do
		block(
			parent,
			"Chain",
			hanging * cf(0, -i * 1.47, 0) * yaw(i * 1.57),
			size(0.69, 1.62, 0.39),
			ink
		)
	end
end

local function fen(stage: Instance, z: number)
	local marsh = folder(stage, "SunkenAbbey")
	local theme = biomes[4]
	local step = Config.stageLength / 6
	for _, s in sides do
		local start = z + 4 * s
		for i = 1, 6 do
			local at = verge(s, start - (i - 0.5) * step, 27.5)
			local color = if i % 3 == 2 then hex("7823b1") else hex("15c38b")
			pool(marsh, at * yaw(0.08 * s), 26.81, 11.66, color, 4)
			boardwalk(marsh, at * yaw(-0.16 * s))
			local plinth = at * cf(1.5 * s, 0, -3.8)
			local h = 6 + math.cos(i) * 2
			block(marsh, "Buttress", plinth * cf(0, h / 2, 0), size(3.43, h, 3.2), theme.stone)
			local stoneAt = plinth * cf(0, h + 1.6, 0) * angle(0.32, s * 0.35, 0.64)
			block(marsh, "Runestone", stoneAt, size(3.27, 4.87, 2.47), ink)
			block(
				marsh,
				"Sigil",
				stoneAt * cf(0, 0, 1.26),
				size(2.48, 3.74, 0.26),
				theme.fire,
				"neon"
			)
			block(marsh, "Void", stoneAt * cf(0, 0, 1.43), size(1.48, 2.74, 0.18), theme.stone)
			block(
				marsh,
				"Halo",
				stoneAt * cf(0, 0, 1.6) * roll(0.63),
				size(1, 1, 0.19),
				theme.fire,
				"neon"
			)
			local bank = at * cf(-5.94, 0, -3.28)
			deadTree(marsh, bank * yaw(i * 1.44))
			local tomb = at * cf(6, 0, -4.42) * angle(-0.17, i * 0.29, 0.28 * i - 0.69)
			block(marsh, "Headstone", tomb * cf(0, 2.73, 0), size(3.53, 6.24, 1.42), theme.trim)
			peak(marsh, "Point", tomb * cf(0, 6.67, 0), size(3.6, 1.78, 1.52), theme.trim)
			block(
				marsh,
				"Epitaph",
				tomb * cf(0, 4.44, 0.76) * roll(0.79),
				size(1.78, 1.78, 0.26),
				theme.stone
			)
		end
		for i = 1, 5 do
			local at = cf(Config.laneHalfWidth * s, 0, start - step * i)
				* yaw(if s == 1 then math.pi - 0.1 else -0.09)
			brokenArch(marsh, at, if (i + s) % 3 == 0 then 21.29 else 14.61, theme)
		end
		for _, i in { 1.5, 4.5 } do
			ruinTower(marsh, verge(s, start - i * step, 37) * roll(0.18 * s), 34, theme)
		end
	end
end

local function warFlag(parent: Instance, at: CFrame)
	local spear = at * roll(-0.17)
	block(parent, "Pike", spear * cf(0, 8, 0), size(0.58, 16.37, 0.68), ink)
	peak(parent, "Spearhead", spear * cf(0, 17.36, 0), size(1.59, 3.42, 1.11), gold)
	Style.banner(parent, spear * cf(0, 14.6, 0.42), 5.48, 6.7, biomes[5].flag, flame)
	for _, s in sides do
		wedge(
			parent,
			"Tatter",
			spear * cf(s * 2.13, 6.14, 0.82) * yaw(s * math.pi / 2) * roll(math.pi),
			size(0.34, 3.72, 1.23),
			biomes[5].flag
		)
	end
end

local function citadel(stage: Instance, z: number)
	local pass = folder(stage, "FurnaceRoad")
	local theme = biomes[5]
	local length = Config.stageLength
	-- Stop the lava short of the keep's battered tower bases.
	local span = length - 28
	local step = span / 4
	for _, s in sides do
		pool(pass, verge(s, z - 10 - span / 2, 26), span, 10.39, hex("ff440b"), 5)
		for i = 0, 3 do
			local depth = z - 35 - step * i - 5 * s
			cascade(pass, verge(s, depth, 32) * yaw(0.32 * s), true)
			local root = verge(s, depth + 14, 26.1)
			block(pass, "Island", root * cf(0, 0.35, 0) * yaw(0.22), size(7.16, 0.86, 6.44), coal)
			warFlag(pass, root * cf(0, 0.68, 0) * yaw(s * 0.73))
		end
		for i = 0, 4 do
			local at = verge(s, z - 7 - i * step, 23.67)
			Style.makeBrazier(pass, at, coal, flame)
		end
		for i = 1, math.floor((length - 10) / 12) do
			local crack = verge(s, z - i * 12, 20.43) * yaw(0.67 * math.sin(i))
			for j = 0, 2 do
				local joint = crack
					* cf(1.38 * (j % 2), 0.06, j * 2.28)
					* yaw(if j % 2 == 0 then 0.56 else -0.56)
				block(pass, "Fissure", joint, size(1.13 - j * 0.21, 0.12, 3.25), coal)
				block(
					pass,
					"Magma",
					joint * cf(0, 0.084, 0),
					size(0.54 - j * 0.11, 0.12, 2.84),
					flame
				)
			end
		end
	end
	local anchorX = 37.5
	local lean = 0.15
	for i, height in { 36, 45, 43 } do
		local at = cf(0, 0, z - 7 - step * i) * yaw(if i == 2 then 0.17 else -0.11)
		for _, s in sides do
			local crag = at * cf(s * anchorX, 0, 0) * roll(lean * s)
			horn(pass, crag, 13.82, height + 12, coal, theme.trim)
			block(pass, "Shackle", crag * cf(0, height, 0), size(5.24, 2.51, 11.76), theme.trim)
		end
		local reach = anchorX - height * math.sin(lean)
		chain(
			pass,
			at * cf(0, height * math.cos(lean), 0),
			2 * reach,
			if i == 2 then 2.91 else 6.75,
			i ~= 2
		)
	end
end

local function keepTower(parent: Instance, at: CFrame, h: number)
	local trim = biomes[5].trim
	block(parent, "Tower", at * cf(0, h / 2, 0), size(14, h, 14), coal)
	for _, s in sides do
		block(parent, "Pilaster", at * cf(s * 6.14, h / 2, 7.14), size(1.69, h, 1.69), trim)
		wedge(
			parent,
			"Batter",
			at * cf(s * 5.74, 10, 10) * yaw(math.pi),
			size(3.24, 20, 7.61),
			soot
		)
		horn(parent, at * cf(s * 6, h, 0) * roll(-s * 0.33), 5, 15, coal, trim)
		for _, y in { h * 0.5, h - 8.42 } do
			lancet(parent, at * cf(2.72 * s, y, 7.19), 2.84, 7.1, flame)
		end
	end
	for i = 0, 2 do
		local y = h - 2 + i * 1.4
		block(
			parent,
			"Battlement",
			at * cf(0, y, 0),
			size(14 + i * 2, 1.55, 14 + i * 1.75),
			if i == 1 then gold else trim
		)
	end
	block(parent, "Turret", at * cf(0, h + 5.91, 0), size(9.65, 10.44, 10.63), ink)
	lancet(parent, at * cf(0, h + 5.92, 5.41), 3.53, 5.4, flame)
	horn(parent, at * cf(0, h + 10.8, 0), 12, 16.67, coal, trim)
	Style.makeBrazier(parent, at * cf(0, h + 1.46, 6.83), soot, flame)
end

local function keep(world: Instance, z: number)
	local boss = folder(world, "CitadelKeep")
	local base = cf(0, 0, z)
	local trim = biomes[5].trim
	-- Continue the floor past the last pair of curbs up to the recessed grille.
	block(boss, "Foundation", base * cf(0, -2, -8), size(130, 4, 16), coal)
	block(boss, "Threshold", base * cf(0, 0.13, -2), size(44, 0.26, 6), trim)
	block(boss, "Blackwall", base * cf(0, 19, -10), size(130, 38, 9.11), soot)
	block(boss, "Sanctum", base * cf(0, 24, -12), size(47, 48, 11.67), coal)
	peak(boss, "Pediment", base * cf(0, 55, -10), size(44, 14.21, 16.36), coal)
	for _, s in sides do
		keepTower(boss, base * cf(s * 46.68, 0, -5.3) * yaw(-s * 0.36), 51)
		keepTower(boss, base * cf(s * 27.86, 0, 0), 41.72)
		local wing = base * cf(s * 37.45, 0, 6.38) * yaw(-s * 0.51)
		wedge(boss, "Wing", wing * cf(0, 14, 5) * yaw(math.pi), size(8.75, 28, 18), coal)
		for _, x in sides do
			wedge(
				boss,
				"Redoubt",
				wing * cf(x * 3.71, 17, 4) * yaw(math.pi),
				size(1.49, 34, 18),
				trim
			)
		end
		for i = 0, 2 do
			horn(
				boss,
				base * cf(s * (5 + i * 6.4), 43, -10) * roll(-s * (0.15 + i * 0.21)),
				6.96,
				24.43 - i * 3.56,
				coal,
				trim
			)
		end
		wedge(
			boss,
			"Vault",
			base * cf(s * 15.5, 17.33, -1) * yaw(s * math.pi / 2) * roll(math.pi),
			size(9, 14.66, 12),
			trim
		)
		beam(boss, "ArchTrim", base, size(21 * s, 11, 4), size(9 * s, 24, 4), 1.65, 1.67, gold)
		for i = 0, 8 do
			block(
				boss,
				"DrawChain",
				base * cf(s * 21.21, i * 2.55 + 2.3, 5.71) * yaw(i * math.pi / 2),
				size(2.24, 3.05, 0.79),
				ink
			)
		end
		Style.makeBrazier(boss, base * cf(23.72 * s, 0, 11.12), trim, flame)
	end
	-- The closed grille sits behind the end of the walkable corridor.
	block(boss, "Portcullis", base * cf(0, 12.58, -5), size(44, 25.21, 1.5), coal)
	for i = -6, 6 do
		local bar = base * cf(i * 3.26, 11.94, -3.85)
		block(boss, "Embers", bar, size(1.43, 23.72, 0.56), hex("d9320c"), "neon")
		block(boss, "Bar", bar * cf(1.52, 0, 0.83), size(1.46, 23.85, 1.53), ink)
	end
	for i = 0, 2 do
		block(boss, "Brace", base * cf(0, 3.14 + i * 8.61, -1.96), size(43, 1.23, 1.72), trim)
	end
	block(boss, "Lintel", base * cf(0, 27, -0.58), size(45, 6.84, 9.98), coal)
	Style.makeSign(boss, base * cf(0, 27.27, 5.36), 43.8, 6.36, "CITADEL KEEP — FINAL BOSS", gold)
	chain(boss, base * cf(0, 44, -2.53), 44, 9, false)
	local crest = base * cf(0, 39.67, 1.9)
	Style.makeCrest(boss, crest, flame, 1.78)
	for _, s in sides do
		local hornBase = crest * cf(s * 3.3, 2.37, 1.66) * roll(-s * 0.64)
		horn(boss, hornBase, 4.53, 12.42, ink, gold)
		block(
			boss,
			"Brow",
			crest * cf(s * 2, 0.27, 5.09) * roll(s * 0.33),
			size(5.26, 1.58, 1.23),
			coal
		)
		block(
			boss,
			"Eye",
			crest * cf(1.98 * s, -0.7, 5.14) * roll(s * 0.33),
			size(2.51, 0.73, 1.39),
			lamp
		)
		peak(
			boss,
			"Fang",
			crest * cf(s * 2.75, -3.22, 4.64) * roll(math.pi),
			size(2.14, 5.86, 1.98),
			gold
		)
	end
end

local stageDetails = { meadow, dunes, frost, fen, citadel }

local function buildStages(world: Folder)
	local stages = folder(world, "Stages")
	local z = Config.entranceZ
	for index in Config.stages do
		local stage = folder(stages, "Stage" .. index)
		local theme = biomes[index]
		avenue(stage, z, index, theme)
		for _, s in sides do
			cliffs(stage, s, z, index, theme)
		end
		stageDetails[index](stage, z)
		z -= Config.stageLength
	end
	keep(world, z)
end

local function daylight()
	Lighting.ClockTime = 13.5
	Lighting.Brightness = 2.2
	Lighting.Ambient = hex("787c95")
	Lighting.OutdoorAmbient = hex("98a8c1")
	Lighting.ExposureCompensation = -0.45
	local air = Lighting:FindFirstChildOfClass("Atmosphere") or Instance.new("Atmosphere")
	air.Color = hex("b9dfff")
	air.Decay = hex("89adcf")
	air.Density = 0.18
	air.Offset = 0.15
	air.Haze = 0.5
	air.Glare = 0.05
	air.Parent = Lighting
end

function MapBuilder.build(parent: Instance): (SpawnLocation, Folder)
	local previous = parent:FindFirstChild("World")
	if previous and previous:IsA("Folder") then
		previous:Destroy()
	end
	daylight()
	-- Assemble the anchored hierarchy off the live Workspace before exposing it.
	local world = Instance.new("Folder")
	world.Name = "World"
	local spawnPad = buildHub(world)
	buildStages(world)
	world.Parent = parent
	return spawnPad, world
end

return MapBuilder
