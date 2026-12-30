--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local BattleConfig = require(ReplicatedStorage.Shared.BattleConfig)
local Config = require(ReplicatedStorage.Shared.MapConfig)
local StudUI = require(script.Parent.StudUI)

local BattleUI = {}
local colors = StudUI.colors
local offset = UDim2.fromOffset
local centerTop = Vector2.new(0.5, 0)
local atChest = Vector3.new(0, 2.4, 0)
local cameraOffset = Vector3.new(24, 21, 22)
local hex = Color3.fromHex
local effects = Instance.new("Folder")
effects.Name = "BattleVfx"
local battleId = 0

local function squadCenter(folderName: string): Vector3?
	local world = workspace:FindFirstChild("World")
	local battles = world and world:FindFirstChild("Battles")
	local folder = battles and battles:FindFirstChild(folderName)
	if not folder then
		return nil
	end
	local sum, count = Vector3.zero, 0
	for _, child in folder:GetChildren() do
		if
			child:IsA("Model")
			and child:GetAttribute("Team") == "Hero"
			and child:GetAttribute("Alive") == true
		then
			sum += child:GetPivot().Position
			count += 1
		end
	end
	return if count > 0 then sum / count else nil
end

-- The locked camera passes through the sandstone arches and ice bridge.
-- Only fade stage scenery near the lens, never the fighters or their effects.
local function trackForeground(): ((Vector3) -> (), () -> ())
	local nearby: { [BasePart]: number } = {}
	local scannedAt: Vector3? = nil
	local lastEye: Vector3? = nil
	local refreshAt = 0
	local function restore()
		for part, original in nearby do
			part.LocalTransparencyModifier = original
		end
		table.clear(nearby)
	end
	local function update(eye: Vector3)
		local now = os.clock()
		if not scannedAt or (eye - scannedAt).Magnitude > 12 or now >= refreshAt then
			restore()
			local world = workspace:FindFirstChild("World")
			local stages = world and world:FindFirstChild("Stages")
			local index = math.floor((Config.entranceZ - eye.Z) / Config.stageLength) + 1
			local stage = stages and stages:FindFirstChild("Stage" .. index)
			if not stage then
				return
			end
			scannedAt = eye
			refreshAt = now + 1
			for _, part in stage:GetDescendants() do
				if
					part:IsA("BasePart")
					and part.Position.Y > 5
					and (part.Position - eye).Magnitude < 32 + part.Size.Magnitude / 2
				then
					nearby[part] = part.LocalTransparencyModifier or 0
				end
			end
		elseif lastEye and (eye - lastEye).Magnitude < 0.1 then
			return
		end
		lastEye = eye
		local point = eye - cameraOffset * 0.18
		for part, original in nearby do
			local p = part.CFrame:PointToObjectSpace(point)
			local half = part.Size / 2
			local distance =
				math.max(math.abs(p.X) - half.X, math.abs(p.Y) - half.Y, math.abs(p.Z) - half.Z)
			local fade = math.clamp((9 - distance) / 3, original, 1)
			if part.LocalTransparencyModifier ~= fade then
				part.LocalTransparencyModifier = fade
			end
		end
	end
	return update, restore
end

local function followSquad(): () -> ()
	local folderName = "Battle_" .. Players.LocalPlayer.UserId
	local foreground, restoreScenery = trackForeground()
	local controlled: Camera? = nil
	local savedFov = 70
	local lastCenter: Vector3? = nil
	local camFocus: Vector3? = nil
	local function restore()
		if controlled then
			controlled.CameraType = Enum.CameraType.Custom
			controlled.FieldOfView = savedFov
			controlled = nil
		end
	end

	local connection = RunService.PreRender:Connect(function(dt)
		local cam = workspace.CurrentCamera
		-- Wait for the first replicated squad, then hold its last position during a wipe.
		local center = squadCenter(folderName) or lastCenter
		if not cam or not center then
			return
		end
		lastCenter = center
		if controlled ~= cam then
			restore()
			controlled = cam
			savedFov = cam.FieldOfView
		end
		local target = Vector3.new(center.X * 0.45, 3.2, center.Z - 4)
		local alpha = 1 - math.exp(-6.5 * dt)
		local focus = if camFocus then camFocus:Lerp(target, alpha) else target
		camFocus = focus
		-- A fixed offset gives both points the same smoothing and keeps the view angle locked.
		local eye = focus + cameraOffset
		foreground(eye)
		cam.CameraType = Enum.CameraType.Scriptable
		cam.FieldOfView = 48
		cam.Focus = CFrame.new(focus)
		cam.CFrame = CFrame.lookAt(eye, focus)
	end)
	return function()
		connection:Disconnect()
		restoreScenery()
		restore()
	end
