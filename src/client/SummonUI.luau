--!strict
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local BattleConfig = require(ReplicatedStorage.Shared.BattleConfig)
local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local StudUI = require(script.Parent.StudUI)
local Visuals = require(ReplicatedStorage.Shared.HeroVisuals)

local SummonUI = {}
local frame = StudUI.frame
local label = StudUI.label
local button = StudUI.button
local stroke = StudUI.stroke
local colors = StudUI.colors
local hex = Color3.fromHex
local offset = UDim2.fromOffset
local center = Vector2.new(0.5, 0.5)
local full = UDim2.fromScale(1, 1)
local black = Color3.new(0, 0, 0)
local ink = hex("14141f")
local gold = hex("ffdc42")
local pale = hex("dfebff")
local rarityColors: { [Catalog.Rarity]: ColorSequence } = {
	Common = colors.silver,
	Uncommon = colors.green,
	Rare = colors.blue,
	Epic = colors.purple,
	Legendary = colors.gold,
	Mythic = colors.red,
}
local roleColors: { [Catalog.Role]: ColorSequence } = {
	Melee = colors.blue,
	Ranged = colors.sand,
	Tank = colors.silver,
	Mage = colors.purple,
	Assassin = colors.red,
	Support = colors.ice,
	Healer = colors.green,
}

local function diamond(parent: GuiObject, pos: UDim2, pixels: number, color: Color3): Frame
	local gem = frame(parent, "Gem", pos, offset(pixels, pixels), color, 2)
	gem.AnchorPoint = center
	gem.Rotation = 45
	return gem
end

local function walletPunch(item: GuiObject)
	local scale = Instance.new("UIScale")
	scale.Parent = item
	local elapsed, start, peak = 0.26, 1, 1

	local function play(value: number)
		elapsed, start, peak = 0, scale.Scale, value
	end

	local function step(dt: number)
		if elapsed >= 0.26 then
			return
		end
		elapsed += dt
		if elapsed < 0.08 then
			scale.Scale = peak + (start - peak) * (1 - elapsed / 0.08) ^ 2
		else
			scale.Scale = 1 + (peak - 1) * math.max(0, (0.26 - elapsed) / 0.18) ^ 2
		end
	end
	return { play = play, step = step }
end

local function makeWallet(gui: ScreenGui)
	local wallet = frame(gui, "Wallet", UDim2.new(0, 18, 1, -18), offset(234, 54))
	wallet.AnchorPoint = Vector2.new(0, 1)
	local scale = Instance.new("UIScale")
	scale.Parent = wallet

	-- Keep the landing point fixed while the icon and number scale independently.
	local coin = StudUI.coin(wallet)
	coin.AnchorPoint = center
	coin.Position = UDim2.new(0, 22, 0.5, 0)
	local balance, outline =
		label(wallet, "Gold", "", UDim2.new(0, 57, 0.5, 0), offset(177, 54), 48)
	balance.AnchorPoint = Vector2.new(0, 0.5)
	balance.TextXAlignment = Enum.TextXAlignment.Left
	outline.Color = hex("241308")
	outline.Thickness = 3.5
	local goldTop, goldBottom = hex("fff26e"), hex("f5a618")
	local gradient = StudUI.gradient(balance, ColorSequence.new(goldTop, goldBottom))
	local coinPunch, textPunch = walletPunch(coin), walletPunch(balance)
	wallet:GetAttributeChangedSignal("CoinArrive"):Connect(function()
		coinPunch.play(1.16)
	end)

	local hasBalance = false
	local displayed, start, target = 0, 0, 0
	local elapsed, duration = 0, 0
	local flashTop, flashBottom = goldTop, goldBottom
	local function setTarget(amount: number)
		if not hasBalance then
			hasBalance = true
			displayed, target = amount, amount
			balance.Text = StudUI.formatNumber(amount)
		elseif amount ~= target then
			local gain = amount > target
			start, target = displayed, amount
			elapsed, duration = 0, if gain then 0.42 else 0.36
			flashTop = if gain then hex("ffffff") else hex("ffb2b8")
			flashBottom = if gain then hex("fff69c") else hex("ff4757")
			gradient.Color = ColorSequence.new(flashTop, flashBottom)
			local peak = if gain then 1.14 else 0.9
			coinPunch.play(peak)
			textPunch.play(peak)
		end
	end

	local function step(dt: number)
		coinPunch.step(dt)
		textPunch.step(dt)
		if elapsed >= duration then
			return
		end
		elapsed += dt
		if elapsed >= duration then
			displayed = target
			balance.Text = StudUI.formatNumber(target)
			gradient.Color = ColorSequence.new(goldTop, goldBottom)
			return
		end
		local t = elapsed / duration
		displayed = start + (target - start) * (1 - (1 - t) ^ 3)
		balance.Text = StudUI.formatNumber(math.round(displayed))
		local fade = math.max(0, (t - 0.25) / 0.75)
		gradient.Color =
			ColorSequence.new(flashTop:Lerp(goldTop, fade), flashBottom:Lerp(goldBottom, fade))
	end
	return wallet, scale, setTarget, step
end

local function makeDock(gui: ScreenGui, wallet: Frame, walletScale: UIScale)
	local dock = frame(gui, "ActionDock", UDim2.new(0, 14, 0.5, -10), offset(82, 184))
	dock.AnchorPoint = Vector2.new(0, 0.5)
	local scale = Instance.new("UIScale")
	scale.Parent = dock

	local stack = frame(dock, "Buttons", offset(0, 0), full)
	local heroes, count =
		StudUI.sideIconButton(stack, "RosterButton", "Heroes", offset(0, 0), colors.blue)
	local index, found =
		StudUI.sideIconButton(stack, "IndexButton", "Index", offset(0, 102), colors.purple)

	local function resize(w: number, h: number)
		local touch = UserInputService.PreferredInput == Enum.PreferredInput.Touch
		local small = math.min(w, h) < 560
		scale.Scale = if small then 0.8 else 1
		walletScale.Scale = if small or touch then 0.75 else 1
		-- Keep the lower button clear of the thumbstick on short landscape displays.
		local landscape = touch and w > h
		if landscape then
			local bottom = h * 0.92 - 126
			scale.Scale = math.min(scale.Scale, math.max(0.6, (bottom - 12) / dock.Size.Y.Offset))
			local room = bottom - (h * 0.5 - 10)
			stack.Position = offset(0, math.min(0, room / scale.Scale - dock.Size.Y.Offset / 2))
		else
			stack.Position = offset(0, 0)
		end
		if landscape and h < 700 then
			wallet.Position = UDim2.new(0.06, 124, 1, -12)
		else
			wallet.Position = UDim2.new(0, 16, 1, if touch then -8 else -16)
		end
	end

	return {
		panel = dock,
		resize = resize,
		heroes = heroes,
		count = count,
		index = index,
		found = found,
	}
end

local function header(panel: Frame, width: number, title: string, closeName: string)
	local bar, gradient =
		StudUI.surface(panel, "Banner", offset(0, 0), offset(width, 70), colors.gold)
	bar.Size = UDim2.new(1, 0, 0, 70)
	-- A shield with a raised gold rim, drawn entirely from UI primitives.
	local crest = frame(bar, "Crest", offset(14, 10), offset(44, 48))
	local function shieldLayer(inset: number, color: Color3)
		local span = 44 - 2 * inset
		diamond(crest, offset(22, 25), math.round(span / math.sqrt(2)), color)
		frame(crest, "Plate", offset(inset, inset), offset(span, 26 - inset), color, 4)
	end
	shieldLayer(0, ink)
	shieldLayer(3, gold)
	shieldLayer(6, hex("2360bd"))
	stroke(diamond(crest, offset(22, 21), 15, gold), ink, 2)
	diamond(crest, offset(22, 18), 6, hex("fffbd0"))
	local heading = label(bar, "Heading", title, offset(70, -2), UDim2.new(1, -140, 1, 0), 40)
	local close =
		button(bar, closeName, "X", UDim2.new(1, -58, 0, 10), offset(48, 48), colors.red, 36)
	return heading, gradient, close, bar
end

local function pill(parent: Frame, name: string, pos: UDim2, size: UDim2, color: ColorSequence)
	local badge, tint = StudUI.surface(parent, name, pos, size, color)
	local value = label(badge, "Value", "", offset(6, -2), UDim2.new(1, -12, 1, 0), 20)
	return value, tint, badge
end

