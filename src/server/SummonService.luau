--!strict
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local BattleConfig = require(ReplicatedStorage.Shared.BattleConfig)
local Catalog = require(ReplicatedStorage.Shared.HeroCatalog)
local Config = require(ReplicatedStorage.Shared.MapConfig)
local MapBuilder = require(script.Parent.MapBuilder)
local Visuals = require(ReplicatedStorage.Shared.HeroVisuals)

local SummonService = {}
local request = ReplicatedStorage:WaitForChild("SummonRequest") :: RemoteEvent
local result = ReplicatedStorage:WaitForChild("SummonResult") :: RemoteEvent
local sync = ReplicatedStorage:WaitForChild("HeroSync") :: RemoteEvent
type FormationRow = Catalog.FormationRow

export type DeployedHero = { uid: string, hero: Catalog.Hero, slotIndex: number, row: FormationRow }

type Session = {
	state: Catalog.Snapshot,
	nextRoll: number,
	nextSync: number,
	revealTimer: thread?,
	showcases: { [number]: Folder },
}
type Plot = {
	owner: Player?,
	world: Folder,
	circles: { Instance },
	stages: { CFrame },
	placed: Folder,
	hiddenDisplay: Folder?,
	rowCenters: { [FormationRow]: CFrame },
}
local sessions: { [Player]: Session } = {}
local plots: { [number]: Plot } = {}
local serial = 0

local function facingAvenue(surface: BasePart): CFrame
	local top = surface.Position + Vector3.new(0, surface.Size.Y / 2, 0)
	return CFrame.lookAt(top, Vector3.new(0, top.Y, top.Z))
end

local function clearPending(session: Session)
	session.state.pendingRoll = nil
	if session.revealTimer then
		task.cancel(session.revealTimer)
		session.revealTimer = nil
	end
	for _, showcase in session.showcases do
		showcase:Destroy()
	end
	table.clear(session.showcases)
end

local function attachInspect(
	showcase: Folder,
	stage: CFrame,
	owner: Player?,
	offer: Catalog.PendingOffer,
	token: number
)
	local anchor = Instance.new("Part")
	anchor.Name = "InspectAnchor"
	anchor.Size = Vector3.new(4, 6, 4)
	anchor.CFrame = stage * CFrame.new(0, 3, 0)
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.Transparency = 1
	anchor:SetAttribute("OwnerUserId", if owner then owner.UserId else 0)
	anchor:SetAttribute("OfferIndex", offer.index)
	anchor:SetAttribute("RollToken", token)
	anchor:SetAttribute("HeroId", offer.heroId)
	anchor.Parent = showcase
	CollectionService:AddTag(anchor, "SummonCircleOffer")
end

local function reveal(session: Session)
	session.revealTimer = nil
	local pending = session.state.pendingRoll
	local plot = plots[session.state.plotIndex]
	if not pending or not plot then
		return
	end
	-- Stage the whole row offscreen so a slow outfit cannot stagger the reveal.
	for _, offer in pending.offers do
		if offer.bought then
			continue
		end
		local hero = assert(Catalog.getById(offer.heroId))
		local stage = plot.stages[offer.padIndex]
		local showcase = Instance.new("Folder")
		showcase.Name = "SummonShowcase"
		Visuals.create(showcase, stage, hero)
		-- Avatar loading can yield across a purchase, reroll or plot change.
		if session.state.pendingRoll ~= pending then
			showcase:Destroy()
			return
		end
		if offer.bought then
			showcase:Destroy()
			continue
		end
		Visuals.spawnSummonBeam(showcase, stage, Catalog.rarities[hero.rarity])
		attachInspect(showcase, stage, plot.owner, offer, pending.token)
		session.showcases[offer.padIndex] = showcase
	end
	for padIndex, showcase in session.showcases do
		showcase.Parent = plot.circles[padIndex]
	end
end