end

local function tween(
	object: Instance,
	seconds: number,
	goals: { [string]: CFrame | Vector3 | number }
)
	if object.Parent then
		TweenService:Create(object, TweenInfo.new(seconds, Enum.EasingStyle.Quad), goals):Play()
	end
end

local function glow(
	name: string,
	at: CFrame,
	size: Vector3,
	color: Color3,
	lifetime: number,
	wedge: boolean?
): BasePart
	local part: BasePart = if wedge then Instance.new("WedgePart") else Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Size = size
	part.CFrame = at
	part.Parent = effects
	task.delay(lifetime, function()
		part:Destroy()
	end)
	return part
end

local callouts: { [BillboardGui]: Vector3 } = {}

local function popup(pos: Vector3, text: string, color: Color3, rage: boolean)
	local duration = if rage then 1.1 else 0.9
	local anchor = glow("Callout", CFrame.new(pos), Vector3.one * 0.1, color, duration)
	anchor.Transparency = 1
	local billboard = Instance.new("BillboardGui")
	billboard.Name = if rage then "Rage" else "Gold"
	billboard.Size = if rage then UDim2.new(5, 146, 0.45, 22) else offset(112, 28)
	billboard.StudsOffsetWorldSpace = Vector3.new(0, if rage then 6.5 else 4.2, 0)
	billboard.StudsOffset = Vector3.zero
	billboard.ExtentsOffset = Vector3.zero
	billboard.ExtentsOffsetWorldSpace = Vector3.zero
	billboard.SizeOffset = Vector2.zero
	billboard.MaxDistance = 115
	billboard.LightInfluence = 0
	billboard.AlwaysOnTop = true
	billboard.Parent = anchor
	-- Stagger simultaneous casts away from the newest callout.
	local separation = if rage then 12 else 5
	for previous, location in callouts do
		if previous.Name == billboard.Name and (location - pos).Magnitude < separation then
			local rise = math.min(1.45, previous.SizeOffset.Y + 0.82)
			previous.SizeOffset = Vector2.new(-0.12 * rise, rise)
		end
	end
	callouts[billboard] = pos
	local caption, outline = StudUI.label(
		billboard,
		"Text",
		if rage then string.upper(text) else text,
		offset(0, 0),
		UDim2.fromScale(1, 1),
		if rage then 22 else 21,
		color
	)
	tween(
		billboard,
		duration,
		{ StudsOffsetWorldSpace = billboard.StudsOffsetWorldSpace + Vector3.new(0, 2.3, 0) }
	)
	task.delay(duration - 0.24, function()
		callouts[billboard] = nil
		tween(caption, 0.24, { TextTransparency = 1 })
		tween(outline, 0.24, { Transparency = 1 })
	end)
end

local function fade(part: BasePart, duration: number)
	tween(part, duration, { Transparency = 1 })
end

