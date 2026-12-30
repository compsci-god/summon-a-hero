--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local StudUI = require(script.Parent.StudUI)

local AdminUI = {}
local colors = StudUI.colors
local button = StudUI.button
local label = StudUI.label
local frame = StudUI.frame
local offset = UDim2.fromOffset
local hex = Color3.fromHex
local gold = hex("ffe467")
local plum = ColorSequence.new(hex("ea4cb6"), hex("7619ba"))
local rarityColors: { [Catalog.Rarity]: ColorSequence } = {
	Common = colors.silver,
	Uncommon = colors.green,
	Rare = colors.blue,
	Epic = colors.purple,
	Legendary = colors.gold,
	Mythic = colors.red,
}

local width = 492
local contentWidth = width - 36
local pageTop = 128
local gap = 12
local rowStep = 58

local function crown(banner: Frame)
	local icon = frame(banner, "Crown", offset(12, 9), offset(46, 44))
	local ink = hex("25102e")
	for i = -1, 1 do
		local point = frame(
			icon,
			"Point",
			offset(23 + i * 13, if i == 0 then 17 else 22),
			offset(16, 16),
			gold,
			2
		)
		point.AnchorPoint = Vector2.new(0.5, 0.5)
		point.Rotation = 45 - i * 16
		StudUI.stroke(point, ink, 2)
	end
	local band = frame(icon, "Band", offset(4, 22), offset(38, 15), hex("ffa021"), 3)
	StudUI.stroke(band, ink, 2)
	frame(band, "Rim", offset(1, 2), offset(36, 4), gold, 2)
	local gem = frame(band, "Jewel", offset(14, 1), offset(10, 10), hex("ff4883"), 2)
	gem.Rotation = 45
	StudUI.stroke(gem, ink, 2)
end

local function makePage(panel: Frame, name: string): ScrollingFrame
	local page = Instance.new("ScrollingFrame")
	page.Name = name
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.Position = offset(12, pageTop)
	page.Size = UDim2.new(1, -22, 1, -pageTop - 10)
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.ScrollBarThickness = 4
	page.ScrollBarImageColor3 = gold
	page.CanvasSize = offset(0, 0)
	page.Parent = panel
	return page
end