local function firstOpenSlot(state: Catalog.Snapshot): number?
	local occupied: { [number]: boolean } = {}
	for _, entry in state.roster do
		if entry.slotIndex then
			occupied[entry.slotIndex] = true
		end
	end
	for slot = 1, state.unlockedSlots do
		if not occupied[slot] then
			return slot
		end
	end
	return nil
end

-- Always resolve this after loading an outfit. A battle may have started or
-- ended while the avatar service was yielding.
local function displayFolder(plot: Plot): Folder
	return plot.hiddenDisplay or plot.placed
end

local function placedHero(plot: Plot, uid: string): Model?
	for _, child in displayFolder(plot):GetChildren() do
		if child:IsA("Model") and child:GetAttribute("Uid") == uid then
			return child
		end
	end
	return nil
end

-- A second drop can retarget a moving model before the first slide ends.
local slides: { [Model]: RBXScriptConnection } = {}
local function place(model: Model, goal: CFrame, instant: boolean)
	if slides[model] then
		slides[model]:Disconnect()
		slides[model] = nil
	end
	local origin = model:GetPivot()
	if instant or (origin.Position - goal.Position).Magnitude < 0.01 then
		model:PivotTo(goal)
		return
	end
	local elapsed = 0
	slides[model] = RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		local t = math.min(1, elapsed / 0.16)
		if model.Parent then
			model:PivotTo(origin:Lerp(goal, 1 - (1 - t) ^ 3))
		end
		if not model.Parent or t == 1 then
			slides[model]:Disconnect()
			slides[model] = nil
		end
	end)
end