local function ripple(
	at: CFrame,
	color: Color3,
	startRadius: number,
	radius: number,
	duration: number,
	crescent: boolean?
)
	local wide = math.max(startRadius, radius) > 4
	local count = if crescent then 14 elseif wide then 24 else 12
	local arc = if crescent then 1.35 * math.pi else 2 * math.pi
	local length = 2 * math.tan(arc / (2 * count))
	for i = 1, count do
		local axis = at * CFrame.Angles(0, arc * i / count, 0)
		local thickness = if crescent
			then 0.48 * math.sin(math.pi * (i - 0.5) / count)
			elseif wide then 0.32
			else 0.16
		local segment = glow(
			"Ring",
			axis * CFrame.new(0, 0.25, -startRadius),
			Vector3.new(length * startRadius, thickness, thickness),
			color,
			duration
		)
		tween(segment, duration, {
			CFrame = axis * CFrame.new(0, 0.12, -radius),
			Size = Vector3.new(length * radius, 0.08, thickness),
		})
		task.delay(duration * 0.4, fade, segment, duration * 0.6)
	end
end

local function ring(pos: Vector3, color: Color3, radius: number, duration: number)
	ripple(CFrame.new(pos), color, 1, radius, duration)
end

local function rageEffect(effect: BattleConfig.VfxEvent)
	local kind = effect.rageKind
	local aura = kind == "heal" or kind == "shield" or kind == "buff"
	local pos = if aura then effect.fromPos else effect.toPos
	local color = effect.color
	local radius = effect.radius or 8
	ring(pos, color, radius, 0.5)
	local flash = glow(
		"Flash",
		CFrame.new(pos + Vector3.new(0, 5, 0)),
		Vector3.new(2.6, 10, 2.6),
		color,
		0.32
	)
	flash.Transparency = 0.32
	tween(flash, 0.32, { Size = Vector3.new(0.2, 15, 0.2) })
	task.delay(0.1, fade, flash, 0.22)
	if kind == "pierce" then
		local stride = (pos - effect.fromPos).Magnitude
		if stride > 0 then
			local length = stride + radius
			local path = CFrame.lookAt(effect.fromPos, pos) * CFrame.new(0, 2, -length / 2)
			local lance = glow("Pierce", path, Vector3.new(1.3, 1.3, length), color, 0.3)
			tween(lance, 0.3, { Size = Vector3.new(0.1, 0.1, length), Transparency = 1 })
		end
	end
	popup(effect.fromPos, effect.label or "RAGE!", color:Lerp(Color3.new(1, 1, 1), 0.25), true)
end

local function burst(pos: Vector3, color: Color3, ice: boolean)
	local count = if ice then 12 else 8
	local duration = if ice then 0.67 else 0.55
	for i = 1, count do
		local axis = CFrame.new(pos + atChest) * CFrame.Angles(0, 2 * math.pi * i / count, 0)
		local size = if ice then Vector3.new(0.64, 1.8 + i % 3 * 0.55, 0.82) else Vector3.one * 0.5
		local tint = if i % 2 == 0 then color else color:Lerp(Color3.new(1, 1, 1), 0.75)
		local spark = glow(
			if ice then "IceShard" else "Spark",
			axis * CFrame.new(0, 0, -0.8),
			size,
			tint,
			duration,
			ice
		)
		local spread = if ice then 4.5 + i % 3 else 2.5 + i % 3 * 0.5
		local rise = if ice then i % 4 * 1.4 else i % 4 - 1
		tween(spark, duration, {
			CFrame = axis * CFrame.new(0, rise, -spread) * CFrame.Angles(-0.9, i, 0.4),
			Size = size * (if ice then 0.7 else 0.42),
		})
		task.delay(duration * 0.35, fade, spark, duration * 0.65)
	end
end

local function pillar(pos: Vector3, color: Color3, width: number, height: number)
	local beam = glow("Pillar", CFrame.new(pos), Vector3.new(width, 0.2, width), color, 1.1)
	beam.Transparency = 0.52
	tween(beam, 0.58, {
		CFrame = CFrame.new(pos + Vector3.yAxis * (height / 2)),
		Size = Vector3.new(width * 0.65, height, width * 0.65),
	})
	task.delay(0.42, fade, beam, 0.68)
end