-- Cosmetic draws have their own generator and never affect the server's award.
local reel = Random.new()
local beats = { 0.07, 0.085, 0.1, 0.115, 0.125, 0.135, 0.14, 0.15, 0.19, 0.26, 0.35, 0.46 }
local function tease(step: number, previous: Catalog.Hero?, result: Catalog.Hero): Catalog.Hero
	local pool = Catalog.allHeroes()
	if step >= 9 then
		local rare = reel:NextNumber() < (if step >= 11 then 0.88 else 0.65)
		pool = if rare
			then Catalog.getByRarity(if reel:NextNumber() < 0.5 then "Mythic" else "Legendary")
			else Catalog.getByRarity("Epic")
	end
	local pick: Catalog.Hero
	repeat
		pick = pool[reel:NextInteger(1, #pool)]
	until pick ~= previous and (step ~= #beats or pick ~= result)
	return pick
end

local function panelPosition(w: number, h: number, height: number, x: number): UDim2
	-- Keep the actions above the thumbstick on portrait touch displays.
	local lift = 0
	if UserInputService.PreferredInput == Enum.PreferredInput.Touch and h > w then
		local margin = (h - height) / 2
		lift = math.clamp(128 + h * 0.08 - margin, 0, math.max(0, margin - 12))
	end
	return UDim2.new(x, 0, 0.5, -lift)
end

local rollRarity: Catalog.RarityDef = {
	weight = 0,
	color = hex("7588c9"),
	accent = hex("d6e2ff"),
	powerMult = 1,
}

-- Share fully outfitted templates across cards, inspectors and the reveal.
-- Each placeholder is also a subscription: clearing its world cancels the swap.
local offlineTemplates: { [string]: Model } = {}
local liveTemplates: { [string]: Model } = {}
local loading: { [string]: { [Model]: boolean }? } = {}

local function showAvatar(world: WorldModel, hero: Catalog.Hero, previous: Model?): Model?
	local id = hero.id
	local live = liveTemplates[id]
	if live then
		live:Clone().Parent = world
		if previous then
			previous:Destroy()
		end
		return nil
	end

	if not offlineTemplates[id] then
		offlineTemplates[id] = Visuals.buildModel(hero, { nameplate = false, offline = true })
	end
	local placeholder = previous or offlineTemplates[id]:Clone()
	if not previous then
		placeholder.Parent = world
	end
	local waiting = loading[id]
	if waiting then
		waiting[placeholder] = true
		return placeholder
	end
	local retryAt = Visuals.rigRetryAt(id)
	if retryAt and os.clock() < retryAt then
		return placeholder
	end

	local listeners = { [placeholder] = true }
	loading[id] = listeners
	task.spawn(function()
		local template = Visuals.buildModel(hero, { nameplate = false })
		loading[id] = nil
		if Visuals.rigRetryAt(id) then
			template:Destroy()
			return
		end
		liveTemplates[id] = template
		offlineTemplates[id]:Destroy()
		offlineTemplates[id] = nil
		for pending in listeners do
			local target = pending.Parent
			if target then
				template:Clone().Parent = target
				pending:Destroy()
			end
		end
	end)
	return placeholder
end

-- Single-hero inspect card plus in-world silhouette rolling without moving the camera.
local function makeReveal(parent: ScreenGui, request: RemoteEvent)
	local panel, scale = StudUI.panel(parent, "Reveal", offset(430, 534))
	panel.ZIndex = 2
	panel.Visible = false
	local rarityText, banner, exit = header(panel, 664, "", "ExitRevealButton")
	local stage = frame(panel, "Stage", offset(0, 72), offset(430, 250))
	local seal = frame(stage, "Rings", UDim2.fromScale(0.5, 0.5), offset(250, 250))
	seal.AnchorPoint = center
	local sealScale = Instance.new("UIScale")
	sealScale.Parent = seal
	local glow = frame(seal, "Glow", UDim2.fromScale(0.5, 0.5), offset(230, 230), gold, 115)
	glow.AnchorPoint = center
	glow.BackgroundTransparency = 0.8
	local glowRim = stroke(glow, gold, 8)
	glowRim.Transparency = 0.9
	local disk = frame(seal, "Seal", UDim2.fromScale(0.5, 0.5), offset(204, 204), ink, 102)
	disk.AnchorPoint = center
	disk.BackgroundTransparency = 0.18
	local rim = stroke(disk, gold, 3)
	local inner = frame(disk, "InnerRing", offset(9, 9), UDim2.new(1, -18, 1, -18), nil, 96)
	stroke(inner, pale, 1.5).Transparency = 0.55
	for i = 1, 8 do
		local a = i * math.pi / 4
		diamond(
			disk,
			UDim2.fromScale(0.5 + math.cos(a) * 0.5, 0.5 + math.sin(a) * 0.5),
			if i % 2 == 0 then 12 else 8,
			hex("fff8b6")
		)
	end

	local portrait = Instance.new("ViewportFrame")
	portrait.Name = "HeroPreview"
	portrait.BackgroundTransparency = 1
	portrait.Size = full
	portrait.Ambient = hex("b3b5d2")
	portrait.LightColor = hex("fff0ce")
	portrait.LightDirection = Vector3.new(0.5, -1, 0.65)
	portrait.Parent = stage
	local camera = Instance.new("Camera")
	camera.FieldOfView = 34
	camera.CFrame = CFrame.lookAt(Vector3.new(3.9, 4.42, -10.65), Vector3.new(0, 3, 0))
	camera.Parent = portrait
	portrait.CurrentCamera = camera

	local details = frame(panel, "Details", offset(18, 320), offset(394, 198))
	local name = label(details, "HeroName", "", offset(0, 0), offset(394, 38), 33)
	local title = label(details, "Title", "", offset(0, 38), offset(394, 24), 20, pale)
	local badges = frame(details, "Badges", offset(0, 70), offset(394, 34))
	local odds, oddsColor = pill(badges, "OddsBadge", offset(46, 0), offset(160, 34), colors.gold)
	local role, roleColor = pill(badges, "RoleBadge", offset(218, 0), offset(130, 34), colors.blue)
	local footer = label(details, "Balance", "", offset(0, 112), offset(394, 28), 18, hex("ffec79"))
	local buy, buyColor, buyText =
		button(details, "BuyHeroButton", "", offset(0, 144), offset(394, 52), colors.green, 24)
	local previewWorld = Instance.new("WorldModel")
	previewWorld.Parent = portrait

	local activeToken: number? = nil
	local activeOffer: number? = nil
	local dismissedKey: string? = nil
	local cost = 0
	local balance = 0
	local zoom: Tween? = nil
	local stopRoll: (() -> ())? = nil

	local function setBalance(amount: number)
		balance = amount
		footer.TextColor3 = hex("ffec79")
		footer.Text = "Gold  " .. StudUI.formatNumber(amount) .. "g"
		local price = StudUI.formatNumber(cost) .. "g"
		buyText.Text = if amount >= cost then "Buy (" .. price .. ")" else "Need " .. price
		buyColor.Color = if amount >= cost then colors.green else colors.red
	end

	local function showError(reason: string, notify: (string, Color3) -> ())
		if panel.Visible then
			footer.Text = reason
			footer.TextColor3 = hex("ff8799")
		else
			notify(reason, hex("ff8799"))
		end
	end

	local function closeCard()
		if not panel.Visible then
			return
		end
		activeToken = nil
		activeOffer = nil
		if zoom then
			zoom:Cancel()
			zoom = nil
		end
		previewWorld:ClearAllChildren()
		panel.Visible = false
	end

	local function leaveCircle()
		dismissedKey = nil
		closeCard()
	end

	local function dismissCard()
		if activeToken and activeOffer then
			dismissedKey = string.format("%d:%d", activeToken, activeOffer)
		end
		closeCard()
	end

	local function clearRoll()
		if stopRoll then
			stopRoll()
			stopRoll = nil
		end
	end

	local function resize(w: number, h: number)
		if w <= 30 or h <= 24 then
			return
		end
		local short = h < 490 and w >= 500
		local width, height = if short then 664 else 430, if short then 294 else 534
		panel.Size = offset(width, height)
		stage.Size = offset(if short then 252 else 430, if short then 214 else 250)
		sealScale.Scale = if short then 214 / 250 else 1
		details.Position = if short then offset(252, 82) else offset(18, 320)
		scale.Scale = math.min(1, (w - 30) / width, (h - 24) / height)
		panel.Position =
			panelPosition(w, h, height * scale.Scale, if w >= 1030 and not short then 0.77 else 0.5)
	end

	local function inspect(token: number, offerIndex: number, heroId: string)
		if activeToken == token and activeOffer == offerIndex then
			return
		end
		if dismissedKey == string.format("%d:%d", token, offerIndex) then
			return
		end
		dismissedKey = nil
		local hero = Catalog.getById(heroId)
		if not hero then
			return
		end
		activeToken = token
		activeOffer = offerIndex
		cost = hero.buyCost

		local rarity = Catalog.rarities[hero.rarity]
		banner.Color = rarityColors[hero.rarity]
		rarityText.Text = string.upper(hero.rarity)
		rarityText.TextColor3 = Color3.new(1, 1, 1)
		glow.BackgroundColor3 = rarity.color
		glowRim.Color = rarity.color
		disk.BackgroundColor3 = ink:Lerp(rarity.color, 0.26)
		rim.Color = rarity.color
		name.Text = hero.name
		title.Text = hero.title
		odds.Text = Catalog.formatOdds(hero.odds)
		oddsColor.Color = rarityColors[hero.rarity]
		role.Text = hero.role
		roleColor.Color = roleColors[hero.role]
		setBalance(balance)

		local visual = hero.visual
		local fov = if visual.wings
				or visual.headgear == "wizardHat"
				or visual.weapon == "greatsword"
			then 42
			elseif visual.aura or visual.weapon == "spear" then 38
			else 35
		previewWorld:ClearAllChildren()
		showAvatar(previewWorld, hero)
		if zoom then
			zoom:Cancel()
		end
		camera.FieldOfView = fov + 7
		local revealZoom = TweenService:Create(
			camera,
			TweenInfo.new(0.24, Enum.EasingStyle.Quad),
			{ FieldOfView = fov }
		)
		zoom = revealZoom
		revealZoom:Play()
		panel.Visible = true
	end

	-- Play pitch-black silhouettes in-world on all active circles without moving the camera.
	local function roll(offers: { Catalog.Offer })
		leaveCircle()
		clearRoll()
		local world = Instance.new("Folder")
		world.Name = "SummonRoll"
		world.Parent = workspace
		local tracks: {
			{
				hero: Catalog.Hero,
				at: CFrame,
				tint: (Model, Catalog.RarityDef) -> (),
				figure: Model?,
				previous: Catalog.Hero?,
			}
		} =
			{}
		for i, offer in offers do
			local hero = assert(Catalog.getById(offer.heroId))
			tracks[i] = {
				hero = hero,
				at = offer.stage,
				tint = Visuals.createSummonGlow(world, offer.stage),
			}
			task.spawn(Visuals.preload, hero)
		end

		local timer: thread? = nil
		local nextBeat = os.clock()
		local function cleanup()
			if timer then
				task.cancel(timer)
				timer = nil
			end
			world:Destroy()
		end
		stopRoll = cleanup

		local function advance(step: number)
			timer = nil
			if step > #beats then
				if stopRoll == cleanup then
					stopRoll = nil
				end
				world:Destroy()
				return
			end
			for _, track in tracks do
				local pick = tease(step, track.previous, track.hero)
				track.previous = pick
				if track.figure then
					track.figure:Destroy()
				end
				local shadow = Visuals.createSilhouette(world, track.at, pick)
				track.tint(shadow, rollRarity)
				track.figure = shadow
			end
			nextBeat += beats[step]
			timer = task.delay(math.max(0, nextBeat - os.clock()), advance, step + 1)
		end
		advance(1)
	end

	-- Pressing X only closes this card; rolled heroes remain on their circles.
	exit.Activated:Connect(dismissCard)
	buy.Activated:Connect(function()
		if activeToken and activeOffer then
			request:FireServer("Buy", activeToken, activeOffer)
		end
	end)

	local function syncPending(pending: Catalog.PendingRoll?)
		if not panel.Visible then
			return
		end
		if not pending or pending.token ~= activeToken or not activeOffer then
			closeCard()
			return
		end
		local offer = pending.offers[activeOffer]
		if not offer or offer.bought then
			closeCard()
		end
	end

	return {
		panel = panel,
		resize = resize,
		roll = roll,
		inspect = inspect,
		close = closeCard,
		leaveCircle = leaveCircle,
		clearRoll = clearRoll,
		setBalance = setBalance,
		showError = showError,
		syncPending = syncPending,
	}
end

type Page = "Heroes" | "Collection"

local indigo = ColorSequence.new(hex("879dff"), hex("4252ad"))
local navy = hex("101729")
local white = hex("ffffff")
local cardWidth, cardHeight = 114, 130
local columnStep, rowStep = 126, 144
local gridWidth = 3 * columnStep + cardWidth
local reserveColumns, reserveRows = 4, 2
local reserveSize = offset(108, 112)
local reserveInset = 8
local reserveColumnStep = reserveSize.X.Offset + 14
local reserveStep = reserveSize.Y.Offset + 2 * reserveInset
local reserveViewport = reserveRows * reserveStep

local shadowTemplates: { [string]: Model } = {}
local shadows = Instance.new("Folder")
local function portrait(parent: Frame, pos: UDim2, size: UDim2, closeUp: boolean)
	local view = Instance.new("ViewportFrame")
	view.Name = "HeroPortrait"
	view.Position = pos
	view.Size = size
	view.BackgroundTransparency = 1
	view.LightDirection = Vector3.new(0.45, -1, 0.65)
	view.Parent = parent
	local camera = Instance.new("Camera")
	camera.CFrame = if closeUp
		then CFrame.lookAt(Vector3.new(3.1, 4.9, -10), Vector3.new(0.15, 3.94, 0))
		else CFrame.lookAt(Vector3.new(3.9, 4.42, -10.65), Vector3.new(0, 3, 0))
	camera.Parent = view
	view.CurrentCamera = camera
	local world = Instance.new("WorldModel")
	world.Parent = view
	local active: string? = nil
	local placeholder: Model? = nil
	local function show(hero: Catalog.Hero, locked: boolean)
		local key = hero.id .. (if locked then "_shadow" else "")
		if active == key then
			-- Reuse the placeholder while waiting, including across a service retry.
			if placeholder and placeholder.Parent == world then
				placeholder = showAvatar(world, hero, placeholder)
			end
			return
		end
		active = key
		world:ClearAllChildren()
		placeholder = nil
		if locked then
			if not shadowTemplates[key] then
				shadowTemplates[key] = Visuals.createSilhouette(shadows, CFrame.identity, hero)
			end
			shadowTemplates[key]:Clone().Parent = world
		else
			placeholder = showAvatar(world, hero)
		end
		view.Ambient = if locked then black else hex("b3b5d2")
		view.LightColor = if locked then black else hex("fff0ce")
		view.ImageColor3 = if locked then black else white
		local v = hero.visual
		local tall = v.wings or v.headgear == "wizardHat" or v.weapon == "greatsword"
		local long = v.aura or v.weapon == "spear"
		camera.FieldOfView = if closeUp
			then (if tall then 32 elseif long then 29 else 25)
			else (if tall then 41 elseif long then 37 else 33)
	end
	return show, view
end

local function chip(
	parent: Frame,
	name: string,
	pos: UDim2,
	size: UDim2,
	color: Color3,
	font: number,
	textColor: Color3?
)
	local box = frame(parent, name, pos, size, color, 6)
	stroke(box, ink, 1.5)
	local text, outline =
		label(box, "Value", "", offset(3, -1), UDim2.new(1, -6, 1, 2), font, textColor)
	outline.Thickness = if font >= 18 then 2 else 1.4
	return text, box
end

type FormationRow = Catalog.FormationRow
-- In the roster, the squad faces right. Battle and plot order stay front-first.
local laneOrder: { FormationRow } = { "Back", "Middle", "Front" }
local function rowGradient(row: FormationRow): ColorSequence
	local color = BattleConfig.formationColors[row]
	return ColorSequence.new(color:Lerp(white, 0.2), color:Lerp(black, 0.2))
end

local rowCaptions: { [FormationRow]: string } = {
	Front = "Vanguard",
	Middle = "Midline",
	Back = "Backline",
}

type Item = {
	hero: Catalog.Hero,
	entry: Catalog.Entry?,
	known: boolean,
	button: TextButton,
	glow: Frame,
	paint: (boolean, UDim2?) -> (),
	load: () -> (),
}

local function makeCard(parent: GuiObject, key: string, hero: Catalog.Hero, isIndex: boolean): Item
	local hit = Instance.new("TextButton")
	hit.Name = "HeroCard_" .. key
	hit.Text = ""
	hit.Size = if isIndex then offset(cardWidth, cardHeight) else reserveSize
	hit.BackgroundTransparency = 1
	hit.AutoButtonColor = false
	hit.Parent = parent

	local glow = frame(hit, "Selection", offset(-3, -3), UDim2.new(1, 6, 1, 6), nil, 10)
	stroke(glow, hex("ffad13"), 4).Transparency = 0.35
	local edge = frame(glow, "Gold", offset(1, 1), UDim2.new(1, -2, 1, -2), nil, 9)
	stroke(edge, hex("ffed58"), 3)
	glow.Visible = false
	local tile, gradient =
		StudUI.surface(hit, "Tile", offset(0, 0), hit.Size, rarityColors[hero.rarity])
	tile.Size = full
	local show, view = portrait(
		tile,
		if isIndex then offset(0, 16) else offset(0, 0),
		if isIndex then offset(cardWidth, 94) else UDim2.new(1, 0, 1, -18),
		true
	)
	if isIndex then
		local badge = chip(tile, "Badge", offset(6, 4), offset(102, 20), navy, 15)
		badge.Text = Catalog.formatOdds(hero.odds)
	end
	local nameplate =
		frame(tile, "Nameplate", UDim2.new(0, 2, 1, -2), UDim2.new(1, -4, 0, 24), navy, 5)
	nameplate.AnchorPoint = Vector2.new(0, 1)
	nameplate.BackgroundTransparency = 0.09
	local name, outline = label(nameplate, "Name", "", offset(2, 0), UDim2.new(1, -4, 1, 0), 17)
	name.TextWrapped = true
	outline.Thickness = 1.5
	local locked = false
	local function paint(known: boolean, deployedSize: UDim2?)
		local wrap = #hero.name > (if isIndex then 17 else 12)
		if not isIndex then
			hit.Size = deployedSize or reserveSize
			hit.AnchorPoint = if deployedSize then center else Vector2.zero
			-- A card can move between the squad and reserve without being recreated.
			local inset = if deployedSize then 2 else 4
			local plateHeight = if wrap then 32 else 24
			nameplate.Position = UDim2.new(0, inset, 1, -inset)
			nameplate.Size = UDim2.new(1, -2 * inset, 0, plateHeight)
			view.Position = offset(0, if deployedSize then 0 else 3)
			view.Size = UDim2.new(1, 0, 1, if deployedSize then -18 else -plateHeight - inset)
		end
		locked = isIndex and not known
		local color = Catalog.rarities[hero.rarity].color
		gradient.Color = if locked
			then ColorSequence.new(color:Lerp(navy, 0.32), color:Lerp(navy, 0.73))
			else rarityColors[hero.rarity]
		name.Text = if locked
			then "???"
			elseif wrap then string.gsub(hero.name, " ", "\n", 1)
			else hero.name
		name.TextColor3 = if locked then pale else white
	end
	return {
		hero = hero,
		known = false,
		button = hit,
		glow = glow,
		paint = paint,
		load = function()
			show(hero, locked)
		end,
	}
end

local function moveToRow(request: RemoteEvent, entry: Catalog.Entry, row: FormationRow)
	if entry.row ~= row then
		request:FireServer(if entry.slotIndex then "SetRow" else "Deploy", entry.uid, row)
	end
end

type LibraryLayout = "side" | "stacked" | "wide"

local function makeInspector(panel: Frame, isIndex: boolean, request: RemoteEvent)
	local box = frame(panel, "Inspector", offset(0, 0), offset(264, 440), navy, 10)
	box.BackgroundTransparency = 0.08
	local border = stroke(box, pale, 2)
	local welcome = label(
		box,
		"Welcome",
		"Summon & buy a hero at the Rune Stone to start your guild!",
		UDim2.fromScale(0.5, 0.5),
		UDim2.new(1, -36, 0, 132),
		25,
		pale
	)
	welcome.TextWrapped = true
	welcome.AnchorPoint = center
	local stage = frame(box, "Stage", offset(0, 0), offset(264, 216))
	local disk = frame(stage, "Seal", offset(132, 104), offset(172, 172), white, 86)
	disk.AnchorPoint = center
	local tint = StudUI.gradient(disk, colors.silver)
	local rim = stroke(disk, pale, 3)
	local inner = frame(disk, "InnerRing", offset(8, 8), UDim2.new(1, -16, 1, -16), nil, 78)
	stroke(inner, pale, 1.5).Transparency = 0.45
	for i = 1, 8 do
		local angle = i * math.pi / 4
		local jewel = diamond(
			disk,
			UDim2.fromScale(0.5 + math.cos(angle) * 0.5, 0.5 + math.sin(angle) * 0.5),
			if i % 2 == 0 then 11 else 7,
			hex("fff5b6")
		)
		stroke(jewel, ink, 1.5)
	end
	local show = portrait(stage, offset(0, 0), offset(264, 198), false)
	local rarity, rarityTint =
		pill(stage, "Rarity", offset(62, 182), offset(140, 30), colors.silver)

	local stageScale = Instance.new("UIScale")
	stageScale.Parent = stage
	local detailHeight = if isIndex then 224 else 266
	local details = frame(box, "Details", offset(0, 216), offset(264, detailHeight))
	local name = label(details, "HeroName", "", offset(7, 0), offset(250, 34), 28)
	local title = label(details, "Title", "", offset(9, 33), offset(246, 22), 18, pale)
	local odds = chip(
		details,
		"Odds",
		offset(10, if isIndex then 70 else 62),
		offset(118, if isIndex then 32 else 28),
		hex("634018"),
		19,
		hex("fff189")
	)
	local role, roleTint = pill(
		details,
		"Role",
		if isIndex then offset(163, 166) else offset(136, 62),
		if isIndex then offset(91, 34) else offset(118, 28),
		colors.blue
	)
	-- The roster's inspector can run horizontally under both panes on wide phones.
	local stats = if isIndex
		then details
		else frame(details, "Stats", offset(0, 99), offset(264, 67))
	local statY = if isIndex then 116 else 0
	local power = chip(stats, "PWR", offset(10, statY), offset(76, 34), hex("793cbd"), 18)
	local attack = chip(stats, "ATK", offset(94, statY), offset(76, 34), hex("be3653"), 18)
	local hp = chip(stats, "HP", offset(178, statY), offset(76, 34), hex("178959"), 18)
	local status, statusBox = chip(
		stats,
		"Status",
		offset(10, if isIndex then 166 else 41),
		offset(if isIndex then 145 else 244, if isIndex then 34 else 26),
		navy,
		17
	)
	local dropRate: TextLabel?
	local actions = if isIndex
		then nil
		else frame(details, "Actions", offset(0, 175), offset(264, 83))
	local store: TextButton?
	local reserveTip: TextLabel?
	local rowRims: { [FormationRow]: UIStroke } = {}
	local selected: Catalog.Entry?
	if not actions then
		dropRate = chip(details, "Percentage", offset(136, 70), offset(118, 32), hex("454581"), 19)
	else
		for i, row: FormationRow in laneOrder do
			local move = button(
				actions,
				"Deploy" .. row .. "Button",
				if row == "Middle" then "Mid" else row,
				offset(10 + (i - 1) * 84, 0),
				offset(76, 38),
				rowGradient(row),
				21
			)
			local active = frame(move, "Active", offset(2, 2), UDim2.new(1, -4, 1, -4), nil, 7)
			rowRims[row] = stroke(active, gold, 3.5)
			move.Activated:Connect(function()
				if selected then
					moveToRow(request, selected, row)
				end
			end)
		end
		local move = button(
			actions,
			"StoreHeroButton",
			"Store Hero",
			offset(10, 46),
			offset(244, 37),
			colors.ember,
			23
		)
		store = move
		move.Activated:Connect(function()
			if selected and selected.slotIndex then
				request:FireServer("Store", selected.uid)
			end
		end)
		local tip = label(actions, "ReserveTip", "", offset(10, 46), offset(244, 36), 17, pale)
		tip.TextWrapped = true
		reserveTip = tip
	end

	local function inspect(
		hero: Catalog.Hero?,
		known: boolean,
		entry: Catalog.Entry?,
		fullSquad: boolean
	)
		selected = entry
		welcome.Visible = hero == nil
		stage.Visible = hero ~= nil
		details.Visible = hero ~= nil
		if not hero then
			border.Color = hex("435678")
			return
		end
		local locked = isIndex and not known
		local tier = Catalog.rarities[hero.rarity]
		show(hero, locked)
		border.Color = tier.color
		rim.Color = tier.accent
		tint.Color = if locked
			then ColorSequence.new(tier.color, tier.color:Lerp(navy, 0.38))
			else ColorSequence.new(tier.color:Lerp(navy, 0.18), tier.color:Lerp(navy, 0.77))
		rarity.Text = string.upper(hero.rarity)
		rarityTint.Color = rarityColors[hero.rarity]
		name.Text = if locked then "???" else hero.name
		title.Text = if locked then "Recruit to reveal this hero" else hero.title
		odds.Text = Catalog.formatOdds(hero.odds)
		role.Text = if locked then "???" else hero.role
		roleTint.Color = if locked then colors.silver else roleColors[hero.role]
		power.Text = "PWR " .. (if locked then "???" else tostring(hero.power))
		attack.Text = "ATK " .. (if locked then "???" else tostring(hero.attack))
		hp.Text = "HP " .. (if locked then "???" else tostring(hero.hp))
		if entry and store and reserveTip then
			local row = entry.row
			status.Text = if row then "DEPLOYED • " .. row else "STORED IN RESERVE"
			statusBox.BackgroundColor3 = if row then hex("087353") else hex("44569d")
			for target, outline in rowRims do
				outline.Enabled = target == row
			end
			store.Visible = row ~= nil
			reserveTip.Visible = row == nil
			reserveTip.Text = if fullSquad
				then "Drag onto a squad hero to swap"
				else "Choose a row to deploy"
		elseif dropRate then
			status.Text = if known then "Recruited" else "Undiscovered"
			statusBox.BackgroundColor3 = if known then hex("087353") else hex("435678")
			dropRate.Text = string.format("%.4f%%", Catalog.probability(hero) * 100)
		end
	end

	local function resize(layout: LibraryLayout, wellSize: UDim2)
		local wide = layout == "wide"
		local wellHeight = wellSize.Y.Offset
		local gap = if layout == "side"
			then math.floor((wellHeight - 216 - detailHeight) / 5)
			else 0
		stageScale.Scale = if wide then 0.66 else 1
		details.Size = if wide then offset(836, 90) else offset(264, detailHeight)
		if actions then
			stats.Position = if wide then offset(284, 12) else offset(0, 99 + gap)
			actions.Position = if wide then offset(568, 4) else offset(0, 175 + 2 * gap)
		end
		if layout == "side" then
			box.Position = offset(540, 84)
			box.Size = offset(264, wellHeight)
			stage.Position = offset(0, gap)
			details.Position = offset(0, 216 + 2 * gap)
		else
			box.Position = offset(16, 84 + wellHeight + 16)
			box.Size = offset(wellSize.X.Offset - 2, if wide then 150 else detailHeight + 16)
			stage.Position = if wide then offset(4, 4) else offset(-4, if isIndex then 12 else 33)
			details.Position = if wide then offset(194, 30) else offset(248, 8)
		end
		return box.Size.Y.Offset
	end
	return inspect, resize
end

local function byRarity(a: Catalog.Entry, b: Catalog.Entry): boolean
	local first = assert(Catalog.getById(a.heroId))
	local second = assert(Catalog.getById(b.heroId))
	if first.rarity ~= second.rarity then
		return (table.find(Catalog.orderedRarities, first.rarity) :: number)
			> table.find(Catalog.orderedRarities, second.rarity) :: number
	end
	return a.uid < b.uid
end

local function cardPosition(slot: number, y: number): UDim2
	return offset(8 + (slot - 1) % 4 * columnStep, y + math.floor((slot - 1) / 4) * rowStep)
end

type DropZone = {
	box: Frame,
	border: UIStroke,
	row: FormationRow?,
	caption: TextLabel,
	hint: TextLabel,
}

-- All card centers are relative to the open stage below the header. The roster
-- scales as a unit, so the same gaps protect the selection rim on small screens.
local laneWidth, laneHeight, laneGap = 160, 268, 12
local headerHeight = 48
local function lanePoint(x: number, y: number): UDim2
	return UDim2.new(0.5, x, 0, (laneHeight + headerHeight) / 2 + y)
end

local formations = {
	{ width = laneWidth, size = offset(108, 90), centers = { lanePoint(0, 0) } },
	{
		width = laneWidth,
		size = offset(108, 90),
		centers = { lanePoint(0, -52), lanePoint(0, 52) },
	},
	{
		width = 212,
		size = offset(90, 86),
		centers = { lanePoint(-51, -51), lanePoint(51, 0), lanePoint(-51, 51) },
	},
	{
		width = 212,
		size = offset(90, 80),
		centers = { lanePoint(-51, -56), lanePoint(51, -38), lanePoint(-51, 38), lanePoint(51, 56) },
	},
	{
		width = 296,
		size = offset(84, 90),
		centers = {
			lanePoint(-48, -52),
			lanePoint(48, -52),
			lanePoint(-96, 52),
			lanePoint(0, 52),
			lanePoint(96, 52),
		},
	},
}

local laneTop = 25
local reserveTop = laneTop + laneHeight + 12
local reserveBodyTop = 56
local reserveHeight = reserveBodyTop + reserveViewport + 4
local rosterGrid = offset(514, reserveTop + reserveHeight + 5)
local wideGrid = offset(1044, reserveHeight + 10)
local function makeFormation(well: Frame, scroll: ScrollingFrame)
	local zones: { [string]: DropZone } = {}
	local lanes = frame(well, "Formation", offset(0, 0), offset(514, laneTop + laneHeight))
	local caption, outline = label(
		lanes,
		"Instruction",
		"Drag heroes between sections or onto a hero to swap",
		offset(0, 0),
		offset(514, 23),
		17,
		pale
	)
	outline.Thickness = 1.5
	caption.TextTransparency = 0.08
	for i, row: FormationRow in laneOrder do
		local accent = BattleConfig.formationColors[row]
		local box = frame(lanes, row .. "DropZone", offset(0, 0), offset(0, laneHeight), white, 10)
		StudUI.gradient(box, ColorSequence.new(navy:Lerp(accent, 0.24), navy:Lerp(accent, 0.08)))
		local border = stroke(box, gold, 3)
		border.Enabled = false
		if i > 1 then
			local arrow =
				label(box, "Forward", "»", offset(-laneGap / 2, 24), offset(20, 30), 25, pale)
			arrow.AnchorPoint = center
			arrow.TextTransparency = 0.2
		end
		local bar = StudUI.surface(
			box,
			"Header",
			offset(6, 4),
			offset(formations[5].width - 12, 44),
			rowGradient(row)
		)
		bar.Size = UDim2.new(1, -12, 0, 44)
		label(bar, "Heading", string.upper(row), offset(3, 0), UDim2.new(1, -6, 0, 23), 22)
		local count, rim = label(bar, "Count", "", offset(3, 21), UDim2.new(1, -6, 0, 19), 15)
		rim.Thickness = 1.5
		local hint = label(
			box,
			"Hint",
			"Drop hero here",
			lanePoint(0, 0),
			UDim2.new(1, -12, 0, 42),
			17,
			pale
		)
		hint.AnchorPoint = center
		hint.TextWrapped = true
		hint.TextTransparency = 0.23
		zones[row] = { box = box, row = row, border = border, caption = count, hint = hint }
	end
	local divider = frame(well, "Divider", offset(0, 0), offset(0, 0), hex("495b7b"))
	local box =
		frame(well, "StoredDropZone", UDim2.new(1, -5, 1, -5), offset(504, reserveHeight), navy, 9)
	box.AnchorPoint = Vector2.one
	local border = stroke(box, gold, 3)
	border.Enabled = false
	local bar = StudUI.surface(box, "Header", offset(3, 3), offset(498, 48), indigo)
	local heading = label(bar, "Heading", "", offset(14, -2), offset(235, 48), 23)
	heading.TextXAlignment = Enum.TextXAlignment.Left
	local dragHint, rim = label(bar, "Caption", "", offset(249, -2), offset(235, 48), 18, pale)
	dragHint.TextXAlignment = Enum.TextXAlignment.Right
	rim.Thickness = 1.7
	local hint = label(
		box,
		"Hint",
		"Drag a squad hero here to store",
		offset(9, reserveBodyTop),
		offset(486, reserveViewport),
		18,
		pale
	)
	zones.Stored = { box = box, border = border, caption = heading, hint = hint }
	scroll.Parent = box
	scroll.Position = offset(2, reserveBodyTop)
	scroll.Size = offset(496, reserveViewport)
	scroll.ScrollBarThickness = 6

	local function resize(wide: boolean)
		well.Size = if wide then wideGrid else rosterGrid
		lanes.Position =
			offset(0, if wide then math.floor((wideGrid.Y.Offset - lanes.Size.Y.Offset) / 2) else 0)
		divider.Position = if wide then offset(521, 8) else offset(8, reserveTop - 6)
		divider.Size = if wide then offset(2, wideGrid.Y.Offset - 16) else offset(498, 2)
	end
	return { zones = zones, lanes = lanes, dragHint = dragHint, resize = resize }
end

local function contains(box: GuiObject, point: Vector2): boolean
	local delta = point - box.AbsolutePosition
	local size = box.AbsoluteSize
	return delta.X >= 0 and delta.Y >= 0 and delta.X < size.X and delta.Y < size.Y
end

type Drag = {
	item: Item,
	input: InputObject,
	start: Vector2,
	scrollUntil: number?,
	ghost: Frame?,
	dim: Frame?,
}

local function pointer(input: InputObject): Vector2
	-- InputObject.Position and AbsolutePosition both use CoreUISafeInsets.
	return Vector2.new(input.Position.X, input.Position.Y)
end

local function makeDrag(
	panel: Frame,
	scale: UIScale,
	scroll: ScrollingFrame,
	zones: { [string]: DropZone },
	cards: { [string]: Item },
	choose: (Item?) -> (),
	request: RemoteEvent
)
	local active: Drag?
	local swap = frame(panel, "SwapTarget", offset(0, 0), offset(0, 0), nil, 9)
	swap.ZIndex = 90
	swap.Visible = false
	stroke(swap, gold, 3)
	local swapText =
		chip(swap, "Action", UDim2.new(0.5, -31, 0.5, -15), offset(62, 30), hex("7b410e"), 18, gold)
	swapText.Text = "SWAP"
	local function clear()
		local drag = active
		active = nil
		if drag then
			if drag.ghost then
				drag.ghost:Destroy()
			end
			if drag.dim then
				drag.dim:Destroy()
			end
			scroll.ScrollingEnabled = true
		end
		swap.Visible = false
		for _, zone in zones do
			zone.border.Enabled = false
		end
	end

	local function hitTest(point: Vector2, source: Item): (DropZone?, Item?)
		local over: DropZone?
		for _, zone in zones do
			local inside = contains(zone.box, point)
			zone.border.Enabled = inside
			if inside then
				over = zone
			end
		end
		if over and over.row then
			for _, item in cards do
				if
					item ~= source
					and item.button.Parent == over.box
					and contains(item.button, point)
				then
					return over, item
				end
			end
		end
		return over, nil
	end

	local dragZoom = 1.06
	local function follow(drag: Drag, point: Vector2)
		if not drag.ghost then
			local delta = point - drag.start
			if delta.Magnitude < 8 then
				return
			end
			-- A quick vertical swipe scrolls stored cards. Hold or drag sideways to move one.
			if
				drag.scrollUntil
				and os.clock() < drag.scrollUntil
				and math.abs(delta.Y) > math.abs(delta.X)
			then
				active = nil
				return
			end
			scroll.ScrollingEnabled = false
			local hit = drag.item.button
			local ghost = frame(panel, "DragGhost", offset(0, 0), hit.Size, nil, 9)
			ghost.ZIndex = 100
			ghost.AnchorPoint = center
			local zoom = Instance.new("UIScale")
			zoom.Scale = dragZoom
			zoom.Parent = ghost
			local tile = hit:FindFirstChild("Tile") :: Frame
			tile:Clone().Parent = ghost
			local glow = frame(ghost, "Glow", offset(-2, -2), UDim2.new(1, 4, 1, 4), nil, 9)
			stroke(glow, gold, 4)
			drag.ghost = ghost
			local dim = frame(hit, "Dragging", offset(0, 0), full, navy, 8)
			dim.BackgroundTransparency = 0.32
			drag.dim = dim
		end
		local localPoint = (point - panel.AbsolutePosition) / scale.Scale
		-- Lift the card clear of the pointer so the exact swap target stays visible.
		local ghost = assert(drag.ghost, "Missing drag preview ghost")
		local lift = localPoint.Y - 24
		local _, target = hitTest(point, drag.item)
		swap.Visible = target ~= nil
		if target then
			local pos = (target.button.AbsolutePosition - panel.AbsolutePosition) / scale.Scale
			swap.Position = offset(pos.X - 2, pos.Y - 2)
			swap.Size = target.button.Size + offset(4, 4)
			lift = math.min(lift, pos.Y - 9)
		end
		ghost.Position = offset(localPoint.X, lift - ghost.Size.Y.Offset * dragZoom / 2)
	end

	local function bind(item: Item)
		item.button.InputBegan:Connect(function(input: InputObject)
			local kind = input.UserInputType
			if
				active
				or (kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch)
			then
				return
			end
			local point = pointer(input)
			if item.button.Parent == scroll and not contains(scroll, point) then
				return
			end
			local canSwipe = kind == Enum.UserInputType.Touch
				and item.button.Parent == scroll
				and scroll.CanvasSize.Y.Offset > scroll.Size.Y.Offset
			active = {
				item = item,
				input = input,
				start = point,
				scrollUntil = if canSwipe then os.clock() + 0.18 else nil,
			}
			scroll.ScrollingEnabled = canSwipe
		end)
	end

	UserInputService.InputChanged:Connect(function(input: InputObject)
		local drag = active
		if
			drag
			and (
				input == drag.input
				or (
					drag.input.UserInputType == Enum.UserInputType.MouseButton1
					and input.UserInputType == Enum.UserInputType.MouseMovement
				)
			)
		then
			follow(drag, pointer(input))
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local drag = active
		if
			not drag
			or (
				input ~= drag.input
				and not (
					input.UserInputType == Enum.UserInputType.MouseButton1
					and drag.input.UserInputType == Enum.UserInputType.MouseButton1
				)
			)
		then
			return
		end
		if input.UserInputState == Enum.UserInputState.Cancel or not panel.Visible then
			clear()
			return
		end
		local point = pointer(input)
		local item, entry = drag.item, drag.item.entry
		local dragged = drag.ghost ~= nil or (point - drag.start).Magnitude >= 8
		local zone, target = hitTest(point, item)
		clear()
		if not dragged then
			choose(item)
		elseif zone and entry then
			choose(item)
			if target and target.entry then
				request:FireServer("Swap", entry.uid, target.entry.uid)
			elseif zone.row then
				moveToRow(request, entry, zone.row)
			elseif entry.slotIndex then
				request:FireServer("Store", entry.uid)
			end
		end
	end)
	if UserInputService.WindowFocusReleased then
		UserInputService.WindowFocusReleased:Connect(clear)
	end
	return bind, clear
end

local function makeSection(scroll: ScrollingFrame, title: string, color: ColorSequence)
	local bar = StudUI.surface(scroll, title, offset(0, 0), offset(gridWidth, 40), color)
	stroke(diamond(bar, offset(19, 18), 13, white), ink, 2)
	local heading = label(bar, "Heading", string.upper(title), offset(36, -2), offset(216, 40), 23)
	heading.TextXAlignment = Enum.TextXAlignment.Left
	local caption = label(bar, "Caption", "", offset(253, -2), offset(226, 40), 17)
	caption.TextXAlignment = Enum.TextXAlignment.Right
	return function(y: number, detail: string)
		bar.Position = offset(8, y)
		caption.Text = detail
	end
end

local function makeLibrary(parent: Frame, isIndex: boolean, request: RemoteEvent)
	local gridSize = if isIndex then offset(514, 440) else rosterGrid
	local panelHeight = 84 + gridSize.Y.Offset + 16
	local wideWidth = wideGrid.X.Offset + 28
	local panel, scale =
		StudUI.panel(parent, if isIndex then "Index" else "Roster", offset(820, panelHeight))
	local heading, banner, close, bar = header(
		panel,
		if isIndex then 820 else wideWidth,
		if isIndex then "Hero Index" else "Guild Heroes",
		if isIndex then "CloseIndexButton" else "CloseRosterButton"
	)
	banner.Color = if isIndex then colors.purple else colors.blue
	heading.TextXAlignment = Enum.TextXAlignment.Left
	local toolbar = frame(bar, "Toolbar", UDim2.new(1, -402, 0, 11), offset(328, 46))
	toolbar.Visible = not isIndex
	local counts: TextLabel?
	if not isIndex then
		counts = chip(toolbar, "Counts", offset(0, 3), UDim2.new(1, 0, 0, 38), hex("163967"), 23)
	end
	local well = frame(panel, "Grid", offset(14, 84), gridSize, hex("090f1e"), 9)
	well.BackgroundTransparency = 0.31
	stroke(well, ink, 2)
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Cards"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 5
	scroll.ScrollBarImageColor3 = gold
	scroll.Position = offset(3, 4)
	scroll.Size = offset(508, 432)
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ClipsDescendants = true
	scroll.Parent = well

	local inspect, resizeInspector = makeInspector(panel, isIndex, request)
	local sections = {}
	local formation = if isIndex then nil else makeFormation(well, scroll)
	if isIndex then
		for i, rarity: Catalog.Rarity in Catalog.orderedRarities do
			sections[i] = makeSection(scroll, rarity, rarityColors[rarity])
		end
	end

	local cards: { [string]: Item } = {}
	local selected: Item?
	local fullSquad = false
	local function choose(item: Item?)
		if selected then
			selected.glow.Visible = false
		end
		selected = item
		if item then
			item.glow.Visible = true
			inspect(item.hero, item.known, item.entry, fullSquad)
		else
			inspect(nil, false, nil, false)
		end
	end

	local bindDrag: ((Item) -> ())?
	local cancelDrag: (() -> ())?
	if formation then
		bindDrag, cancelDrag =
			makeDrag(panel, scale, scroll, formation.zones, cards, choose, request)
	end

	-- Only materialize portraits on screen and one row ahead of the scroll.
	local function loadVisible()
		local top = scroll.CanvasPosition.Y / scale.Scale
		local step = if isIndex then rowStep else reserveStep
		for _, item in cards do
			local y = item.button.Position.Y.Offset
			if
				item.button.Parent ~= scroll
				or (y + step >= top - step and y <= top + scroll.Size.Y.Offset + step)
			then
				item.load()
			end
		end
	end
	scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(loadVisible)

	local function resize(w: number, h: number)
		local stacked = w < h and w < 790
		if cancelDrag then
			cancelDrag()
		end
		local availableWidth, availableHeight = w - 24, h - 24
		local x = 0.5
		local layout: LibraryLayout = if stacked then "stacked" else "side"
		if formation and UserInputService.PreferredInput == Enum.PreferredInput.Touch then
			if h > w then
				-- panelPosition lifts the inspector clear of the thumbstick.
				availableHeight = math.max(1, h * 0.92 - 128 - 12)
			else
				-- Fit between the thumbstick and jump button. Use two panes only
				-- when the extra width actually increases the size of the cards.
				local left, right = w * 0.06 + 126, if h <= 500 then 111 else 186
				availableWidth = math.max(1, w - left - right)
				x += (left - right) / (2 * w)
				if availableWidth / wideWidth > availableHeight / panelHeight then
					layout = "wide"
				end
			end
		end
		if formation then
			formation.resize(layout == "wide")
		end
		local inspectorHeight = resizeInspector(layout, well.Size)
		local width = if stacked then 544 elseif layout == "wide" then wideWidth else 820
		local height = 84
			+ well.Size.Y.Offset
			+ 16
			+ (if layout == "side" then 0 else inspectorHeight + 16)
		panel.Size = offset(width, height)
		local top = scroll.CanvasPosition.Y / scale.Scale
		scale.Scale = math.min(1, availableWidth / width, availableHeight / height)
		panel.Position = panelPosition(w, h, height * scale.Scale, x)
		scroll.CanvasPosition = Vector2.new(0, top * scale.Scale)
		heading.Size = offset(
			if isIndex then (if stacked then 390 else 660) elseif stacked then 184 else 336,
			66
		)
		toolbar.Position = UDim2.new(1, if stacked then -277 else -402, 0, 11)
		toolbar.Size = offset(if stacked then 203 else 328, 46)
		loadVisible()
	end

	local function render(
		count: string,
		entries: { Catalog.Entry },
		discovered: { [string]: boolean },
		reset: boolean
	)
		if cancelDrag then
			cancelDrag()
		end
		if reset then
			choose(nil)
		end
		local previous = selected
		local oldSlot = if previous and previous.entry then previous.entry.slotIndex else nil
		local first: Item?
		local firstKnown: Item?
		local present: { [string]: boolean } = {}
		local function place(
			hero: Catalog.Hero,
			entry: Catalog.Entry?,
			host: GuiObject,
			pos: UDim2,
			deployedSize: UDim2?
		)
			local key = if entry then entry.uid else hero.id
			present[key] = true
			if not cards[key] then
				local item = makeCard(host, key, hero, isIndex)
				cards[key] = item
				if bindDrag then
					bindDrag(item)
				end
				item.button.Activated:Connect(function(input)
					-- Pointer gestures are resolved exactly once by InputEnded.
					if
						isIndex
						or not input
						or (
							input.UserInputType ~= Enum.UserInputType.MouseButton1
							and input.UserInputType ~= Enum.UserInputType.Touch
						)
					then
						choose(item)
					end
				end)
			end
			local item = cards[key]
			item.entry = entry
			item.known = entry ~= nil or discovered[hero.id] == true
			item.button.Parent = host
			item.button.Position = pos
			item.paint(item.known, deployedSize)
			first = first or item
			if item.known then
				firstKnown = firstKnown or item
			end
		end

		local height = 0
		if isIndex then
			heading.Text = "Hero Index (" .. count .. ")"
			local y = 6
			for i, rarity: Catalog.Rarity in Catalog.orderedRarities do
				local pool = Catalog.getByRarity(rarity)
				local found = 0
				for j, hero in pool do
					if discovered[hero.id] then
						found += 1
					end
					place(hero, nil, scroll, cardPosition(j, y + 54))
				end
				sections[i](y, string.format("%d / %d discovered", found, #pool))
				y += 54 + math.ceil(#pool / 4) * rowStep - 14 + 32
			end
			height = y - 32 + 8
		elseif counts and formation then
			local zones = formation.zones
			local rows = BattleConfig.formationByRow(entries)
			-- At most one section can have three or more of the five heroes.
			-- Borrow equal space from its neighbors for the larger clusters.
			local spareWidth = laneWidth
			for _, members in rows do
				if #members >= 3 then
					spareWidth = (3 * laneWidth - formations[#members].width) / 2
					break
				end
			end
			-- Render from the right to keep the first Front hero selected on open.
			local right = formation.lanes.Size.X.Offset - 5
			for _, row: FormationRow in Catalog.formationRows do
				local members = rows[row]
				local zone = zones[row]
				local cluster = formations[#members]
				local width = if #members >= 3 then cluster.width else spareWidth
				zone.box.Position = offset(right - width, laneTop)
				zone.box.Size = offset(width, laneHeight)
				right -= width + laneGap
				zone.caption.Text = rowCaptions[row] .. " • " .. #members
				zone.hint.Visible = #members == 0
				for i, entry in members do
					place(
						assert(Catalog.getById(entry.heroId)),
						entry,
						zone.box,
						cluster.centers[i],
						cluster.size
					)
				end
			end
			local reserve: { Catalog.Entry } = {}
			for _, entry in entries do
				if not entry.slotIndex then
					table.insert(reserve, entry)
				end
			end
			fullSquad = #entries - #reserve >= Catalog.gridSlots
			counts.Text = string.format("Squad %s   •   Stored %d", count, #reserve)
			zones.Stored.caption.Text = "STORED • " .. #reserve
			zones.Stored.hint.Visible = #reserve == 0
			formation.dragHint.Text = if #reserve == 0
				then ""
				elseif fullSquad then "Drag to swap"
				else "Drag to deploy"
			table.sort(reserve, byRarity)
			for i, entry in reserve do
				local column = (i - 1) % reserveColumns
				local row = math.floor((i - 1) / reserveColumns)
				local pos = offset(
					reserveInset + column * reserveColumnStep,
					reserveInset + row * reserveStep
				)
				place(assert(Catalog.getById(entry.heroId)), entry, scroll, pos)
			end
			height = math.ceil(#reserve / reserveColumns) * reserveStep
		end

		for key, item in cards do
			if not present[key] then
				if selected == item then
					choose(nil)
				end
				item.button:Destroy()
				cards[key] = nil
			end
		end
		local current = selected or firstKnown or first
		choose(current)
		scroll.CanvasSize = offset(0, height)
		local top = if reset then 0 else scroll.CanvasPosition.Y / scale.Scale
		if current and current.button.Parent == scroll then
			local y = current.button.Position.Y.Offset
			if isIndex and reset and y + cardHeight > scroll.Size.Y.Offset then
				top = y - 60
			elseif not isIndex and oldSlot then
				top = y - reserveInset
			end
		end
		top = math.clamp(top, 0, math.max(0, height - scroll.Size.Y.Offset))
		scroll.CanvasPosition = Vector2.new(0, top * scale.Scale)
		loadVisible()
	end
	return {
		panel = panel,
		resize = resize,
		render = render,
		close = close,
		cancelDrag = cancelDrag,
		lanes = if formation then formation.lanes else nil,
	}
end

function SummonUI.start(player: Player, zoneGui: ScreenGui)
	local request = ReplicatedStorage:WaitForChild("SummonRequest") :: RemoteEvent
	local result = ReplicatedStorage:WaitForChild("SummonResult") :: RemoteEvent
	local sync = ReplicatedStorage:WaitForChild("HeroSync") :: RemoteEvent
	local gui = Instance.new("ScreenGui")
	gui.Name = "Summoning"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = player:WaitForChild("PlayerGui")
	local wallet, walletScale, setWalletTarget, stepWallet = makeWallet(gui)
	local dock = makeDock(gui, wallet, walletScale)
	local shade = frame(gui, "Overlay", offset(0, 0), full, hex("080b1c"))
	shade.Active = true
	local roster = makeLibrary(shade, false, request)
	local index = makeLibrary(shade, true, request)
	local toast = frame(gui, "Toast", UDim2.new(0.5, 0, 0, 16), offset(440, 44), navy, 7)
	local alert, alertOutline = label(toast, "Message", "", offset(0, 0), full, 32)
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.ZIndex = 3
	toast.Visible = false
	local toastId = 0
	local entries: { Catalog.Entry } = {}
	local discovered: { [string]: boolean } = {}
	local page: Page = "Collection"

	local function positionToast()
		-- Replace the drag hint briefly, keeping the title, count and controls readable.
		if roster.panel.Visible and roster.lanes then
			toast.Parent = roster.panel
			toast.Position = offset(271, 84 + roster.lanes.Position.Y.Offset)
			toast.Size = offset(514, 23)
			toast.BackgroundTransparency = 0
			alertOutline.Thickness = 1.7
		else
			toast.Parent = gui
			toast.BackgroundTransparency = 1
			alertOutline.Thickness = 3.5
			local short = shade.Visible and gui.AbsoluteSize.Y < 490
			local top = if short then 0 else 16
			local width = gui.AbsoluteSize.X - 24
			if not shade.Visible then
				local admin = zoneGui:FindFirstChild("AdminButton") :: TextButton?
				-- Follow BattleActions below the top row on narrow screens.
				if gui.AbsoluteSize.X < 580 then
					top = if admin and admin.Visible then 136 else 74
					-- Leave room for the rune prompt just below Admin in portrait.
					if admin and admin.Visible and gui.AbsoluteSize.Y > gui.AbsoluteSize.X then
						top += 44
					end
				elseif admin and admin.Visible then
					width = gui.AbsoluteSize.X - 320
				end
			end
			toast.Position = UDim2.new(0.5, 0, 0, top)
			toast.Size = offset(math.min(width, 440), if short then 24 else 44)
		end
	end

	local function notify(text: string, color: Color3)
		toastId += 1
		local id = toastId
		alert.TextColor3 = color
		positionToast()
		alert.Text = text
		toast.Visible = true
		task.delay(2, function()
			if toastId == id then
				toast.Visible = false
			end
		end)
	end

	local reveal = makeReveal(gui, request)
	local enterRadius, exitRadius = 7.4, 8.4
	local anchors: { [BasePart]: { token: number, index: number, heroId: string } } = {}
	local nearby: BasePart? = nil
	local pendingRoll: Catalog.PendingRoll? = nil
	local function trackAnchor(instance: Instance)
		if
			not instance:IsA("BasePart")
			or instance:GetAttribute("OwnerUserId") ~= player.UserId
		then
			return
		end
		local token = instance:GetAttribute("RollToken")
		local offerIndex = instance:GetAttribute("OfferIndex")
		local heroId = instance:GetAttribute("HeroId")
		if
			type(token) == "number"
			and type(offerIndex) == "number"
			and type(heroId) == "string"
		then
			anchors[instance] = { token = token, index = offerIndex, heroId = heroId }
		end
	end

	CollectionService:GetInstanceAddedSignal("SummonCircleOffer"):Connect(trackAnchor)
	CollectionService:GetInstanceRemovedSignal("SummonCircleOffer"):Connect(function(instance)
		anchors[instance] = nil
	end)
	for _, instance in CollectionService:GetTagged("SummonCircleOffer") do
		trackAnchor(instance)
	end

	local elapsed = 0
	RunService.Heartbeat:Connect(function(dt)
		stepWallet(dt)
		elapsed += dt
		if elapsed < 0.07 then
			return
		end
		elapsed = 0
		local pending = pendingRoll
		if not pending then
			nearby = nil
			reveal.leaveCircle()
			return
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not gui.Enabled or shade.Visible or not root or not root:IsA("BasePart") then
			reveal.close()
			return
		end

		-- Keep the wider exit radius even when X has hidden the current card.
		local nearest: BasePart? = nil
		local bestDistance = math.huge
		for anchor, marker in anchors do
			-- A snapshot can arrive before a purchased or rerolled anchor disappears.
			local offer = pending.offers[marker.index]
			if marker.token ~= pending.token or not offer or offer.bought then
				continue
			end
			local delta = root.Position - anchor.Position
			local distance = Vector3.new(delta.X, 0, delta.Z).Magnitude
			local radius = if anchor == nearby then exitRadius else enterRadius
			if math.abs(delta.Y) < 10 and distance <= radius and distance < bestDistance then
				nearest = anchor
				bestDistance = distance
			end
		end
		nearby = nearest
		if not nearest then
			reveal.leaveCircle()
			return
		end

		local marker = anchors[nearest]
		reveal.inspect(marker.token, marker.index, marker.heroId)
	end)

	local function positionPrompt(instance: Instance)
		if instance:IsA("ProximityPrompt") then
			local visible = gui.Enabled and not shade.Visible
			local viewport = gui.AbsoluteSize
			instance.Enabled = visible
			instance.UIOffset = if viewport.Y < 560 and viewport.X >= 560
				then Vector2.new(168, 0)
				else Vector2.new(0, -math.min(168, math.round(viewport.Y * 0.21)))
		end
	end
	local function refreshPrompts()
		for _, prompt in CollectionService:GetTagged("SummonPrompt") do
			positionPrompt(prompt)
		end
	end
	CollectionService:GetInstanceAddedSignal("SummonPrompt"):Connect(positionPrompt)
	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not gui.Enabled then
			reveal.close()
			if roster.cancelDrag then
				roster.cancelDrag()
			end
		end
		refreshPrompts()
	end)

	local hide: () -> ()
	local function modal(panel: Frame?)
		if roster.cancelDrag then
			roster.cancelDrag()
		end
		shade.Visible = panel ~= nil
		zoneGui.Enabled = panel == nil
		wallet.Visible = panel == nil
		dock.panel.Visible = panel == nil
		if panel ~= nil then
			reveal.close()
		end
		shade.BackgroundColor3 = hex("080b1c")
		shade.BackgroundTransparency = 0.76
		roster.panel.Visible = panel == roster.panel
		index.panel.Visible = panel == index.panel
		toast.Visible = false
		refreshPrompts()
	end

	hide = function()
		modal(nil)
	end
	local function resize()
		local w, h = gui.AbsoluteSize.X, gui.AbsoluteSize.Y
		if w <= 30 or h <= 24 then
			return
		end
		refreshPrompts()
		dock.resize(w, h)
		reveal.resize(w, h)
		roster.resize(w, h)
		index.resize(w, h)
		if toast.Visible then
			positionToast()
		end
	end

	local function setBalance(amount: number)
		reveal.setBalance(amount)
		setWalletTarget(amount)
	end

	local function updateCount()
		local found = 0
		for _ in discovered do
			found += 1
		end
		local deployed = 0
		for _, entry in entries do
			if entry.slotIndex then
				deployed += 1
			end
		end
		dock.count.Text = string.format("%d/%d", deployed, Catalog.gridSlots)
		dock.found.Text = string.format("%d/%d", found, #Catalog.allHeroes())
	end

	local function showPage(nextPage: Page, reset: boolean)
		page = nextPage
		if page == "Heroes" then
			modal(roster.panel)
			roster.render(dock.count.Text, entries, discovered, reset)
		else
			modal(index.panel)
			index.render(dock.found.Text, entries, discovered, reset)
		end
	end

	roster.close.Activated:Connect(hide)
	index.close.Activated:Connect(hide)
	dock.heroes.Activated:Connect(function()
		showPage("Heroes", true)
	end)
	dock.index.Activated:Connect(function()
		showPage("Collection", true)
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(resize)
	resize()
	hide()
	updateCount()
	reveal.setBalance(Catalog.startingGold)

	sync.OnClientEvent:Connect(function(state: Catalog.Snapshot)
		setBalance(state.gold)
		local changed = #entries ~= #state.roster
		if not changed then
			for i, entry in state.roster do
				if
					entries[i].uid ~= entry.uid
					or entries[i].slotIndex ~= entry.slotIndex
					or entries[i].row ~= entry.row
				then
					changed = true
					break
				end
			end
		end
		entries = state.roster
		discovered = state.discovered
		updateCount()
		if changed and (roster.panel.Visible or index.panel.Visible) then
			showPage(page, false)
		end
		pendingRoll = state.pendingRoll
		reveal.syncPending(pendingRoll)
	end)
	result.OnClientEvent:Connect(function(message: Catalog.Result)
		setBalance(message.gold)
		if not message.ok then
			reveal.showError(message.reason, notify)
			return
		end
		if message.bought then
			local hero = assert(Catalog.getById(message.heroId))
			reveal.close()
			notify("Recruited " .. hero.name .. "!", hex("9dff7a"))
		else
			reveal.roll(message.offers)
		end
	end)
	request:FireServer("Sync")
end

return SummonUI