-- Spacing tightens as the line fills, keeping pairs snug and five heroes on the dais.
local rowSpacing = { 0, 4.8, 4.2, 4, 3.8 }
local function refreshRowPositions(state: Catalog.Snapshot, plot: Plot, arriving: Model?)
	for row: FormationRow, members in BattleConfig.formationByRow(state.roster) do
		for i, entry in members do
			local model = if arriving and arriving:GetAttribute("Uid") == entry.uid
				then arriving
				else placedHero(plot, entry.uid)
			if model then
				local offset = (i - (#members + 1) / 2) * rowSpacing[#members]
				model:SetAttribute("SlotIndex", entry.slotIndex)
				local oldRow = model:GetAttribute("Row")
				if oldRow ~= row or model:GetAttribute("RowOffset") ~= offset then
					model:SetAttribute("Row", row)
					model:SetAttribute("RowOffset", offset)
					place(model, plot.rowCenters[row] * CFrame.new(offset, 0, 0), oldRow == nil)
				end
			end
		end
	end
end

local function storeHero(plot: Plot, entry: Catalog.Entry)
	entry.slotIndex, entry.row = nil, nil
	local model = placedHero(plot, entry.uid)
	if model then
		model:Destroy()
	end
end

local function deploy(
	state: Catalog.Snapshot,
	plot: Plot,
	entry: Catalog.Entry,
	slot: number,
	row: FormationRow
)
	entry.slotIndex, entry.row = slot, row
	-- Reserve space immediately, even when Roblox needs time to fetch an outfit.
	refreshRowPositions(state, plot)
	task.spawn(function()
		local hero = assert(Catalog.getById(entry.heroId))
		local model = Visuals.buildModel(hero, { scale = 0.78 })
		-- A swap can change both the slot and row during loading. Resolve the
		-- current destination by uid, ignoring stored or superseded models.
		if
			not entry.slotIndex
			or not table.find(state.roster, entry)
			or plots[state.plotIndex] ~= plot
			or placedHero(plot, entry.uid)
		then
			model:Destroy()
			return
		end
		model:SetAttribute("Uid", entry.uid)
		refreshRowPositions(state, plot, model)
		model.Parent = displayFolder(plot)
	end)
end

local function findEntry(state: Catalog.Snapshot, uid: unknown): Catalog.Entry?
	if type(uid) == "string" then
		for _, entry in state.roster do
			if entry.uid == uid then
				return entry
			end
		end
	end
	return nil
end

local function moveHero(
	player: Player,
	state: Catalog.Snapshot,
	action: string,
	uid: unknown,
	target: unknown
)
	local plot = plots[state.plotIndex]
	local entry = findEntry(state, uid)
	if not plot or not entry then
		return
	end
	if action == "Swap" then
		local other = findEntry(state, target)
		if not other or other == entry or not other.slotIndex or not other.row then
			return
		end
		local slot, row: FormationRow = other.slotIndex, other.row
		if entry.slotIndex then
			other.slotIndex, other.row = entry.slotIndex, entry.row
			entry.slotIndex, entry.row = slot, row
			refreshRowPositions(state, plot)
		else
			storeHero(plot, other)
			deploy(state, plot, entry, slot, row)
		end
	elseif action == "Store" and entry.slotIndex then
		storeHero(plot, entry)
		refreshRowPositions(state, plot)
	elseif action == "Deploy" or action == "SetRow" then
		local row: FormationRow
		if target == nil and action == "Deploy" then
			row = Catalog.defaultRow(assert(Catalog.getById(entry.heroId)).role)
		elseif target == "Front" or target == "Middle" or target == "Back" then
			row = target
		else
			return
		end
		if action == "SetRow" and entry.slotIndex and entry.row ~= row then
			entry.row = row
			refreshRowPositions(state, plot)
		elseif action == "Deploy" and not entry.slotIndex then
			local slot = firstOpenSlot(state)
			if not slot then
				result:FireClient(player, {
					ok = false,
					reason = "Squad is full (5/5) — store or swap a hero!",
					gold = state.gold,
				})
				return
			end
			deploy(state, plot, entry, slot, row)
		else
			return
		end
	else
		return
	end
	sync:FireClient(player, state)
end

local function recruit(
	player: Player,
	state: Catalog.Snapshot,
	plot: Plot,
	hero: Catalog.Hero
): Catalog.Entry
	serial += 1
	-- Recruits beyond the squad limit stay in reserve.
	local slot = firstOpenSlot(state)
	local entry: Catalog.Entry = {
		uid = string.format("%d-%d", player.UserId, serial),
		heroId = hero.id,
	}
	table.insert(state.roster, entry)
	state.discovered[hero.id] = true
	if slot then
		deploy(state, plot, entry, slot, Catalog.defaultRow(hero.role))
	end
	return entry
end

local function buy(player: Player, session: Session, offerIndex: number)
	local state = session.state
	local pending = state.pendingRoll
	local plot = plots[state.plotIndex]
	if not pending or not plot then
		return
	end
	local offer = pending.offers[offerIndex]
	if not offer or offer.bought then
		return
	end
	local hero = assert(Catalog.getById(offer.heroId))
	if state.gold < hero.buyCost then
		result:FireClient(player, {
			ok = false,
			reason = "Not enough gold! Need " .. hero.buyCost .. "g",
			gold = state.gold,
		})
		return
	end

	state.gold -= hero.buyCost
	local entry = recruit(player, state, plot, hero)
	offer.bought = true
	local showcase = session.showcases[offer.padIndex]
	if showcase then
		showcase:Destroy()
		session.showcases[offer.padIndex] = nil
	end
	local allBought = true
	for _, other in pending.offers do
		if not other.bought then
			allBought = false
			break
		end
	end
	if allBought then
		clearPending(session)
	end
	sync:FireClient(player, state)
	local message: Catalog.Result = {
		ok = true,
		bought = true,
		offerIndex = offerIndex,
		heroId = hero.id,
		uid = entry.uid,
		slotIndex = entry.slotIndex,
		gold = state.gold,
		totalRolls = state.totalRolls,
	}
	result:FireClient(player, message)
end

local rollInterval = 0.5

local function roll(
	player: Player,
	session: Session,
	forcedRarity: Catalog.Rarity?,
	again: boolean?
)
	local state = session.state
	local plot = plots[state.plotIndex]
	local now = os.clock()
	-- Allow one immediate Roll Again, while keeping sustained rolls at two per second.
	local allowance = if again and state.pendingRoll then rollInterval else 0
	if not plot or (not forcedRarity and now + allowance < session.nextRoll) then
		result:FireClient(player, {
			ok = false,
			reason = if plot then "The circle is recharging!" else "Waiting for a guild plot!",
			gold = state.gold,
		})
		return
	end
	if not forcedRarity then
		session.nextRoll = math.max(now, session.nextRoll) + rollInterval
	end
	clearPending(session)
	local offers: { Catalog.PendingOffer } = {}
	local reveals: { Catalog.Offer } = {}
	for i = 1, state.summonCircles do
		local hero = if forcedRarity then Catalog.rollByRarity(forcedRarity) else Catalog.roll()
		offers[i] = { index = i, padIndex = i, heroId = hero.id, bought = false }
		reveals[i] = {
			index = i,
			padIndex = i,
			heroId = hero.id,
			rarity = hero.rarity,
			odds = hero.odds,
			buyCost = hero.buyCost,
			stage = plot.stages[i],
		}
		task.spawn(Visuals.preload, hero)
	end
	state.totalRolls += 1
	state.pendingRoll = { offers = offers, token = state.totalRolls }
	session.revealTimer = task.delay(Catalog.revealDuration, reveal, session)
	local message: Catalog.Result = {
		ok = true,
		bought = false,
		purchased = false,
		offers = reveals,
		gold = state.gold,
		totalRolls = state.totalRolls,
	}
	result:FireClient(player, message)
	sync:FireClient(player, state)
end

local function wireInteraction(
	part: BasePart,
	index: number,
	prompt: ProximityPrompt,
	clickDistance: number,
	onActivate: (Player, Session) -> (),
	clickPart: BasePart?
)
	prompt.HoldDuration = 0
	prompt.RequiresLineOfSight = false
	prompt.Parent = part
	CollectionService:AddTag(prompt, prompt.Name)
	local click = Instance.new("ClickDetector")
	click.MaxActivationDistance = clickDistance
	click.Parent = clickPart or part

	local function activate(player: Player, distance: number)
		local session = sessions[player]
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if
			session
			and session.state.plotIndex == index
			and prompt.Enabled
			and root
			and root:IsA("BasePart")
			and (root.Position - part.Position).Magnitude <= distance
		then
			onActivate(player, session)
		end
	end
	prompt.Triggered:Connect(function(player)
		activate(player, prompt.MaxActivationDistance)
	end)
	-- Static previews can display a detector without emulating its mouse signal.
	if click.MouseClick then
		click.MouseClick:Connect(function(player)
			-- Allow for the floating crystal's half-stud bob relative to its anchor.
			activate(player, click.MaxActivationDistance + (if clickPart then 0.5 else 0))
		end)
	end
end

-- The stone belongs to the plot, independently of the replaceable circle layout.
local function attachPrompt(plot: Instance, index: number)
	local plinth = plot:FindFirstChild("SummonRuneStone")
	local stone = (plinth and plinth:FindFirstChild("FloatingRuneStone"))
		or plot:FindFirstChild("FloatingRuneStone", true)
	local core = stone and stone:FindFirstChild("RuneCore")
	if not core or not core:IsA("BasePart") then
		return
	end
	local anchor = plinth and plinth:FindFirstChild("PromptAnchor")
	local target = if anchor and anchor:IsA("BasePart") then anchor else core
	if target:FindFirstChild("SummonPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "SummonPrompt"
	prompt.ActionText = "Summon Hero"
	prompt.ObjectText = "Free Roll"
	prompt.MaxActivationDistance = 16
	wireInteraction(target, index, prompt, 24, roll, core)
end

local function getStages(folder: Instance, count: number): ({ Instance }, { CFrame })
	local circles: { Instance } = {}
	local stages: { CFrame } = {}
	for i = 1, count do
		local circle = folder:WaitForChild("SummoningCircle" .. i)
		local pad = circle:WaitForChild("SummonPad") :: BasePart
		local spark = circle:FindFirstChild("Spark")
		circles[i] = circle
		stages[i] = facingAvenue(if spark and spark:IsA("BasePart") then spark else pad)
	end
	return circles, stages
end

local function resizeCircles(plot: Plot, index: number, count: number): boolean
	local circles = MapBuilder.setPlotSummonCircles(plot.world, index, count)
	if not circles then
		return false
	end
	plot.circles, plot.stages = getStages(circles, count)
	-- Older layouts carry the fallback stone inside the rebuilt circle.
	if circles.Parent then
		attachPrompt(circles.Parent, index)
	end
	return true
end

local function setupPlot(world: Folder, folder: Instance, index: number)
	local grid = folder:WaitForChild("HeroGrid")
	local placed = Instance.new("Folder")
	placed.Name = "PlacedHeroes"
	placed.Parent = folder
	local rowCenters: { [FormationRow]: CFrame } = {}
	for _, row: FormationRow in Catalog.formationRows do
		local strip = grid:WaitForChild(row) :: BasePart
		rowCenters[row] = facingAvenue(strip)
	end
	local circles, stages = getStages(folder:WaitForChild("SummoningCircles"), 1)
	plots[index] = {
		world = world,
		circles = circles,
		stages = stages,
		placed = placed,
		rowCenters = rowCenters,
	}
	attachPrompt(folder, index)
end

function SummonService.start(world: Folder)
	local folders = world:WaitForChild("Plots")
	for index = 1, #Config.plots do
		setupPlot(world, folders:WaitForChild("Plot" .. index), index)
	end
	request.OnServerEvent:Connect(
		function(player: Player, action: unknown, token: unknown, offerIndex: unknown)
			local session = sessions[player]
			if not session then
				return
			end
			if
				action == "Store"
				or action == "Deploy"
				or action == "SetRow"
				or action == "Swap"
			then
				moveHero(player, session.state, action, token, offerIndex)
				return
			elseif action == "Sync" then
				if os.clock() >= session.nextSync then
					session.nextSync = os.clock() + 0.25
					sync:FireClient(player, session.state)
				end
				return
			end
			-- Only roll actions use an offer token. An older card must never buy
			-- or discard the new roll.
			local pending = session.state.pendingRoll
			if token ~= nil and (not pending or pending.token ~= token) then
				return
			end
			if action == "Roll" then
				roll(player, session, nil, true)
			elseif action == "Buy" and pending and token == pending.token then
				local index = if offerIndex == nil then 1 else offerIndex
				if type(index) == "number" and index % 1 == 0 then
					buy(player, session, index)
				end
			elseif action == "Dismiss" and pending then
				clearPending(session)
				sync:FireClient(player, session.state)
			elseif action == "SkipReveal" and session.revealTimer then
				task.cancel(session.revealTimer)
				reveal(session)
			end
		end
	)
end

function SummonService.setGold(player: Player, amount: number)
	local session = sessions[player]
	if session then
		session.state.gold = amount
		sync:FireClient(player, session.state)
	end
end

function SummonService.grantGold(player: Player, amount: number)
	local session = sessions[player]
	if session then
		SummonService.setGold(player, session.state.gold + amount)
	end
end

function SummonService.getDeployedHeroes(player: Player): { DeployedHero }
	local deployed: { DeployedHero } = {}
	local session = sessions[player]
	if session then
		for _, entry in session.state.roster do
			if entry.slotIndex then
				table.insert(deployed, {
					uid = entry.uid,
					hero = assert(Catalog.getById(entry.heroId)),
					slotIndex = entry.slotIndex,
					row = assert(entry.row, "Deployed hero missing formation row"),
				})
			end
		end
		table.sort(deployed, function(a, b)
			return a.slotIndex < b.slotIndex
		end)
	end
	return deployed
end

function SummonService.setPlacedVisible(player: Player, visible: boolean)
	local session = sessions[player]
	local plot = session and plots[session.state.plotIndex]
	if not plot or visible == (plot.hiddenDisplay == nil) then
		return
	end
	local source = displayFolder(plot)
	plot.hiddenDisplay = if visible then nil else Instance.new("Folder")
	local destination = displayFolder(plot)
	for _, model in source:GetChildren() do
		model.Parent = destination
	end
	if visible then
		source:Destroy()
	end
end

function SummonService.getSpawnCFrame(player: Player): CFrame?
	local session = sessions[player]
	local plot = session and plots[session.state.plotIndex]
	local folder = plot and plot.placed.Parent
	local spawnPoint = folder and folder:FindFirstChild("PlotSpawn")
	return if spawnPoint and spawnPoint:IsA("SpawnLocation") then spawnPoint.CFrame else nil
end

function SummonService.assignPlot(player: Player, index: number)
	local session = sessions[player]
	clearPending(session)
	local state = session.state
	state.plotIndex = index
	local plot = plots[index]
	if plot then
		plot.owner = player
	end
	sync:FireClient(player, state)
end

function SummonService.join(player: Player)
	local state: Catalog.Snapshot = {
		gold = Catalog.startingGold,
		plotIndex = (player:GetAttribute("PlotIndex") :: number?) or 0,
		totalRolls = 0,
		summonCircles = 1,
		unlockedSlots = Catalog.startingSlots,
		roster = {},
		discovered = {},
	}
	local session: Session = { state = state, nextRoll = 0, nextSync = 0, showcases = {} }
	sessions[player] = session
	SummonService.assignPlot(player, state.plotIndex)
	task.spawn(function()
		while true do
			task.wait(Catalog.passiveGoldInterval)
			if sessions[player] ~= session then
				return
			end
			SummonService.grantGold(player, Catalog.passiveGoldAmount)
		end
	end)
end

function SummonService.forceSummonRarity(player: Player, rarity: Catalog.Rarity)
	local session = sessions[player]
	if session and Catalog.rarities[rarity] then
		roll(player, session, rarity)
	end
end

function SummonService.grantHeroById(player: Player, heroId: string)
	local session = sessions[player]
	local hero = Catalog.getById(heroId)
	local plot = session and plots[session.state.plotIndex]
	if session and plot and hero then
		recruit(player, session.state, plot, hero)
		sync:FireClient(player, session.state)
	end
end

local function resetRoster(session: Session, plot: Plot)
	clearPending(session)
	session.state.roster = {}
	displayFolder(plot):ClearAllChildren()
end

function SummonService.spawnAllHeroes(player: Player)
	local session = sessions[player]
	local plot = session and plots[session.state.plotIndex]
	if not session or not plot then
		return
	end
	resetRoster(session, plot)
	-- Fill the squad and reserve without opening a reveal for each hero.
	for _, hero in Catalog.allHeroes() do
		recruit(player, session.state, plot, hero)
	end
	sync:FireClient(player, session.state)
end

function SummonService.clearHeroes(player: Player)
	local session = sessions[player]
	local plot = session and plots[session.state.plotIndex]
	if session and plot then
		resetRoster(session, plot)
		sync:FireClient(player, session.state)
	end
end

function SummonService.setSummonCircles(player: Player, count: number)
	local session = sessions[player]
	local plot = session and plots[session.state.plotIndex]
	if not session or not plot or count == session.state.summonCircles then
		return
	end
	if resizeCircles(plot, session.state.plotIndex, count) then
		clearPending(session)
		session.state.summonCircles = count
		sync:FireClient(player, session.state)
	end
end

function SummonService.leave(player: Player)
	local session = sessions[player]
	if not session then
		return
	end
	sessions[player] = nil
	local plot = plots[session.state.plotIndex]
	if plot then
		plot.owner = nil
		resetRoster(session, plot)
		if plot.hiddenDisplay then
			plot.hiddenDisplay:Destroy()
			plot.hiddenDisplay = nil
		end
		if session.state.summonCircles ~= 1 then
			resizeCircles(plot, session.state.plotIndex, 1)
		end
	end
end

return SummonService