local function flamePillar(pos: Vector3, color: Color3, side: number)
	-- Fan tapered tongues away from the spear, with a brighter, shorter core.
	local base = CFrame.new(pos) * CFrame.Angles(0, -math.pi / 4, 0)
	for i = -1, 1 do
		local height = if i == 0 then 13 elseif i == side then 6 else 9
		local tint = if i == side then color:Lerp(Color3.new(1, 1, 1), 0.55) else color
		local at = base * CFrame.new(0, 0, i * 0.94)
		local flame = glow("Flame", at, Vector3.new(1.8, 0.2, 2), tint, 1.24, true)
		flame.Transparency = 0.28
		tween(flame, 0.72, {
			CFrame = at * CFrame.Angles(0.23 * i, 0, 0) * CFrame.new(0, height / 2, 0),
			Size = Vector3.new(1, height, 1.64),
		})
		task.delay(0.82, fade, flame, 0.42)
	end
end

local function motes(pos: Vector3, color: Color3, style: "Ember" | "Mote" | "Star")
	local facing = CFrame.lookAt(Vector3.zero, cameraOffset)
	for i = 1, 10 do
		local axis = CFrame.Angles(0, i * math.pi / 5, 0)
		local origin = pos + axis.LookVector * (1.6 + i % 3) + Vector3.yAxis
		local rise = if style == "Ember" then 3 else 6
		local drift = axis.LookVector * 1.5 + Vector3.yAxis * (rise + i % 4)
		local tint = if i % 2 == 0 then color else color:Lerp(Color3.new(1, 1, 1), 0.48)
		local function ray(size: Vector3)
			local mote = glow(style, CFrame.new(origin) * facing, size, tint, 1.15)
			tween(mote, 1.15, { CFrame = mote.CFrame + drift })
			task.delay(0.45, fade, mote, 0.7)
		end
		if style == "Star" then
			ray(Vector3.new(0.15, 0.95, 0.15))
			ray(Vector3.new(0.74, 0.15, 0.15))
		else
			ray(Vector3.new(0.22, if style == "Ember" then 0.85 else 0.38, 0.22))
		end
	end
end

-- Match the shatter and weapon strikes in the death poses. Retreat cancels pending impacts.
local function onImpact(seconds: number, emit: () -> ())
	local id = battleId
	task.delay(seconds, function()
		if id == battleId then
			emit()
		end
	end)
end

local function knockout(effect: BattleConfig.VfxEvent)
	local pos, id = effect.toPos, effect.heroId
	local gold, cyan = hex("ffca40"), hex("48faff")
	local red = hex("ff204d")
	if id == "solar_paladin" then
		pillar(pos, gold, 3.8, 10)
		onImpact(0.36, function()
			ring(pos, hex("ffac25"), 6, 0.85)
		end)
	elseif id == "eclipse_blade_saint" then
		local center = CFrame.new(pos + atChest)
		for _, side in { -1, 1 } do
			local orbit = center * CFrame.Angles(0.32 * side, math.pi / 2 * side, 0)
			ripple(orbit, hex("b071ff"), 6, 1.55, 0.82, true)
			local at = center * CFrame.Angles(0, 0.82, 0.92 * side)
			local slash = glow("Eclipse", at, Vector3.new(0.7, 2, 0.24), hex("501385"), 0.64)
			tween(slash, 0.4, { Size = Vector3.new(0.22, 9, 0.16) })
			task.delay(0.26, fade, slash, 0.38)
		end
	elseif id == "glacier_empress" then
		onImpact(0.65, function()
			burst(pos, cyan, true)
		end)
	elseif id == "bloodmoon_berserker" then
		motes(pos, red, "Ember")
		onImpact(0.62, function()
			ring(pos, red, 8.5, 0.58)
		end)
	elseif id == "seraphim_dawnbreaker" then
		pillar(pos, gold, 4.4, 16)
		pillar(pos, hex("fffce1"), 1.7, 20)
		motes(pos, gold, "Mote")
	elseif id == "chrono_sovereign" then
		local at = CFrame.new(pos)
		ripple(at, cyan, 8, 2, 0.88)
		ripple(at, gold, 5.5, 1.35, 0.88)
		local flash = glow("Rewind", at + atChest, Vector3.one * 5, hex("d6ffff"), 1.1)
		flash.Transparency = 1
		tween(flash, 0.82, { Size = Vector3.one * 1.2, Transparency = 0.08 })
		task.delay(0.82, fade, flash, 0.28)
	elseif id == "astral_oracle" then
		ring(pos, hex("35ffd5"), 7.5, 1)
		ring(pos + Vector3.yAxis * 0.6, gold, 4, 0.78)
		motes(pos, gold, "Star")
	elseif id == "celestial_dragonlord" then
		onImpact(0.58, function()
			ring(pos, red, 11, 0.76)
			ring(pos, cyan, 8, 0.62)
		end)
		for _, side in { -1, 1 } do
			local flame = pos + Vector3.new(2.2, 0, -2.2) * side
			local color = if side < 0 then red else cyan
			flamePillar(flame, color, side)
			motes(flame, color, "Ember")
		end
	else
		burst(pos, effect.color, false)
	end