local function makeControls(page: ScrollingFrame, request: RemoteEvent, close: () -> ())
	local y, top, columns = 0, 0, 3
	local function section(title: string, columnCount: number?)
		columns = columnCount or 3
		local heading = label(page, title, title, offset(6, y), offset(290, 30), 21, gold)
		heading.TextXAlignment = Enum.TextXAlignment.Left
		top = y + 32
	end
	local function readout(name: string): TextLabel
		local status = label(page, name, "", offset(296, y), offset(166, 30), 19)
		status.TextXAlignment = Enum.TextXAlignment.Right
		return status
	end

	local function action(
		index: number,
		name: string,
		text: string,
		color: ColorSequence,
		command: string,
		value: (number | string)?,
		dismiss: boolean?
	): UIGradient
		local w = (contentWidth + gap) / columns - gap
		local x = 6 + (index - 1) % columns * (w + gap)
		local row = math.floor((index - 1) / columns)
		local pos = offset(x, top + row * rowStep)
		y = top + (row + 1) * rowStep
		local item, gradient =
			button(page, "Admin" .. name .. "Button", text, pos, offset(w, 48), color, 21)
		item.Activated:Connect(function()
			if dismiss then
				close()
			end
			request:FireServer(command, value)
		end)
		return gradient
	end

	section("Gold", 2)
	local balance = readout("Balance")
	action(1, "Gold1k", "+1,000g", colors.gold, "GrantGold", 1000)
	action(2, "Gold10k", "+10,000g", colors.gold, "GrantGold", 10000)
	action(3, "Gold1m", "+1M", colors.gold, "GrantGold", 1000000)
	action(4, "GoldZero", "Set 0g", colors.red, "SetGold", 0)

	section("Force Roll Rarity")
	for i, rarity: Catalog.Rarity in Catalog.orderedRarities do
		action(i, "Rarity" .. rarity, rarity, rarityColors[rarity], "ForceRarity", rarity, true)
	end

	section("Summon Circles")
	local circles: { UIGradient } = {}
	for i, text in { "1 Circle", "2 Circles", "3 Circles" } do
		circles[i] = action(i, "Circles" .. i, text, colors.blue, "SetCircles", i)
	end

	section("Guild Heroes", 2)
	local count = readout("HeroCount")
	action(1, "SpawnAll", "Spawn All " .. #Catalog.allHeroes(), colors.green, "SpawnAll")
	action(2, "ClearHeroes", "Clear Heroes", colors.red, "ClearHeroes")

	section("Teleport")
	local tints =
		{ colors.gold, colors.green, colors.sand, colors.ice, colors.purple, colors.ember }
	for i, text in { "Hub", "Meadow", "Dunes", "Frostpeak", "Shadowfen", "Ember" } do
		local name = if i == 1 then "TpHub" else "TpStage" .. (i - 1)
		action(i, name, text, tints[i], "Teleport", i - 1, true)
	end
	page.CanvasSize = offset(0, y)

	local function update(amount: number, deployed: number, active: number)
		balance.Text = StudUI.formatNumber(amount) .. "g"
		count.Text = string.format("%d / %d", deployed, Catalog.gridSlots)
		for i, gradient in circles do
			gradient.Color = if i == active then colors.green else colors.blue
		end
	end
	return y, update
end

local function makeHeroes(page: ScrollingFrame, request: RemoteEvent, close: () -> ())
	local y = 6
	for _, rarity: Catalog.Rarity in Catalog.orderedRarities do
		local tier = Catalog.rarities[rarity]
		for _, hero in Catalog.getByRarity(rarity) do
			local row = Instance.new("TextButton")
			row.Name = "AdminHero_" .. hero.id .. "Button"
			row.Text = ""
			row.Position = offset(6, y)
			row.Size = offset(contentWidth, 60)
			row.BackgroundTransparency = 1
			row.Parent = page
			local body =
				frame(row, "Body", offset(0, 0), row.Size, hex("131828"):Lerp(tier.color, 0.21), 8)
			StudUI.stroke(body, tier.color, 1.5).Transparency = 0.4
			local badge =
				StudUI.surface(body, "Badge", offset(10, 11), offset(120, 38), rarityColors[rarity])
			label(badge, "Rarity", rarity, offset(4, -2), offset(112, 38), 19)
			local name = label(body, "Hero", hero.name, offset(144, 3), offset(268, 30), 22)
			local role =
				label(body, "Role", hero.role, offset(144, 32), offset(268, 22), 17, tier.accent)
			name.TextXAlignment = Enum.TextXAlignment.Left
			role.TextXAlignment = Enum.TextXAlignment.Left
			label(body, "Add", "+", offset(412, -2), offset(38, 60), 32, tier.accent)
			row.Activated:Connect(function()
				close()
				request:FireServer("SpawnHero", hero.id)
			end)
			y += 70
		end
	end
	page.CanvasSize = offset(0, y)
end

local function makePanel(shade: Frame, request: RemoteEvent, close: () -> ())
	local panel, scale = StudUI.panel(shade, "AdminPanel", offset(width, 1))
	panel.BackgroundTransparency = 0.14
	local banner = StudUI.surface(panel, "Banner", offset(0, 0), offset(width, 64), plum)
	crown(banner)
	label(banner, "Heading", "Admin Panel", offset(58, -2), offset(width - 116, 64), 37)
	local exit = button(
		banner,
		"CloseAdminButton",
		"X",
		offset(width - 54, 9),
		offset(44, 44),
		colors.red,
		32
	)
	exit.Activated:Connect(close)
	local tabs = offset((contentWidth - gap) / 2, 44)
	local controlsTab, controlColor =
		button(panel, "AdminControlsTabButton", "Controls", offset(18, 76), tabs, colors.gold, 25)
	local heroesTab, heroColor =
		button(panel, "AdminHeroesTabButton", "Heroes", offset(252, 76), tabs, colors.purple, 25)
	local controls = makePage(panel, "Controls")
	local heroes = makePage(panel, "Heroes")
	heroes.Visible = false
	local height, update = makeControls(controls, request, close)
	local fullHeight = pageTop + height + 10
	local function resize()
		local w, h = shade.AbsoluteSize.X - 24, shade.AbsoluteSize.Y - 24
		if w <= 0 or h <= 0 then
			return
		end
		-- On short screens, scroll the page while keeping the tabs and close button in reach.
		scale.Scale = math.min(1, w / width, math.max(0.82, h / fullHeight), h / 374)
		panel.Size = offset(width, math.min(fullHeight, h / scale.Scale))
	end
	shade:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	resize()

	local function tab(showHeroes: boolean)
		if showHeroes and heroes.CanvasSize.Y.Offset == 0 then
			makeHeroes(heroes, request, close)
		end
		controls.Visible = not showHeroes
		heroes.Visible = showHeroes
		controlColor.Color = if showHeroes then colors.purple else colors.gold
		heroColor.Color = if showHeroes then colors.gold else colors.purple
	end
	controlsTab.Activated:Connect(function()
		tab(false)
	end)
	heroesTab.Activated:Connect(function()
		tab(true)
	end)
	return update
end

function AdminUI.start(): Frame
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local hud = playerGui:WaitForChild("ZoneIndicator") :: ScreenGui
	local summoning = playerGui:WaitForChild("Summoning") :: ScreenGui
	local request = ReplicatedStorage:WaitForChild("AdminRequest") :: RemoteEvent
	local shade = frame(hud, "AdminOverlay", offset(0, 0), UDim2.fromScale(1, 1), hex("09061a"))
	shade.BackgroundTransparency = 0.62
	shade.Active = true
	shade.Visible = false
	shade.ZIndex = 2
	local toggle =
		button(hud, "AdminButton", "Admin", UDim2.new(1, -14, 0, 12), offset(134, 46), plum, 24)
	toggle.AnchorPoint = Vector2.new(1, 0)
	toggle.ZIndex = 3
	-- Cache the live values but defer building the panel until its first use.
	local amount, deployed, active = Catalog.startingGold, 0, 1
	local update: ((number, number, number) -> ())? = nil
	local sync = ReplicatedStorage:WaitForChild("HeroSync") :: RemoteEvent
	sync.OnClientEvent:Connect(function(state: Catalog.Snapshot)
		amount, active = state.gold, state.summonCircles
		deployed = 0
		for _, entry in state.roster do
			if entry.slotIndex ~= nil then
				deployed += 1
			end
		end
		if update then
			update(amount, deployed, active)
		end
	end)

	local function allowed(): boolean
		return RunService:IsStudio() or player:GetAttribute("IsAdmin") == true
	end
	local function resize()
		local available = (hud.AbsoluteSize.X - width) / 2 - 14 - gap
		local fits = available >= 104
		toggle.Size = offset(if shade.Visible and fits then math.min(134, available) else 134, 46)
		toggle.Position = UDim2.new(1, -14, 0, 12)
		toggle.Visible = allowed() and (not shade.Visible or fits)
	end
	local function close()
		shade.Visible = false
		summoning.Enabled = true
		resize()
	end
	local function refresh()
		if shade.Visible and (not allowed() or not hud.Enabled) then
			close()
		else
			resize()
		end
	end
	local function togglePanel()
		if shade.Visible then
			close()
		elseif allowed() and hud.Enabled then
			if not update then
				local populate = makePanel(shade, request, close)
				update = populate
				populate(amount, deployed, active)
			end
			shade.Visible = true
			summoning.Enabled = false
			resize()
		end
	end
	toggle.Activated:Connect(togglePanel)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.F2 then
			togglePanel()
		end
	end)
	player:GetAttributeChangedSignal("IsAdmin"):Connect(refresh)
	hud:GetPropertyChangedSignal("Enabled"):Connect(refresh)
	hud:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)
	refresh()
	return shade
end

return AdminUI