end

local iconCenter = Vector2.new(0.5, 0.5)
local scatter = {
	Vector2.new(-54, -22),
	Vector2.new(-24, -48),
	Vector2.new(24, -48),
	Vector2.new(54, -22),
}
local dropScale = 0.56
local popTime, flightTime = 0.17, 0.5

type CoinDrop = {
	holder: Frame,
	scale: UIScale,
	origin: Vector2,
	peak: Vector2,
	arcY: number,
	age: number,
	flyAt: number,
}

local function dropOrigin(pos: Vector3, viewport: Vector2): Vector2
	local camera = workspace.CurrentCamera
	if camera then
		local point, onScreen = camera:WorldToViewportPoint(pos + Vector3.new(0, 2.2, 0))
		if onScreen then
			return Vector2.new(point.X, point.Y)
		end
	end
	return Vector2.new(viewport.X * 0.55, viewport.Y * 0.42)
end

local function moveDrop(drop: CoinDrop, target: Vector2)
	local point: Vector2
	if drop.age < drop.flyAt then
		local t = 1 - (1 - math.min(drop.age / popTime, 1)) ^ 2
		point = drop.origin:Lerp(drop.peak, t)
		drop.scale.Scale = dropScale * (0.35 + 0.7 * t)
	else
		local t = math.min((drop.age - drop.flyAt) / flightTime, 1)
		t = t * t * (3 - 2 * t)
		local peak = drop.peak
		local control = Vector2.new(peak.X + (target.X - peak.X) * 0.65, drop.arcY)
		point = peak:Lerp(control, t):Lerp(control:Lerp(target, t), t)
		drop.scale.Scale = dropScale * (1.05 - 0.33 * t)
	end
	drop.holder.Position = offset(point.X, point.Y)
end

local function makeBattleCoins(battleGui: ScreenGui, bar: Frame, readout: TextLabel, wallet: Frame)
	local walletCoin = wallet:WaitForChild("Coin") :: Frame
	local layer = StudUI.frame(battleGui, "CoinLayer", offset(0, 0), UDim2.fromScale(1, 1))
	layer.ZIndex = 20
	local counter = StudUI.frame(bar, "BattleCoins", offset(0, 0), offset(220, 34))
	counter.AnchorPoint = iconCenter
	counter.Visible = false
	local pop = Instance.new("UIScale")
	pop.Parent = counter
	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.HorizontalAlignment = Enum.HorizontalAlignment.Center
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Padding = UDim.new(0, 7)
	row.Parent = counter

	local coinHolder = StudUI.frame(counter, "Icon", offset(0, 0), offset(30, 32))
	local coin = StudUI.coin(coinHolder, true)
	coin.AnchorPoint = iconCenter
	coin.Position = UDim2.fromScale(0.5, 0.5)
	local iconScale = Instance.new("UIScale")
	iconScale.Scale = 0.63
	iconScale.Parent = coin
	local amount, outline = StudUI.label(counter, "Amount", "0", offset(0, 0), offset(0, 34), 30)
	amount.LayoutOrder = 1
	amount.TextScaled = false
	amount.AutomaticSize = Enum.AutomaticSize.X
	amount.TextTransparency = 0.08
	outline.Color = hex("1c1d26")
	StudUI.gradient(amount, ColorSequence.new(hex("e5e2d7"), hex("b5b0a2")))

	local drops: { CoinDrop } = {}
	local function dropCoins(effect: BattleConfig.VfxEvent)
		local viewport = battleGui.AbsoluteSize
		local origin = dropOrigin(effect.toPos, viewport)
		-- A rising billboard overlaps the captions on short screens and clips in portrait.
		if effect.label and math.min(viewport.X, viewport.Y) >= 560 then
			popup(effect.toPos, effect.label, effect.color, false)
		end
		local clearY = readout.AbsolutePosition.Y
			+ readout.AbsoluteSize.Y
			- battleGui.AbsolutePosition.Y
			+ 14
		for i, spread in scatter do
			local peak = Vector2.new(origin.X + spread.X, math.max(clearY, origin.Y + spread.Y))
			local holder = StudUI.frame(layer, "Drop", offset(origin.X, origin.Y), offset(0, 0))
			holder.AnchorPoint = iconCenter
			holder.Size = StudUI.coin(holder, false).Size
			local scale = Instance.new("UIScale")
			scale.Scale = dropScale * 0.35
			scale.Parent = holder
			table.insert(drops, {
				holder = holder,
				scale = scale,
				origin = origin,
				peak = peak,
				arcY = math.max(clearY, peak.Y - math.min(viewport.Y * 0.17, 125)),
				age = 0,
				flyAt = popTime + (i - 1) * 0.04,
			})
		end
	end

	local displayed, from, earned, progress = 0, 0, 0, 1
	local function animate(dt: number)
		if progress < 1 then
			progress = math.min(1, progress + dt / 0.35)
			displayed = from + (earned - from) * (1 - (1 - progress) ^ 3)
			amount.Text = StudUI.formatNumber(displayed)
			pop.Scale = 1 + 0.1 * math.sin(math.pi * progress)
		end
		if #drops == 0 then
			return
		end
		-- The wallet uses CoreUISafeInsets. Convert its live center to viewport pixels.
		local target = walletCoin.AbsolutePosition
			+ walletCoin.AbsoluteSize / 2
			- battleGui.AbsolutePosition
		for i = #drops, 1, -1 do
			local drop = drops[i]
			drop.age += dt
			moveDrop(drop, target)
			if drop.age >= drop.flyAt + flightTime then
				drop.holder:Destroy()
				table.remove(drops, i)
				wallet:SetAttribute(
					"CoinArrive",
					((wallet:GetAttribute("CoinArrive") :: number?) or 0) + 1
				)
			end
		end
	end

	local connection: RBXScriptConnection? = nil
	local function show(state: BattleConfig.BattleState)
		counter.Visible = state.active
		if state.active and not connection then
			connection = RunService.PreRender:Connect(animate)
		elseif not state.active and connection then
			connection:Disconnect()
			connection = nil
			layer:ClearAllChildren()
			table.clear(drops)
		end
		if not state.active or state.earned == 0 then
			displayed, earned, progress = 0, 0, 1
			amount.Text = "0"
			pop.Scale = 1
		elseif state.earned > earned then
			from, earned, progress = displayed, state.earned, 0
		end
	end
	return counter, show, dropCoins
end

local function playEffect(effect: BattleConfig.VfxEvent, dropCoins: (BattleConfig.VfxEvent) -> ())
	local from, to, color = effect.fromPos, effect.toPos, effect.color
	if effect.kind == "projectile" then
		local start = if from == to
			then CFrame.new(from + atChest)
			else CFrame.lookAt(from + atChest, to + atChest)
		local bolt = glow("Bolt", start, Vector3.new(0.32, 0.32, 2), color, 0.27)
		tween(bolt, 0.18, { CFrame = start + (to - from) })
		task.delay(0.18, function()
			tween(bolt, 0.09, { Size = Vector3.new(0.6, 0.6, 0.6), Transparency = 1 })
		end)
	elseif effect.kind == "melee" then
		local sign = if from.X > to.X then 1 else -1
		local at = CFrame.new(to + atChest) * CFrame.Angles(0, 0, sign * 0.85)
		local slash = glow("Slash", at, Vector3.new(0.36, 4.2, 0.25), color, 0.16)
		tween(slash, 0.16, {
			CFrame = at * CFrame.new(0, -1, 0),
			Size = Vector3.new(0.05, 5.5, 0.05),
			Transparency = 1,
		})
	elseif effect.kind == "heal" then
		ring(to, color, 2.6, 0.4)
		for i = 1, 6 do
			local at = CFrame.new(to)
				* CFrame.Angles(0, i * math.pi / 3, 0)
				* CFrame.new(1.6, 0.7, 0)
			local spark =
				glow("Mint", at * CFrame.Angles(0, 0, math.pi / 4), Vector3.one * 0.38, color, 0.4)
			tween(
				spark,
				0.4,
				{ CFrame = spark.CFrame + Vector3.new(0, 3 + i % 3, 0), Transparency = 1 }
			)
		end
	elseif effect.kind == "rage" then
		rageEffect(effect)
	elseif effect.kind == "gold" then
		dropCoins(effect)
	elseif effect.kind == "ko" then
		knockout(effect)
	end
end

function BattleUI.start(zoneGui: ScreenGui, adminOverlay: Frame)
	local request = ReplicatedStorage:WaitForChild("BattleRequest") :: RemoteEvent
	local event = ReplicatedStorage:WaitForChild("BattleEvent") :: RemoteEvent
	effects.Parent = workspace
	local battleGui = Instance.new("ScreenGui")
	battleGui.Name = "BattleHud"
	battleGui.IgnoreGuiInset = true
	battleGui.ScreenInsets = Enum.ScreenInsets.None
	battleGui.ResetOnSpawn = false
	battleGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	battleGui.Enabled = zoneGui.Enabled
	battleGui.Parent = zoneGui.Parent
	zoneGui:GetPropertyChangedSignal("Enabled"):Connect(function()
		battleGui.Enabled = zoneGui.Enabled
	end)

	local bar = StudUI.frame(battleGui, "BattleActions", UDim2.new(0.5, 0, 0, 10), offset(352, 52))
	bar.AnchorPoint = centerTop
	bar.ZIndex = 21
	local scale = Instance.new("UIScale")
	scale.Parent = bar
	local fight, fightTint, fightText =
		StudUI.button(bar, "FightButton", "FIGHT", offset(0, 0), offset(188, 52), colors.green, 34)
	local auto, autoTint, autoText = StudUI.button(
		bar,
		"AutoFightButton",
		"AUTO: OFF",
		offset(198, 0),
		offset(154, 52),
		colors.blue,
		25
	)
	local readout =
		StudUI.label(bar, "BattleReadout", "", UDim2.new(0.5, 0, 1, 6), offset(490, 30), 22)
	readout.AnchorPoint = centerTop
	readout.Visible = false
	local notice, outline =
		StudUI.label(bar, "BattleNotice", "", UDim2.new(0.5, 0, 1, 8), offset(490, 38), 27)
	notice.AnchorPoint = centerTop
	notice.Visible = false

	local admin = zoneGui:WaitForChild("AdminButton") :: TextButton
	local summoning = (zoneGui.Parent :: Instance):WaitForChild("Summoning")
	local wallet = summoning:WaitForChild("Wallet") :: Frame
	local counter, showCoins, dropCoins = makeBattleCoins(battleGui, bar, readout, wallet)
	local toast = summoning:WaitForChild("Toast") :: Frame
	local reveal = summoning:WaitForChild("Reveal") :: Frame
	local function resize()
		bar.Visible = not adminOverlay.Visible and not reveal.Visible
		local size = zoneGui.AbsoluteSize
		if size.X < 1 then
			return
		end
		-- Keep the top row clear of the menu pill. On phones crop the studs
		-- horizontally so both touch targets stay at least 44 pixels tall.
		local below = size.X < 580
		local inset = zoneGui.AbsolutePosition.Y - battleGui.AbsolutePosition.Y
		local top = if below then inset + (if admin.Visible then 72 else 10) else 10
		local margin = if not below then 208 elseif size.Y < 440 then 102 else 16
		scale.Scale = if size.Y < 440 then 0.85 else 1
		local width = math.clamp((size.X - 2 * margin) / scale.Scale, 32, 352)
		local split = math.round((width - 10) * 188 / 342)
		bar.Position = UDim2.new(0.5, 0, 0, top)
		bar.Size = offset(width, 52)
		fight.Size = offset(split, 52)
		auto.Position = offset(split + 10, 0)
		auto.Size = offset(width - split - 10, 52)

		local side = if admin.Visible and not below then 160 elseif size.Y < 440 then 102 else 16
		local labelWidth = math.min(510, (size.X - 2 * side) / scale.Scale)
		readout.Size = offset(labelWidth, 30)
		notice.Size = offset(labelWidth, 38)
		-- Keep the entire stack below any recruitment toast without moving the buttons.
		local extra = 0
		if toast.Visible and toast.Parent == summoning then
			local bottom = inset + toast.Position.Y.Offset + toast.Size.Y.Offset
			extra = math.max(0, (bottom - top) / scale.Scale - 52)
		end
		counter.Position = UDim2.new(0.5, 0, 1, 26 + extra)
		readout.Position = UDim2.new(0.5, 0, 1, 44 + extra)
		notice.Position = UDim2.new(0.5, 0, 1, (if readout.Visible then 76 else 8) + extra)
	end
	zoneGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	toast:GetPropertyChangedSignal("Position"):Connect(resize)
	toast:GetPropertyChangedSignal("Size"):Connect(resize)
	local overlays: { GuiObject } = { adminOverlay, admin, toast, reveal, readout }
	for _, object in overlays do
		object:GetPropertyChangedSignal("Visible"):Connect(resize)
	end
	resize()

	local stopFollowing: (() -> ())? = nil
	local function showState(state: BattleConfig.BattleState)
		if state.active and not stopFollowing then
			stopFollowing = followSquad()
		elseif not state.active and stopFollowing then
			stopFollowing()
			stopFollowing = nil
			battleId += 1
			effects:ClearAllChildren()
			table.clear(callouts)
		end
		fightText.Text = if state.active then "RETREAT" else "FIGHT"
		fightTint.Color = if state.active then colors.red else colors.green
		autoText.Text = if state.autoFight then "AUTO: ON" else "AUTO: OFF"
		autoTint.Color = if state.autoFight then colors.green else colors.blue
		showCoins(state)
		readout.Visible = state.active
		if state.active then
			readout.Text = string.format(
				"Stage %d • %s  •  Kills: %d",
				state.stage,
				Config.stages[state.stage],
				state.kills
			)
		end
	end

	local noticeId = 0
	local function notify(message: string, isError: boolean)
		noticeId += 1
		local id = noticeId
		notice.Text = message
		notice.TextColor3 = Color3.fromHex(if isError then "ff8394" else "ffe454")
		notice.Visible = true
		tween(notice, 0.1, { TextTransparency = 0 })
		tween(outline, 0.1, { Transparency = 0 })
		task.delay(2.2, function()
			if id ~= noticeId then
				return
			end
			tween(notice, 0.28, { TextTransparency = 1 })
			tween(outline, 0.28, { Transparency = 1 })
			task.delay(0.28, function()
				if id == noticeId then
					notice.Visible = false
				end
			end)
		end)
	end

	fight.Activated:Connect(function()
		request:FireServer("ToggleFight")
	end)
	auto.Activated:Connect(function()
		request:FireServer("ToggleAuto")
	end)
	event.OnClientEvent:Connect(function(action, payload)
		if action == "State" then
			showState(payload)
		elseif action == "Vfx" and stopFollowing then
			playEffect(payload, dropCoins)
		elseif action == "Error" or action == "Notice" then
			notify(payload, action == "Error")
		end
	end)
	request:FireServer("Sync")
end

return BattleUI
